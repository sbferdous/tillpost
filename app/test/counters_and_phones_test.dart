import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/services/counter_discovery.dart';
import 'package:app/services/lan_scanner_server.dart';
import 'package:app/services/payment_alert_notifier.dart';
import 'package:app/services/payment_sms.dart';

const _cfg = PaymentSmsConfig(signingKey: 'sign-key', shopSim: '2', trustedSenders: ['bkash', 'nagad', 'pubalibank', 'pubali']);
final _now = DateTime(2026, 11, 8, 12);

String _sms(String text, String from, {String sim = '2', DateTime? at}) =>
    jsonEncode({'from': from, 'text': text, 'sim': sim, 'receivedStamp': (at ?? _now).millisecondsSinceEpoch});
String _sign(String raw, [String key = 'sign-key']) => Hmac(sha256, utf8.encode(key)).convert(utf8.encode(raw)).toString();

const _bkash =
    'You have received Tk 1,200.00 from 01712345678. Ref 12. Fee Tk 0.00. Balance Tk 15,250.50. TrxID BKA1B2C3D4 at 08/11/2026 12:00';
const _nagad = 'Money Received.\nAmount: Tk 850.00\nSender: 01898765432\nRef: N/A\nTxnID: 7NG4XQ2P\nBalance: Tk 3,100.00';
const _pubali = 'Your A/C XXXX4471 has been credited by BDT 25,000.00 on 08-NOV-26. Ref: FT26311ABC. Avl Bal BDT 1,02,000.00';

PaymentSmsResult _handle(String raw, {String? sig, PaymentSmsConfig cfg = _cfg}) =>
    handleSignedSms(raw, sig ?? _sign(raw), cfg, now: _now);

void main() {
  group('Payment SMS on the counter', () {
    test('parses bKash, Nagad and Pubali incoming money on the shop SIM', () {
      final b = _handle(_sms(_bkash, 'bKash')).alert!;
      expect([b.amount, b.trxId, b.channel, b.sender], [1200, 'BKA1B2C3D4', 'bKash', '01712345678']);
      final n = _handle(_sms(_nagad, 'NAGAD')).alert!;
      expect([n.amount, n.trxId, n.channel], [850, '7NG4XQ2P', 'Nagad']);
      final p = _handle(_sms(_pubali, 'PubaliBank')).alert!;
      expect([p.amount, p.trxId, p.channel], [25000, 'FT26311ABC', 'Pubali Bank']);
    });

    test("owner's personal bKash on her other SIM is never a shop payment", () {
      final r = _handle(_sms(_bkash, 'bKash', sim: '1'));
      expect(r.alert, isNull);
      expect(r.reason, contains('personal SIM'));
      expect(_handle(_sms(_bkash, 'bKash', sim: 'SIM2'), cfg: const PaymentSmsConfig(signingKey: 'sign-key', shopSim: 'sim 2', trustedSenders: ['bkash'])).alert,
          isNotNull, reason: 'labels normalised');
    });

    test('outgoing money, untrusted senders, forged, tampered and replayed SMS are dropped', () {
      expect(_handle(_sms('Send Money Tk 500.00 to 01712345678 successful. TrxID BKZZ99Y8X7', 'bKash')).alert, isNull);
      expect(_handle(_sms('Your A/C XXXX4471 debited by BDT 2,000.00. Ref: FT1', 'PubaliBank')).alert, isNull);
      expect(_handle(_sms(_bkash, '+8801711000000')).alert, isNull);
      final raw = _sms(_bkash, 'bKash');
      expect(_handle(raw, sig: _sign(raw, 'wrong')).status, 401);
      expect(_handle(raw.replaceAll('1,200', '9,999'), sig: _sign(raw)).status, 401);
      expect(_handle(_sms(_bkash, 'bKash', at: _now.subtract(const Duration(hours: 1)))).alert, isNull);
    });

    test('without a shop SIM set it names the SIM the SMS arrived on', () {
      final r = _handle(_sms(_bkash, 'bKash'), cfg: const PaymentSmsConfig(signingKey: 'sign-key', shopSim: '', trustedSenders: ['bkash']));
      expect(r.alert, isNull);
      expect(r.reason, contains('arrived on sim "2"'));
    });

    test('server endpoint hands payments to the tender screen and reports the outcome', () {
      final n = PaymentAlertNotifier();
      final server = LanScannerServer.instance;
      final raw = _sms(_bkash, 'bKash');
      expect(server.acceptSmsInbound(raw, _sign(raw), config: _cfg, notifier: n, now: _now).status, 200);
      expect(n.alerts.single.trxId, 'BKA1B2C3D4');
      expect(server.lastSmsResult.value, contains('accepted bKash Tk 1200'));
      server.acceptSmsInbound(raw, 'forged', config: _cfg, notifier: n, now: _now);
      expect(server.lastSmsResult.value, contains('accepted'), reason: 'forgeries do not overwrite the status');
    });
  });

  group('Phone pass-through (/backend)', () {
    final server = LanScannerServer.instance;
    late List<http.Request> forwarded;

    setUp(() {
      forwarded = [];
      server.backendBaseUrl = () => 'http://127.0.0.1:8000';
      server.proxyClient = MockClient((req) async {
        forwarded.add(req);
        return http.Response('{"message":{"success":true}}', 200, headers: {'content-type': 'application/json'});
      });
    });
    tearDown(() {
      server.backendBaseUrl = null;
      server.proxyClient = null;
    });

    Future<(int, String, List<int>)> call(String path, {String? token, String method = 'GET', List<int> body = const []}) =>
        server.proxyBackend(method: method, pathAndQuery: path, headers: {
          'x-tillpost-device-token': ?token,
          'content-type': 'application/json',
          'x-tillpost-session': 'sess-1',
          'cookie': 'not-forwarded',
        }, body: body);

    test('paired phone reaches the shop server; method, query, body and session pass through', () async {
      final (status, _, bytes) = await call('/backend/api/method/tillpost.api.pos.submit_sale?x=1',
          token: server.deviceToken, method: 'POST', body: utf8.encode('{"a":1}'));
      expect(status, 200);
      expect(utf8.decode(bytes), contains('success'));
      final f = forwarded.single;
      expect(f.url.toString(), 'http://127.0.0.1:8000/api/method/tillpost.api.pos.submit_sale?x=1');
      expect(f.method, 'POST');
      expect(f.body, '{"a":1}');
      expect(f.headers['x-tillpost-session'], 'sess-1');
      expect(f.headers.containsKey('cookie'), isFalse);
    });

    test('unpaired phones and non-API paths are refused', () async {
      expect((await call('/backend/api/method/ping', token: 'wrong')).$1, HttpStatus.forbidden);
      expect((await call('/backend/api/method/ping')).$1, HttpStatus.forbidden);
      expect((await call('/backend/app/sales-invoice', token: server.deviceToken)).$1, HttpStatus.notFound);
      // the way the counter hands it over (request.uri.toString()): an encoded slash must not climb out of /api/
      expect((await call(Uri.parse('/backend/api/%2E%2E%2Fapp').toString(), token: server.deviceToken)).$1, HttpStatus.notFound);
      expect(forwarded, isEmpty);
    });

    test('a counter whose shop server is down says so', () async {
      server.proxyClient = MockClient((_) async => throw const SocketException('no route'));
      expect((await call('/backend/api/method/ping', token: server.deviceToken)).$1, HttpStatus.badGateway);
    });

    test('full-size Studios photos pass whole; anything past the limit is refused, never cut short', () async {
      Stream<List<int>> chunks(int total) => Stream.fromIterable(List.generate(total ~/ 65536, (_) => List.filled(65536, 7)));
      final twelveMb = await LanScannerServer.readProxyBody(chunks(12 * 1024 * 1024));
      expect(twelveMb!.length, 12 * 1024 * 1024);
      expect(await LanScannerServer.readProxyBody(chunks(4 * 65536), limit: 3 * 65536), isNull);

      final (status, _, _) = await call('/backend/api/method/tillpost.api.studio.upload_shot?shot_id=s1',
          token: server.deviceToken, method: 'POST', body: twelveMb);
      expect(status, 200);
      expect(forwarded.single.bodyBytes.length, 12 * 1024 * 1024);
    });
  });

  test('pairing QR advertises the Wi-Fi address, not a Docker bridge or Tailscale', () {
    expect(
        LanScannerServer.pickLanAddress([
          ('br-8b43612be789', '172.20.0.1'),
          ('docker0', '172.17.0.1'),
          ('tailscale0', '100.64.0.10'),
          ('wlp58s0', '192.168.10.5'),
        ]),
        '192.168.10.5');
    expect(LanScannerServer.pickLanAddress([('docker0', '172.17.0.1'), ('enp3s0', '10.0.0.4')]), '10.0.0.4');
    expect(LanScannerServer.pickLanAddress([('docker0', '172.17.0.1')]), '127.0.0.1');
  });

  group('Counter discovery', () {
    http.Client net(Set<String> counters) => MockClient((req) async => counters.contains(req.url.host)
        ? http.Response(jsonEncode({'app': 'Tillpost Retail POS', 'role': 'companion'}), 200)
        : (req.url.host == '192.168.1.1' ? http.Response('<html>router</html>', 200) : throw const SocketException('timeout')));

    test('prefers the last counter, else scans the Wi-Fi', () async {
      final d = CounterDiscovery(client: net({'192.168.1.40'}), prefixes: () async => ['192.168.1.']);
      expect(await d.find(preferred: '192.168.1.40'), '192.168.1.40');
      expect(await d.find(preferred: '10.0.0.5'), '192.168.1.40', reason: 'moved networks: last host gone');
    });

    test('ignores non-Tillpost devices and returns null when no counter is around', () async {
      final d = CounterDiscovery(client: net({}), prefixes: () async => ['192.168.1.']);
      expect(await d.find(), isNull);
    });
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/item_model.dart';
import 'package:app/models/sale_response.dart';
import 'package:app/services/lan_scanner_server.dart';
import 'package:app/services/offline_queue_service.dart';
import 'package:app/services/payment_alert_notifier.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';

const _testConfig = TillpostEnvironmentConfig(
  environment: TillpostEnvironment.test,
  baseUrl: 'http://127.0.0.1:8082',
  sourceReason: 'test',
  serverInstanceId: 'shop-master',
  isVerified: true,
);

http.Response _envInfo({String env = 'TEST', String instance = 'shop-master'}) => http.Response(
      jsonEncode({
        'message': {'is_valid_environment': true, 'environment': env, 'server_instance_id': instance},
      }),
      200,
    );

/// [routes]: host -> response for get_environment_info (missing host = connection refused).
PosApiService _discoveryApi(Map<String, http.Response Function()> routes, {List<String>? tailscale}) => PosApiService(
      config: _testConfig,
      tailscaleHosts: tailscale ?? ['tillpost-shop', '100.64.0.7'],
      client: MockClient((req) async {
        final r = routes[req.url.host];
        if (r == null) throw const SocketException('Connection refused');
        return r();
      }),
    );

void main() {
  group('PaymentAlertNotifier', () {
    final t0 = DateTime(2026, 11, 6, 12);

    test('validates untrusted payloads', () {
      expect(PaymentAlert.tryParse({'amount': 4500, 'trx_id': 'BK1', 'channel': 'bKash'}), isNotNull);
      expect(PaymentAlert.tryParse({'amount': '4500.0', 'trx_id': 'BK1', 'channel': 'bKash'})?.amount, 4500);
      expect(PaymentAlert.tryParse({'amount': -1, 'trx_id': 'BK1', 'channel': 'bKash'}), isNull);
      expect(PaymentAlert.tryParse({'amount': 10, 'trx_id': ' ', 'channel': 'bKash'}), isNull);
      expect(PaymentAlert.tryParse({'trx_id': 'BK1', 'channel': 'bKash'}), isNull);
    });

    test('matches exact amount, same channel, within ±300 s, once', () {
      final n = PaymentAlertNotifier();
      expect(n.add(PaymentAlert(amount: 4500, trxId: 'BK1', channel: 'bKash', receivedAt: t0)), isTrue);
      expect(n.add(PaymentAlert(amount: 4500, trxId: 'BK1', channel: 'bKash', receivedAt: t0)), isFalse,
          reason: 'forwarder retry with the same TrxID');

      expect(n.claimMatch(4499, channel: 'bKash', now: t0), isNull);
      expect(n.claimMatch(4500, channel: 'Nagad', now: t0), isNull);
      expect(n.claimMatch(4500, channel: 'bKash', now: t0.add(const Duration(seconds: 301))), isNull);

      final a = n.claimMatch(4500, channel: 'BKASH', now: t0.add(const Duration(seconds: 120)));
      expect(a?.trxId, 'BK1');
      expect(n.claimMatch(4500, channel: 'bKash', now: t0), isNull, reason: 'one alert completes one sale');
      n.release(a!);
      expect(n.claimMatch(4500, channel: 'bKash', now: t0)?.trxId, 'BK1');
    });
  });

  group('/api/payment-notify', () {
    test('requires the shared token, validates, rejects duplicates', () {
      final server = LanScannerServer.instance;
      final n = PaymentAlertNotifier();
      final body = {'amount': 1200, 'trx_id': 'NG77', 'channel': 'Nagad', 'sender': '01711000000'};

      expect(server.acceptPaymentNotify(body, null, notifier: n).$1, HttpStatus.forbidden);
      expect(server.acceptPaymentNotify(body, 'wrong', notifier: n).$1, HttpStatus.forbidden);
      expect(n.alerts, isEmpty);

      final token = server.paymentToken;
      expect(server.acceptPaymentNotify({'amount': 0}, token, notifier: n).$1, HttpStatus.badRequest);
      expect(server.acceptPaymentNotify(body, token, notifier: n).$1, HttpStatus.ok);
      expect(n.alerts.single.sender, '01711000000');
      expect(server.acceptPaymentNotify(body, token, notifier: n).$1, HttpStatus.conflict);
    });
  });

  group('Backend discovery waterfall', () {
    test('local master first', () async {
      final api = _discoveryApi({'127.0.0.1': _envInfo, 'tillpost-shop': _envInfo});
      expect(await api.checkConnection(), BackendLink.lan);
      expect(api.baseUrl, 'http://127.0.0.1:8082');
    });

    test('falls through to Tailscale MagicDNS, then the static IP, reusing the port', () async {
      final api = _discoveryApi({'tillpost-shop': _envInfo, '100.64.0.7': _envInfo});
      expect(api.discoveryCandidates,
          ['http://127.0.0.1:8082', 'http://tillpost-shop:8082', 'http://100.64.0.7:8082']);
      expect(await api.checkConnection(), BackendLink.tailscale);
      expect(api.baseUrl, 'http://tillpost-shop:8082');

      final ipOnly = _discoveryApi({'100.64.0.7': _envInfo});
      expect(await ipOnly.checkConnection(), BackendLink.tailscale);
      expect(ipOnly.baseUrl, 'http://100.64.0.7:8082');
    });

    test('never adopts a different server instance or environment', () async {
      final api = _discoveryApi({
        'tillpost-shop': () => _envInfo(instance: 'someone-elses-laptop'),
        '100.64.0.7': () => _envInfo(env: 'PRODUCTION'),
      });
      expect(await api.checkConnection(), BackendLink.offline);
      expect(api.baseUrl, 'http://127.0.0.1:8082', reason: 'offline keeps the last route');
    });

    test('back online returns to the local master', () async {
      var localUp = false;
      final api = PosApiService(
        config: _testConfig,
        tailscaleHosts: const ['tillpost-shop'],
        client: MockClient((req) async {
          if (req.url.host == 'tillpost-shop' || (req.url.host == '127.0.0.1' && localUp)) return _envInfo();
          throw const SocketException('Connection refused');
        }),
      );
      expect(await api.checkConnection(), BackendLink.tailscale);
      localUp = true;
      expect(await api.checkConnection(), BackendLink.lan);
      expect(api.baseUrl, 'http://127.0.0.1:8082');
    });
  });

  group('CashTenderModal payment alerts', () {
    late List<Map<String, dynamic>> submitted;
    late PosApiService api;
    String? claimedElsewhere; // claim_payment_reference answer: null = this counter wins
    late CartController cart;

    setUp(() {
      PaymentAlertNotifier.instance.clear();
      submitted = [];
      claimedElsewhere = null;
      api = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          if (req.url.path.contains('claim_payment_reference')) {
            return http.Response(
                jsonEncode({'message': {'success': true, 'claimed': claimedElsewhere == null, 'claimed_by': claimedElsewhere}}), 200);
          }
          if (req.url.path.contains('submit_sale')) {
            submitted.add(jsonDecode(req.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode({'success': true, 'invoice_id': 'ACC-SINV-2026-00042', 'grand_total': 300.0}),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );
      cart = CartController()
        ..addItem(const ItemModel(
          itemCode: 'H1',
          itemName: 'Hijab',
          itemGroup: 'Hijab',
          sellingPrice: 300,
          currency: 'BDT',
          stockAvailable: 9,
          uom: 'Nos',
        ))
        ..paymentMode = 'bKash';
    });

    Future<void> openTender(WidgetTester tester, void Function(SaleResponse?) onResult) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async => onResult(await showDialog<SaleResponse>(
                context: ctx,
                builder: (_) => CashTenderModal(cartController: cart, apiService: api),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> waitForSubmit(WidgetTester tester) async {
      for (var i = 0; i < 20 && submitted.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('matching bKash alert fills TrxID, shows the badge, auto-submits after 1.5 s', (tester) async {
      await openTender(tester, (_) {});
      expect(find.text('Waiting for bKash payment alert…'), findsOneWidget);

      PaymentAlertNotifier.instance.add(PaymentAlert(amount: 300, trxId: 'BKX9QW', channel: 'bKash'));
      await tester.pump();
      expect(find.text('Payment received · BKX9QW · completing…'), findsOneWidget);
      expect(find.byKey(const ValueKey('btn_manual_verify')), findsNothing);

      await tester.pump(const Duration(milliseconds: 1000));
      expect(submitted, isEmpty, reason: 'cashier gets 1.5 s to see it');
      await tester.pump(const Duration(milliseconds: 600));
      await waitForSubmit(tester);
      expect(submitted.single['payments'][0]['transaction_id'], 'BKX9QW');
    });

    testWidgets('a payment already used at the other counter is not auto-completed here', (tester) async {
      claimedElsewhere = 'fair-laptop';
      await openTender(tester, (_) {});
      PaymentAlertNotifier.instance.add(PaymentAlert(amount: 300, trxId: 'BKX9QW', channel: 'bKash'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1600));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(submitted, isEmpty);
      expect(find.text('Payment BKX9QW was already used at fair-laptop.'), findsOneWidget);
      expect(find.byKey(const ValueKey('btn_manual_verify')), findsOneWidget, reason: 'cashier can still verify by hand');
    });

    testWidgets('wrong amount is ignored; F9 manual verify submits tagged MANUAL', (tester) async {
      await openTender(tester, (_) {});
      PaymentAlertNotifier.instance.add(PaymentAlert(amount: 3000, trxId: 'OTHER', channel: 'bKash'));
      await tester.pump(const Duration(seconds: 2));
      expect(submitted, isEmpty);

      await tester.enterText(find.widgetWithText(TextField, 'Customer TrxID / Last 4 Digits'), '4821');
      await tester.sendKeyEvent(LogicalKeyboardKey.f9);
      await waitForSubmit(tester);
      expect(submitted.single['payments'][0]['transaction_id'], 'MANUAL:4821');
    });

    testWidgets('Audit Pending toggle sells without a TrxID and flags it', (tester) async {
      await openTender(tester, (_) {});
      await tester.ensureVisible(find.byKey(const ValueKey('switch_audit_pending')));
      await tester.tap(find.byKey(const ValueKey('switch_audit_pending')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('btn_manual_verify')));
      await waitForSubmit(tester);
      expect(submitted.single['payments'][0]['transaction_id'], 'AUDIT-PENDING');
    });

    testWidgets('offline backend: sale goes straight to the offline queue', (tester) async {
      final dir = Directory.systemTemp.createTempSync('tillpost_pay_offline_');
      OfflineQueueService.setInstance(OfflineQueueService(storageFile: File('${dir.path}/q.json')));
      addTearDown(() {
        OfflineQueueService.resetInstance();
        dir.deleteSync(recursive: true);
      });
      api.link.value = BackendLink.offline;
      SaleResponse? result;
      await openTender(tester, (r) => result = r);
      await tester.tap(find.byKey(const ValueKey('btn_manual_verify')));
      for (var i = 0; i < 20 && result == null; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(submitted, isEmpty, reason: 'no network attempt while offline');
      expect(result?.isOffline, isTrue);
      expect(OfflineQueueService.instance.pendingCount, 1);
    });
  });
}

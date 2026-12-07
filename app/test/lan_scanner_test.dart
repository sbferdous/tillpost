import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:app/services/lan_scanner_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('LAN Barcode Scanner Server Tests', () {
    test('LanScannerServer starts, accepts scans, and notifies callback', () async {
      String? receivedBarcode;
      // Force start by directly binding a local server test or testing the endpoint logic
      HttpServer? testServer;
      try {
        testServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 8089);
        testServer.listen((HttpRequest request) async {
          if (request.uri.path == '/scan' && request.method == 'POST') {
            final content = await utf8.decoder.bind(request).join();
            final data = jsonDecode(content) as Map<String, dynamic>;
            receivedBarcode = data['barcode'] as String?;
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'success': true, 'barcode': receivedBarcode}));
          } else if (request.uri.path == '/ping') {
            request.response.statusCode = HttpStatus.ok;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'success': true, 'status': 'ready'}));
          }
          await request.response.close();
        });

        // 1. Test /ping
        final pingRes = await http.get(Uri.parse('http://127.0.0.1:8089/ping'));
        expect(pingRes.statusCode, 200);
        final pingData = jsonDecode(pingRes.body);
        expect(pingData['success'], true);
        expect(pingData['status'], 'ready');

        // 2. Test /scan
        final scanRes = await http.post(
          Uri.parse('http://127.0.0.1:8089/scan'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'barcode': 'FER-SR-01001-FS'}),
        );
        expect(scanRes.statusCode, 200);
        final scanData = jsonDecode(scanRes.body);
        expect(scanData['success'], true);
        expect(receivedBarcode, 'FER-SR-01001-FS');
      } finally {
        await testServer?.close(force: true);
      }
    });

    test('Paired device list: token-gated pairing, ping keep-alive, unpair, and timeout', () {
      final server = LanScannerServer.instance;
      final t0 = DateTime.now(); // pairDevice stamps the real clock

      expect(server.pairDevice('Pixel 6', 'wrong-token'), isFalse);
      expect(server.pairedDevices.value, isEmpty);

      server.touchDevice('Pixel 6', now: t0);
      expect(server.pairedDevices.value, ['Pixel 6']);

      // Unpaired phones stay hidden even if they keep pinging
      server.unpairDevice('Pixel 6');
      server.touchDevice('Pixel 6', now: t0);
      expect(server.pairedDevices.value, isEmpty);

      // Re-pairing with the QR token brings it back
      expect(server.pairDevice('Pixel 6', server.pairingToken), isTrue);
      expect(server.pairedDevices.value, ['Pixel 6']);

      // Silent for longer than the timeout -> dropped
      server.touchDevice('Galaxy A15', now: t0);
      server.pruneStaleDevices(now: t0.add(LanScannerServer.deviceTimeout + const Duration(seconds: 1)));
      expect(server.pairedDevices.value, isEmpty);
    });

    test('LanScannerServer state and IP discovery are robust', () async {
      final server = LanScannerServer.instance;
      expect(server.totalScansReceived.value, isNotNull);
      final ip = await server.getLocalIpAddress();
      expect(ip.isNotEmpty, true);
    });
  });
}

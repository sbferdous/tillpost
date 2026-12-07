import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/services/pos_api_service.dart';
import 'package:app/widgets/gateway_control_hub.dart';

const _env = {
  'SMS_GATEWAY_URL': 'http://100.64.0.20:8080/',
  'SMS_GATEWAY_USER': 'sms',
  'SMS_GATEWAY_PASSWORD': 'pw',
  'SMS_WEBHOOK_SIGNING_KEY': 'sign-key-123',
  'TILLPOST_SMS_WEBHOOK_URL': 'https://tillpost-shop.tail1234.ts.net/webhook/sms-payment',
  'TILLPOST_TAILSCALE_HOST': 'tillpost-shop',
  'TILLPOST_TAILSCALE_IP': '100.64.0.1',
};

void main() {
  late List<http.Request> calls;
  late String wahaStatus;
  late bool smsUp;

  http.Client client() => MockClient((req) async {
        calls.add(req);
        final u = req.url.toString();
        if (u.endsWith('/api/method/ping')) return http.Response('{"message":"pong"}', 200);
        if (u == 'http://127.0.0.1:5678/healthz') return http.Response('{"status":"ok"}', 200);
        if (u == 'http://127.0.0.1:3000/api/sessions') {
          return http.Response(jsonEncode([{'name': 'default', 'status': wahaStatus}]), 200);
        }
        if (u == 'http://100.64.0.20:8080/health') {
          return smsUp
              ? http.Response('{"status":"pass"}', 200)
              : http.Response('{"status":"fail","checks":{"battery:level":{"status":"fail"},"connection:status":{"status":"pass"}}}', 503);
        }
        return http.Response('', 404);
      });

  setUp(() {
    calls = [];
    wahaStatus = 'WORKING';
    smsUp = true;
  });

  Future<List<String>> pumpHub(WidgetTester tester, {Map<String, String> env = _env}) async {
    tester.view.physicalSize = const Size(1400, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: GatewayControlHub(
            apiService: PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client()),
            environment: env,
            client: client(),
            openUrl: (u) async => opened.add(u),
          ),
        ),
      ),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    return opened;
  }

  String status(WidgetTester tester, String key) => tester
      .widgetList<Text>(find.descendant(of: find.byKey(ValueKey('hub_status_$key')), matching: find.byType(Text)))
      .single
      .data!;

  testWidgets('shows live status for every service', (tester) async {
    await pumpHub(tester);
    expect(status(tester, 'backend'), endsWith(' ms'));
    expect(status(tester, 'n8n'), 'Operational');
    expect(status(tester, 'waha'), 'WORKING');
    expect(status(tester, 'sms'), 'Online');
    expect(status(tester, 'tailscale'), 'Configured');
    expect(find.text('tillpost-shop'), findsOneWidget);
    expect(find.text('100.64.0.1'), findsOneWidget);
    expect(calls.where((r) => r.url.path == '/health'), hasLength(1));
  });

  testWidgets('cards in a row share one height; the odd last card keeps half width', (tester) async {
    await pumpHub(tester);
    Size size(String k) => tester.getSize(find.byKey(ValueKey('hub_card_$k')));
    Offset at(String k) => tester.getTopLeft(find.byKey(ValueKey('hub_card_$k')));
    expect(size('backend').height, size('n8n').height);
    expect(at('backend').dy, at('n8n').dy);
    expect(size('waha').height, size('sms').height);
    expect(at('waha').dy, at('sms').dy);
    expect(size('listener').height, size('tailscale').height);
    expect(at('listener').dy, at('tailscale').dy);
    expect(size('backend').width, size('n8n').width);
  });

  testWidgets('WAHA waiting for QR and an unreachable phone are flagged', (tester) async {
    wahaStatus = 'SCAN_QR_CODE';
    smsUp = false;
    await pumpHub(tester);
    expect(status(tester, 'waha'), 'SCAN_QR');
    expect(find.textContaining('scan the QR'), findsOneWidget);
    expect(status(tester, 'sms'), 'Unhealthy: battery:level');
  });

  testWidgets('signing key is masked until revealed; buttons open the right pages', (tester) async {
    final opened = await pumpHub(tester);
    expect(find.text('sign-key-123'), findsNothing);
    await tester.tap(find.byTooltip('Show'));
    await tester.pump();
    expect(find.text('sign-key-123'), findsOneWidget);

    for (final k in ['backend', 'n8n', 'waha']) {
      await tester.tap(find.byKey(ValueKey('hub_open_$k')));
    }
    expect(opened, ['http://127.0.0.1:8082/app', 'http://127.0.0.1:5678', 'http://127.0.0.1:3000/dashboard']);
  });

  testWidgets('payment listener card: ready only once the shop SIM is set', (tester) async {
    await pumpHub(tester);
    expect(status(tester, 'listener'), 'Set shop SIM');
    expect(find.text('https://tillpost-shop.tail1234.ts.net/webhook/sms-payment'), findsOneWidget);
    expect(find.textContaining('"sim":"%sim%"'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // fresh hub: the environment is read once per run
    await pumpHub(tester, env: {..._env, 'SMS_PAYMENT_SIM': '2'});
    expect(status(tester, 'listener'), 'Ready');
  });

  testWidgets('without an SMS phone configured the card says so and nothing is called', (tester) async {
    await pumpHub(tester, env: const {});
    expect(status(tester, 'sms'), 'Not set up');
    expect(status(tester, 'listener'), 'Not set up');
    expect(status(tester, 'tailscale'), 'Not set up');
    expect(calls.where((r) => r.url.host == '100.64.0.20'), isEmpty);
  });
}

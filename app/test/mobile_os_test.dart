import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/mobile/mobile_pair_screen.dart';
import 'package:app/screens/mobile/mobile_shell.dart';
import 'package:app/services/counter_discovery.dart';
import 'package:app/services/pairing.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';

Map<String, dynamic> _product(String code, String variant, {double stock = 5}) => {
      'item_code': code,
      'item_name': 'Lawn Three-Piece',
      'item_group': 'Three Piece',
      'selling_price': 2400,
      'stock_available': stock,
      'variant': variant,
    };

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200);

/// Fake shop server: products, sales, shift, and an environment handshake for [env].
PosApiService _api({String env = 'TEST'}) => PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final p = req.url.path;
        if (p.contains('get_environment_info')) {
          return _json({'is_valid_environment': true, 'environment': env, 'server_instance_id': 'shop-1'});
        }
        if (p.contains('get_catalog_snapshot')) {
          return _json({
            'success': true,
            'generated_at': DateTime.now().toIso8601String(),
            'items': [_product('LAWN-M', 'Size: M'), _product('LAWN-L', 'Size: L')],
            'pieces': [],
          });
        }
        if (p.contains('get_products')) {
          return _json({
            'success': true,
            'products': [_product('LAWN-M', 'Size: M'), _product('LAWN-L', 'Size: L')],
            'total_count': 2,
          });
        }
        if (p.contains('get_sales_invoices')) {
          return _json({
            'success': true,
            'invoices': [
              {'name': 'ACC-SINV-2026-00007', 'customer': 'Walk-in Customer', 'customer_name': 'Walk-in Customer',
               'posting_date': '2026-11-07', 'posting_time': '12:30:00', 'grand_total': 2400, 'status': 'Paid',
               'pay': 'Cash + bKash', 'qty': 1}
            ],
            'totals': {'count': 31, 'qty': 40, 'total': 98000, 'returns': -2400, 'outstanding': 0,
                       'by_mode': {'Cash': 60000, 'bKash': 38000}},
            'total_count': 1,
          });
        }
        if (p.contains('get_sales_invoice_detail')) {
          return _json({
            'success': true,
            'invoice': {'name': 'ACC-SINV-2026-00007', 'customer_name': 'Walk-in Customer', 'posting_date': '2026-11-07',
              'posting_time': '12:30:00', 'grand_total': 2400, 'net_total': 2400, 'paid_amount': 2400, 'status': 'Paid',
              'docstatus': 1, 'cashier': 'Mum', 'items': [
                {'item_code': 'LAWN-L', 'item_name': 'Lawn Three-Piece', 'qty': 1, 'rate': 2400, 'amount': 2400}],
              'payments': [{'mode_of_payment': 'Cash', 'amount': 400}, {'mode_of_payment': 'bKash', 'amount': 2000}]},
            'pieces': [{'code': '2000000777', 'item_code': 'LAWN-L', 'piece_no': 1, 'status': 'Sold'}],
            'checks': [],
          });
        }
        if (p.contains('get_pending_products')) {
          return _json({'success': true, 'pending_products': [
            {'item_code': 'PND-1', 'item_name': 'Pending Silk Saree', 'item_group': 'Saree', 'stock_qty': 11, 'valuation_rate': 1800}
          ]});
        }
        return _json({'success': true});
      }),
    );

void main() {
  group('Pairing QR', () {
    test('parses the desktop payload and rejects anything else', () {
      final info = PairingInfo.tryParse(jsonEncode({
        'ip': '192.168.0.5', 'port': 8088, 'token': 'abc', 'server': 'http://tillpost-shop:8000',
        'env': 'PRODUCTION', 'ts': ['tillpost-shop', '100.64.0.7'],
      }))!;
      expect(info.server, 'http://tillpost-shop:8000');
      expect(info.tailscale, ['tillpost-shop', '100.64.0.7']);
      expect(PairingInfo.tryParse(jsonEncode(info.toJson()))!.toJson(), info.toJson());

      expect(PairingInfo.tryParse('https://example.com'), isNull);
      expect(PairingInfo.tryParse(jsonEncode({'ip': '1.2.3.4', 'port': 8088})), isNull, reason: 'token required');
      expect(PairingInfo.tryParse(jsonEncode({'ip': '1.2.3.4', 'port': 1, 'token': 't', 'server': 'not a url'})), isNull);
    });

    test('desktop never hands the phone a loopback backend URL', () {
      final api = PosApiService(
        baseUrl: 'http://127.0.0.1:8000',
        tailscaleHosts: const ['tillpost-shop'],
        client: MockClient((_) async => http.Response('{}', 200)),
      );
      final qr = PairingInfo.fromDesktop(api, lanHost: '192.168.0.5', lanPort: 8088, token: 't');
      expect(qr.server, 'http://tillpost-shop:8000');
      expect(qr.env, 'PRODUCTION');

      final localOnly = PairingInfo.fromDesktop(
        PosApiService(baseUrl: 'http://127.0.0.1:8000', tailscaleHosts: const [], client: MockClient((_) async => http.Response('{}', 200))),
        lanHost: '192.168.0.5', lanPort: 8088, token: 't');
      expect(localOnly.server, isNull);
    });

    testWidgets('scanning the QR switches the server, saves the pairing and returns to the counter', (tester) async {
      final dir = Directory.systemTemp.createTempSync('tillpost_pair_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = PairingStore(File('${dir.path}/pair.json'));
      final api = _api(env: 'TEST');
      PairingInfo? paired;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MobilePairScreen(apiService: api, store: store, cameraSupported: false, onPaired: (i) => paired = i),
        ),
      ));
      final state = tester.state<MobilePairScreenState>(find.byType(MobilePairScreen));

      await tester.runAsync(() => state.handleScan('hello'));
      await tester.pump();
      expect(find.text('That is not a Tillpost pairing code.'), findsOneWidget);
      expect(store.load(), isNull);

      final qr = jsonEncode({'ip': '192.168.0.5', 'port': 8088, 'token': 'tok', 'server': 'http://tillpost-lab:8082',
          'env': 'TEST', 'ts': ['100.64.0.9']});
      await tester.runAsync(() => state.handleScan(qr));
      await tester.pump();
      expect(paired?.token, 'tok');
      // No Tailscale needed: the phone reaches the shop server through the counter that showed the QR.
      expect(api.baseUrl, 'http://192.168.0.5:8088/backend');
      expect(api.requestHeaders['X-Tillpost-Device-Token'], 'tok');
      expect(api.tailscaleHosts, ['100.64.0.9']);
      expect(store.load()?.server, 'http://tillpost-lab:8082');
    });

    testWidgets('a QR whose server reports the wrong environment is refused', (tester) async {
      final dir = Directory.systemTemp.createTempSync('tillpost_pair_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = PairingStore(File('${dir.path}/pair.json'));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: MobilePairScreen(apiService: _api(env: 'TEST'), store: store, cameraSupported: false, onPaired: (_) {}),
        ),
      ));
      final state = tester.state<MobilePairScreenState>(find.byType(MobilePairScreen));
      await tester.runAsync(() => state.handleScan(
          jsonEncode({'ip': '1.2.3.4', 'port': 8088, 'token': 't', 'server': 'http://x:8000', 'env': 'PRODUCTION'})));
      await tester.pump();
      expect(find.textContaining('Could not reach the shop server'), findsOneWidget);
      expect(store.load(), isNull);
    });
  });

  group('Mobile shell', () {
    late Directory dir;
    late CartController cart;

    setUp(() {
      dir = Directory.systemTemp.createTempSync('tillpost_mobile_');
      cart = CartController();
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> pumpShell(WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: MobileShell(
          apiService: _api(),
          cartController: cart,
          store: PairingStore(File('${dir.path}/pair.json')),
          cameraSupported: false,
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('counter without a camera: search leads, empty cart greets; search adds a picked variant', (tester) async {
      await pumpShell(tester);
      expect(find.text('No camera here: search by name or code'), findsOneWidget, reason: 'no empty camera box on a phone without one');
      expect(find.text('Ready for the next customer'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('mobile_search_field')), 'lawn');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('2 variants'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('match_Lawn Three-Piece')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('variant_LAWN-L')));
      await tester.pumpAndSettle();
      expect(cart.items.single.item.itemCode, 'LAWN-L');
      expect(find.text('Pay ৳ 2,400'), findsOneWidget);

      // Repeat add asks first; no silent increments.
      await tester.tap(find.byTooltip('One more'));
      await tester.pumpAndSettle();
      expect(cart.items.single.qty, 1);
      await tester.tap(find.byKey(const ValueKey('btn_confirm_repeat')));
      await tester.pumpAndSettle();
      expect(cart.items.single.qty, 2);
    });

    testWidgets('a paired phone finds the counter on its new Wi-Fi by itself', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final store = PairingStore(File('${dir.path}/pair.json'))
        ..save(const PairingInfo(lanHost: '192.168.0.5', lanPort: 8088, token: 'tok', env: 'TEST'));
      // At the fair: the shop PC (192.168.0.5) is gone, the laptop answers on the hotspot network.
      final discovery = CounterDiscovery(
        client: MockClient((req) async => req.url.host == '10.42.0.7'
            ? http.Response(jsonEncode({'app': 'Tillpost Retail POS'}), 200)
            : throw const SocketException('timeout')),
        prefixes: () async => ['10.42.0.'],
      );
      final api = _api();
      await tester.pumpWidget(MaterialApp(
        home: MobileShell(apiService: api, cartController: cart, store: store, cameraSupported: false, discovery: discovery),
      ));
      for (var i = 0; i < 20 && find.text('Via counter 10.42.0.7').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
      expect(api.baseUrl, 'http://10.42.0.7:8088/backend');
      expect(find.text('Via counter 10.42.0.7'), findsOneWidget);
      expect(store.load()!.lanHost, '10.42.0.7', reason: 'remembered for next time');
      expect(find.byKey(const ValueKey('chip_send_to_pc')), findsNothing, reason: 'no camera on this phone: no scans to send');
    });

    testWidgets('drawer opens Products and Sales; no Shift, Pair or separate add pages in the menu', (tester) async {
      await pumpShell(tester);
      Future<void> open(String page) async {
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('drawer_$page')));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }

      await open('products');
      expect(find.text('2 in stock'), findsNothing);
      expect(find.text('5 in stock'), findsNWidgets(2));

      await open('sales');
      expect(find.text('#00007'), findsOneWidget);
      expect(find.text('Cash + bKash'), findsOneWidget, reason: 'each row says how it was paid');
      // totals cover every matching sale (server), not just the one row loaded
      expect(find.text('31 sales · 40 pcs'), findsOneWidget);
      expect(find.text('৳ 98,000'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('sale_ACC-SINV-2026-00007')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.text('Sold by Mum'), findsOneWidget);
      expect(find.byKey(const ValueKey('piece_2000000777')), findsOneWidget, reason: 'the sticker sold is listed');
      expect(find.text('Paid · bKash'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('btn_pair')), findsNothing, reason: 'Pair with POS only on the Counter');
      expect(find.byKey(const ValueKey('tab_checks')), findsOneWidget, reason: 'Sales to check lives inside Sales');

      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      // owner 3 Dec: Studios and Website come back later; Sales to check is a tab of Sales
      for (final gone in ['shift', 'pair', 'addProduct', 'pending', 'studio', 'website', 'checks']) {
        expect(find.byKey(ValueKey('drawer_$gone')), findsNothing, reason: gone);
      }
    });

    testWidgets('Pair with POS opens on top of the counter and comes back to the same cart', (tester) async {
      await pumpShell(tester);
      await tester.enterText(find.byKey(const ValueKey('mobile_search_field')), 'lawn');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('match_Lawn Three-Piece')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('variant_LAWN-L')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('btn_pair')));
      await tester.pumpAndSettle();
      expect(find.byType(MobilePairScreen), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MobilePairScreen), findsNothing);
      expect(find.text('Pay ৳ 2,400'), findsOneWidget, reason: 'cart untouched');
    });

    testWidgets('Products + opens Add products: a new product or pieces waiting from purchases', (tester) async {
      await pumpShell(tester);
      expect(find.byKey(const ValueKey('fab_add_products')), findsNothing, reason: 'only on Products');
      await tester.tap(find.byTooltip('Open navigation menu'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('drawer_products')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('fab_add_products')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('btn_new_product')), findsOneWidget);
      expect(find.text('Waiting from purchases · 1'), findsOneWidget);
      expect(find.text('Silk Saree'), findsOneWidget);
      expect(find.text('11 pcs'), findsOneWidget);
    });
  });
}

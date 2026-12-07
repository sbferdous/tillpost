import 'dart:convert';
import 'dart:typed_data';

import 'package:app/screens/mobile/price_stickers_page.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/thermal_printer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/bt_print');
  final parts = [Uint8List.fromList([1]), Uint8List.fromList([2]), Uint8List.fromList([3])];

  void fake(Future<Object?> Function(MethodCall c) h) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, h);
  tearDown(() => fake((_) async => null));

  test('Android Bluetooth: one write per product, counted, then a drained close', () async {
    final calls = <String>[];
    fake((c) async => calls.add(c.method));
    final seen = <int>[];
    final r = await ThermalPrinter.sendAndroid('AA:BB:CC:DD:EE:FF', parts, onAccepted: seen.add, channel: channel);
    expect(r.ok, isTrue);
    expect(seen, [1, 2, 3]);
    expect(calls, ['open', 'write', 'write', 'write', 'close']);
  });

  test('Android Bluetooth: a write that fails says how far it got and why', () async {
    var writes = 0;
    fake((c) async {
      if (c.method == 'write' && ++writes == 2) throw PlatformException(code: 'bt', message: 'Broken pipe');
      return null;
    });
    final r = await ThermalPrinter.sendAndroid('AA:BB:CC:DD:EE:FF', parts, channel: channel);
    expect(r.accepted, 1, reason: 'the first product is on paper; the rest is reported as not printed');
    expect(r.error, contains('paper out'));
  });

  test('Android Bluetooth: a printer that cannot be reached prints nothing', () async {
    fake((c) async => c.method == 'open' ? throw PlatformException(code: 'bt', message: 'read failed') : null);
    final r = await ThermalPrinter.sendAndroid('AA:BB:CC:DD:EE:FF', parts, channel: channel);
    expect(r.accepted, 0);
    expect(r.error, contains('is it on, in range and paired'));
  });

  testWidgets('Price stickers: lists the prices in use and prints on this phone\'s own printer', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final asked = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.contains('get_price_sticker_prices')) {
          return _json({'success': true, 'prices': [{'price': 350, 'code': 'P350', 'products': 4, 'in_stock': 12}]});
        }
        if (req.url.path.contains('price_sticker_bytes')) {
          asked.add(jsonDecode(req.body) as Map<String, dynamic>);
          return _json({'success': true, 'job': null, 'size': '38x25', 'count': 12, 'parts': [
            {'item_code': 'P350', 'name': 'Price sticker', 'short': '৳350', 'details': '', 'qty': 12, 'piece_nos': [], 'data': base64Encode([9])},
          ]});
        }
        return _json({'success': false, 'error': 'not mocked'});
      }),
    );
    final before = ThermalPrinter.target;
    ThermalPrinter.target = 'AA:BB:CC:DD:EE:FF'; // this phone has a printer (a test home, not the real one)
    addTearDown(() => ThermalPrinter.target = before);
    final sent = <int>[];
    ThermalPrinter.sendOverride = (p, onAccepted) async {
      sent.add(p.length);
      onAccepted?.call(p.length);
      return SendResult(p.length);
    };
    addTearDown(() => ThermalPrinter.sendOverride = null);

    await tester.pumpWidget(MaterialApp(home: PriceStickersPage(api: api)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('৳ 350'), findsOneWidget);
    expect(find.text('4 products · 12 pcs in stock'), findsOneWidget);
    expect(tester.widget<Text>(find.byKey(const ValueKey('price_qty_350'))).data, '12', reason: 'one per piece in stock');

    await tester.tap(find.byKey(const ValueKey('price_minus_350')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('price_print_350')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(asked.single['qty'], 11);
    expect(asked.single['price'], 350);
    expect(sent, [1], reason: 'sent to this phone\'s printer');
    expect(find.textContaining("this phone's printer"), findsOneWidget);
  });
}

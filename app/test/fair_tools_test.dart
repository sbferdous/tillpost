import 'dart:convert';

import 'package:app/services/pos_api_service.dart';
import 'package:app/services/scan_filter.dart';
import 'package:app/services/sticker_print.dart';
import 'package:app/services/thermal_printer.dart';
import 'package:app/widgets/quick_stock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  test('the hang tag website QR is not a product scan', () {
    expect(isWebLink('https://shop.example.com/'), isTrue);
    expect(isWebLink('www.shop.example.com'), isTrue);
    expect(isWebLink('2000000283'), isFalse);
    expect(isWebLink('FER01291'), isFalse);
  });
  testWidgets('quick stock: add, set to a counted number, and never remove more than there is', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        sent.add(jsonDecode(req.body) as Map<String, dynamic>);
        return _json({'success': true, 'stock_entry_id': 'SE-1'});
      }),
    );
    double? changed;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: QuickStock(api: api, itemCode: 'RING-150', itemName: 'Tasvina Ring 150', stock: 4, buyingPrice: 90, onChanged: (v) => changed = v))));

    Future<void> act(String button, String qty) async {
      await tester.tap(find.byKey(ValueKey(button)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('quick_stock_qty')), qty);
      await tester.tap(find.byKey(const ValueKey('quick_stock_save')));
      await tester.pumpAndSettle();
    }

    await act('quick_stock_add', '3');
    expect(sent.last['purpose'], 'Material Receipt');
    expect(sent.last['items'], [{'item_code': 'RING-150', 'qty': 3.0, 'basic_rate': 90.0}]);
    expect(find.text('In stock: 7'), findsOneWidget);
    expect(changed, 7);

    await act('quick_stock_set', '5'); // counted 5 of the 7
    expect((sent.last['purpose'], (sent.last['items'] as List).single['qty']), ('Material Issue', 2.0));
    expect(find.text('In stock: 5'), findsOneWidget);

    final before = sent.length;
    await act('quick_stock_remove', '9');
    expect(sent.length, before, reason: 'nothing sent: only 5 in stock');
    expect(find.textContaining("you can't remove 9"), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('error_bubble_close')));
    await tester.pump();
  });

  test('phone: prints through the counter it is connected to, never straight to the server', () async {
    Uri? hit;
    Map<String, dynamic>? body;
    final api = PosApiService(
      baseUrl: 'http://192.168.0.106:8088/backend',
      client: MockClient((req) async {
        hit = req.url;
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'success': true, 'printed': 2, 'total': 2}), 200);
      }),
    );
    final r = await api.printOnCounter([{'item_code': 'RING-150', 'qty': 2}], box: true);
    expect(hit.toString(), 'http://192.168.0.106:8088/print');
    expect(body?['box'], true);
    expect(body?['labels'], [{'item_code': 'RING-150', 'qty': 2}]);
    expect(r['printed'], 2);

    final direct = PosApiService(baseUrl: 'http://fedora:8000', client: MockClient((_) async => http.Response('{}', 200)));
    expect(() => direct.printOnCounter([{'item_code': 'X', 'qty': 1}]), throwsA(isA<PosApiException>()));
  });

  test("counter: a phone's print request runs the same tracked job on this printer", () async {
    final calls = <String, Map<String, dynamic>>{};
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.path.split('tillpost.').last;
        calls[m] = req.body.isEmpty ? {} : jsonDecode(req.body) as Map<String, dynamic>;
        if (m == 'thermal.label_bytes') {
          return _json({'success': true, 'job': 'J1', 'size': '38x25', 'count': 2, 'parts': [
            {'item_code': 'RING-150', 'name': 'Tasvina Ring 150', 'short': 'Ring', 'details': '', 'qty': 2, 'piece_nos': [], 'data': base64Encode([1, 2, 3]), 'barcode': 'FER01409'}
          ]});
        }
        return _json({'success': true});
      }),
    );
    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      onAccepted?.call(parts.length);
      return SendResult(parts.length);
    };
    addTearDown(() => ThermalPrinter.sendOverride = null);
    final r = await printForPhone(api, {'labels': [{'item_code': 'RING-150', 'qty': 2}], 'box': true, 'size': '38x25'});
    expect((r['success'], r['printed'], r['total']), (true, 2, 2));
    expect(calls['thermal.label_bytes']?['box'], 1);
    expect((await printForPhone(api, {'labels': []}))['success'], false);
  });

  test('counter: a phone can ask for an exact reprint by sticker number (no new numbers made)', () async {
    final calls = <String>[];
    Map<String, dynamic>? reprintBody;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.path.split('tillpost.').last;
        calls.add(m);
        if (m == 'thermal.reprint_bytes') {
          reprintBody = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'success': true, 'job': 'J2', 'size': '38x25', 'count': 1, 'parts': [
            {'item_code': 'A', 'name': 'A', 'short': 'A', 'details': '', 'qty': 1, 'piece_nos': ['2000000102'], 'data': base64Encode([1, 2]), 'barcode': 'B'}
          ]});
        }
        return _json({'success': true});
      }),
    );
    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      onAccepted?.call(parts.length);
      return SendResult(parts.length);
    };
    addTearDown(() => ThermalPrinter.sendOverride = null);
    final r = await printForPhone(api, {'piece_nos': ['2000000102'], 'labels': []});
    expect((r['success'], r['printed']), (true, 1));
    expect(reprintBody?['piece_nos'], ['2000000102']);
    expect(calls, isNot(contains('thermal.label_bytes')), reason: 'no new piece numbers');
  });
}

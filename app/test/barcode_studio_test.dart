import 'dart:convert';
import 'dart:typed_data';

import 'package:app/screens/products/barcode_studio.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/thermal_printer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// A 1x1 PNG
const _png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==';

Map<String, dynamic> _product(String code, String short,
        {int stock = 5, int inStock = 0, int toSticker = 5, String barcode = 'BC', Map<String, dynamic>? memo, bool saved = true}) =>
    {
      'item_code': code, 'family': 'TMPL-$code', 'item_name': 'MEMO TEXT $short-SL4', 'short': short, 'short_saved': saved, 'details': 'Free Size · White',
      'selling_price': 4500.0, 'buying_price': 2200.0, 'stock': stock.toDouble(), 'barcode': barcode,
      'pieces': {'in_stock': inStock, 'not_printed': 0, 'sold': 0, 'back': 0}, 'to_sticker': toSticker, 'memo': memo,
    };

/// Press Print; if the name check asks about guessed names, print anyway.
Future<void> _printNow(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('btn_print_stickers')));
  await tester.pumpAndSettle();
  if (find.byKey(const ValueKey('name_check_anyway')).evaluate().isNotEmpty) {
    await tester.tap(find.byKey(const ValueKey('name_check_anyway')));
    await tester.pumpAndSettle();
  }
}

/// A fake shop server that records every call.
class _Shop {
  final calls = <String>[];
  final bodies = <String, List<Map<String, dynamic>>>{};
  final lookups = <String, Map<String, dynamic>>{};
  List<Map<String, dynamic>> products = [
    _product('A', 'Royal Grace', toSticker: 8, inStock: 2, stock: 10, memo: {'memo': 'PINV-1', 'supplier_name': 'Gausia Market', 'memo_line': 4, 'memo_date': '2026-11-10'}),
    _product('B', 'Pearl Touch', toSticker: 3, stock: 3, barcode: '', saved: false),
    _product('C', 'Classic Elegance', toSticker: 1, stock: 1),
  ];
  List<Map<String, dynamic>> sizes = [{'size': '38x25', 'gap': 2}, {'size': '45x35', 'gap': 2}];
  var jobSerial = 0;

  http.Response _ok(Map<String, dynamic> m) => http.Response(jsonEncode({'message': {'success': true, ...m}}), 200, headers: {'content-type': 'application/json'});

  Map<String, dynamic> _part(String code, int qty, int start) => {
        'item_code': code, 'name': 'Item $code', 'short': 'Short $code', 'details': 'Free Size', 'qty': qty,
        'piece_nos': [for (var i = 0; i < qty; i++) '${2000000000 + start + i}'], 'data': base64Encode([1, 2, 3]),
      };

  Future<http.Response> handle(http.Request req) async {
    final m = req.url.path.split('tillpost.').last;
    final body = req.method == 'POST' && req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{...req.url.queryParameters};
    calls.add(m);
    bodies.putIfAbsent(m, () => []).add(body);
    switch (m) {
      case 'api.pieces.get_sticker_candidates':
        final q = '${body['search'] ?? ''}';
        final rows = body['memo'] == 'PINV-1'
            ? [products[0], products[1]]
            : q == 'zzz'
                ? [products[2]]
                : products;
        return _ok({'products': rows, 'total_count': rows.length});
      case 'thermal.get_sticker_sizes':
        return _ok({'sizes': sizes});
      case 'thermal.save_sticker_sizes':
        sizes = [for (final s in body['sizes'] as List) Map<String, dynamic>.from(s as Map)];
        return _ok({'sizes': sizes});
      case 'api.pieces.unprinted_jobs':
        return _ok({'jobs': []});
      case 'thermal.label_preview':
        return _ok({'data': _png});
      case 'api.pieces.get_product_trace':
        final code = body['item_code'];
        return _ok({'trace': products.firstWhere((p) => p['item_code'] == code)..['sold_qty'] = 0.0});
      case 'thermal.label_bytes':
        var n = 0;
        final parts = [for (final l in body['labels'] as List) _part('${l['item_code']}', (l['qty'] as num).toInt(), (n += 10))];
        return _ok({'job': 'J${++jobSerial}', 'size': body['size'], 'count': parts.fold<int>(0, (s, p) => s + (p['qty'] as int)), 'parts': parts});
      case 'thermal.reprint_bytes':
        // the stickers that never printed: everything of the job after the first product
        return _ok({'job': body['job'], 'size': '38x25', 'count': 2, 'parts': [_part('B', 2, 30)]});
      case 'api.pieces.confirm_print':
        return _ok({});
      case 'api.pos.lookup_item':
        final hit = lookups[body['barcode']];
        return hit == null ? _ok({'success': false, 'error': 'not found'}) : _ok({'data': {...hit, 'selling_price': 100.0, 'stock_available': 1.0}});
      case 'api.pieces.save_sticker_names':
        return _ok({'saved': (body['names'] as List).length});
      case 'api.purchases.get_purchase_invoices':
        return _ok({'invoices': [{'name': 'PINV-1', 'supplier_name': 'Gausia Market', 'supplier': 'S1', 'posting_date': '2026-11-10', 'grand_total': 11000.0, 'is_return': 0}], 'total_count': 1});
      case 'api.products.get_item_groups':
        return _ok({'item_groups': ['Saree'], 'categories': []});
      case 'api.products.generate_missing_barcodes':
        return _ok({'generated_count': 1});
    }
    return http.Response(jsonEncode({'message': {'success': false, 'error': 'unexpected $m'}}), 200, headers: {'content-type': 'application/json'});
  }
}

void main() {
  late _Shop shop;
  late PosApiService api;
  final sent = <int>[]; // parts the fake printer took

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1500, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: ThemeData.dark(useMaterial3: true), home: Scaffold(body: BarcodeStudio(api: api, onOpenMemo: (_) {}))));
    await tester.pumpAndSettle();
  }

  setUp(() {
    shop = _Shop();
    sent.clear();
    api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient(shop.handle));
    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      for (var i = 1; i <= parts.length; i++) {
        sent.add(i);
        onAccepted?.call(i);
      }
      return SendResult(parts.length);
    };
  });
  tearDown(() => ThermalPrinter.sendOverride = null);

  testWidgets('select shown / unselect shown / clear all, the tray, and ticks surviving a new search', (tester) async {
    await open(tester);
    expect(find.text('Nothing selected'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_select_shown')));
    await tester.pumpAndSettle();
    expect(find.text('3 selected · 3 stickers'), findsOneWidget);
    expect(find.text('Unselect shown'), findsOneWidget, reason: 'the same button now undoes it');
    await tester.tap(find.byKey(const ValueKey('btn_select_shown')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing selected'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    expect(find.text('2 selected · 2 stickers'), findsOneWidget);
    expect(find.byKey(const ValueKey('tray_A')), findsOneWidget);
    tester.widget<InputChip>(find.byKey(const ValueKey('tray_A'))).onDeleted!(); // the chip's own delete
    await tester.pumpAndSettle();
    expect(find.text('1 selected · 1 stickers'), findsOneWidget, reason: 'removed from the tray = unticked');

    // search for something else: the list changes, the tick stays
    await tester.enterText(find.byKey(const ValueKey('studio_search')), 'zzz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('studio_row_C')), findsOneWidget);
    expect(find.byKey(const ValueKey('studio_row_B')), findsNothing);
    expect(find.text('1 selected · 1 stickers'), findsOneWidget);
    expect(find.byKey(const ValueKey('tray_B')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_clear_all')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing selected'), findsOneWidget);
  });

  testWidgets('tapping a row shows its sticker and full details (supplier, memo, SL, stickers)', (tester) async {
    await open(tester);
    expect(shop.bodies['thermal.label_preview']!.last['item_code'], 'A', reason: 'the first product is shown at once');
    await tester.tap(find.byKey(const ValueKey('studio_row_B')));
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.label_preview']!.last, {'item_code': 'B', 'size': '38x25'});
    expect(shop.bodies['api.pieces.get_product_trace']!.last['item_code'], 'B');
    expect(find.text('none (listed without a purchase memo)'), findsOneWidget);
    expect(find.text('guess'), findsOneWidget, reason: 'B has no saved sticker name');

    await tester.tap(find.byKey(const ValueKey('studio_row_A')));
    await tester.pumpAndSettle();
    expect(find.text('Gausia Market'), findsWidgets);
    expect(find.textContaining('PINV-1'), findsWidgets);
    expect(find.text('SL4'), findsOneWidget);
    expect(find.text('2 in stock'), findsOneWidget, reason: 'stickers made');
    expect(find.byKey(const ValueKey('facts_open_memo')), findsOneWidget);
  });

  testWidgets("'Fill what's missing' sets each ticked product to the pieces without a piece sticker", (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    expect(find.text('2 products · 2 stickers on 38×25 mm'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('btn_fill_missing')));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('copies_A'))).data, '8');
    expect(tester.widget<Text>(find.byKey(const ValueKey('copies_B'))).data, '3');
    expect(find.text('2 products · 11 stickers on 38×25 mm'), findsOneWidget);
  });

  testWidgets('a clean print: tracked job, every product confirmed, selection cleared', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copies_plus_A')));
    await tester.pumpAndSettle();
    await _printNow(tester);

    final job = shop.bodies['thermal.label_bytes']!.single;
    expect((job['track'], job['size']), (1, '38x25'));
    expect(job['labels'], [
      {'item_code': 'A', 'qty': 2},
      {'item_code': 'B', 'qty': 1}
    ]);
    expect(find.textContaining('Printed 3 sticker(s)'), findsOneWidget);
    expect(shop.bodies['api.pieces.confirm_print']!.expand((b) => b['piece_nos'] as List).length, 3, reason: 'every sticker confirmed');
    expect(find.text('Nothing selected'), findsOneWidget, reason: 'a finished job clears the ticks');
  });

  testWidgets('scan to print: an old piece sticker reprints itself; a product barcode prints one new sticker', (tester) async {
    await open(tester);
    shop.lookups['2000000147'] = {'item_code': 'A', 'item_name': 'Royal Grace', 'piece_no': '2000000147'};
    shop.lookups['FER01409'] = {'item_code': 'C', 'item_name': 'Classic Elegance'};
    await tester.enterText(find.byKey(const ValueKey('scan_to_print')), '2000000147');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.reprint_bytes']!.single['piece_nos'], ['2000000147'], reason: 'same number, no new piece');
    expect(shop.bodies['thermal.label_bytes'], isNull);

    await tester.enterText(find.byKey(const ValueKey('scan_to_print')), 'FER01409');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.label_bytes']!.single['labels'], [{'item_code': 'C', 'qty': 1}]);
    expect(find.byKey(const ValueKey('scan_to_print')), findsOneWidget);
    expect(find.textContaining('✓ Classic Elegance'), findsOneWidget, reason: 'the scan shows what it was');
    expect(find.textContaining('✓ Royal Grace'), findsOneWidget);
    expect(find.textContaining('sticker 2000000147'), findsOneWidget);
  });

  testWidgets('a guessed sticker name is checked before printing; saved names go to the shop first', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_print_stickers')));
    await tester.pumpAndSettle();
    expect(find.text('Check the name on these stickers'), findsOneWidget);
    expect(find.byKey(const ValueKey('name_check_TMPL-B')), findsOneWidget, reason: 'only B is a guess');
    expect(find.byKey(const ValueKey('name_check_TMPL-A')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('name_check_TMPL-B')), 'Pearl Touch Saree');
    await tester.tap(find.byKey(const ValueKey('name_check_save')));
    await tester.pumpAndSettle();
    final i = shop.calls.indexWhere((c) => c.contains('save_sticker_names'));
    expect(i, greaterThanOrEqualTo(0));
    expect(shop.calls.indexWhere((c) => c.contains('label_bytes')), greaterThan(i), reason: 'names saved before the stickers are made');
  });

  testWidgets('box sticker: asks for the product barcode (no piece numbers), and only then', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('box_sticker')));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('btn_fill_missing'))).onPressed, isNull,
        reason: "a box sticker isn't one per piece");
    await _printNow(tester);
    expect(shop.bodies['thermal.label_bytes']!.single['box'], 1);

    await tester.tap(find.byKey(const ValueKey('box_sticker')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    await _printNow(tester);
    expect(shop.bodies['thermal.label_bytes']!.last.containsKey('box'), isFalse, reason: 'switched off: normal piece stickers');
  });

  testWidgets('a print that stops: what printed, what is uncertain, what is not; then Print the rest', (tester) async {
    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      onAccepted?.call(1);
      return const SendResult(1, 'the printer stopped taking data (paper out, cover open or printer off?)');
    };
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('pick_A')));
    await tester.tap(find.byKey(const ValueKey('pick_B')));
    await tester.pumpAndSettle();
    await _printNow(tester);

    expect(find.textContaining('Stopped after 0 of 2 stickers'), findsOneWidget);
    expect(find.textContaining('stopped taking data'), findsOneWidget);
    expect(find.byKey(const ValueKey('run_uncertain')), findsOneWidget, reason: 'the one the printer accepted last may or may not be on paper');
    expect(find.textContaining('Short A'), findsWidgets);
    expect(find.byKey(const ValueKey('run_not_printed')), findsOneWidget);
    expect(find.text('2 selected · 2 stickers'), findsOneWidget, reason: 'a failed job keeps the ticks');

    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      onAccepted?.call(parts.length);
      return SendResult(parts.length);
    };
    await tester.tap(find.byKey(const ValueKey('btn_print_rest')));
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.reprint_bytes']!.single['job'], 'J1', reason: 'the rest of the SAME job: same piece numbers, no new ones');
    expect(find.textContaining('Printed 2 sticker(s)'), findsOneWidget);
  });

  testWidgets('a big batch asks first; cancelling prints nothing', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('btn_select_shown')));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byKey(const ValueKey('all_copies_plus')));
    }
    await tester.pumpAndSettle();
    expect(find.text('3 products · 15 stickers on 38×25 mm'), findsOneWidget);
    await _printNow(tester);
    expect(find.text('Print this many stickers?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(shop.calls.contains('thermal.label_bytes'), isFalse);
  });

  testWidgets('add a size: checked against the roll limits, saved on the shop, then a chip', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('btn_manage_sizes')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('size_w')), '60');
    await tester.pumpAndSettle();
    expect(find.textContaining('Width must be 20–48 mm'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('btn_add_size'))).onPressed, isNull);

    await tester.enterText(find.byKey(const ValueKey('size_w')), '30');
    await tester.enterText(find.byKey(const ValueKey('size_h')), '20');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_add_size')));
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.save_sticker_sizes']!.single['sizes'].map((s) => s['size']), ['38x25', '45x35', '30x20']);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sticker_size_30x20')));
    await tester.pumpAndSettle();
    expect(shop.bodies['thermal.label_preview']!.last['size'], '30x20');
  });

  testWidgets('select a whole memo: its products are listed and ticked', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const ValueKey('btn_pick_memo')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('memo_PINV-1')));
    await tester.pumpAndSettle();
    expect(shop.bodies['api.pieces.get_sticker_candidates']!.last['memo'], 'PINV-1');
    expect(find.text('2 selected · 2 stickers'), findsOneWidget);
    expect(find.byKey(const ValueKey('memo_chip')), findsOneWidget);
  });
}

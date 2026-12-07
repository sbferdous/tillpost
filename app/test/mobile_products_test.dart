import 'dart:convert';
import 'dart:io';

import 'package:app/screens/mobile/mobile_products_view.dart';
import 'package:app/services/catalog_store.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/widgets/motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200);

Map<String, dynamic> _item(String code, String name, double price, double stock, String supplier) => {
      'item_code': code, 'item_name': name, 'item_group': 'Saree', 'selling_price': price, 'buying_price': price / 2,
      'stock_available': stock, 'barcodes': [], 'variant': 'Size: Free Size · Colour: White', 'supplier_name': supplier,
      'memo_no': 'PINV-$code',
    };

final _snapshot = {
  'success': true,
  'generated_at': DateTime.now().toIso8601String(),
  'items': [ // newest first, as the server sends them
    _item('B', 'Banarasi Saree', 9000, 1, 'Moloy'),
    _item('J', 'Jamdani Saree', 4500, 3, 'Jaganeswar & Co'),
    _item('C', 'Cotton Saree', 1200, 0, 'Jaganeswar & Co'),
  ],
  'pieces': [{'code': '2000000001', 'item_code': 'J', 'piece_no': 1}],
};

PosApiService _api() => PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final p = req.url.path;
        final code = req.url.queryParameters['barcode'] ?? req.url.queryParameters['code'] ?? '';
        if (p.contains('get_catalog_snapshot')) return _json(_snapshot);
        if (p.contains('lookup_item')) {
          if (code == '2000000009') {
            return _json({'success': false, 'already_sold': true, 'error': 'Already sold',
              'piece': {'item_code': 'J', 'item_name': 'Jamdani Saree', 'piece_no': 9, 'sales_invoice': 'SINV-9', 'paid': 4500}});
          }
          return _json({'success': true, ..._item('J', 'Jamdani Saree', 4500, 3, '')..remove('variant')});
        }
        if (p.contains('scan_piece')) {
          return _json({'success': true, 'piece': {'piece_no': 1, 'supplier_name': 'Jaganeswar & Co', 'purchase_invoice': 'PINV-J',
            'memo_line': 4, 'status': code == '2000000009' ? 'Sold' : 'In stock'}});
        }
        return _json({'success': false, 'error': 'not mocked: $p'});
      }),
    );

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('products_test');
    CatalogStore.setInstance(CatalogStore(file: File('${dir.path}/catalog.json')));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester, Widget w) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: w)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  List<String> order(WidgetTester tester) => [
        for (final e in tester.widgetList(find.byWidgetPredicate((w) => w is Pressable && '${w.key}'.contains('product_'))))
          '${e.key}'.replaceAll(RegExp(r"[^A-Z]"), ''),
      ];

  testWidgets('lists the phone copy newest first; sorts, searches supplier/memo, filters stock', (tester) async {
    await pump(tester, MobileProductsView(apiService: _api(), cameraSupported: false));
    expect(order(tester), ['B', 'J', 'C'], reason: 'newest first, downloaded on open');
    expect(find.text('3 products · 4 pcs'), findsOneWidget);
    expect(find.text('Free Size · White'), findsNWidgets(3), reason: 'size/colour on the row');
    expect(find.text('Jaganeswar & Co'), findsNWidgets(2), reason: 'supplier on its own line');

    await tester.tap(find.byKey(const ValueKey('products_sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sort_priceLow')));
    await tester.pumpAndSettle();
    expect(order(tester), ['C', 'J', 'B']);

    await tester.enterText(find.byKey(const ValueKey('mobile_products_search')), 'jaganeswar');
    await tester.pump(const Duration(milliseconds: 200));
    expect(order(tester), ['C', 'J'], reason: 'supplier is searchable');

    await tester.tap(find.byKey(const ValueKey('chip_in')));
    await tester.pumpAndSettle();
    expect(order(tester), ['J'], reason: 'sold out hidden');
  });

  testWidgets('a scanned sticker opens its product with the check and print together', (tester) async {
    final api = _api();
    await api.refreshCatalog();
    late BuildContext ctx;
    await pump(tester, Builder(builder: (c) => (ctx = c, const SizedBox()).$2));

    openProductBySticker(ctx, api, '2000000001');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('On the shelf, OK to sell'), findsOneWidget);
    expect(find.text('Supplier: Jaganeswar & Co'), findsOneWidget);
    expect(find.text('Free Size · White'), findsOneWidget, reason: 'size/colour filled from the phone copy');
    expect(find.byKey(const ValueKey('phone_print')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    openProductBySticker(ctx, api, '2000000009');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('This piece was sold'), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_take_back')), findsOneWidget);
  });
}

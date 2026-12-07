import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/products_screen.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('catalog: one card per product, a chip per size/colour; the panel shows size and buying price', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic> piece(String code, String variant, double stock) => {
          'item_code': code, 'item_name': 'Moslin Cotton Chondri', 'item_group': '2 Piece', 'variant': variant,
          'variant_of': '', 'stock_available': stock, 'selling_price': 1800.0, 'buying_price': 950.0, 'uom': 'Nos', 'barcode': 'FER$code',
          'supplier_name': 'Gausia Market', 'memo_no': 'ACC-PINV-2026-00258',
        };
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        return switch (m) {
          'get_products' => _json({'success': true, 'total_count': 4, 'products': [
              piece('M1', 'Size: Large · Colour: Pink · Quality: Standard', 2),
              piece('M2', 'Size: Extra Large · Colour: Pink', 0),
              piece('M3', 'Size: 2XL · Colour: Red', 4),
              {'item_code': 'SAR-1', 'item_name': 'Jamdani Saree', 'item_group': 'Saree', 'variant': '', 'variant_of': '',
               'stock_available': 1.0, 'selling_price': 6000.0, 'buying_price': 0.0, 'uom': 'Nos', 'barcode': ''},
            ]}),
          'get_product_detail' => _json({'success': true, 'product': {'item_code': req.url.queryParameters['item_code'], 'item_name': 'Moslin Cotton Chondri',
              'item_group': '2 Piece', 'selling_price': 1800.0, 'stock_available': 2.0, 'barcode': 'FERM1', 'warehouses_stock': []}}),
          _ => _json({'success': true, 'data': [], 'categories': [], 'item_groups': [], 'products': [], 'items': []}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProductsScreen(apiService: api))));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('family_2 Piece|moslin cotton chondri')), findsOneWidget, reason: 'one card, not three rows');
    expect(find.byWidgetPredicate((w) => w.key is ValueKey<String> && '${(w.key as ValueKey<String>).value}'.startsWith('family_')), findsNWidgets(2));
    expect(find.text('3 sizes/colours'), findsOneWidget);
    expect(find.text('6 in stock'), findsOneWidget, reason: 'the whole product');
    expect(find.byKey(const ValueKey('piece_M1')), findsOneWidget);
    expect(find.textContaining('Large · Pink'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('piece_M1')));
    await tester.pumpAndSettle();
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('Large'), findsOneWidget);
    expect(find.text('Pink'), findsOneWidget);
    expect(find.text('Bought for'), findsOneWidget);
    expect(find.text('৳ 950'), findsOneWidget);
    expect(find.text('Profit per piece'), findsOneWidget);

    // who gave it to us, and on which memo: on the card and in the panel
    expect(find.byKey(const ValueKey('source_M1')), findsOneWidget);
    expect(find.text('Gausia Market · ACC-PINV-2026-00258'), findsOneWidget);
    expect(find.text('No supplier memo'), findsOneWidget, reason: 'the saree was listed without a purchase memo');
    expect(find.text('Supplier'), findsOneWidget);
    expect(find.text('Gausia Market'), findsOneWidget);
    expect(find.text('Purchase memo'), findsOneWidget);
    expect(find.text('ACC-PINV-2026-00258'), findsOneWidget);
  });

  testWidgets('convert: 1 of a product into 2 new pieces, cost shared, stickers retired on the server', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? sent;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'allocate_pending_product') {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'success': true, 'variants': [], 'converted_pieces': ['2000000101']});
        }
        return switch (m) {
          'get_products' => _json({'success': true, 'total_count': 1, 'products': [
              {'item_code': 'JAM-TEA', 'item_name': 'Mixd Jamdani Sharee - Teal Blue - Free Size - Standard', 'item_group': 'Saree',
               'variant': '', 'variant_of': '', 'stock_available': 1.0, 'selling_price': 1300.0, 'buying_price': 600.0, 'uom': 'Nos', 'barcode': 'FER1'},
            ]}),
          'get_product_detail' => _json({'success': true, 'product': {'item_code': 'JAM-TEA', 'item_name': 'Mixd Jamdani Sharee - Teal Blue - Free Size - Standard',
              'item_group': 'Saree', 'selling_price': 1300.0, 'buying_price': 600.0, 'stock_available': 1.0, 'barcode': 'FER1', 'warehouses_stock': []}}),
          _ => _json({'success': true, 'data': [], 'categories': [], 'item_groups': [], 'products': [], 'items': [], 'sizes': []}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ProductsScreen(apiService: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Mixd Jamdani').first);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('convert_product')));
    await tester.pumpAndSettle();
    expect(find.text('Convert product'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Qty'), '2');
    await tester.enterText(find.byKey(const ValueKey('convert_reason')), 'cut into two 1-pieces');
    await tester.pump();
    expect(find.text('Uses 1 → 2 new pieces · cost ৳300 each'), findsOneWidget);

    // The saree's own family name is refused: the new product would land inside the saree family.
    await tester.enterText(find.byKey(const ValueKey('alloc_product_name')), 'Mixd Jamdani Sharee');
    await tester.tap(find.text('Convert'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Give the new product its own name'), findsOneWidget);
    expect(sent, isNull);
    await tester.enterText(find.byKey(const ValueKey('alloc_product_name')), 'Mixd Jamdani 1 Piece');

    await tester.tap(find.text('Convert'));
    await tester.pumpAndSettle();
    expect(sent?['pending_item_code'], 'JAM-TEA');
    expect(sent?['template_name'], 'Mixd Jamdani 1 Piece');
    expect(sent?['convert'], 1);
    expect(sent?['source_qty'], 1.0);
    expect(sent?['reason'], 'cut into two 1-pieces');
    final rows = (sent?['allocations'] as List).cast<Map<String, dynamic>>();
    expect(rows.single['qty'], 2.0);
    expect(rows.single.containsKey('buying_price'), isFalse, reason: 'the server shares the real cost');
    expect(find.text('Convert product'), findsNothing, reason: 'closed after converting');
  });
}

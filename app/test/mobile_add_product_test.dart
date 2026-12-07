import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/mobile/mobile_add_product.dart';
import 'package:app/screens/mobile/mobile_pending_pieces.dart';
import 'package:app/services/colour_names.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  test('colour names: the nearest shop name, judged the way eyes see it', () {
    expect(nearestColours(0x6E, 0x14, 0x23).first.$1, 'Maroon');
    expect(nearestColours(0x1E, 0x80, 0x7F).first.$1, 'Teal');
    expect(nearestColours(0x8E, 0x90, 0x95).first.$1, 'Grey');
    expect(nearestColours(0x2F, 0x9B, 0x45).first.$1, 'Green');
    expect(nearestColours(250, 250, 250).first.$1, 'White');
  });

  test('locking white removes a yellow bulb tint', () {
    const bulbWhite = (250.0, 235.0, 190.0);
    final (r, g, b) = whiteBalanced(200, 188, 152, bulbWhite);
    expect((r - b).abs(), lessThan(8), reason: 'a white-ish patch under the bulb reads neutral again');
    expect(whiteBalanced(10, 20, 30, null), (10, 20, 30));
  });

  test('camera YUV converts to RGB', () {
    expect(yuvToRgb(128, 128, 128), (128, 128, 128));
    final (r, _, b) = yuvToRgb(80, 110, 200);
    expect(r, greaterThan(b), reason: 'high V = red-ish');
  });

  testWidgets('phone add product: one product per size, shelf count goes in as stock, camera colour fills in', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final posts = <Map<String, dynamic>>[];
    var n = 0;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method == 'POST') posts.add({'m': m, ...jsonDecode(req.body) as Map<String, dynamic>});
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Saree', 'Three Piece'],
              'attributes': {'Colour': [{'value': 'Red'}, {'value': 'Teal'}], 'Quality': [{'value': 'Standard'}]},
              'category_sizes': {'Three Piece': ['M', 'L', 'XL'], 'Saree': ['Free Size']},
            }),
          'create_product' => _json({'success': true, 'product': {'item_code': 'FER-${++n}'}}),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: MobileAddProductView(apiService: api, pickColour: (_) async => 'Dusty rose')),
    ));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('ap_name')), 'Cotton 3 Piece');
    await tester.tap(find.text('Three Piece'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ap_camera')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Dusty rose'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ap_size_add_M')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_M')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_L')));
    await tester.enterText(find.byKey(const ValueKey('ap_buy')), '900');
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '1500');
    await tester.ensureVisible(find.byKey(const ValueKey('vat_7.5')));
    await tester.tap(find.byKey(const ValueKey('vat_7.5')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next')));
    await tester.pumpAndSettle();

    final created = posts.where((p) => p['m'] == 'create_product').toList();
    expect(created.map((p) => p['attributes']['Size']), ['M', 'L']);
    expect(created.first['attributes']['Colour'], 'Dusty rose');
    expect(created.first['item_group'], 'Three Piece');
    expect(created.first['selling_price'], 1500);
    expect(created.first['vat_rate'], 7.5);
    final stock = posts.where((p) => p['m'] == 'create_stock_entry').toList();
    expect(stock.map((p) => (p['items'] as List).single['qty']), [2, 1]);
    expect((stock.first['items'] as List).single['basic_rate'], 900);
    // the list scrolls (Fabric chips sit above): look past the visible part
    expect(find.byKey(const ValueKey('ap_done'), skipOffstage: false), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Cotton 3 Piece', skipOffstage: false), findsOneWidget, reason: '"add next colour" keeps the name');
  });

  testWidgets('no name typed: the built title (fabric + category, design) becomes the name', (tester) async {
    tester.view.physicalSize = const Size(420, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final posts = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method == 'POST') posts.add({'m': m, ...jsonDecode(req.body) as Map<String, dynamic>});
        return switch (m) {
          'get_product_meta' => _json({'success': true, 'item_groups': ['Saree'], 'attributes': {}, 'category_sizes': {'Saree': ['Free Size']}}),
          'create_product' => _json({'success': true, 'product': {'item_code': 'FER-1'}}),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Saree'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ap_fabric_Jamdani')));
    await tester.enterText(find.byKey(const ValueKey('ap_design')), 'Mesi Khali');
    await tester.tap(find.byKey(const ValueKey('ap_size_add_Free Size')));
    await tester.enterText(find.byKey(const ValueKey('ap_buy')), '900');
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '1500');
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save')));
    await tester.tap(find.byKey(const ValueKey('ap_save')));
    await tester.pumpAndSettle();
    final created = posts.where((p) => p['m'] == 'create_product').toList();
    expect(created, hasLength(1));
    expect(jsonEncode(created.single), contains('Jamdani Saree Mesi Khali'));
  });

  testWidgets('other size: a typed pant size joins the list (44 → "44 inch") and is counted', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? added;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Pant'],
              'attributes': {'Colour': [], 'Quality': []},
              'category_sizes': {'Pant': ['30 inch', '32 inch']},
            }),
          'add_size_to_category_profile' => () {
              added = jsonDecode(req.body) as Map<String, dynamic>;
              return _json({'success': true, 'added_size': '44 inch', 'sizes': [{'value': '30 inch'}, {'value': '32 inch'}, {'value': '44 inch'}]});
            }(),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pant'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('ap_other_size')));
    await tester.tap(find.byKey(const ValueKey('ap_other_size')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ap_other_size_text')), '44');
    await tester.tap(find.byKey(const ValueKey('ap_other_size_ok')));
    await tester.pumpAndSettle();

    expect(added, {'category': 'Pant', 'size_value': '44 inch'});
    expect(find.text('44 inch'), findsOneWidget, reason: 'a new size row');
    expect(find.descendant(of: find.ancestor(of: find.text('44 inch'), matching: find.byType(Row)).first, matching: find.text('1')), findsOneWidget,
        reason: 'one piece already counted in the new size');
  });

  testWidgets('same product again: a colour/size the shop has gets the pieces, a new size is added', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final posts = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method == 'POST') posts.add({'m': m, ...jsonDecode(req.body) as Map<String, dynamic>});
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Pant'],
              'attributes': {'Colour': [{'value': 'Sky'}], 'Quality': [{'value': 'Standard'}]},
              'category_sizes': {'Pant': ['34 inch', '36 inch']},
            }),
          'get_listing_hints' => _json({'success': true, 'names': ['Plazo Jeans']}),
          'get_products' => _json({'success': true, 'total_count': 2, 'products': [
              {'item_code': 'PJ-SKY-36', 'item_name': 'Plazo Jeans', 'item_group': 'Pant', 'variant': 'Size: 36 inch · Colour: Sky · Quality: Standard', 'stock_available': 1.0, 'selling_price': 1200.0},
              {'item_code': 'PJ-SKY', 'item_name': 'Plazo Jeans', 'item_group': 'Pant', 'variant': 'Colour: Sky · Quality: Standard', 'stock_available': 1.0, 'selling_price': 1200.0},
            ]}),
          'create_product' => _json({'success': true, 'product': {'item_code': 'PJ-SKY-34'}}),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pant'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ap_name')), 'Plazo Jeans');
    await tester.pump();
    expect(find.byKey(const ValueKey('ap_exists')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('ap_colour')), 'Sky');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_size_add_36 inch')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_36 inch')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_36 inch')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_34 inch')));
    await tester.enterText(find.byKey(const ValueKey('ap_buy')), '800');
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '1200');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next')));
    await tester.pumpAndSettle();

    final created = posts.where((p) => p['m'] == 'create_product').toList();
    expect(created.map((p) => p['attributes']['Size']), ['34 inch'], reason: 'only the new size becomes a product');
    final stock = [for (final p in posts.where((p) => p['m'] == 'create_stock_entry')) (p['items'] as List).single];
    expect(stock.map((i) => (i['item_code'], i['qty'])), [('PJ-SKY-36', 2), ('PJ-SKY-34', 1)]);
  });

  testWidgets('supplier: the chosen supplier goes on the saved pieces and its code is shown', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final posts = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method == 'POST') posts.add({'m': m, ...jsonDecode(req.body) as Map<String, dynamic>});
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Kurti'],
              'attributes': {'Colour': [], 'Quality': []},
              'category_sizes': {'Kurti': ['M']},
            }),
          'get_supplier_choices' => _json({'success': true, 'suppliers': [{'name': 'Gausia Market', 'label': 'Gausia Market', 'code': 'GM'}]}),
          'create_product' => _json({'success': true, 'product': {'item_code': 'FER-K-M'}}),
          'set_items_supplier' => _json({'success': true, 'supplier': 'Gausia Market', 'code': 'GM'}),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('ap_name')), 'Lawn Kurti');
    await tester.tap(find.text('Kurti'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ap_supplier_Gausia Market')));
    await tester.ensureVisible(find.byKey(const ValueKey('ap_size_add_M')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_M')));
    await tester.enterText(find.byKey(const ValueKey('ap_buy')), '500');
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '900');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next')));
    await tester.pumpAndSettle();

    final stamp = posts.singleWhere((p) => p['m'] == 'set_items_supplier');
    expect(stamp['item_codes'], ['FER-K-M']);
    expect(stamp['supplier'], 'Gausia Market');
    expect(find.textContaining('supplier code GM'), findsOneWidget);
  });

  testWidgets('phone pending pieces: memo pieces are split into sizes and colours, never more than were bought', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final allocs = <Map<String, dynamic>>[];
    var left = 5;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Saree', 'Three Piece'],
              'attributes': {'Colour': [{'value': 'Red'}, {'value': 'Teal'}]},
              'category_sizes': {'Three Piece': ['M', 'L', 'XL'], 'Saree': ['Free Size']},
            }),
          'get_pending_products' => _json({
              'success': true,
              'pending_products': [
                if (left > 0)
                  {'item_code': 'PEND-1', 'item_name': 'Pending Cotton 3 Piece', 'item_group': 'Three Piece', 'stock_qty': left, 'valuation_rate': 900, 'creation': '2026-11-11 14:00:00'},
              ],
            }),
          'allocate_pending_product' => () {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              allocs.add(body);
              left -= (body['allocations'] as List).fold<int>(0, (a, x) => a + (x['qty'] as num).toInt());
              return _json({'success': true});
            }(),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobilePendingPiecesView(apiService: api))));
    await tester.pumpAndSettle();
    expect(find.text('5 pcs'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pending_PEND-1')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Cotton 3 Piece'), findsOneWidget, reason: 'name comes from the memo');
    expect(find.widgetWithText(TextField, '900'), findsOneWidget, reason: 'buying price comes from the memo');
    expect(find.byKey(const ValueKey('vat_7.5')), findsNothing);

    // Red: 2 × M, 1 × L
    await tester.enterText(find.byKey(const ValueKey('ap_colour')), 'Red');
    for (final s in ['M', 'M', 'L']) {
      await tester.tap(find.byKey(ValueKey('ap_size_add_$s')));
    }
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '1500');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next')));
    await tester.pumpAndSettle();
    expect(allocs.single['pending_item_code'], 'PEND-1');
    expect(allocs.single['template_name'], 'Cotton 3 Piece');
    expect(allocs.single.containsKey('item_group'), isFalse, reason: 'category unchanged');
    final lines = allocs.single['allocations'] as List;
    expect(lines.map((l) => '${l['size']}/${l['colour']}/${l['qty']}/${l['selling_price']}/${l['buying_price']}'), ['M/Red/2/1500.0/900.0', 'L/Red/1/1500.0/900.0']);
    expect(find.textContaining('2 of 5 pieces left'), findsOneWidget);

    // Asking for more than is left is refused before anything is sent.
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('ap_size_add_XL')));
    }
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save')));
    await tester.tap(find.byKey(const ValueKey('ap_save')));
    await tester.pumpAndSettle();
    expect(find.text('Only 2 pieces are left on this memo.'), findsOneWidget);
    expect(allocs, hasLength(1));

    // Teal: the last 2 → everything sorted, back to an empty list.
    await tester.tap(find.byIcon(Icons.remove_circle_outline).last);
    await tester.enterText(find.byKey(const ValueKey('ap_colour')), 'Teal');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('ap_save')));
    await tester.pumpAndSettle(const Duration(seconds: 2));
    expect(allocs, hasLength(2));
    expect(find.text('Nothing waiting — every piece is sorted.'), findsOneWidget);
  });

  testWidgets('fast listing: suggested name and price, "No size" count, unknown buying price asks the cost share once', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final created = <Map<String, dynamic>>[], stock = <Map<String, dynamic>>[];
    double? savedPct;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        final body = req.method == 'POST' ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{};
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Saree', 'Three Piece'],
              'attributes': {'Colour': [{'value': 'Red'}]},
              'category_sizes': {'Three Piece': ['M', 'L'], 'Saree': ['Free Size']},
            }),
          'get_listing_hints' => _json({
              'success': true,
              'names': req.url.queryParameters['item_group'] == 'Three Piece' ? ['Cotton 3 Piece', 'Lawn 3 Piece'] : [],
              'prices': [1200, 1800],
              'cost_pct': savedPct,
            }),
          'save_cost_estimate' => _json({'success': true, 'cost_pct': savedPct = (body['pct'] as num).toDouble()}),
          'create_product' => () {
              created.add(body);
              return _json({'success': true, 'product': {'item_code': 'FER-${created.length}'}});
            }(),
          'create_stock_entry' => () {
              stock.add(body);
              return _json({'success': true});
            }(),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api))));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Three Piece'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ap_name_hint_Lawn 3 Piece')));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'Lawn 3 Piece'), findsOneWidget);
    await tester.tap(find.text('Printed'));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_none'))); // size not written on it
    await tester.tap(find.byKey(const ValueKey('ap_size_add_none')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_M')));
    await tester.ensureVisible(find.byKey(const ValueKey('ap_price_1800')));
    await tester.tap(find.byKey(const ValueKey('ap_price_1800')));
    await tester.pump();
    expect(find.widgetWithText(TextField, '1,800'), findsOneWidget);

    // Buying price left empty: asked once, saved for the shop.
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cost_pct_60')));
    await tester.pumpAndSettle();
    expect(savedPct, 60);
    expect(created.map((p) => (p['attributes'] as Map)['Size']), [null, 'M'], reason: 'No size = no Size attribute');
    expect(created.first['attributes']['Colour'], 'Printed');
    expect(created.first['buying_price'], 1080, reason: '60% of 1,800');
    expect(stock.map((p) => (p['items'] as List).single['qty']), [2, 1]);
    expect(find.text('Listed this visit: 2 products · 3 pieces'), findsOneWidget);

    // Next colour: not asked again.
    await tester.tap(find.byKey(const ValueKey('ap_size_add_L')));
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save')));
    await tester.tap(find.byKey(const ValueKey('ap_save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cost_pct_60')), findsNothing);
    expect(created.last['buying_price'], 1080);

    // Saree has one size: no "No size" row.
    await tester.ensureVisible(find.text('Saree'));
    await tester.tap(find.text('Saree'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ap_size_add_none')), findsNothing);
    expect(find.byKey(const ValueKey('ap_size_add_Free Size')), findsOneWidget);
  });

  testWidgets('packet: add each type/colour with its sizes, one save makes one sticker', (tester) async {
    tester.view.physicalSize = const Size(420, 2600); // tall: the form grew (Fabric chips)
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? sent;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        return switch (m) {
          'get_product_meta' => _json({
              'success': true,
              'item_groups': ['Bra', 'Panty'],
              'attributes': {'Colour': [{'value': 'Black'}, {'value': 'White'}], 'Quality': [{'value': 'Standard'}, {'value': 'Push-up'}]},
              'category_sizes': {'Bra': ['32B', '34B', '36B']},
            }),
          'get_listing_hints' => _json({'success': true, 'names': [], 'prices': [], 'cost_pct': 60}),
          'create_packet' => () {
              sent = jsonDecode(req.body) as Map<String, dynamic>;
              return _json({'success': true, 'barcode': 'FER10500', 'packet': {}});
            }(),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api, packet: true))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vat_7.5')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('ap_name')), 'Cotton bra');
    await tester.tap(find.text('Bra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Push-up'));
    await tester.tap(find.text('Black'));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_32B')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_32B')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_34B')));
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save_next')));
    await tester.tap(find.byKey(const ValueKey('ap_save_next'))); // Add to packet
    await tester.pumpAndSettle();
    expect(find.text('In this packet: 3 pieces'), findsOneWidget);

    // Second batch: white, no type, sizes not written.
    await tester.ensureVisible(find.text('White'));
    await tester.tap(find.text('White'));
    await tester.ensureVisible(find.byKey(const ValueKey('ap_size_add_none')));
    await tester.tap(find.byKey(const ValueKey('ap_size_add_none')));
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '450');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save')));
    await tester.tap(find.byKey(const ValueKey('ap_save'))); // Save packet (takes the white ones too)
    await tester.pumpAndSettle();

    expect(sent!['name'], 'Cotton bra');
    expect(sent!['item_group'], 'Bra');
    expect(sent!['buying_price'], 270, reason: '60% of 450');
    expect((sent!['lines'] as List).map((l) => '${l['type']}|${l['size']}|${l['colour']}|${l['qty']}'),
        ['Push-up|32B|Black|2', 'Push-up|34B|Black|1', '||White|1']);
    expect(find.textContaining('Sticker barcode FER10500'), findsOneWidget);
  });
}

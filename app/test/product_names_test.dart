import 'dart:convert';

import 'package:app/screens/mobile/mobile_add_product.dart';
import 'package:app/screens/mobile/mobile_product_names.dart';
import 'package:app/services/app_config.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  const fabrics = ['Silk', 'Half Silk', 'Jamdani'];

  test('the name is read against the fabric list only (same examples as the server test)', () {
    expect(suggestTitle('MESI KHALI JAMDANI ROYAL GRACE-SL4 - White - Free Size', fabrics), ('Jamdani', 'Mesi Khali'));
    expect(suggestTitle('a962 Mesi Khali Jamdani Royal Grace-SL4', fabrics).$2, 'Mesi Khali');
    expect(suggestTitle('MESI Khali jamdani', fabrics), ('Jamdani', 'Mesi Khali'), reason: "the owner's example");
    expect(suggestTitle('RED HALF SILK', fabrics).$1, 'Half Silk', reason: 'the longer fabric wins');
    expect(suggestTitle('BLUE KURTI NEW', fabrics), ('', ''), reason: 'no fabric word, no guess');
  });

  test('titles follow the patterns in settings; an empty blank leaves no gap', () {
    expect(AppConfig.renderTitle('{fabric} {category}', fabric: 'Jamdani', category: 'Saree'), 'Jamdani Saree');
    expect(AppConfig.renderTitle('{fabric} {category}', category: 'Saree'), 'Saree');
    expect(AppConfig.renderTitle('{design} · {fabric}', fabric: 'Silk'), 'Silk');
  });

  testWidgets('add product: typing "MESI Khali jamdani" picks Jamdani + Mesi Khali, and saving names the family', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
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
              'item_groups': ['Saree'],
              'attributes': {'Colour': [], 'Quality': []},
              'category_sizes': {'Saree': ['Free Size']},
            }),
          'create_product' => _json({'success': true, 'product': {'item_code': 'FER-1'}}),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileAddProductView(apiService: api, pickColour: (_) async => null))));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('ap_name')), 'MESI Khali jamdani');
    await tester.pump();
    expect(tester.widget<ChoiceChip>(find.byKey(const ValueKey('ap_fabric_Jamdani'))).selected, isTrue);
    expect(find.widgetWithText(TextField, 'Mesi Khali'), findsOneWidget);
    await tester.tap(find.text('Saree').first);
    await tester.pump();
    expect(find.textContaining('Jamdani Saree', findRichText: true), findsOneWidget, reason: 'live preview of the title');

    await tester.tap(find.byKey(const ValueKey('ap_size_add_Free Size')));
    await tester.enterText(find.byKey(const ValueKey('ap_buy')), '2200');
    await tester.enterText(find.byKey(const ValueKey('ap_sell')), '4500');
    await tester.ensureVisible(find.byKey(const ValueKey('ap_save')));
    await tester.tap(find.byKey(const ValueKey('ap_save')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    final named = posts.where((p) => p['m'] == 'save_product_titles').toList();
    expect(named, hasLength(1));
    expect(named.single['rows'], [
      {'item_code': 'FER-1', 'fabric': 'Jamdani', 'design': 'Mesi Khali'},
    ]);
  });

  testWidgets('Name products: a suggestion is saved only when a person taps Use it', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saves = <Object?>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.contains('save_product_titles')) {
          saves.add((jsonDecode(req.body) as Map)['rows']);
          return _json({'success': true, 'saved': 1});
        }
        return _json({
          'success': true,
          'categories': ['Saree'],
          'families': [
            {'item_code': 'TMPL-1', 'item_name': 'MESI KHALI JAMDANI ROYAL GRACE-SL4', 'category': 'Saree', 'fabric': '', 'design': '',
              'named': false, 'supplier': 'Jaganeswar & Co', 'suggest': {'fabric': 'Jamdani', 'design': 'Mesi Khali'}},
            {'item_code': 'TMPL-2', 'item_name': 'BLUE KURTI NEW', 'category': 'Saree', 'fabric': '', 'design': '',
              'named': false, 'supplier': '', 'suggest': {'fabric': '', 'design': ''}},
          ],
        });
      }),
    );
    await tester.pumpWidget(MaterialApp(home: ProductNamesPage(api: api)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('Jamdani Saree'), findsOneWidget);
    expect(find.text('No fabric found in the name'), findsOneWidget);
    expect(find.byKey(const ValueKey('use_TMPL-2')), findsNothing, reason: 'nothing to accept without a list match');
    expect(saves, isEmpty, reason: 'opening the page saves nothing');

    expect(find.text('Use all 1 suggestions'), findsOneWidget, reason: 'only the one with a fabric match counts');
    await tester.tap(find.byKey(const ValueKey('use_TMPL-1')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(saves, [
      [
        {'item_code': 'TMPL-1', 'fabric': 'Jamdani', 'design': 'Mesi Khali'},
      ],
    ]);
  });

  testWidgets('Use all: one check, then every suggestion shown is saved together', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saves = <Object?>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.contains('save_product_titles')) {
          saves.add((jsonDecode(req.body) as Map)['rows']);
          return _json({'success': true, 'saved': 2});
        }
        return _json({
          'success': true,
          'categories': ['Saree'],
          'families': [
            for (final (c, f) in [('A', 'Jamdani'), ('B', 'Silk'), ('C', '')])
              {'item_code': c, 'item_name': 'X', 'category': 'Saree', 'fabric': '', 'design': '', 'named': false, 'supplier': '',
                'suggest': {'fabric': f, 'design': f.isEmpty ? '' : 'Mesi Khali'}},
          ],
        });
      }),
    );
    await tester.pumpWidget(MaterialApp(home: ProductNamesPage(api: api)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('names_use_all')));
    await tester.pumpAndSettle();
    expect(saves, isEmpty, reason: 'asks first');
    await tester.tap(find.byKey(const ValueKey('names_use_all_ok')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(saves.single, [
      {'item_code': 'A', 'fabric': 'Jamdani', 'design': 'Mesi Khali'},
      {'item_code': 'B', 'fabric': 'Silk', 'design': 'Mesi Khali'},
    ], reason: 'C has no fabric word: left for a person');
  });
}

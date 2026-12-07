import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/mobile/mobile_restock.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('more came in: pieces go onto the existing sizes, not a new product', (tester) async {
    Map<String, dynamic> item(String code, String name, String variant, double stock) => {
          'item_code': code, 'item_name': name, 'variant': variant, 'item_group': 'Kurti',
          'stock_available': stock, 'buying_price': 500.0, 'selling_price': 900.0,
        };
    Map<String, dynamic>? posted;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'get_products') {
          expect(req.url.queryParameters['search'], 'Cotton Kurti');
          return _json({'success': true, 'total_count': 3, 'products': [
            item('CK-RED-M', 'Cotton Kurti - Red - M', 'Colour: Red · Size: M', 2),
            item('CK-RED-L', 'Cotton Kurti - Red - L', 'Colour: Red · Size: L', 0),
            item('CKL-1', 'Cotton Kurti Long', '', 4), // another product: not listed
          ]});
        }
        if (m == 'create_stock_entry') {
          posted = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'success': true});
        }
        return _json({'success': false, 'error': 'unexpected $m'});
      }),
    );
    int? added;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Builder(builder: (ctx) => TextButton(
        onPressed: () async => added = await openRestock(ctx, api, name: 'Cotton Kurti'),
        child: const Text('open'),
      ))),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Colour: Red · Size: M'), findsOneWidget);
    expect(find.text('Cotton Kurti Long'), findsNothing);
    expect(find.textContaining('now 2 in stock'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('rs_plus_CK-RED-M')));
    await tester.tap(find.byKey(const ValueKey('rs_plus_CK-RED-L')));
    await tester.tap(find.byKey(const ValueKey('rs_plus_CK-RED-L')));
    await tester.pump();
    expect(find.text('Add 3 pieces'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rs_save')));
    await tester.pumpAndSettle();

    expect(added, 3);
    expect(posted!['purpose'], 'Material Receipt');
    expect(posted!['items'], [
      {'item_code': 'CK-RED-M', 'qty': 1, 'basic_rate': 500.0},
      {'item_code': 'CK-RED-L', 'qty': 2, 'basic_rate': 500.0},
    ]);
  });
}

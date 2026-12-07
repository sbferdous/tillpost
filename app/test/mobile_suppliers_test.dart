import 'dart:convert';
import 'dart:io';

import 'package:app/screens/mobile/mobile_shell.dart';
import 'package:app/screens/mobile/mobile_supplier_return.dart';
import 'package:app/screens/mobile/mobile_suppliers.dart';
import 'package:app/services/pairing.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _ok(Map<String, dynamic> m) =>
    http.Response(jsonEncode({'message': {'success': true, ...m}}), 200, headers: {'content-type': 'application/json'});
http.Response _err(String e) => http.Response(jsonEncode({'message': {'success': false, 'error': e}}), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _piece(String no, String code, {String memo = 'M1', String? status = 'In stock', String supplier = 'Gausia Market', Map<String, dynamic> extra = const {}}) => {
      'piece_no': no, 'item_code': code, 'item_name': 'Royal Grace $code', 'status': status, 'purchase_invoice': memo, 'memo_line': 4,
      'buy_rate': 2200.0, 'supplier_name': supplier, 'memo_date': '2026-11-10', ...extra,
    };

class _Shop {
  final bodies = <String, List<Map<String, dynamic>>>{};
  final pieces = <String, Map<String, dynamic>>{
    '2000000001': _piece('2000000001', 'WHITE'),
    '2000000002': _piece('2000000002', 'WHITE'),
    '2000000003': _piece('2000000003', 'RED'),
    '2000000004': _piece('2000000004', 'BLUE', memo: 'M2', supplier: 'Other Shop'),
    '2000000005': _piece('2000000005', 'WHITE', status: 'Sold', extra: {'customer_name': 'Rina', 'sale_date': '2026-11-12'}),
  };

  Future<http.Response> handle(http.Request req) async {
    final m = req.url.path.split('tillpost.').last;
    final body = req.method == 'POST' && req.body.isNotEmpty ? jsonDecode(req.body) as Map<String, dynamic> : <String, dynamic>{...req.url.queryParameters};
    bodies.putIfAbsent(m, () => []).add(body);
    switch (m) {
      case 'api.pieces.scan_piece':
        final p = pieces['${body['code']}'];
        return p == null ? _err("No product or piece with the code '${body['code']}'.") : _ok({'piece': p});
      case 'api.purchases.get_eligible_purchase_return_items':
        return _ok({'items': [
          {'purchase_invoice_item': '${body['invoice_id']}-ROW1', 'item_code': 'PND-1', 'item_name': 'Royal Grace', 'rate': 2200.0, 'original_qty': 5.0, 'already_returned_qty': 0.0, 'remaining_invoice_qty': 5.0, 'current_stock': 5.0, 'max_returnable_qty': 5.0,
            'pieces': [{'item_code': 'WHITE', 'item_name': 'White', 'stock': 3.0}, {'item_code': 'RED', 'item_name': 'Red', 'stock': 2.0}, {'item_code': 'BLUE', 'item_name': 'Blue', 'stock': 2.0}]}
        ]});
      case 'api.purchases.create_purchase_return':
        return _ok({'return_invoice_id': 'RET-${body['invoice_id']}', 'grand_total': -2200.0 * ((body['pieces'] as List).length)});
      case 'api.purchases.create_purchase_exchange':
        return _ok({'return_invoice_id': 'RET-X'});
      case 'api.products.get_products':
        return _ok({'products': [{'item_code': 'NEW-1', 'item_name': 'New Kurti', 'selling_price': 1800.0, 'buying_price': 900.0, 'stock_available': 4.0}], 'total_count': 1});
      case 'api.parties.get_suppliers':
        return _ok({'suppliers': [{'id': 'S1', 'name': 'Gausia Market', 'total_purchased': 50000.0, 'outstanding_amount': 11000.0, 'invoice_count': 3}], 'total_count': 1});
      case 'api.purchases.get_purchase_invoices':
        return _ok({'invoices': [{'name': 'M1', 'supplier': 'S1', 'supplier_name': 'Gausia Market', 'posting_date': '2026-11-10', 'grand_total': 11000.0, 'outstanding_amount': 11000.0, 'is_return': 0}], 'total_count': 1});
      case 'api.purchases.get_purchase_invoice_detail':
        return _ok({'invoice': {'name': 'M1', 'supplier': 'S1', 'supplier_name': 'Gausia Market', 'posting_date': '2026-11-10', 'grand_total': 11000.0, 'net_total': 11000.0, 'outstanding_amount': 11000.0, 'paid_amount': 0.0,
          'items': [{'item_code': 'PND-1', 'item_name': 'MESI KHALI JAMDANI ROYAL GRACE-SL4', 'qty': 5.0, 'rate': 2200.0, 'amount': 11000.0}]}});
    }
    return _err('unexpected $m');
  }
}

void main() {
  late _Shop shop;
  late PosApiService api;

  setUp(() {
    shop = _Shop();
    api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient(shop.handle));
  });

  Future<void> openReturn(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: SupplierReturnPage(api: api, cameraSupported: false)));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String code) async {
    await tester.enterText(find.byKey(const ValueKey('return_code_field')), code);
    await tester.tap(find.byKey(const ValueKey('btn_add_code')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
  }

  testWidgets('the phone menu has Suppliers (not "Buying trip" on its own) with scan-to-return and the buying trip inside', (tester) async {
    final dir = Directory.systemTemp.createTempSync('tillpost_sup_');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: MobileShell(apiService: api, cartController: CartController(), store: PairingStore(File('${dir.path}/pair.json')), cameraSupported: false),
    ));
    await tester.pumpAndSettle();
    final scaffold = tester.firstState<ScaffoldState>(find.byType(Scaffold));
    scaffold.openDrawer();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('drawer_suppliers')), findsOneWidget);
    expect(find.byKey(const ValueKey('drawer_buy')), findsNothing);
    expect(find.text('Buying trip'), findsNothing, reason: 'it moved inside Suppliers');
    await tester.tap(find.byKey(const ValueKey('drawer_suppliers')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('btn_scan_return')), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_buying_trip')), findsOneWidget);
    expect(find.text('Gausia Market'), findsOneWidget);
    expect(find.text('৳ 11,000'), findsNWidgets(2), reason: 'the total owed on top and on the row');
    expect(find.text('you owe'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_buying_trip')));
    await tester.pumpAndSettle();
    expect(find.text('Buying trip'), findsOneWidget, reason: 'the trip screen, inside Suppliers');
    expect(find.byKey(const ValueKey('trip_add_piece')), findsOneWidget);
  });

  testWidgets('a supplier opens to its memos and what was on each', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileSuppliersView(apiService: api, cameraSupported: false))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('supplier_S1')));
    await tester.pumpAndSettle();
    expect(find.text('You owe ৳ 11,000'), findsOneWidget);
    expect(find.byKey(const ValueKey('memo_M1')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('memo_M1')));
    await tester.pumpAndSettle();
    expect(find.text('MESI KHALI JAMDANI ROYAL GRACE-SL4'), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_memo_scan_return')), findsOneWidget);
  });

  testWidgets('scan to return: stickers group by memo, wrong ones are refused, one return per memo', (tester) async {
    await openReturn(tester);
    await type(tester, '2000000001');
    await type(tester, '2000000002');
    await type(tester, '2000000003');
    await type(tester, '2000000004');
    expect(find.byKey(const ValueKey('memo_M1')), findsOneWidget);
    expect(find.byKey(const ValueKey('memo_M2')), findsOneWidget);
    expect(find.text('Return 4 pieces'), findsOneWidget);

    await type(tester, '2000000001');
    expect(find.textContaining('already in the list'), findsOneWidget);
    await type(tester, '2000000005');
    expect(find.textContaining('take it back at the Counter first'), findsOneWidget);
    await type(tester, '999');
    expect(find.textContaining('No product or piece'), findsOneWidget);
    expect(find.text('Return 4 pieces'), findsOneWidget, reason: 'refused stickers are not in the list');

    await tester.tap(find.byKey(const ValueKey('btn_return_all')));
    await tester.pumpAndSettle();
    final returns = shop.bodies['api.purchases.create_purchase_return']!;
    expect(returns.length, 2, reason: 'a supplier return is booked per memo');
    final m1 = returns.firstWhere((b) => b['invoice_id'] == 'M1');
    expect(m1['pieces'], ['2000000001', '2000000002', '2000000003']);
    expect(m1['items'], [
      {
        'purchase_invoice_item': 'M1-ROW1',
        'qty': 3,
        'pieces': [
          {'item_code': 'WHITE', 'qty': 2},
          {'item_code': 'RED', 'qty': 1}
        ],
      }
    ]);
    expect(m1['remarks'], 'Returned to supplier');
    expect(find.byKey(const ValueKey('return_results')), findsOneWidget);
    expect(find.textContaining('✓'), findsNWidgets(2));
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Scan the stickers of the pieces you are sending back.', findRichText: true), findsNothing); // multi-line hint below
    expect(find.byKey(const ValueKey('btn_return_all')), findsNothing, reason: 'everything went back: the list is empty');
  });

  testWidgets('exchange: one memo, pick what the supplier gives instead, cash or credit', (tester) async {
    await openReturn(tester);
    await type(tester, '2000000003');
    await type(tester, '2000000004');
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('btn_exchange'))).onPressed, isNull, reason: 'two memos: exchange one at a time');
    await tester.tap(find.byKey(const ValueKey('remove_2000000004')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('btn_exchange')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_confirm_exchange')));
    await tester.pumpAndSettle();
    expect(find.text('Add what the supplier gives instead.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('repl_search')), 'kurti');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('repl_pick_NEW-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep as credit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_confirm_exchange')));
    await tester.pumpAndSettle();

    final ex = shop.bodies['api.purchases.create_purchase_exchange']!.single;
    expect(ex['return_invoice_id'], 'M1');
    expect(ex['pieces'], ['2000000003']);
    expect(ex['replacement_items'], [
      {'item_code': 'NEW-1', 'qty': 1, 'rate': 900.0}
    ]);
    expect(ex['settlement_mode'], 'Credit');
    expect(find.byKey(const ValueKey('btn_return_all')), findsNothing, reason: 'the exchanged piece left the list');
  });
}

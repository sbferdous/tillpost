import 'dart:convert';

import 'package:app/screens/mobile/mobile_suppliers.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  testWidgets('suppliers: most owed first, total owed on top, pay from the phone with one payment id', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final pays = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        return switch (m) {
          'get_suppliers' => _json({'success': true, 'suppliers': [
              {'name': 'Small Shop', 'outstanding_amount': 500, 'total_purchased': 900, 'invoice_count': 1},
              {'name': 'Settled Co', 'outstanding_amount': 0, 'total_purchased': 99000, 'invoice_count': 9},
              {'name': 'Jaganeswar and co.', 'outstanding_amount': 8000, 'total_purchased': 20000, 'invoice_count': 3},
            ]}),
          'get_purchase_invoices' => _json({'success': true, 'invoices': [], 'total_count': 0}),
          'get_financial_overview' => _json({'success': true, 'summary': {}, 'recent_gl_entries': [],
              'cash_accounts': [{'account': 'Cash - DS', 'name': 'Cash', 'balance': 20000}],
              'bank_accounts': [{'account': 'Pubali Bank - DS', 'name': 'Pubali Bank', 'balance': 50000}]}),
          'record_supplier_settlement' => () {
              pays.add(jsonDecode(req.body) as Map<String, dynamic>);
              return _json({'success': true});
            }(),
          _ => _json({'success': true}),
        };
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileSuppliersView(apiService: api, cameraSupported: false))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('suppliers_owed_total')), findsOneWidget);
    expect(find.text('৳ 8,500'), findsOneWidget);
    final first = tester.getTopLeft(find.text('Jaganeswar and co.')).dy, small = tester.getTopLeft(find.text('Small Shop')).dy;
    expect(first, lessThan(small), reason: 'who you owe most comes first');

    await tester.tap(find.text('Jaganeswar and co.'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_supplier_pay')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('pay_amount')), '3000');
    await tester.tap(find.byKey(const ValueKey('pay_from_Pubali Bank - DS')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('pay_save')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(pays, hasLength(1));
    expect((pays.single['supplier'], pays.single['amount'], pays.single['payment_account']), ('Jaganeswar and co.', 3000, 'Pubali Bank - DS'));
    expect('${pays.single['client_tx_id']}', startsWith('phone-pay-'));
    expect(find.text('You owe ৳ 5,000'), findsOneWidget, reason: 'the page shows what is left');
  });
}

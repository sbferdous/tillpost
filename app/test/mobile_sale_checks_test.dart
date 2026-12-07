import 'dart:convert';

import 'package:app/screens/mobile/mobile_sale_checks.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _ok(Map<String, dynamic> m) =>
    http.Response(jsonEncode({'message': {'success': true, ...m}}), 200, headers: {'content-type': 'application/json'});

void main() {
  testWidgets('a piece sold twice shows both sales; Checked needs an answer, then it leaves the list', (tester) async {
    final resolved = <Map<String, dynamic>>[];
    var open = true;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
        if (req.url.path.endsWith('resolve_sale_check')) {
          resolved.add(body);
          open = false;
          return _ok({});
        }
        if (req.url.path.endsWith('get_sale_checks')) {
          final rows = open && body['status'] == 'Open'
              ? [
                  {
                    'name': 'chk1', 'problem': 'Sold twice', 'piece': '2000000271', 'item_name': 'Golap Jamdani Red',
                    'sales_invoice': 'ACC-SINV-9', 'sales_invoice_info': {'customer_name': 'Walk-in', 'posting_date': '2026-12-03', 'posting_time': '10:15:00.1'},
                    'earlier_invoice': 'ACC-SINV-8', 'earlier_invoice_info': {'customer_name': 'Rina', 'posting_date': '2026-12-03', 'posting_time': '10:02:00'},
                    'details': 'Already sold in ACC-SINV-8.', 'status': 'Open',
                  },
                ]
              : [];
          return _ok({'checks': rows, 'open_count': rows.length});
        }
        return http.Response('{}', 404);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileSaleChecksView(apiService: api))));
    await tester.pumpAndSettle();

    expect(find.text('Sold twice'), findsOneWidget);
    expect(find.text('ACC-SINV-9 · Walk-in · 2026-12-03 10:15:00'), findsOneWidget);
    expect(find.text('ACC-SINV-8 · Rina · 2026-12-03 10:02:00'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('check_resolve_chk1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('check_save'))); // empty answer: nothing happens
    await tester.pumpAndSettle();
    expect(resolved, isEmpty);
    await tester.enterText(find.byKey(const ValueKey('check_resolution')), 'Rina got the other red one - Owner');
    await tester.tap(find.byKey(const ValueKey('check_save')));
    await tester.pumpAndSettle();

    expect(resolved.single, {'name': 'chk1', 'resolution': 'Rina got the other red one - Owner', 'by': ''});
    expect(find.text('Nothing to check.'), findsOneWidget);
  });
}

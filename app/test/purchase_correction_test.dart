import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/models/purchase_model.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/screens/purchase_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/utils/bd_amount_format.dart';

TextEditingValue _type(String before, String typed) => const BdAmountInputFormatter().formatEditUpdate(
      TextEditingValue(text: before, selection: TextSelection.collapsed(offset: before.length)),
      TextEditingValue(text: typed, selection: TextSelection.collapsed(offset: typed.length)),
    );

void main() {
  group('BD amount formatting', () {
    test('groups lakh-style and parses back', () {
      expect(formatBdAmountText('100000'), '1,00,000');
      expect(formatBdAmountText('10000'), '10,000');
      expect(formatBdAmountText('999'), '999');
      expect(formatBdAmountText('12345678.5'), '1,23,45,678.5');
      expect(parseBdAmount('1,00,000'), 100000);
      expect(parseBdAmount(''), 0);
    });

    test('formats as you type, keeps cursor at the end, rejects junk', () {
      final v = _type('10,000', '10,0000');
      expect(v.text, '1,00,000');
      expect(v.selection.baseOffset, v.text.length);
      expect(_type('1,000', '1,000a').text, '1,000');
      expect(_type('12.5', '12.55').text, '12.55');
      expect(_type('12.55', '12.555').text, '12.55', reason: 'max 2 decimals');
      expect(_type('5', '').text, '');
    });
  });

  testWidgets('Edit / Adjust: locked memo offers supervisor override, which resubmits with the flag', (tester) async {
    final calls = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        calls.add(body);
        final reply = body['override_stock_lock'] == 1
            ? {'success': true, 'amended_invoice': 'PINV-1-1'}
            : {'success': false, 'locked': true, 'error': 'ERPNext refused the correction: stock already sold'};
        return http.Response(jsonEncode({'message': reply}), 200);
      }),
    )..setMasterSession('tok', 600);

    String? amended;
    const invoice = PurchaseInvoiceDetail(
      id: 'PINV-1',
      supplier: 'S',
      supplierName: 'Supplier',
      postingDate: '2026-11-06',
      billNo: '',
      grandTotal: 100000,
      netTotal: 100000,
      outstandingAmount: 0,
      paidAmount: 100000,
      isPaid: true,
      isReturn: false,
      returnAgainst: '',
      status: 'Paid',
      docstatus: 1,
      currency: 'BDT',
      remarks: '',
      items: [
        PurchaseDetailItem(
            itemCode: 'H1', itemName: 'Hijab', qty: 1, rate: 100000, amount: 100000, uom: 'Nos', warehouse: 'W', purchaseInvoiceItem: 'row1'),
      ],
    );
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: CorrectPurchaseDialog(apiService: api, invoice: invoice, voidMemo: false, onSuccess: (a) => amended = a),
      ),
    ));

    expect(find.text('1,00,000'), findsOneWidget, reason: 'rate prefilled with separators');
    await tester.enterText(find.widgetWithText(TextField, '1,00,000'), '10000');
    await tester.enterText(find.byKey(const ValueKey('correction_reason')), 'Typed 100000 instead of 10000');
    await tester.pump();
    expect(find.text('10,000'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_correction_submit')));
    await tester.pumpAndSettle();
    expect(calls.single['items'], [
      {'purchase_invoice_item': 'row1', 'qty': 1.0, 'rate': 10000.0}
    ]);
    expect(calls.single['master_token'], 'tok');
    expect(find.textContaining('stock already sold'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_correction_override')));
    await tester.pumpAndSettle();
    expect(calls.last['override_stock_lock'], 1);
    expect(amended, 'PINV-1-1');
  });

  testWidgets('app theme gives red ElevatedButtons white text (no blank red rectangles)', (tester) async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => http.Response('{}', 200)));
    await tester.pumpWidget(TillpostApp(initialAuthenticated: false, apiService: api, cartController: CartController()));
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    // PC screens are dark-only (they set red ElevatedButton backgrounds without a text colour); phones may go light
    expect(app.themeMode, ThemeMode.dark);
    final theme = app.darkTheme!;
    final style = ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD6131D)).merge(theme.elevatedButtonTheme.style);
    final fg = style.foregroundColor!.resolve({})!; // paper (dark theme) or white: either must read on red
    final l = fg.computeLuminance(), r = const Color(0xFFD6131D).computeLuminance();
    expect((l + .05) / (r + .05), greaterThan(4.5));
    expect(theme.colorScheme.primary, isNot(Colors.white));
  });
}

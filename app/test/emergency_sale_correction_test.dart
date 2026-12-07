import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/sales_invoice_model.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/localization_service.dart';
import 'package:app/widgets/emergency_sale_correction_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'dart:convert';

void main() {
  group('Emergency Sale Correction UI Tests', () {
    late PosApiService mockApi;

    final mockInvoice = SalesInvoiceDetail(
      id: 'ACC-SINV-2026-00001',
      customer: 'Walk-in Customer',
      customerName: 'Walk-in Customer',
      postingDate: '2026-11-04',
      postingTime: '23:45:00',
      grandTotal: 3000.0,
      netTotal: 3000.0,
      totalDiscount: 0.0,
      paidAmount: 3000.0,
      changeAmount: 0.0,
      outstandingAmount: 0.0,
      status: 'Paid',
      docstatus: 1,
      isPos: true,
      cashier: 'Rahim',
      remarks: 'POS Sale',
      currency: 'BDT',
      items: [
        const SalesInvoiceDetailItem(
          itemCode: 'TEST-KURTI-01',
          itemName: 'Silk Party Kurti',
          qty: 2.0,
          rate: 1500.0,
          amount: 3000.0,
          uom: 'Nos',
        ),
      ],
      payments: [
        const SalesInvoicePaymentItem(
          modeOfPayment: 'Cash',
          amount: 3000.0,
        ),
      ],
    );

    setUp(() {
      LocalizationService().setLanguage(AppLanguage.english);
      final mockClient = MockClient((request) async {
        final path = request.url.path;

        if (path.contains('get_sales_invoice_detail')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'invoice': {
                  'name': mockInvoice.id,
                  'customer': mockInvoice.customer,
                  'customer_name': mockInvoice.customerName,
                  'posting_date': mockInvoice.postingDate,
                  'posting_time': mockInvoice.postingTime,
                  'grand_total': mockInvoice.grandTotal,
                  'net_total': mockInvoice.netTotal,
                  'paid_amount': mockInvoice.paidAmount,
                  'status': mockInvoice.status,
                  'docstatus': mockInvoice.docstatus,
                  'is_pos': true,
                  'items': [
                    {
                      'item_code': 'TEST-KURTI-01',
                      'item_name': 'Silk Party Kurti',
                      'qty': 2.0,
                      'rate': 1500.0,
                      'amount': 3000.0,
                      'uom': 'Nos',
                    }
                  ],
                  'payments': [
                    {'mode_of_payment': 'Cash', 'amount': 3000.0}
                  ],
                },
              }
            }),
            200,
          );
        }

        if (path.contains('emergency_sale_correction')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'correction_type': 'cancel',
                'invoice_id': 'ACC-SINV-2026-00001',
                'status': 'Cancelled',
                'docstatus': 2,
                'correction_record': '=== TILLPOST - SALE CORRECTION VOUCHER ===\nType: VOID\nInvoice: ACC-SINV-2026-00001',
                'message': 'Sales Invoice ACC-SINV-2026-00001 successfully cancelled.',
              }
            }),
            200,
          );
        }

        if (path.contains('verify_master_control')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'master_unlocked': true,
                'master_token': 'test_token_123',
                'expires_in_seconds': 900,
              }
            }),
            200,
          );
        }

        return http.Response('{"message": {"success": true}}', 200);
      });

      mockApi = PosApiService(baseUrl: 'http://mock', client: mockClient);
    });

    testWidgets('1. Dialog renders and pre-populates invoice details', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoiceId: mockInvoice.id,
              initialInvoice: mockInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('EMERGENCY SALE CORRECTION'), findsOneWidget);
      expect(find.text('ACC-SINV-2026-00001'), findsAtLeastNWidgets(1));
      expect(find.text('SUBMITTED'), findsOneWidget);
      expect(find.textContaining('Silk Party Kurti'), findsOneWidget);
      expect(find.textContaining('BDT 3000.00'), findsAtLeastNWidgets(1));
    });

    testWidgets('2. Toggle between Void and Sales Return updates correction options', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoice: mockInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Void / Cancel Sale'), findsOneWidget);
      expect(find.text('Sales Return / Refund'), findsOneWidget);

      // Tap on Sales Return / Refund
      await tester.tap(find.text('Sales Return / Refund'));
      await tester.pumpAndSettle();

      // Refund Payment Method dropdown appears
      expect(find.text('Refund Payment Method:'), findsOneWidget);
      expect(find.text('Cash'), findsAtLeastNWidgets(1));
    });

    testWidgets('3. Blocks submission when reason is shorter than 5 chars', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoice: mockInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Authorize & Execute with empty reason
      await tester.tap(find.text('AUTHORIZE & EXECUTE'));
      await tester.pumpAndSettle();

      expect(find.text('A mandatory correction reason of at least 5 characters is required.'), findsOneWidget);
    });

    testWidgets('4. Disables correction if invoice is already cancelled', (tester) async {
      final cancelledInvoice = SalesInvoiceDetail(
        id: 'ACC-SINV-2026-00099',
        customer: 'Walk-in Customer',
        customerName: 'Walk-in Customer',
        postingDate: '2026-11-04',
        postingTime: '23:45:00',
        grandTotal: 1000.0,
        netTotal: 1000.0,
        totalDiscount: 0.0,
        paidAmount: 1000.0,
        changeAmount: 0.0,
        outstandingAmount: 0.0,
        status: 'Cancelled',
        docstatus: 2,
        isPos: true,
        cashier: 'Rahim',
        remarks: '',
        items: [],
        payments: [],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoice: cancelledInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('CANCELLED'), findsOneWidget);
      expect(find.textContaining('already cancelled'), findsOneWidget);
      // Execution button should NOT be rendered
      expect(find.text('AUTHORIZE & EXECUTE'), findsNothing);
    });

    testWidgets('5. Full execution flow: Master Control, second confirmation, and printable voucher', (tester) async {
      // Pre-unlock Master Control session so dialog doesn't block on PIN prompt
      mockApi.setMasterSession('test_token_123', 900);

      bool successCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoice: mockInvoice,
              onCorrectionSuccess: () {
                successCalled = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter valid reason
      await tester.enterText(
        find.byType(TextField).last,
        'Duplicate sale entered mistakenly by cashier',
      );
      await tester.pumpAndSettle();

      // Tap Authorize & Execute
      await tester.tap(find.text('AUTHORIZE & EXECUTE'));
      await tester.pumpAndSettle();

      // Second confirmation dialog appears
      expect(find.text('CONFIRM EMERGENCY CORRECTION'), findsOneWidget);
      expect(find.text('CONFIRM & EXECUTE'), findsOneWidget);

      // Confirm execution
      await tester.tap(find.text('CONFIRM & EXECUTE'));
      await tester.pumpAndSettle();

      // Success voucher modal appears
      expect(successCalled, isTrue);
      expect(find.text('CORRECTION SUCCESSFUL'), findsOneWidget);
      expect(find.textContaining('TILLPOST - SALE CORRECTION VOUCHER'), findsOneWidget);
      expect(find.text('COPY VOUCHER'), findsOneWidget);
      expect(find.text('DONE'), findsOneWidget);
    });

    testWidgets('6. Partial return quantity adjustment updates return value and sends item list', (tester) async {
      mockApi.setMasterSession('test_token_123', 900);

      Map<String, dynamic>? capturedBody;
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('emergency_sale_correction')) {
          capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'correction_type': 'return',
                'is_partial': true,
                'invoice_id': 'ACC-SINV-2026-00001',
                'return_invoice_id': 'ACC-SINV-RET-2026-00001',
                'refund_amount': 1500.0,
                'credit_to_dues': 0.0,
                'correction_record': '=== TILLPOST - SALE RETURN VOUCHER ===\nType: PARTIAL RETURN\nRefund: 1500',
                'message': 'Credit Note ACC-SINV-RET-2026-00001 submitted.',
              }
            }),
            200,
          );
        }
        return http.Response('{"message": {"success": true}}', 200);
      });
      final customMockApi = PosApiService(baseUrl: 'http://mock', client: mockClient);
      customMockApi.setMasterSession('test_token_123', 900);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: customMockApi,
              initialInvoice: mockInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Return mode
      await tester.tap(find.text('Sales Return / Refund'));
      await tester.pumpAndSettle();

      // Initially 2 units selected, return value is 3000.00
      expect(find.text('Return Items & Quantities:'), findsOneWidget);
      expect(find.text('BDT 3000.00'), findsAtLeastNWidgets(1));

      // Click minus icon to reduce return quantity from 2 to 1
      await tester.ensureVisible(find.byIcon(Icons.remove_circle_outline));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.remove_circle_outline));
      await tester.pumpAndSettle();

      // Quantity should now be 1, return value should update to 1500.00
      expect(find.text('1'), findsAtLeastNWidgets(1));
      expect(find.text('BDT 1500.00'), findsAtLeastNWidgets(1));

      // Enter reason
      await tester.ensureVisible(find.byType(TextField).last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).last,
        'Customer returned 1 of 2 kurtis',
      );
      await tester.pumpAndSettle();

      // Tap Authorize & Execute
      await tester.tap(find.text('AUTHORIZE & EXECUTE'));
      await tester.pumpAndSettle();

      // Confirm in second confirmation modal
      expect(find.text('CONFIRM EMERGENCY CORRECTION'), findsOneWidget);
      await tester.tap(find.text('CONFIRM & EXECUTE'));
      await tester.pumpAndSettle();

      // Verify captured API body
      expect(capturedBody, isNotNull);
      expect(capturedBody!['correction_type'], equals('return'));
      expect(capturedBody!['refund_amount'], equals(1500.0));
      final returnItems = (capturedBody!['return_items'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(returnItems.length, equals(1));
      expect(returnItems[0]['item_code'], equals('TEST-KURTI-01'));
      expect(returnItems[0]['qty'], equals(1.0));

      // Voucher modal displayed
      expect(find.text('CORRECTION SUCCESSFUL'), findsOneWidget);
    });

    testWidgets('7. Dialog renders authentic Bengali when Bangla mode is active', (tester) async {
      LocalizationService().setLanguage(AppLanguage.bangla);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmergencySaleCorrectionDialog(
              apiService: mockApi,
              initialInvoice: mockInvoice,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('জরুরি বিক্রয় সংশোধন'), findsOneWidget);
      expect(find.text('সাবমিটকৃত'), findsOneWidget);
      expect(find.text('ভয়েড / সম্পূর্ণ বাতিল'), findsOneWidget);
      expect(find.text('বিক্রয় ফেরত (ক্রেডিট নোট)'), findsOneWidget);
      expect(find.text('অনুমোদন ও সংশোধন কার্যকর করুন'), findsOneWidget);

      // Reset to English after test
      LocalizationService().setLanguage(AppLanguage.english);
    });
  });
}

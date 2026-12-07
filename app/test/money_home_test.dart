import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/money/money_home.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);

/// Fake shop server for the Money screen; records every POST body by method name.
PosApiService _api(Map<String, Map<String, dynamic>> posts) => PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method == 'POST') posts[m] = jsonDecode(req.body) as Map<String, dynamic>;
        return switch (m) {
          'get_money_overview' => _json({
              'success': true,
              'summary': {
                'total_cash': 12000, 'total_bank': 50000, 'total_wallets': 3000, 'total_liquid': 65000,
                'total_receivable': 0, 'total_payable': 8000,
                'flow': {'money_in': 9000, 'money_out': 2500, 'net_flow': 6500},
              },
              'pending_attention': {'upcoming_supplier_payables': {'count': 2, 'amount': 8000}},
              'cash_accounts': [{'account': 'Cash - DS', 'name': 'Cash', 'type': 'Cash', 'balance': 12000}],
              'bank_accounts': [{'account': 'Pubali Bank - DS', 'name': 'Pubali Bank', 'type': 'Bank', 'balance': 50000}],
              'wallet_accounts': [{'account': 'bKash - DS', 'name': 'bKash', 'type': 'Bank', 'balance': 3000}],
            }),
          'get_money_trends' => _json({
              'success': true,
              'days': [
                {'date': '2026-11-07', 'money_in': 4000, 'money_out': 1000, 'cost': 300},
                {'date': '2026-11-08', 'money_in': 5000, 'money_out': 1500, 'cost': 15120},
              ],
              'categories': [{'category': 'Shop Rent', 'amount': 15000}, {'category': 'Tea & Food', 'amount': 420}],
              'avg_daily_cost': 7710,
            }),
          'get_recurring_obligations' => _json({
              'success': true,
              'obligations': [
                {'name': 'OBL-1', 'title': 'Shop Rent', 'amount': 15000, 'frequency': 'Monthly',
                 'next_due_date': _ymd(DateTime.now().add(const Duration(days: 2))), 'is_active': 1, 'payment_account': 'Cash - DS'},
              ],
            }),
          'get_budgets' => _json({'success': true, 'budgets': []}),
          'get_accounts_book' => _json({
              'success': true,
              'details': {'Pubali Bank - DS': {'account': 'Pubali Bank - DS', 'bank_name': 'Pubali Bank', 'branch': 'Mirpur', 'account_number': '0123456789'}},
              'loans': [
                {'name': 'LOAN-00001', 'loan_title': 'Shop Expansion', 'lender': 'BRAC', 'loan_type': 'MFI / NGO', 'principal_amount': 100000,
                 'outstanding_balance': 60000, 'interest_rate_pct': 12, 'monthly_emi': 8885,
                 'next_due_date': _ymd(DateTime.now().add(const Duration(days: 3)))},
              ],
              'dues': {
                'suppliers': [{'party': 'Rahim Fashion', 'amount': 8000, 'memos': 2, 'oldest_due': '2026-11-01'}],
                'customers': [],
              },
            }),
          'get_cashbook' => _json({
              'success': true,
              'transactions': [
                {'posting_date': '2026-11-08', 'account': 'Cash - DS', 'account_name': 'Cash', 'transaction_type': 'Expense',
                 'money_in': 0, 'money_out': 120, 'remarks': 'Tea & Food: tea'},
              ],
            }),
          _ => _json({'success': true}),
        };
      }),
    );

Future<void> _pump(WidgetTester tester, PosApiService api, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: MoneyHome(apiService: api)));
  await tester.pumpAndSettle();
}

void main() {
  test('amounts use Bangladeshi grouping', () {
    expect(tk(125000), '৳ 1,25,000');
    expect(tk(-1500), '−৳ 1,500');
  });

  test('small categories fold into "Everything else"', () {
    final rows = categoryRows([for (var i = 1; i <= 10; i++) {'category': 'C$i', 'amount': i * 10}]);
    expect(rows.length, 8);
    expect(rows.first, ('C10', 100.0));
    expect(rows.last.$2, 10 + 20 + 30.0);
  });

  testWidgets('phone: overview shows balances, chart data, categories and the due bill', (tester) async {
    await _pump(tester, _api({}), const Size(400, 900));
    expect(find.text('৳ 65,000'), findsOneWidget);
    expect(find.text('Spending pace'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Tea & Food'), findsWidgets);
    expect(find.text('Shop Rent'), findsWidgets);
    expect(find.text('You owe suppliers'), findsOneWidget);
  });

  testWidgets('quick add: amount + category + account posts one expense', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(400, 900));
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '250');
    await tester.tap(find.text('Tea & Food').last);
    await tester.ensureVisible(find.textContaining('bKash').last);
    await tester.tap(find.textContaining('bKash').last);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(posts['record_expense'], containsPair('expense_account', 'Tea & Food'));
    expect(posts['record_expense'], containsPair('payment_account', 'bKash - DS'));
    expect(posts['record_expense']!['amount'], 250);
  });

  testWidgets('desktop: paying a bill sends the due date it showed', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1000));
    await tester.tap(find.text('Bills & budgets'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Pay').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pay now'));
    await tester.pumpAndSettle();
    expect(posts['pay_recurring_obligation'], containsPair('obligation', 'OBL-1'));
    expect(posts['pay_recurring_obligation'], containsPair('due_date', _ymd(DateTime.now().add(const Duration(days: 2)))));
    expect(posts['pay_recurring_obligation'], containsPair('payment_account', 'Cash - DS'));
  });

  test('installment interest on a reducing balance = owed × yearly rate ÷ 12', () {
    expect(loanInterestPart(60000, 12), 600);
    expect(loanInterestPart(0, 12), 0);
  });

  testWidgets('accounts tab: details on the card, loan with next installment, dues by supplier', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1000));
    await tester.tap(find.text('Accounts').first);
    await tester.pumpAndSettle();
    expect(find.text('Pubali Bank · Mirpur · ••6789'), findsOneWidget);
    expect(find.text('Tap to add account number & details'), findsNWidgets(2), reason: 'cash and bKash have no details yet');
    expect(find.text('Shop Expansion'), findsOneWidget);
    expect(find.textContaining('in 3 days'), findsOneWidget);
    expect(find.text('Rahim Fashion'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('pay_loan_LOAN-00001')));
    await tester.pumpAndSettle();
    expect(find.text('Loan goes down by ৳ 8,285 · interest guessed from 12.0%'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm_loan_payment')));
    await tester.pumpAndSettle();
    expect(posts['record_loan_emi'], containsPair('loan_record_id', 'LOAN-00001'));
    expect(posts['record_loan_emi']!['principal_amount'], 8285);
    expect(posts['record_loan_emi']!['interest_amount'], 600);
  });

  testWidgets('editing an account saves its number and bank', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(400, 900));
    await tester.tap(find.text('Accounts').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('edit_account_details')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '01712345678');
    await tester.tap(find.byKey(const ValueKey('save_account_details')));
    await tester.pumpAndSettle();
    expect(posts['save_account_details'], containsPair('account', 'Cash - DS'));
    expect(posts['save_account_details'], containsPair('account_number', '01712345678'));
  });

  testWidgets('dues: tapping a supplier pays them from the chosen account; (i) explains the section', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1100));
    await tester.tap(find.text('Accounts').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('due_Rahim Fashion')));
    await tester.pumpAndSettle();
    expect(find.text('We owe ৳ 8,000'), findsOneWidget);
    await tester.tap(find.textContaining('Pubali Bank  ৳'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('confirm_settle')));
    await tester.pumpAndSettle();
    expect(posts['record_supplier_settlement'], containsPair('supplier', 'Rahim Fashion'));
    expect(posts['record_supplier_settlement'], containsPair('payment_account', 'Pubali Bank - DS'));
    expect(posts['record_supplier_settlement']!['amount'], 8000);

    await tester.tap(find.byType(InfoDot).first);
    await tester.pumpAndSettle();
    expect(find.text('Got it'), findsOneWidget);
  });

  test('loan payoff: months, interest left and the "pay more" schedule', () {
    final p = loanProjection(60000, 12, 8885)!;
    expect(p.months, 8, reason: '7 full installments and a small last one');
    expect(p.interestLeft, closeTo(2433, 1));
    expect(loanProjection(60000, 12, 500), isNull, reason: 'installment below the monthly interest');
    expect(loanProjection(10000, 0, 2500)!.months, 4);
    expect(loanSchedule(60000, 12, 8885).last, 0);
    expect(loanSchedule(60000, 12, 8885 + 5000).length, lessThan(loanSchedule(60000, 12, 8885).length));
  });

  testWidgets('bill page: skip moves the bill on without paying', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1000));
    await tester.tap(find.text('Bills & budgets'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shop Rent').first);
    await tester.pumpAndSettle();
    expect(find.text('Payment history'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Skip'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Skip'));
    await tester.pumpAndSettle();
    expect(posts['update_recurring_obligation'], {'obligation': 'OBL-1', 'action': 'skip'});
  });

  testWidgets('account page: an empty account can be closed', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1000));
    await tester.tap(find.text('Accounts').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pubali Bank').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const ValueKey('close_account')), 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('close_account')));
    await tester.pumpAndSettle();
    expect(find.text('Move the money out first'), findsOneWidget, reason: 'Pubali still has ৳50,000');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posts.containsKey('close_money_account'), isFalse);
  });

  testWidgets('account page: hiding an account with money asks first, then posts', (tester) async {
    final posts = <String, Map<String, dynamic>>{};
    await _pump(tester, _api(posts), const Size(1400, 1000));
    await tester.tap(find.text('Accounts').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pubali Bank').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const ValueKey('hide_account')), 300, scrollable: find.byType(Scrollable).last);
    await tester.tap(find.byKey(const ValueKey('hide_account')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Hide'));
    await tester.pumpAndSettle();
    expect(posts['set_account_hidden'], {'account': 'Pubali Bank - DS', 'hidden': 1});
  });
}

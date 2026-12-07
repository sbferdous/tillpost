// Copyright (c) 2026, Tillpost and contributors
// Automated test suite for Tillpost Complete Money Management & Financial Operations

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/finance_model.dart';
import 'package:app/screens/money_screen.dart';
import 'package:app/services/pos_api_service.dart';

void main() {
  group('Money Management Models Unit Tests', () {
    test('1. CanonicalAccountsModel parses all 6 account balances accurately', () {
      final json = {
        'shop_cash': 15000.0,
        'petty_cash': 2000.0,
        'bank': 50000.0,
        'bkash': 12000.0,
        'nagad': 8000.0,
        'card_settlement': 5500.0,
        'total_available': 87000.0,
      };

      final model = CanonicalAccountsModel.fromJson(json);
      expect(model.shopCash, 15000.0);
      expect(model.pettyCash, 2000.0);
      expect(model.bank, 50000.0);
      expect(model.bkash, 12000.0);
      expect(model.nagad, 8000.0);
      expect(model.cardSettlement, 5500.0);
      expect(model.totalAvailable, 87000.0);
    });

    test('2. MoneyFlowModel and PendingAttentionModel deserialize correctly', () {
      final flowJson = {
        'money_in': 45000.0,
        'money_out': 22000.0,
        'net_flow': 23000.0,
        'in_delta': 5000.0,
        'in_pct': 12.5,
        'in_trend': 'up',
        'direct_expenses': 4000.0,
        'supplier_settlements': 15000.0,
        'customer_collections': 42000.0,
        'transfers': 8000.0,
      };
      final flow = MoneyFlowModel.fromJson(flowJson);
      expect(flow.moneyIn, 45000.0);
      expect(flow.moneyOut, 22000.0);
      expect(flow.netFlow, 23000.0);
      expect(flow.inTrend, 'up');
      expect(flow.directExpenses, 4000.0);

      final attentionJson = {
        'pending_expenses': {'count': 2, 'amount': 1800.0},
        'pending_card_settlements': {'amount': 5500.0},
        'overdue_customer_receivables': {'count': 3, 'amount': 12500.0},
        'upcoming_supplier_payables': {'count': 1, 'amount': 20000.0},
        'unresolved_cash_discrepancies': {'count': 0, 'amount': 0.0},
      };
      final pa = PendingAttentionModel.fromJson(attentionJson);
      expect(pa.pendingExpensesCount, 2);
      expect(pa.pendingExpensesAmount, 1800.0);
      expect(pa.pendingCardSettlementsAmount, 5500.0);
      expect(pa.upcomingPayablesCount, 1);
    });

    test('3. CashbookTransaction parses running balances, flow types, and amounts', () {
      final txIn = CashbookTransaction.fromJson({
        'id': 'GL-001',
        'posting_date': '2026-11-01',
        'voucher_type': 'Payment Entry',
        'voucher_no': 'ACC-PAY-2026-00001',
        'account': 'Cash - DS',
        'money_in': 5000.0,
        'money_out': 0.0,
        'running_balance': 15000.0,
        'remarks': 'Customer due settlement',
      });
      expect(txIn.isIn, isTrue);
      expect(txIn.type, 'in');
      expect(txIn.amount, 5000.0);
      expect(txIn.runningBalance, 15000.0);

      final txOut = CashbookTransaction.fromJson({
        'id': 'GL-002',
        'posting_date': '2026-11-01',
        'voucher_type': 'Journal Entry',
        'voucher_no': 'ACC-JV-2026-00002',
        'account': 'Shop Bank - DS',
        'money_in': 0.0,
        'money_out': 2500.0,
        'running_balance': 47500.0,
        'remarks': 'Store electricity bill',
      });
      expect(txOut.isIn, isFalse);
      expect(txOut.type, 'out');
      expect(txOut.amount, 2500.0);
      expect(txOut.runningBalance, 47500.0);
    });

    test('4. CashSessionModel tracks register, operator, and discrepancy status', () {
      final session = CashSessionModel.fromJson({
        'name': 'FCS-2026-00001',
        'register': 'Main Counter',
        'operator': 'Administrator',
        'status': 'Closed',
        'opened_at': '2026-11-01 09:00:00',
        'closed_at': '2026-11-01 21:00:00',
        'opening_balance': 1000.0,
        'expected_closing': 15000.0,
        'counted_closing': 14950.0,
        'difference': -50.0,
        'discrepancy_reason': 'Minor coin shortage',
        'discrepancy_approval_status': 'Approved',
      });
      expect(session.cashRegister, 'Main Counter');
      expect(session.status, 'Closed');
      expect(session.openingBalance, 1000.0);
      expect(session.expectedClosing, 15000.0);
      expect(session.countedClosing, 14950.0);
      expect(session.difference, -50.0);
      expect(session.discrepancyApprovalStatus, 'Approved');
    });

    test('5. LoanRecordModel parses principal vs interest components and tenure', () {
      final loan = LoanRecordModel.fromJson({
        'name': 'LOAN-001',
        'loan_title': 'Shop SME Term Loan',
        'lender': 'BRAC Bank',
        'loan_type': 'Bank Loan',
        'principal_amount': 200000.0,
        'outstanding_balance': 160000.0,
        'total_principal_paid': 40000.0,
        'total_interest_paid': 8500.0,
        'monthly_emi': 10500.0,
        'status': 'Active',
        'loan_account': 'Secured Loans - DS',
      });
      expect(loan.outstandingPrincipal, 160000.0);
      expect(loan.principalAmount, 200000.0);
      expect(loan.totalPrincipalPaid, 40000.0);
      expect(loan.totalInterestPaid, 8500.0);
      expect(loan.monthlyEmi, 10500.0);
    });

    test('6. BudgetModel and RecurringObligationModel compute spending and limits', () {
      final bgt = BudgetModel.fromJson({
        'name': 'BGT-2026-11-TEA',
        'month': '2026-11',
        'category': 'Tea & Refreshments',
        'expense_account': 'Tea and Refreshment Expenses - DS',
        'budget_amount': 3000.0,
        'actual_spend': 1200.0,
        'remaining': 1800.0,
        'pct_consumed': 40.0,
        'status': 'Normal',
      });
      expect(bgt.monthlyBudget, 3000.0);
      expect(bgt.actualSpent, 1200.0);
      expect(bgt.remaining, 1800.0);
      expect(bgt.pctUsed, 40.0);

      final obl = RecurringObligationModel.fromJson({
        'name': 'OBL-001',
        'title': 'Shop Rent',
        'obligation_type': 'Rent',
        'amount': 25000.0,
        'frequency': 'Monthly',
        'day_of_month': 5,
        'responsible_person': 'Mother',
      });
      expect(obl.title, 'Shop Rent');
      expect(obl.amount, 25000.0);
      expect(obl.dayOfMonth, 5);
      expect(obl.responsiblePerson, 'Mother');
    });
  });

  group('MoneyScreen Widget Integration Tests', () {
    late MockClient mockClient;
    late PosApiService apiService;

    setUp(() {
      mockClient = MockClient((request) async {
        final path = request.url.path;

        if (path.contains('get_financial_overview') || path.contains('get_money_overview')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'summary': {
                'total_cash': 18500.0,
                'total_bank': 45000.0,
                'total_wallets': 12000.0,
                'total_liquid': 75500.0,
                'total_receivable': 8500.0,
                'total_payable': 14000.0,
                'total_loans': 150000.0,
                'purchasing': {
                  'total_purchases': 32000.0,
                  'invoice_count': 4,
                },
              },
              'canonical_accounts': {
                'shop_cash': 16500.0,
                'petty_cash': 2000.0,
                'bank': 45000.0,
                'bkash': 8000.0,
                'nagad': 4000.0,
                'card_settlement': 3500.0,
                'total_available': 75500.0,
              },
              'cash_accounts': [
                {'account': 'Cash - DS', 'name': 'Cash', 'type': 'Cash', 'balance': 16500.0},
                {'account': 'Petty Cash - DS', 'name': 'Petty Cash', 'type': 'Cash', 'balance': 2000.0},
              ],
              'bank_accounts': [
                {'account': 'Shop Bank - DS', 'name': 'Shop Bank', 'type': 'Bank', 'balance': 45000.0},
              ],
              'wallet_accounts': [
                {'account': 'bKash Wallet - DS', 'name': 'bKash', 'type': 'Bank', 'balance': 8000.0},
                {'account': 'Nagad Wallet - DS', 'name': 'Nagad', 'type': 'Bank', 'balance': 4000.0},
              ],
              'loan_accounts': [
                {'account': 'Secured Loans - DS', 'name': 'Secured Loans', 'type': 'Liability', 'balance': 150000.0},
              ],
              'recent_gl_entries': [
                {
                  'name': 'GL-101',
                  'posting_date': '2026-11-01',
                  'account': 'Cash - DS',
                  'debit': 4500.0,
                  'credit': 0.0,
                  'voucher_type': 'Sales Invoice',
                  'voucher_no': 'ACC-SINV-2026-00001',
                  'remarks': 'POS Cash Sale',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_cash_reconciliation')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-01',
              'cash_account': 'Cash - DS',
              'opening_cash': 1000.0,
              'cash_received': 4500.0,
              'cash_payouts': 500.0,
              'cash_removed': 0.0,
              'expected_cash': 5000.0,
              'counted_cash': 5000.0,
              'difference': 0.0,
              'status': 'Balanced',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_expense_accounts')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'expense_accounts': [
                {'account': 'Shop Rent - DS', 'name': 'Shop Rent', 'type': 'Expense'},
                {'account': 'Electricity Expenses - DS', 'name': 'Electricity Expenses', 'type': 'Expense'},
                {'account': 'Tea and Refreshment Expenses - DS', 'name': 'Tea & Refreshments', 'type': 'Expense'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_cashbook')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'total_count': 1,
              'transactions': [
                {
                  'id': 'GL-101',
                  'posting_date': '2026-11-01',
                  'creation': '2026-11-01 10:00:00',
                  'voucher_type': 'Sales Invoice',
                  'voucher_no': 'ACC-SINV-2026-00001',
                  'transaction_type': 'Sales',
                  'category': 'Sales',
                  'account': 'Cash - DS',
                  'account_name': 'Cash',
                  'party': 'Walk-In Customer',
                  'party_type': 'Customer',
                  'money_in': 4500.0,
                  'money_out': 0.0,
                  'net_amount': 4500.0,
                  'running_balance': 16500.0,
                  'remarks': 'POS Cash Sale invoice 00001',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_expense_vouchers')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'vouchers': [
                {
                  'name': 'FEV-2026-00001',
                  'client_tx_id': 'tx-exp-1',
                  'expense_category': 'Repairs & Maintenance',
                  'amount': 3500.0,
                  'status': 'Pending Approval',
                  'expense_account': 'Repairs and Maintenance - DS',
                  'payment_account': 'Cash - DS',
                  'mode_of_payment': 'Cash',
                  'transaction_date': '2026-11-01',
                  'recorded_by': 'Zahra',
                  'description': 'Replace shop front spotlight bulb',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_cash_sessions')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'sessions': [
                {
                  'name': 'FCS-001',
                  'register': 'Main Counter',
                  'operator': 'Administrator',
                  'status': 'Open',
                  'opened_at': '2026-11-01 09:30:00',
                  'opening_balance': 1000.0,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_recurring_obligations')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'obligations': [
                {
                  'name': 'OBL-001',
                  'title': 'Shop Rent',
                  'obligation_type': 'Rent',
                  'amount': 25000.0,
                  'frequency': 'Monthly',
                  'day_of_month': 5,
                  'responsible_person': 'Shop Owner',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_budgets')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'budgets': [
                {
                  'name': 'BGT-001',
                  'month': '2026-11',
                  'category': 'Tea & Refreshments',
                  'expense_account': 'Tea and Refreshment Expenses - DS',
                  'budget_amount': 3000.0,
                  'actual_spend': 1200.0,
                  'remaining': 1800.0,
                  'pct_consumed': 40.0,
                  'status': 'Normal',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_loan_records')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'loans': [
                {
                  'name': 'LOAN-001',
                  'loan_title': 'Term Financing',
                  'lender': 'Dhaka Bank',
                  'loan_type': 'Bank Loan',
                  'principal_amount': 200000.0,
                  'outstanding_balance': 150000.0,
                  'total_principal_paid': 50000.0,
                  'total_interest_paid': 12000.0,
                  'monthly_emi': 11000.0,
                  'status': 'Active',
                  'loan_account': 'Secured Loans - DS',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_expense_policy')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'policy': {
                'staff_max_self_approval': 500.0,
                'manager_max_approval': 5000.0,
                'mandatory_approval_categories': 'Shop Rent, Salary, Repairs',
                'require_receipt_threshold': 1000.0,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(jsonEncode({'success': true}), 200, headers: {'content-type': 'application/json'});
      });

      apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);
    });

    testWidgets('7. MoneyScreen renders all 11 canonical tabs and navigates cleanly', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(body: MoneyScreen(apiService: apiService)),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 0: Overview
      expect(find.text('TOTAL LIQUID ASSETS'), findsOneWidget);
      expect(find.text('৳75500'), findsAtLeastNWidgets(1));
      expect(find.text('Shop Cash'), findsOneWidget);
      expect(find.text('Petty Cash'), findsAtLeastNWidgets(1));
      expect(find.text('Shop Bank'), findsAtLeastNWidgets(1));
      expect(find.text('bKash Wallet'), findsOneWidget);

      // Tab 1: Cashbook
      await tester.tap(find.text('Cashbook'));
      await tester.pumpAndSettle();
      expect(find.text('Unified Cashbook & Transaction Register'), findsOneWidget);
      expect(find.text('POS Cash Sale invoice 00001'), findsOneWidget);
      expect(find.text('৳4500'), findsAtLeastNWidgets(1));

      // Tab 2: Cash Reconciliation
      await tester.tap(find.text('Cash Reconciliation'));
      await tester.pumpAndSettle();
      expect(find.text('Cash Desk End-of-Day Reconciliation'), findsOneWidget);
      expect(find.text('Re-Calculate Till'), findsOneWidget);
      expect(find.text('STATUS: BALANCED'), findsOneWidget);

      // Tab 3: Expenses
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Operational Expenses'), findsOneWidget);
      expect(find.text('Record Expense'), findsOneWidget);
      expect(find.text('Expense Vouchers & Approvals'), findsOneWidget);

      // Tab 4: Receive & Pay
      await tester.tap(find.text('Receive & Pay'));
      await tester.pumpAndSettle();
      expect(find.text('Customer Due Collection (Halkhata)'), findsOneWidget);
      expect(find.text('Supplier Bill Settlement (Payable)'), findsOneWidget);

      // Tab 5: Transfers & Settlements
      await tester.tap(find.text('Transfers & Settlements'));
      await tester.pumpAndSettle();
      expect(find.text('Internal Account Transfer'), findsOneWidget);
      expect(find.text('Card Settlement Batch Clearing'), findsOneWidget);

      // Tab 6: Account Verification
      await tester.tap(find.text('Account Verification'));
      await tester.pumpAndSettle();
      expect(find.text('Bank & Wallet Statement Verification'), findsOneWidget);

      // Tab 7: Loans & Equity
      await tester.tap(find.text('Loans & Equity'));
      await tester.pumpAndSettle();
      expect(find.text('Loans, Financing & Owner Equity'), findsOneWidget);
      expect(find.text('Term Financing (Dhaka Bank)'), findsOneWidget);

      // Tab 8: Recurring & Budgets
      await tester.tap(find.text('Recurring & Budgets'));
      await tester.pumpAndSettle();
      expect(find.text('Recurring Obligations & Monthly Budgets'), findsOneWidget);
      expect(find.text('Shop Rent'), findsOneWidget);
      expect(find.text('Tea & Refreshments'), findsOneWidget);

      // Tab 9: Purchasing Payables
      await tester.tap(find.text('Purchasing Payables'));
      await tester.pumpAndSettle();
      expect(find.text('Purchasing Payables & Procurement Overview'), findsOneWidget);

      // Tab 10: Policy & Settings
      await tester.tap(find.text('Policy & Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Financial Controls & Approval Policies'), findsOneWidget);
      expect(find.text('Staff Self-Approval Limit'), findsOneWidget);
    });
  });
}

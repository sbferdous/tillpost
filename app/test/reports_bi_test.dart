// Copyright (c) 2026, Tillpost and contributors
// For license information, please see license.txt

import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/report_models.dart';
import 'package:app/screens/reports_screen.dart';
import 'package:app/services/pos_api_service.dart';

void main() {
  group('Tillpost Business Intelligence & Analytics Unit & Model Tests', () {
    test('1. Deserializes ExecutiveOverviewReport and KpiMetric correctly', () {
      final json = {
        'period': {
          'preset': '30d',
          'from_date': '2026-10-01',
          'to_date': '2026-10-31',
          'comp_from': '2026-09-01',
          'comp_to': '2026-09-30',
          'compare_with': 'prev_period',
        },
        'kpis': {
          'gross_sales': {
            'title': 'Gross Sales',
            'value': 250000.0,
            'comp_value': 200000.0,
            'delta': 50000.0,
            'pct_change': 25.0,
            'trend': 'up',
            'explanation': 'Total sales before returns',
            'drill_down_target': 'sales_register',
          },
          'gross_profit': {
            'title': 'Gross Profit',
            'value': 75000.0,
            'comp_value': 60000.0,
            'delta': 15000.0,
            'pct_change': 25.0,
            'trend': 'up',
            'explanation': 'Revenue minus COGS',
            'drill_down_target': 'gross_profit',
          },
        },
        'insights_count': 3,
        'critical_insights_count': 1,
      };

      final report = ExecutiveOverviewReport.fromJson(json);
      expect(report.preset, '30d');
      expect(report.fromDate, '2026-10-01');
      expect(report.kpis.containsKey('gross_sales'), isTrue);
      final gs = report.kpis['gross_sales']!;
      expect(gs.value, 250000.0);
      expect(gs.pctChange, 25.0);
      expect(gs.trend, 'up');
      expect(report.insightsCount, 3);
      expect(report.criticalInsightsCount, 1);
    });

    test('2. Deserializes BusinessInsight models with priority and actions', () {
      final json = {
        'id': 'low_stock_KURTI_01',
        'priority': 'Critical',
        'category': 'Inventory',
        'title': 'Low Stock: Cotton Kurti Red',
        'explanation': 'Only 2 units left in Stores - DS',
        'evidence': 'Item: KURTI-01 | Qty: 2',
        'recommended_action': 'Reorder from Islampur market',
        'action_type': 'navigate_purchasing',
        'action_payload': {'item_code': 'KURTI-01'},
        'status': 'Active',
      };

      final insight = BusinessInsight.fromJson(json);
      expect(insight.id, 'low_stock_KURTI_01');
      expect(insight.priority, 'Critical');
      expect(insight.category, 'Inventory');
      expect(insight.actionType, 'navigate_purchasing');
      expect(insight.actionPayload['item_code'], 'KURTI-01');
    });

    test('3. Deserializes AI Settings and Data Diagnostics models', () {
      final aiJson = {
        'enabled': true,
        'provider': 'openai_compatible',
        'api_endpoint': 'http://127.0.0.1:3001/v1',
        'model': 'gpt-4o-mini',
        'monthly_budget': 1000,
        'requests_this_month': 42,
        'anonymize_data': true,
        'has_api_key': true,
      };
      final ai = AiSettingsModel.fromJson(aiJson);
      expect(ai.enabled, isTrue);
      expect(ai.provider, 'openai_compatible');
      expect(ai.requestsThisMonth, 42);

      final diagJson = {
        'code': 'NEGATIVE_STOCK',
        'severity': 'Critical',
        'title': 'Negative Stock Balances',
        'description': 'Discrepancy in warehouse',
        'affected_count': 1,
        'sample_items': ['ITEM-A (-3 in Stores)'],
        'action_label': 'Create Stock Reconciliation',
        'action_target': 'stock_reconciliation',
      };
      final diag = DataDiagnosticItem.fromJson(diagJson);
      expect(diag.code, 'NEGATIVE_STOCK');
      expect(diag.severity, 'Critical');
      expect(diag.sampleItems.first, contains('ITEM-A'));
    });
  });

  group('ReportsScreen Widget & Interaction Tests', () {
    late PosApiService mockApi;

    setUp(() {
      http.Response jsonResp(Map<String, dynamic> data, [int status = 200]) {
        return http.Response(
          jsonEncode(data),
          status,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }

      final mockClient = MockClient((request) async {
        final uri = request.url.toString();

        if (uri.contains('get_executive_overview')) {
          return jsonResp({
              'message': {
                'success': true,
                'period': {
                  'preset': '30d',
                  'from_date': '2026-10-01',
                  'to_date': '2026-10-31',
                  'comp_from': '2026-09-01',
                  'comp_to': '2026-09-30',
                  'compare_with': 'prev_period',
                },
                'kpis': {
                  'gross_sales': {
                    'title': 'Gross Sales',
                    'value': 150000.0,
                    'comp_value': 120000.0,
                    'delta': 30000.0,
                    'pct_change': 25.0,
                    'trend': 'up',
                    'explanation': 'Total sales before returns',
                    'drill_down_target': 'sales_register',
                  },
                  'net_sales': {
                    'title': 'Net Sales',
                    'value': 145000.0,
                    'comp_value': 118000.0,
                    'delta': 27000.0,
                    'pct_change': 22.8,
                    'trend': 'up',
                    'explanation': 'Net sales after returns',
                    'drill_down_target': 'item_wise_sales',
                  },
                  'gross_profit': {
                    'title': 'Gross Profit',
                    'value': 45000.0,
                    'comp_value': 35000.0,
                    'delta': 10000.0,
                    'pct_change': 28.5,
                    'trend': 'up',
                    'explanation': 'Gross profit using ERPNext COGS',
                    'drill_down_target': 'gross_profit',
                  },
                  'gross_margin': {
                    'title': 'Gross Margin %',
                    'value': 31.0,
                    'comp_value': 29.6,
                    'delta': 1.4,
                    'pct_change': 4.7,
                    'trend': 'up',
                    'benchmark_status': 'healthy',
                    'explanation': 'Realized profit margin',
                    'drill_down_target': 'category_profitability',
                  },
                  'cash_collected': {
                    'title': 'Cash Collected',
                    'value': 140000.0,
                    'comp_value': 115000.0,
                    'delta': 25000.0,
                    'pct_change': 21.7,
                    'trend': 'up',
                    'explanation': 'Actual payments received',
                    'drill_down_target': 'payment_distribution',
                  },
                  'customer_outstanding': {
                    'title': 'Customer Dues (Halkhata)',
                    'value': 12500.0,
                    'explanation': 'Unpaid accounts receivable',
                    'drill_down_target': 'halkhata_ageing',
                  },
                  'supplier_outstanding': {
                    'title': 'Supplier Payables',
                    'value': 35000.0,
                    'explanation': 'Unpaid wholesale invoices',
                    'drill_down_target': 'accounts_payable',
                  },
                  'stock_valuation': {
                    'title': 'Inventory Valuation',
                    'value': 420000.0,
                    'total_units': 850,
                    'explanation': 'Valuation of inventory on hand',
                    'drill_down_target': 'stock_balance',
                  },
                },
                'insights_count': 1,
                'critical_insights_count': 1,
              }
          });
        } else if (uri.contains('get_business_insights')) {
          return jsonResp({
              'message': {
                'success': true,
                'insights': [
                  {
                    'id': 'low_stock_TEST_01',
                    'priority': 'Critical',
                    'category': 'Inventory',
                    'title': 'Low Stock: Cotton Saree',
                    'explanation': 'Only 1 unit remaining in Stores - DS',
                    'evidence': 'Item: SAREE-01 | Qty: 1',
                    'recommended_action': 'Reorder from Islampur wholesale market',
                    'action_type': 'navigate_purchasing',
                    'action_payload': {'item_code': 'SAREE-01'},
                    'status': 'Active',
                  }
                ],
                'total_count': 1,
              }
          });
        } else if (uri.contains('get_sales_analytics')) {
          return jsonResp({
              'message': {
                'success': true,
                'from_date': '2026-10-01',
                'to_date': '2026-10-31',
                'summary': {
                  'gross_sales': 150000.0,
                  'net_sales': 145000.0,
                  'invoice_count': 45,
                  'total_items_sold': 120,
                  'average_ticket': 3333.33,
                  'gross_profit': 45000.0,
                  'profit_margin': 31.0,
                },
                'daily_trend': [
                  {'date': '2026-10-30', 'total': 12500.0, 'count': 4, 'has_historical': false},
                  {'date': '2026-10-31', 'total': 15000.0, 'count': 5, 'has_historical': false},
                ],
                'category_performance': [
                  {
                    'category': 'Saree',
                    'revenue': 80000.0,
                    'cogs': 50000.0,
                    'gross_profit': 30000.0,
                    'gross_margin_pct': 37.5,
                    'qty_sold': 40,
                    'share_pct': 53.3,
                  }
                ],
                'top_by_revenue': [
                  {
                    'item_code': 'SAREE-01',
                    'item_name': 'Jamdani Cotton Saree',
                    'category': 'Saree',
                    'revenue': 45000.0,
                    'cogs': 28000.0,
                    'gross_profit': 17000.0,
                    'gross_margin_pct': 37.7,
                    'qty_sold': 15,
                  }
                ],
                'top_by_profit': [],
                'payment_mix': [
                  {'mode': 'Cash', 'total': 90000.0, 'count': 25, 'share_pct': 60.0},
                  {'mode': 'bKash', 'total': 60000.0, 'count': 20, 'share_pct': 40.0},
                ],
              }
          });
        } else if (uri.contains('get_inventory_intelligence')) {
          return jsonResp({
              'message': {
                'success': true,
                'total_valuation': 420000.0,
                'stock_ageing': [
                  {'bucket': '0_30', 'label': '0 - 30 Days', 'value': 250000.0, 'qty': 500, 'share_pct': 59.5},
                  {'bucket': '31_60', 'label': '31 - 60 Days', 'value': 120000.0, 'qty': 250, 'share_pct': 28.6},
                  {'bucket': '61_90', 'label': '61 - 90 Days', 'value': 35000.0, 'qty': 70, 'share_pct': 8.3},
                  {'bucket': '90_plus', 'label': '90+ Days', 'value': 15000.0, 'qty': 30, 'share_pct': 3.6},
                ],
                'dead_stock': {'total_dead_stock_items': 1, 'total_tied_up_capital': 15000.0, 'items': []},
                'pending_intake': {'total_pending_items': 0, 'items': []},
              }
          });
        } else if (uri.contains('get_purchasing_analytics')) {
          return jsonResp({
              'message': {
                'success': true,
                'summary': {
                  'gross_spend': 120000.0,
                  'returns_value': 5000.0,
                  'net_spend': 115000.0,
                  'landed_expenses': 3500.0,
                },
                'vendor_breakdown': [],
                'price_history': [],
              }
          });
        } else if (uri.contains('get_customer_intelligence')) {
          return jsonResp({
              'message': {
                'success': true,
                'customer_overview': {'total_registered': 45, 'active_customers': 38},
                'vip_customers': [],
                'loyalty_metrics': {'liability_bdt': 450.0},
                'halkhata_ageing': {'buckets': []},
              }
          });
        } else if (uri.contains('get_financial_health')) {
          return jsonResp({
              'message': {
                'success': true,
                'pnl': {'total_income': 150000.0, 'total_expense': 105000.0, 'net_profit': 45000.0},
                'balance_sheet': {'total_assets': 520000.0, 'total_liabilities': 35000.0, 'total_equity': 485000.0},
                'cash_flow': {'net_cash_flow': 32000.0},
                'business_explanation': 'Your business generated a net profit of ৳45,000.00 this month.',
              }
          });
        } else if (uri.contains('get_data_health_diagnostics')) {
          return jsonResp({
              'message': {
                'success': true,
                'diagnostics': [
                  {
                    'code': 'MISSING_VALUATION_RATE',
                    'severity': 'Warning',
                    'title': '1 Items Missing Valuation Rate',
                    'description': 'Stock valuation needs rate update',
                    'affected_count': 1,
                    'sample_items': ['ITEM-X'],
                    'action_label': 'Update Item Rates',
                    'action_target': 'item_master',
                  }
                ],
                'healthy': false,
              }
          });
        } else if (uri.contains('get_ai_status')) {
          return jsonResp({
              'message': {
                'enabled': true,
                'provider': 'openai_compatible',
                'api_endpoint': 'http://127.0.0.1:3001/v1',
                'model': 'gpt-4o-mini',
                'monthly_budget': 1000,
                'requests_this_month': 5,
                'anonymize_data': true,
                'has_api_key': true,
              }
          });
        } else if (uri.contains('update_insight_status')) {
          return jsonResp({'message': {'success': true}});
        }

        return jsonResp({'message': {'success': true}});
      });

      mockApi = PosApiService(baseUrl: 'http://mock', client: mockClient);
    });

    testWidgets('4. ReportsScreen boots with filter bar, 8 tabs, and 8 KPI cards', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsScreen(apiService: mockApi),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Verify Header
      expect(find.text('Business Intelligence & Reports'), findsOneWidget);

      // Verify Date Filters
      expect(find.text('Date Range: '), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Last 7 Days'), findsOneWidget);
      expect(find.text('Last 30 Days'), findsOneWidget);
      expect(find.text('Custom Range'), findsOneWidget);

      // Verify 8 Core KPI Cards
      expect(find.text('Gross Sales'), findsOneWidget);
      expect(find.text('Net Sales'), findsOneWidget);
      expect(find.text('Gross Profit'), findsOneWidget);
      expect(find.text('Gross Margin %'), findsOneWidget);
      expect(find.text('Cash Collected'), findsOneWidget);
      expect(find.text('Customer Dues (Halkhata)'), findsOneWidget);
      expect(find.text('Supplier Payables'), findsOneWidget);
      expect(find.text('Inventory Valuation'), findsOneWidget);

      // Verify KPI values rendered
      expect(find.text('৳150000'), findsOneWidget);
      expect(find.text('৳145000'), findsOneWidget);
      expect(find.text('৳45000'), findsOneWidget);
      expect(find.text('31.0%'), findsOneWidget);

      // Verify Business Insight Card
      expect(find.text('Business Insights & Action Centre'), findsOneWidget);
      expect(find.text('Low Stock: Cotton Saree'), findsOneWidget);
      expect(find.text('Take Action'), findsOneWidget);

      // Test Drill-down modal on KPI tap
      await tester.tap(find.text('Gross Sales'));
      await tester.pumpAndSettle();
      expect(find.text('Drill-down destination: sales_register (Filtered to active date range)'), findsOneWidget);

      // Close modal
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Test Insight Action modal
      await tester.tap(find.text('Take Action'));
      await tester.pumpAndSettle();
      expect(find.text('Recommended Action: Reorder from Islampur wholesale market'), findsOneWidget);
      expect(find.text('Execute Action'), findsOneWidget);
      expect(find.text('Mark Reviewed'), findsOneWidget);

      // Tap Mark Reviewed
      await tester.tap(find.text('Mark Reviewed'));
      await tester.pumpAndSettle();
    });

    testWidgets('5. ReportsScreen switches to Sales & Profit tab cleanly', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsScreen(apiService: mockApi),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Switch to Sales & Profit tab
      await tester.tap(find.text('Sales & Profit'));
      await tester.pumpAndSettle();

      expect(find.text('Dynamic Category Breakdown & Margin %'), findsOneWidget);
      expect(find.text('Saree'), findsOneWidget);
      expect(find.text('Jamdani Cotton Saree'), findsOneWidget);
      expect(find.text('Payment Method Distribution'), findsOneWidget);
      expect(find.text('bKash'), findsOneWidget);
    });

    testWidgets('6. ReportsScreen switches to Financial Health & Data Health tabs', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      String? healthTarget;
      String? healthItem;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsScreen(
              apiService: mockApi,
              onDataHealthAction: (target, item) {
                healthTarget = target;
                healthItem = item;
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Scroll and switch to Financial Health tab
      await tester.ensureVisible(find.text('Financial Health'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Financial Health'));
      await tester.pumpAndSettle();

      expect(find.text('In Plain Business Language'), findsOneWidget);
      expect(find.text('Profit & Loss Summary (GL Source)'), findsOneWidget);
      expect(find.text('Balance Sheet Highlights'), findsOneWidget);
      expect(find.text('Operating Cash Flow'), findsOneWidget);

      // Scroll and switch to Data Health tab
      await tester.ensureVisible(find.text('Data Health (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Data Health (1)'));
      await tester.pumpAndSettle();

      expect(find.text('Data Integrity & Diagnostic Audit'), findsOneWidget);
      expect(find.text('1 Items Missing Valuation Rate'), findsOneWidget);
      expect(find.text('Update Item Rates'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward), findsOneWidget);

      // The fix button deep-links to the backend's action_target with the first affected item.
      await tester.tap(find.text('Update Item Rates'));
      await tester.pumpAndSettle();
      expect(healthTarget, 'item_master');
      expect(healthItem, 'ITEM-X');
    });

    testWidgets('7. ReportsScreen switches to AI Assistant tab and opens settings', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1920, 1080));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsScreen(apiService: mockApi),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Scroll and switch to AI Assistant tab
      await tester.ensureVisible(find.text('AI Assistant'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI Assistant'));
      await tester.pumpAndSettle();

      expect(find.text('Grounded Business Intelligence Assistant'), findsOneWidget);
      expect(find.text("Summarize today's performance"), findsOneWidget);

      // Open AI Settings
      await tester.tap(find.byIcon(Icons.settings_suggest));
      await tester.pumpAndSettle();

      expect(find.text('AI Assistant Configuration'), findsOneWidget);
      expect(find.text('OpenAI-Compatible Endpoint URL'), findsOneWidget);
      expect(find.text('Anonymize Shop Data'), findsOneWidget);
      expect(find.text('Test Connection'), findsOneWidget);
      expect(find.text('Save Settings'), findsOneWidget);
    });
  });
}

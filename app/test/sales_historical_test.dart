import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:app/models/historical_sales_model.dart';
import 'package:app/screens/sales_screen.dart';
import 'package:app/screens/reports_screen.dart';
import 'package:app/services/pos_api_service.dart';

class MockSalesHttpHandler extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final uri = request.url;
    final path = uri.path;

    if (path.contains('get_sales_invoices')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'invoices': [
            {
              'name': 'ACC-SINV-2024-00001',
              'customer': 'Walk-in Customer',
              'customer_name': 'Walk-in Customer',
              'posting_date': '2024-06-10',
              'posting_time': '14:30:00',
              'grand_total': 4500.0,
              'paid_amount': 4500.0,
              'outstanding_amount': 0.0,
              'status': 'Paid',
              'docstatus': 1,
              'is_pos': 1,
              'cashier': 'Rafi',
            }
          ],
          'total_count': 1,
          'page': 1,
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.contains('get_sales_invoice_detail')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'invoice': {
            'name': 'ACC-SINV-2024-00001',
            'customer': 'Walk-in Customer',
            'customer_name': 'Walk-in Customer',
            'posting_date': '2024-06-10',
            'posting_time': '14:30:00',
            'grand_total': 4500.0,
            'net_total': 4500.0,
            'paid_amount': 4500.0,
            'change_amount': 0.0,
            'outstanding_amount': 0.0,
            'status': 'Paid',
            'docstatus': 1,
            'is_pos': 1,
            'cashier': 'Rafi',
            'remarks': 'POS Cashier: Rafi',
            'items': [
              {
                'item_code': 'FER-SR-01001-FS',
                'item_name': 'Cotton Jamdani',
                'qty': 1.0,
                'rate': 4500.0,
                'amount': 4500.0,
                'uom': 'Nos',
              }
            ],
            'payments': [
              {'mode_of_payment': 'Cash', 'amount': 4500.0}
            ],
          },
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.contains('get_sales_calendar')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'year': 2024,
          'month': 6,
          'month_name': 'June',
          'days_in_month': 30,
          'first_day_weekday': 5, // Saturday
          'summary': {
            'total_sales': 35000.0,
            'live_sales': 15000.0,
            'historical_sales': 20000.0,
            'live_invoices_count': 3,
            'historical_days_count': 2,
            'active_days_count': 3,
          },
          'days': {
            '2024-06-10': {
              'date': '2024-06-10',
              'day': 10,
              'has_sales': true,
              'sales_type': 'mixed',
              'total_sales': 14500.0,
              'live_total': 4500.0,
              'live_count': 1,
              'live_invoices': [
                {'name': 'ACC-SINV-2024-00001', 'amount': 4500.0}
              ],
              'historical_total': 10000.0,
              'historical_cash': 7000.0,
              'historical_credit': 3000.0,
              'historical_notes': 'June Festival rush',
            },
            '2024-06-11': {
              'date': '2024-06-11',
              'day': 11,
              'has_sales': true,
              'sales_type': 'historical',
              'total_sales': 10000.0,
              'live_total': 0.0,
              'live_count': 0,
              'live_invoices': [],
              'historical_total': 10000.0,
              'historical_cash': 10000.0,
              'historical_credit': 0.0,
              'historical_notes': 'Full cash day',
            },
            '2024-06-12': {
              'date': '2024-06-12',
              'day': 12,
              'has_sales': false,
              'sales_type': 'none',
              'total_sales': 0.0,
              'live_total': 0.0,
              'live_count': 0,
              'live_invoices': [],
              'historical_total': 0.0,
              'historical_cash': 0.0,
              'historical_credit': 0.0,
              'historical_notes': '',
            },
          },
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.contains('get_historical_sales')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'records': [
            {
              'name': 'HIST-REC-01',
              'sales_date': '2024-06-10',
              'total_sales': 10000.0,
              'cash_sales': 7000.0,
              'credit_sales': 3000.0,
              'notes': 'June Festival rush',
              'source': 'Historical Import',
              'import_batch': 'HIST-20240610',
              'creation': '2024-06-10 10:00:00',
            }
          ],
          'total_count': 1,
          'page': 1,
          'summary': {
            'total_sales': 10000.0,
            'cash_sales': 7000.0,
            'credit_sales': 3000.0,
          },
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.contains('parse_and_validate_historical_sales')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'headers': ['Date', 'Total Sales', 'Cash Sales', 'Credit Sales', 'Notes'],
          'mapped_fields': {
            'Date': 'sales_date',
            'Total Sales': 'total_sales',
            'Cash Sales': 'cash_sales',
            'Credit Sales': 'credit_sales',
            'Notes': 'notes',
          },
          'total_rows': 2,
          'valid_count': 2,
          'error_count': 0,
          'duplicate_in_file_count': 0,
          'existing_in_db_count': 0,
          'existing_dates': [],
          'errors': [],
          'preview_rows': [
            {
              'sales_date': '2024-06-01',
              'total_sales': 12000.0,
              'cash_sales': 10000.0,
              'credit_sales': 2000.0,
              'notes': 'Import preview row 1',
            },
            {
              'sales_date': '2024-06-02',
              'total_sales': 15000.0,
              'cash_sales': 11000.0,
              'credit_sales': 4000.0,
              'notes': 'Import preview row 2',
            },
          ],
          'total_sales_sum': 27000.0,
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    if (path.contains('get_sales_analytics')) {
      final body = jsonEncode({
        'message': {
          'success': true,
          'from_date': '2024-06-01',
          'to_date': '2024-06-30',
          'summary': {
            'gross_sales': 35000.0,
            'net_sales': 35000.0,
            'live_gross_sales': 15000.0,
            'historical_gross_sales': 20000.0,
            'historical_cash_sales': 17000.0,
            'historical_credit_sales': 3000.0,
            'historical_days_count': 2,
            'invoice_count': 3,
            'total_items_sold': 5.0,
            'average_ticket': 5000.0,
            'total_cogs': 18000.0,
            'gross_profit': 17000.0,
            'profit_margin': 48.6,
            'today_sales': 4500.0,
            'yesterday_sales': 4000.0,
            'day_growth_pct': 12.5,
          },
          'daily_trend': [
            {'date': '2024-06-10', 'total': 14500.0, 'live_total': 4500.0, 'historical_total': 10000.0, 'count': 1, 'has_historical': true},
          ],
          'category_breakdown': [
            {'category': 'Saree', 'total': 35000.0, 'qty': 5.0, 'percentage': 100.0}
          ],
          'payment_distribution': [
            {'mode': 'Cash', 'total': 32000.0, 'count': 4, 'percentage': 91.4},
            {'mode': 'Credit / Halkhata', 'total': 3000.0, 'count': 1, 'percentage': 8.6},
          ],
          'top_products': [],
          'forecasting': {
            'insufficient_data': true,
            'message': 'Forecasting baseline requires 14 days.',
            'projected_daily_sales': 0.0,
            'projected_trend': [],
          },
        }
      });
      return http.StreamedResponse(
        Stream.value(utf8.encode(body)),
        200,
        headers: {'content-type': 'application/json'},
      );
    }

    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'message': {'success': true}}))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  late PosApiService apiService;

  setUp(() {
    apiService = PosApiService(
      baseUrl: 'http://tillpost.localhost:8000',
      client: MockSalesHttpHandler(),
    );
  });

  group('Historical Sales Models & Serialization Tests', () {
    test('HistoricalSaleListItem parses JSON correctly', () {
      final json = {
        'name': 'HIST-2024-01',
        'sales_date': '2024-06-01',
        'total_sales': 15000.5,
        'cash_sales': 10000.0,
        'credit_sales': 5000.5,
        'notes': 'Test notes',
        'source': 'Halkhata Book',
        'import_batch': 'BATCH-001',
        'creation': '2024-06-01',
      };
      final item = HistoricalSaleListItem.fromJson(json);
      expect(item.name, 'HIST-2024-01');
      expect(item.salesDate, '2024-06-01');
      expect(item.totalSales, 15000.5);
      expect(item.cashSales, 10000.0);
      expect(item.creditSales, 5000.5);
      expect(item.notes, 'Test notes');
      expect(item.source, 'Halkhata Book');
    });

    test('HistoricalValidationResult parses JSON correctly', () {
      final json = {
        'success': true,
        'headers': ['Date', 'Total Sales'],
        'mapped_fields': {'Date': 'sales_date', 'Total Sales': 'total_sales'},
        'total_rows': 10,
        'valid_count': 9,
        'error_count': 1,
        'duplicate_in_file_count': 0,
        'existing_in_db_count': 2,
        'existing_dates': ['2024-06-01', '2024-06-02'],
        'errors': [
          {'row': 5, 'error': 'Corrupt date'}
        ],
        'preview_rows': [
          {'sales_date': '2024-06-01', 'total_sales': 5000.0}
        ],
        'total_sales_sum': 45000.0,
      };
      final res = HistoricalValidationResult.fromJson(json);
      expect(res.success, isTrue);
      expect(res.totalRows, 10);
      expect(res.validCount, 9);
      expect(res.errorCount, 1);
      expect(res.existingInDbCount, 2);
      expect(res.totalSalesSum, 45000.0);
    });

    test('SalesCalendarMonth parses JSON correctly', () {
      final json = {
        'year': 2024,
        'month': 6,
        'month_name': 'June',
        'days_in_month': 30,
        'first_day_weekday': 5,
        'summary': {
          'total_sales': 100000.0,
          'live_sales': 60000.0,
          'historical_sales': 40000.0,
          'live_invoices_count': 12,
          'historical_days_count': 5,
          'active_days_count': 15,
        },
        'days': {
          '2024-06-10': {
            'date': '2024-06-10',
            'day': 10,
            'has_sales': true,
            'sales_type': 'mixed',
            'total_sales': 14500.0,
            'live_total': 4500.0,
            'live_count': 1,
            'live_invoices': [],
            'historical_total': 10000.0,
            'historical_cash': 7000.0,
            'historical_credit': 3000.0,
            'historical_notes': 'Mixed day',
          }
        }
      };
      final cal = SalesCalendarMonth.fromJson(json);
      expect(cal.year, 2024);
      expect(cal.month, 6);
      expect(cal.monthName, 'June');
      expect(cal.totalSales, 100000.0);
      expect(cal.liveSales, 60000.0);
      expect(cal.historicalSales, 40000.0);
      expect(cal.days.containsKey('2024-06-10'), isTrue);
      expect(cal.days['2024-06-10']!.salesType, 'mixed');
    });
  });

  group('Sales Screen Widget & Calendar Integration Tests', () {
    testWidgets('SalesScreen toggles between Invoices and Calendar views', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Initial view: Invoices tab is active
      expect(find.text('Sales Invoices'), findsOneWidget);
      expect(find.text('Invoices'), findsWidgets);
      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('ACC-SINV-2024-00001'), findsWidgets);

      // 2. Switch to Calendar tab
      await tester.tap(find.text('Calendar'));
      await tester.pumpAndSettle();

      // Month name and KPI badges rendered
      expect(find.text('June 2024'), findsOneWidget);
      expect(find.text('Total Sales: '), findsOneWidget);
      expect(find.text('Live POS: '), findsOneWidget);
      expect(find.text('Historical Halkhata: '), findsOneWidget);

      // Day cell with mixed sales type rendered
      expect(find.text('MIX'), findsWidgets);

      // 3. Switch back to Invoices
      await tester.tap(find.text('Invoices').first);
      await tester.pumpAndSettle();
      expect(find.text('ACC-SINV-2024-00001'), findsWidgets);
    });

    testWidgets('SalesScreen opens Historical Import dialog and validates CSV', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SalesScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Click "Import Sales" button
      await tester.tap(find.text('Import Sales'));
      await tester.pumpAndSettle();

      // Dialog opens
      expect(find.text('Import Historical Sales (Halkhata Spreadsheet)'), findsOneWidget);
      expect(find.text('Insert Sample Template'), findsOneWidget);

      // Insert sample template
      await tester.tap(find.text('Insert Sample Template'));
      await tester.pumpAndSettle();

      // Validate & Preview
      await tester.tap(find.text('Validate & Preview'));
      await tester.pumpAndSettle();

      // Preview Step displays summary
      expect(find.text('Valid Rows'), findsOneWidget);
      expect(find.text('Skip duplicates (Recommended)'), findsOneWidget);
      expect(find.text('Confirm & Import (2 rows)'), findsOneWidget);

      // Cancel dialog
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Import Historical Sales (Halkhata Spreadsheet)'), findsNothing);
    });

    testWidgets('ReportsScreen displays combined gross sales and Halkhata breakdown subtitle', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Check Gross Revenue card displays combined revenue and Halkhata subtitle
      expect(find.text('GROSS REVENUE'), findsOneWidget);
      expect(find.text('৳35000'), findsWidgets);
      expect(find.text('Live: ৳15000 • Halkhata: ৳20000'), findsOneWidget);

      // Check Payment Distribution includes Credit / Halkhata (scroll down)
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.text('Credit / Halkhata'), findsOneWidget);
    });
  });
}

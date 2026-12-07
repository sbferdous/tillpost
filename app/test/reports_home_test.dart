import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/reports/reports_home.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _sales(double gross, double profit) => {
  'success': true,
  'summary': {'gross_sales': gross, 'gross_profit': profit, 'gross_margin_pct': gross > 0 ? profit / gross * 100 : 0, 'invoice_count': 10, 'units_sold': 14},
  'daily_trend': [
    {'date': '2026-11-01', 'total': gross * 0.4},
    {'date': '2026-11-02', 'total': gross * 0.6},
  ],
  'hourly_distribution': [
    {'hour': '17:00', 'sales': 9000},
    {'hour': '18:00', 'sales': 1000},
  ],
  'day_of_week_distribution': [
    {'day': 'Friday', 'sales': 12000},
    {'day': 'Monday', 'sales': 3000},
  ],
  'category_performance': [
    {'category': 'Saree', 'revenue': gross * 0.7, 'gross_profit': profit * 0.7, 'gross_margin_pct': 30, 'qty_sold': 5, 'share_pct': 70},
  ],
  'top_by_revenue': [
    {'item_name': 'Jamdani Saree', 'category': 'Saree', 'revenue': 9000, 'gross_profit': 3000, 'gross_margin_pct': 33, 'qty_sold': 3},
  ],
  'loss_makers': [
    {'item_name': 'Old Kurti', 'revenue': 500, 'cogs': 800, 'gross_profit': -300},
  ],
  'payment_mix': [
    {'mode': 'Cash', 'total': 8000},
    {'mode': 'bKash', 'total': 4000},
  ],
};

PosApiService _api() => PosApiService(
  baseUrl: 'http://127.0.0.1:8082',
  client: MockClient((req) async {
    final m = req.url.pathSegments.last.split('.').last;
    final from = req.url.queryParameters['from_date'] ?? '';
    return switch (m) {
      // The earlier period sold less, so this period is "up".
      'get_sales_analytics' => _json(from.endsWith('-01') && from.contains('-11-') ? _sales(20000, 6000) : _sales(10000, 2500)),
      'get_inventory_intelligence' => _json({
        'success': true,
        'total_valuation': 150000,
        'dead_stock': {'total_dead_stock_items': 4, 'total_tied_up_capital': 45000, 'items': []},
        'pending_intake': {'total_pending_qty': 6},
      }),
      'get_customer_intelligence' => _json({
        'success': true,
        'halkhata_ageing': {'total_outstanding': 2200, 'buckets': []},
      }),
      'get_vat_report' => _json({
        'success': true,
        'total_vat': 285,
        'invoices': 2,
        'by_rate': [
          {'rate': 15, 'taxable': 1900, 'vat': 285},
        ],
      }),
      _ => _json({'success': true}),
    };
  }),
);

void main() {
  test('periods compare with the period just before', () {
    final now = DateTime(2026, 11, 10);
    final m = reportRange('this_month', now);
    expect([m.from, m.to, m.prevFrom, m.prevTo], [DateTime(2026, 11, 1), now, DateTime(2026, 10, 1), DateTime(2026, 10, 10)]);
    final w = reportRange('7d', now);
    expect([w.from, w.prevTo], [DateTime(2026, 11, 4), DateTime(2026, 11, 3)]);
    final l = reportRange('last_month', DateTime(2026, 3, 31));
    expect([l.from, l.to, l.prevFrom, l.prevTo], [DateTime(2026, 2, 1), DateTime(2026, 2, 28), DateTime(2026, 1, 1), DateTime(2026, 1, 31)]);
    expect(pctChange(120, 100), 20);
    expect(pctChange(5, 0), isNull);
  });

  test('"What stands out" reads the numbers: growth, losses, stuck stock, busiest time', () {
    final ins = buildInsights(
      sales: _sales(20000, 6000),
      prev: _sales(10000, 2500),
      stock: {
        'dead_stock': {'total_dead_stock_items': 4, 'total_tied_up_capital': 45000},
      },
      customers: {
        'halkhata_ageing': {'total_outstanding': 2200},
      },
      vsLabel: 'vs last week',
    ).map((i) => i.text).toList();
    expect(ins.first, startsWith('Sales up 100% vs last week'));
    expect(ins.any((t) => t.contains('sold below cost') && t.contains('Old Kurti')), isTrue);
    expect(ins.any((t) => t.contains('stuck in 4 products')), isTrue);
    expect(ins.length, lessThanOrEqualTo(6));
  });

  testWidgets('phone: overview shows sales, profit, insights; VAT tab shows the VAT', (tester) async {
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: ReportsHome(apiService: _api())));
    await tester.pumpAndSettle();
    expect(find.text('What stands out'), findsOneWidget);
    expect(find.text('Best sellers'), findsOneWidget);
    expect(find.textContaining('Jamdani Saree'), findsWidgets);
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Customers')));
    await tester.pumpAndSettle();
    expect(find.text('VAT collected'), findsOneWidget);
    expect(find.text('৳ 285'), findsWidgets);
  });
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/money/halkhata_screen.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  testWidgets('halkhata: type a page, Enter saves, the next day opens with the closing; a short opening shows as money gone',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    // Same arithmetic as the server: opening − previous closing = gap.
    final book = <String, List<double>>{}; // date -> [opening, sold, expenses]
    Map<String, dynamic> result() {
      var closing = 0.0, first = true, gone = 0.0, sold = 0.0, spent = 0.0;
      final days = <Map<String, dynamic>>[];
      for (final d in (book.keys.toList()..sort())) {
        final [o, s, e] = book[d]!;
        final gap = o - closing;
        if (!first && gap < 0) gone -= gap;
        closing = o + s - e;
        sold += s;
        spent += e;
        days.add({'date': d, 'opening': o, 'sold': s, 'expenses': e, 'closing': closing, 'gap': gap});
        first = false;
      }
      return {'success': true, 'days': days, 'totals': {'sold': sold, 'expenses': spent, 'money_gone': gone, 'money_added': 0}};
    }

    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'save_halkhata_day') {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          book[b['date'] as String] = [for (final k in ['opening', 'sold', 'expenses']) (b[k] as num).toDouble()];
        }
        return _json(result());
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: HalkhataScreen(apiService: api))));
    await tester.pumpAndSettle();
    expect(find.text('25 Feb 2026'), findsOneWidget, reason: 'the book starts on 25 Feb');

    await tester.enterText(find.byKey(const ValueKey('hk_opening')), '10000');
    await tester.enterText(find.byKey(const ValueKey('hk_sold')), '5000');
    await tester.enterText(find.byKey(const ValueKey('hk_expenses')), '1000');
    await tester.testTextInput.receiveAction(TextInputAction.done); // Enter
    await tester.pumpAndSettle();
    expect(book['2026-02-25'], [10000, 5000, 1000]);

    // Next page is ready: 26 Feb, opening = yesterday's closing.
    expect(find.text('26 Feb 2026'), findsOneWidget);
    expect(find.widgetWithText(TextField, '14,000'), findsOneWidget);

    // The book says it opened with 13,500: 500 went somewhere.
    await tester.enterText(find.byKey(const ValueKey('hk_opening')), '13500');
    await tester.pump();
    expect(find.textContaining('৳ 500 less than the day before closed'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('hk_sold')), '2000');
    await tester.tap(find.byKey(const ValueKey('hk_save')));
    await tester.pumpAndSettle();
    expect(book['2026-02-26'], [13500, 2000, 0]);
    expect(find.descendant(of: find.byKey(const ValueKey('hk_money_gone')), matching: find.text('৳ 500')), findsOneWidget);
    expect(find.text('−৳ 500'), findsOneWidget, reason: 'the day is marked in the list');
  });
}

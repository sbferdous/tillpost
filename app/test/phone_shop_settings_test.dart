import 'dart:convert';

import 'package:app/screens/mobile/phone_shop_settings.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  late Map<String, Map<String, dynamic>> posts;
  PosApiService api() => PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          final m = req.url.pathSegments.last.split('.').last;
          if (req.method == 'POST') posts[m] = jsonDecode(req.body) as Map<String, dynamic>;
          final shop = {'shop_name': 'Tillpost', 'phone': '01700', 'email': 'shop@x.example', 'website': 'tillpost.example', 'return_policy': '7 days'};
          final disc = {'max_percentage_discount': 25, 'max_flat_discount': 500, 'manager_approval_pct_threshold': 15, 'manager_approval_amount_threshold': 300,
              'preset_percentages': [5, 10]};
          return switch (m) {
            'get_shop_info' || 'update_shop_info' => _json({'success': true, 'shop_info': shop}),
            _ => _json({'success': true, 'discount_settings': disc}),
          };
        }),
      );

  setUp(() => posts = {});

  Future<void> open(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) => Scaffold(body: TextButton(
        onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page)), child: const Text('go'))))));
    await tester.tap(find.text('go'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester, String key) async {
    await tester.ensureVisible(find.byKey(ValueKey(key)));
    await tester.tap(find.byKey(ValueKey(key)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
  }

  testWidgets('shop details: edits go up, email and website are kept', (tester) async {
    await open(tester, ShopDetailsPage(api: api()));
    await tester.enterText(find.byKey(const ValueKey('shop_return_policy')), 'Exchange within 3 days');
    await save(tester, 'shop_save');
    final p = posts['update_shop_info']!;
    expect((p['return_policy'], p['shop_name'], p['email'], p['website']), ('Exchange within 3 days', 'Tillpost', 'shop@x.example', 'tillpost.example'));
    expect(find.text('go'), findsOneWidget, reason: 'the page closes after saving');
  });

  testWidgets('discount rules: sends only its own fields, refuses a percentage over 100', (tester) async {
    await open(tester, DiscountRulesPage(api: api()));
    await tester.enterText(find.byKey(const ValueKey('disc_max_pct')), '120');
    await save(tester, 'disc_save');
    expect(posts, isEmpty);
    expect(find.text('Percentages are numbers from 0 to 100.'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('disc_max_pct')), '20');
    await tester.enterText(find.byKey(const ValueKey('disc_presets')), '5, 10, 12');
    await save(tester, 'disc_save');
    final p = posts['update_discount_settings']!;
    expect(p['max_percentage_discount'], 20);
    expect(p['preset_percentages'], [5, 10, 12]);
    expect(p.containsKey('special_offers'), isFalse, reason: 'the server keeps the offers');
  });
}

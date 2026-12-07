import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/screens/website_admin_screen.dart';
import 'package:app/services/pos_api_service.dart';

void main() {
  testWidgets('PC sidebar: Website opens the website admin, not the counter', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async => http.Response(jsonEncode({'message': {'success': true}}), 200, headers: {'content-type': 'application/json'})),
    );
    await tester.pumpWidget(MaterialApp(home: TillpostShell(apiService: api)));
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('Website').first);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(WebsiteAdminScreen), findsOneWidget);
    final stack = tester.widget<IndexedStack>(find.byType(IndexedStack).first);
    expect(stack.index, 8, reason: 'the Website module is shown, not module 0 (the counter)');
  });
}

import 'dart:convert';

import 'package:app/main.dart';
import 'package:app/screens/mobile/mobile_shell.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('wide and narrow layouts share one cart, so a resize keeps it', (tester) async {
    final api = PosApiService(client: MockClient((_) async => http.Response(jsonEncode({'message': {'success': true}}), 200)));
    addTearDown(tester.view.reset);

    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(TillpostApp(apiService: api));
    await tester.pump(const Duration(seconds: 1));
    final wide = tester.widget<TillpostShell>(find.byType(TillpostShell)).cartController;
    expect(wide, isNotNull, reason: 'the PC layout must use the app cart, not make its own');

    tester.view.physicalSize = const Size(500, 900); // window narrowed (or shrunk while the screen was locked)
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<MobileShell>(find.byType(MobileShell)).cartController, same(wide));
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/login_screen.dart';
import 'package:app/services/pos_api_service.dart';

void main() {
  testWidgets('a laptop that cannot resolve the shop name signs in through the shop\'s Tailscale IP', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = PosApiService(
      baseUrl: 'http://tillpost-shop:8000',
      tailscaleHosts: ['100.64.0.10'],
      client: MockClient((req) async {
        // At home: the network's DNS doesn't know the shop's MagicDNS name.
        if (req.url.host == 'tillpost-shop') throw const SocketException("Failed host lookup: 'tillpost-shop'");
        final p = req.url.path;
        if (p.contains('get_environment_info')) {
          return http.Response(jsonEncode({'message': {'is_valid_environment': true, 'environment': 'PRODUCTION'}}), 200);
        }
        if (p.contains('get_security_status')) {
          return http.Response(
              jsonEncode({
                'success': true,
                'initialized': true,
                'requires_first_time_setup': false,
                'cashiers': [
                  {'id': 'HR-EMP-00011', 'employee_name': 'Arif Hasan', 'designation': 'Cashier'}
                ],
              }),
              200);
        }
        return http.Response(jsonEncode({'success': true}), 200);
      }),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(home: LoginScreen(apiService: api, onLoginSuccess: (_, _) {})));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(api.baseUrl, 'http://100.64.0.10:8000');
    expect(find.textContaining("Can't reach the shop server"), findsNothing);
    expect(find.textContaining('Arif Hasan'), findsWidgets);
  });
}

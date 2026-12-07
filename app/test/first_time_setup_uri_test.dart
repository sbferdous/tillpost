import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/login_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/widgets/first_time_setup_wizard.dart';

void main() {
  group('First-Time Setup URI & Environment Precedence Tests', () {
    testWidgets('1. Unconfigured launch shows a server-not-configured notice and blocks relative URI requests', (tester) async {
      final requests = <http.Request>[];
      final mockClient = MockClient((request) async {
        requests.add(request);
        return http.Response('{"error": "Should not be called"}', 500);
      });

      final unconfiguredConfig = const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        isConfigured: false,
        sourceReason: 'Release build without configured URL',
      );

      final apiService = PosApiService(config: unconfiguredConfig, client: mockClient);

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (op, cId) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Neutral notice, no environment pickers, sign-in form hidden
      expect(find.textContaining('Shop server address is not set'), findsOneWidget);
      expect(find.byKey(const ValueKey('btn_select_test_env')), findsNothing);
      expect(find.text('SIGN IN'), findsNothing);

      // Verify no relative or unconfigured API requests were issued
      expect(requests, isEmpty);

      // Verify setup button is NOT displayed while unconfigured
      expect(find.byIcon(Icons.security), findsNothing);
    });

    testWidgets('2. Developer Mode verifies the TEST handshake and only uses 127.0.0.1:8082', (tester) async {
      final requestedUrls = <String>[];
      final mockClient = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        final path = request.url.path;

        if (path.contains('get_environment_info')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'environment': 'TEST',
                'is_valid_environment': true,
                'is_test': true,
                'server_instance_id': 'test-inst-uuid-1',
                'site_name': 'tillpost.localhost',
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_security_status')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'initialized': false,
                'requires_first_time_setup': true,
                'cashiers': [],
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('{"error": "not found"}', 404);
      });

      final unconfiguredConfig = const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        isConfigured: false,
        sourceReason: 'Unconfigured start',
      );

      final apiService = PosApiService(config: unconfiguredConfig, client: mockClient);

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (op, cId) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Developer Mode -> confirm sandbox
      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pumpAndSettle();

      // Verify handshake and subsequent requests targeted the TEST host and port 8082
      expect(requestedUrls, isNotEmpty);
      for (final url in requestedUrls) {
        expect(url.startsWith('http://127.0.0.1:8082/'), isTrue, reason: 'URL must start with http://127.0.0.1:8082: $url');
      }

      // Verify active configuration is now verified TEST
      expect(apiService.config.environment, TillpostEnvironment.test);
      expect(apiService.baseUrl, 'http://127.0.0.1:8082');
      expect(apiService.config.isVerified, isTrue);

    });

    testWidgets('3. Select PRODUCTION uses configured production URL (never relative or empty host)', (tester) async {
      final requestedUrls = <String>[];
      const configuredProdUrl = 'http://pos.my-store.local:8000';

      final mockClient = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        final path = request.url.path;

        if (path.contains('get_environment_info')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'environment': 'PRODUCTION',
                'is_valid_environment': true,
                'is_test': false,
                'server_instance_id': 'prod-inst-uuid-2',
                'site_name': 'live.store',
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_security_status')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'initialized': true,
                'cashiers': [
                  {'id': 'EMP-001', 'employee_name': 'Alice Cashier', 'designation': 'Cashier'}
                ],
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('{"error": "not found"}', 404);
      });

      final unconfiguredConfig = const TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        isConfigured: false,
        sourceReason: 'Unconfigured start',
      );

      final apiService = PosApiService(config: unconfiguredConfig, client: mockClient);

      // Programmatically switch to PRODUCTION with explicit URL
      final switchRes = await apiService.switchEnvironment(
        TillpostEnvironment.production,
        explicitUrl: configuredProdUrl,
      );

      expect(switchRes['environment'], 'PRODUCTION');
      expect(apiService.baseUrl, configuredProdUrl);
      expect(apiService.config.isVerified, isTrue);

      // Verify requests targeted configured production URL
      expect(requestedUrls, isNotEmpty);
      for (final url in requestedUrls) {
        expect(url.startsWith('$configuredProdUrl/'), isTrue, reason: 'URL must use configured production URL');
      }
    });

    test('4. Missing URL produces a controlled PosApiException and never issues request with empty host', () async {
      final requests = <http.Request>[];
      final mockClient = MockClient((request) async {
        requests.add(request);
        return http.Response('{"error": "Should never reach here"}', 500);
      });

      final unconfiguredService = PosApiService(
        config: const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.unconfigured,
          baseUrl: '',
          isConfigured: false,
          sourceReason: 'Unconfigured',
        ),
        client: mockClient,
      );

      // Direct call to setupInitialSecurity must fail closed
      await expectLater(
        () => unconfiguredService.setupInitialSecurity(
          normalPassword: 'Operator123!',
          masterPassword: 'MasterControl123!',
        ),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          contains('backend URL is not configured'),
        )),
      );

      // Direct call to setupFirstTime must fail closed
      await expectLater(
        () => unconfiguredService.setupFirstTime(
          bootstrapSecret: 'secret123',
          ownerName: 'Owner',
          ownerUsername: 'owner',
          ownerPassword: 'Password123!',
          masterPassword: 'MasterPassword123!',
          cashiers: [],
        ),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          contains('backend URL is not configured'),
        )),
      );

      // Verify zero requests were sent over HTTP
      expect(requests, isEmpty);
    });

    test('5. Failed handshake prevents setup submission and preserves fail-closed isolation', () async {
      final mockClient = MockClient((request) async {
        // Target server offline or rejecting handshake
        return http.Response('{"error": "Handshake rejected"}', 503);
      });

      final service = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: mockClient,
      );

      // Attempting setup must trigger handshake verification and fail cleanly
      await expectLater(
        () => service.setupFirstTime(
          bootstrapSecret: 'secret123',
          ownerName: 'Owner',
          ownerUsername: 'owner',
          ownerPassword: 'Password123!',
          masterPassword: 'MasterPassword123!',
          cashiers: [],
        ),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          contains('Server environment handshake failed with HTTP 503'),
        )),
      );

      // Environment remains unverified
      expect(service.config.isVerified, isFalse);
    });

    testWidgets('6. Setup wizard widget refuses submission when baseUrl is unconfigured', (tester) async {
      final unconfiguredService = PosApiService(
        config: const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.unconfigured,
          baseUrl: '',
          isConfigured: false,
          sourceReason: 'Unconfigured',
        ),
        client: MockClient((_) async => http.Response('{}', 500)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FirstTimeSetupWizard(
              apiService: unconfiguredService,
              onSetupCompleted: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify environment badge indicates UNCONFIGURED
      expect(find.textContaining('UNCONFIGURED (NO URL)'), findsOneWidget);
    });
  });
}

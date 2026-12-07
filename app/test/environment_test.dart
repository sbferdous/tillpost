import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/models/item_model.dart';
import 'package:app/screens/login_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';

void main() {
  group('Backend Environment Resolution Precedence Tests', () {
    test('1. Priority 1: TILLPOST_SERVER_URL is the highest-priority override', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_SERVER_URL': 'http://192.168.1.100:8000/',
          'TILLPOST_TEST_MODE': '1',
          'TILLPOST_ENV': 'test',
        },
        isDebug: true,
      );

      // Trailing slash normalized
      expect(config.baseUrl, 'http://192.168.1.100:8000');
      expect(config.sourceReason, contains('TILLPOST_SERVER_URL'));
      expect(config.isConfigured, isTrue);
    });

    test('2. TILLPOST_SERVER_URL recognizes test port 8082 as test environment', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_SERVER_URL': 'http://127.0.0.1:8082',
        },
      );

      expect(config.environment, TillpostEnvironment.test);
      expect(config.baseUrl, 'http://127.0.0.1:8082');
    });

    test('2b. TILLPOST_SERVER_URL recognizes production port 8000 even with lingering TILLPOST_TEST_MODE', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_SERVER_URL': 'http://127.0.0.1:8000',
          'TILLPOST_TEST_MODE': '1',
        },
      );

      expect(config.environment, TillpostEnvironment.production);
      expect(config.baseUrl, 'http://127.0.0.1:8000');
    });

    test('3. Priority 2: Conflicting test and prod flags follow safety-first precedence', () {
      // Both TEST_MODE and PROD_MODE asserted simultaneously
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_TEST_MODE': '1',
          'TILLPOST_PROD_MODE': '1',
          'TILLPOST_PROD_URL': 'http://127.0.0.1:8000',
        },
        isDebug: false,
      );

      // Safety-first: Test MUST win to protect live production shop data
      expect(config.environment, TillpostEnvironment.test);
      expect(config.baseUrl, 'http://127.0.0.1:8082');
      expect(config.sourceReason, contains('Safety-first precedence'));
    });

    test('4. Priority 3: Explicit test selection via TILLPOST_TEST_MODE', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {'TILLPOST_TEST_MODE': '1'},
        isDebug: false, // Even in release mode, explicit test mode is honored
      );

      expect(config.environment, TillpostEnvironment.test);
      expect(config.baseUrl, 'http://127.0.0.1:8082');
      expect(config.sourceReason, 'TILLPOST_TEST_MODE=1');
    });

    test('5. Priority 3: Explicit test selection via TILLPOST_ENV=test', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {'TILLPOST_ENV': 'test'},
        isDebug: false,
      );

      expect(config.environment, TillpostEnvironment.test);
      expect(config.baseUrl, 'http://127.0.0.1:8082');
      expect(config.sourceReason, 'TILLPOST_ENV=test');
    });

    test('6. Priority 4: Explicit production selection with TILLPOST_PROD_URL', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_PROD_MODE': '1',
          'TILLPOST_PROD_URL': 'http://127.0.0.1:8000',
        },
        isDebug: true, // Even in debug mode, explicit production request is honored
      );

      expect(config.environment, TillpostEnvironment.production);
      expect(config.baseUrl, 'http://127.0.0.1:8000');
      expect(config.isConfigured, isTrue);
    });

    test('7. Priority 4: Production requested without configured URL is unconfigured (never hardcodes port 8000)', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_PROD_MODE': '1',
          // TILLPOST_PROD_URL is omitted
        },
        isDebug: true,
      );

      expect(config.environment, TillpostEnvironment.unconfigured);
      expect(config.baseUrl, '');
      expect(config.isConfigured, isFalse);
      expect(config.sourceReason, contains('no TILLPOST_PROD_URL or TILLPOST_SERVER_URL configured'));
    });

    test('8. Priority 5: Debug build defaults to safe isolated test sandbox on port 8082', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {},
        isDebug: true,
      );

      expect(config.environment, TillpostEnvironment.test);
      expect(config.baseUrl, 'http://127.0.0.1:8082');
      expect(config.sourceReason, contains('Debug build default'));
    });

    test('9. Priority 5: Release build without a URL falls back to the local shop server (port 8000)', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {},
        isDebug: false,
      );

      expect(config.environment, TillpostEnvironment.production);
      expect(config.baseUrl, 'http://127.0.0.1:8000');
      expect(config.isConfigured, isTrue);
      expect(config.isVerified, isFalse);
      expect(config.sourceReason, contains('Release build default'));
    });

    test('10. Release build with configured TILLPOST_PROD_URL resolves to production', () {
      final config = TillpostEnvironmentConfig.resolve(
        environmentVariables: {
          'TILLPOST_PROD_URL': 'http://shop.lan:8000',
        },
        isDebug: false,
      );

      expect(config.environment, TillpostEnvironment.production);
      expect(config.baseUrl, 'http://shop.lan:8000');
      expect(config.isConfigured, isTrue);
    });

    test('11. Constructor explicitBaseUrl parameter takes priority over environment', () {
      final service = PosApiService(
        baseUrl: 'http://custom-host:9999',
        client: MockClient((_) async => http.Response('{}', 200)),
      );

      expect(service.baseUrl, 'http://custom-host:9999');
      expect(service.config.environment, TillpostEnvironment.custom);
      expect(service.config.sourceReason, contains('constructor baseUrl'));
      service.dispose();
    });
  });

  group('Login Screen Environment Badge Visual Indicator Tests', () {
    testWidgets('Login screen never shows environment labels or the word Production', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final apiService = PosApiService(
        config: const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.production,
          baseUrl: 'http://127.0.0.1:8000',
          sourceReason: 'Production mode',
        ),
        client: MockClient((request) async {
          if (request.url.path.contains('get_security_status')) {
            return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
          }
          return http.Response('{"success": false}', 404);
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (operatorName, cashierId) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('environment_badge')), findsNothing);
      expect(find.byKey(const ValueKey('toggle_test_env')), findsNothing);
      expect(find.byKey(const ValueKey('toggle_prod_env')), findsNothing);
      expect(find.textContaining(RegExp('production', caseSensitive: false)), findsNothing);
      expect(find.textContaining('127.0.0.1:8000'), findsNothing);
      expect(find.text('SIGN IN'), findsOneWidget);
    });

    test('PosApiService switchEnvironment performs server identity handshake and verifies TEST', () async {
      final client = MockClient((request) async {
        if (request.url.path.contains('get_environment_info')) {
          return http.Response(
            '{"message": {"success": true, "environment": "TEST", "is_valid_environment": true, "is_test": true, "server_instance_id": "test_inst_123", "site_name": "tillpost.localhost"}}',
            200,
          );
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client);
      final res = await service.switchEnvironment(TillpostEnvironment.test);

      expect(res['environment'], 'TEST');
      expect(service.config.isVerified, isTrue);
      expect(service.config.verifiedEnvironment, 'TEST');
      expect(service.config.serverInstanceId, 'test_inst_123');
    });

    test('PosApiService switchEnvironment rejects connection on cross-environment mismatch', () async {
      final client = MockClient((request) async {
        if (request.url.path.contains('get_environment_info')) {
          // Server falsely returns PRODUCTION when TEST was requested
          return http.Response(
            '{"message": {"success": true, "environment": "PRODUCTION", "is_valid_environment": true, "is_test": false, "server_instance_id": "prod_inst_999", "site_name": "shop.example.com"}}',
            200,
          );
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client);
      await expectLater(
        () => service.switchEnvironment(TillpostEnvironment.test),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          contains('CRITICAL ENVIRONMENT MISMATCH'),
        )),
      );
    });

    testWidgets('Developer Mode on a shop PC without a sandbox keeps the shop server configured', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final client = MockClient((request) async {
        if (request.url.port == 8082) throw const SocketException('Connection refused');
        if (request.url.path.contains('get_security_status')) {
          return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
        }
        return http.Response('{"error": "not found"}', 404);
      });
      final service = PosApiService(
        config: const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.production,
          baseUrl: 'http://127.0.0.1:8000',
          sourceReason: 'Shop default',
        ),
        client: client,
      );
      var enteredSandbox = false;
      await tester.pumpWidget(MaterialApp(
        home: LoginScreen(apiService: service, onLoginSuccess: (_, _) {}, onEnterSandbox: () => enteredSandbox = true),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pumpAndSettle();

      expect(enteredSandbox, isFalse);
      expect(service.config.isConfigured, isTrue);
      expect(service.baseUrl, 'http://127.0.0.1:8000');
      expect(find.textContaining('No test sandbox on this PC'), findsOneWidget);
      expect(find.text('Shop server address is not set. Set TILLPOST_SERVER_URL and restart.'), findsNothing);
    });

    testWidgets('Developer Mode confirms, verifies the TEST sandbox, and enters without a password', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final requestedUrls = <String>[];
      final client = MockClient((request) async {
        requestedUrls.add(request.url.toString());
        if (request.url.path.contains('get_security_status')) {
          return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
        }
        if (request.url.path.contains('get_environment_info')) {
          return http.Response(
            '{"message": {"success": true, "environment": "TEST", "is_valid_environment": true, "is_test": true, "server_instance_id": "test_1", "site_name": "tillpost.localhost"}}',
            200,
          );
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(
        config: const TillpostEnvironmentConfig(
          environment: TillpostEnvironment.production,
          baseUrl: 'http://shop.local:8000',
          sourceReason: 'Shop default',
        ),
        client: client,
      );

      var enteredSandbox = false;
      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: service,
            onLoginSuccess: (operatorName, cashierId) {},
            onEnterSandbox: () => enteredSandbox = true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      requestedUrls.clear();

      // Cancel leaves everything untouched
      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      expect(find.text('Enter Sandbox?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(enteredSandbox, isFalse);
      expect(requestedUrls, isEmpty);

      // Confirm switches to the verified sandbox only
      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pumpAndSettle();

      expect(enteredSandbox, isTrue);
      expect(service.config.environment, TillpostEnvironment.test);
      expect(service.config.isVerified, isTrue);
      expect(service.baseUrl, 'http://127.0.0.1:8082');
      for (final url in requestedUrls) {
        expect(url.startsWith('http://127.0.0.1:8082/'), isTrue, reason: url);
      }
    });

    testWidgets('Sandbox shows a persistent banner and Exit returns to login on the original server', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = MockClient((request) async {
        if (request.url.path.contains('get_environment_info')) {
          return http.Response('{"message": {"environment": "TEST", "is_valid_environment": true}}', 200);
        }
        if (request.url.path.contains('get_security_status')) {
          return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
        }
        return http.Response('{"message": {}}', 200);
      });
      const shopConfig = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.production,
        baseUrl: 'http://shop.local:8000',
        sourceReason: 'Shop default',
      );
      final service = PosApiService(config: shopConfig, client: client);

      await tester.pumpWidget(TillpostApp(initialAuthenticated: false, apiService: service));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byKey(const ValueKey('sandbox_banner')), findsOneWidget);
      expect(find.text('SANDBOX — practice data, separate from the real shop'), findsOneWidget);
      expect(service.baseUrl, 'http://127.0.0.1:8082');

      await tester.tap(find.byKey(const ValueKey('btn_exit_sandbox')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byKey(const ValueKey('sandbox_banner')), findsNothing);
      expect(find.byKey(const ValueKey('btn_developer_mode')), findsOneWidget);
      expect(service.baseUrl, 'http://shop.local:8000');
      expect(service.isAuthenticated, isFalse);
    });

    test('Failed environment handshake does not activate target and leaves service unauthenticated', () async {
      final client = MockClient((request) async {
        if (request.url.path.contains('get_environment_info')) {
          return http.Response('{"error": "Internal server error"}', 500);
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client);
      try {
        await service.switchEnvironment(TillpostEnvironment.test);
        fail('Expected PosApiException');
      } catch (e) {
        expect(e, isA<PosApiException>());
      }

      // Verify target is NOT activated and baseUrl is invalidated
      expect(service.config.environment, TillpostEnvironment.unconfigured);
      expect(service.baseUrl, isEmpty);
      expect(service.isMasterUnlocked, isFalse);
    });

    testWidgets('Unsaved cart protection modal warns before switching and aborts when cancelled', (tester) async {
      final cart = CartController();
      cart.addItemWithQty(
        const ItemModel(
          itemCode: 'ITEM-TEST-1',
          itemName: 'Test Kameez',
          itemGroup: 'Kameez',
          sellingPrice: 2500.0,
          currency: 'BDT',
          stockAvailable: 10,
          uom: 'Nos',
          barcode: 'BAR-1',
        ),
        1,
      );
      expect(cart.isNotEmpty, isTrue);

      final client = MockClient((request) async {
        if (request.url.path.contains('get_security_status')) {
          return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client);

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: service,
            cartController: cart,
            onLoginSuccess: (operatorName, cashierId) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter Developer Mode (sandbox switch)
      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pumpAndSettle();

      // Warning modal must be displayed
      expect(find.text('Unsaved Cart in Progress'), findsOneWidget);
      expect(find.textContaining('Switching environments will discard this active cart'), findsOneWidget);

      // Tap 'Keep Cart & Cancel'
      await tester.tap(find.text('Keep Cart & Cancel'));
      await tester.pumpAndSettle();

      // Modal closed, cart preserved, environment untouched
      expect(find.text('Unsaved Cart in Progress'), findsNothing);
      expect(cart.isNotEmpty, isTrue);
      expect(service.config.environment, TillpostEnvironment.test);
    });

    testWidgets('Unsaved cart protection discards cart and proceeds upon user confirmation', (tester) async {
      final cart = CartController();
      cart.addItemWithQty(
        const ItemModel(
          itemCode: 'ITEM-TEST-2',
          itemName: 'Test Kurti',
          itemGroup: 'Kurti',
          sellingPrice: 1500.0,
          currency: 'BDT',
          stockAvailable: 5,
          uom: 'Nos',
          barcode: 'BAR-2',
        ),
        1,
      );
      expect(cart.isNotEmpty, isTrue);

      final client = MockClient((request) async {
        if (request.url.path.contains('get_security_status')) {
          return http.Response('{"message": {"success": true, "initialized": true, "cashiers": []}}', 200);
        }
        return http.Response('{"error": "not found"}', 404);
      });

      final service = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: client);

      await tester.pumpWidget(
        MaterialApp(
          home: LoginScreen(
            apiService: service,
            cartController: cart,
            onLoginSuccess: (operatorName, cashierId) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter Developer Mode (sandbox switch)
      await tester.tap(find.byKey(const ValueKey('btn_developer_mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_confirm_sandbox')));
      await tester.pumpAndSettle();

      // Warning modal must be displayed
      expect(find.text('Unsaved Cart in Progress'), findsOneWidget);

      // Tap 'Discard Cart & Switch'
      await tester.tap(find.text('Discard Cart & Switch'));
      await tester.pumpAndSettle();

      // Modal closed, cart discarded
      expect(find.text('Unsaved Cart in Progress'), findsNothing);
      expect(cart.isEmpty, isTrue);
    });
  });
}

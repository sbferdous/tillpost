import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/login_screen.dart';
import 'package:app/services/lan_scanner_server.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/widgets/first_time_setup_wizard.dart';

void main() {
  group('Tillpost — Role-Based Auth & First-Time Setup Wizard Tests', () {
    late PosApiService apiService;
    late Map<String, dynamic> lastSetupPayload;
    late Map<String, dynamic> lastLoginPayload;
    late Map<String, dynamic> lastRecoveryPayload;
    Map<String, dynamic>? lastShopPayload;

    setUp(() {
      lastSetupPayload = {};
      lastLoginPayload = {};
      lastRecoveryPayload = {};
      lastShopPayload = null;

      final mockClient = MockClient((request) async {
        final path = request.url.path;

        if (path.contains('get_security_status')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'initialized': true,
              'requires_first_time_setup': false,
              'instance_id': 'inst-test-uuid-456',
              'environment': 'TEST',
              'cashiers': [
                {'id': 'HR-EMP-00001', 'employee_name': 'Zahra Staff', 'designation': 'Cashier'},
                {'id': 'HR-EMP-00002', 'employee_name': 'Tariq Supervisor', 'designation': 'Supervisor'},
              ],
              'owner_username': 'owner@tillpost.local',
              'owner_name': 'Store Owner',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('login_cashier_pin')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          lastLoginPayload = body;
          final pin = body['pin']?.toString() ?? '';
          final cId = body['cashier_id']?.toString() ?? '';

          if (pin == '123456') {
            return http.Response(
              jsonEncode({
                'success': true,
                'authenticated': true,
                'session_token': 'sess-cashier-token-777',
                'role': 'Cashier',
                'operator': 'Zahra Staff',
                'cashier_id': cId,
                'expires_in_seconds': 43200,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          } else if (pin == '000000') {
            return http.Response(
              jsonEncode({
                'success': false,
                'authenticated': false,
                'lockout': true,
                'lockout_seconds': 60,
                'error': 'Terminal locked. Please wait 60 seconds.',
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          return http.Response(
            jsonEncode({
              'success': false,
              'authenticated': false,
              'attempts_remaining': 4,
              'error': 'Invalid 6-digit PIN. 4 attempts remaining before lockout.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('login_owner_or_admin')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          lastLoginPayload = body;
          final user = body['username']?.toString() ?? '';
          final pass = body['password']?.toString() ?? '';

          if (user == 'owner@tillpost.local' && pass == 'ShopOwner2026!') {
            return http.Response(
              jsonEncode({
                'success': true,
                'authenticated': true,
                'session_token': 'sess-owner-token-888',
                'role': 'Owner',
                'operator': 'Store Owner',
                'cashier_id': null,
                'expires_in_seconds': 43200,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          return http.Response(
            jsonEncode({
              'success': false,
              'authenticated': false,
              'error': 'Invalid username or password.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('update_shop_info')) {
          lastShopPayload = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(jsonEncode({'success': true, 'shop_info': {'shop_name': lastShopPayload!['shop_name']}}), 200);
        }

        if (path.contains('setup_first_time')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          lastSetupPayload = body;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'First-time setup completed successfully.',
              'owner_email': body['owner_email'],
              'cashiers_created': 2,
              'recovery_codes': [
                'REC-ABCD-1234',
                'REC-EFGH-5678',
                'REC-IJKL-9012',
                'REC-MNOP-3456',
                'REC-QRST-7890',
                'REC-UVWX-1234',
                'REC-YZAB-5678',
                'REC-CDEF-9012',
                'REC-GHIJ-3456',
                'REC-KLMN-7890',
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('recover_with_code')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          lastRecoveryPayload = body;
          final code = body['recovery_code']?.toString() ?? '';
          if (code == 'REC-ABCD-1234') {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Master Control password reset successfully. Recovery code burned.',
                'codes_remaining': 9,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'success': false,
              'error': 'Invalid or previously used recovery code.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(
          jsonEncode({'success': true}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);
    });

    testWidgets('1. Split login shows cashier dropdown, password, and QR pairing; Enter submits', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      String? loggedInUser;
      String? loggedInCashierId;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (op, cId) {
              loggedInUser = op;
              loggedInCashierId = cId;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // New layout: brand, dropdown, single password field, QR pairing panel
      expect(find.text('Tillpost'), findsOneWidget);
      expect(find.byKey(const ValueKey('cashier_dropdown')), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byKey(const ValueKey('pairing_qr_tile')), findsOneWidget);
      expect(find.text('Pair a phone / ফোন যুক্ত করুন'), findsOneWidget);
      expect(find.text('Enter ↵ to sign in'), findsOneWidget);
      expect(find.byKey(const ValueKey('btn_developer_mode')), findsOneWidget);

      // Removed: PIN/Owner tabs, on-screen keypad, environment toggles, the word "Production"
      expect(find.byKey(const ValueKey('tab_cashier_pin')), findsNothing);
      expect(find.widgetWithText(ElevatedButton, '1'), findsNothing);
      expect(find.byKey(const ValueKey('toggle_prod_env')), findsNothing);
      expect(find.textContaining(RegExp('production', caseSensitive: false)), findsNothing);

      // First cashier preselected; Enter in the password field submits
      await tester.enterText(find.byType(TextField), '123456');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(loggedInUser, equals('Zahra Staff'));
      expect(loggedInCashierId, equals('HR-EMP-00001'));
      expect(lastLoginPayload['pin'], equals('123456'));
      expect(lastLoginPayload['cashier_id'], equals('HR-EMP-00001'));
    });

    testWidgets('2. Empty password shows a white-text error bar instead of submitting', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (_, __) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();

      final error = tester.widget<Text>(find.text('Please enter your password or PIN.'));
      expect(error.style?.color, Colors.white);
      expect(lastLoginPayload, isEmpty);
    });

    testWidgets('3. Owner entry in the cashier dropdown signs in with the owner password', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      String? loggedInUser;
      String? loggedInCashierId = 'unset';

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (op, cId) {
              loggedInUser = op;
              loggedInCashierId = cId;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('cashier_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Store Owner (Owner)').last);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'ShopOwner2026!');
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();

      expect(loggedInUser, equals('Store Owner'));
      expect(loggedInCashierId, isNull);
      expect(lastLoginPayload['username'], equals('owner@tillpost.local'));
      expect(lastLoginPayload['password'], equals('ShopOwner2026!'));
    });

    testWidgets('3a. Cashier dropdown shows the real name when only `name` is sent (live server shape)', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final liveShapeApi = PosApiService(
        baseUrl: 'http://mock',
        client: MockClient((request) async => http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'initialized': true,
                  'cashiers': [
                    {'id': 'HR-EMP-00011', 'name': 'Arif Hasan', 'designation': 'Cashier'},
                  ],
                }
              }),
              200,
            )),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(apiService: liveShapeApi, onLoginSuccess: (_, __) {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Arif Hasan'), findsOneWidget);
      expect(find.text('Operator'), findsNothing);
    });

    testWidgets('3b. Paired phones render as right-edge bubbles and ✕ unpairs them', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final server = LanScannerServer.instance;
      addTearDown(() => server.unpairDevice('Pixel 6'));

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(apiService: apiService, onLoginSuccess: (_, __) {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for phone…'), findsOneWidget);

      expect(server.pairDevice('Pixel 6', server.pairingToken), isTrue);
      await tester.pump();
      expect(find.text('Pixel 6 — Paired'), findsOneWidget);

      await tester.tap(find.descendant(
        of: find.byKey(const ValueKey('paired_device_Pixel 6')),
        matching: find.byIcon(Icons.close),
      ));
      await tester.pump();
      expect(find.text('Pixel 6 — Paired'), findsNothing);
      expect(server.pairedDevices.value, isEmpty);
    });

    testWidgets('4. Rate-limit lockout countdown is displayed upon lockout response', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (_, __) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter '000000' which triggers lockout mock response
      final pinField = find.byType(TextField);
      await tester.enterText(pinField, '000000');
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Terminal locked. Please wait 60 seconds.'), findsAtLeastNWidgets(1));
    });

    testWidgets('5. Emergency Recovery Code tab in Recovery Dialog allows redeeming code', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (_, __) {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Forgot / Reset Password
      await tester.tap(find.text('Forgot / Reset Password'));
      await tester.pumpAndSettle();

      // Dialog opens: tap 'Emergency Code' tab
      expect(find.text('Emergency Code'), findsOneWidget);
      await tester.tap(find.text('Emergency Code'));
      await tester.pumpAndSettle();

      expect(find.textContaining('REC-XXXX-XXXX'), findsOneWidget);

      final dialogTextFields = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      expect(dialogTextFields, findsNWidgets(3));

      await tester.enterText(dialogTextFields.at(0), 'REC-ABCD-1234');
      await tester.enterText(dialogTextFields.at(1), 'NewMasterPwd2026!');
      await tester.enterText(dialogTextFields.at(2), 'NewMasterPwd2026!');
      await tester.pumpAndSettle();

      await tester.tap(find.text('REDEEM & RESET'));
      await tester.pumpAndSettle();

      expect(lastRecoveryPayload['recovery_code'], equals('REC-ABCD-1234'));
      expect(lastRecoveryPayload['new_master_password'], equals('NewMasterPwd2026!'));
    });

    testWidgets('6. FirstTimeSetupWizard executes complete 7-step guided onboarding', (tester) async {
      tester.view.physicalSize = const Size(1200, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      bool setupCompleted = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: FirstTimeSetupWizard(
              apiService: apiService,
              onSetupCompleted: () {
                setupCompleted = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Step 1: Server Identity & Bootstrap Secret
      expect(find.textContaining('Server & Environment Verification'), findsOneWidget);
      expect(find.text('Installation Bootstrap Secret'), findsOneWidget);
      final bootstrapField = find.byKey(const ValueKey('setup_bootstrap_secret_field'));
      expect(bootstrapField, findsOneWidget);
      await tester.enterText(bootstrapField, 'FERI-BOOT-TEST-123456');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('setup_wizard_next_btn')));
      await tester.pumpAndSettle();

      // Step 2: Shop Owner Account
      expect(find.textContaining('Shop Owner Account'), findsOneWidget);
      final step2Fields = find.byType(TextField);
      await tester.enterText(step2Fields.at(0), 'Karim Store');
      await tester.enterText(step2Fields.at(1), 'owner@tillpost.local');
      await tester.enterText(step2Fields.at(2), 'OwnerPass2026!');
      await tester.enterText(step2Fields.at(3), 'OwnerPass2026!');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('setup_wizard_next_btn')));
      await tester.pumpAndSettle();

      // Step 3: Master Control Password
      expect(find.textContaining('Master Control Elevation Password'), findsOneWidget);
      final step3Fields = find.byType(TextField);
      await tester.enterText(step3Fields.at(0), 'MasterPass2026!');
      await tester.enterText(step3Fields.at(1), 'MasterPass2026!');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('setup_wizard_next_btn')));
      await tester.pumpAndSettle();

      // Step 4: Shop Profile
      expect(find.textContaining('Shop Profile'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('setup_shop_name_field')), 'Karim Fashion House');
      await tester.enterText(find.byKey(const ValueKey('setup_shop_address_field')), 'College Road, Demo Town');
      await tester.enterText(find.byKey(const ValueKey('setup_shop_phone_field')), '01711000000');
      await tester.tap(find.byKey(const ValueKey('setup_wizard_next_btn')));
      await tester.pumpAndSettle();

      // Step 5: Cashier Staff Onboarding
      expect(find.textContaining('Cashier Onboarding'), findsOneWidget);
      final step4Fields = find.byType(TextField);
      // Primary cashier name & pins
      await tester.enterText(step4Fields.at(0), 'Zahra Cashier');
      await tester.enterText(step4Fields.at(1), '123456');
      await tester.enterText(step4Fields.at(2), '123456');
      await tester.pumpAndSettle();

      // Initialize Store
      await tester.tap(find.text('Initialize Store'));
      await tester.pumpAndSettle();

      // Step 5: Emergency Recovery Codes
      expect(find.textContaining('One-Time Recovery Codes'), findsOneWidget);
      expect(find.textContaining('REC-ABCD-1234'), findsOneWidget);

      // Confirm checkbox
      final checkbox = find.byType(Checkbox);
      expect(checkbox, findsOneWidget);
      await tester.ensureVisible(checkbox);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('setup_wizard_next_btn')));
      await tester.pumpAndSettle();

      // Step 6: Completion Screen
      expect(find.textContaining('Setup Complete'), findsOneWidget);
      await tester.tap(find.text('Open POS Login'));
      await tester.pumpAndSettle();

      expect(setupCompleted, isTrue);
      expect(lastSetupPayload['bootstrap_secret'], equals('FERI-BOOT-TEST-123456'));
      expect(lastSetupPayload['owner_username'], equals('owner@tillpost.local'));
      expect(lastSetupPayload['master_password'], equals('MasterPass2026!'));
      expect(lastShopPayload?['shop_name'], 'Karim Fashion House');
      expect(lastShopPayload?['full_address'], 'College Road, Demo Town');
      expect(lastShopPayload?['phone'], '01711000000');
    });
  });
}

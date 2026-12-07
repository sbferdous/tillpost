import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/cashier_model.dart';
import 'package:app/models/item_model.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/screens/settings_cashiers_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';

void main() {
  group('Cashier System Unit & State Tests', () {
    test('CashierModel fromJson and toJson serialization', () {
      final json = {
        'id': 'HR-EMP-00001',
        'employee_name': 'Zahra Khan',
        'status': 'Active',
        'designation': 'Cashier',
      };
      final cashier = CashierModel.fromJson(json);
      expect(cashier.id, 'HR-EMP-00001');
      expect(cashier.name, 'Zahra Khan');
      expect(cashier.status, 'Active');
      expect(cashier.designation, 'Cashier');
      expect(cashier.toString(), 'Zahra Khan');

      final serialized = cashier.toJson();
      expect(serialized['id'], 'HR-EMP-00001');
      expect(serialized['name'], 'Zahra Khan');
    });

    test('CartController retains selectedCashier across resetSale and clear', () {
      final controller = CartController();
      const testCashier = CashierModel(
        id: 'HR-EMP-00001',
        name: 'Fatima',
      );

      controller.setSelectedCashier(testCashier);
      expect(controller.selectedCashier, testCashier);

      // Add item and reset sale
      controller.addItem(const ItemModel(
        itemCode: 'ITEM-1',
        itemName: 'Saree',
        itemGroup: 'Saree',
        sellingPrice: 1000.0,
        currency: 'BDT',
        stockAvailable: 5.0,
        uom: 'Nos',
      ));
      expect(controller.isEmpty, isFalse);

      controller.resetSale();
      expect(controller.isEmpty, isTrue);
      // Cashier session must be preserved across customer sales
      expect(controller.selectedCashier, testCashier);

      controller.clear();
      expect(controller.selectedCashier, testCashier);
    });

    test('PosApiService cashier CRUD operations', () async {
      final client = MockClient((request) async {
        final uri = request.url;

        if (uri.path.contains('get_cashiers')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'cashiers': [
                {
                  'id': 'HR-EMP-00001',
                  'employee_name': 'Fatima',
                  'status': 'Active',
                  'designation': 'Cashier',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (uri.path.contains('create_cashier')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'cashier': {
                'id': 'HR-EMP-00002',
                'employee_name': body['name'],
                'status': 'Active',
                'designation': 'Cashier',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (uri.path.contains('update_cashier')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'cashier': {
                'id': body['cashier_id'],
                'employee_name': body['name'],
                'status': 'Active',
                'designation': 'Cashier',
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (uri.path.contains('delete_cashier')) {
          return http.Response(
            jsonEncode({'success': true, 'message': 'Cashier deactivated'}),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response('Not Found', 404);
      });

      final apiService = PosApiService(baseUrl: 'http://mock', client: client);

      // 1. Get cashiers
      final list = await apiService.getCashiers();
      expect(list.length, 1);
      expect(list.first.name, 'Fatima');

      // 2. Create cashier
      final created = await apiService.createCashier('Rahim');
      expect(created.name, 'Rahim');
      expect(created.id, 'HR-EMP-00002');

      // 3. Update cashier
      final updated = await apiService.updateCashier('HR-EMP-00002', name: 'Rahim Ahmed');
      expect(updated.name, 'Rahim Ahmed');

      // 4. Delete cashier
      final deleted = await apiService.deleteCashier('HR-EMP-00002');
      expect(deleted, isTrue);
    });
  });

  group('PosCashierScreen Cashier Dropdown & Selection Tests', () {
    testWidgets(
      'Single registered cashier is automatically selected on POS open (sensible default)',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = MockClient((request) async {
          if (request.url.path.contains('get_cashiers')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'cashiers': [
                  {
                    'id': 'HR-EMP-00001',
                    'employee_name': 'Zahra',
                    'status': 'Active',
                    'designation': 'Cashier',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final controller = CartController();
        final apiService = PosApiService(baseUrl: 'http://mock', client: client);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: PosCashierScreen(
                cartController: controller,
                apiService: apiService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Must NOT show "Owner"
        expect(find.textContaining('Owner'), findsNothing);
        // Single cashier "Zahra" must be auto-selected
        expect(controller.selectedCashier?.name, 'Zahra');
        expect(find.text('Zahra'), findsOneWidget);
      },
    );

    testWidgets(
      'Multiple registered cashiers populate dropdown and allow cashier selection',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = MockClient((request) async {
          if (request.url.path.contains('get_cashiers')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'cashiers': [
                  {
                    'id': 'HR-EMP-00001',
                    'employee_name': 'Zahra',
                    'status': 'Active',
                    'designation': 'Cashier',
                  },
                  {
                    'id': 'HR-EMP-00002',
                    'employee_name': 'Rahim',
                    'status': 'Active',
                    'designation': 'Cashier',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final controller = CartController();
        final apiService = PosApiService(baseUrl: 'http://mock', client: client);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: PosCashierScreen(
                cartController: controller,
                apiService: apiService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Multiple cashiers -> none auto-selected initially
        expect(find.text('Select Cashier ▼'), findsOneWidget);

        // Tap dropdown to select Rahim
        await tester.tap(find.byType(DropdownButton<CashierModel>));
        await tester.pumpAndSettle();

        expect(find.text('Zahra'), findsOneWidget);
        expect(find.text('Rahim'), findsOneWidget);

        await tester.tap(find.text('Rahim').last);
        await tester.pumpAndSettle();

        // Controller now has Rahim
        expect(controller.selectedCashier?.name, 'Rahim');
        expect(find.text('Rahim'), findsOneWidget);
      },
    );

    testWidgets(
      'Zero cashiers registered displays Unassigned and link to Settings',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final client = MockClient((request) async {
          if (request.url.path.contains('get_cashiers')) {
            return http.Response(
              jsonEncode({'success': true, 'cashiers': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final controller = CartController();
        final apiService = PosApiService(baseUrl: 'http://mock', client: client);
        bool navigatedToSettings = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: PosCashierScreen(
                cartController: controller,
                apiService: apiService,
                onNavigateToSettings: () => navigatedToSettings = true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Unassigned'), findsOneWidget);
        expect(find.text('+ Add'), findsOneWidget);

        await tester.tap(find.text('+ Add'));
        expect(navigatedToSettings, isTrue);
      },
    );

    testWidgets(
      'Cash tender modal submits selected cashier in sale payload',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Map<String, dynamic>? submittedPayload;

        final client = MockClient((request) async {
          if (request.url.path.contains('submit_sale')) {
            submittedPayload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'invoice_id': 'ACC-SINV-001',
                'grand_total': 1000.0,
                'paid_amount': 1000.0,
                'change_amount': 0.0,
                'receipt': {
                  'shop_name': 'Tillpost',
                  'invoice_id': 'ACC-SINV-001',
                  'date': '05 Oct 2026',
                  'cashier': submittedPayload!['cashier_id'],
                  'customer': 'Walk-in Customer',
                  'grand_total': 1000.0,
                  'paid_amount': 1000.0,
                  'change_amount': 0.0,
                  'payment_mode': 'Cash',
                  'return_policy': '7 days exchange',
                  'formatted_text': 'Receipt',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final controller = CartController();
        const testCashier = CashierModel(id: 'HR-EMP-00003', name: 'Nusrat Jahan');
        controller.setSelectedCashier(testCashier);

        controller.addItem(const ItemModel(
          itemCode: 'ITEM-1',
          itemName: 'Silk Saree',
          itemGroup: 'Saree',
          sellingPrice: 1000.0,
          currency: 'BDT',
          stockAvailable: 5.0,
          uom: 'Nos',
        ));

        final apiService = PosApiService(baseUrl: 'http://mock', client: client);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: CashTenderModal(
                cartController: controller,
                apiService: apiService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tender BDT 1000
        await tester.enterText(find.byType(TextField).first, '1000');
        await tester.pumpAndSettle();

        // Tap Confirm Sale
        await tester.tap(find.text('CONFIRM SALE'));
        await tester.pumpAndSettle();

        // Verify payload has Nusrat Jahan and NEVER "Owner"
        expect(submittedPayload, isNotNull);
        // The staff code, not the name: the server refuses a name ("does not match authenticated session identity").
        expect(submittedPayload!['cashier_id'], 'HR-EMP-00003');
        expect(submittedPayload!['cashier_id'], isNot('Owner'));
      },
    );

    testWidgets(
      'Logged in: the sale carries the logged-in staff code even if another cashier is picked',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Map<String, dynamic>? submittedPayload;

        final client = MockClient((request) async {
          if (request.url.path.contains('submit_sale')) {
            submittedPayload = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'invoice_id': 'ACC-SINV-001',
                'grand_total': 1000.0,
                'paid_amount': 1000.0,
                'change_amount': 0.0,
                'receipt': {
                  'shop_name': 'Tillpost',
                  'invoice_id': 'ACC-SINV-001',
                  'date': '05 Oct 2026',
                  'cashier': submittedPayload!['cashier_id'],
                  'customer': 'Walk-in Customer',
                  'grand_total': 1000.0,
                  'paid_amount': 1000.0,
                  'change_amount': 0.0,
                  'payment_mode': 'Cash',
                  'return_policy': '7 days exchange',
                  'formatted_text': 'Receipt',
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('Not Found', 404);
        });

        final controller = CartController();
        const testCashier = CashierModel(id: 'HR-EMP-00003', name: 'Nusrat Jahan');
        controller.setSelectedCashier(testCashier);

        controller.addItem(const ItemModel(
          itemCode: 'ITEM-1',
          itemName: 'Silk Saree',
          itemGroup: 'Saree',
          sellingPrice: 1000.0,
          currency: 'BDT',
          stockAvailable: 5.0,
          uom: 'Nos',
        ));

        final apiService = PosApiService(baseUrl: 'http://mock', client: client);

        apiService.setSession(token: 'tok', role: 'Owner', operatorName: 'Ferdous', cashierId: 'HR-EMP-00002');
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: CashTenderModal(
                cartController: controller,
                apiService: apiService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tender BDT 1000
        await tester.enterText(find.byType(TextField).first, '1000');
        await tester.pumpAndSettle();

        // Tap Confirm Sale
        await tester.tap(find.text('CONFIRM SALE'));
        await tester.pumpAndSettle();

        // Verify payload has Nusrat Jahan and NEVER "Owner"
        expect(submittedPayload, isNotNull);
        // The staff code, not the name: the server refuses a name ("does not match authenticated session identity").
        expect(submittedPayload!['cashier_id'], 'HR-EMP-00002', reason: 'the shop: PC logged in as HR-EMP-00002, Karima picked');
        expect(submittedPayload!['cashier_id'], isNot('Owner'));
      },
    );
  });

  group('SettingsCashiersScreen Management Tests', () {
    testWidgets(
      'SettingsCashiersScreen lists cashiers, allows adding, and allows deletion',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final List<Map<String, dynamic>> mockCashiers = [
          {
            'id': 'HR-EMP-00001',
            'employee_name': 'Fatima Akhter',
            'status': 'Active',
            'designation': 'Cashier',
          },
        ];

        final client = MockClient((request) async {
          final uri = request.url;

          if (uri.path.contains('get_cashiers')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'cashiers': List<Map<String, dynamic>>.from(mockCashiers),
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          if (uri.path.contains('create_cashier')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final newCashier = {
              'id': 'HR-EMP-00002',
              'employee_name': body['name'],
              'status': 'Active',
              'designation': 'Cashier',
            };
            mockCashiers.add(newCashier);
            return http.Response(
              jsonEncode({'success': true, 'cashier': newCashier}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          if (uri.path.contains('delete_cashier')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            mockCashiers.removeWhere((c) => c['id'] == body['cashier_id']);
            return http.Response(
              jsonEncode({'success': true, 'message': 'Cashier deleted'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          return http.Response('Not Found', 404);
        });

        final apiService = PosApiService(baseUrl: 'http://mock', client: client);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: Scaffold(
              body: SettingsCashiersScreen(apiService: apiService),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify initial list displays Fatima Akhter
        expect(find.text('Fatima Akhter'), findsOneWidget);
        expect(find.text('HR-EMP-00001'), findsOneWidget);

        // Tap Add Cashier button
        await tester.tap(find.text('Add Cashier'));
        await tester.pumpAndSettle();

        // Fill dialog text field
        expect(find.text('Register New Cashier'), findsOneWidget);
        await tester.enterText(find.byType(TextFormField).first, 'Kamal Hossain');
        await tester.pumpAndSettle();

        // Submit registration
        await tester.tap(find.text('REGISTER CASHIER'));
        await tester.pumpAndSettle();

        // Both cashiers should now appear
        expect(find.text('Fatima Akhter'), findsOneWidget);
        expect(find.text('Kamal Hossain'), findsOneWidget);

        // Delete Fatima Akhter
        await tester.tap(find.byIcon(Icons.delete_outline).first);
        await tester.pumpAndSettle();

        expect(find.text('Remove Cashier'), findsOneWidget);
        await tester.tap(find.text('DEACTIVATE'));
        await tester.pumpAndSettle();

        // Fatima removed, Kamal remains
        expect(find.text('Fatima Akhter'), findsNothing);
        expect(find.text('Kamal Hossain'), findsOneWidget);
      },
    );
  });
}

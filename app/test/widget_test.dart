import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/models/item_model.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';
import 'package:app/widgets/product_confirmation_dialog.dart';
import 'package:app/widgets/receipt_dialog.dart';

void main() {
  group('Tillpost Retail POS 3-Column Desktop Widget Tests', () {
    late CartController cartController;
    late PosApiService fakeApiService;

    setUp(() {
      cartController = CartController();
      fakeApiService = PosApiService(
        client: MockClient((request) async {
          final uri = request.url;

          // Product search (scanner live search)
          if (uri.path.contains('get_products')) {
            final q = (uri.queryParameters['search'] ?? '').toLowerCase();
            final products = 'cotton jamdani saree'.contains(q)
                ? [
                    {
                      'item_code': 'FER-SR-01001-FS',
                      'item_name': 'Cotton Jamdani Saree (Navy Blue)',
                      'selling_price': 4500.0,
                      'stock_available': 10.0,
                      'uom': 'Nos',
                      'variant': 'Size: Free',
                    },
                    {
                      'item_code': 'FER-SR-01002-M',
                      'item_name': 'Cotton Jamdani Saree (Maroon)',
                      'selling_price': 4200.0,
                      'stock_available': 3.0,
                      'uom': 'Nos',
                    },
                  ]
                : [];
            return http.Response(
              jsonEncode({'message': {'success': true, 'products': products, 'total_count': products.length}}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          // Item Lookup Endpoint (barcode or item code)
          if (uri.path.contains('lookup_item')) {
            final barcode = uri.queryParameters['barcode'];
            if (barcode == 'PKT01') {
              // A packet sticker: the server lists what's inside instead of selling the sticker.
              return http.Response(
                jsonEncode({
                  'success': false,
                  'is_packet': true,
                  'error': 'Packet sticker: pick the piece.',
                  'packet': {
                    'item_code': 'TMPL-BRA',
                    'item_name': 'Cotton Bra',
                    'pieces': [
                      {'item_code': 'BRA-32B', 'type': 'Push-up', 'size': '32B', 'colour': 'Black', 'stock': 0, 'price': 450},
                      {'item_code': 'FER-SR-01001-FS', 'type': 'Push-up', 'size': '34B', 'colour': 'Black', 'stock': 4, 'price': 450},
                    ],
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            if (barcode == 'FER01001' || barcode == 'FER-SR-01001-FS') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'data': {
                    'item_code': 'FER-SR-01001-FS',
                    'item_name': 'Cotton Jamdani Saree (Navy Blue)',
                    'item_group': 'Saree',
                    'selling_price': 4500.0,
                    'currency': 'BDT',
                    'stock_available': 10.0,
                    'uom': 'Nos',
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'success': false,
                'error': "Item with barcode '$barcode' not found.",
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          // Customer Search Endpoint
          if (uri.path.contains('search_customers')) {
            final q = uri.queryParameters['query'] ?? '';
            if (q.contains('01711')) {
              return http.Response(
                jsonEncode({
                  'message': {
                    'customers': [
                      {
                        'name': 'CUST-00001',
                        'customer_name': 'Amina Begum',
                        'mobile_no': '01711000111',
                        'customer_details': 'Banani, Dhaka',
                      }
                    ]
                  }
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(
              jsonEncode({
                'message': {'customers': []}
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          // Create Customer Endpoint
          if (uri.path.contains('create_customer')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'message': {
                  'customer': {
                    'name': 'CUST-00002',
                    'customer_name': body['name'] ?? body['phone'],
                    'mobile_no': body['phone'],
                    'customer_details': body['details'] ?? '',
                  }
                }
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          // Submit Sale Endpoint
          if (uri.path.contains('submit_sale')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final items = body['items'] as List<dynamic>? ?? [];
            if (items.isEmpty) {
              return http.Response(
                jsonEncode({
                  'success': false,
                  'error': 'Cart is empty. At least one item is required.',
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }

            return http.Response(
              jsonEncode({
                'success': true,
                'invoice_id': 'ACC-SINV-2026-00001',
                'grand_total': 4500.0,
                'paid_amount': 5000.0,
                'change_amount': 500.0,
                'receipt': {
                  'shop_name': "My Shop",
                  'invoice_id': 'ACC-SINV-2026-00001',
                  'date': '05 Oct 2026',
                  'time': '18:00',
                  'cashier': body['cashier_id'] ?? 'Cashier',
                  'customer': body['customer'] ?? 'Walk-in Customer',
                  'grand_total': 4500.0,
                  'paid_amount': 5000.0,
                  'change_amount': 500.0,
                  'payment_mode': 'Cash',
                  'return_policy':
                      'Exchange allowed within 7 days with this digital receipt intact.',
                  'formatted_text':
                      '========================================\nTILLPOST RECEIPT\nInvoice: ACC-SINV-2026-00001\n========================================',
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          // Cashier Endpoints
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
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          if (uri.path.contains('create_cashier')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final name = body['name'] ?? 'New Cashier';
            return http.Response(
              jsonEncode({
                'success': true,
                'cashier': {
                  'id': 'HR-EMP-00002',
                  'employee_name': name,
                  'status': 'Active',
                  'designation': 'Cashier',
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          if (uri.path.contains('update_cashier')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({
                'success': true,
                'cashier': {
                  'id': body['cashier_id'] ?? 'HR-EMP-00001',
                  'employee_name': body['name'] ?? 'Updated Cashier',
                  'status': body['status'] ?? 'Active',
                  'designation': 'Cashier',
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          if (uri.path.contains('delete_cashier')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'message': 'Cashier deactivated.',
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }

          return http.Response('Not Found', 404);
        }),
      );
    });

    testWidgets(
      '1. TillpostApp boots with 8 canonical sidebar items, Home = POS default, and 3-column workspace',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          TillpostApp(
            cartController: cartController,
            apiService: fakeApiService,
          ),
        );
        await tester.pumpAndSettle();

        // Brand and Sidebar (8 canonical items)
        expect(find.text('TILLPOST'), findsAtLeastNWidgets(1));
        expect(find.text('Home'), findsOneWidget);
        expect(find.text('Sales'), findsOneWidget);
        expect(find.text('Products'), findsOneWidget);
        expect(find.text('Purchasing'), findsOneWidget);
        expect(find.text('Customers'), findsOneWidget);
        expect(find.text('Reports'), findsOneWidget);
        expect(find.text('Finance'), findsOneWidget);
        expect(find.text('Settings'), findsOneWidget);

        // 3-Column POS Workspace
        expect(find.text('SCANNER'), findsOneWidget);
        expect(find.text('CUSTOMER'), findsOneWidget);
        expect(find.text('CURRENT CART'), findsOneWidget);
        expect(find.text('Cart is empty'), findsOneWidget);
      },
    );

    testWidgets(
      '2. Barcode scan opens Product Confirmation Dialog and Enter adds item (strict no-auto-increment)',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: PosCashierScreen(
              cartController: cartController,
              apiService: fakeApiService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final barcodeInput = find.widgetWithText(
          TextField,
          'Scan or type barcode (e.g. FER01001)...',
        );
        expect(barcodeInput, findsOneWidget);

        // Enter barcode and submit
        await tester.enterText(barcodeInput, 'FER01001');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();

        // Product Confirmation Dialog MUST be visible
        expect(find.byType(ProductConfirmationDialog), findsOneWidget);
        expect(find.text('PRODUCT CONFIRMATION'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(ProductConfirmationDialog),
            matching: find.text('Cotton Jamdani Saree (Navy Blue)'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(ProductConfirmationDialog),
            matching: find.text('৳ 4500.00'),
          ),
          findsOneWidget,
        );

        // Confirm addition via Confirm button
        final confirmBtn = find.textContaining('ADD TO CART');
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        // Verify item in Cart
        expect(cartController.items.length, 1);
        expect(cartController.totalPayable, 4500.0);
      },
    );

    testWidgets('2c. A packet sticker opens a picker; the picked piece goes through the normal confirm', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: PosCashierScreen(cartController: cartController, apiService: fakeApiService),
      ));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Scan or type barcode (e.g. FER01001)...'), 'PKT01');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.text('Cotton Bra'), findsOneWidget);
      expect(find.text('Which piece did the customer take?'), findsOneWidget);
      expect(tester.widget<ListTile>(find.byKey(const ValueKey('packet_piece_BRA-32B'))).enabled, isFalse, reason: 'none left');
      await tester.tap(find.byKey(const ValueKey('packet_size_34B')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('packet_piece_BRA-32B')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('packet_piece_FER-SR-01001-FS')));
      await tester.pumpAndSettle();

      expect(find.byType(ProductConfirmationDialog), findsOneWidget);
      await tester.tap(find.textContaining('ADD TO CART'));
      await tester.pumpAndSettle();
      expect(cartController.items.single.item.itemCode, 'FER-SR-01001-FS');
    });

    testWidgets('3. Unmatched barcode lookup displays error alert', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: PosCashierScreen(
            cartController: cartController,
            apiService: fakeApiService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final barcodeInput = find.widgetWithText(
        TextField,
        'Scan or type barcode (e.g. FER01001)...',
      );
      await tester.enterText(barcodeInput, 'UNKNOWN999');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        find.text("Item with barcode 'UNKNOWN999' not found."),
        findsOneWidget,
      );
      expect(cartController.isEmpty, isTrue);
    });

    testWidgets(
      '4. Customer lookup suggests matching customer and allows selection or skip',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: PosCashierScreen(
              cartController: cartController,
              apiService: fakeApiService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Walk-in Customer'), findsOneWidget);

        // Search customer phone
        final phoneField = find.widgetWithText(
          TextField,
          'e.g. 01711000111 or name...',
        );
        await tester.enterText(phoneField, '01711');
        // Wait for debounce 300ms
        await tester.pump(const Duration(milliseconds: 350));
        await tester.pumpAndSettle();

        // Customer suggestion list item
        expect(find.text('Amina Begum'), findsOneWidget);
        expect(find.text('Mobile: 01711000111'), findsOneWidget);

        // Tap suggestion
        await tester.tap(find.text('Amina Begum'));
        await tester.pumpAndSettle();

        // Customer selected in controller and UI badge
        expect(cartController.customer, isNotNull);
        expect(cartController.customer!.customerName, 'Amina Begum');
        expect(find.text('Customer selected: Amina Begum'), findsOneWidget);

        // Skip / clear customer
        final skipBtn = find.text('Skip');
        await tester.tap(skipBtn);
        await tester.pumpAndSettle();

        expect(cartController.customer, isNull);
        expect(find.text('Continuing as Walk-in Customer'), findsOneWidget);
      },
    );

    testWidgets(
      '5. Cart quantity stepper, discount, cash tender, and receipt dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        cartController.addItem(
          const ItemModel(
            itemCode: 'FER-SR-01001-FS',
            itemName: 'Cotton Jamdani Saree (Navy Blue)',
            itemGroup: 'Saree',
            sellingPrice: 4500.0,
            currency: 'BDT',
            stockAvailable: 10.0,
            uom: 'Nos',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: PosCashierScreen(
              cartController: cartController,
              apiService: fakeApiService,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(cartController.items.first.qty, 1);

        // Stepper: Increment to 2
        final addBtn = find.byIcon(Icons.add_circle_outline);
        await tester.tap(addBtn);
        await tester.pumpAndSettle();
        expect(cartController.items.first.qty, 2);
        expect(cartController.totalPayable, 9000.0);

        // Stepper: Decrement back to 1
        final removeBtn = find.byIcon(Icons.remove_circle_outline);
        await tester.tap(removeBtn);
        await tester.pumpAndSettle();
        expect(cartController.items.first.qty, 1);
        expect(cartController.totalPayable, 4500.0);

        // Discount: Apply ৳100 discount chip
        final chip100 = find.text('৳ 100');
        await tester.tap(chip100);
        await tester.pumpAndSettle();
        expect(cartController.discountAmount, 100.0);
        expect(cartController.totalPayable, 4400.0);

        // Reset discount to 0
        final chipNone = find.text('None');
        await tester.tap(chipNone);
        await tester.pumpAndSettle();
        expect(cartController.discountAmount, 0.0);
        expect(cartController.totalPayable, 4500.0);

        // Open Cash Tender Modal
        final checkoutBtn = find.widgetWithText(
          FilledButton,
          'PAY / CHECKOUT (৳ 4500) [F12]',
        );
        await tester.tap(checkoutBtn);
        await tester.pumpAndSettle();

        expect(find.byType(CashTenderModal), findsOneWidget);
        expect(find.text('CASH TENDER'), findsOneWidget);

        // Set preset tender ৳ 5,000
        final chip5000 = find.text('৳ 5,000');
        await tester.tap(chip5000);
        await tester.pumpAndSettle();

        expect(find.text('CHANGE DUE'), findsOneWidget);
        expect(find.text('৳ 500.00'), findsOneWidget);

        // Confirm sale
        final confirmBtn = find.widgetWithText(FilledButton, 'CONFIRM SALE');
        await tester.ensureVisible(confirmBtn);
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        // Digital Receipt Dialog displayed
        expect(find.byType(ReceiptDialog), findsOneWidget);
        expect(find.text('DIGITAL RECEIPT'), findsOneWidget);
        expect(cartController.isEmpty, isTrue);

        // Close receipt dialog
        final newSaleBtn = find.byKey(const ValueKey('btn_receipt_close'));
        await tester.tap(newSaleBtn);
        await tester.pumpAndSettle();

        expect(find.text('Cart is empty'), findsOneWidget);
      },
    );

    testWidgets('5b. Hold Tab 1, sell on Tab 2, resume Tab 1 with cart and typed phone intact', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      const saree = ItemModel(
        itemCode: 'FER-SR-01001-FS',
        itemName: 'Cotton Jamdani Saree (Navy Blue)',
        itemGroup: 'Saree',
        sellingPrice: 4500.0,
        currency: 'BDT',
        stockAvailable: 10.0,
        uom: 'Nos',
      );
      cartController.addItemWithQty(saree, 2);

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: PosCashierScreen(cartController: cartController, apiService: fakeApiService),
      ));
      await tester.pumpAndSettle();

      // Tab 1: customer waiting on a bKash OTP, phone typed but not yet picked
      await tester.enterText(find.byKey(const ValueKey('customer_lookup_field')), '01712345678');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_hold_new_tab')));
      await tester.pumpAndSettle();

      expect(cartController.activeTab, 1);
      expect(cartController.isEmpty, isTrue);
      expect(find.text('01712345678'), findsNothing);
      expect(find.text('Tab 1 (2 items) …5678'), findsOneWidget, reason: 'held tab badge');

      // Tab 2: next customer buys one saree for cash
      cartController.addItem(saree);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'PAY / CHECKOUT (৳ 4500) [F12]'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('৳ 5,000'));
      await tester.pumpAndSettle();
      final confirmBtn = find.widgetWithText(FilledButton, 'CONFIRM SALE');
      await tester.ensureVisible(confirmBtn);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_receipt_close')));
      await tester.pumpAndSettle();

      // Tab 2 closed; Tab 1 resumed intact
      expect(cartController.tabCount, 1);
      expect(cartController.activeTab, 0);
      expect(cartController.items.single.qty, 2);
      expect(find.text('01712345678'), findsOneWidget);
    });

    testWidgets('5c. [/] jumps to the scanner, but types normally inside a text field; shortcut pills shown',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: PosCashierScreen(cartController: cartController, apiService: fakeApiService),
      ));
      await tester.pumpAndSettle();
      expect(find.text('/'), findsOneWidget);
      expect(find.text('Alt+1'), findsOneWidget);

      final scanner = find.byWidgetPredicate((w) => w is TextField && w.autofocus);
      bool scannerFocused() => tester.widget<TextField>(scanner).focusNode!.hasFocus;

      await tester.tap(find.byKey(const ValueKey('customer_lookup_field')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(scannerFocused(), isFalse, reason: 'typing in the customer field keeps focus');

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(scannerFocused(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.slash);
      await tester.pumpAndSettle();
      expect(scannerFocused(), isTrue);
    });

    testWidgets('2b. Scanner search: variant + stock shown, click or arrows+Enter add to cart, repeats confirm',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: PosCashierScreen(cartController: cartController, apiService: fakeApiService),
        ),
      );
      await tester.pumpAndSettle();

      final scanner = find.widgetWithText(TextField, 'Scan or type barcode (e.g. FER01001)...');

      // One character: no search
      await tester.enterText(scanner, 'c');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('scanner_product_matches')), findsNothing);

      // Two+ characters: debounced search shows the match with stock and price
      await tester.enterText(scanner, 'cot');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final matches = find.byKey(const ValueKey('scanner_product_matches'));
      expect(matches, findsOneWidget);
      expect(find.descendant(of: matches, matching: find.text('Cotton Jamdani Saree (Navy Blue)')), findsOneWidget);
      expect(find.descendant(of: matches, matching: find.text('৳ 4,500')), findsOneWidget);

      expect(find.descendant(of: matches, matching: find.textContaining('Size: Free')), findsOneWidget);

      // Tap a new item -> added straight to the cart, list and input cleared
      await tester.tap(find.text('Cotton Jamdani Saree (Navy Blue)'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductConfirmationDialog), findsNothing);
      expect(cartController.items.single.item.itemCode, 'FER-SR-01001-FS');
      expect(find.byKey(const ValueKey('scanner_product_matches')), findsNothing);
      expect(tester.widget<TextField>(scanner).controller!.text, isEmpty);

      // Keyboard: Down, Down highlights the 2nd row; Enter adds it
      await tester.enterText(scanner, 'cot');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(tester.widget<ListTile>(find.ancestor(of: find.text('Cotton Jamdani Saree (Maroon)'), matching: find.byType(ListTile))).selected, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(cartController.items.map((ci) => ci.item.itemCode), ['FER-SR-01001-FS', 'FER-SR-01002-M']);
      expect(tester.testTextInput.hasAnyClients, isTrue);

      // Picking an item already in the cart still asks for confirmation (no silent increments)
      await tester.enterText(scanner, 'cot');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: matches, matching: find.text('Cotton Jamdani Saree (Navy Blue)')));
      await tester.pumpAndSettle();
      expect(find.byType(ProductConfirmationDialog), findsOneWidget);
    });
  });
}

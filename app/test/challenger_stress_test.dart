import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/cart_item.dart';
import 'package:app/models/item_model.dart';
import 'package:app/models/receipt_model.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/utils/tender_calculator.dart';
import 'package:app/widgets/cash_tender_modal.dart';


void main() {
  group('Empirical Challenger Stress Suite: TenderCalculator', () {
    test('1.1 Sub-cent boundary and fractional rounding', () {
      // 0.004 rounds down to 0.00
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 4500.00,
          cashTendered: 4500.004,
        ),
        0.00,
      );

      // 0.006 rounds up to 0.01
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 4500.00,
          cashTendered: 4500.006,
        ),
        0.01,
      );

      // 0.005 standard round
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 4500.00,
          cashTendered: 4500.005,
        ),
        0.01,
      );

      // Floating point binary representation issues: 0.1 + 0.2
      final changeFloat = TenderCalculator.calculateChange(
        totalPayable: 0.1,
        cashTendered: 0.3,
      );
      expect(changeFloat, 0.2);

      final shortfallFloat = TenderCalculator.calculateShortfall(
        totalPayable: 0.3,
        cashTendered: 0.1,
      );
      expect(shortfallFloat, 0.2);
    });

    test('1.2 Negative tender and negative payable edge cases', () {
      // Negative tender with positive payable
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 1000.0,
          cashTendered: -500.0,
        ),
        isFalse,
      );
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 1000.0,
          cashTendered: -500.0,
        ),
        0.0,
      );
      // Shortfall handles difference: 1000 - (-500) = 1500
      expect(
        TenderCalculator.calculateShortfall(
          totalPayable: 1000.0,
          cashTendered: -500.0,
        ),
        1500.0,
      );

      // Negative payable (corrupted or refund cart): must not be marked sufficient
      expect(
        TenderCalculator.isSufficient(
          totalPayable: -100.0,
          cashTendered: 50.0,
        ),
        isFalse,
      );
      expect(
        TenderCalculator.isSufficient(
          totalPayable: -100.0,
          cashTendered: -50.0,
        ),
        isFalse,
      );
    });

    test('1.3 Zero boundaries: zero tender and zero payable', () {
      // Zero tender on positive payable
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 4500.0,
          cashTendered: 0.0,
        ),
        isFalse,
      );
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 4500.0,
          cashTendered: 0.0,
        ),
        0.0,
      );
      expect(
        TenderCalculator.calculateShortfall(
          totalPayable: 4500.0,
          cashTendered: 0.0,
        ),
        4500.0,
      );

      // Zero payable (empty cart) must never be sufficient
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 0.0,
          cashTendered: 1000.0,
        ),
        isFalse,
      );
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 0.0,
          cashTendered: 0.0,
        ),
        isFalse,
      );
    });

    test('1.4 Extreme values (micro-currency ৳0.01 up to ৳1,000,000,000)', () {
      // Micro-amount 0.01
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 0.01,
          cashTendered: 0.01,
        ),
        isTrue,
      );
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 0.01,
          cashTendered: 0.01,
        ),
        0.0,
      );
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 0.01,
          cashTendered: 0.02,
        ),
        0.01,
      );

      // Large enterprise wholesale amount: 1,000,000
      expect(
        TenderCalculator.isSufficient(
          totalPayable: 1000000.0,
          cashTendered: 1000000.0,
        ),
        isTrue,
      );
      expect(
        TenderCalculator.calculateChange(
          totalPayable: 1000000.0,
          cashTendered: 1200000.0,
        ),
        200000.0,
      );

      // Huge amount: 999,999,999.99
      final hugePayable = 999999999.99;
      final hugeTendered = 1000000000.00;
      expect(
        TenderCalculator.calculateChange(
          totalPayable: hugePayable,
          cashTendered: hugeTendered,
        ),
        0.01,
      );
      expect(
        TenderCalculator.isSufficient(
          totalPayable: hugePayable,
          cashTendered: hugeTendered,
        ),
        isTrue,
      );
    });

    test('1.5 Exact equality sweep across arbitrary prices', () {
      final testCases = [
        0.01,
        0.99,
        1.00,
        49.50,
        99.95,
        1000.00,
        4500.00,
        87654.32,
        999999.99,
      ];

      for (final price in testCases) {
        expect(
          TenderCalculator.isSufficient(
            totalPayable: price,
            cashTendered: price,
          ),
          isTrue,
          reason: 'Price $price should be sufficient when tendered exactly',
        );
        expect(
          TenderCalculator.calculateChange(
            totalPayable: price,
            cashTendered: price,
          ),
          0.0,
          reason: 'Change for exact price $price should be 0.0',
        );
        expect(
          TenderCalculator.calculateShortfall(
            totalPayable: price,
            cashTendered: price,
          ),
          0.0,
          reason: 'Shortfall for exact price $price should be 0.0',
        );
      }
    });
  });

  group('Empirical Challenger Stress Suite: CartController', () {
    const itemA = ItemModel(
      itemCode: 'ITEM-A',
      itemName: 'Item A',
      itemGroup: 'Apparel',
      sellingPrice: 120.50,
      currency: 'BDT',
      stockAvailable: 5000.0,
      uom: 'Nos',
    );

    const itemB = ItemModel(
      itemCode: 'ITEM-B',
      itemName: 'Item B',
      itemGroup: 'Apparel',
      sellingPrice: 450.00,
      currency: 'BDT',
      stockAvailable: 200.0,
      uom: 'Nos',
    );

    test('2.1 Stress insertion: Adding same item 1,000 times', () {
      final cart = CartController();
      int notifyCount = 0;
      cart.addListener(() => notifyCount++);

      for (int i = 0; i < 1000; i++) {
        cart.addItem(itemA);
      }

      expect(cart.itemCount, 1);
      expect(cart.items.length, 1);
      expect(cart.items.first.qty, 1000);
      expect(cart.totalUnits, 1000);
      // 1000 * 120.50 = 120500.0
      expect(cart.totalPayable, 120500.0);
      expect(cart.items.first.lineTotal, 120500.0);
      expect(notifyCount, 1000);
      cart.dispose();
    });

    test('2.2 Quantity boundaries: decrementing at qty=1, 0, and negative numbers', () {
      final cart = CartController();
      cart.addItem(itemA);
      expect(cart.items.first.qty, 1);
      expect(cart.itemCount, 1);

      // Decrementing at qty=1 via updateQuantity with 0 removes the item
      cart.updateQuantity(itemA.itemCode, 0);
      expect(cart.items, isEmpty);
      expect(cart.itemCount, 0);
      expect(cart.totalUnits, 0);
      expect(cart.totalPayable, 0.0);
      expect(cart.isEmpty, isTrue);

      // Re-add and set negative quantity
      cart.addItem(itemA);
      expect(cart.itemCount, 1);
      cart.updateQuantity(itemA.itemCode, -5);
      expect(cart.items, isEmpty);
      expect(cart.itemCount, 0);
      expect(cart.totalUnits, 0);
      expect(cart.totalPayable, 0.0);
      expect(cart.isEmpty, isTrue);

      // Non-existent item code removal / update must be no-op
      cart.updateQuantity('DOES-NOT-EXIST', 10);
      cart.removeItem('DOES-NOT-EXIST');
      expect(cart.itemCount, 0);

      cart.dispose();
    });

    test('2.3 Randomized stress test: 10,000 operations subtotal consistency', () {
      final cart = CartController();
      final rng = Random(42); // deterministic seed

      final catalog = List.generate(
        15,
        (i) => ItemModel(
          itemCode: 'ITEM-${i + 1}',
          itemName: 'Catalog Item ${i + 1}',
          itemGroup: 'Apparel',
          sellingPrice: double.parse(((i + 1) * 37.25).toStringAsFixed(2)),
          currency: 'BDT',
          stockAvailable: 1000.0,
          uom: 'Nos',
        ),
      );

      final Map<String, int> oracleCart = {};

      for (int step = 0; step < 10000; step++) {
        final op = rng.nextInt(10);
        final item = catalog[rng.nextInt(catalog.length)];

        if (op < 5) {
          // 50% Add Item
          cart.addItem(item);
          oracleCart[item.itemCode] = (oracleCart[item.itemCode] ?? 0) + 1;
        } else if (op < 8) {
          // 30% Update Quantity
          final newQty = rng.nextInt(10); // 0..9
          cart.updateQuantity(item.itemCode, newQty);
          if (newQty <= 0) {
            oracleCart.remove(item.itemCode);
          } else {
            if (oracleCart.containsKey(item.itemCode)) {
              oracleCart[item.itemCode] = newQty;
            }
          }
        } else if (op < 9) {
          // 10% Remove Item
          cart.removeItem(item.itemCode);
          oracleCart.remove(item.itemCode);
        } else {
          // 10% Clear (occasionally, 1 in 100)
          if (rng.nextInt(10) == 0) {
            cart.clear();
            oracleCart.clear();
          }
        }

        // Verify invariants periodically every 250 steps
        if (step % 250 == 0 || step == 9999) {
          expect(cart.itemCount, oracleCart.length, reason: 'Mismatch at step $step');

          double expectedPayable = 0.0;
          int expectedUnits = 0;
          for (final entry in oracleCart.entries) {
            final catItem = catalog.firstWhere((it) => it.itemCode == entry.key);
            expectedUnits += entry.value;
            expectedPayable += catItem.sellingPrice * entry.value;
          }

          expect(cart.totalUnits, expectedUnits, reason: 'Units mismatch at step $step');
          expect(
            (cart.totalPayable - expectedPayable).abs() < 0.001,
            isTrue,
            reason: 'Payable mismatch at step $step: cart=${cart.totalPayable}, oracle=$expectedPayable',
          );
        }
      }

      cart.dispose();
    });

    test('2.4 Unmodifiable list safety test', () {
      final cart = CartController();
      cart.addItem(itemA);
      final itemsList = cart.items;

      expect(
        () => (itemsList as dynamic).add(const CartItem(item: itemB, qty: 1)),
        throwsUnsupportedError,
      );
      cart.dispose();
    });
  });

  group('Empirical Challenger Stress Suite: API & Error Envelopes', () {
    test('3.1 Malformed JSON from lookup_item throws PosApiException', () async {
      final api = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            '{malformed-json-payload-without-quotes:',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      expect(
        () => api.lookupItem('FER01001'),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          contains('Network error: FormatException'),
        )),
      );
    });

    test('3.2 Non-JSON HTML 500 error envelope handling', () async {
      final api = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            '<html><head><title>500 Internal Server Error</title></head><body><h1>Crash</h1></body></html>',
            500,
            headers: {'content-type': 'text/html'},
          );
        }),
      );

      expect(
        () => api.lookupItem('FER01001'),
        throwsA(isA<PosApiException>().having(
          (e) => e.statusCode,
          'statusCode',
          500,
        )),
      );
    });

    test('3.3 HTTP 404 / 403 / 502 error envelopes', () async {
      for (final code in [404, 403, 502, 503]) {
        final api = PosApiService(
          client: MockClient((req) async {
            return http.Response(
              '{"error": "Service unavailable"}',
              code,
            );
          }),
        );

        expect(
          () => api.lookupItem('FER01001'),
          throwsA(isA<PosApiException>().having(
            (e) => e.statusCode,
            'statusCode',
            code,
          )),
        );
      }
    });

    test('3.4 Missing fields in lookup_item response defaults gracefully', () {
      // 1. Empty map in data
      final itemEmpty = ItemModel.fromJson({'data': <String, dynamic>{}});
      expect(itemEmpty.itemCode, '');
      expect(itemEmpty.itemName, '');
      expect(itemEmpty.itemGroup, '');
      expect(itemEmpty.sellingPrice, 0.0);
      expect(itemEmpty.currency, 'BDT');
      expect(itemEmpty.stockAvailable, 0.0);
      expect(itemEmpty.uom, 'Nos');

      // 2. Direct root missing fields
      final itemRoot = ItemModel.fromJson(<String, dynamic>{});
      expect(itemRoot.itemCode, '');
      expect(itemRoot.sellingPrice, 0.0);

      // 3. Integer numbers cast safely to double
      final itemIntPrices = ItemModel.fromJson({
        'data': {
          'item_code': 'FER01',
          'item_name': 'Test Item',
          'selling_price': 4500, // int instead of double
          'stock_available': 10, // int instead of double
        }
      });
      expect(itemIntPrices.sellingPrice, 4500.0);
      expect(itemIntPrices.stockAvailable, 10.0);
    });

    test('3.5 Empty barcode lookup is rejected synchronously', () async {
      final api = PosApiService();
      expect(
        () => api.lookupItem('   '),
        throwsA(isA<PosApiException>().having(
          (e) => e.message,
          'message',
          'Barcode cannot be empty.',
        )),
      );
    });

    test('3.6 submitSale malformed JSON response returns SaleResponse with error', () async {
      final api = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            '<<<not json>>>',
            200,
          );
        }),
      );

      final resp = await api.submitSale({'items': []});
      expect(resp.success, isFalse);
      expect(resp.error, contains('Network submission error: FormatException'));
    });

    test('3.7 submitSale server rejection (out of stock, invalid account) parses correctly', () async {
      final api = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'error': 'Insufficient stock for FER-SR-01001-FS in Warehouse Stores. Available: 0.0, Required: 1.0',
            }),
            200,
          );
        }),
      );

      final resp = await api.submitSale({
        'items': [{'item_code': 'FER-SR-01001-FS', 'qty': 1, 'rate': 4500.0}]
      });

      expect(resp.success, isFalse);
      expect(resp.error, contains('Insufficient stock'));
      expect(resp.invoiceId, isNull);
      expect(resp.receipt, isNull);
    });

    test('3.8 submitSale wrapped message format deserialization', () async {
      final api = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'invoice_id': 'ACC-SINV-2026-99999',
                'grand_total': 9000.0,
                'paid_amount': 10000.0,
                'change_amount': 1000.0,
                'receipt': {
                  'shop_name': 'TILLPOST',
                  'invoice_id': 'ACC-SINV-2026-99999',
                  'cashier': 'Owner',
                  'formatted_text': '*** RECEIPT ***',
                }
              }
            }),
            200,
          );
        }),
      );

      final resp = await api.submitSale({'items': []});
      expect(resp.success, isTrue);
      expect(resp.invoiceId, 'ACC-SINV-2026-99999');
      expect(resp.grandTotal, 9000.0);
      expect(resp.paidAmount, 10000.0);
      expect(resp.changeAmount, 1000.0);
      expect(resp.receipt?.cashier, 'Owner');
      expect(resp.receipt?.formattedText, '*** RECEIPT ***');
    });

    test('3.9 ReceiptModel serialization & deserialization integrity', () {
      final jsonMap = {
        'shop_name': 'My Shop',
        'invoice_id': 'ACC-SINV-2026-00001',
        'date': '04 Oct 2026',
        'time': '20:15',
        'cashier': 'Owner',
        'customer': 'Walk-in Customer',
        'grand_total': 4500.0,
        'paid_amount': 5000.0,
        'change_amount': 500.0,
        'payment_mode': 'Cash',
        'return_policy': '7-day exchange policy with receipt.',
        'formatted_text': '=== TICKET ===',
      };

      final receipt = ReceiptModel.fromJson(jsonMap);
      expect(receipt.shopName, 'My Shop');
      expect(receipt.invoiceId, 'ACC-SINV-2026-00001');
      expect(receipt.date, '04 Oct 2026');
      expect(receipt.time, '20:15');
      expect(receipt.cashier, 'Owner');
      expect(receipt.customer, 'Walk-in Customer');
      expect(receipt.grandTotal, 4500.0);
      expect(receipt.paidAmount, 5000.0);
      expect(receipt.changeAmount, 500.0);
      expect(receipt.paymentMode, 'Cash');
      expect(receipt.returnPolicy, '7-day exchange policy with receipt.');
      expect(receipt.formattedText, '=== TICKET ===');

      final serialized = receipt.toJson();
      expect(serialized['invoice_id'], 'ACC-SINV-2026-00001');
      expect(serialized['grand_total'], 4500.0);
    });
  });

  group('Empirical Challenger Stress Suite: Adversarial UI & Widget Tests', () {
    testWidgets('4.1 CashTenderModal: Preserves cart when server rejects sale submission', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final cart = CartController();
      const testItem = ItemModel(
        itemCode: 'FER-SR-01001-FS',
        itemName: 'Cotton Jamdani Saree (Navy Blue)',
        itemGroup: 'Saree',
        sellingPrice: 4500.0,
        currency: 'BDT',
        stockAvailable: 10.0,
        uom: 'Nos',
      );
      cart.addItem(testItem);

      // API service that simulates server rejection
      final failingApi = PosApiService(
        client: MockClient((req) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'error': 'Out of stock in database',
            }),
            200,
          );
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => CashTenderModal(
                    cartController: cart,
                    apiService: failingApi,
                  ),
                ),
                child: const Text('Open Modal'),
              ),
            ),
          ),
        ),
      );

      // Open modal
      await tester.tap(find.text('Open Modal'));
      await tester.pumpAndSettle();

      // Click Exact chip
      await tester.tap(find.text('Exact (৳ 4,500)'));
      await tester.pumpAndSettle();

      // Confirm sale
      final confirmBtn = find.widgetWithText(FilledButton, 'CONFIRM SALE');
      await tester.ensureVisible(confirmBtn);
      await tester.tap(confirmBtn);
      await tester.pumpAndSettle();

      // Verify error alert is displayed
      expect(find.text('Out of stock in database'), findsOneWidget);

      // CRITICAL CHECK: Cart must NOT be cleared when sale fails
      expect(cart.isNotEmpty, isTrue);
      expect(cart.itemCount, 1);
      expect(cart.totalPayable, 4500.0);

      cart.dispose();
    });

    testWidgets('4.2 PosCashierScreen: Decrementing stepper at qty=1 cleanly removes item and displays empty view', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final cart = CartController();
      const testItem = ItemModel(
        itemCode: 'FER-SR-01001-FS',
        itemName: 'Cotton Jamdani Saree (Navy Blue)',
        itemGroup: 'Saree',
        sellingPrice: 4500.0,
        currency: 'BDT',
        stockAvailable: 10.0,
        uom: 'Nos',
      );
      cart.addItem(testItem);

      final dummyApi = PosApiService(
        client: MockClient((req) async => http.Response('{}', 200)),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PosCashierScreen(
            cartController: cart,
            apiService: dummyApi,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Cart initially shows 1 item
      expect(cart.itemCount, 1);
      expect(find.text('CURRENT CART'), findsOneWidget);

      // Tap decrement button
      await tester.tap(find.byIcon(Icons.remove_circle_outline));
      await tester.pumpAndSettle();

      // Item should be completely gone, cart should display empty placeholder
      expect(cart.isEmpty, isTrue);
      expect(find.text('Cart is empty'), findsOneWidget);

      cart.dispose();
    });
  });
}



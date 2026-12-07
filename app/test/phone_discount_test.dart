import 'package:app/models/item_model.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/screens/mobile/mobile_counter_screen.dart';
import 'package:app/widgets/phone_discount.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  phoneCounterTests();
  testWidgets('phone discount: taka, percent, below cost asks the password, remove', (tester) async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => http.Response('{}', 404)));
    final cart = CartController()
      ..addItemWithQty(const ItemModel(itemCode: 'S', itemName: 'Saree', itemGroup: 'Saree', sellingPrice: 1000, buyingPrice: 800, currency: 'BDT', stockAvailable: 5, uom: 'Nos'), 1);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => TextButton(onPressed: () => showPhoneDiscount(c, api, cart), child: const Text('open'))))));
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.enterText(find.byKey(const ValueKey('discount_value')), '100');
    await tester.tap(find.byKey(const ValueKey('discount_save')));
    await tester.pumpAndSettle();
    expect(cart.discountAmount, 100);

    await open();
    await tester.tap(find.text('% Percent'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('discount_value')), '10');
    await tester.tap(find.byKey(const ValueKey('discount_save')));
    await tester.pumpAndSettle();
    expect(cart.discountAmount, 100);
    expect(cart.discountPercentage, 10);

    await open();
    await tester.enterText(find.byKey(const ValueKey('discount_value')), '50'); // 500 < cost 800
    await tester.tap(find.byKey(const ValueKey('discount_save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discount_pin')), findsOneWidget);
    expect(cart.discountPercentage, 10, reason: 'not applied without the password');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await open();
    await tester.tap(find.byKey(const ValueKey('discount_remove')));
    await tester.pumpAndSettle();
    expect(cart.discountAmount, 0);
  });
}

void phoneCounterTests() {
  testWidgets('Not in POS: a typed name + price goes in the cart and is sent with its name', (tester) async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => http.Response('{}', 404)));
    final cart = CartController();
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileCounterScreen(apiService: api, cartController: cart, cameraSupported: false))));
    await tester.tap(find.byKey(const ValueKey('btn_quick_sale')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick_add')));
    await tester.pump();
    expect(find.textContaining('Type what it was'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('quick_what')), 'Corset chondri');
    await tester.enterText(find.byKey(const ValueKey('quick_price')), '1500');
    await tester.enterText(find.byKey(const ValueKey('quick_qty')), '2');
    await tester.tap(find.byKey(const ValueKey('quick_add')));
    await tester.pumpAndSettle();
    expect(cart.totalPayable, 3000);
    final line = cart.items.single.toSaleItemPayload();
    expect((line['item_name'], line['qty'], line['rate']), ('Corset chondri', 2, 1500.0));
    expect(line['item_code'], startsWith('QUICK-SALE'));
  });


  testWidgets('phone counter: Discount button, hold a cart, receipt phone kept per cart', (tester) async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => http.Response('{}', 404)));
    final cart = CartController()
      ..addItemWithQty(const ItemModel(itemCode: 'S', itemName: 'Saree', itemGroup: 'Saree', sellingPrice: 1000, buyingPrice: 100, currency: 'BDT', stockAvailable: 5, uom: 'Nos'), 1);
    await tester.binding.setSurfaceSize(const Size(900, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: MobileCounterScreen(apiService: api, cartController: cart, cameraSupported: false))));

    await tester.tap(find.byKey(const ValueKey('btn_customer_phone')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('customer_phone_field')), '01519600678');
    await tester.tap(find.byKey(const ValueKey('customer_phone_save')));
    await tester.pumpAndSettle();
    expect(cart.lookupText, '01519600678');

    await tester.ensureVisible(find.byKey(const ValueKey('btn_hold_cart')));
    await tester.tap(find.byKey(const ValueKey('btn_hold_cart')));
    await tester.pumpAndSettle();
    expect((cart.tabCount, cart.activeTab, cart.isEmpty, cart.lookupText), (2, 1, true, ''));
    await tester.ensureVisible(find.byKey(const ValueKey('cart_tab_0')));
    await tester.tap(find.byKey(const ValueKey('cart_tab_0')));
    await tester.pumpAndSettle();
    expect((cart.items.length, cart.lookupText), (1, '01519600678'));

    await tester.tap(find.byKey(const ValueKey('btn_mobile_discount')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('discount_value')), '100');
    await tester.tap(find.byKey(const ValueKey('discount_save')));
    await tester.pumpAndSettle();
    expect(cart.discountAmount, 100);
    expect(find.byTooltip('Discount ✓'), findsOneWidget, reason: 'the Discount button shows it is on');
  });
}

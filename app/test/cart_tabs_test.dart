import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/customer_model.dart';
import 'package:app/models/item_model.dart';
import 'package:app/state/cart_controller.dart';

const _hijab = ItemModel(
    itemCode: 'H1', itemName: 'Hijab', itemGroup: 'Hijab', sellingPrice: 300, currency: 'BDT', stockAvailable: 9, uom: 'Nos');
const _saree = ItemModel(
    itemCode: 'S1', itemName: 'Saree', itemGroup: 'Saree', sellingPrice: 4500, currency: 'BDT', stockAvailable: 9, uom: 'Nos');
const _rina = CustomerModel(name: 'CUST-1', customerName: 'Rina', mobileNo: '01712345678');

void main() {
  test('held tab keeps items, discount, customer, lookup text and payment mode', () {
    final cart = CartController()
      ..addItemWithQty(_hijab, 3)
      ..setPercentageDiscount(10)
      ..setCustomer(_rina);
    cart.lookupText = '01712345678';
    cart.paymentMode = 'bKash';

    expect(cart.holdAndNewTab(), isTrue);
    expect(cart.isEmpty, isTrue);
    expect(cart.customer, isNull);
    expect(cart.lookupText, '');
    expect(cart.paymentMode, 'Cash');
    expect(cart.hasHeldTabs, isTrue);

    // Sale completes on Tab 2 -> Tab 2 closes, Tab 1 resumes
    cart.addItem(_saree);
    cart.resetSale();

    expect(cart.tabCount, 1);
    expect(cart.activeTab, 0);
    expect(cart.items.single.qty, 3);
    expect(cart.discountPercentage, 10);
    expect(cart.customer?.mobileNo, '01712345678');
    expect(cart.lookupText, '01712345678');
    expect(cart.paymentMode, 'bKash');
  });

  test('switching tabs round-trips state and caps at 3 tabs', () {
    final cart = CartController()..addItem(_hijab);
    cart.holdAndNewTab();
    cart.addItem(_saree);
    expect(cart.holdAndNewTab(), isTrue);
    expect(cart.holdAndNewTab(), isFalse, reason: 'max 3 tabs');

    cart.switchTab(0);
    expect(cart.items.single.item.itemCode, 'H1');
    expect(cart.tabAt(1).items.single.item.itemCode, 'S1');
    cart.switchTab(1);
    expect(cart.items.single.item.itemCode, 'S1');
  });

  test('last tab resets on sale; discardAllTabs drops held carts', () {
    final cart = CartController()..addItem(_hijab)..setCustomer(_rina);
    cart.resetSale();
    expect(cart.isEmpty, isTrue);
    expect(cart.customer, isNull);

    cart.addItem(_hijab);
    cart.holdAndNewTab();
    cart.discardAllTabs();
    expect(cart.tabCount, 1);
    expect(cart.isEmpty, isTrue);
    expect(cart.hasHeldTabs, isFalse);
  });
}

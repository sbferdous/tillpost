import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/item_model.dart';
import 'package:app/state/cart_controller.dart';

void main() {
  group('CartController Unit Tests', () {
    late CartController cart;

    const item1 = ItemModel(
      itemCode: 'FER-SR-01001-FS',
      itemName: 'Cotton Jamdani Saree (Navy Blue)',
      itemGroup: 'Saree',
      sellingPrice: 4500.0,
      currency: 'BDT',
      stockAvailable: 10.0,
      uom: 'Nos',
    );

    const item2 = ItemModel(
      itemCode: 'FER-SR-02002-FS',
      itemName: 'Silk Demo Town Saree (Maroon)',
      itemGroup: 'Saree',
      sellingPrice: 3200.0,
      currency: 'BDT',
      stockAvailable: 5.0,
      uom: 'Nos',
    );

    setUp(() {
      cart = CartController();
    });

    tearDown(() {
      cart.dispose();
    });

    test('1. Initial state is empty and zeroed', () {
      expect(cart.items, isEmpty);
      expect(cart.itemCount, 0);
      expect(cart.totalUnits, 0);
      expect(cart.totalPayable, 0.0);
      expect(cart.isEmpty, isTrue);
      expect(cart.isNotEmpty, isFalse);
    });

    test('2. Adding an item creates CartItem with qty 1 and updates totals', () {
      int notifyCount = 0;
      cart.addListener(() => notifyCount++);

      cart.addItem(item1);

      expect(cart.items.length, 1);
      expect(cart.itemCount, 1);
      expect(cart.totalUnits, 1);
      expect(cart.totalPayable, 4500.0);
      expect(cart.isEmpty, isFalse);
      expect(cart.isNotEmpty, isTrue);

      final lineItem = cart.items.first;
      expect(lineItem.item.itemCode, 'FER-SR-01001-FS');
      expect(lineItem.qty, 1);
      expect(lineItem.lineTotal, 4500.0);
      expect(notifyCount, 1);
    });

    test('3. Adding duplicate item increments quantity without creating duplicate row', () {
      int notifyCount = 0;
      cart.addListener(() => notifyCount++);

      cart.addItem(item1);
      cart.addItem(item1);

      expect(cart.items.length, 1);
      expect(cart.itemCount, 1);
      expect(cart.totalUnits, 2);
      expect(cart.totalPayable, 9000.0);

      final lineItem = cart.items.first;
      expect(lineItem.qty, 2);
      expect(lineItem.lineTotal, 9000.0);
      expect(notifyCount, 2);
    });

    test('4. Updating quantity modifies line total and cart payable', () {
      cart.addItem(item1);
      expect(cart.totalPayable, 4500.0);

      cart.updateQuantity(item1.itemCode, 3);
      expect(cart.items.first.qty, 3);
      expect(cart.items.first.lineTotal, 13500.0);
      expect(cart.totalPayable, 13500.0);
      expect(cart.totalUnits, 3);
    });

    test('5. Setting quantity to 0 or negative removes the item', () {
      cart.addItem(item1);
      expect(cart.itemCount, 1);

      cart.updateQuantity(item1.itemCode, 0);
      expect(cart.items, isEmpty);
      expect(cart.itemCount, 0);
      expect(cart.totalPayable, 0.0);

      cart.addItem(item1);
      cart.updateQuantity(item1.itemCode, -2);
      expect(cart.items, isEmpty);
      expect(cart.totalPayable, 0.0);
    });

    test('6. Explicit removeItem removes only target item', () {
      cart.addItem(item1);
      cart.addItem(item2);
      expect(cart.itemCount, 2);
      expect(cart.totalPayable, 7700.0);

      cart.removeItem(item1.itemCode);
      expect(cart.itemCount, 1);
      expect(cart.items.first.item.itemCode, item2.itemCode);
      expect(cart.totalPayable, 3200.0);
    });

    test('7. Clearing cart empties items and resets payable to zero', () {
      int notifyCount = 0;
      cart.addItem(item1);
      cart.addItem(item2);

      cart.addListener(() => notifyCount++);
      cart.clear();

      expect(cart.items, isEmpty);
      expect(cart.itemCount, 0);
      expect(cart.totalUnits, 0);
      expect(cart.totalPayable, 0.0);
      expect(cart.isEmpty, isTrue);
      expect(notifyCount, 1);
    });

    test('8. Multi-item aggregation with varying quantities computes correct aggregates', () {
      cart.addItem(item1);
      cart.addItem(item1); // 2 * 4500 = 9000
      cart.addItem(item2);
      cart.updateQuantity(item2.itemCode, 3); // 3 * 3200 = 9600

      expect(cart.itemCount, 2);
      expect(cart.totalUnits, 5);
      expect(cart.totalPayable, 18600.0);
    });

    test('9. Updating non-existent item code does not crash or notify', () {
      int notifyCount = 0;
      cart.addListener(() => notifyCount++);

      cart.updateQuantity('NON_EXISTENT', 5);
      cart.removeItem('NON_EXISTENT');

      expect(notifyCount, 0);
      expect(cart.isEmpty, isTrue);
    });

    test('10. CartItem payload conversion produces ERPNext POS format', () {
      cart.addItem(item1);
      final payload = cart.items.first.toSaleItemPayload();

      expect(payload['item_code'], 'FER-SR-01001-FS');
      expect(payload['qty'], 1);
      expect(payload['rate'], 4500.0);
    });
  });

  test('per-product VAT is added on top, after the discount, and matches the shop server', () {
    const vatShirt = ItemModel(itemCode: 'V', itemName: 'VAT shirt', itemGroup: 'Kurti', sellingPrice: 1000, currency: 'BDT', stockAvailable: 5, uom: 'Nos', vatRate: 15);
    const plain = ItemModel(itemCode: 'P', itemName: 'Plain', itemGroup: 'Kurti', sellingPrice: 500, currency: 'BDT', stockAvailable: 5, uom: 'Nos');
    final cart = CartController()
      ..addItem(vatShirt)
      ..addItem(plain);
    expect(cart.vatAmount, 150);
    expect(cart.totalPayable, 1650);
    cart.setPercentageDiscount(10);
    expect(cart.vatAmount, 135, reason: '15% of the discounted 900');
    expect(cart.totalPayable, 1485, reason: 'same total the server charges');
    expect(ItemModel.fromJson({'item_code': 'V', 'vat_rate': 7.5}).vatRate, 7.5);
  });
}

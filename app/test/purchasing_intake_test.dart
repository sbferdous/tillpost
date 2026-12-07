import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/purchase_model.dart';

void main() {
  group('Purchasing Models & Intake Data Contracts', () {
    test('PurchaseInvoiceListItem parsing with return and paid flags', () {
      final json = {
        'name': 'ACC-PINV-2026-00099',
        'supplier': 'Bismillah Fashion (Islampur)',
        'supplier_name': 'Bismillah Fashion (Islampur)',
        'posting_date': '2026-10-31',
        'bill_no': 'MEMO-9901',
        'grand_total': 7700.0,
        'outstanding_amount': 0.0,
        'status': 'Paid',
        'docstatus': 1,
        'currency': 'BDT',
        'is_return': 0,
        'return_against': '',
        'is_paid': 1,
      };

      final item = PurchaseInvoiceListItem.fromJson(json);
      expect(item.id, 'ACC-PINV-2026-00099');
      expect(item.supplierName, 'Bismillah Fashion (Islampur)');
      expect(item.grandTotal, 7700.0);
      expect(item.isPaid, isTrue);
      expect(item.isReturn, isFalse);
    });

    test('PurchaseInvoiceListItem parsing return document', () {
      final json = {
        'name': 'ACC-PINV-2026-00100',
        'supplier': 'Bismillah Fashion (Islampur)',
        'posting_date': '2026-10-31',
        'bill_no': '',
        'grand_total': -1500.0,
        'outstanding_amount': 0.0,
        'status': 'Return',
        'docstatus': 1,
        'is_return': 1,
        'return_against': 'ACC-PINV-2026-00099',
        'is_paid': 0,
      };

      final item = PurchaseInvoiceListItem.fromJson(json);
      expect(item.isReturn, isTrue);
      expect(item.returnAgainst, 'ACC-PINV-2026-00099');
      expect(item.grandTotal, -1500.0);
    });

    test('PendingProduct parsing and field integrity', () {
      final json = {
        'item_code': 'PND-KAMEEZ-7F934D',
        'item_name': 'Unstitched Cotton Lawn 3-Piece',
        'item_group': 'Kameez',
        'brand': 'Local Market',
        'stock_qty': 10.0,
        'valuation_rate': 750.0,
        'description': 'Purchased from Islampur Memo 9901',
        'creation': '2026-10-31 16:30:00',
      };

      final pending = PendingProduct.fromJson(json);
      expect(pending.itemCode, 'PND-KAMEEZ-7F934D');
      expect(pending.itemName, 'Unstitched Cotton Lawn 3-Piece');
      expect(pending.itemGroup, 'Kameez');
      expect(pending.stockQty, 10.0);
      expect(pending.valuationRate, 750.0);
    });

    test('EligiblePurchaseReturnItem parsing and limits calculation', () {
      final json = {
        'purchase_invoice_item': 'row_abc_123',
        'item_code': 'CAS-PANT-BLA-M-STD',
        'item_name': 'Casual Pant Black M',
        'rate': 1200.0,
        'original_qty': 10.0,
        'already_returned_qty': 2.0,
        'remaining_invoice_qty': 8.0,
        'current_stock': 5.0,
        'max_returnable_qty': 5.0,
      };

      final elig = EligiblePurchaseReturnItem.fromJson(json);
      expect(elig.purchaseInvoiceItem, 'row_abc_123');
      expect(elig.originalQty, 10.0);
      expect(elig.alreadyReturnedQty, 2.0);
      expect(elig.remainingInvoiceQty, 8.0);
      expect(elig.currentStock, 5.0);
      expect(elig.maxReturnableQty, 5.0); // Capped by warehouse stock
    });

    test('PurchaseIntakeItem & Expense serialization', () {
      final intake = PurchaseIntakeItem(
        itemName: 'Silk Kurti',
        category: 'Kurti',
        qty: 5,
        rate: 600.0,
        isPending: true,
      );

      final serialized = intake.toJson();
      expect(serialized['item_name'], 'Silk Kurti');
      expect(serialized['category'], 'Kurti');
      expect(serialized['qty'], 5.0);
      expect(serialized['rate'], 600.0);
      expect(serialized['is_pending'], isTrue);

      final exp = PurchaseExpenseItem(
        description: 'Van fare from market',
        amount: 150.0,
      );
      final expJson = exp.toJson();
      expect(expJson['description'], 'Van fare from market');
      expect(expJson['amount'], 150.0);
    });
  });
}

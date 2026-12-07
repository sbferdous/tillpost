import 'dart:async';

import '../models/sale_response.dart';
import '../state/cart_controller.dart';
import 'pos_api_service.dart';
import 'receipt_outbox.dart';

/// What n8n needs to send a receipt: read BEFORE checkout, a successful sale clears the cart.
Map<String, dynamic> receiptPayload(PosApiService api, CartController cart, {String? phone, String? email}) => {
      'environment': api.config.environment.name, // lets n8n skip sandbox sales
      if (api.shopInfo case final shop?)
        'shop': {'name': shop.shopName, 'address': shop.fullAddress, 'phone': shop.phone, 'tax_id': shop.taxId,
          'website': shop.website, 'return_policy': shop.returnPolicy},
      'cashier_name': cart.selectedCashier?.name,
      'customer_name': cart.customer?.displayName ?? 'Walk-in Customer',
      'customer_phone': phone,
      'customer_email': email,
      'items': [
        for (final ci in cart.items)
          {'item_code': ci.item.itemCode, 'item_name': ci.item.itemName, 'qty': ci.qty, 'rate': ci.item.sellingPrice, 'amount': ci.lineTotal,
           'pieces': ci.pieces.toList()} // sticker numbers: a return is matched by them
      ],
      'subtotal': cart.subtotal,
      'discount': cart.discountAmount,
      'vat': cart.vatAmount,
      'grand_total': cart.totalPayable,
    };

/// Queues the receipt (WhatsApp, else SMS); the outbox retries until it's delivered.
void queueReceipt(Map<String, dynamic> payload, SaleResponse sale) {
  ReceiptOutbox.instance.add({
    ...payload,
    'invoice_id': sale.invoiceId ?? sale.clientTxId,
    'grand_total': sale.receipt?.grandTotal ?? payload['grand_total'],
    'payment_method': sale.receipt?.paymentMode ?? 'Cash',
    'date': sale.receipt?.date,
    'time': sale.receipt?.time,
    'paid': sale.receipt?.paidAmount,
    'change': sale.receipt?.changeAmount,
  }, waitForSale: sale.isOffline ? sale.clientTxId : null);
  unawaited(ReceiptOutbox.instance.flush());
}

import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';
import 'package:flutter/services.dart';
import '../models/receipt_model.dart';
import '../services/localization_service.dart';

/// Normalizes a Bangladeshi mobile number to `8801XXXXXXXXX`, or null if invalid.
String? normalizeBdPhone(String raw) {
  final digits = raw.replaceAll(RegExp(r'\D'), '');
  final full = digits.length == 11 && digits.startsWith('01') ? '88$digits' : digits;
  return RegExp(r'^8801[3-9]\d{8}$').hasMatch(full) ? full : null;
}

/// Returns a trimmed email if it looks valid, else null.
String? normalizeEmail(String raw) {
  final email = raw.trim();
  return RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email) ? email : null;
}

class ReceiptDialog extends StatelessWidget {
  final ReceiptModel receipt;

  /// True when the sale has a customer phone or email, so n8n can deliver the receipt.
  final bool hasContact;

  /// Thermal print handler; the Print button stays disabled until a printer is wired up.
  final VoidCallback? onPrint;

  const ReceiptDialog({super.key, required this.receipt, this.hasContact = false, this.onPrint});

  String get _receiptText =>
      receipt.formattedText.isNotEmpty ? receipt.formattedText : _buildFallbackReceiptText();

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
        const SingleActivator(LogicalKeyboardKey.enter): () =>
            Navigator.of(context).pop(),
      },
      child: Dialog(
        backgroundColor: Zinc.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Zinc.border),
        ),
        child: Container(
          width: 460,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(Icons.receipt_long, color: Zinc.accent, size: 24),
                      const SizedBox(width: 10),
                      Text(
                        context.loc.dialogDigitalReceipt,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          letterSpacing: 0.8,
                          color: Zinc.text,
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: Icon(Icons.close, size: 20, color: Zinc.muted),
                    tooltip: context.loc.close,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Receipt Container
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Zinc.card,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Zinc.border),
                ),
                constraints: const BoxConstraints(maxHeight: 380),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _receiptText,
                    style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                      height: 1.4,
                      color: Zinc.text,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerLeft,
                child: Chip(
                  key: const ValueKey('receipt_delivery_badge'),
                  avatar: Icon(hasContact ? Icons.schedule_send : Icons.person_off_outlined,
                      size: 16, color: hasContact ? const Color(0xFF22C55E) : Zinc.muted),
                  label: Text(hasContact ? context.loc.receiptQueuedForDelivery : context.loc.guestCheckoutNoDetails,
                      style: TextStyle(fontSize: 12, color: Zinc.text)),
                  backgroundColor: Zinc.card,
                  side: BorderSide(color: Zinc.border),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('btn_receipt_print'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Zinc.text,
                        side: BorderSide(color: Zinc.border),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      onPressed: onPrint,
                      icon: const Icon(Icons.print_outlined, size: 18),
                      label: Text(context.loc.printOptionalThermal),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('btn_receipt_close'),
                      style: FilledButton.styleFrom(
                        backgroundColor: Zinc.accent,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.check, size: 18),
                      label: Text(context.loc.closeNewSale,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _buildFallbackReceiptText() {
    return '''
================================================
          ${receipt.shopName}
================================================
Invoice:  ${receipt.invoiceId}
Date:     ${receipt.date}
Cashier:  ${receipt.cashier}
Customer: ${receipt.customer}
------------------------------------------------
Grand Total:     ৳ ${receipt.grandTotal.toStringAsFixed(2)}
Cash Tendered:   ৳ ${receipt.paidAmount.toStringAsFixed(2)}
Change Due:      ৳ ${receipt.changeAmount.toStringAsFixed(2)}
Payment Mode:    ${receipt.paymentMode}
------------------------------------------------
${receipt.returnPolicy}
================================================
''';
  }
}

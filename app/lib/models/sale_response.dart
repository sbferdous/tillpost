import 'receipt_model.dart';

class SaleResponse {
  final bool success;
  final String? invoiceId;
  final double grandTotal;
  final double paidAmount;
  final double changeAmount;
  final ReceiptModel? receipt;
  final String? error;
  final bool isOffline;
  final String? clientTxId;

  const SaleResponse({
    required this.success,
    this.invoiceId,
    this.grandTotal = 0.0,
    this.paidAmount = 0.0,
    this.changeAmount = 0.0,
    this.receipt,
    this.error,
    this.isOffline = false,
    this.clientTxId,
  });

  factory SaleResponse.fromJson(Map<String, dynamic> json) {
    // Unnest if response is wrapped under Frappe 'message'
    final data = json['message'] is Map<String, dynamic>
        ? json['message'] as Map<String, dynamic>
        : json;

    final bool success = data['success'] == true;
    final String? invoiceId = data['invoice_id']?.toString();
    final double grandTotal = (data['grand_total'] as num?)?.toDouble() ?? 0.0;
    final double paidAmount = (data['paid_amount'] as num?)?.toDouble() ?? 0.0;
    final double changeAmount = (data['change_amount'] as num?)?.toDouble() ?? 0.0;
    final String? error = data['error']?.toString();
    final bool isOffline = data['is_offline'] == true;
    final String? clientTxId = data['client_tx_id']?.toString();

    ReceiptModel? receipt;
    if (data['receipt'] is Map<String, dynamic>) {
      receipt = ReceiptModel.fromJson(data['receipt'] as Map<String, dynamic>);
    }

    return SaleResponse(
      success: success,
      invoiceId: invoiceId,
      grandTotal: grandTotal,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      receipt: receipt,
      error: error,
      isOffline: isOffline,
      clientTxId: clientTxId,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'success': success,
      'invoice_id': invoiceId,
      'grand_total': grandTotal,
      'paid_amount': paidAmount,
      'change_amount': changeAmount,
      'receipt': receipt?.toJson(),
      'error': error,
    };
  }

  @override
  String toString() =>
      'SaleResponse(success: $success, invoiceId: $invoiceId, total: ৳$grandTotal, error: $error)';
}

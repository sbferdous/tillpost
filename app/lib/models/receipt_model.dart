class ReceiptModel {
  final String shopName;
  final String invoiceId;
  final String date;
  final String time;
  final String cashier;
  final String customer;
  final double grandTotal;
  final double paidAmount;
  final double changeAmount;
  final String paymentMode;
  final List<Map<String, dynamic>>? paymentRows;
  final String returnPolicy;
  final String formattedText;

  const ReceiptModel({
    required this.shopName,
    required this.invoiceId,
    required this.date,
    this.time = '',
    required this.cashier,
    this.customer = 'Walk-in Customer',
    required this.grandTotal,
    required this.paidAmount,
    required this.changeAmount,
    this.paymentMode = 'Cash',
    this.paymentRows,
    required this.returnPolicy,
    required this.formattedText,
  });

  factory ReceiptModel.fromJson(Map<String, dynamic> json) {
    return ReceiptModel(
      shopName: json['shop_name']?.toString() ?? "My Shop",
      invoiceId: json['invoice_id']?.toString() ?? '',
      date: json['date']?.toString() ?? '',
      time: json['time']?.toString() ?? '',
      cashier: json['cashier']?.toString() ?? 'Cashier',
      customer: json['customer']?.toString() ?? 'Walk-in Customer',
      grandTotal: (json['grand_total'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? 0.0,
      changeAmount: (json['change_amount'] as num?)?.toDouble() ?? 0.0,
      paymentMode: json['payment_mode']?.toString() ?? 'Cash',
      paymentRows: (json['payments'] as List<dynamic>?)?.map((e) => e as Map<String, dynamic>).toList(),
      returnPolicy: json['return_policy']?.toString() ?? '',
      formattedText: json['formatted_text']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'shop_name': shopName,
      'invoice_id': invoiceId,
      'date': date,
      'time': time,
      'cashier': cashier,
      'customer': customer,
      'grand_total': grandTotal,
      'paid_amount': paidAmount,
      'change_amount': changeAmount,
      'payment_mode': paymentMode,
      'payments': paymentRows,
      'return_policy': returnPolicy,
      'formatted_text': formattedText,
    };
  }

  @override
  String toString() => 'ReceiptModel($invoiceId, total: ৳$grandTotal, paid: ৳$paidAmount, change: ৳$changeAmount)';
}

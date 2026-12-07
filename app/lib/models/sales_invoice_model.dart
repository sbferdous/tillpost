class SalesInvoiceListItem {
  final String id;
  final String customer;
  final String customerName;
  final String postingDate;
  final String postingTime;
  final double grandTotal;
  final double paidAmount;
  final double outstandingAmount;
  final String status;
  final int docstatus;
  final bool isPos;
  final String cashier;
  final String currency;

  /// How it was paid ("Cash + bKash") and pieces sold; from the sales list endpoint.
  final String pay;
  final double qty;

  const SalesInvoiceListItem({
    required this.id,
    required this.customer,
    required this.customerName,
    required this.postingDate,
    required this.postingTime,
    required this.grandTotal,
    required this.paidAmount,
    required this.outstandingAmount,
    required this.status,
    required this.docstatus,
    required this.isPos,
    required this.cashier,
    this.currency = 'BDT',
    this.pay = '',
    this.qty = 0,
  });

  factory SalesInvoiceListItem.fromJson(Map<String, dynamic> json) {
    return SalesInvoiceListItem(
      id: json['name']?.toString() ?? '',
      customer: json['customer']?.toString() ?? '',
      customerName: json['customer_name']?.toString() ?? json['customer']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? '',
      postingTime: json['posting_time']?.toString() ?? '',
      grandTotal: (json['grand_total'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (json['outstanding_amount'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Draft',
      docstatus: (json['docstatus'] as num?)?.toInt() ?? 0,
      isPos: json['is_pos'] == 1 || json['is_pos'] == true,
      cashier: json['cashier']?.toString() ?? 'Cashier',
      currency: json['currency']?.toString() ?? 'BDT',
      pay: json['pay']?.toString() ?? '',
      qty: (json['qty'] as num?)?.toDouble() ?? 0,
    );
  }
}

class SalesInvoiceDetailItem {
  final String itemCode;
  final String itemName;
  final double qty;
  final double rate;
  final double amount;
  final String uom;
  final double discountAmount;
  final double returnedQty;
  final double returnableQty;

  /// The product's built title and second line ('' = not named yet: show itemName).
  final String title, subtitle;

  const SalesInvoiceDetailItem({
    required this.itemCode,
    required this.itemName,
    required this.qty,
    required this.rate,
    required this.amount,
    required this.uom,
    this.discountAmount = 0.0,
    this.returnedQty = 0.0,
    double? returnableQty,
    this.title = '',
    this.subtitle = '',
  }) : returnableQty = returnableQty ?? (qty - returnedQty);

  factory SalesInvoiceDetailItem.fromJson(Map<String, dynamic> json) {
    final q = (json['qty'] as num?)?.toDouble() ?? 1.0;
    final retQ = (json['returned_qty'] as num?)?.toDouble() ?? 0.0;
    final remQ = (json['returnable_qty'] as num?)?.toDouble() ?? (q - retQ).clamp(0.0, double.infinity);
    return SalesInvoiceDetailItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? json['item_code']?.toString() ?? '',
      qty: q,
      rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      uom: json['uom']?.toString() ?? 'Nos',
      discountAmount: (json['discount_amount'] as num?)?.toDouble() ?? 0.0,
      returnedQty: retQ,
      returnableQty: remQ,
      title: json['title']?.toString() ?? '',
      subtitle: json['subtitle']?.toString() ?? '',
    );
  }
}

class SalesInvoicePaymentItem {
  final String modeOfPayment;
  final double amount;

  const SalesInvoicePaymentItem({
    required this.modeOfPayment,
    required this.amount,
  });

  factory SalesInvoicePaymentItem.fromJson(Map<String, dynamic> json) {
    return SalesInvoicePaymentItem(
      modeOfPayment: json['mode_of_payment']?.toString() ?? 'Cash',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class SalesInvoiceDetail {
  final String id;
  final String customer;
  final String customerName;
  final String postingDate;
  final String postingTime;
  final double grandTotal;
  final double netTotal;
  final double totalDiscount;
  final double paidAmount;
  final double changeAmount;
  final double outstandingAmount;
  final String status;
  final int docstatus;
  final bool isPos;
  final bool isReturn;
  final String? returnAgainst;
  final List<String> auditHistory;
  final String cashier;
  final String remarks;
  final String currency;
  final List<SalesInvoiceDetailItem> items;
  final List<SalesInvoicePaymentItem> payments;
  final String? receiptFormattedText;

  /// Sticker pieces this sale took off the shelf (code, item_code, piece_no, status) and "to check" notes about it.
  final List<Map<String, dynamic>> pieces;
  final List<Map<String, dynamic>> checks;
  final List<Map<String, dynamic>> returns;

  const SalesInvoiceDetail({
    required this.id,
    required this.customer,
    required this.customerName,
    required this.postingDate,
    required this.postingTime,
    required this.grandTotal,
    required this.netTotal,
    required this.totalDiscount,
    required this.paidAmount,
    required this.changeAmount,
    required this.outstandingAmount,
    required this.status,
    required this.docstatus,
    required this.isPos,
    this.isReturn = false,
    this.returnAgainst,
    this.auditHistory = const [],
    required this.cashier,
    required this.remarks,
    this.currency = 'BDT',
    required this.items,
    required this.payments,
    this.receiptFormattedText,
    this.pieces = const [],
    this.checks = const [],
    this.returns = const [],
  });

  factory SalesInvoiceDetail.fromJson(Map<String, dynamic> json, {Map<String, dynamic>? receipt}) {
    final inv = json['invoice'] is Map<String, dynamic> ? json['invoice'] : json;
    final itemsList = (inv['items'] as List<dynamic>?)
            ?.map((i) => SalesInvoiceDetailItem.fromJson(i as Map<String, dynamic>))
            .toList() ??
        [];
    final paymentsList = (inv['payments'] as List<dynamic>?)
            ?.map((p) => SalesInvoicePaymentItem.fromJson(p as Map<String, dynamic>))
            .toList() ??
        [];

    final rcpt = receipt ?? (json['receipt'] as Map<String, dynamic>?);
    final history = (inv['audit_history'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    return SalesInvoiceDetail(
      id: inv['name']?.toString() ?? '',
      customer: inv['customer']?.toString() ?? '',
      customerName: inv['customer_name']?.toString() ?? inv['customer']?.toString() ?? '',
      postingDate: inv['posting_date']?.toString() ?? '',
      postingTime: inv['posting_time']?.toString() ?? '',
      grandTotal: (inv['grand_total'] as num?)?.toDouble() ?? 0.0,
      netTotal: (inv['net_total'] as num?)?.toDouble() ?? 0.0,
      totalDiscount: (inv['total_discount'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (inv['paid_amount'] as num?)?.toDouble() ?? 0.0,
      changeAmount: (inv['change_amount'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (inv['outstanding_amount'] as num?)?.toDouble() ?? 0.0,
      status: inv['status']?.toString() ?? 'Draft',
      docstatus: (inv['docstatus'] as num?)?.toInt() ?? 0,
      isPos: inv['is_pos'] == 1 || inv['is_pos'] == true,
      isReturn: inv['is_return'] == 1 || inv['is_return'] == true,
      returnAgainst: inv['return_against']?.toString(),
      auditHistory: history,
      cashier: inv['cashier']?.toString() ?? 'Cashier',
      remarks: inv['remarks']?.toString() ?? '',
      currency: inv['currency']?.toString() ?? 'BDT',
      items: itemsList,
      payments: paymentsList,
      receiptFormattedText: rcpt?['formatted_text']?.toString(),
      pieces: [for (final m in (json['pieces'] as List?) ?? const []) Map<String, dynamic>.from(m as Map)],
      checks: [for (final m in (json['checks'] as List?) ?? const []) Map<String, dynamic>.from(m as Map)],
      returns: [for (final m in (inv['returns'] as List?) ?? const []) Map<String, dynamic>.from(m as Map)],
    );
  }
}

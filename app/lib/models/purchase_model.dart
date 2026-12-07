class PurchaseInvoiceListItem {
  final String id;
  final String supplier;
  final String supplierName;
  final String postingDate;
  final String billNo;
  final double grandTotal;
  final double outstandingAmount;
  final String status;
  final int docstatus;
  final String currency;
  final bool isReturn;
  final String returnAgainst;
  final bool isPaid;

  const PurchaseInvoiceListItem({
    required this.id,
    required this.supplier,
    required this.supplierName,
    required this.postingDate,
    required this.billNo,
    required this.grandTotal,
    required this.outstandingAmount,
    required this.status,
    required this.docstatus,
    this.currency = 'BDT',
    this.isReturn = false,
    this.returnAgainst = '',
    this.isPaid = false,
  });

  factory PurchaseInvoiceListItem.fromJson(Map<String, dynamic> json) {
    return PurchaseInvoiceListItem(
      id: json['name']?.toString() ?? '',
      supplier: json['supplier']?.toString() ?? '',
      supplierName: json['supplier_name']?.toString() ?? json['supplier']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? '',
      billNo: json['bill_no']?.toString() ?? '',
      grandTotal: (json['grand_total'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (json['outstanding_amount'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Draft',
      docstatus: (json['docstatus'] as num?)?.toInt() ?? 0,
      currency: json['currency']?.toString() ?? 'BDT',
      isReturn: (json['is_return'] as num?)?.toInt() == 1,
      returnAgainst: json['return_against']?.toString() ?? '',
      isPaid: (json['is_paid'] as num?)?.toInt() == 1,
    );
  }
}

class PurchaseDetailItem {
  final String itemCode;
  final String itemName;
  final double qty;
  final double rate;
  final double amount;
  final String uom;
  final String warehouse;
  final String purchaseInvoiceItem;

  const PurchaseDetailItem({
    required this.itemCode,
    required this.itemName,
    required this.qty,
    required this.rate,
    required this.amount,
    required this.uom,
    required this.warehouse,
    this.purchaseInvoiceItem = '',
  });

  factory PurchaseDetailItem.fromJson(Map<String, dynamic> json) {
    return PurchaseDetailItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? json['item_code']?.toString() ?? '',
      qty: (json['qty'] as num?)?.toDouble() ?? 1.0,
      rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      uom: json['uom']?.toString() ?? 'Nos',
      warehouse: json['warehouse']?.toString() ?? '',
      purchaseInvoiceItem: json['purchase_invoice_item']?.toString() ?? '',
    );
  }
}

class PurchaseInvoiceDetail {
  final String id;
  final String supplier;
  final String supplierName;
  final String postingDate;
  final String billNo;
  final double grandTotal;
  final double netTotal;
  final double outstandingAmount;
  final double paidAmount;
  /// Goods sent back to the supplier against this memo (returns), taken off what is owed.
  final double returnedAmount;
  final bool isPaid;
  final bool isReturn;
  final String returnAgainst;
  final String status;
  final int docstatus;
  final String currency;
  final String remarks;
  final List<PurchaseDetailItem> items;

  const PurchaseInvoiceDetail({
    required this.id,
    required this.supplier,
    required this.supplierName,
    required this.postingDate,
    required this.billNo,
    required this.grandTotal,
    required this.netTotal,
    required this.outstandingAmount,
    this.paidAmount = 0.0,
    this.returnedAmount = 0.0,
    this.isPaid = false,
    this.isReturn = false,
    this.returnAgainst = '',
    required this.status,
    required this.docstatus,
    this.currency = 'BDT',
    required this.remarks,
    required this.items,
  });

  factory PurchaseInvoiceDetail.fromJson(Map<String, dynamic> json) {
    final inv = json['invoice'] is Map<String, dynamic> ? json['invoice'] : json;
    final itemsList = (inv['items'] as List<dynamic>?)
            ?.map((i) => PurchaseDetailItem.fromJson(i as Map<String, dynamic>))
            .toList() ??
        [];

    return PurchaseInvoiceDetail(
      id: inv['name']?.toString() ?? '',
      supplier: inv['supplier']?.toString() ?? '',
      supplierName: inv['supplier_name']?.toString() ?? inv['supplier']?.toString() ?? '',
      postingDate: inv['posting_date']?.toString() ?? '',
      billNo: inv['bill_no']?.toString() ?? '',
      grandTotal: (inv['grand_total'] as num?)?.toDouble() ?? 0.0,
      netTotal: (inv['net_total'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (inv['outstanding_amount'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (inv['paid_amount'] as num?)?.toDouble() ?? 0.0,
      returnedAmount: (inv['returned_amount'] as num?)?.toDouble() ?? 0.0,
      isPaid: (inv['is_paid'] as num?)?.toInt() == 1,
      isReturn: (inv['is_return'] as num?)?.toInt() == 1,
      returnAgainst: inv['return_against']?.toString() ?? '',
      status: inv['status']?.toString() ?? 'Draft',
      docstatus: (inv['docstatus'] as num?)?.toInt() ?? 0,
      currency: inv['currency']?.toString() ?? 'BDT',
      remarks: inv['remarks']?.toString() ?? '',
      items: itemsList,
    );
  }
}

class PendingProduct {
  final String itemCode;
  final String itemName;
  final String itemGroup;
  final String brand;
  final double stockQty;
  final double valuationRate;
  final String description;
  final String creation;

  const PendingProduct({
    required this.itemCode,
    required this.itemName,
    required this.itemGroup,
    required this.brand,
    required this.stockQty,
    required this.valuationRate,
    required this.description,
    required this.creation,
  });

  factory PendingProduct.fromJson(Map<String, dynamic> json) {
    return PendingProduct(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      itemGroup: json['item_group']?.toString() ?? 'All Item Groups',
      brand: json['brand']?.toString() ?? '',
      stockQty: (json['stock_qty'] as num?)?.toDouble() ?? 0.0,
      valuationRate: (json['valuation_rate'] as num?)?.toDouble() ?? 0.0,
      description: json['description']?.toString() ?? '',
      creation: json['creation']?.toString() ?? '',
    );
  }
}

class EligiblePurchaseReturnItem {
  final String purchaseInvoiceItem;
  final String itemCode;
  final String itemName;
  final double rate;
  final double originalQty;
  final double alreadyReturnedQty;
  final double remainingInvoiceQty;
  final double currentStock;
  final double maxReturnableQty;

  /// Sizes/colours this memo line was sorted into, with what is in stock: (itemCode, itemName, stock).
  final List<({String itemCode, String itemName, double stock})> pieces;

  const EligiblePurchaseReturnItem({
    required this.purchaseInvoiceItem,
    required this.itemCode,
    required this.itemName,
    required this.rate,
    required this.originalQty,
    required this.alreadyReturnedQty,
    required this.remainingInvoiceQty,
    required this.currentStock,
    required this.maxReturnableQty,
    this.pieces = const [],
  });

  factory EligiblePurchaseReturnItem.fromJson(Map<String, dynamic> json) {
    return EligiblePurchaseReturnItem(
      purchaseInvoiceItem: json['purchase_invoice_item']?.toString() ?? '',
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? json['item_code']?.toString() ?? '',
      rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
      originalQty: (json['original_qty'] as num?)?.toDouble() ?? 0.0,
      alreadyReturnedQty: (json['already_returned_qty'] as num?)?.toDouble() ?? 0.0,
      remainingInvoiceQty: (json['remaining_invoice_qty'] as num?)?.toDouble() ?? 0.0,
      currentStock: (json['current_stock'] as num?)?.toDouble() ?? 0.0,
      maxReturnableQty: (json['max_returnable_qty'] as num?)?.toDouble() ?? 0.0,
      pieces: [
        for (final p in (json['pieces'] as List? ?? const []))
          (itemCode: '${(p as Map)['item_code']}', itemName: '${p['item_name'] ?? p['item_code']}', stock: (p['stock'] as num?)?.toDouble() ?? 0.0),
      ],
    );
  }
}

class PurchaseExpenseItem {
  String description;
  double amount;

  PurchaseExpenseItem({
    required this.description,
    required this.amount,
  });

  Map<String, dynamic> toJson() => {
    'description': description,
    'amount': amount,
  };
}

class PurchaseIntakeItem {
  String? itemCode;
  String itemName;
  String category;
  String brand;
  double qty;
  double rate;
  bool isPending;
  bool isNew;
  double sellingPrice;

  PurchaseIntakeItem({
    this.itemCode,
    required this.itemName,
    this.category = 'Saree',
    this.brand = '',
    this.qty = 1.0,
    this.rate = 0.0,
    this.isPending = true,
    this.isNew = false,
    this.sellingPrice = 0.0,
  });

  Map<String, dynamic> toJson() => {
    if (itemCode != null && itemCode!.isNotEmpty) 'item_code': itemCode,
    'item_name': itemName,
    'category': category,
    'brand': brand,
    'qty': qty,
    'rate': rate,
    'is_pending': isPending,
    'is_new': isNew,
    if (sellingPrice > 0) 'selling_price': sellingPrice,
  };
}

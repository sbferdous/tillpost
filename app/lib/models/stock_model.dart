class StockBalanceItem {
  final String itemCode;
  final String itemName;
  final String itemGroup;
  final String warehouse;
  final double actualQty;
  final double reservedQty;
  final double orderedQty;
  final double availableQty;
  final String uom;
  final double valuationRate;
  final double stockValue;

  const StockBalanceItem({
    required this.itemCode,
    required this.itemName,
    required this.itemGroup,
    required this.warehouse,
    required this.actualQty,
    required this.reservedQty,
    required this.orderedQty,
    required this.availableQty,
    required this.uom,
    required this.valuationRate,
    required this.stockValue,
  });

  factory StockBalanceItem.fromJson(Map<String, dynamic> json) {
    return StockBalanceItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? json['item_code']?.toString() ?? '',
      itemGroup: json['item_group']?.toString() ?? 'General',
      warehouse: json['warehouse']?.toString() ?? '',
      actualQty: (json['actual_qty'] as num?)?.toDouble() ?? 0.0,
      reservedQty: (json['reserved_qty'] as num?)?.toDouble() ?? 0.0,
      orderedQty: (json['ordered_qty'] as num?)?.toDouble() ?? 0.0,
      availableQty: (json['available_qty'] as num?)?.toDouble() ?? 0.0,
      uom: json['uom']?.toString() ?? 'Nos',
      valuationRate: (json['valuation_rate'] as num?)?.toDouble() ?? 0.0,
      stockValue: (json['stock_value'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class StockLedgerItem {
  final String name;
  final String postingDate;
  final String postingTime;
  final String itemCode;
  final String warehouse;
  final double actualQty;
  final double qtyAfterTransaction;
  final String voucherType;
  final String voucherNo;
  final double incomingRate;
  final double valuationRate;

  const StockLedgerItem({
    required this.name,
    required this.postingDate,
    required this.postingTime,
    required this.itemCode,
    required this.warehouse,
    required this.actualQty,
    required this.qtyAfterTransaction,
    required this.voucherType,
    required this.voucherNo,
    required this.incomingRate,
    required this.valuationRate,
  });

  factory StockLedgerItem.fromJson(Map<String, dynamic> json) {
    return StockLedgerItem(
      name: json['name']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? '',
      postingTime: json['posting_time']?.toString() ?? '',
      itemCode: json['item_code']?.toString() ?? '',
      warehouse: json['warehouse']?.toString() ?? '',
      actualQty: (json['actual_qty'] as num?)?.toDouble() ?? 0.0,
      qtyAfterTransaction: (json['qty_after_transaction'] as num?)?.toDouble() ?? 0.0,
      voucherType: json['voucher_type']?.toString() ?? '',
      voucherNo: json['voucher_no']?.toString() ?? '',
      incomingRate: (json['incoming_rate'] as num?)?.toDouble() ?? 0.0,
      valuationRate: (json['valuation_rate'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

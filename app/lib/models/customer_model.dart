import 'dart:convert';

class CustomerPreferences {
  final List<String> preferredCategories;
  final List<String> preferredSizes;
  final List<String> favouriteColours;
  final List<String> brandPreferences;
  final String fabricPreferences;
  final String notes;

  const CustomerPreferences({
    this.preferredCategories = const [],
    this.preferredSizes = const [],
    this.favouriteColours = const [],
    this.brandPreferences = const [],
    this.fabricPreferences = '',
    this.notes = '',
  });

  factory CustomerPreferences.fromJson(Map<String, dynamic> json) {
    List<String> parseList(dynamic val) {
      if (val is List) {
        return val.map((e) => e.toString().trim()).where((s) => s.isNotEmpty).toList();
      }
      return const [];
    }

    return CustomerPreferences(
      preferredCategories: parseList(json['preferred_categories']),
      preferredSizes: parseList(json['preferred_sizes']),
      favouriteColours: parseList(json['favourite_colours']),
      brandPreferences: parseList(json['brand_preferences']),
      fabricPreferences: json['fabric_preferences']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'preferred_categories': preferredCategories,
      'preferred_sizes': preferredSizes,
      'favourite_colours': favouriteColours,
      'brand_preferences': brandPreferences,
      'fabric_preferences': fabricPreferences,
      'notes': notes,
    };
  }
}

class LoyaltyLedgerEntry {
  final String id;
  final String postingDate;
  final String transactionType;
  final int points;
  final double purchaseAmount;
  final String expiryDate;
  final String? invoice;
  final String reason;
  final String notes;

  const LoyaltyLedgerEntry({
    required this.id,
    required this.postingDate,
    required this.transactionType,
    required this.points,
    this.purchaseAmount = 0.0,
    this.expiryDate = '',
    this.invoice,
    this.reason = '',
    this.notes = '',
  });

  factory LoyaltyLedgerEntry.fromJson(Map<String, dynamic> json) {
    return LoyaltyLedgerEntry(
      id: json['name']?.toString() ?? json['id']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? json['date']?.toString() ?? '',
      transactionType: json['transaction_type']?.toString() ?? 'Purchase Reward',
      points: (json['loyalty_points'] as num?)?.toInt() ?? (json['points'] as num?)?.toInt() ?? 0,
      purchaseAmount: (json['purchase_amount'] as num?)?.toDouble() ?? 0.0,
      expiryDate: json['expiry_date']?.toString() ?? '',
      invoice: json['invoice']?.toString(),
      reason: json['discretionary_reason']?.toString() ?? json['reason']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
    );
  }
}

class CustomerDueInvoice {
  final String id;
  final String date;
  final double grandTotal;
  final double paidAmount;
  final double outstandingAmount;
  final String dueDate;

  const CustomerDueInvoice({
    required this.id,
    required this.date,
    required this.grandTotal,
    required this.paidAmount,
    required this.outstandingAmount,
    this.dueDate = '',
  });

  factory CustomerDueInvoice.fromJson(Map<String, dynamic> json) {
    return CustomerDueInvoice(
      id: json['id']?.toString() ?? json['name']?.toString() ?? '',
      date: json['date']?.toString() ?? json['posting_date']?.toString() ?? '',
      grandTotal: (json['grand_total'] as num?)?.toDouble() ?? (json['total'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? (json['paid'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (json['outstanding_amount'] as num?)?.toDouble() ?? (json['outstanding'] as num?)?.toDouble() ?? 0.0,
      dueDate: json['due_date']?.toString() ?? '',
    );
  }
}

class CustomerPurchaseHistoryItem {
  final String itemCode;
  final String itemName;
  final double qty;
  final double rate;
  final double amount;

  const CustomerPurchaseHistoryItem({
    required this.itemCode,
    required this.itemName,
    required this.qty,
    required this.rate,
    required this.amount,
  });

  factory CustomerPurchaseHistoryItem.fromJson(Map<String, dynamic> json) {
    return CustomerPurchaseHistoryItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      qty: (json['qty'] as num?)?.toDouble() ?? 1.0,
      rate: (json['rate'] as num?)?.toDouble() ?? 0.0,
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class CustomerPurchaseHistoryDoc {
  final String id;
  final String date;
  final double total;
  final double paid;
  final double outstanding;
  final int itemsCount;
  final bool isReturn;
  final String? returnAgainst;
  final List<CustomerPurchaseHistoryItem> items;

  const CustomerPurchaseHistoryDoc({
    required this.id,
    required this.date,
    required this.total,
    required this.paid,
    required this.outstanding,
    this.itemsCount = 0,
    this.isReturn = false,
    this.returnAgainst,
    this.items = const [],
  });

  factory CustomerPurchaseHistoryDoc.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'] as List<dynamic>? ?? [];
    final itemsList = rawItems
        .whereType<Map<String, dynamic>>()
        .map((i) => CustomerPurchaseHistoryItem.fromJson(i))
        .toList();

    return CustomerPurchaseHistoryDoc(
      id: json['id']?.toString() ?? json['name']?.toString() ?? '',
      date: json['date']?.toString() ?? json['posting_date']?.toString() ?? '',
      total: (json['grand_total'] as num?)?.toDouble() ?? (json['total'] as num?)?.toDouble() ?? 0.0,
      paid: (json['paid_amount'] as num?)?.toDouble() ?? (json['paid'] as num?)?.toDouble() ?? 0.0,
      outstanding: (json['outstanding_amount'] as num?)?.toDouble() ?? (json['outstanding'] as num?)?.toDouble() ?? 0.0,
      itemsCount: (json['items_count'] as num?)?.toInt() ?? itemsList.length,
      isReturn: json['is_return'] == true || json['is_return'] == 1,
      returnAgainst: json['return_against']?.toString(),
      items: itemsList,
    );
  }
}

class CustomerSettings {
  final bool loyaltyEnabled;
  final double earnRateSpend;
  final int earnRatePoints;
  final int minRedemptionPoints;
  final double redemptionConversionRate;
  final double maxRedemptionPercentage;
  final int expiryDurationMonths;
  final bool neverExpire;
  final double vipThresholdSpend;
  final int regularThresholdVisits;
  final int inactiveThresholdDays;

  const CustomerSettings({
    this.loyaltyEnabled = true,
    this.earnRateSpend = 100.0,
    this.earnRatePoints = 1,
    this.minRedemptionPoints = 100,
    this.redemptionConversionRate = 0.5,
    this.maxRedemptionPercentage = 50.0,
    this.expiryDurationMonths = 12,
    this.neverExpire = false,
    this.vipThresholdSpend = 15000.0,
    this.regularThresholdVisits = 3,
    this.inactiveThresholdDays = 90,
  });

  factory CustomerSettings.fromJson(Map<String, dynamic> json) {
    return CustomerSettings(
      loyaltyEnabled: json['loyalty_enabled'] == true || json['loyalty_enabled'] == 1,
      earnRateSpend: (json['earn_rate_spend'] as num?)?.toDouble() ?? 100.0,
      earnRatePoints: (json['earn_rate_points'] as num?)?.toInt() ?? 1,
      minRedemptionPoints: (json['min_redemption_points'] as num?)?.toInt() ?? 100,
      redemptionConversionRate: (json['redemption_conversion_rate'] as num?)?.toDouble() ?? 0.5,
      maxRedemptionPercentage: (json['max_redemption_percentage'] as num?)?.toDouble() ?? 50.0,
      expiryDurationMonths: (json['expiry_duration_months'] as num?)?.toInt() ?? 12,
      neverExpire: json['never_expire'] == true || json['never_expire'] == 1,
      vipThresholdSpend: (json['vip_threshold_spend'] as num?)?.toDouble() ?? 15000.0,
      regularThresholdVisits: (json['regular_threshold_visits'] as num?)?.toInt() ?? 3,
      inactiveThresholdDays: (json['inactive_threshold_days'] as num?)?.toInt() ?? 90,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'loyalty_enabled': loyaltyEnabled,
      'earn_rate_spend': earnRateSpend,
      'earn_rate_points': earnRatePoints,
      'min_redemption_points': minRedemptionPoints,
      'redemption_conversion_rate': redemptionConversionRate,
      'max_redemption_percentage': maxRedemptionPercentage,
      'expiry_duration_months': expiryDurationMonths,
      'never_expire': neverExpire,
      'vip_threshold_spend': vipThresholdSpend,
      'regular_threshold_visits': regularThresholdVisits,
      'inactive_threshold_days': inactiveThresholdDays,
    };
  }
}

class CustomerModel {
  final String name; // ERPNext primary key / ID
  final String customerName;
  final String mobileNo;
  final String emailId;
  final bool isMember;
  final String dob;
  final String details;
  final String classification; // 'New', 'Regular', 'VIP', 'Inactive'
  final int availablePoints;
  final double pointsValue;
  final double outstandingBalance;
  final double totalSpent;
  final int invoiceCount;
  final double averagePurchaseValue;
  final String lastPurchaseDate;
  final String address;
  final bool isDisabled;
  final CustomerPreferences preferences;

  const CustomerModel({
    required this.name,
    required this.customerName,
    this.mobileNo = '',
    this.emailId = '',
    this.isMember = false,
    this.dob = '',
    this.details = '',
    this.classification = 'New',
    this.availablePoints = 0,
    this.pointsValue = 0.0,
    this.outstandingBalance = 0.0,
    this.totalSpent = 0.0,
    this.invoiceCount = 0,
    this.averagePurchaseValue = 0.0,
    this.lastPurchaseDate = '',
    this.address = '',
    this.isDisabled = false,
    this.preferences = const CustomerPreferences(),
  });

  factory CustomerModel.fromJson(Map<String, dynamic> json) {
    final cName = json['customer_name']?.toString() ?? json['name']?.toString() ?? '';
    final phone = json['mobile_no']?.toString() ?? '';
    final email = json['email_id']?.toString() ?? '';
    final detailsStr = json['customer_details']?.toString() ?? json['details']?.toString() ?? '';
    var dobStr = json['dob']?.toString() ?? '';
    if (dobStr.isEmpty && detailsStr.contains('DOB:')) {
      dobStr = detailsStr.split('DOB:')[1].split('\n')[0].trim();
    }
    final isMem = json['is_member'] == true ||
        (cName.isNotEmpty &&
            (phone.isNotEmpty || email.isNotEmpty) &&
            !cName.toLowerCase().contains('walk-in') &&
            !cName.toLowerCase().contains('guest'));

    CustomerPreferences pref = const CustomerPreferences();
    if (json['preferences'] is Map<String, dynamic>) {
      pref = CustomerPreferences.fromJson(json['preferences'] as Map<String, dynamic>);
    } else if (json['clothing_preferences'] is String && (json['clothing_preferences'] as String).isNotEmpty) {
      try {
        pref = CustomerPreferences.fromJson(jsonDecode(json['clothing_preferences']));
      } catch (_) {}
    }

    return CustomerModel(
      name: json['id']?.toString() ?? json['name']?.toString() ?? '',
      customerName: cName,
      mobileNo: phone,
      emailId: email,
      isMember: isMem,
      dob: dobStr,
      details: detailsStr,
      classification: json['classification']?.toString() ?? 'New',
      availablePoints: (json['available_points'] as num?)?.toInt() ?? 0,
      pointsValue: (json['points_value'] as num?)?.toDouble() ?? 0.0,
      outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0.0,
      totalSpent: (json['total_spent'] as num?)?.toDouble() ?? 0.0,
      invoiceCount: (json['invoice_count'] as num?)?.toInt() ?? 0,
      averagePurchaseValue: (json['average_purchase_value'] as num?)?.toDouble() ?? 0.0,
      lastPurchaseDate: json['last_purchase_date']?.toString() ?? '',
      address: json['customer_address']?.toString() ?? json['address']?.toString() ?? '',
      isDisabled: json['is_disabled'] == 1 || json['is_disabled'] == true || json['disabled'] == 1,
      preferences: pref,
    );
  }

  String get displayName => customerName.isNotEmpty ? customerName : name;

  Map<String, dynamic> toJson() {
    return {
      'id': name,
      'name': name,
      'customer_name': customerName,
      'mobile_no': mobileNo,
      'email_id': emailId,
      'is_member': isMember,
      'dob': dob,
      'customer_details': details,
      'classification': classification,
      'available_points': availablePoints,
      'points_value': pointsValue,
      'outstanding_balance': outstandingBalance,
      'total_spent': totalSpent,
      'invoice_count': invoiceCount,
      'average_purchase_value': averagePurchaseValue,
      'last_purchase_date': lastPurchaseDate,
      'address': address,
      'is_disabled': isDisabled ? 1 : 0,
      'preferences': preferences.toJson(),
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CustomerModel &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          mobileNo == other.mobileNo &&
          emailId == other.emailId;

  @override
  int get hashCode => Object.hash(name, mobileNo, emailId);

  @override
  String toString() =>
      'CustomerModel($customerName, mobile: $mobileNo, member: $isMember, points: $availablePoints)';
}

class CustomerProfile {
  final CustomerModel customer;
  final List<CustomerPurchaseHistoryDoc> purchaseHistory;
  final List<CustomerPurchaseHistoryDoc> returnsAndExchanges;
  final List<LoyaltyLedgerEntry> loyaltyLedger;
  final List<CustomerDueInvoice> outstandingDues;
  final Map<String, dynamic>? nextExpiry;

  const CustomerProfile({
    required this.customer,
    this.purchaseHistory = const [],
    this.returnsAndExchanges = const [],
    this.loyaltyLedger = const [],
    this.outstandingDues = const [],
    this.nextExpiry,
  });

  factory CustomerProfile.fromJson(Map<String, dynamic> json) {
    final cMap = json['customer'] is Map<String, dynamic> ? json['customer'] as Map<String, dynamic> : json;
    final cust = CustomerModel.fromJson(cMap);

    List<CustomerPurchaseHistoryDoc> pHistory = [];
    if (cMap['purchase_history'] is List) {
      pHistory = (cMap['purchase_history'] as List)
          .whereType<Map<String, dynamic>>()
          .map((i) => CustomerPurchaseHistoryDoc.fromJson(i))
          .toList();
    }

    List<CustomerPurchaseHistoryDoc> rExchanges = [];
    if (cMap['returns_and_exchanges'] is List) {
      rExchanges = (cMap['returns_and_exchanges'] as List)
          .whereType<Map<String, dynamic>>()
          .map((i) => CustomerPurchaseHistoryDoc.fromJson(i))
          .toList();
    }

    List<LoyaltyLedgerEntry> lLedger = [];
    if (cMap['loyalty_ledger'] is List) {
      lLedger = (cMap['loyalty_ledger'] as List)
          .whereType<Map<String, dynamic>>()
          .map((i) => LoyaltyLedgerEntry.fromJson(i))
          .toList();
    }

    List<CustomerDueInvoice> dues = [];
    if (cMap['outstanding_dues'] is List) {
      dues = (cMap['outstanding_dues'] as List)
          .whereType<Map<String, dynamic>>()
          .map((i) => CustomerDueInvoice.fromJson(i))
          .toList();
    }

    return CustomerProfile(
      customer: cust,
      purchaseHistory: pHistory,
      returnsAndExchanges: rExchanges,
      loyaltyLedger: lLedger,
      outstandingDues: dues,
      nextExpiry: cMap['next_expiry'] is Map<String, dynamic> ? cMap['next_expiry'] as Map<String, dynamic> : null,
    );
  }
}

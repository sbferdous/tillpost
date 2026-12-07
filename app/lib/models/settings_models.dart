class ShopInfoModel {
  final String shopName;
  final String company;
  final String addressLine1;
  final String addressLine2;
  final String city;
  final String country;
  final String fullAddress;
  final String phone;
  final String email;
  final String website;
  final String taxId;
  final String returnPolicy;

  const ShopInfoModel({
    required this.shopName,
    this.company = '',
    this.addressLine1 = '',
    this.addressLine2 = '',
    this.city = '',
    this.country = 'Bangladesh',
    this.fullAddress = '',
    this.phone = '',
    this.email = '',
    this.website = '',
    this.taxId = '',
    this.returnPolicy = '',
  });

  factory ShopInfoModel.fromJson(Map<String, dynamic> json) {
    return ShopInfoModel(
      shopName: json['shop_name']?.toString() ?? 'My Shop',
      company: json['company']?.toString() ?? '',
      addressLine1: json['address_line1']?.toString() ?? '',
      addressLine2: json['address_line2']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      country: json['country']?.toString() ?? 'Bangladesh',
      fullAddress: json['full_address']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      website: json['website']?.toString() ?? '',
      taxId: json['tax_id']?.toString() ?? '',
      returnPolicy: json['return_policy']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'shop_name': shopName,
      'company': company,
      'address_line1': addressLine1,
      'address_line2': addressLine2,
      'city': city,
      'country': country,
      'full_address': fullAddress,
      'phone': phone,
      'email': email,
      'website': website,
      'tax_id': taxId,
      'return_policy': returnPolicy,
    };
  }
}

class WarehouseOptionModel {
  final String name;
  final String warehouseName;
  final String company;

  const WarehouseOptionModel({
    required this.name,
    required this.warehouseName,
    this.company = '',
  });

  factory WarehouseOptionModel.fromJson(Map<String, dynamic> json) {
    return WarehouseOptionModel(
      name: json['name']?.toString() ?? '',
      warehouseName: json['warehouse_name']?.toString() ?? json['name']?.toString() ?? '',
      company: json['company']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    'warehouse_name': warehouseName,
    'company': company,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WarehouseOptionModel &&
          runtimeType == other.runtimeType &&
          name == other.name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => warehouseName;
}

class SidebarSettingsModel {
  static const List<String> defaultOrder = [
    'home',
    'sales',
    'purchasing',
    'products',
    'customers',
    'money',
    'reports',
    'settings',
  ];

  final bool home;
  final bool sales;
  final bool products;
  final bool purchasing;
  final bool customers;
  final bool reports;
  final bool money;
  final List<String> moduleOrder;

  const SidebarSettingsModel({
    this.home = true,
    this.sales = true,
    this.products = true,
    this.purchasing = true,
    this.customers = true,
    this.reports = true,
    this.money = true,
    this.moduleOrder = defaultOrder,
  });

  factory SidebarSettingsModel.fromJson(Map<String, dynamic> json) {
    List<String> order = defaultOrder;
    if (json['module_order'] is List) {
      final list = (json['module_order'] as List)
          .map((e) => e.toString().toLowerCase().trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (list.isNotEmpty) {
        order = list;
      }
    }
    return SidebarSettingsModel(
      home: json['home'] != false,
      sales: json['sales'] != false,
      products: json['products'] != false,
      purchasing: json['purchasing'] != false,
      customers: json['customers'] != false,
      reports: json['reports'] != false,
      money: json['money'] != false,
      moduleOrder: order,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'home': home,
      'sales': sales,
      'products': products,
      'purchasing': purchasing,
      'customers': customers,
      'reports': reports,
      'money': money,
      'module_order': moduleOrder,
    };
  }

  SidebarSettingsModel copyWith({
    bool? home,
    bool? sales,
    bool? products,
    bool? purchasing,
    bool? customers,
    bool? reports,
    bool? money,
    List<String>? moduleOrder,
  }) {
    return SidebarSettingsModel(
      home: home ?? this.home,
      sales: sales ?? this.sales,
      products: products ?? this.products,
      purchasing: purchasing ?? this.purchasing,
      customers: customers ?? this.customers,
      reports: reports ?? this.reports,
      money: money ?? this.money,
      moduleOrder: moduleOrder ?? this.moduleOrder,
    );
  }
}

class DiscountSettingsModel {
  final bool allowPercentageDiscount;
  final bool allowFixedDiscount;
  final List<double> presetPercentages;
  final double maxFlatDiscount;
  final double maxPercentageDiscount;
  final double managerApprovalPctThreshold;
  final double managerApprovalAmountThreshold;

  const DiscountSettingsModel({
    this.allowPercentageDiscount = true,
    this.allowFixedDiscount = true,
    this.presetPercentages = const [5, 10, 15, 20],
    this.maxFlatDiscount = 500.0,
    this.maxPercentageDiscount = 25.0,
    this.managerApprovalPctThreshold = 15.0,
    this.managerApprovalAmountThreshold = 300.0,
  });

  factory DiscountSettingsModel.fromJson(Map<String, dynamic> json) {
    final rawPresets = json['preset_percentages'];
    List<double> presets = [5, 10, 15, 20];
    if (rawPresets is List) {
      presets = rawPresets
          .map((e) => double.tryParse(e.toString()) ?? 0.0)
          .where((v) => v > 0)
          .toList();
    }
    return DiscountSettingsModel(
      allowPercentageDiscount: json['allow_percentage_discount'] != false,
      allowFixedDiscount: json['allow_fixed_discount'] != false,
      presetPercentages: presets.isNotEmpty ? presets : const [5, 10, 15, 20],
      maxFlatDiscount: (json['max_flat_discount'] as num?)?.toDouble() ?? 500.0,
      maxPercentageDiscount: (json['max_percentage_discount'] as num?)?.toDouble() ?? 25.0,
      managerApprovalPctThreshold: (json['manager_approval_pct_threshold'] as num?)?.toDouble() ?? 15.0,
      managerApprovalAmountThreshold: (json['manager_approval_amount_threshold'] as num?)?.toDouble() ?? 300.0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'allow_percentage_discount': allowPercentageDiscount,
      'allow_fixed_discount': allowFixedDiscount,
      'preset_percentages': presetPercentages,
      'max_flat_discount': maxFlatDiscount,
      'max_percentage_discount': maxPercentageDiscount,
      'manager_approval_pct_threshold': managerApprovalPctThreshold,
      'manager_approval_amount_threshold': managerApprovalAmountThreshold,
    };
  }

  DiscountSettingsModel copyWith({
    bool? allowPercentageDiscount,
    bool? allowFixedDiscount,
    List<double>? presetPercentages,
    double? maxFlatDiscount,
    double? maxPercentageDiscount,
    double? managerApprovalPctThreshold,
    double? managerApprovalAmountThreshold,
  }) {
    return DiscountSettingsModel(
      allowPercentageDiscount: allowPercentageDiscount ?? this.allowPercentageDiscount,
      allowFixedDiscount: allowFixedDiscount ?? this.allowFixedDiscount,
      presetPercentages: presetPercentages ?? this.presetPercentages,
      maxFlatDiscount: maxFlatDiscount ?? this.maxFlatDiscount,
      maxPercentageDiscount: maxPercentageDiscount ?? this.maxPercentageDiscount,
      managerApprovalPctThreshold: managerApprovalPctThreshold ?? this.managerApprovalPctThreshold,
      managerApprovalAmountThreshold: managerApprovalAmountThreshold ?? this.managerApprovalAmountThreshold,
    );
  }
}

class CategoryModel {
  final String name;
  final String label;
  final String parent;
  final bool isGroup;
  final int productCount;

  const CategoryModel({
    required this.name,
    required this.label,
    required this.parent,
    this.isGroup = false,
    this.productCount = 0,
  });

  factory CategoryModel.fromJson(Map<String, dynamic> json) {
    return CategoryModel(
      name: json['name']?.toString() ?? '',
      label: json['label']?.toString() ?? json['name']?.toString() ?? '',
      parent: json['parent']?.toString() ?? 'All Item Groups',
      isGroup: json['is_group'] == true,
      productCount: int.tryParse(json['product_count']?.toString() ?? '0') ?? 0,
    );
  }
}

class CashReconciliationModel {
  final String date;
  final String cashAccount;
  final double openingCash;
  final double cashReceived;
  final double cashPayouts;
  final double cashRemoved;
  final double expectedCash;
  final double? countedCash;
  final double difference;
  final String status;

  const CashReconciliationModel({
    required this.date,
    required this.cashAccount,
    required this.openingCash,
    required this.cashReceived,
    required this.cashPayouts,
    required this.cashRemoved,
    required this.expectedCash,
    this.countedCash,
    required this.difference,
    required this.status,
  });

  factory CashReconciliationModel.fromJson(Map<String, dynamic> json) {
    return CashReconciliationModel(
      date: json['date']?.toString() ?? '',
      cashAccount: json['cash_account']?.toString() ?? '',
      openingCash: (json['opening_cash'] as num?)?.toDouble() ?? 0.0,
      cashReceived: (json['cash_received'] as num?)?.toDouble() ?? 0.0,
      cashPayouts: (json['cash_payouts'] as num?)?.toDouble() ?? 0.0,
      cashRemoved: (json['cash_removed'] as num?)?.toDouble() ?? 0.0,
      expectedCash: (json['expected_cash'] as num?)?.toDouble() ?? 0.0,
      countedCash: (json['counted_cash'] as num?)?.toDouble(),
      difference: (json['difference'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Balanced',
    );
  }
}

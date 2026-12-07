class SupplierModel {
  final String id;
  final String name;
  final String businessName;
  final String group;
  final String supplierType;
  final String country;
  final String contactPerson;
  final String mobileNo;
  final String phone;
  final String whatsappNo;
  final String emailId;
  final String address;
  final String area;
  final String city;
  final String district;
  final String postalCode;
  final String paymentTerms;
  final String notes;
  final bool isDisabled;
  final double totalPurchased;
  final double outstandingAmount;
  final int invoiceCount;

  const SupplierModel({
    required this.id,
    required this.name,
    this.businessName = '',
    required this.group,
    this.supplierType = 'Company',
    this.country = 'Bangladesh',
    this.contactPerson = '',
    this.mobileNo = '',
    this.phone = '',
    this.whatsappNo = '',
    this.emailId = '',
    this.address = '',
    this.area = '',
    this.city = '',
    this.district = '',
    this.postalCode = '',
    this.paymentTerms = '',
    this.notes = '',
    this.isDisabled = false,
    this.totalPurchased = 0.0,
    this.outstandingAmount = 0.0,
    this.invoiceCount = 0,
  });

  factory SupplierModel.fromJson(Map<String, dynamic> json) {
    final sName = json['name']?.toString() ?? json['supplier_name']?.toString() ?? '';
    return SupplierModel(
      id: json['id']?.toString() ?? sName,
      name: sName,
      businessName: json['business_name']?.toString() ?? sName,
      group: json['group']?.toString() ?? json['supplier_group']?.toString() ?? 'Local',
      supplierType: json['supplier_type']?.toString() ?? 'Company',
      country: json['country']?.toString() ?? 'Bangladesh',
      contactPerson: json['contact_person']?.toString() ?? '',
      mobileNo: json['mobile_no']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      whatsappNo: json['whatsapp_no']?.toString() ?? json['mobile_no']?.toString() ?? '',
      emailId: json['email_id']?.toString() ?? '',
      address: json['address']?.toString() ?? json['primary_address']?.toString() ?? '',
      area: json['area']?.toString() ?? '',
      city: json['city']?.toString() ?? '',
      district: json['district']?.toString() ?? '',
      postalCode: json['postal_code']?.toString() ?? '',
      paymentTerms: json['payment_terms']?.toString() ?? '',
      notes: json['notes']?.toString() ?? '',
      isDisabled: json['is_disabled'] == true || json['disabled'] == 1,
      totalPurchased: (json['total_purchased'] as num?)?.toDouble() ?? 0.0,
      outstandingAmount: (json['outstanding_amount'] as num?)?.toDouble() ?? 0.0,
      invoiceCount: (json['invoice_count'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'supplier_name': name,
      'business_name': businessName,
      'supplier_group': group,
      'supplier_type': supplierType,
      'country': country,
      'contact_person': contactPerson,
      'mobile_no': mobileNo,
      'phone': phone,
      'whatsapp_no': whatsappNo,
      'email_id': emailId,
      'address': address,
      'area': area,
      'city': city,
      'district': district,
      'postal_code': postalCode,
      'payment_terms': paymentTerms,
      'notes': notes,
      'is_disabled': isDisabled,
    };
  }
}

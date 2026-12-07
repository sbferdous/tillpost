class CashierModel {
  final String id;
  final String name;
  final String status;
  final String designation;
  final String cellNumber;
  final String personalEmail;
  final String userId;
  final Map<String, bool> permissions;
  final bool hasCustomPin;

  const CashierModel({
    required this.id,
    required this.name,
    this.status = 'Active',
    this.designation = 'Cashier',
    this.cellNumber = '',
    this.personalEmail = '',
    this.userId = '',
    this.permissions = const {},
    this.hasCustomPin = false,
  });

  bool get isActive => status.toLowerCase() == 'active';

  bool hasPermission(String permName) {
    if (designation.toLowerCase() == 'manager') return true;
    if (permissions.containsKey(permName)) {
      return permissions[permName] == true;
    }
    // Default least-privilege permissions for cashier if not explicitly restricted:
    if (['pos_access', 'apply_discounts', 'dues_collection'].contains(permName)) {
      return true;
    }
    return false;
  }

  factory CashierModel.fromJson(Map<String, dynamic> json) {
    final rawPerms = json['permissions'];
    final Map<String, bool> parsedPerms = {};
    if (rawPerms is Map) {
      rawPerms.forEach((k, v) {
        parsedPerms[k.toString()] = v == true || v == 1 || v.toString() == '1';
      });
    }

    final rawId = (json['id'] != null && json['id'].toString().isNotEmpty)
        ? json['id'].toString()
        : (json['name']?.toString() ?? '');
    final rawName = json['employee_name']?.toString() ??
        json['first_name']?.toString() ??
        (json['id'] != null && json['name'] != null ? json['name'].toString() : null) ??
        rawId;

    return CashierModel(
      id: rawId,
      name: rawName,
      status: json['status']?.toString() ?? 'Active',
      designation: json['designation']?.toString() ?? 'Cashier',
      cellNumber: json['cell_number']?.toString() ?? '',
      personalEmail: json['personal_email']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      permissions: parsedPerms,
      hasCustomPin: json['has_custom_pin'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'status': status,
        'designation': designation,
        'cell_number': cellNumber,
        'personal_email': personalEmail,
        'user_id': userId,
        'permissions': permissions,
        'has_custom_pin': hasCustomPin,
      };

  CashierModel copyWith({
    String? id,
    String? name,
    String? status,
    String? designation,
    String? cellNumber,
    String? personalEmail,
    String? userId,
    Map<String, bool>? permissions,
    bool? hasCustomPin,
  }) {
    return CashierModel(
      id: id ?? this.id,
      name: name ?? this.name,
      status: status ?? this.status,
      designation: designation ?? this.designation,
      cellNumber: cellNumber ?? this.cellNumber,
      personalEmail: personalEmail ?? this.personalEmail,
      userId: userId ?? this.userId,
      permissions: permissions ?? this.permissions,
      hasCustomPin: hasCustomPin ?? this.hasCustomPin,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CashierModel &&
          runtimeType == other.runtimeType &&
          id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => name;
}

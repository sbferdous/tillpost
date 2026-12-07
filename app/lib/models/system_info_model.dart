import 'settings_models.dart';

class SystemConfigModel {
  final String terminalId;
  final String counterName;
  final String receiptWidth;
  final String registerStatus;
  final String company;
  final String warehouse;
  final String priceList;
  final String cashAccount;
  final String incomeAccount;
  final String currency;
  final String defaultCustomer;
  final int activeCashiers;
  final int activeProducts;
  final int registeredCustomers;
  final int completedSales;
  final String frappeVersion;
  final String erpnextVersion;
  final String databaseStatus;
  final List<WarehouseOptionModel> availableWarehouses;

  const SystemConfigModel({
    required this.terminalId,
    required this.counterName,
    this.receiptWidth = '58mm',
    required this.registerStatus,
    required this.company,
    required this.warehouse,
    required this.priceList,
    required this.cashAccount,
    required this.incomeAccount,
    required this.currency,
    required this.defaultCustomer,
    required this.activeCashiers,
    required this.activeProducts,
    required this.registeredCustomers,
    required this.completedSales,
    required this.frappeVersion,
    required this.erpnextVersion,
    required this.databaseStatus,
    this.availableWarehouses = const [],
  });

  factory SystemConfigModel.fromJson(Map<String, dynamic> json) {
    final terminal = json['terminal'] as Map<String, dynamic>? ?? {};
    final outlet = json['outlet'] as Map<String, dynamic>? ?? {};
    final metrics = json['metrics'] as Map<String, dynamic>? ?? {};
    final system = json['system'] as Map<String, dynamic>? ?? {};

    final rawWarehouses = json['available_warehouses'] as List<dynamic>? ?? [];
    final warehouses = rawWarehouses.map((w) {
      if (w is Map<String, dynamic>) {
        return WarehouseOptionModel.fromJson(w);
      }
      return WarehouseOptionModel(name: w.toString(), warehouseName: w.toString());
    }).toList();

    return SystemConfigModel(
      terminalId: terminal['terminal_id']?.toString() ?? 'POS-TER-01',
      counterName: terminal['counter_name']?.toString() ?? 'Counter 01',
      receiptWidth: terminal['receipt_width']?.toString() ?? '58mm',
      registerStatus: terminal['register_status']?.toString() ?? 'OPEN',
      company: outlet['company']?.toString() ?? 'Demo Shop',
      warehouse: outlet['warehouse']?.toString() ?? 'Stores - DS',
      priceList: outlet['price_list']?.toString() ?? 'Standard Selling',
      cashAccount: outlet['cash_account']?.toString() ?? 'Cash - DS',
      incomeAccount: outlet['income_account']?.toString() ?? 'Sales - DS',
      currency: outlet['currency']?.toString() ?? 'BDT',
      defaultCustomer: outlet['default_customer']?.toString() ?? 'Walk-in Customer',
      activeCashiers: (metrics['active_cashiers'] as num?)?.toInt() ?? 1,
      activeProducts: (metrics['active_products'] as num?)?.toInt() ?? 0,
      registeredCustomers: (metrics['registered_customers'] as num?)?.toInt() ?? 0,
      completedSales: (metrics['completed_sales'] as num?)?.toInt() ?? 0,
      frappeVersion: system['frappe_version']?.toString() ?? 'v16.x',
      erpnextVersion: system['erpnext_version']?.toString() ?? 'v16.x',
      databaseStatus: '${system['database'] ?? 'MariaDB 11.8'} - ${system['status'] ?? 'Connected'}',
      availableWarehouses: warehouses,
    );
  }
}

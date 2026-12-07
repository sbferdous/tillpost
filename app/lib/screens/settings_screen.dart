import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import '../models/customer_model.dart';
import '../models/settings_models.dart';
import '../models/system_info_model.dart';
import '../services/lan_scanner_server.dart';
import '../services/thermal_printer.dart';
import '../services/localization_service.dart';
import '../services/pairing.dart';
import '../services/pos_api_service.dart';
import '../widgets/device_list.dart';
import '../widgets/business_term_tooltip.dart';
import '../widgets/gateway_control_hub.dart';
import '../widgets/update_log.dart';
import 'login_screen.dart';
import 'settings_cashiers_screen.dart';
import '../widgets/error_bubble.dart';

class SettingsScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;
  final void Function(SidebarSettingsModel)? onSidebarSettingsChanged;

  /// Test hooks for the System Diagnostics control hub (default: process env + real HTTP).
  final Map<String, String>? hubEnvironment;
  final http.Client? hubClient;

  const SettingsScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.onSidebarSettingsChanged,
    this.hubEnvironment,
    this.hubClient,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final LocalizationService _loc = LocalizationService();

  // Terminal config state
  SystemConfigModel? _config;
  bool _isLoadingConfig = false;
  bool _isSavingTerminal = false;
  String? _configError;
  final _terminalIdCtrl = TextEditingController(text: 'POS-TER-01');
  final _counterNameCtrl = TextEditingController(text: 'Counter 01');
  String? _selectedWarehouse;
  String _receiptWidth = '58mm';
  List<WarehouseOptionModel> _availableWarehouses = [];

  // Shop Info state
  bool _isLoadingShopInfo = false;
  bool _isSavingShopInfo = false;
  final _shopNameCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _websiteCtrl = TextEditingController();
  final _taxIdCtrl = TextEditingController();
  final _returnPolicyCtrl = TextEditingController();

  // Sidebar Settings state
  SidebarSettingsModel _sidebarSettings = const SidebarSettingsModel();
  bool _isLoadingSidebar = false;
  bool _isSavingSidebar = false;

  // Discount Settings state
  DiscountSettingsModel _discountSettings = const DiscountSettingsModel();
  bool _isLoadingDiscount = false;
  bool _isSavingDiscount = false;
  final _preset1Ctrl = TextEditingController(text: '5');
  final _preset2Ctrl = TextEditingController(text: '10');
  final _preset3Ctrl = TextEditingController(text: '15');
  final _preset4Ctrl = TextEditingController(text: '20');
  final _maxFlatDiscountCtrl = TextEditingController(text: '500');
  final _maxPctDiscountCtrl = TextEditingController(text: '25');
  final _mgrApprovalPctCtrl = TextEditingController(text: '15');
  final _mgrApprovalAmountCtrl = TextEditingController(text: '300');

  // Security & Access state
  final _currNormalCtrl = TextEditingController();
  final _newNormalCtrl = TextEditingController();
  final _confirmNormalCtrl = TextEditingController();
  bool _isUpdatingNormal = false;

  final _currMasterCtrl = TextEditingController();
  final _newMasterCtrl = TextEditingController();
  final _confirmMasterCtrl = TextEditingController();
  bool _isUpdatingMaster = false;

  bool _isPurgingDemo = false;

  // Financial Controls state
  bool _isLoadingFinance = false;
  bool _isSavingFinance = false;
  final _selfApprovalCapCtrl = TextEditingController(text: '500');
  final _managerApprovalLimitCtrl = TextEditingController(text: '5000');
  final _receiptThresholdCtrl = TextEditingController(text: '200');
  final _mandatoryCategoriesCtrl = TextEditingController(text: 'Rent, Salary, Fixtures');

  // Customer Loyalty state
  bool _isLoadingLoyalty = false;
  bool _isSavingLoyalty = false;
  final _earnRatioCtrl = TextEditingController(text: '100');
  final _redemptionRateCtrl = TextEditingController(text: '1.0');
  final _minRedemptionPointsCtrl = TextEditingController(text: '50');
  final _pointsExpiryDaysCtrl = TextEditingController(text: '365');


  // AI & Intelligence state
  bool _isLoadingAi = false;
  bool _isSavingAi = false;
  String _aiProvider = 'FreeLLMAPI';
  static const _aiProviders = ['disabled', 'FreeLLMAPI', 'Groq', 'OpenAI', 'LocalOllama'];
  final _aiEndpointCtrl = TextEditingController(text: 'https://free.llmapi.net/v1');
  final _aiModelCtrl = TextEditingController(text: 'gemini-2.5-flash');
  final _aiDailyBudgetCtrl = TextEditingController(text: '500');
  bool _aiAnonymizeData = true;

  // 58 mm receipt/sticker printer on this computer
  List<(String, String)> _printers = [];
  String _printerTarget = ThermalPrinter.supported ? ThermalPrinter.target : '';
  String? _printerMsg;

  Future<void> _findPrinters() async {
    final found = await ThermalPrinter.find();
    if (mounted) setState(() => (_printers = found, _printerMsg = found.isEmpty ? 'No printer found. Plug in the USB cable, or pair it in the system Bluetooth settings.' : null));
  }

  Widget _buildPrinterCard() => _buildSectionCard(
        title: _loc.isBangla ? 'স্টিকার প্রিন্টার (MP-58T)' : 'Sticker printer (MP-58T)',
        icon: Icons.local_printshop_outlined,
        children: [
          Row(children: [
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                dropdownColor: const Color(0xFF1F1F23),
                value: _printerTarget.isEmpty ? null : _printerTarget,
                hint: const Text('Choose the printer', style: TextStyle(color: Color(0xFFA1A1AA))),
                items: [
                  for (final (v, label) in {..._printers, if (_printerTarget.isNotEmpty && !_printers.any((p) => p.$1 == _printerTarget)) (_printerTarget, _printerTarget)})
                    DropdownMenuItem(value: v, child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13))),
                ],
                onChanged: (v) => setState(() => ThermalPrinter.target = _printerTarget = v ?? ''),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton(onPressed: _findPrinters, child: const Text('Find printers')),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: _printerTarget.isEmpty
                  ? null
                  : () async {
                      final err = await ThermalPrinter.print(widget.apiService.thermalBytes('test_bytes', {'size': '38x25'}));
                      if (mounted) setState(() => _printerMsg = err ?? 'Test sticker sent (38×25).');
                    },
              child: const Text('Test sticker'),
            ),
          ]),
          const SizedBox(height: 8),
          Text(
            _printerMsg ?? 'USB cable, or Bluetooth (pair the MP-58T in the system settings first). The printer must be in Label mode: off, hold Power + Feed until it prints, press Power twice. New roll: hold Feed 5 s so it learns the gap.',
            style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
          ),
        ],
      );

  // Network / LAN Scanner state
  String _lanScannerAddress = 'http://127.0.0.1:8088';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 7, vsync: this);
    _loadAllSettings();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _terminalIdCtrl.dispose();
    _counterNameCtrl.dispose();
    _shopNameCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _websiteCtrl.dispose();
    _taxIdCtrl.dispose();
    _returnPolicyCtrl.dispose();
    _preset1Ctrl.dispose();
    _preset2Ctrl.dispose();
    _preset3Ctrl.dispose();
    _preset4Ctrl.dispose();
    _maxFlatDiscountCtrl.dispose();
    _maxPctDiscountCtrl.dispose();
    _mgrApprovalPctCtrl.dispose();
    _mgrApprovalAmountCtrl.dispose();
    _currNormalCtrl.dispose();
    _newNormalCtrl.dispose();
    _confirmNormalCtrl.dispose();
    _currMasterCtrl.dispose();
    _newMasterCtrl.dispose();
    _confirmMasterCtrl.dispose();
    _selfApprovalCapCtrl.dispose();
    _managerApprovalLimitCtrl.dispose();
    _receiptThresholdCtrl.dispose();
    _mandatoryCategoriesCtrl.dispose();
    _earnRatioCtrl.dispose();
    _redemptionRateCtrl.dispose();
    _minRedemptionPointsCtrl.dispose();
    _pointsExpiryDaysCtrl.dispose();
    _aiEndpointCtrl.dispose();
    _aiModelCtrl.dispose();
    _aiDailyBudgetCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllSettings() async {
    _loadConfig();
    _loadShopInfo();
    _loadSidebarSettings();
    _loadDiscountSettings();
    _loadFinanceSettings();
    _loadLoyaltySettings();
    _loadAiSettings();
    _loadLanScannerStatus();
  }

  Future<void> _loadLanScannerStatus() async {
    try {
      final addr = LanScannerServer.instance.serverAddress.value;
      if (addr != null && addr.isNotEmpty) {
        setState(() => _lanScannerAddress = addr);
      }
    } catch (_) {}
  }

  Future<void> _loadConfig() async {
    setState(() {
      _isLoadingConfig = true;
      _configError = null;
    });

    try {
      final cfg = await widget.apiService.getTerminalConfig();
      if (mounted) {
        setState(() {
          _config = cfg;
          _terminalIdCtrl.text = cfg.terminalId;
          _counterNameCtrl.text = cfg.counterName;
          _selectedWarehouse = cfg.warehouse;
          _receiptWidth = cfg.receiptWidth;
          _availableWarehouses = cfg.availableWarehouses;
          _isLoadingConfig = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _configError = e.toString().replaceAll('Exception: ', '');
          _isLoadingConfig = false;
        });
      }
    }
  }

  Future<void> _saveTerminalSettings() async {
    setState(() => _isSavingTerminal = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      await widget.apiService.saveTerminalConfig(
        terminalId: _terminalIdCtrl.text.trim(),
        counterName: _counterNameCtrl.text.trim(),
        warehouse: _selectedWarehouse ?? _config?.warehouse ?? '',
        receiptWidth: _receiptWidth,
      );
      if (mounted) {
        setState(() => _isSavingTerminal = false);
        scaffold.showSnackBar(
          const SnackBar(content: Text('Terminal & counter settings saved successfully.')),
        );
        await _loadConfig();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingTerminal = false);
        scaffold.showSnackBar(
          SnackBar(content: Text('Failed to save terminal settings: $e'), backgroundColor: const Color(0xFFF43F5E)),
        );
      }
    }
  }

  Future<void> _loadShopInfo() async {
    setState(() => _isLoadingShopInfo = true);
    try {
      final info = await widget.apiService.getShopInfo();
      if (mounted) {
        setState(() {
          _shopNameCtrl.text = info.shopName;
          _addressCtrl.text = info.fullAddress;
          _phoneCtrl.text = info.phone;
          _websiteCtrl.text = info.website;
          _taxIdCtrl.text = info.taxId;
          _returnPolicyCtrl.text = info.returnPolicy.isEmpty ? '7-day replacement for unused items with tag' : info.returnPolicy;
          _isLoadingShopInfo = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingShopInfo = false);
    }
  }

  Future<void> _saveShopInfo() async {
    setState(() => _isSavingShopInfo = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      await widget.apiService.updateShopInfo({
        'shop_name': _shopNameCtrl.text.trim(),
        'full_address': _addressCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'website': _websiteCtrl.text.trim(),
        'tax_id': _taxIdCtrl.text.trim(),
        'return_policy': _returnPolicyCtrl.text.trim(),
      });
      if (mounted) {
        setState(() => _isSavingShopInfo = false);
        scaffold.showSnackBar(
          const SnackBar(content: Text('Shop profile updated successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingShopInfo = false);
        scaffold.showSnackBar(
          SnackBar(content: Text('Failed to save shop info: $e'), backgroundColor: const Color(0xFFF43F5E)),
        );
      }
    }
  }

  Future<void> _loadSidebarSettings() async {
    setState(() => _isLoadingSidebar = true);
    try {
      final settings = await widget.apiService.getSidebarSettings();
      if (mounted) {
        setState(() {
          _sidebarSettings = settings;
          _isLoadingSidebar = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingSidebar = false);
    }
  }

  Future<void> _saveSidebarSettings() async {
    setState(() => _isSavingSidebar = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      final updated = await widget.apiService.updateSidebarSettings(_sidebarSettings.toJson());
      if (mounted) {
        setState(() {
          _sidebarSettings = updated;
          _isSavingSidebar = false;
        });
        widget.onSidebarSettingsChanged?.call(updated);
        scaffold.showSnackBar(
          const SnackBar(content: Text('Sidebar navigation visibility updated.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingSidebar = false);
        scaffold.showSnackBar(
          SnackBar(content: Text('Failed to update sidebar settings: $e'), backgroundColor: const Color(0xFFF43F5E)),
        );
      }
    }
  }

  Future<void> _resetSidebarSettings() async {
    setState(() => _isSavingSidebar = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      final updated = await widget.apiService.resetSidebarSettings();
      if (mounted) {
        setState(() {
          _sidebarSettings = updated;
          _isSavingSidebar = false;
        });
        widget.onSidebarSettingsChanged?.call(updated);
        scaffold.showSnackBar(
          const SnackBar(content: Text('Navigation layout reset to defaults.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingSidebar = false);
        scaffold.showSnackBar(
          SnackBar(content: Text('Failed to reset sidebar settings: $e'), backgroundColor: const Color(0xFFF43F5E)),
        );
      }
    }
  }

  Future<void> _loadDiscountSettings() async {
    setState(() => _isLoadingDiscount = true);
    try {
      final settings = await widget.apiService.getDiscountSettings();
      if (mounted) {
        setState(() {
          _discountSettings = settings;
          _maxFlatDiscountCtrl.text = settings.maxFlatDiscount.toInt().toString();
          _maxPctDiscountCtrl.text = settings.maxPercentageDiscount.toInt().toString();
          _mgrApprovalPctCtrl.text = settings.managerApprovalPctThreshold.toInt().toString();
          _mgrApprovalAmountCtrl.text = settings.managerApprovalAmountThreshold.toInt().toString();
          if (settings.presetPercentages.isNotEmpty) {
            _preset1Ctrl.text = settings.presetPercentages[0].toInt().toString();
            if (settings.presetPercentages.length > 1) _preset2Ctrl.text = settings.presetPercentages[1].toInt().toString();
            if (settings.presetPercentages.length > 2) _preset3Ctrl.text = settings.presetPercentages[2].toInt().toString();
            if (settings.presetPercentages.length > 3) _preset4Ctrl.text = settings.presetPercentages[3].toInt().toString();
          }
          _isLoadingDiscount = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingDiscount = false);
    }
  }

  Future<void> _saveDiscountSettings() async {
    setState(() => _isSavingDiscount = true);
    final scaffold = ScaffoldMessenger.of(context);

    final p1 = double.tryParse(_preset1Ctrl.text.trim()) ?? 5.0;
    final p2 = double.tryParse(_preset2Ctrl.text.trim()) ?? 10.0;
    final p3 = double.tryParse(_preset3Ctrl.text.trim()) ?? 15.0;
    final p4 = double.tryParse(_preset4Ctrl.text.trim()) ?? 20.0;

    final maxFlat = double.tryParse(_maxFlatDiscountCtrl.text.trim()) ?? 500.0;
    final maxPct = double.tryParse(_maxPctDiscountCtrl.text.trim()) ?? 25.0;
    final mgrPct = double.tryParse(_mgrApprovalPctCtrl.text.trim()) ?? 15.0;
    final mgrAmt = double.tryParse(_mgrApprovalAmountCtrl.text.trim()) ?? 300.0;

    final updatedPayload = {
      'allow_percentage_discount': _discountSettings.allowPercentageDiscount,
      'allow_fixed_discount': _discountSettings.allowFixedDiscount,
      'preset_percentages': [p1, p2, p3, p4],
      'max_flat_discount': maxFlat,
      'max_percentage_discount': maxPct,
      'manager_approval_pct_threshold': mgrPct,
      'manager_approval_amount_threshold': mgrAmt,
    };

    try {
      final updated = await widget.apiService.updateDiscountSettings(updatedPayload);
      if (mounted) {
        setState(() {
          _discountSettings = updated;
          _isSavingDiscount = false;
        });
        scaffold.showSnackBar(
          const SnackBar(content: Text('POS discount policies updated successfully.')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingDiscount = false);
        scaffold.showSnackBar(
          SnackBar(content: Text('Failed to update discount settings: $e'), backgroundColor: const Color(0xFFF43F5E)),
        );
      }
    }
  }

  Future<void> _loadFinanceSettings() async {
    setState(() => _isLoadingFinance = true);
    try {
      final res = await widget.apiService.getExpensePolicy();
      if (mounted && res['policy'] != null) {
        final pol = res['policy'] as Map<String, dynamic>;
        setState(() {
          _selfApprovalCapCtrl.text = (pol['self_approval_limit'] ?? 500).toString();
          _managerApprovalLimitCtrl.text = (pol['manager_approval_limit'] ?? 5000).toString();
          _receiptThresholdCtrl.text = (pol['receipt_required_threshold'] ?? 200).toString();
          _isLoadingFinance = false;
        });
      } else {
        if (mounted) setState(() => _isLoadingFinance = false);
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingFinance = false);
    }
  }

  Future<void> _saveFinanceSettings() async {
    setState(() => _isSavingFinance = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      await widget.apiService.saveExpensePolicy({
        'self_approval_limit': double.tryParse(_selfApprovalCapCtrl.text.trim()) ?? 500.0,
        'manager_approval_limit': double.tryParse(_managerApprovalLimitCtrl.text.trim()) ?? 5000.0,
        'receipt_required_threshold': double.tryParse(_receiptThresholdCtrl.text.trim()) ?? 200.0,
      });
      if (mounted) {
        setState(() => _isSavingFinance = false);
        scaffold.showSnackBar(const SnackBar(content: Text('Financial expense policy updated.')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingFinance = false);
        scaffold.showSnackBar(SnackBar(content: Text('Failed: $e'), backgroundColor: const Color(0xFFF43F5E)));
      }
    }
  }

  Future<void> _loadLoyaltySettings() async {
    setState(() => _isLoadingLoyalty = true);
    try {
      final res = await widget.apiService.getCustomerSettings();
      if (mounted) {
        setState(() {
          _earnRatioCtrl.text = res.earnRateSpend.toString();
          _redemptionRateCtrl.text = res.redemptionConversionRate.toString();
          _minRedemptionPointsCtrl.text = res.minRedemptionPoints.toString();
          _pointsExpiryDaysCtrl.text = (res.expiryDurationMonths * 30).toString();
          _isLoadingLoyalty = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingLoyalty = false);
    }
  }

  Future<void> _saveLoyaltySettings() async {
    setState(() => _isSavingLoyalty = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      final days = int.tryParse(_pointsExpiryDaysCtrl.text.trim()) ?? 365;
      final updated = CustomerSettings(
        loyaltyEnabled: true,
        earnRateSpend: double.tryParse(_earnRatioCtrl.text.trim()) ?? 100.0,
        earnRatePoints: 1,
        redemptionConversionRate: double.tryParse(_redemptionRateCtrl.text.trim()) ?? 1.0,
        minRedemptionPoints: int.tryParse(_minRedemptionPointsCtrl.text.trim()) ?? 50,
        expiryDurationMonths: (days / 30).ceil(),
      );
      await widget.apiService.saveCustomerSettings(updated);
      if (mounted) {
        setState(() => _isSavingLoyalty = false);
        scaffold.showSnackBar(const SnackBar(content: Text('Customer loyalty policy updated.')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingLoyalty = false);
        scaffold.showSnackBar(SnackBar(content: Text('Failed: $e'), backgroundColor: const Color(0xFFF43F5E)));
      }
    }
  }

  Future<void> _loadAiSettings() async {
    setState(() => _isLoadingAi = true);
    try {
      final res = await widget.apiService.getAiStatus();
      if (mounted) {
        setState(() {
          // Unknown server values must not crash the dropdown; 'disabled' means AI is off.
          _aiProvider = res.provider.isEmpty ? 'FreeLLMAPI' : (_aiProviders.contains(res.provider) ? res.provider : 'disabled');
          _aiModelCtrl.text = res.model.isEmpty ? 'gemini-2.5-flash' : res.model;
          _aiDailyBudgetCtrl.text = res.monthlyBudget.toString();
          _aiAnonymizeData = res.anonymizeData;
          _isLoadingAi = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingAi = false);
    }
  }

  Future<void> _saveAiSettings() async {
    setState(() => _isSavingAi = true);
    final scaffold = ScaffoldMessenger.of(context);
    try {
      await widget.apiService.saveAiSettings({
        'provider': _aiProvider,
        'endpoint': _aiEndpointCtrl.text.trim(),
        'model': _aiModelCtrl.text.trim(),
        'anonymize_data': _aiAnonymizeData,
      });
      if (mounted) {
        setState(() => _isSavingAi = false);
        scaffold.showSnackBar(const SnackBar(content: Text('AI Intelligence settings saved.')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingAi = false);
        scaffold.showSnackBar(SnackBar(content: Text('Failed: $e'), backgroundColor: const Color(0xFFF43F5E)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          Container(
            color: const Color(0xFF141417),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelPadding: const EdgeInsets.symmetric(horizontal: 12),
              labelColor: const Color(0xFFE11D48),
              unselectedLabelColor: const Color(0xFFA1A1AA),
              indicatorColor: const Color(0xFFE11D48),
              tabs: [
                Tab(icon: const Icon(Icons.storefront, size: 16), text: _loc.isBangla ? 'দোকানের পরিচিতি' : 'About Shop'),
                Tab(icon: const Icon(Icons.badge, size: 16), text: _loc.isBangla ? 'ক্যাশিয়ার ও স্টাফ' : 'Cashiers & Staff'),
                Tab(icon: const Icon(Icons.shield, size: 16), text: _loc.isBangla ? 'নিরাপত্তা ও এক্সেস' : 'Security & Access'),
                Tab(
                  icon: const Icon(Icons.dashboard_customize, size: 16),
                  text: _loc.isBangla ? 'সাইডবার মডিউল' : 'Sidebar Modules',
                ),
                Tab(icon: const Icon(Icons.point_of_sale, size: 16), text: _loc.isBangla ? 'কাউন্টার ও আউটলেট' : 'POS & Outlets'),
                Tab(icon: const Icon(Icons.tune, size: 16), text: _loc.isBangla ? 'ব্যবসায়িক নিয়মাবলী' : 'Business Controls'),
                Tab(icon: const Icon(Icons.cloud_done, size: 16), text: _loc.isBangla ? 'সিস্টেম ডায়াগনস্টিকস' : 'System Diagnostics'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildAboutShopTab(),
                _buildCashiersAndStaffTab(),
                _buildSecuritySettingsTab(),
                _buildSidebarSettingsTab(),
                _buildTerminalOutletTab(),
                _buildBusinessControlsTab(),
                _buildSystemHealthTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF141417),
        border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                const Icon(Icons.settings, color: Color(0xFFE11D48), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _loc.isBangla ? 'টার্মিনাল ও সিস্টেম সেটিংস' : 'Terminal & System Settings',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      Text(
                        _loc.isBangla
                            ? 'দোকানের পরিচয়, ক্যাশিয়ার, পিওএস কাউন্টার, খরচ পলিসি ও ইআরপিনেক্সট ব্যাকএন্ড কনফিগারেশন'
                            : 'Configure store profile, staff, POS counter, financial controls, and ERPNext backend',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Row(
            children: [
              ActionChip(
                backgroundColor: const Color(0xFF1F1F23),
                side: const BorderSide(color: Color(0xFF3F3F46)),
                avatar: const Icon(Icons.language, size: 16, color: Color(0xFFE11D48)),
                label: Text(
                  _loc.isBangla ? 'বাংলা' : 'English',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                ),
                onPressed: () {
                  setState(() {
                    _loc.toggleLanguage();
                  });
                },
              ),
              const SizedBox(width: 12),
              if (widget.onReturnHome != null) ...[
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                  label: Text(_loc.isBangla ? 'পিওএসে ফিরুন [Home]' : 'Return to POS [Home]', style: const TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              IconButton(
                icon: const Icon(Icons.refresh, size: 20, color: Color(0xFFA1A1AA)),
                tooltip: _loc.isBangla ? 'রিফ্রেশ সেটিংস' : 'Refresh Settings',
                onPressed: _loadAllSettings,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 1: ABOUT SHOP PROFILE
  // ==========================================
  Widget _buildAboutShopTab() {
    if (_isLoadingShopInfo) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.storefront, color: Color(0xFFE11D48), size: 20),
                      const SizedBox(width: 10),
                      Text(
                        _loc.isBangla ? 'দোকান ও রশিদের পরিচিতি' : 'Shop & Receipt Identity',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ],
                  ),
                  ElevatedButton.icon(
                    onPressed: _isSavingShopInfo ? null : _saveShopInfo,
                    icon: _isSavingShopInfo
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.save, size: 16, color: Colors.white),
                    label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save Shop Profile', style: const TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'দোকানের নাম' : 'Shop Name', _shopNameCtrl, 'e.g. My Shop'),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'ফেরত নীতিমালা / স্লোগান' : 'Return Policy / Tagline', _returnPolicyCtrl, 'e.g. 7-day exchange with original tags intact'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'দোকানের ঠিকানা' : 'Physical Store Address', _addressCtrl, 'e.g. Demo Town Central Market, Demo Town, Bangladesh'),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'যোগাযোগের ফোন' : 'Contact Phone', _phoneCtrl, 'e.g. +880 1800-000000'),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              Row(
                children: [
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'অফিসিয়াল ওয়েবসাইট' : 'Official Website', _websiteCtrl, 'e.g. https://shop.example.com'),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildFormField(_loc.isBangla ? 'ট্যাক্স / ভ্যাট / বিন নম্বর' : 'Tax / VAT BIN Number', _taxIdCtrl, 'e.g. BIN-002847193-0101'),
                  ),
                ],
              ),
              const SizedBox(height: 20),

              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.receipt_long, color: Color(0xFF38BDF8), size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _loc.isBangla
                            ? 'এখানে কনফিগার করা তথ্য সরাসরি থার্মাল পিওএস রশিদে মুদ্রিত হবে এবং ক্যাশিয়ার স্ক্রিনের শীর্ষে প্রদর্শিত হবে।'
                            : 'Information configured here is printed directly on thermal POS receipts and displayed in the cashier header.',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 2: CASHIERS & STAFF
  // ==========================================
  Widget _buildCashiersAndStaffTab() {
    return SettingsCashiersScreen(
      apiService: widget.apiService,
      onReturnHome: widget.onReturnHome,
    );
  }

  // ==========================================
  // TAB 3: POS & OUTLETS
  // ==========================================
  Widget _buildTerminalOutletTab() {
    if (_isLoadingConfig || _isLoadingDiscount) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_configError != null) {
      return Center(child: Text(_configError!, style: const TextStyle(color: Color(0xFFF43F5E))));
    }

    final c = _config;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // 1. Active POS Terminal | 2. ERPNext Outlet Configuration
        _twoCol(_buildSectionCard(
          title: _loc.isBangla ? 'সক্রিয় পিওএস টার্মিনাল' : 'Active POS Terminal',
          icon: Icons.computer,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(
                  _loc.isBangla ? 'হার্ডওয়্যার স্টেশন ও কাউন্টার রাউটিং' : 'Hardware Station & Outlet Routing',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                )),
                ElevatedButton.icon(
                  onPressed: _isSavingTerminal ? null : _saveTerminalSettings,
                  icon: _isSavingTerminal
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save, size: 14, color: Colors.white),
                  label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save Terminal Settings', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'টার্মিনাল কোড' : 'Terminal Identifier', _terminalIdCtrl, 'e.g. POS-TER-01'),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'কাউন্টার / রেজিস্টার নাম' : 'Counter / Register Name', _counterNameCtrl, 'Counter 01'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_loc.isBangla ? 'ডিফল্ট সক্রিয় গুদাম (Warehouse)' : 'Default Active Warehouse', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: _availableWarehouses.any((w) => w.name == _selectedWarehouse)
                            ? _selectedWarehouse
                            : (_availableWarehouses.isNotEmpty ? _availableWarehouses.first.name : null),
                        dropdownColor: const Color(0xFF1F1F23),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: const Color(0xFF1F1F23),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                        ),
                        items: _availableWarehouses.isNotEmpty
                            ? _availableWarehouses.map((w) {
                                return DropdownMenuItem<String>(
                                  value: w.name,
                                  child: Text('${w.warehouseName} (${w.name})'),
                                );
                              }).toList()
                            : [
                                DropdownMenuItem<String>(
                                  value: _selectedWarehouse ?? c?.warehouse ?? 'Stores - DS',
                                  child: Text(_selectedWarehouse ?? c?.warehouse ?? 'Stores - DS'),
                                ),
                              ],
                        onChanged: (val) {
                          if (val != null) setState(() => _selectedWarehouse = val);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_loc.isBangla ? 'থার্মাল রশিদের প্রস্থ' : 'Thermal Receipt Width', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                      const SizedBox(height: 6),
                      DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: ['58mm', '80mm'].contains(_receiptWidth) ? _receiptWidth : '58mm',
                        dropdownColor: const Color(0xFF1F1F23),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          filled: true,
                          fillColor: const Color(0xFF1F1F23),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                        ),
                        items: [
                          DropdownMenuItem(value: '58mm', child: Text(_loc.isBangla ? '৫৮মিমি (সরু থার্মাল রোল)' : '58mm (Narrow Thermal Roll)')),
                          DropdownMenuItem(value: '80mm', child: Text(_loc.isBangla ? '৮০মিমি (স্ট্যান্ডার্ড পিওএস রোল)' : '80mm (Standard POS Roll)')),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _receiptWidth = val);
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _buildSettingRow(_loc.isBangla ? 'রেজিস্টার সেশনের অবস্থা' : 'Register Session Status', c?.registerStatus ?? 'OPEN'),
          ],
        ),
        _buildSectionCard(
          title: _loc.isBangla ? 'ইআরপিনেক্সট আউটলেট কনফিগারেশন' : 'ERPNext Outlet Configuration',
          icon: Icons.store,
          children: [
            _metricPills([
              (_loc.isBangla ? 'কোম্পানির নাম' : 'Company Name', c?.company ?? 'Demo Shop'),
              (_loc.isBangla ? 'ডিফল্ট গুদাম (Warehouse)' : 'Default Warehouse', c?.warehouse ?? 'Stores - DS'),
              (_loc.isBangla ? 'বিক্রয় মূল্য তালিকা' : 'Selling Price List', c?.priceList ?? 'Standard Selling'),
              (_loc.isBangla ? 'ডিফল্ট ক্যাশ অ্যাকাউন্ট' : 'Default Cash Account', c?.cashAccount ?? 'Cash - DS'),
              (_loc.isBangla ? 'ডিফল্ট বিক্রয় আয় অ্যাকাউন্ট' : 'Default Sales Income Account', c?.incomeAccount ?? 'Sales - DS'),
              (_loc.isBangla ? 'মূল মুদ্রা' : 'Base Currency', c?.currency ?? 'BDT (৳)'),
              (_loc.isBangla ? 'ডিফল্ট খুচরা ক্রেতা' : 'Default Walk-in Customer', c?.defaultCustomer ?? 'Walk-in Customer'),
            ]),
          ],
        )),
        const SizedBox(height: 12),
        if (ThermalPrinter.supported) ...[_buildPrinterCard(), const SizedBox(height: 12)],

        // 3. POS Checkout Discount Rules | 4. LAN Mobile Scanner Pairing
        _twoCol(_buildSectionCard(
          title: _loc.isBangla ? 'পিওএস চেকআউট ডিসকাউন্ট নিয়ম' : 'POS Checkout Discount Rules',
          icon: Icons.percent,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: Text(
                  _loc.isBangla ? 'ক্যাশিয়ার ডিসকাউন্ট পলিসি ও সীমা' : 'Cashier Discount Policies & Caps',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                )),
                ElevatedButton.icon(
                  onPressed: _isSavingDiscount ? null : _saveDiscountSettings,
                  icon: _isSavingDiscount
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save, size: 14, color: Colors.white),
                  label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save Discount Policies', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              title: Text(_loc.isBangla ? 'শতাংশ (%) ডিসকাউন্ট অনুমোদন' : 'Allow Percentage (%) Discounts', style: const TextStyle(color: Colors.white, fontSize: 13)),
              subtitle: Text(_loc.isBangla ? 'ক্যাশিয়ারকে আইটেমে শতাংশ হারে ছাড় দেওয়ার সুযোগ দেয়' : 'Enables cashiers to discount cart items by a percentage value', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
              value: _discountSettings.allowPercentageDiscount,
              activeTrackColor: const Color(0xFFE11D48),
              onChanged: (val) {
                setState(() {
                  _discountSettings = _discountSettings.copyWith(allowPercentageDiscount: val);
                });
              },
            ),
            SwitchListTile(
              title: Text(_loc.isBangla ? 'নির্দিষ্ট টাকা (৳) ডিসকাউন্ট অনুমোদন' : 'Allow Fixed Amount (৳) Discounts', style: const TextStyle(color: Colors.white, fontSize: 13)),
              subtitle: Text(_loc.isBangla ? 'ক্যাশিয়ারকে সরাসরি টাকার অংকে ছাড় দেওয়ার সুযোগ দেয়' : 'Enables cashiers to discount cart items by a fixed Taka amount', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
              value: _discountSettings.allowFixedDiscount,
              activeTrackColor: const Color(0xFFE11D48),
              onChanged: (val) {
                setState(() {
                  _discountSettings = _discountSettings.copyWith(allowFixedDiscount: val);
                });
              },
            ),
            const SizedBox(height: 14),
            Text(_loc.isBangla ? 'কুইক-ডিসকাউন্ট প্রিসেট বাটন (%)' : 'Preset Quick-Discount Buttons (%)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: _buildFormField('${_loc.isBangla ? 'প্রিসেট' : 'Preset'} 1 (%)', _preset1Ctrl, '5')),
                const SizedBox(width: 10),
                Expanded(child: _buildFormField('${_loc.isBangla ? 'প্রিসেট' : 'Preset'} 2 (%)', _preset2Ctrl, '10')),
                const SizedBox(width: 10),
                Expanded(child: _buildFormField('${_loc.isBangla ? 'প্রিসেট' : 'Preset'} 3 (%)', _preset3Ctrl, '15')),
                const SizedBox(width: 10),
                Expanded(child: _buildFormField('${_loc.isBangla ? 'প্রিসেট' : 'Preset'} 4 (%)', _preset4Ctrl, '20')),
              ],
            ),
            const SizedBox(height: 16),
            Text(
              _loc.isBangla
                  ? 'ক্রয়মূল্য পর্যন্ত যেকোনো ছাড় দেওয়া যায়। ক্রয়মূল্যের নিচে গেলে মাস্টার পাসওয়ার্ড লাগবে।'
                  : 'Any discount down to the buying price is allowed. Below the buying price needs the master password.',
              style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
            ),
          ],
        ),
        _buildSectionCard(
          title: _loc.isBangla ? 'অ্যান্ড্রয়েড ফোন বারকোড স্ক্যানার ল্যান ব্রিজ' : 'Android Phone Barcode Scanner LAN Bridge',
          icon: Icons.qr_code_scanner,
          children: [
            Text(
              _loc.isBangla
                  ? 'দামি স্ক্যানারের প্রয়োজন নেই! সাধারণ যেকোনো অ্যান্ড্রয়েড ফোন দিয়ে দোকানের ওয়াইফাইয়ের মাধ্যমে পোশাকের বারকোড স্ক্যান করুন।'
                  : 'Zero expensive hardware required! Scan clothing barcodes instantly with any ordinary Android phone camera over the shop Wi-Fi network.',
              style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: QrImageView(
                    // Same payload as the login screen's pairing QR, so the phone app accepts it.
                    data: jsonEncode(PairingInfo.fromDesktop(
                      widget.apiService,
                      lanHost: Uri.tryParse(_lanScannerAddress)?.host ?? '127.0.0.1',
                      lanPort: LanScannerServer.instance.port,
                      token: LanScannerServer.instance.deviceToken,
                    ).toJson()),
                    version: QrVersions.auto,
                    size: 220.0, // big enough for an older phone camera to catch from arm's length
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildSettingRow(_loc.isBangla ? 'ব্রিজের অবস্থা' : 'Bridge Status', LanScannerServer.instance.isRunning.value ? (_loc.isBangla ? 'অনলাইন (সংযোগের অপেক্ষায়)' : 'ONLINE (Listening)') : (_loc.isBangla ? 'অফলাইন' : 'OFFLINE')),
                      _buildSettingRow(_loc.isBangla ? 'ল্যান সার্ভার ঠিকানা' : 'LAN Server Target', _lanScannerAddress),
                      _buildSettingRow(_loc.isBangla ? 'স্থানান্তরিত স্ক্যান সংখ্যা' : 'Scans Transferred', '${LanScannerServer.instance.totalScansReceived.value}'),
                      const SizedBox(height: 8),
                      Text(
                        _loc.isBangla
                            ? 'আপনার ফোনে Tillpost অ্যান্ড্রয়েড অ্যাপ খুলুন, "পিসি কাউন্টার যুক্ত করুন" ট্যাপ করুন এবং এই কিউআর কোডটি স্ক্যান করুন।'
                            : 'Open the Tillpost Android App on your phone, tap "Pair PC Counter", and point the camera at this QR code.',
                        style: const TextStyle(fontSize: 11, color: Color(0xFF38BDF8)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Text(_loc.isBangla ? 'কাউন্টার ও ফোন' : 'Counters & phones',
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            DeviceList(api: widget.apiService, bangla: _loc.isBangla),
            const SizedBox(height: 16),
            Text(_loc.isBangla ? 'সাইন ইন করা ফোন' : 'Phones signed in',
                style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            SignedInPhones(api: widget.apiService, bangla: _loc.isBangla),
          ],
        )),
      ],
    );
  }

  // ==========================================
  // TAB 4: UI CUSTOMIZATION (ORDERING & PREFERENCES)
  // ==========================================
  Widget _buildSidebarSettingsTab() {
    if (_isLoadingSidebar) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    final Map<String, Map<String, dynamic>> canonicalModulesMeta = {
      'home': {
        'name': _loc.isBangla ? 'হোম (পিওএস টার্মিনাল)' : 'Home (POS Terminal)',
        'desc': _loc.isBangla
            ? 'মূল ক্যাশিয়ার স্ক্যানিং, ক্যাটালগ অনুসন্ধান এবং চেকআউট স্ক্রিন। সর্বদা সক্রিয়।'
            : 'Core cashier scanning, catalog lookup, and checkout screen. Locked ON.',
        'icon': Icons.storefront,
        'locked': true,
      },
      'sales': {
        'name': _loc.isBangla ? 'বিক্রয় ও চালান' : 'Sales & Invoices',
        'desc': _loc.isBangla
            ? 'বিক্রয় চালান রেকর্ড, পেমেন্ট, ফেরত ও পরিবর্তনের ইতিহাস।'
            : 'Sales invoice records, payments, return & exchange history.',
        'icon': Icons.receipt_long,
        'locked': false,
      },
      'purchasing': {
        'name': _loc.isBangla ? 'ক্রয় ও স্টক গ্রহণ' : 'Purchasing & Stock Intake',
        'desc': _loc.isBangla
            ? 'পাইকারি বিক্রেতার মেমো, পোশাক সংগ্রহ এবং নতুন স্টক এন্ট্রি।'
            : 'Wholesale vendor memos, clothing procurement, and intake stock.',
        'icon': Icons.shopping_bag,
        'locked': false,
      },
      'products': {
        'name': _loc.isBangla ? 'পণ্য ও ক্যাটালগ' : 'Products & Catalog',
        'desc': _loc.isBangla
            ? 'পোশাক ক্যাটালগ, ক্যাটাগরি সাইজ প্রোফাইল, ভ্যারিয়েন্ট, বারকোড ও ইনভেন্টরি।'
            : 'Garment catalog, category size profiles, variants, barcodes, and inventory.',
        'icon': Icons.checkroom,
        'locked': false,
      },
      'customers': {
        'name': _loc.isBangla ? 'গ্রাহক ও হালখাতা' : 'Customers & Halkhata',
        'desc': _loc.isBangla
            ? 'গ্রাহক তালিকা, বাকির সীমা, লয়ালটি পয়েন্ট এবং বকেয়া আদায়।'
            : 'Customer directory, credit limits, loyalty points, and dues collection.',
        'icon': Icons.people,
        'locked': false,
      },
      'money': {
        'name': _loc.isBangla ? 'অর্থ ও ক্যাশ ডেস্ক' : 'Money & Cash Desk',
        'desc': _loc.isBangla
            ? 'দৈনিক ক্যাশ ড্রয়ার সেশন, দোকানের খুচরা খরচ, ব্যাংক ও মোবাইল হিসাব।'
            : 'Daily cash drawer sessions, petty shop expenses, bank and mobile accounts.',
        'icon': Icons.account_balance_wallet,
        'locked': false,
      },
      'reports': {
        'name': _loc.isBangla ? 'প্রতিবেদন ও বিআই' : 'Reports & BI',
        'desc': _loc.isBangla
            ? 'ব্যবসায়িক তথ্য বিশ্লেষণ, মোট মুনাফা, পণ্যের ক্রয়মূল্য ও বিক্রির পারফরম্যান্স।'
            : 'Executive business intelligence, gross margins, COGS, and sales performance.',
        'icon': Icons.bar_chart,
        'locked': false,
      },
      'settings': {
        'name': _loc.isBangla ? 'সেটিংস ও নিয়ন্ত্রণ' : 'Settings & Controls',
        'desc': _loc.isBangla
            ? 'দোকান সেটআপ, স্টাফ ম্যানেজমেন্ট, ডিসকাউন্ট নীতি এবং সিস্টেম ডায়াগনস্টিকস। সর্বদা সক্রিয়।'
            : 'Store setup, staff management, discount policies, and diagnostics. Locked ON.',
        'icon': Icons.settings,
        'locked': true,
      },
    };

    final order = List<String>.from(_sidebarSettings.moduleOrder);
    for (final key in canonicalModulesMeta.keys) {
      if (!order.contains(key)) order.add(key);
    }

    bool getModuleVisible(String key) {
      switch (key) {
        case 'home':
          return true;
        case 'sales':
          return _sidebarSettings.sales;
        case 'purchasing':
          return _sidebarSettings.purchasing;
        case 'products':
          return _sidebarSettings.products;
        case 'customers':
          return _sidebarSettings.customers;
        case 'money':
          return _sidebarSettings.money;
        case 'reports':
          return _sidebarSettings.reports;
        case 'settings':
          return true;
        default:
          return true;
      }
    }

    void setModuleVisible(String key, bool val) {
      setState(() {
        switch (key) {
          case 'sales':
            _sidebarSettings = _sidebarSettings.copyWith(sales: val);
            break;
          case 'purchasing':
            _sidebarSettings = _sidebarSettings.copyWith(purchasing: val);
            break;
          case 'products':
            _sidebarSettings = _sidebarSettings.copyWith(products: val);
            break;
          case 'customers':
            _sidebarSettings = _sidebarSettings.copyWith(customers: val);
            break;
          case 'money':
            _sidebarSettings = _sidebarSettings.copyWith(money: val);
            break;
          case 'reports':
            _sidebarSettings = _sidebarSettings.copyWith(reports: val);
            break;
        }
      });
    }

    void moveModule(int fromIndex, int toIndex) {
      if (toIndex < 0 || toIndex >= order.length) return;
      setState(() {
        final item = order.removeAt(fromIndex);
        order.insert(toIndex, item);
        _sidebarSettings = _sidebarSettings.copyWith(moduleOrder: order);
      });
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // 1. Navigation Rail & Custom Module Reordering
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.view_sidebar, color: Color(0xFFE11D48), size: 20),
                      const SizedBox(width: 10),
                      Text(
                        _loc.isBangla ? 'সাইডবার মডিউল সমূহের দৃশ্যমানতা' : 'Canonical Sidebar Modules Visibility',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isSavingSidebar ? null : _resetSidebarSettings,
                        icon: const Icon(Icons.refresh, size: 14, color: Color(0xFFA1A1AA)),
                        label: Text(_loc.isBangla ? 'পূর্বাবস্থায় ফেরান' : 'Reset to Default', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF3F3F46)),
                        ),
                      ),
                      ElevatedButton.icon(
                        onPressed: _isSavingSidebar ? null : _saveSidebarSettings,
                        icon: _isSavingSidebar
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.save, size: 14, color: Colors.white),
                        label: Text(_loc.isBangla ? 'পছন্দসমূহ সংরক্ষণ' : 'Save Sidebar Toggles', style: const TextStyle(color: Colors.white, fontSize: 12)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _loc.isBangla
                    ? 'বামপাশের সাইডবারে কোন কোন মডিউল প্রদর্শিত হবে তা নির্ধারণ করুন এবং তীর চিহ্নের সাহায্যে ক্রম পরিবর্তন করুন।'
                    : 'Customize which modules appear in the left sidebar and rearrange their display order using the up/down arrows.',
                style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
              ),
              const SizedBox(height: 16),

              // Reorderable Modules
              ...order.asMap().entries.map((entry) {
                final idx = entry.key;
                final modKey = entry.value;
                final meta = canonicalModulesMeta[modKey] ?? {
                  'name': modKey.toUpperCase(),
                  'desc': 'Application Module',
                  'icon': Icons.apps,
                  'locked': false,
                };
                final isLocked = meta['locked'] == true;
                final isVisible = isLocked ? true : getModuleVisible(modKey);
                final canMoveUp = idx > 0;
                final canMoveDown = idx < order.length - 1;

                return Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isVisible ? const Color(0xFF27272A) : const Color(0xFF27272A),
                    ),
                  ),
                  child: Row(
                    children: [
                      // Reorder Up / Down Buttons
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: canMoveUp ? () => moveModule(idx, idx - 1) : null,
                            child: Icon(
                              Icons.keyboard_arrow_up,
                              size: 18,
                              color: canMoveUp ? Colors.white : const Color(0xFF3F3F46),
                            ),
                          ),
                          InkWell(
                            onTap: canMoveDown ? () => moveModule(idx, idx + 1) : null,
                            child: Icon(
                              Icons.keyboard_arrow_down,
                              size: 18,
                              color: canMoveDown ? Colors.white : const Color(0xFF3F3F46),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 12),

                      // Module Icon
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isVisible ? const Color(0xFF2A080A) : const Color(0xFF27272A),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          meta['icon'] as IconData,
                          size: 18,
                          color: isVisible ? const Color(0xFFE11D48) : const Color(0xFF71717A),
                        ),
                      ),
                      const SizedBox(width: 14),

                      // Module Name and Description
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isLocked ? '${meta['name']} (${_loc.isBangla ? 'আবশ্যক' : 'REQUIRED'})' : meta['name'] as String,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: isVisible ? Colors.white : const Color(0xFF777777),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              meta['desc'] as String,
                              style: const TextStyle(fontSize: 11, color: Color(0xFF71717A)),
                            ),
                          ],
                        ),
                      ),

                      // Visibility Toggle
                      Switch(
                        value: isVisible,
                        activeTrackColor: const Color(0xFFE11D48),
                        onChanged: isLocked ? null : (val) => setModuleVisible(modKey, val),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. Language Preference Card (Moved from Diagnostics)
        _buildSectionCard(
          title: _loc.isBangla ? 'অ্যাপের প্রদর্শনী ভাষা (Language Selection)' : 'Display Language Preference (ভাষা নির্বাচন)',
          icon: Icons.language,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _loc.isBangla ? 'বর্তমান ভাষা: বাংলা (Bangla)' : 'Current Language: English',
                        style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _loc.isBangla
                            ? 'সম্পূর্ণ বাংলা নাতো সান্স টাইপোগ্রাফি সহ দ্বিভাষিক ইন্টারফেস। পরিবর্তন সাথে সাথে সম্পূর্ণ অ্যাপে কার্যকর হবে।'
                            : 'Bilingual interface with full Bengali Noto Sans typography. Updates all screens immediately.',
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                SegmentedButton<AppLanguage>(
                  segments: const [
                    ButtonSegment(value: AppLanguage.english, label: Text('English')),
                    ButtonSegment(value: AppLanguage.bangla, label: Text('বাংলা')),
                  ],
                  selected: {_loc.currentLanguage},
                  onSelectionChanged: (val) {
                    setState(() {
                      _loc.setLanguage(val.first);
                    });
                  },
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // TAB 6: BUSINESS CONTROLS & INTELLIGENCE
  // ==========================================
  Widget _buildBusinessControlsTab() {
    if (_isLoadingFinance && _isLoadingLoyalty && _isLoadingAi) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        _buildSectionCard(
          title: _loc.isBangla ? 'Tillpost খরচ পলিসি ও খরচের সীমা' : 'Tillpost Expense Policy & Spending Caps',
          icon: Icons.account_balance_wallet,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                BusinessTermTooltip(
                  termKey: 'reconciliation',
                  child: Text(_loc.isBangla ? 'ক্যাশ অমিল ও খরচ নিয়ন্ত্রণ' : 'Cash Discrepancy & Expense Governance', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ),
                ElevatedButton.icon(
                  onPressed: _isSavingFinance ? null : _saveFinanceSettings,
                  icon: _isSavingFinance
                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save, size: 14, color: Colors.white),
                  label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save Expense Policy', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _loc.isBangla
                  ? 'খুচরা খরচের (রিকশা ভাড়া, কুলি খরচ, দোকানের চা/নাস্তা, মেরামত) অপচয় রোধে কঠোর নিয়ন্ত্রণ প্রয়োগ করে।'
                  : 'Enforces strict anti-leakage controls for petty expenses (rickshaw fare, porters, shop maintenance, tea).',
              style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'স্ব-অনুমোদনের সীমা (৳)' : 'Self-Approval Limit (৳)', _selfApprovalCapCtrl, _loc.isBangla ? 'যেমন ৫০০ (এর নিচের খরচ স্বয়ংক্রিয় অনুমোদিত হয়)' : 'e.g. 500 (expenses below this auto-approve)'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'ম্যানেজার অনুমোদনের সর্বোচ্চ সীমা (৳)' : 'Manager Approval Cap (৳)', _managerApprovalLimitCtrl, _loc.isBangla ? 'যেমন ৫০০০ (এর উপরে মাস্টার পাসওয়ার্ড প্রয়োজন)' : 'e.g. 5000 (above this requires Master elevation)'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'ভাউচার রসিদ ছবি বাধ্যতামূলক (৳)' : 'Receipt Image Mandatory Above (৳)', _receiptThresholdCtrl, _loc.isBangla ? 'যেমন ২০০ (ফোনের ক্যামেরা দিয়ে ভাউচারের ছবি তোলা আবশ্যক)' : 'e.g. 200 (requires phone camera voucher capture)'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'বাধ্যতামূলক অনুমোদনের খরচের খাত' : 'Mandatory Approval Expense Categories', _mandatoryCategoriesCtrl, _loc.isBangla ? 'ভাড়া, বেতন, দোকানের সম্পদ' : 'Rent, Salary, Shop Assets'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          title: _loc.isBangla ? 'গ্রাহক লয়ালটি পয়েন্ট ও রিওয়ার্ড প্রোগ্রাম' : 'Customer Points & Loyalty Rewards Program',
          icon: Icons.card_giftcard,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                BusinessTermTooltip(
                  termKey: 'halkhata',
                  child: Text(_loc.isBangla ? 'লয়ালটি পয়েন্ট অর্জন ও হালখাতার নিয়ম' : 'Loyalty Points Accrual & Halkhata Rules', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ),
                ElevatedButton.icon(
                  onPressed: _isSavingLoyalty ? null : _saveLoyaltySettings,
                  icon: _isSavingLoyalty
                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save, size: 14, color: Colors.white),
                  label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save Loyalty Settings', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _loc.isBangla
                  ? 'নিয়মিত গ্রাহকদের পুরস্কৃত করুন। প্রতিটি ক্রয়ে পয়েন্ট জমা হয় এবং চেকআউটে ছাড় হিসেবে ব্যবহার করা যায়।'
                  : 'Automates customer retention rewards. Customers earn loyalty points on verified sales and can redeem them at checkout.',
              style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'পয়েন্ট অর্জনের অনুপাত (প্রতি ১ পয়েন্টে খরচ ৳)' : 'Earn Ratio (৳ spent per 1 point)', _earnRatioCtrl, 'e.g. 100'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'পয়েন্ট ভাঙানোর হার (প্রতি পয়েন্টের মান ৳)' : 'Redemption Rate (৳ value per 1 point)', _redemptionRateCtrl, 'e.g. 1.0'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'ভাঙানোর জন্য সর্বনিম্ন প্রয়োজনীয় পয়েন্ট' : 'Minimum Points Required to Redeem', _minRedemptionPointsCtrl, _loc.isBangla ? 'যেমন ৫০ পয়েন্ট' : 'e.g. 50 points'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'পয়েন্টের মেয়াদ (দিন)' : 'Points Validity Period (Days)', _pointsExpiryDaysCtrl, _loc.isBangla ? 'যেমন ৩৬৫ দিন' : 'e.g. 365 days'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          title: _loc.isBangla ? 'Tillpost এআই ও ব্যবসায়িক সিদ্ধান্ত সহকারী' : 'Tillpost AI & Decision Support Assistant',
          icon: Icons.psychology,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_loc.isBangla ? 'এআই পরামর্শক মডেল কনফিগারেশন' : 'AI Advisory Model Configuration', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ElevatedButton.icon(
                  onPressed: _isSavingAi ? null : _saveAiSettings,
                  icon: _isSavingAi
                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.save, size: 14, color: Colors.white),
                  label: Text(_loc.isBangla ? 'সংরক্ষণ করুন' : 'Save AI Settings', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              _loc.isBangla
                  ? 'বুদ্ধিমান বিক্রয় পূর্বাভাষ, নতুন স্টক তোলার পরামর্শ এবং সহজ বাংলা ব্যাখ্যা প্রদান করে।'
                  : 'Powers intelligent sales trend forecasts, inventory restocking suggestions, and plain-language Bengali explanations.',
              style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: DropdownButtonFormField<String>(
                    value: _aiProviders.contains(_aiProvider) ? _aiProvider : 'disabled',
                    decoration: InputDecoration(
                      labelText: _loc.isBangla ? 'প্রোভাইডার' : 'Provider',
                      filled: true,
                      fillColor: const Color(0xFF1F1F23),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    items: [
                      DropdownMenuItem(value: 'disabled', child: Text(_loc.isBangla ? 'বন্ধ (এআই নিষ্ক্রিয়)' : 'Disabled (AI off)')),
                      const DropdownMenuItem(value: 'FreeLLMAPI', child: Text('FreeLLMAPI (Free Tier)')),
                      const DropdownMenuItem(value: 'Groq', child: Text('Groq (Fast Llama-3)')),
                      const DropdownMenuItem(value: 'OpenAI', child: Text('OpenAI (GPT-4o mini)')),
                      const DropdownMenuItem(value: 'LocalOllama', child: Text('Local Ollama (Offline)')),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => _aiProvider = val);
                    },
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'এআই মডেলের নাম' : 'AI Model Name', _aiModelCtrl, 'e.g. gemini-2.5-flash / llama-3.3-70b'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _buildFormField(_loc.isBangla ? 'দৈনিক অনুসন্ধানের সীমা' : 'Daily Query Limit / Budget', _aiDailyBudgetCtrl, _loc.isBangla ? 'যেমন ৫০০ রিকোয়েস্ট' : 'e.g. 500 requests'),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: SwitchListTile(
                    title: Text(_loc.isBangla ? 'গ্রাহকের ব্যক্তিগত তথ্য গোপন রাখুন' : 'Anonymize Customer Data', style: const TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: Text(_loc.isBangla ? 'এআই প্রক্রিয়াকরণের আগে ফোন নম্বর ও ব্যক্তিগত পরিচয় মুছে ফেলে' : 'Strips personal phone numbers before prompt synthesis', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                    value: _aiAnonymizeData,
                    activeTrackColor: const Color(0xFFE11D48),
                    onChanged: (val) => setState(() => _aiAnonymizeData = val),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // TAB 8: SYSTEM DIAGNOSTICS
  // ==========================================
  Widget _buildSystemHealthTab() {
    if (_isLoadingConfig) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    final c = _config;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        GatewayControlHub(
          apiService: widget.apiService,
          environment: widget.hubEnvironment,
          client: widget.hubClient,
          backendDetails: _metricPills([
            ('Frappe', c?.frappeVersion ?? 'v16.36.1'),
            ('ERPNext', c?.erpnextVersion ?? 'v16.36.1'),
            (_loc.isBangla ? 'ডাটাবেজ' : 'Database', c?.databaseStatus ?? 'MariaDB 11.8 - Connected'),
            (_loc.isBangla ? 'ক্যাশিয়ার' : 'Cashiers', '${c?.activeCashiers ?? 1}'),
            (_loc.isBangla ? 'পণ্য' : 'Products', '${c?.activeProducts ?? 0}'),
            (_loc.isBangla ? 'বিক্রয় চালান' : 'Sales invoices', '${c?.completedSales ?? 0}'),
          ]),
        ),
        const SizedBox(height: 16),
        _buildSectionCard(
          title: _loc.isBangla ? 'অ্যাপ ভার্সন ও আপডেট লগ' : 'App version & update log',
          icon: Icons.system_update_alt,
          children: const [UpdateLog()],
        ),
      ],
    );
  }

  Widget _buildSectionCard({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Material(
      color: const Color(0xFF141417),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFF27272A)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: const Color(0xFFE11D48), size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white))),
              ],
            ),
            const SizedBox(height: 16),
            ...children,
          ],
        ),
      ),
    );
  }

  /// Two cards side by side on wide windows (12px gap), stacked on narrow ones.
  Widget _twoCol(Widget a, Widget b) => LayoutBuilder(
        builder: (context, box) => box.maxWidth < 900
            ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: 12), b])
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: a),
                const SizedBox(width: 12),
                Expanded(child: b),
              ]),
      );

  /// Read-only values as a compact 2-column grid of label/value pills.
  Widget _metricPills(List<(String, String)> items) {
    // Rows of two Expanded pills (no LayoutBuilder) so the hub can size its cards with IntrinsicHeight.
    Widget pill((String, String) it) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF1F1F23),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(it.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
              const SizedBox(height: 4),
              Text(it.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
            ],
          ),
        );
    return Column(children: [
      for (var i = 0; i < items.length; i += 2)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 12),
          child: Row(children: [
            Expanded(child: pill(items[i])),
            const SizedBox(width: 12),
            Expanded(child: i + 1 < items.length ? pill(items[i + 1]) : const SizedBox.shrink()),
          ]),
        ),
    ]);
  }

  Widget _buildSettingRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13))),
          const SizedBox(width: 12),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13, fontFamily: 'monospace')),
        ],
      ),
    );
  }

  Widget _buildFormField(String label, TextEditingController controller, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFA1A1AA))),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF71717A)),
            filled: true,
            fillColor: const Color(0xFF1F1F23),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
          ),
        ),
      ],
    );
  }

  Widget _buildSecuritySettingsTab() {
    final isElevated = widget.apiService.isMasterUnlocked;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _loc.isBangla ? 'নিরাপত্তা, মাস্টার কন্ট্রোল ও এক্সেস ব্যবস্থাপনা' : 'Security, Master Control & Access Management',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            _loc.isBangla
                ? 'পিওএস ক্যাশিয়ার পিন, মাস্টার কন্ট্রোল সুপারভাইজার পাসওয়ার্ড এবং টেস্ট ডাটা অপসারণ পরিচালনা করুন।'
                : 'Manage POS cashier PINs, Master Control supervisor passwords, and development data maintenance.',
            style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
          ),
          const SizedBox(height: 20),

          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: isElevated ? const Color(0xFFEAB308) : const Color(0xFF27272A)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: isElevated ? const Color(0xFF3A2E00) : const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    isElevated ? Icons.shield : Icons.lock_outline,
                    color: isElevated ? const Color(0xFFEAB308) : Colors.grey,
                    size: 28,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            isElevated
                                ? (_loc.isBangla ? 'মাস্টার কন্ট্রোল সক্রিয়' : 'MASTER CONTROL ELEVATED')
                                : (_loc.isBangla ? 'সাধারণ অপারেটর মোড' : 'STANDARD OPERATOR MODE'),
                            style: TextStyle(
                              color: isElevated ? const Color(0xFFEAB308) : Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: isElevated ? const Color(0xFFEAB308) : const Color(0xFF27272A),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              isElevated
                                  ? (_loc.isBangla ? 'সক্রিয়' : 'ACTIVE')
                                  : (_loc.isBangla ? 'লকড' : 'LOCKED'),
                              style: TextStyle(
                                color: isElevated ? Colors.black : Colors.grey,
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        isElevated
                            ? (_loc.isBangla
                                ? 'মাস্টার অনুমতি চালু রয়েছে। ডেমো ডাটা স্থায়ীভাবে মোছা ও পিন যাচাই বাইপাস সক্রিয়।'
                                : 'Elevated window is active. Permanent deletion of verified demo data and credential bypass are enabled.')
                            : (_loc.isBangla
                                ? 'সংবেদনশীল অ্যাকশন এবং সুপারভাইজার অনুমোদনের জন্য মাস্টার কন্ট্রোল আনলক প্রয়োজন।'
                                : 'Destructive catalog actions and supervisor overrides require Master Control elevation.'),
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                if (isElevated)
                  ElevatedButton.icon(
                    onPressed: () async {
                      await widget.apiService.revokeMasterControl();
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.lock, size: 16, color: Colors.white),
                    label: Text(_loc.isBangla ? 'মাস্টার লক করুন' : 'Lock Elevation', style: const TextStyle(color: Colors.white, fontSize: 12)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF27272A)),
                  )
                else
                  ElevatedButton.icon(
                    onPressed: () async {
                      final ok = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
                      if (ok && mounted) setState(() {});
                    },
                    icon: const Icon(Icons.shield, size: 16, color: Colors.black),
                    label: Text(_loc.isBangla ? 'মাস্টার আনলক' : 'Unlock Master', style: const TextStyle(color: Colors.black, fontSize: 12, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEAB308)),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141417),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.person, color: Color(0xFFE11D48), size: 20),
                          const SizedBox(width: 8),
                          Text(_loc.isBangla ? 'সাধারণ এক্সেস পাসওয়ার্ড (পিন)' : 'Normal Access Password (PIN)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _loc.isBangla ? 'ক্যাশিয়ার কাউন্টার সাইন-ইন পিন (সর্বনিম্ন ৪ সংখ্যা/অক্ষর)।' : 'Cashier counter sign-in credential (minimum 4 characters).',
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                      ),
                      const SizedBox(height: 16),
                      if (isElevated) ...[
                        Container(
                          padding: const EdgeInsets.all(10),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF3A2E00),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFEAB308)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.check_circle, color: Color(0xFFEAB308), size: 16),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(_loc.isBangla ? 'মাস্টার কন্ট্রোল সক্রিয়: বর্তমান পিন যাচাই বাইপাস করা হয়েছে।' : 'Master Control active: Current PIN verification is bypassed.',
                                    style: const TextStyle(color: Color(0xFFFDE047), fontSize: 11)),
                              ),
                            ],
                          ),
                        ),
                      ] else ...[
                        _buildPasswordField(_loc.isBangla ? 'বর্তমান পাসওয়ার্ড / পিন' : 'Current Password / PIN', _currNormalCtrl, _loc.isBangla ? 'বর্তমান পাসওয়ার্ড দিন' : 'Enter current normal password'),
                        const SizedBox(height: 12),
                      ],
                      _buildPasswordField(_loc.isBangla ? 'নতুন পাসওয়ার্ড / পিন' : 'New Password / PIN', _newNormalCtrl, _loc.isBangla ? 'নতুন পাসওয়ার্ড দিন (ন্যূনতম ৪ অক্ষর)' : 'Enter new password (min 4 chars)'),
                      const SizedBox(height: 12),
                      _buildPasswordField(_loc.isBangla ? 'নতুন পাসওয়ার্ড নিশ্চিত করুন' : 'Confirm New Password', _confirmNormalCtrl, _loc.isBangla ? 'নতুন পাসওয়ার্ড পুনরায় লিখুন' : 'Confirm new password'),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isUpdatingNormal ? null : _handleUpdateNormalPassword,
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                          child: _isUpdatingNormal
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(_loc.isBangla ? 'সাধারণ পাসওয়ার্ড পরিবর্তন' : 'UPDATE NORMAL PASSWORD', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 20),

              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF141417),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.admin_panel_settings, color: Color(0xFFEAB308), size: 20),
                          const SizedBox(width: 8),
                          Text(_loc.isBangla ? 'মাস্টার কন্ট্রোল পাসওয়ার্ড' : 'Master Control Password', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _loc.isBangla ? 'সুপারভাইজার ক্রেডেনশিয়াল (সর্বনিম্ন ৬ অক্ষর)।' : 'Supervisor credential for destructive overrides (minimum 6 characters).',
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A1B0A),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFEAB308)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.warning_amber, color: Color(0xFFEAB308), size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(_loc.isBangla ? 'মাস্টার পাসওয়ার্ড পরিবর্তনের সাথে সাথে সমস্ত সক্রিয় মাস্টার সেশন বাতিল হবে।' : 'Changing Master Password immediately revokes all active elevated sessions.',
                                  style: const TextStyle(color: Color(0xFFFDE047), fontSize: 11)),
                            ),
                          ],
                        ),
                      ),
                      _buildPasswordField(_loc.isBangla ? 'বর্তমান মাস্টার পাসওয়ার্ড' : 'Current Master Password', _currMasterCtrl, _loc.isBangla ? 'বর্তমান মাস্টার পাসওয়ার্ড দিন' : 'Enter current master password'),
                      const SizedBox(height: 12),
                      _buildPasswordField(_loc.isBangla ? 'নতুন মাস্টার পাসওয়ার্ড' : 'New Master Password', _newMasterCtrl, _loc.isBangla ? 'নতুন পাসওয়ার্ড দিন (ন্যূনতম ৬ অক্ষর)' : 'Enter new password (min 6 chars)'),
                      const SizedBox(height: 12),
                      _buildPasswordField(_loc.isBangla ? 'নতুন মাস্টার পাসওয়ার্ড নিশ্চিত করুন' : 'Confirm New Master Password', _confirmMasterCtrl, _loc.isBangla ? 'নতুন মাস্টার পাসওয়ার্ড পুনরায় লিখুন' : 'Confirm new master password'),
                      const SizedBox(height: 18),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton(
                          onPressed: _isUpdatingMaster ? null : _handleUpdateMasterPassword,
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEAB308)),
                          child: _isUpdatingMaster
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                              : Text(_loc.isBangla ? 'মাস্টার পাসওয়ার্ড পরিবর্তন' : 'UPDATE MASTER PASSWORD', style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Factory Reset TEST Sandbox Card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Row(
              children: [
                const Icon(Icons.delete_outline, color: Color(0xFFF43F5E), size: 28),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_loc.isBangla ? 'টেস্ট স্যান্ডবক্স ফ্যাক্টরি রিসেট' : 'Factory Reset TEST Sandbox', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14)),
                      const SizedBox(height: 4),
                      Text(_loc.isBangla
                          ? 'টেস্ট ডাটাবেস সম্পূর্ণ ক্লিন বেসলাইনে রিসেট করে। সকল টেস্ট পণ্য, লেনদেন, ক্যাশ সেশন, টেস্ট গ্রাহক ও কর্মী মুছে ফেলে কিন্তু মূল কনফিগারেশন, চার্ট অফ অ্যাকাউন্টস ও নির্ধারিত ক্যাশিয়ার সুরক্ষিত রাখে।'
                          : 'Resets the TEST database to a clean baseline. Removes all synthetic test products, transactions, cash sessions, test customers, and test employees while preserving company configuration, standard accounts, default warehouse, and canonical cashiers.',
                          style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                    ],
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _isPurgingDemo ? null : _handlePurgeDemoData,
                  icon: const Icon(Icons.delete_forever, size: 16, color: Colors.white),
                  label: Text(_loc.isBangla ? 'স্যান্ডবক্স রিসেট করুন' : 'Reset TEST Sandbox', style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleUpdateNormalPassword() async {
    final currPass = _currNormalCtrl.text.trim();
    final newPass = _newNormalCtrl.text.trim();
    final confirmPass = _confirmNormalCtrl.text.trim();

    if (!widget.apiService.isMasterUnlocked && currPass.isEmpty) {
      showErrorBubble(context, _loc.isBangla ? 'অনুগ্রহ করে বর্তমান পাসওয়ার্ড দিন।' : 'Please enter current password.');
      return;
    }
    if (newPass.length < 4) {
      showErrorBubble(context, _loc.isBangla ? 'নতুন পাসওয়ার্ড ন্যূনতম ৪ অক্ষরের হতে হবে।' : 'New password must be at least 4 characters.');
      return;
    }
    if (newPass != confirmPass) {
      showErrorBubble(context, _loc.isBangla ? 'নতুন পাসওয়ার্ড দুটি মিলছে না।' : 'New passwords do not match.');
      return;
    }

    setState(() => _isUpdatingNormal = true);
    try {
      final res = await widget.apiService.changeNormalPassword(
        currentNormalPassword: currPass,
        newNormalPassword: newPass,
      );
      if (mounted) {
        setState(() {
          _isUpdatingNormal = false;
          _currNormalCtrl.clear();
          _newNormalCtrl.clear();
          _confirmNormalCtrl.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? (_loc.isBangla ? 'পাসওয়ার্ড সফলভাবে পরিবর্তন হয়েছে।' : 'Password updated.'))),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUpdatingNormal = false);
        showErrorBubble(context, '${_loc.isBangla ? 'পাসওয়ার্ড পরিবর্তন ব্যর্থ হয়েছে' : 'Failed to update normal password'}: $e');
      }
    }
  }

  Future<void> _handleUpdateMasterPassword() async {
    final currPass = _currMasterCtrl.text.trim();
    final newPass = _newMasterCtrl.text.trim();
    final confirmPass = _confirmMasterCtrl.text.trim();

    if (currPass.isEmpty) {
      showErrorBubble(context, _loc.isBangla ? 'অনুগ্রহ করে বর্তমান মাস্টার পাসওয়ার্ড দিন।' : 'Please enter current Master Password.');
      return;
    }
    if (newPass.length < 6) {
      showErrorBubble(context, _loc.isBangla ? 'নতুন মাস্টার পাসওয়ার্ড ন্যূনতম ৬ অক্ষরের হতে হবে।' : 'New Master Password must be at least 6 characters.');
      return;
    }
    if (newPass != confirmPass) {
      showErrorBubble(context, _loc.isBangla ? 'নতুন মাস্টার পাসওয়ার্ড দুটি মিলছে না।' : 'New master passwords do not match.');
      return;
    }

    setState(() => _isUpdatingMaster = true);
    try {
      final res = await widget.apiService.changeMasterPassword(
        currentMasterPassword: currPass,
        newMasterPassword: newPass,
      );
      if (mounted) {
        setState(() {
          _isUpdatingMaster = false;
          _currMasterCtrl.clear();
          _newMasterCtrl.clear();
          _confirmMasterCtrl.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? (_loc.isBangla ? 'মাস্টার পাসওয়ার্ড সফলভাবে পরিবর্তন হয়েছে।' : 'Master Password updated.'))),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isUpdatingMaster = false);
        showErrorBubble(context, '${_loc.isBangla ? 'মাস্টার পাসওয়ার্ড পরিবর্তন ব্যর্থ হয়েছে' : 'Failed to update master password'}: $e');
      }
    }
  }

  Future<void> _handlePurgeDemoData() async {
    final ok = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
    if (!ok || !mounted) return;

    setState(() => _isPurgingDemo = true);
    Map<String, dynamic> summary;
    try {
      summary = await widget.apiService.getDemoDataSummary();
    } catch (e) {
      if (mounted) {
        setState(() => _isPurgingDemo = false);
        showErrorBubble(context, '${_loc.isBangla ? 'অডিট ব্যর্থ হয়েছে' : 'Audit failed'}: $e');
      }
      return;
    }
    if (!mounted) return;
    setState(() => _isPurgingDemo = false);

    final sm = summary['summary'] as Map<String, dynamic>? ?? {};
    final demoItemsCount = sm['demo_items_count'] ?? 0;
    final demoGroupsCount = sm['demo_item_groups_count'] ?? 0;
    final sinvCount = (sm['sales_invoices_count'] ?? 0) as int;
    final pinvCount = (sm['purchase_invoices_count'] ?? 0) as int;
    final peCount = (sm['payment_entries_count'] ?? 0) as int;
    final jvCount = (sm['journal_entries_count'] ?? 0) as int;
    final steCount = (sm['stock_entries_count'] ?? 0) as int;
    final recoCount = (sm['stock_reconciliations_count'] ?? 0) as int;
    final totalVouchers = sinvCount + pinvCount + peCount + jvCount + steCount + recoCount;
    final cashSessionsCount = sm['cash_sessions_count'] ?? 0;
    final testCustomersCount = sm['test_customers_count'] ?? 0;
    final testSuppliersCount = sm['test_suppliers_count'] ?? 0;
    final testEmployeesCount = sm['test_employees_count'] ?? 0;
    final orphanedPinsCount = sm['orphaned_pins_count'] ?? 0;
    final glCount = sm['gl_entries_count'] ?? 0;
    final sleCount = sm['stock_ledger_entries_count'] ?? 0;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE11D48), width: 1.5),
        ),
        title: Row(
          children: [
            const Icon(Icons.delete_forever, color: Color(0xFFE11D48), size: 26),
            const SizedBox(width: 10),
            Text(_loc.isBangla ? 'টেস্ট স্যান্ডবক্স ফ্যাক্টরি রিসেট' : 'FACTORY RESET TEST SANDBOX', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _loc.isBangla
                    ? 'অডিটে নিম্নোক্ত টেস্ট ও সিন্থেটিক রেকর্ডগুলো অপসারণের জন্য শনাক্ত হয়েছে:'
                    : 'Audit detected the following synthetic test records in TEST sandbox for reset:',
                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF141417),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: Column(
                  children: [
                    _buildSettingRow(_loc.isBangla ? 'অপসারণযোগ্য টেস্ট আইটেম' : 'Test Catalog Items to Purge', '$demoItemsCount'),
                    _buildSettingRow(_loc.isBangla ? 'নন-ক্যানোনিকাল টেস্ট গ্রুপ' : 'Non-Canonical Test Groups', '$demoGroupsCount'),
                    _buildSettingRow(_loc.isBangla ? 'যুক্ত টেস্ট লেনদেন ও ভাউচার' : 'Test Transactions & Vouchers', '$totalVouchers'),
                    _buildSettingRow(_loc.isBangla ? 'ক্যাশ সেশন' : 'Tillpost Cash Sessions', '$cashSessionsCount'),
                    _buildSettingRow(_loc.isBangla ? 'টেস্ট গ্রাহক ও সরবরাহকারী' : 'Test Customers & Suppliers', '$testCustomersCount / $testSuppliersCount'),
                    _buildSettingRow(_loc.isBangla ? 'টেস্ট কর্মী ও এতিম পিন' : 'Test Staff & Orphaned PINs', '$testEmployeesCount / $orphanedPinsCount'),
                    _buildSettingRow(_loc.isBangla ? 'লেজার এন্ট্রি (GL / Stock)' : 'Ledger Entries (GL / Stock)', '$glCount / $sleCount'),
                    const Divider(color: Color(0xFF27272A)),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(_loc.isBangla ? 'সুরক্ষিত মূল কনফিগারেশন' : 'Protected Baseline Assets', style: const TextStyle(color: Color(0xFF10B981), fontSize: 12)),
                        Text(_loc.isBangla ? 'কোম্পানি, ওয়্যারহাউস, ক্যাশিয়ার' : 'Company, Warehouse, Cashiers', style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 12)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _loc.isBangla
                    ? 'এটি টেস্ট ডাটাবেসকে সম্পূর্ণ পরিষ্কার প্রাক-লঞ্চ বেসলাইনে ফিরিয়ে নিয়ে যাবে। এই অপারেশনটি অপরিবর্তনীয়।'
                    : 'This will reset the isolated TEST database to a clean pre-launch baseline. This operation is irreversible.',
                style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 12, height: 1.3),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_loc.isBangla ? 'বাতিল' : 'CANCEL', style: const TextStyle(color: Colors.grey))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            child: Text(_loc.isBangla ? 'স্থায়ীভাবে স্যান্ডবক্স রিসেট করুন' : 'PERMANENTLY RESET TEST SANDBOX', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm != true || !mounted) return;

    setState(() => _isPurgingDemo = true);
    try {
      final res = await widget.apiService.purgeVerifiedDemoData(
        masterToken: widget.apiService.masterToken,
      );
      if (mounted) {
        setState(() => _isPurgingDemo = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? (_loc.isBangla ? 'টেস্ট স্যান্ডবক্স সফলভাবে রিসেট হয়েছে।' : 'TEST sandbox reset successfully.'))),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isPurgingDemo = false);
        showErrorBubble(context, '${_loc.isBangla ? 'রিসেট ব্যর্থ হয়েছে' : 'Reset failed'}: $e');
      }
    }
  }

  Widget _buildPasswordField(String label, TextEditingController controller, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFFA1A1AA))),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: true,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF71717A)),
            filled: true,
            fillColor: const Color(0xFF1F1F23),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
          ),
        ),
      ],
    );
  }
}

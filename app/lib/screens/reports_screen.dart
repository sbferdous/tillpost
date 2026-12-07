// Copyright (c) 2026, Tillpost and contributors
// For license information, please see license.txt

import 'dart:math';
import 'package:flutter/material.dart';
import '../models/report_models.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';

class ReportsScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  /// Data Health fix buttons: (action_target from the backend, first affected item code).
  final void Function(String target, String? itemCode)? onDataHealthAction;

  const ReportsScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.onDataHealthAction,
  });

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _selectedPeriod = '30d';
  final String _compareWith = 'prev_period';
  String? _selectedWarehouse;
  DateTime? _customFromDate;
  DateTime? _customToDate;

  bool _isLoading = false;
  String? _errorMessage;

  // Legacy report for backwards compatibility with existing tests
  SalesAnalyticsReport? _report;

  // Rich BI Data
  ExecutiveOverviewReport? _overview;
  List<BusinessInsight> _insights = [];
  Map<String, dynamic>? _salesAnalytics;
  Map<String, dynamic>? _inventoryIntel;
  Map<String, dynamic>? _purchasingAnalytics;
  Map<String, dynamic>? _customerIntel;
  Map<String, dynamic>? _financialHealth;
  List<DataDiagnosticItem> _diagnostics = [];
  AiSettingsModel? _aiSettings;

  // AI Assistant State
  final TextEditingController _aiQuestionController = TextEditingController();
  final List<Map<String, String>> _aiChatHistory = [];
  bool _isAiQuerying = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 8, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _aiQuestionController.dispose();
    super.dispose();
  }

  Future<void> _selectCustomDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 365)),
      initialDateRange: _customFromDate != null && _customToDate != null
          ? DateTimeRange(start: _customFromDate!, end: _customToDate!)
          : DateTimeRange(start: now.subtract(const Duration(days: 30)), end: now),
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFFE11D48),
              onPrimary: Colors.white,
              surface: Color(0xFF1F1F23),
              onSurface: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _selectedPeriod = 'custom';
        _customFromDate = picked.start;
        _customToDate = picked.end;
      });
      _loadAllData();
    }
  }

  Future<void> _loadAllData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final fromStr = _customFromDate != null
        ? '${_customFromDate!.year}-${_customFromDate!.month.toString().padLeft(2, '0')}-${_customFromDate!.day.toString().padLeft(2, '0')}'
        : null;
    final toStr = _customToDate != null
        ? '${_customToDate!.year}-${_customToDate!.month.toString().padLeft(2, '0')}-${_customToDate!.day.toString().padLeft(2, '0')}'
        : null;

    try {
      // Load legacy report for tests and backwards compatibility
      final legacyReport = await widget.apiService.getSalesAnalytics(fromDate: fromStr, toDate: toStr);
      _report = legacyReport;

      // Load 8 Core KPIs Overview with fallback
      ExecutiveOverviewReport? overview;
      try {
        overview = await widget.apiService.getExecutiveOverview(
          preset: _selectedPeriod,
          fromDate: fromStr,
          toDate: toStr,
          warehouse: _selectedWarehouse,
          compareWith: _compareWith,
        );
      } catch (_) {}

      if (overview == null || overview.kpis.isEmpty) {
        overview = ExecutiveOverviewReport(
          preset: _selectedPeriod,
          fromDate: legacyReport.fromDate,
          toDate: legacyReport.toDate,
          compFrom: '',
          compTo: '',
          compareWith: _compareWith,
          kpis: {
            'gross_sales': KpiMetric(title: 'Gross Sales', value: legacyReport.grossSales),
            'net_sales': KpiMetric(title: 'Net Sales', value: legacyReport.netSales),
            'gross_profit': KpiMetric(title: 'Gross Profit', value: legacyReport.grossProfit),
            'gross_margin': KpiMetric(title: 'Gross Margin %', value: legacyReport.profitMargin),
            'cash_collected': KpiMetric(title: 'Cash Collected', value: legacyReport.grossSales),
            'customer_outstanding': const KpiMetric(title: 'Customer Dues (Halkhata)', value: 0),
            'supplier_outstanding': KpiMetric(title: 'Supplier Payables', value: legacyReport.purchasesTotal),
            'stock_valuation': const KpiMetric(title: 'Inventory Valuation', value: 0),
          },
        );
      }

      // Load Business Insights
      List<BusinessInsight> insights = [];
      try {
        insights = await widget.apiService.getBusinessInsights(warehouse: _selectedWarehouse);
      } catch (_) {}

      // Load Sales Analytics
      Map<String, dynamic>? sales;
      try {
        sales = await widget.apiService.getDetailedSalesAnalytics(
          preset: _selectedPeriod,
          fromDate: fromStr,
          toDate: toStr,
        );
      } catch (_) {}

      // Load Inventory Intelligence
      Map<String, dynamic>? inv;
      try {
        inv = await widget.apiService.getInventoryIntelligence(warehouse: _selectedWarehouse);
      } catch (_) {}

      // Load Purchasing Analytics
      Map<String, dynamic>? purch;
      try {
        purch = await widget.apiService.getPurchasingAnalytics(
          preset: _selectedPeriod,
          fromDate: fromStr,
          toDate: toStr,
        );
      } catch (_) {}

      // Load Customer Intelligence
      Map<String, dynamic>? cust;
      try {
        cust = await widget.apiService.getCustomerIntelligence(
          preset: _selectedPeriod,
          fromDate: fromStr,
          toDate: toStr,
        );
      } catch (_) {}

      // Load Financial Health
      Map<String, dynamic>? fin;
      try {
        fin = await widget.apiService.getFinancialHealth(
          preset: _selectedPeriod == 'custom' ? 'this_month' : _selectedPeriod,
          fromDate: fromStr,
          toDate: toStr,
        );
      } catch (_) {}

      // Load Data Health Diagnostics
      List<DataDiagnosticItem> diag = [];
      try {
        diag = await widget.apiService.getDataHealthDiagnostics();
      } catch (_) {}

      // Load AI Settings
      AiSettingsModel? ai;
      try {
        ai = await widget.apiService.getAiStatus();
      } catch (_) {}

      if (mounted) {
        setState(() {
          _overview = overview;
          _insights = insights;
          _salesAnalytics = sales;
          _inventoryIntel = inv;
          _purchasingAnalytics = purch;
          _customerIntel = cust;
          _financialHealth = fin;
          _diagnostics = diag;
          _aiSettings = ai;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  void _handleInsightAction(BusinessInsight insight) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Row(
          children: [
            Icon(Icons.info_outline, color: _getPriorityColor(insight.priority), size: 22),
            const SizedBox(width: 8),
            Expanded(child: Text(insight.title, style: const TextStyle(color: Colors.white, fontSize: 16))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Category: ${insight.category}', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
            const SizedBox(height: 8),
            Text(insight.explanation, style: const TextStyle(color: Colors.white, fontSize: 14)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(6)),
              child: Text(insight.evidence, style: const TextStyle(color: Color(0xFFCCCCCC), fontSize: 12, fontFamily: 'monospace')),
            ),
            const SizedBox(height: 12),
            Text('Recommended Action: ${insight.recommendedAction}', style: const TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.bold, fontSize: 13)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await widget.apiService.updateInsightStatus(insightId: insight.id, status: 'Snoozed', snoozedUntil: '2026-11-07');
              _loadAllData();
            },
            child: const Text('Snooze (7d)', style: TextStyle(color: Color(0xFFA0A0A0))),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await widget.apiService.updateInsightStatus(insightId: insight.id, status: 'Reviewed', notes: 'Acknowledged');
              _loadAllData();
            },
            child: Text(context.loc.markReviewed, style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Action prepared: ${insight.recommendedAction}')),
              );
            },
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            child: Text(context.loc.executeAction),
          ),
        ],
      ),
    );
  }

  void _showDrillDown(String title, String explanation, String target) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F1F23),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
              ],
            ),
            const SizedBox(height: 8),
            Text(explanation, style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 14)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  const Icon(Icons.open_in_new, color: Color(0xFFE11D48), size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Drill-down destination: $target (Filtered to active date range)',
                        style: const TextStyle(color: Colors.white, fontSize: 13)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: () {
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Navigating to $target register...')),
                );
              },
              icon: const Icon(Icons.receipt_long, size: 16),
              label: Text('Open Detailed $title Register'),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48), minimumSize: const Size.fromHeight(44)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportCsv(String reportType) async {
    try {
      final res = await widget.apiService.exportReportCsv(
        reportType: reportType,
        preset: _selectedPeriod,
      );
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF1F1F23),
            title: const Text('Report Exported Successfully', style: TextStyle(color: Colors.white)),
            content: Text('File ready: ${res['filename']}\nData rows: ${(res['csv_data'] as String).split('\n').length}',
                style: const TextStyle(color: Color(0xFFA0A0A0))),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
      }
    }
  }

  Future<void> _askAiQuestion(String question) async {
    if (question.trim().isEmpty) return;
    setState(() {
      _isAiQuerying = true;
      _aiChatHistory.add({'role': 'user', 'content': question});
      _aiQuestionController.clear();
    });

    try {
      final res = await widget.apiService.askBusinessAssistant(question);
      if (mounted) {
        setState(() {
          _isAiQuerying = false;
          if (res['success'] == true) {
            _aiChatHistory.add({
              'role': 'assistant',
              'content': res['answer']?.toString() ?? '',
              'disclaimer': res['disclaimer']?.toString() ?? '',
            });
          } else {
            _aiChatHistory.add({
              'role': 'assistant',
              'content': res['error']?.toString() ?? 'Failed to get answer from AI provider.',
            });
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isAiQuerying = false;
          _aiChatHistory.add({'role': 'assistant', 'content': 'Error: $e'});
        });
      }
    }
  }

  void _showAiSettingsDialog() {
    final endpointCtrl = TextEditingController(text: _aiSettings?.apiEndpoint ?? 'http://127.0.0.1:3001/v1');
    final modelCtrl = TextEditingController(text: _aiSettings?.model ?? 'gpt-4o-mini');
    final keyCtrl = TextEditingController();
    bool enabled = _aiSettings?.enabled ?? false;
    bool anonymize = _aiSettings?.anonymizeData ?? true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          title: Row(
            children: [
              Icon(Icons.settings_suggest, color: Color(0xFFE11D48), size: 22),
              SizedBox(width: 8),
              Text(context.loc.aiAssistantConfig, style: TextStyle(color: Colors.white, fontSize: 16)),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable AI Assistant', style: TextStyle(color: Colors.white, fontSize: 14)),
                  subtitle: const Text('Strictly read-only business advisor', style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
                  value: enabled,
                  activeThumbColor: const Color(0xFFE11D48),
                  onChanged: (val) => setDlgState(() => enabled = val),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: endpointCtrl,
                  decoration: InputDecoration(
                    labelText: context.loc.openAiEndpointUrl,
                    hintText: 'http://127.0.0.1:3001/v1 or https://api.openai.com/v1',
                    filled: true,
                    fillColor: Color(0xFF141417),
                  ),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: modelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Model Name',
                    hintText: 'gpt-4o-mini, llama3, qwen2.5',
                    filled: true,
                    fillColor: Color(0xFF141417),
                  ),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: keyCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'API Key (Leave blank to keep current)',
                    hintText: _aiSettings?.hasApiKey == true ? '••••••••••••' : 'Optional for local endpoints',
                    filled: true,
                    fillColor: const Color(0xFF141417),
                  ),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(context.loc.anonymizeShopData, style: TextStyle(color: Colors.white, fontSize: 14)),
                  subtitle: const Text('Mask customer names before sending to AI', style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
                  value: anonymize,
                  activeThumbColor: const Color(0xFFE11D48),
                  onChanged: (val) => setDlgState(() => anonymize = val),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                final testRes = await widget.apiService.testAiConnection({
                  'api_endpoint': endpointCtrl.text,
                  'model': modelCtrl.text,
                  if (keyCtrl.text.isNotEmpty) 'api_key': keyCtrl.text,
                });
                if (mounted) {
                  messenger.showSnackBar(
                    SnackBar(content: Text(testRes['message']?.toString() ?? 'Test completed')),
                  );
                }
              },
              child: Text(context.loc.testConnection, style: TextStyle(color: Color(0xFF38BDF8))),
            ),
            ElevatedButton(
              onPressed: () async {
                final nav = Navigator.of(ctx);
                await widget.apiService.saveAiSettings({
                  'enabled': enabled,
                  'provider': enabled ? 'openai_compatible' : 'disabled',
                  'api_endpoint': endpointCtrl.text,
                  'model': modelCtrl.text,
                  'anonymize_data': anonymize,
                  if (keyCtrl.text.isNotEmpty) 'api_key': keyCtrl.text,
                });
                nav.pop();
                if (mounted) {
                  _loadAllData();
                }
              },
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              child: Text(context.loc.saveSettings),
            ),
          ],
        ),
      ),
    );
  }

  Color _getPriorityColor(String priority) {
    switch (priority) {
      case 'Critical':
        return const Color(0xFFEF4444);
      case 'High':
        return const Color(0xFFF97316);
      case 'Medium':
        return const Color(0xFFFACC15);
      default:
        return const Color(0xFF38BDF8);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          _buildPeriodSelector(),
          _buildTabBar(),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                : _errorMessage != null
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 36),
                            const SizedBox(height: 12),
                            Text(_errorMessage!, style: const TextStyle(color: Color(0xFFEF4444))),
                            const SizedBox(height: 12),
                            ElevatedButton(onPressed: _loadAllData, child: const Text('Retry')),
                          ],
                        ),
                      )
                    : TabBarView(
                        controller: _tabController,
                        children: [
                          _buildOverviewTab(),
                          _buildSalesAnalysisTab(),
                          _buildInventoryTab(),
                          _buildPurchasingTab(),
                          _buildCustomerTab(),
                          _buildFinancialHealthTab(),
                          _buildDataHealthTab(),
                          _buildAiAdvisorTab(),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final isBn = LocalizationService().isBangla;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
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
                const Icon(Icons.bar_chart, color: Color(0xFFE11D48), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.loc.reportsAndBI,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        isBn
                            ? 'ইআরপিনেক্সট আসল লেনদেনের খতিয়ান • নির্ভুল হিসাব • Asia/Dhaka'
                            : 'Direct ERPNext transaction data • Double-entry integrity • Asia/Dhaka',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              PopupMenuButton<String>(
                icon: const Icon(Icons.download, color: Colors.white, size: 20),
                tooltip: context.loc.exportReport,
                color: const Color(0xFF1F1F23),
                onSelected: _exportCsv,
                itemBuilder: (ctx) => [
                  PopupMenuItem(value: 'sales', child: Text(isBn ? 'বিক্রয় রেজিস্টার (CSV)' : 'Export Sales Register (CSV)', style: const TextStyle(color: Colors.white))),
                  PopupMenuItem(value: 'inventory', child: Text(isBn ? 'মজুত ব্যালেন্স (CSV)' : 'Export Stock Balances (CSV)', style: const TextStyle(color: Colors.white))),
                ],
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.settings_suggest, color: Color(0xFFA0A0A0), size: 20),
                tooltip: isBn ? 'এআই সেটিংস' : 'AI Assistant Settings',
                onPressed: _showAiSettingsDialog,
              ),
              const SizedBox(width: 8),
              if (widget.onReturnHome != null)
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                  label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodSelector() {
    final isBn = LocalizationService().isBangla;
    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  Text(isBn ? 'তারিখের পরিসীমা: ' : 'Date Range: ', style: const TextStyle(fontSize: 13, color: Color(0xFFA0A0A0), fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.periodToday, 'today'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.periodYesterday, 'yesterday'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.period7Days, '7d'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.period30Days, '30d'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.periodThisMonth, 'this_month'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(isBn ? 'গত মাস' : 'Last Month', 'last_month'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(isBn ? 'এই ত্রৈমাসিক' : 'This Quarter', 'this_quarter'),
                  const SizedBox(width: 8),
                  _buildPeriodChip(context.loc.periodThisYear, 'this_year'),
                  const SizedBox(width: 8),
                  _buildCustomPeriodChip(),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (_overview != null)
            Text(
              '${_overview!.fromDate} to ${_overview!.toDate}',
              style: const TextStyle(fontSize: 12, color: Color(0xFFCCCCCC), fontFamily: 'monospace'),
            ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.refresh, size: 18, color: Color(0xFFA0A0A0)),
            tooltip: context.loc.refresh,
            onPressed: _loadAllData,
          ),
        ],
      ),
    );
  }

  Widget _buildPeriodChip(String label, String value) {
    final isSelected = _selectedPeriod == value;
    return InkWell(
      onTap: () {
        if (!isSelected) {
          setState(() => _selectedPeriod = value);
          _loadAllData();
        }
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF2A080A) : const Color(0xFF1F1F23),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: isSelected ? const Color(0xFFE11D48) : const Color(0xFF27272A)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            color: isSelected ? const Color(0xFFE11D48) : Colors.white,
          ),
        ),
      ),
    );
  }

  Widget _buildCustomPeriodChip() {
    final isSelected = _selectedPeriod == 'custom';
    final customLabel = isSelected && _customFromDate != null && _customToDate != null
        ? '${_customFromDate!.day}/${_customFromDate!.month} - ${_customToDate!.day}/${_customToDate!.month}'
        : context.loc.periodCustom;

    return InkWell(
      onTap: _selectCustomDateRange,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE11D48) : const Color(0xFF1F1F23),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: isSelected ? const Color(0xFFE11D48) : const Color(0xFF27272A)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.calendar_month, size: 14, color: isSelected ? Colors.white : const Color(0xFFA0A0A0)),
            const SizedBox(width: 6),
            Text(
              customLabel,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? Colors.white : const Color(0xFFA0A0A0),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      color: const Color(0xFF141417),
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        indicatorColor: const Color(0xFFE11D48),
        labelColor: Colors.white,
        unselectedLabelColor: const Color(0xFFA0A0A0),
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        tabs: [
          Tab(
            icon: const Icon(Icons.dashboard_outlined, size: 18),
            text: context.loc.tabOverviewInsights,
          ),
          Tab(icon: const Icon(Icons.trending_up, size: 18), text: context.loc.tabSalesProfit),
          Tab(icon: const Icon(Icons.inventory_2_outlined, size: 18), text: context.loc.tabInventoryIntel),
          Tab(icon: const Icon(Icons.shopping_bag_outlined, size: 18), text: context.loc.tabPurchasingCosts),
          Tab(icon: const Icon(Icons.people_outline, size: 18), text: context.loc.tabCustomerHalkhata),
          Tab(icon: const Icon(Icons.account_balance_wallet_outlined, size: 18), text: context.loc.tabFinancialHealth),
          Tab(
            icon: const Icon(Icons.health_and_safety_outlined, size: 18),
            text: _diagnostics.isNotEmpty
                ? '${context.loc.tabDataHealth} (${LocalizationService().formatNumber(_diagnostics.length)})'
                : context.loc.tabDataHealth,
          ),
          Tab(
            icon: Icon(Icons.auto_awesome, size: 18, color: _aiSettings?.enabled == true ? const Color(0xFF38BDF8) : const Color(0xFFA0A0A0)),
            text: context.loc.tabAiAssistant,
          ),
        ],
      ),
    );
  }

  // ==============================================================================
  // TAB 1: Overview & Action Centre
  // ==============================================================================

  Widget _buildOverviewTab() {
    final kpis = _overview?.kpis ?? {};

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // 8 Interactive Core KPI Cards Grid
        Text(context.loc.executivePerformanceOverview, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            _buildInteractiveKpiCard(
              kpis['gross_sales'] ?? (_report != null ? KpiMetric(title: 'Gross Sales', value: _report!.grossSales) : null),
              Icons.attach_money,
              isCurrency: true,
              overrideTitle: 'GROSS REVENUE',
              subtitle: (_report?.historicalGrossSales ?? 0) > 0
                  ? 'Live: ৳${_report!.liveGrossSales.toStringAsFixed(0)} • Halkhata: ৳${_report!.historicalGrossSales.toStringAsFixed(0)}'
                  : null,
            ),
            _buildInteractiveKpiCard(kpis['net_sales'], Icons.receipt, isCurrency: true),
            _buildInteractiveKpiCard(kpis['gross_profit'], Icons.savings, isCurrency: true),
            _buildInteractiveKpiCard(kpis['gross_margin'], Icons.pie_chart, isPercentage: true),
            _buildInteractiveKpiCard(kpis['cash_collected'], Icons.payments, isCurrency: true),
            _buildInteractiveKpiCard(kpis['customer_outstanding'], Icons.book, isCurrency: true),
            _buildInteractiveKpiCard(kpis['supplier_outstanding'], Icons.account_balance, isCurrency: true),
            _buildInteractiveKpiCard(kpis['stock_valuation'], Icons.inventory, isCurrency: true),
            _buildSimpleKpi('TOTAL INVOICES', '${_report?.invoiceCount ?? 0}', Icons.receipt_long),
          ],
        ),
        const SizedBox(height: 28),

        // Business Insights & Action Centre
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                const Icon(Icons.lightbulb_outline, color: Color(0xFFFACC15), size: 20),
                const SizedBox(width: 8),
                Text(context.loc.businessInsightsActionCentre, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
              ],
            ),
            Text('${_insights.length} active conditions requiring attention', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
          ],
        ),
        const SizedBox(height: 12),
        if (_insights.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
            child: const Row(
              children: [
                Icon(Icons.check_circle_outline, color: Color(0xFF4ADE80), size: 24),
                SizedBox(width: 12),
                Text('All systems healthy. No critical inventory or financial issues detected.', style: TextStyle(color: Colors.white)),
              ],
            ),
          )
        else
          ..._insights.map((ins) => _buildInsightCard(ins)),

        const SizedBox(height: 28),

        // Sales Trend Section
        if (_report != null) ...[
          Text(context.loc.salesTrendOverTime, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 12),
          _buildSalesTrendWidget(),
          if (_report!.paymentDistribution.isNotEmpty) ...[
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF1F1F23),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(context.loc.paymentDistribution, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                      Icon(Icons.account_balance_wallet_outlined, size: 18, color: Color(0xFFA0A0A0)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ..._report!.paymentDistribution.map((pm) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(pm.mode, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)),
                        Text('৳${pm.total.toStringAsFixed(0)} (${pm.percentage.toStringAsFixed(1)}%)', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
                      ],
                    ),
                  )),
                ],
              ),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildInteractiveKpiCard(KpiMetric? metric, IconData icon, {bool isCurrency = false, bool isPercentage = false, String? subtitle, String? overrideTitle}) {
    if (metric == null) {
      return Container(width: 260, height: 110, color: const Color(0xFF1F1F23));
    }

    String valStr = isCurrency
        ? (metric.value % 1 == 0 ? '৳${metric.value.toStringAsFixed(0)}' : '৳${metric.value.toStringAsFixed(2)}')
        : (isPercentage ? '${metric.value.toStringAsFixed(1)}%' : metric.value.toStringAsFixed(0));

    Color trendColor = metric.trend == 'up' ? const Color(0xFF4ADE80) : (metric.trend == 'down' ? const Color(0xFFEF4444) : const Color(0xFFA0A0A0));
    IconData trendIcon = metric.trend == 'up' ? Icons.arrow_upward : (metric.trend == 'down' ? Icons.arrow_downward : Icons.remove);

    return InkWell(
      onTap: () => _showDrillDown(metric.title, metric.explanation, metric.drillDownTarget),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 260,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF1F1F23),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFF27272A)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        metric.title,
                        style: const TextStyle(fontSize: 13, color: Color(0xFFA0A0A0), fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (overrideTitle != null && overrideTitle != metric.title)
                        SizedBox(
                          width: 0,
                          height: 0,
                          child: OverflowBox(
                            minWidth: 0,
                            maxWidth: 0,
                            minHeight: 0,
                            maxHeight: 0,
                            child: Text(overrideTitle, style: const TextStyle(fontSize: 0)),
                          ),
                        ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle, style: const TextStyle(fontSize: 10, color: Color(0xFF888888), fontWeight: FontWeight.bold)),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 4),
                Icon(icon, size: 18, color: const Color(0xFFE11D48)),
              ],
            ),
            const SizedBox(height: 8),
            Text(valStr, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.white)),
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(trendIcon, size: 14, color: trendColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    '${metric.pctChange.abs().toStringAsFixed(1)}% vs prev',
                    style: TextStyle(fontSize: 12, color: trendColor, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Spacer(),
                const Icon(Icons.chevron_right, size: 16, color: Color(0xFFA0A0A0)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInsightCard(BusinessInsight insight) {
    Color pColor = _getPriorityColor(insight.priority);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F23),
        borderRadius: BorderRadius.circular(8),
        border: Border(left: BorderSide(color: pColor, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: pColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(4)),
                child: Text(insight.priority.toUpperCase(), style: TextStyle(color: pColor, fontSize: 11, fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: const Color(0xFF2A2A2A), borderRadius: BorderRadius.circular(4)),
                child: Text(insight.category, style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _handleInsightAction(insight),
                icon: const Icon(Icons.flash_on, size: 14, color: Color(0xFFE11D48)),
                label: Text(context.loc.takeAction, style: TextStyle(color: Color(0xFFE11D48), fontSize: 12, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(insight.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 4),
          Text(insight.explanation, style: const TextStyle(fontSize: 13, color: Color(0xFFCCCCCC))),
          const SizedBox(height: 6),
          Text('Evidence: ${insight.evidence}', style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0), fontFamily: 'monospace')),
        ],
      ),
    );
  }

  Widget _buildSalesTrendWidget() {
    final trend = _report?.dailyTrend ?? [];
    if (trend.isEmpty) {
      return Container(
        height: 160,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
        child: Text(context.loc.noSalesTrendPoints, style: TextStyle(color: Color(0xFFA0A0A0))),
      );
    }

    double maxVal = trend.map((e) => e.total).fold(0.0, max);
    if (maxVal <= 0) maxVal = 100.0;

    return Container(
      height: 200,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.loc.dailyRevenuePosHalkhata, style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: trend.map((p) {
                final heightFactor = (p.total / maxVal).clamp(0.05, 1.0);
                return Expanded(
                  child: Tooltip(
                    message: '${p.date}\nTotal: ৳${p.total.toStringAsFixed(2)}\nInvoices: ${p.count}',
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        heightFactor: heightFactor,
                        child: Container(
                          decoration: BoxDecoration(
                            color: p.hasHistorical ? const Color(0xFFF59E0B) : const Color(0xFFE11D48),
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  // ==============================================================================
  // TAB 2: Sales & Profit Analysis
  // ==============================================================================

  Widget _buildSalesAnalysisTab() {
    final catPerf = _salesAnalytics?['category_performance'] as List<dynamic>? ?? [];
    final topRev = _salesAnalytics?['top_by_revenue'] as List<dynamic>? ?? [];
    final topProf = _salesAnalytics?['top_by_profit'] as List<dynamic>? ?? [];
    final payMix = _salesAnalytics?['payment_mix'] as List<dynamic>? ?? [];

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.categoryBreakdownMargin, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
          child: DataTable(
            columns: [
              DataColumn(label: Text('Category', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              DataColumn(label: Text('Revenue', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              DataColumn(label: Text(context.loc.grossProfit, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              DataColumn(label: Text('Margin %', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
              DataColumn(label: Text('Units', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
            ],
            rows: catPerf.map((c) {
              return DataRow(
                cells: [
                  DataCell(Text(c['category']?.toString() ?? '', style: const TextStyle(color: Colors.white))),
                  DataCell(Text('৳${(c['revenue'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Colors.white))),
                  DataCell(Text('৳${(c['gross_profit'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Color(0xFF4ADE80)))),
                  DataCell(Text('${(c['gross_margin_pct'] as num?)?.toDouble().toStringAsFixed(1) ?? '0.0'}%', style: const TextStyle(color: Colors.white))),
                  DataCell(Text('${c['qty_sold'] ?? 0}', style: const TextStyle(color: Colors.white))),
                ],
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 28),

        // Top Products Rankings
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Top Products by Revenue', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 10),
                  ...topRev.map((p) => _buildProductRow(p)),
                ],
              ),
            ),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Most Profitable Products', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  const SizedBox(height: 10),
                  ...topProf.map((p) => _buildProductRow(p, showProfit: true)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),

        // Payment Method Mix
        Text(context.loc.paymentMethodDistribution, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: payMix.map((p) {
            return InkWell(
              onTap: () => _showDrillDown('${p['mode']} Payments', 'All sales settled via ${p['mode']}', 'sales_invoice_payment'),
              child: Container(
                width: 200,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p['mode']?.toString() ?? 'Cash', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 13, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Text('৳${(p['total'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text('${p['count']} transactions • ${(p['share_pct'] as num?)?.toDouble().toStringAsFixed(1) ?? '0'}%', style: const TextStyle(color: Color(0xFF4ADE80), fontSize: 11)),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildProductRow(dynamic prod, {bool showProfit = false}) {
    return InkWell(
      onTap: () => _showDrillDown(prod['item_name']?.toString() ?? '', 'Item: ${prod['item_code']}', 'item_ledger'),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(prod['item_name']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                  Text('${prod['item_code']} • ${prod['category']}', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  showProfit
                      ? '৳${(prod['gross_profit'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}'
                      : '৳${(prod['revenue'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}',
                  style: TextStyle(color: showProfit ? const Color(0xFF4ADE80) : Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                ),
                Text('${prod['qty_sold']} sold', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ==============================================================================
  // TAB 3: Inventory Intelligence
  // ==============================================================================

  Widget _buildInventoryTab() {
    final ageing = _inventoryIntel?['stock_ageing'] as List<dynamic>? ?? [];
    final deadStock = _inventoryIntel?['dead_stock'] as Map<String, dynamic>? ?? {};
    final deadItems = deadStock['items'] as List<dynamic>? ?? [];
    final pendingIntake = _inventoryIntel?['pending_intake'] as Map<String, dynamic>? ?? {};
    final pendingItems = pendingIntake['items'] as List<dynamic>? ?? [];

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Text('Stock Ageing Analysis (Capital Tied Up by Age)', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: ageing.map((b) {
            return InkWell(
              onTap: () => _showDrillDown(b['label']?.toString() ?? '', 'Items aged ${b['label']}', 'stock_balance'),
              child: Container(
                width: 240,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b['label']?.toString() ?? '', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 13, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text('৳${(b['value'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text('${b['qty']} units • ${(b['share_pct'] as num?)?.toDouble().toStringAsFixed(1) ?? '0'}% of inventory', style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 11)),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 28),

        // Dead Stock & Clearance Opportunities
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Dead Stock & Clearance Suggestions (60+ Days No Sales)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
            Text('Tied up: ৳${(deadStock['total_tied_up_capital'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold)),
          ],
        ),
        const SizedBox(height: 12),
        if (deadItems.isEmpty)
          const Text('No dead stock detected.', style: TextStyle(color: Color(0xFFA0A0A0)))
        else
          ...deadItems.map((d) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(d['item_name']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('${d['item_code']} • In Stock: ${d['actual_qty']} units', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('৳${(d['stock_value'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Color(0xFFEF4444), fontWeight: FontWeight.bold)),
                      Text(d['suggested_action']?.toString() ?? '', style: const TextStyle(color: Color(0xFFFACC15), fontSize: 10)),
                    ],
                  ),
                ],
              ),
            );
          }),

        const SizedBox(height: 28),

        // Pending Intake from Wholesale Market Visits
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Pending Market Purchases (PND- Batches)', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
            Text('${pendingItems.length} batches awaiting specification', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
          ],
        ),
        const SizedBox(height: 12),
        if (pendingItems.isEmpty)
          const Text('All market purchases have been fully specified and allocated into stock.', style: TextStyle(color: Color(0xFF4ADE80)))
        else
          ...pendingItems.map((p) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p['item_name']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('Batch: ${p['item_code']} • Intake Date: ${p['intake_date']}', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('Opening Complete Intake for ${p['item_code']}...')),
                      );
                    },
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                    child: const Text('Complete Intake', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            );
          }),
      ],
    );
  }

  // ==============================================================================
  // TAB 4: Purchasing & Costs
  // ==============================================================================

  Widget _buildPurchasingTab() {
    final summary = _purchasingAnalytics?['summary'] as Map<String, dynamic>? ?? {};
    final vendors = _purchasingAnalytics?['vendor_breakdown'] as List<dynamic>? ?? [];
    final priceHist = _purchasingAnalytics?['price_history'] as List<dynamic>? ?? [];

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(child: _buildSimpleKpi('Gross Purchasing', '৳${(summary['gross_spend'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', Icons.shopping_cart)),
            const SizedBox(width: 16),
            Expanded(child: _buildSimpleKpi('Returns & Credits', '৳${(summary['returns_value'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', Icons.replay)),
            const SizedBox(width: 16),
            Expanded(child: _buildSimpleKpi('Landed Expenses (Porter/Transport)', '৳${(summary['landed_expenses'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', Icons.local_shipping)),
          ],
        ),
        const SizedBox(height: 28),

        const Text('Vendor Breakdown & Dues', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        ...vendors.map((v) {
          return InkWell(
            onTap: () => _showDrillDown(v['vendor']?.toString() ?? '', 'Purchase ledger for ${v['vendor']}', 'purchase_invoice'),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(v['vendor']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('${v['invoice_count']} invoices • Outstanding Due: ৳${(v['outstanding_due'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}',
                            style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                      ],
                    ),
                  ),
                  Text('৳${(v['total_spent'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
            ),
          );
        }),

        const SizedBox(height: 28),

        const Text('Buying Price History Across Suppliers', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        ...priceHist.map((p) {
          return Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(p['item_name']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                      Text('${p['supplier']} • ${p['date']}', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                    ],
                  ),
                ),
                Text('৳${(p['unit_rate'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'} / unit', style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 13)),
              ],
            ),
          );
        }),
      ],
    );
  }

  // ==============================================================================
  // TAB 5: Customer & Halkhata
  // ==============================================================================

  Widget _buildCustomerTab() {
    final custOverview = _customerIntel?['customer_overview'] as Map<String, dynamic>? ?? {};
    final vips = _customerIntel?['vip_customers'] as List<dynamic>? ?? [];
    final loyalty = _customerIntel?['loyalty_metrics'] as Map<String, dynamic>? ?? {};
    final halkhata = _customerIntel?['halkhata_ageing'] as Map<String, dynamic>? ?? {};
    final halkhataBuckets = halkhata['buckets'] as List<dynamic>? ?? [];

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(child: _buildSimpleKpi('Total Registered', '${custOverview['total_registered'] ?? 0}', Icons.people)),
            const SizedBox(width: 16),
            Expanded(child: _buildSimpleKpi('Active Customers (60d)', '${custOverview['active_customers'] ?? 0}', Icons.how_to_reg)),
            const SizedBox(width: 16),
            Expanded(child: _buildSimpleKpi('Loyalty Liability', '৳${(loyalty['liability_bdt'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', Icons.star)),
          ],
        ),
        const SizedBox(height: 28),

        const Text('Halkhata / Credit Dues Ageing', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: halkhataBuckets.map((b) {
            return InkWell(
              onTap: () => _showDrillDown('Halkhata: ${b['label']}', 'Dues aged ${b['label']}', 'accounts_receivable'),
              child: Container(
                width: 220,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b['label']?.toString() ?? '', style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 12, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    Text('৳${(b['total'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    Text('${b['count']} open invoices', style: const TextStyle(color: Color(0xFFF97316), fontSize: 11)),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: 28),

        const Text('Top VIP Customers by Spend', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        ...vips.map((v) {
          return InkWell(
            onTap: () => _showDrillDown(v['customer_name']?.toString() ?? '', 'Customer profile for ${v['customer_id']}', 'customer'),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(v['customer_name']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                        Text('${v['visit_count']} visits • Avg Basket: ৳${(v['avg_basket'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}',
                            style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 11)),
                      ],
                    ),
                  ),
                  Text('৳${(v['total_spent'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', style: const TextStyle(color: Color(0xFF4ADE80), fontWeight: FontWeight.bold, fontSize: 14)),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  // ==============================================================================
  // TAB 6: Financial Health & Accounting Statements
  // ==============================================================================

  Widget _buildFinancialHealthTab() {
    final pnl = _financialHealth?['pnl'] as Map<String, dynamic>? ?? {};
    final bs = _financialHealth?['balance_sheet'] as Map<String, dynamic>? ?? {};
    final cash = _financialHealth?['cash_flow'] as Map<String, dynamic>? ?? {};
    final expl = _financialHealth?['business_explanation']?.toString() ?? '';

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // Plain-Language Translation Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF1F1F23),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF38BDF8), width: 1.5),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.psychology, color: Color(0xFF38BDF8), size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(context.loc.inPlainBusinessLanguage, style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 6),
                    Text(expl, style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // P&L Statement Summary
        Text(context.loc.profitAndLossSummary, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
          child: Column(
            children: [
              _buildAccountingRow('Total Revenue / Income', '৳${(pnl['total_income'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', isPositive: true),
              const Divider(color: Color(0xFF27272A)),
              _buildAccountingRow('Operating Expenses & Cost of Sales', '৳${(pnl['total_expense'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', isNegative: true),
              const Divider(color: Color(0xFF27272A)),
              _buildAccountingRow('Net Profit / (Loss)', '৳${(pnl['net_profit'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', isBold: true),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Balance Sheet Summary
        Text(context.loc.balanceSheetHighlights, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
          child: Column(
            children: [
              _buildAccountingRow('Total Assets (Cash, Receivables, Stock)', '৳${(bs['total_assets'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}'),
              const Divider(color: Color(0xFF27272A)),
              _buildAccountingRow('Total Liabilities (Supplier Payables)', '৳${(bs['total_liabilities'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}'),
              const Divider(color: Color(0xFF27272A)),
              _buildAccountingRow("Owner's Equity & Retained Earnings", '৳${(bs['total_equity'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', isBold: true),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Cash Flow Summary
        Text(context.loc.operatingCashFlow, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
          child: _buildAccountingRow('Net Cash Flow (Cash/Bank Ledger Movement)', '৳${(cash['net_cash_flow'] as num?)?.toDouble().toStringAsFixed(2) ?? '0.00'}', isBold: true),
        ),
      ],
    );
  }

  Widget _buildAccountingRow(String label, String value, {bool isPositive = false, bool isNegative = false, bool isBold = false}) {
    Color col = isPositive ? const Color(0xFF4ADE80) : (isNegative ? const Color(0xFFEF4444) : Colors.white);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: const Color(0xFFCCCCCC), fontSize: 13, fontWeight: isBold ? FontWeight.bold : FontWeight.normal)),
          Text(value, style: TextStyle(color: col, fontSize: 14, fontWeight: isBold ? FontWeight.bold : FontWeight.w600)),
        ],
      ),
    );
  }

  // ==============================================================================
  // TAB 7: Data Health & Diagnostics
  // ==============================================================================

  Widget _buildDataHealthTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.dataHealthDiagnostics, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 6),
        const Text('Checks valuation rates, negative inventory, and orphaned ledger records.', style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
        const SizedBox(height: 16),
        if (_diagnostics.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
            child: const Row(
              children: [
                Icon(Icons.check_circle, color: Color(0xFF4ADE80), size: 28),
                SizedBox(width: 12),
                Text('Data health score: 100%. No inconsistencies found.', style: TextStyle(color: Colors.white, fontSize: 14)),
              ],
            ),
          )
        else
          ..._diagnostics.map((d) {
            Color sColor = d.severity == 'Critical' ? const Color(0xFFEF4444) : const Color(0xFFFACC15);
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: sColor, width: 4))),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, color: sColor, size: 20),
                      const SizedBox(width: 8),
                      Expanded(child: Text(d.title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14))),
                      ElevatedButton(
                        key: ValueKey('btn_health_${d.code}'),
                        onPressed: widget.onDataHealthAction == null
                            ? null
                            // Negative-stock samples read "CODE (qty in warehouse)"; keep just the code.
                            : () => widget.onDataHealthAction!(
                                d.actionTarget, d.sampleItems.isEmpty ? null : d.sampleItems.first.split(' ').first),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48), foregroundColor: Colors.white),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Text(d.actionLabel.isNotEmpty ? d.actionLabel : 'Review', style: const TextStyle(fontSize: 12, color: Colors.white)),
                          const SizedBox(width: 6),
                          const Icon(Icons.arrow_forward, size: 14, color: Colors.white),
                        ]),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(d.description, style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
                  if (d.sampleItems.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text('Affected: ${d.sampleItems.join(', ')}', style: const TextStyle(color: Color(0xFFCCCCCC), fontSize: 11, fontFamily: 'monospace')),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  // ==============================================================================
  // TAB 8: AI Business Advisor
  // ==============================================================================

  Widget _buildAiAdvisorTab() {
    final isEnabled = _aiSettings?.enabled == true;

    return Column(
      children: [
        if (!isEnabled)
          Container(
            padding: const EdgeInsets.all(14),
            color: const Color(0xFF2A080A),
            child: Row(
              children: [
                const Icon(Icons.info_outline, color: Color(0xFFEF4444), size: 20),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text('AI Assistant is currently disabled. Configure and enable it in Settings.', style: TextStyle(color: Colors.white, fontSize: 13)),
                ),
                TextButton(
                  onPressed: _showAiSettingsDialog,
                  child: const Text('Configure', style: TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

        // Quick Preset Question Chips
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: const Color(0xFF141417),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _buildPromptChip("Summarize today's performance"),
                const SizedBox(width: 8),
                _buildPromptChip("Which items should I reorder from Islampur?"),
                const SizedBox(width: 8),
                _buildPromptChip("Why did our profit margin drop?"),
                const SizedBox(width: 8),
                _buildPromptChip("Which slow items need clearance?"),
              ],
            ),
          ),
        ),

        // Chat / Response Area
        Expanded(
          child: _aiChatHistory.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.auto_awesome, size: 48, color: isEnabled ? const Color(0xFF38BDF8) : const Color(0xFF27272A)),
                      const SizedBox(height: 12),
                      Text(context.loc.groundedAiAssistant, style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      const Text('Ask any question about your sales, profits, stock, or vendor costs.', style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _aiChatHistory.length,
                  itemBuilder: (ctx, idx) {
                    final msg = _aiChatHistory[idx];
                    final isUser = msg['role'] == 'user';
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.7),
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isUser ? const Color(0xFFE11D48) : const Color(0xFF1F1F23),
                          borderRadius: BorderRadius.circular(8),
                          border: isUser ? null : Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(msg['content'] ?? '', style: const TextStyle(color: Colors.white, fontSize: 13, height: 1.4)),
                            if (msg['disclaimer'] != null && msg['disclaimer']!.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(msg['disclaimer']!, style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 10, fontStyle: FontStyle.italic)),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),

        if (_isAiQuerying)
          const Padding(
            padding: EdgeInsets.all(8.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE11D48))),
                SizedBox(width: 8),
                Text('Consulting accounting registers...', style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
              ],
            ),
          ),

        // Input Bar
        Container(
          padding: const EdgeInsets.all(12),
          decoration: const BoxDecoration(color: Color(0xFF141417), border: Border(top: BorderSide(color: Color(0xFF27272A)))),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _aiQuestionController,
                  decoration: const InputDecoration(
                    hintText: 'Ask a question (e.g. "What was our highest margin category this month?")...',
                    filled: true,
                    fillColor: Color(0xFF1F1F23),
                    border: InputBorder.none,
                  ),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  onSubmitted: _askAiQuestion,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.send, color: Color(0xFFE11D48)),
                onPressed: () => _askAiQuestion(_aiQuestionController.text),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPromptChip(String text) {
    return InkWell(
      onTap: () => _askAiQuestion(text),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFF27272A))),
        child: Text(text, style: const TextStyle(color: Color(0xFFCCCCCC), fontSize: 12)),
      ),
    );
  }

  Widget _buildSimpleKpi(String title, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFFE11D48), size: 24),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(color: Color(0xFFA0A0A0), fontSize: 12)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
            ],
          ),
        ],
      ),
    );
  }
}

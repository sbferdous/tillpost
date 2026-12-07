// Copyright (c) 2026, Tillpost and contributors
// Tillpost — Complete Money Management & Financial Operations Workstation

import 'package:flutter/material.dart';
import '../models/finance_model.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';

class MoneyScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;
  final VoidCallback? onNavigateToPurchasing;

  const MoneyScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.onNavigateToPurchasing,
  });

  @override
  State<MoneyScreen> createState() => _MoneyScreenState();
}

class _MoneyScreenState extends State<MoneyScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  bool _isLoading = false;
  String? _errorMessage;
  FinancialOverviewModel? _overview;
  final String _selectedPeriod = 'today';

  // Cashbook state
  List<CashbookTransaction> _cashbookTxns = [];
  bool _isLoadingCashbook = false;
  String? _cashbookAccountFilter;
  String _cashbookTypeFilter = 'all';
  final TextEditingController _cashbookSearchCtrl = TextEditingController();

  // Cash Reconciliation state
  final TextEditingController _openingCashController = TextEditingController(text: '0');
  final TextEditingController _cashOutController = TextEditingController(text: '0');
  final TextEditingController _countedCashController = TextEditingController(text: '');
  CashReconciliationModel? _reconciliation;
  bool _isReconciling = false;
  String? _reconciliationError;
  List<CashSessionModel> _sessions = [];
  bool _isLoadingSessions = false;

  // Expenses state
  List<Map<String, String>> _expenseAccounts = [];
  bool _isLoadingExpenses = false;
  List<ExpenseVoucherModel> _vouchers = [];
  bool _isLoadingVouchers = false;

  // Recurring & Budgets state
  List<RecurringObligationModel> _obligations = [];
  List<BudgetModel> _budgets = [];
  bool _isLoadingRecurring = false;

  // Loans state
  List<LoanRecordModel> _loans = [];
  bool _isLoadingLoans = false;

  // Expense Policy
  Map<String, dynamic>? _expensePolicy;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 11, vsync: this);
    _loadAllData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _cashbookSearchCtrl.dispose();
    _openingCashController.dispose();
    _cashOutController.dispose();
    _countedCashController.dispose();
    super.dispose();
  }

  Future<void> _loadAllData() async {
    await Future.wait([
      _loadFinance(),
      _loadExpenseAccounts(),
      _fetchReconciliation(),
      _loadCashbook(),
      _loadExpenseVouchers(),
      _loadCashSessions(),
      _loadRecurringAndBudgets(),
      _loadLoans(),
      _loadPolicy(),
    ]);
  }

  Future<void> _loadFinance() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final res = await widget.apiService.getFinancialOverview(period: _selectedPeriod);
      if (mounted) {
        setState(() {
          _overview = res;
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

  Future<void> _loadExpenseAccounts() async {
    setState(() => _isLoadingExpenses = true);
    try {
      final accounts = await widget.apiService.getExpenseAccounts();
      if (mounted) {
        setState(() {
          _expenseAccounts = accounts;
          _isLoadingExpenses = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingExpenses = false);
    }
  }

  Future<void> _fetchReconciliation() async {
    setState(() {
      _isReconciling = true;
      _reconciliationError = null;
    });

    final opening = double.tryParse(_openingCashController.text.trim()) ?? 0.0;
    final cashOut = double.tryParse(_cashOutController.text.trim()) ?? 0.0;
    final countedText = _countedCashController.text.trim();
    final counted = countedText.isNotEmpty ? double.tryParse(countedText) : null;

    try {
      final recon = await widget.apiService.getCashReconciliation(
        openingCash: opening,
        cashOut: cashOut,
        countedCash: counted,
      );
      if (mounted) {
        setState(() {
          _reconciliation = recon;
          _isReconciling = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _reconciliationError = e.toString().replaceAll('Exception: ', '');
          _isReconciling = false;
        });
      }
    }
  }

  Future<void> _loadCashbook() async {
    setState(() => _isLoadingCashbook = true);
    try {
      final res = await widget.apiService.getCashbook(
        account: _cashbookAccountFilter,
        typeFilter: _cashbookTypeFilter == 'all' ? null : _cashbookTypeFilter,
        search: _cashbookSearchCtrl.text.trim().isNotEmpty ? _cashbookSearchCtrl.text.trim() : null,
      );
      if (mounted) {
        final rawList = res['transactions'];
        final List<CashbookTransaction> txns = [];
        if (rawList is List) {
          for (final item in rawList) {
            if (item is CashbookTransaction) {
              txns.add(item);
            } else if (item is Map<String, dynamic>) {
              txns.add(CashbookTransaction.fromJson(item));
            }
          }
        }
        setState(() {
          _cashbookTxns = txns;
          _isLoadingCashbook = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingCashbook = false);
    }
  }

  Future<void> _loadExpenseVouchers() async {
    setState(() => _isLoadingVouchers = true);
    try {
      final res = await widget.apiService.getExpenseVouchers();
      if (mounted) {
        setState(() {
          _vouchers = res;
          _isLoadingVouchers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingVouchers = false);
    }
  }

  Future<void> _loadCashSessions() async {
    setState(() => _isLoadingSessions = true);
    try {
      final res = await widget.apiService.getCashSessions();
      if (mounted) {
        setState(() {
          _sessions = res;
          _isLoadingSessions = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingSessions = false);
    }
  }

  Future<void> _loadRecurringAndBudgets() async {
    setState(() => _isLoadingRecurring = true);
    try {
      final obList = await widget.apiService.getRecurringObligations();
      final bgList = await widget.apiService.getBudgets();
      if (mounted) {
        setState(() {
          _obligations = obList;
          _budgets = bgList;
          _isLoadingRecurring = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingRecurring = false);
    }
  }

  Future<void> _loadLoans() async {
    setState(() => _isLoadingLoans = true);
    try {
      final res = await widget.apiService.getLoanRecords();
      if (mounted) {
        setState(() {
          _loans = res;
          _isLoadingLoans = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingLoans = false);
    }
  }

  Future<void> _loadPolicy() async {
    try {
      final res = await widget.apiService.getExpensePolicy();
      if (mounted) {
        setState(() => _expensePolicy = res['policy'] as Map<String, dynamic>?);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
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
                    : _overview == null
                        ? const Center(child: Text('No financial data available.', style: TextStyle(color: Color(0xFFA0A0A0))))
                        : TabBarView(
                            controller: _tabController,
                            children: [
                              _buildOverviewTab(),
                              _buildCashbookTab(),
                              _buildCashReconciliationTab(),
                              _buildExpensesTab(),
                              _buildReceiveAndPayTab(),
                              _buildTransfersTab(),
                              _buildAccountVerificationTab(),
                              _buildLoansAndEquityTab(),
                              _buildRecurringAndBudgetsTab(),
                              _buildPurchasingPayablesTab(),
                              _buildPolicyAndControlsTab(),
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
                const Icon(Icons.account_balance_wallet, color: Color(0xFFE11D48), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.loc.moneyOps,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                      Text(
                        isBn
                            ? 'ইআরপিনেক্সট চার্ট অব অ্যাকাউন্টস ও সাধারণ খতিয়ান'
                            : 'Direct ERPNext Chart of Accounts • Balanced GL Entry Audit',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.onReturnHome != null) ...[
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                  label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                const SizedBox(width: 10),
              ],
              IconButton(
                icon: const Icon(Icons.flash_on, size: 20, color: Color(0xFFFBBF24)),
                tooltip: isBn ? 'দ্রুত আর্থিক লেনদেন' : 'Quick Financial Actions',
                onPressed: _showQuickActionModal,
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: const Icon(Icons.refresh, size: 20, color: Color(0xFFA0A0A0)),
                tooltip: context.loc.refresh,
                onPressed: _loadAllData,
              ),
            ],
          ),
        ],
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
        indicatorWeight: 3,
        labelColor: Colors.white,
        unselectedLabelColor: const Color(0xFFA0A0A0),
        tabs: [
          Tab(icon: const Icon(Icons.dashboard_outlined, size: 16), text: context.loc.tabOverviewInsights),
          Tab(icon: const Icon(Icons.menu_book, size: 16), text: context.loc.tabCashbook),
          Tab(icon: const Icon(Icons.point_of_sale, size: 16), text: context.loc.tabReconciliation),
          Tab(icon: const Icon(Icons.receipt_outlined, size: 16), text: context.loc.tabExpenses),
          Tab(icon: const Icon(Icons.swap_vert, size: 16), text: context.loc.tabReceivePay),
          Tab(icon: const Icon(Icons.compare_arrows, size: 16), text: context.loc.tabTransfers),
          Tab(icon: const Icon(Icons.verified_outlined, size: 16), text: context.loc.tabVerification),
          Tab(icon: const Icon(Icons.credit_score, size: 16), text: context.loc.tabLoansCapital),
          Tab(icon: const Icon(Icons.event_repeat, size: 16), text: context.loc.tabBudgets),
          Tab(icon: const Icon(Icons.shopping_bag_outlined, size: 16), text: context.loc.tabPayables),
          Tab(icon: const Icon(Icons.policy_outlined, size: 16), text: context.loc.tabPolicyControls),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 0: FINANCIAL OVERVIEW
  // ==========================================
  Widget _buildOverviewTab() {
    final o = _overview!;
    final c = o.canonicalAccounts;
    final f = o.flow;
    final pa = o.pendingAttention;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        // Pending Attention Banner if alerts exist
        if (pa.pendingExpensesCount > 0 || pa.pendingCardSettlementsAmount > 0 || pa.upcomingPayablesCount > 0)
          Container(
            margin: const EdgeInsets.only(bottom: 20),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF2A1C0A),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFBBF24)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: Color(0xFFFBBF24), size: 20),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Attention Required: ${pa.pendingExpensesCount} pending expense vouchers (৳${pa.pendingExpensesAmount.toStringAsFixed(0)}), '
                    '৳${pa.pendingCardSettlementsAmount.toStringAsFixed(0)} pending card clearing, '
                    '${pa.upcomingPayablesCount} supplier bills due (৳${pa.upcomingPayablesAmount.toStringAsFixed(0)}).',
                    style: const TextStyle(fontSize: 13, color: Color(0xFFFDE68A)),
                  ),
                ),
                TextButton(
                  onPressed: () => _tabController.animateTo(3),
                  child: Text(context.loc.reviewVouchers, style: TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          ),

        // KPI Balances Row 1: Liquid Assets & Working Capital
        Row(
          children: [
            Expanded(
              child: _buildKpiCard(
                'TOTAL LIQUID ASSETS',
                '৳${o.totalLiquid.toStringAsFixed(0)}',
                Icons.account_balance,
                const Color(0xFF34D399),
                subtitle: 'Cash + Bank + Wallets (excl. clearing)',
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'CASH IN TILLS / SAFE',
                '৳${o.totalCash.toStringAsFixed(0)}',
                Icons.payments_outlined,
                const Color(0xFF60A5FA),
                subtitle: '${o.cashAccounts.length} Cash Accounts',
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'BANK & WALLETS',
                '৳${(o.totalBank + o.totalWallets).toStringAsFixed(0)}',
                Icons.phone_android,
                const Color(0xFF38BDF8),
                subtitle: 'Bank ৳${o.totalBank.toStringAsFixed(0)} | Wallets ৳${o.totalWallets.toStringAsFixed(0)}',
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'NET RECEIVABLES',
                '৳${o.totalReceivable.toStringAsFixed(0)}',
                Icons.call_received,
                const Color(0xFFA78BFA),
                subtitle: 'Customer balances',
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // KPI Balances Row 2: Liabilities & Procurement
        Row(
          children: [
            Expanded(
              child: _buildKpiCard(
                'ACCOUNTS PAYABLE',
                '৳${o.totalPayable.toStringAsFixed(0)}',
                Icons.call_made,
                const Color(0xFFFBBF24),
                subtitle: 'Supplier liabilities',
                onTap: () => _tabController.animateTo(9),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'TOTAL LOANS / BORROWINGS',
                '৳${o.totalLoans.toStringAsFixed(0)}',
                Icons.credit_score,
                const Color(0xFFEF4444),
                subtitle: 'Financing liabilities',
                onTap: () => _tabController.animateTo(7),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'PERIOD PROCUREMENT',
                '৳${((o.purchasingSummary['total_purchases'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)}',
                Icons.shopping_bag_outlined,
                const Color(0xFFF43F5E),
                subtitle: '${o.purchasingSummary['invoice_count'] ?? 0} purchase orders',
                onTap: () => _tabController.animateTo(9),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: _buildKpiCard(
                'CURRENT WORKING CAPITAL',
                '৳${(o.totalLiquid + o.totalReceivable - o.totalPayable - o.totalLoans).toStringAsFixed(0)}',
                Icons.trending_up,
                const Color(0xFF10B981),
                subtitle: 'Liquid + Rec - Payables',
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // 6 Canonical Accounts Quick Strip
        Container(
          padding: const EdgeInsets.all(18),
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
                  Text(context.loc.chartOfAccounts, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text('Available Liquid: ৳${c.totalAvailable.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: _buildMiniAccountCard('Shop Cash', '৳${c.shopCash.toStringAsFixed(0)}', Icons.money, const Color(0xFF34D399))),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMiniAccountCard('Petty Cash', '৳${c.pettyCash.toStringAsFixed(0)}', Icons.attach_money, const Color(0xFF60A5FA))),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMiniAccountCard('Shop Bank', '৳${c.bank.toStringAsFixed(0)}', Icons.account_balance, const Color(0xFF38BDF8))),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMiniAccountCard('bKash Wallet', '৳${c.bkash.toStringAsFixed(0)}', Icons.phone_android, const Color(0xFFE11D48))),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMiniAccountCard('Nagad Wallet', '৳${c.nagad.toStringAsFixed(0)}', Icons.phone_android, const Color(0xFFF97316))),
                  const SizedBox(width: 10),
                  Expanded(child: _buildMiniAccountCard('Card Clearing', '৳${c.cardSettlement.toStringAsFixed(0)}', Icons.credit_card, const Color(0xFFFBBF24), isClearing: true)),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Money Flow & Delta Strip
        Container(
          padding: const EdgeInsets.all(18),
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
                  Text(context.loc.moneyFlowBreakdown, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(
                    f.inTrend == 'up' ? '▲ ${f.inPct.toStringAsFixed(1)}% vs prev' : f.inTrend == 'down' ? '▼ ${f.inPct.toStringAsFixed(1)}% vs prev' : 'Stable Flow',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: f.inTrend == 'up' ? const Color(0xFF34D399) : f.inTrend == 'down' ? const Color(0xFFEF4444) : const Color(0xFFA0A0A0),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: _buildFlowItem('Total Money In', '৳${f.moneyIn.toStringAsFixed(0)}', const Color(0xFF34D399))),
                  Expanded(child: _buildFlowItem('Total Money Out', '৳${f.moneyOut.toStringAsFixed(0)}', const Color(0xFFEF4444))),
                  Expanded(child: _buildFlowItem('Net Period Flow', '৳${f.netFlow.toStringAsFixed(0)}', f.netFlow >= 0 ? const Color(0xFF34D399) : const Color(0xFFEF4444))),
                  Expanded(child: _buildFlowItem('Direct Expenses', '৳${f.directExpenses.toStringAsFixed(0)}', const Color(0xFFFBBF24))),
                  Expanded(child: _buildFlowItem('Supplier Settlements', '৳${f.supplierSettlements.toStringAsFixed(0)}', const Color(0xFFF43F5E))),
                  Expanded(child: _buildFlowItem('Customer Collections', '৳${f.customerCollections.toStringAsFixed(0)}', const Color(0xFFA78BFA))),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),

        // 2-Column: Accounts Breakdown + Recent GL Entries
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left: Asset Accounts Breakdown
            Expanded(
              flex: 2,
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
                    Text(context.loc.liquidAccountsBreakdown, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 16),
                    if (o.cashAccounts.isEmpty && o.bankAccounts.isEmpty && o.walletAccounts.isEmpty)
                      const Text('No accounts found.', style: TextStyle(color: Color(0xFF666666)))
                    else ...[
                      if (o.cashAccounts.isNotEmpty) ...[
                        Text(context.loc.cashAccountsUpper, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0))),
                        const SizedBox(height: 6),
                        ...o.cashAccounts.map((a) => _buildAccountItem(a, Icons.money)),
                        const SizedBox(height: 12),
                      ],
                      if (o.bankAccounts.isNotEmpty) ...[
                        Text(context.loc.bankAccountsUpper, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0))),
                        const SizedBox(height: 6),
                        ...o.bankAccounts.map((a) => _buildAccountItem(a, Icons.account_balance)),
                        const SizedBox(height: 12),
                      ],
                      if (o.walletAccounts.isNotEmpty) ...[
                        Text(context.loc.digitalWalletsUpper, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0))),
                        const SizedBox(height: 6),
                        ...o.walletAccounts.map((a) => _buildAccountItem(a, Icons.phone_android)),
                      ],
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right: Recent General Ledger Transactions
            Expanded(
              flex: 3,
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
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(context.loc.recentGlEntries, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        Text('${o.recentGlEntries.length} entries', style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (o.recentGlEntries.isEmpty)
                      Text(context.loc.noGlEntriesFound, style: TextStyle(color: Color(0xFF666666)))
                    else
                      ...o.recentGlEntries.take(10).map((gl) => _buildGlRow(gl)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // TAB 1: CASHBOOK (UNIFIED TRANSACTION REGISTER)
  // ==========================================
  Widget _buildCashbookTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.loc.unifiedCashbookTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(context.loc.cashbookSubtitle, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton.icon(
                  onPressed: _exportCashbook,
                  icon: const Icon(Icons.download, size: 16, color: Colors.white),
                  label: Text(context.loc.exportCsv, style: TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _loadCashbook,
                  icon: const Icon(Icons.refresh, size: 16, color: Colors.white),
                  label: const Text('Refresh', style: TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Filters bar
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Row(
            children: [
              // Search field
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _cashbookSearchCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    hintText: context.loc.searchCashbookHint,
                    hintStyle: TextStyle(color: Color(0xFF666666), fontSize: 13),
                    isDense: true,
                    border: InputBorder.none,
                    icon: Icon(Icons.search, size: 18, color: Color(0xFFA0A0A0)),
                  ),
                  onSubmitted: (_) => _loadCashbook(),
                ),
              ),
              const VerticalDivider(color: Color(0xFF27272A), width: 24),

              // Account Filter
              DropdownButton<String?>(
                value: _cashbookAccountFilter,
                hint: Text(context.loc.allAccounts, style: TextStyle(color: Color(0xFFA0A0A0), fontSize: 13)),
                dropdownColor: const Color(0xFF242424),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                underline: const SizedBox(),
                items: [
                  DropdownMenuItem(value: null, child: Text(context.loc.allAccounts)),
                  const DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                  const DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                  const DropdownMenuItem(value: 'bKash Wallet - DS', child: Text('bKash Wallet - DS')),
                  const DropdownMenuItem(value: 'Nagad Wallet - DS', child: Text('Nagad Wallet - DS')),
                  const DropdownMenuItem(value: 'Petty Cash - DS', child: Text('Petty Cash - DS')),
                  const DropdownMenuItem(value: 'Card Settlement - DS', child: Text('Card Settlement - DS')),
                ],
                onChanged: (val) {
                  setState(() => _cashbookAccountFilter = val);
                  _loadCashbook();
                },
              ),
              const SizedBox(width: 16),

              // Type Filter (All, In, Out)
              DropdownButton<String>(
                value: _cashbookTypeFilter,
                dropdownColor: const Color(0xFF242424),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                underline: SizedBox(),
                items: [
                  DropdownMenuItem(value: 'all', child: Text('All Types')),
                  DropdownMenuItem(value: 'in', child: Text(context.loc.moneyIn)),
                  DropdownMenuItem(value: 'out', child: Text(context.loc.moneyOut)),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _cashbookTypeFilter = val);
                    _loadCashbook();
                  }
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Cashbook table
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: _isLoadingCashbook
              ? const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator(color: Color(0xFFE11D48))))
              : _cashbookTxns.isEmpty
                  ? Padding(padding: EdgeInsets.all(32), child: Center(child: Text(context.loc.noCashbookEntries, style: TextStyle(color: Color(0xFF888888)))))
                  : Column(
                      children: [
                        // Table header
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF27272A)))),
                          child: Row(
                            children: [
                              SizedBox(width: 90, child: Text('DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0)))),
                              SizedBox(width: 130, child: Text(context.loc.tableAccount, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0)))),
                              SizedBox(width: 130, child: Text(context.loc.tableVoucher, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0)))),
                              Expanded(child: Text(context.loc.tableRemarks, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0)))),
                              SizedBox(width: 100, child: Text(context.loc.tableIn, textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF34D399)))),
                              SizedBox(width: 100, child: Text(context.loc.tableOut, textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFEF4444)))),
                              SizedBox(width: 120, child: Text(context.loc.tableRunningBal, textAlign: TextAlign.right, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF60A5FA)))),
                            ],
                          ),
                        ),
                        ..._cashbookTxns.map((tx) => _buildCashbookRow(tx)),
                      ],
                    ),
        ),
      ],
    );
  }

  Widget _buildCashbookRow(CashbookTransaction tx) {
    final isIn = tx.type == 'in';
    return InkWell(
      onTap: () => _showTransactionDetail(tx),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
        child: Row(
          children: [
            SizedBox(width: 90, child: Text(tx.postingDate, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0)))),
            SizedBox(width: 130, child: Text(tx.account.replaceAll(' - DS', ''), overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white, fontWeight: FontWeight.w500))),
            SizedBox(
              width: 130,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tx.voucherType, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
                  Text(tx.voucherNo, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white)),
                ],
              ),
            ),
            Expanded(child: Text(tx.remarks.isEmpty ? '—' : tx.remarks, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFCCCCCC)))),
            SizedBox(
              width: 100,
              child: Text(
                isIn ? '৳${tx.amount.toStringAsFixed(0)}' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF34D399)),
              ),
            ),
            SizedBox(
              width: 100,
              child: Text(
                !isIn ? '৳${tx.amount.toStringAsFixed(0)}' : '—',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFFEF4444)),
              ),
            ),
            SizedBox(
              width: 120,
              child: Text(
                '৳${tx.runningBalance.toStringAsFixed(0)}',
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF60A5FA)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==========================================
  // TAB 2: CASH DESK RECONCILIATION
  // ==========================================
  Widget _buildCashReconciliationTab() {
    final r = _reconciliation;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Icon(Icons.point_of_sale, color: Color(0xFFE11D48), size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(context.loc.cashDeskReconTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Colors.white)),
                              Text(context.loc.cashDeskReconSubtitle, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ElevatedButton.icon(
                        onPressed: _showDenominationCalculator,
                        icon: const Icon(Icons.calculate, size: 16, color: Colors.white),
                        label: Text(context.loc.denominations, style: TextStyle(color: Colors.white)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: _isReconciling ? null : _fetchReconciliation,
                        icon: _isReconciling
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.calculate_outlined, size: 16, color: Colors.white),
                        label: Text(context.loc.recalculateTill, style: TextStyle(color: Colors.white)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Inputs Row: Opening Cash, Cash Drops, Counted Cash
              Row(
                children: [
                  Expanded(
                    child: _buildTextField(
                      controller: _openingCashController,
                      label: 'Opening Till Cash (৳)',
                      hint: '0.00',
                      onChanged: (_) => _fetchReconciliation(),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildTextField(
                      controller: _cashOutController,
                      label: 'Cash Drops / Payouts (৳)',
                      hint: '0.00',
                      onChanged: (_) => _fetchReconciliation(),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildTextField(
                      controller: _countedCashController,
                      label: 'Physical Counted Cash (৳)',
                      hint: 'Enter actual till count',
                      onChanged: (_) => _fetchReconciliation(),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              if (_reconciliationError != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B0D0D),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFEF4444)),
                  ),
                  child: Text(_reconciliationError!, style: const TextStyle(color: Color(0xFFEF4444))),
                )
              else if (r != null) ...[
                // Reconciliation Results Grid
                Row(
                  children: [
                    Expanded(child: _buildReconBox('Opening Float', '৳${r.openingCash.toStringAsFixed(0)}', const Color(0xFFCCCCCC))),
                    const SizedBox(width: 12),
                    Expanded(child: _buildReconBox('+ Cash Received', '৳${r.cashReceived.toStringAsFixed(0)}', const Color(0xFF34D399))),
                    const SizedBox(width: 12),
                    Expanded(child: _buildReconBox('- Cash Drops/Out', '৳${(r.cashPayouts + r.cashRemoved).toStringAsFixed(0)}', const Color(0xFFF87171))),
                    const SizedBox(width: 12),
                    Expanded(child: _buildReconBox('= Expected In Till', '৳${r.expectedCash.toStringAsFixed(0)}', const Color(0xFF60A5FA))),
                  ],
                ),
                const SizedBox(height: 20),

                // Physical Count & Variance Status Banner
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: r.difference == 0.0
                        ? const Color(0xFF0C241B)
                        : r.difference > 0
                            ? const Color(0xFF1E2838)
                            : const Color(0xFF2E090B),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: r.difference == 0.0
                          ? const Color(0xFF059669)
                          : r.difference > 0
                              ? const Color(0xFF3B82F6)
                              : const Color(0xFFDC2626),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              r.difference == 0.0
                                  ? Icons.check_circle_outline
                                  : r.difference > 0
                                      ? Icons.info_outline
                                      : Icons.warning_amber_rounded,
                              size: 28,
                              color: r.difference == 0.0
                                  ? const Color(0xFF34D399)
                                  : r.difference > 0
                                      ? const Color(0xFF60A5FA)
                                      : const Color(0xFFF87171),
                            ),
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'STATUS: ${r.status.toUpperCase()}',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: r.difference == 0.0
                                          ? const Color(0xFFA7F3D0)
                                          : r.difference > 0
                                              ? const Color(0xFFBFDBFE)
                                              : const Color(0xFFFECACA),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    r.countedCash == null
                                        ? 'Enter physical till count above to compute shortage or surplus.'
                                        : r.difference == 0.0
                                            ? 'Physical till cash matches ERPNext expected cash balance perfectly.'
                                            : r.difference > 0
                                                ? 'Over-cash detected in drawer (+৳${r.difference.toStringAsFixed(0)} surplus).'
                                                : 'Cash shortage in till (-৳${(-r.difference).toStringAsFixed(0)} deficit). Investigate unrecorded transactions.',
                                    style: const TextStyle(fontSize: 13, color: Color(0xFFD1D5DB)),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (r.countedCash != null)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'VARIANCE: ${r.difference >= 0 ? '+' : ''}৳${r.difference.toStringAsFixed(0)}',
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: r.difference == 0.0
                                    ? const Color(0xFF34D399)
                                    : r.difference > 0
                                        ? const Color(0xFF60A5FA)
                                        : const Color(0xFFF87171),
                              ),
                            ),
                            Text('Counted: ৳${r.countedCash!.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 24),

        // Cash Register Sessions Management
        Container(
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(context.loc.cashRegisterShiftsTitle, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  Row(
                    children: [
                      ElevatedButton.icon(
                        onPressed: _showOpenRegisterDialog,
                        icon: const Icon(Icons.lock_open, size: 14, color: Colors.white),
                        label: Text(context.loc.openShift, style: TextStyle(color: Colors.white, fontSize: 12)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _showCloseRegisterDialog,
                        icon: const Icon(Icons.lock, size: 14, color: Colors.white),
                        label: Text(context.loc.closeShift, style: TextStyle(color: Colors.white, fontSize: 12)),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_isLoadingSessions)
                const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              else if (_sessions.isEmpty)
                Text(context.loc.noCashRegisterSessions, style: TextStyle(color: Color(0xFF666666)))
              else
                ..._sessions.take(5).map((s) => _buildSessionRow(s)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSessionRow(CashSessionModel s) {
    final isOpen = s.status == 'Open';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(isOpen ? Icons.lock_open : Icons.lock, size: 16, color: isOpen ? const Color(0xFF34D399) : const Color(0xFFA0A0A0)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${s.name} (${s.cashRegister})', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                      Text('Op: ${s.operator} • Opened: ${s.openedAt}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Opening: ৳${s.openingBalance.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: Color(0xFFCCCCCC))),
              const SizedBox(width: 16),
              if (!isOpen) ...[
                Text('Counted: ৳${s.countedClosing.toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, color: Colors.white)),
                const SizedBox(width: 16),
                Text(
                  'Diff: ${s.difference >= 0 ? '+' : ''}৳${s.difference.toStringAsFixed(0)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: s.difference == 0 ? const Color(0xFF34D399) : const Color(0xFFEF4444),
                  ),
                ),
              ] else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFF0C241B), borderRadius: BorderRadius.circular(4), border: Border.all(color: const Color(0xFF34D399))),
                  child: Text(context.loc.activeShiftBadge, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 3: OPERATIONAL EXPENSES
  // ==========================================
  Widget _buildExpensesTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.loc.operationalExpensesTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(context.loc.operationalExpensesSubtitle, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: _showRecordExpenseDialog,
              icon: const Icon(Icons.add, size: 16, color: Colors.white),
              label: Text(context.loc.recordExpenseMoney, style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Expense Vouchers List (Pending Approvals)
        Container(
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(context.loc.expenseVouchersApprovals, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  TextButton.icon(
                    onPressed: _loadExpenseVouchers,
                    icon: const Icon(Icons.refresh, size: 14, color: Color(0xFFA0A0A0)),
                    label: const Text('Refresh', style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (_isLoadingVouchers)
                const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              else if (_vouchers.isEmpty)
                Text(context.loc.noPendingVouchers, style: TextStyle(color: Color(0xFF666666)))
              else
                ..._vouchers.map((v) => _buildVoucherRow(v)),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Available Expense Categories in Chart of Accounts
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.expenseAccountsTitle, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 14),
              if (_isLoadingExpenses)
                const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              else if (_expenseAccounts.isEmpty)
                Text(context.loc.noExpenseAccounts, style: TextStyle(color: Color(0xFF666666)))
              else
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: _expenseAccounts.map((ea) {
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1F23),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.receipt_long, size: 14, color: Color(0xFFFBBF24)),
                          const SizedBox(width: 8),
                          Text(ea['name'] ?? '', style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w500)),
                          const SizedBox(width: 6),
                          Text('(${ea['account']})', style: const TextStyle(fontSize: 11, color: Color(0xFF888888))),
                        ],
                      ),
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Recent Expense Transactions
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.recentLedgerExpenses, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 14),
              if (_overview?.recentGlEntries.isEmpty ?? true)
                Text(context.loc.noExpenseEntries, style: TextStyle(color: Color(0xFF666666)))
              else
                ..._overview!.recentGlEntries
                    .where((e) => e.debit > 0 && (e.account.toLowerCase().contains('expense') || e.voucherType == 'Journal Entry'))
                    .take(8)
                    .map((gl) => _buildGlRow(gl)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVoucherRow(ExpenseVoucherModel v) {
    final isPending = v.status == 'Pending Approval';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(
                  isPending ? Icons.hourglass_top : Icons.receipt,
                  size: 18,
                  color: isPending ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${v.expenseCategory} • ৳${v.amount.toStringAsFixed(0)}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                      Text('${v.description.isEmpty ? 'No remarks' : v.description} • Paid via ${v.modeOfPayment} by ${v.recordedBy}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: isPending ? const Color(0xFF2A1C0A) : const Color(0xFF0C241B),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: isPending ? const Color(0xFFFBBF24) : const Color(0xFF34D399)),
                ),
                child: Text(v.status.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isPending ? const Color(0xFFFBBF24) : const Color(0xFF34D399))),
              ),
              if (isPending) ...[
                const SizedBox(width: 10),
                IconButton(
                  icon: const Icon(Icons.check, size: 18, color: Color(0xFF34D399)),
                  tooltip: 'Approve Voucher',
                  onPressed: () => _approveVoucher(v.name),
                ),
                IconButton(
                  icon: const Icon(Icons.close, size: 18, color: Color(0xFFEF4444)),
                  tooltip: 'Reject Voucher',
                  onPressed: () => _rejectVoucher(v.name),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 4: RECEIVE & PAY (CUSTOMER COLLECTIONS & SUPPLIER SETTLEMENTS)
  // ==========================================
  Widget _buildReceiveAndPayTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.receiveAndPayTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(context.loc.receiveAndPaySubtitle, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 20),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left: Customer Collection (Receive)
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
                        const Icon(Icons.call_received, color: Color(0xFF34D399), size: 20),
                        const SizedBox(width: 10),
                        Text(context.loc.customerDueCollectionTitle, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(context.loc.customerDueCollectionSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _showCustomerCollectionDialog,
                      icon: const Icon(Icons.payments, size: 16, color: Colors.white),
                      label: Text(context.loc.recordCustomerPayment, style: TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right: Supplier Settlement (Pay)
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
                        const Icon(Icons.call_made, color: Color(0xFFFBBF24), size: 20),
                        const SizedBox(width: 10),
                        Text(context.loc.supplierBillSettlementTitle, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(context.loc.supplierBillSettlementSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _showSupplierSettlementDialog,
                      icon: const Icon(Icons.send_and_archive, size: 16, color: Colors.white),
                      label: Text(context.loc.paySupplierBill, style: TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // Non-POS Other Income Panel
        Container(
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
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(context.loc.nonPosOtherIncome, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                  ElevatedButton.icon(
                    onPressed: _showOtherIncomeDialog,
                    icon: const Icon(Icons.add_circle_outline, size: 16, color: Colors.white),
                    label: Text(context.loc.recordOtherIncome, style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(context.loc.otherIncomeSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 5: TRANSFERS & SETTLEMENTS
  // ==========================================
  Widget _buildTransfersTab() {
    final c = _overview?.canonicalAccounts ?? const CanonicalAccountsModel();

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.internalTransfersTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(context.loc.internalTransfersSubtitle, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 20),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left: Internal Transfers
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
                    Text(context.loc.internalAccountTransfer, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                    const SizedBox(height: 8),
                    Text(context.loc.internalTransferSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _showTransferDialog,
                      icon: const Icon(Icons.compare_arrows, size: 16, color: Colors.white),
                      label: Text(context.loc.newAccountTransfer, style: TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right: Card Clearing Batch Settlement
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
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(context.loc.cardSettlementBatchTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: const Color(0xFF2A1C0A), borderRadius: BorderRadius.circular(4), border: Border.all(color: const Color(0xFFFBBF24))),
                          child: Text('Uncleared: ৳${c.cardSettlement.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(context.loc.cardSettlementSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: c.cardSettlement > 0 ? _showCardSettlementDialog : null,
                      icon: const Icon(Icons.credit_card, size: 16, color: Colors.white),
                      label: Text(context.loc.settleCardBatch, style: TextStyle(color: Colors.white)),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ==========================================
  // TAB 6: ACCOUNT VERIFICATION & RECONCILIATION
  // ==========================================
  Widget _buildAccountVerificationTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.loc.bankWalletVerificationTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(context.loc.bankWalletVerificationSubtitle, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            ElevatedButton.icon(
              onPressed: _showReconciliationDialog,
              icon: const Icon(Icons.fact_check, size: 16, color: Colors.white),
              label: Text(context.loc.reconcileStatement, style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            ),
          ],
        ),
        const SizedBox(height: 20),

        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.activeAccountBookBalances, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 14),
              _buildVerificationAccountRow('Shop Bank - DS', _overview?.canonicalAccounts.bank ?? 0.0, Icons.account_balance),
              _buildVerificationAccountRow('bKash Wallet - DS', _overview?.canonicalAccounts.bkash ?? 0.0, Icons.phone_android),
              _buildVerificationAccountRow('Nagad Wallet - DS', _overview?.canonicalAccounts.nagad ?? 0.0, Icons.phone_android),
              _buildVerificationAccountRow('Petty Cash - DS', _overview?.canonicalAccounts.pettyCash ?? 0.0, Icons.payments),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVerificationAccountRow(String account, double balance, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(icon, size: 18, color: const Color(0xFF60A5FA)),
                const SizedBox(width: 12),
                Expanded(child: Text(account, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white))),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Book Balance: ৳${balance.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
              const SizedBox(width: 16),
              OutlinedButton(
                onPressed: () => _showReconciliationDialogFor(account, balance),
                style: OutlinedButton.styleFrom(side: const BorderSide(color: Color(0xFF444444))),
                child: Text(context.loc.verifyStatement, style: TextStyle(fontSize: 11, color: Colors.white)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 7: LOANS & EQUITY (OWNER CAPITAL / DRAWINGS)
  // ==========================================
  Widget _buildLoansAndEquityTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.loc.loansFinancingEquityTitle, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(context.loc.loansFinancingEquitySubtitle, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton.icon(
                  onPressed: _showOwnerMoneyDialog,
                  icon: const Icon(Icons.person, size: 16, color: Colors.white),
                  label: Text(context.loc.ownerCapitalDrawings, style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6)),
                ),
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: _showLoanEmiDialog,
                  icon: const Icon(Icons.payment, size: 16, color: Colors.white),
                  label: Text(context.loc.payLoanEmi, style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 20),

        // Loans List
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.activeLoansBorrowings, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 14),
              if (_isLoadingLoans)
                const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              else if (_loans.isEmpty)
                Text(context.loc.noActiveLoans, style: TextStyle(color: Color(0xFF666666)))
              else
                ..._loans.map((l) => _buildLoanCard(l)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLoanCard(LoanRecordModel l) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF27272A))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${l.loanTitle} (${l.lender})', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                const SizedBox(height: 4),
                Text('Principal: ৳${l.principalAmount.toStringAsFixed(0)} • Monthly EMI: ৳${l.monthlyEmi.toStringAsFixed(0)}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('Outstanding: ৳${l.outstandingPrincipal.toStringAsFixed(0)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFFEF4444))),
              Text('Total Interest Paid: ৳${l.totalInterestPaid.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
            ],
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 8: RECURRING & BUDGETS
  // ==========================================
  Widget _buildRecurringAndBudgetsTab() {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.recurringBudgetsTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(context.loc.recurringBudgetsSubtitle, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 20),

        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Left: Recurring Obligations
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
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(context.loc.recurringObligations, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: _showAddObligationDialog,
                          icon: const Icon(Icons.add, size: 14, color: Colors.white),
                          label: const Text('Add', style: TextStyle(fontSize: 12, color: Colors.white)),
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (_isLoadingRecurring)
                      const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                    else if (_obligations.isEmpty)
                      Text(context.loc.noRecurringObligations, style: TextStyle(color: Color(0xFF666666)))
                    else
                      ..._obligations.map((o) => _buildObligationRow(o)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 20),

            // Right: Budgets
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
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(context.loc.monthlyCategoryBudgets, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: _showAddBudgetDialog,
                          icon: const Icon(Icons.add, size: 14, color: Colors.white),
                          label: Text(context.loc.setBudget, style: TextStyle(fontSize: 12, color: Colors.white)),
                          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (_budgets.isEmpty)
                      Text(context.loc.noBudgetCaps, style: TextStyle(color: Color(0xFF666666)))
                    else
                      ..._budgets.map((b) => _buildBudgetRow(b)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildObligationRow(RecurringObligationModel o) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(o.title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                Text('Due: Day ${o.dayOfMonth} (${o.frequency}) • Resp: ${(o.responsiblePerson?.isEmpty ?? true) ? 'Shop' : o.responsiblePerson}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text('৳${o.amount.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFFFBBF24))),
        ],
      ),
    );
  }

  Widget _buildBudgetRow(BudgetModel b) {
    final pct = (b.pctUsed / 100.0).clamp(0.0, 1.0);
    final isOver = b.actualSpent > b.monthlyBudget;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(b.category, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
              ),
              const SizedBox(width: 8),
              Text(
                '৳${b.actualSpent.toStringAsFixed(0)} / ৳${b.monthlyBudget.toStringAsFixed(0)} (${b.pctUsed.toStringAsFixed(0)}%)',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isOver ? const Color(0xFFEF4444) : const Color(0xFF34D399)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: pct,
            backgroundColor: const Color(0xFF222222),
            valueColor: AlwaysStoppedAnimation<Color>(isOver ? const Color(0xFFEF4444) : const Color(0xFF10B981)),
          ),
        ],
      ),
    );
  }

  // ==========================================
  // TAB 9: PURCHASING PAYABLES
  // ==========================================
  Widget _buildPurchasingPayablesTab() {
    final o = _overview!;
    final pSum = o.purchasingSummary;

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.purchasingPayablesTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(context.loc.purchasingPayablesSubtitle, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 20),

        Row(
          children: [
            Expanded(
              child: _buildKpiCard(
                'TOTAL PURCHASING SPEND',
                '৳${((pSum['total_purchases'] as num?)?.toDouble() ?? 0.0).toStringAsFixed(0)}',
                Icons.shopping_bag_outlined,
                const Color(0xFFF43F5E),
                subtitle: '${pSum['invoice_count'] ?? 0} Purchase Invoices',
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _buildKpiCard(
                'OUTSTANDING TRADE PAYABLES',
                '৳${o.totalPayable.toStringAsFixed(0)}',
                Icons.receipt_long,
                const Color(0xFFFBBF24),
                subtitle: 'Unpaid supplier invoices',
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),

        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.procurementIntegration, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 8),
              Text(context.loc.procurementIntegrationDesc,
                style: TextStyle(fontSize: 13, color: Color(0xFFA0A0A0), height: 1.4),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: widget.onNavigateToPurchasing ?? widget.onReturnHome,
                icon: const Icon(Icons.arrow_forward, size: 16, color: Colors.white),
                label: Text(context.loc.openPurchasingModule, style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ==========================================
  // TAB 10: POLICY & SETTINGS
  // ==========================================
  Widget _buildPolicyAndControlsTab() {
    final pol = _expensePolicy ?? {};
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(context.loc.financialControlsTitle, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
        Text(context.loc.financialControlsSubtitle, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 20),

        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.expenseApprovalLimits, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 14),
              _buildPolicySettingRow('Staff Self-Approval Limit', '৳${(pol['staff_max_self_approval'] ?? 500)}', 'Expenses below this limit auto-approve on submission.'),
              _buildPolicySettingRow('Manager Approval Limit', '৳${(pol['manager_max_approval'] ?? 5000)}', 'Expenses above this require Master approval.'),
              _buildPolicySettingRow('Receipt Attachment Threshold', '৳${(pol['require_receipt_threshold'] ?? 1000)}', 'Vouchers above this require physical receipt photo.'),
              _buildPolicySettingRow('Mandatory Approval Categories', '${pol['mandatory_approval_categories'] ?? 'Shop Rent, Salary, Repairs'}', 'Categories that ALWAYS require manager sign-off regardless of amount.'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPolicySettingRow(String title, String value, String desc) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF222222)))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                Text(desc, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF38BDF8))),
        ],
      ),
    );
  }

  // ==========================================
  // SHARED WIDGETS & DIALOGS
  // ==========================================
  Widget _buildKpiCard(String label, String value, IconData icon, Color color, {String? subtitle, VoidCallback? onTap}) {
    final card = Container(
      padding: const EdgeInsets.all(18),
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
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA0A0A0), letterSpacing: 0.5),
                ),
              ),
              const SizedBox(width: 4),
              Icon(icon, size: 16, color: color),
            ],
          ),
          const SizedBox(height: 8),
          Text(value, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color)),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(
              subtitle,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(fontSize: 11, color: Color(0xFF888888)),
            ),
          ],
        ],
      ),
    );

    if (onTap != null) {
      return InkWell(onTap: onTap, borderRadius: BorderRadius.circular(10), child: card);
    }
    return card;
  }

  Widget _buildMiniAccountCard(String title, String balance, IconData icon, Color color, {bool isClearing = false}) {
    return Container(
      padding: const EdgeInsets.all(12),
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
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 6),
              Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0)))),
            ],
          ),
          const SizedBox(height: 6),
          Text(balance, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
          if (isClearing)
            const Text('(Clearing)', style: TextStyle(fontSize: 9, color: Color(0xFF888888))),
        ],
      ),
    );
  }

  Widget _buildFlowItem(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 4),
        Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _buildAccountItem(FinancialAccountItem acc, IconData icon) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(icon, size: 16, color: const Color(0xFFA0A0A0)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(acc.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
                      Text('${acc.account} • ${acc.type}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text('৳${acc.balance.toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
        ],
      ),
    );
  }

  Widget _buildGlRow(GlEntryItem gl) {
    final isDebit = gl.debit > 0;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(6)),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(gl.account, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Colors.white)),
                Text('${gl.postingDate} • ${gl.voucherType} ${gl.voucherNo}', style: const TextStyle(fontSize: 10, color: Color(0xFF888888))),
              ],
            ),
          ),
          Text(
            isDebit ? '+৳${gl.debit.toStringAsFixed(0)}' : '-৳${gl.credit.toStringAsFixed(0)}',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDebit ? const Color(0xFF34D399) : const Color(0xFFEF4444)),
          ),
        ],
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    ValueChanged<String>? onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFFA0A0A0))),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: Color(0xFF666666)),
            prefixText: '৳ ',
            prefixStyle: const TextStyle(color: Colors.white),
            filled: true,
            fillColor: const Color(0xFF1F1F23),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
          ),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildReconBox(String title, String value, Color color) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF27272A))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 11, color: Color(0xFFA0A0A0))),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  // ==========================================
  // MODALS & DIALOG ACTIONS
  // ==========================================
  void _showQuickActionModal() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F1F23),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.quickFinancialActions, style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  _buildQuickActionButton(Icons.receipt_long, 'Record Expense', const Color(0xFFEF4444), () {
                    Navigator.pop(ctx);
                    _showRecordExpenseDialog();
                  }),
                  _buildQuickActionButton(Icons.call_received, 'Collect Due', const Color(0xFF34D399), () {
                    Navigator.pop(ctx);
                    _showCustomerCollectionDialog();
                  }),
                  _buildQuickActionButton(Icons.call_made, 'Pay Supplier', const Color(0xFFFBBF24), () {
                    Navigator.pop(ctx);
                    _showSupplierSettlementDialog();
                  }),
                  _buildQuickActionButton(Icons.compare_arrows, 'Transfer Money', const Color(0xFF38BDF8), () {
                    Navigator.pop(ctx);
                    _showTransferDialog();
                  }),
                  _buildQuickActionButton(Icons.attach_money, 'Other Income', const Color(0xFF10B981), () {
                    Navigator.pop(ctx);
                    _showOtherIncomeDialog();
                  }),
                  _buildQuickActionButton(Icons.person, 'Owner Capital', const Color(0xFF8B5CF6), () {
                    Navigator.pop(ctx);
                    _showOwnerMoneyDialog();
                  }),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuickActionButton(IconData icon, String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 140,
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
        decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFF27272A))),
        child: Column(
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(height: 8),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
          ],
        ),
      ),
    );
  }

  void _showRecordExpenseDialog() {
    final rootContext = context;
    final amountCtrl = TextEditingController();
    final remarksCtrl = TextEditingController();
    String? selectedAccount = _expenseAccounts.isNotEmpty ? _expenseAccounts.first['account'] : null;
    String selectedMode = 'Cash';
    bool isSubmitting = false;
    String? dialogError;

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFF27272A))),
              title: Row(
                children: [
                  Icon(Icons.add_card, color: Color(0xFFE11D48), size: 20),
                  SizedBox(width: 10),
                  Text(context.loc.recordStoreExpense, style: TextStyle(color: Colors.white, fontSize: 16)),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (dialogError != null) ...[
                      Text(dialogError!, style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12)),
                      const SizedBox(height: 12),
                    ],
                    Text(context.loc.expenseCategoryAccount, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: selectedAccount,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF141414),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                      items: _expenseAccounts.map((ea) {
                        return DropdownMenuItem(value: ea['account'], child: Text('${ea['name']} (${ea['account']})'));
                      }).toList(),
                      onChanged: (val) => setDialogState(() => selectedAccount = val),
                    ),
                    const SizedBox(height: 14),
                    const Text('Amount (৳)', style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: '0.00',
                        hintStyle: const TextStyle(color: Color(0xFF666666)),
                        prefixText: '৳ ',
                        prefixStyle: const TextStyle(color: Colors.white),
                        filled: true,
                        fillColor: const Color(0xFF141414),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(context.loc.paidVia, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<String>(
                      initialValue: selectedMode,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF141414),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                      items: [
                        DropdownMenuItem(value: 'Cash', child: Text(context.loc.cashTill)),
                        DropdownMenuItem(value: 'Shop Bank', child: Text('Shop Bank')),
                        DropdownMenuItem(value: 'bKash', child: Text('bKash Wallet')),
                        DropdownMenuItem(value: 'Nagad', child: Text('Nagad Wallet')),
                        DropdownMenuItem(value: 'Petty Cash', child: Text('Petty Cash')),
                      ],
                      onChanged: (val) => setDialogState(() => selectedMode = val ?? 'Cash'),
                    ),
                    const SizedBox(height: 14),
                    Text(context.loc.remarksMemo, style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                    const SizedBox(height: 6),
                    TextField(
                      controller: remarksCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: context.loc.expenseRemarksHint,
                        hintStyle: const TextStyle(color: Color(0xFF666666)),
                        filled: true,
                        fillColor: const Color(0xFF141414),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel', style: TextStyle(color: Color(0xFFA0A0A0))),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amount = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amount <= 0) {
                            setDialogState(() => dialogError = 'Please enter a valid amount greater than 0.');
                            return;
                          }
                          if (selectedAccount == null) {
                            setDialogState(() => dialogError = 'Please select an expense account.');
                            return;
                          }

                          setDialogState(() {
                            isSubmitting = true;
                            dialogError = null;
                          });

                          try {
                            await widget.apiService.recordExpense(
                              expenseAccount: selectedAccount!,
                              amount: amount,
                              modeOfPayment: selectedMode,
                              remarks: remarksCtrl.text.trim().isNotEmpty ? remarksCtrl.text.trim() : null,
                            );
                            if (dialogCtx.mounted) {
                              Navigator.of(dialogCtx).pop();
                            }
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(
                                const SnackBar(content: Text('Expense recorded successfully in ERPNext General Ledger.')),
                              );
                            }
                            if (mounted) {
                              _loadAllData();
                            }
                          } catch (e) {
                            setDialogState(() {
                              dialogError = e.toString().replaceAll('Exception: ', '');
                              isSubmitting = false;
                            });
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                  child: isSubmitting
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(context.loc.submitExpense, style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCustomerCollectionDialog() {
    final rootContext = context;
    final customerCtrl = TextEditingController(text: 'Walk-In Customer');
    final amountCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    String selectedMode = 'Cash';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Text(context.loc.collectCustomerDue, style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: customerCtrl, style: TextStyle(color: Colors.white), decoration: InputDecoration(labelText: context.loc.customerNameLabel)),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedMode,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      items: const [
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                        DropdownMenuItem(value: 'Shop Bank', child: Text('Shop Bank')),
                        DropdownMenuItem(value: 'bKash', child: Text('bKash')),
                        DropdownMenuItem(value: 'Nagad', child: Text('Nagad')),
                      ],
                      onChanged: (val) => setDialogState(() => selectedMode = val ?? 'Cash'),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: refCtrl, style: TextStyle(color: Colors.white), decoration: InputDecoration(labelText: context.loc.refInvoicePhone)),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amt <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordCustomerCollection(
                              customer: customerCtrl.text.trim(),
                              amount: amt,
                              modeOfPayment: selectedMode,
                              referenceNo: refCtrl.text.trim().isNotEmpty ? refCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Payment Entry (Receive) recorded.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF059669)),
                  child: Text(context.loc.recordCollection, style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showSupplierSettlementDialog() {
    final rootContext = context;
    final supplierCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final refCtrl = TextEditingController();
    String selectedMode = 'Cash';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Pay Supplier Bill (Payable)', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: supplierCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Supplier Name')),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: selectedMode,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      items: const [
                        DropdownMenuItem(value: 'Cash', child: Text('Cash')),
                        DropdownMenuItem(value: 'Shop Bank', child: Text('Shop Bank')),
                      ],
                      onChanged: (val) => setDialogState(() => selectedMode = val ?? 'Cash'),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: refCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Memo / Purchase Invoice No')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amt <= 0 || supplierCtrl.text.trim().isEmpty) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordSupplierSettlement(
                              supplier: supplierCtrl.text.trim(),
                              amount: amt,
                              modeOfPayment: selectedMode,
                              referenceNo: refCtrl.text.trim().isNotEmpty ? refCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Payment Entry (Pay) recorded.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                  child: const Text('Record Payment', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showTransferDialog() {
    final rootContext = context;
    String fromAcc = 'Cash - DS';
    String toAcc = 'Shop Bank - DS';
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Text(context.loc.internalAccountTransfer, style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: fromAcc,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'From Account'),
                      items: const [
                        DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                        DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                        DropdownMenuItem(value: 'bKash Wallet - DS', child: Text('bKash Wallet - DS')),
                        DropdownMenuItem(value: 'Nagad Wallet - DS', child: Text('Nagad Wallet - DS')),
                        DropdownMenuItem(value: 'Petty Cash - DS', child: Text('Petty Cash - DS')),
                      ],
                      onChanged: (val) => setDialogState(() => fromAcc = val!),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: toAcc,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'To Account'),
                      items: const [
                        DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                        DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                        DropdownMenuItem(value: 'bKash Wallet - DS', child: Text('bKash Wallet - DS')),
                        DropdownMenuItem(value: 'Nagad Wallet - DS', child: Text('Nagad Wallet - DS')),
                        DropdownMenuItem(value: 'Petty Cash - DS', child: Text('Petty Cash - DS')),
                      ],
                      onChanged: (val) => setDialogState(() => toAcc = val!),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    TextField(controller: descCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Transfer Purpose / Note')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amt <= 0 || fromAcc == toAcc) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordAccountTransfer(
                              fromAccount: fromAcc,
                              toAccount: toAcc,
                              amount: amt,
                              description: descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Account transfer Journal Entry recorded.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                  child: const Text('Execute Transfer', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCardSettlementDialog() {
    final rootContext = context;
    final c = _overview?.canonicalAccounts ?? const CanonicalAccountsModel();
    final batchCtrl = TextEditingController(text: c.cardSettlement.toStringAsFixed(0));
    final feeCtrl = TextEditingController(text: '0.00');
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Settle POS Card Batch to Bank', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: batchCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Total Batch Amount (৳)')),
                    const SizedBox(height: 12),
                    TextField(controller: feeCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'MDR / Bank Fee Deducted (৳)')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final batch = double.tryParse(batchCtrl.text.trim()) ?? 0.0;
                          final fee = double.tryParse(feeCtrl.text.trim()) ?? 0.0;
                          if (batch <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.settleCardBatch(
                              batchAmount: batch,
                              processingFee: fee,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Card settlement cleared to Shop Bank.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFD97706)),
                  child: const Text('Settle Batch', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showOtherIncomeDialog() {
    final rootContext = context;
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    String account = 'Cash - DS';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Record Non-POS Other Income', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: titleCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Income Source (e.g. Scrap Carton Sale, Commission)')),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: account,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'Deposited Into'),
                      items: const [
                        DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                        DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                        DropdownMenuItem(value: 'bKash Wallet - DS', child: Text('bKash Wallet - DS')),
                        DropdownMenuItem(value: 'Nagad Wallet - DS', child: Text('Nagad Wallet - DS')),
                      ],
                      onChanged: (val) => setDialogState(() => account = val!),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amt <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordOtherIncome(
                              sourceTitle: titleCtrl.text.trim(),
                              amount: amt,
                              receivingAccount: account,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Other income recorded to Indirect Income.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                  child: const Text('Save Income', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showOwnerMoneyDialog() {
    final rootContext = context;
    String type = 'Capital Contribution';
    final amountCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String account = 'Shop Bank - DS';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Text(context.loc.ownerCapitalDrawings, style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: type,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      items: const [
                        DropdownMenuItem(value: 'Capital Contribution', child: Text('Capital Contribution (+ Equity)')),
                        DropdownMenuItem(value: 'Owner Drawing', child: Text('Owner Withdrawal / Drawing (- Equity)')),
                      ],
                      onChanged: (val) => setDialogState(() => type = val!),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: account,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'Account Involved'),
                      items: const [
                        DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                        DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                      ],
                      onChanged: (val) => setDialogState(() => account = val!),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: descCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Description / Purpose')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          if (amt <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordOwnerMoney(
                              transactionType: type,
                              amount: amt,
                              account: account,
                              description: descCtrl.text.trim().isNotEmpty ? descCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Owner equity transaction recorded in General Ledger.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF8B5CF6)),
                  child: const Text('Post Equity Entry', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showLoanEmiDialog() {
    final rootContext = context;
    final loanTitleCtrl = TextEditingController(text: 'Bank Term Loan');
    final principalCtrl = TextEditingController();
    final interestCtrl = TextEditingController();
    String paidFrom = 'Shop Bank - DS';
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Pay Loan EMI (Principal vs Interest)', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: loanTitleCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Loan Title / Facility')),
                    const SizedBox(height: 12),
                    TextField(controller: principalCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Principal Reduction (৳)')),
                    const SizedBox(height: 12),
                    TextField(controller: interestCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Interest Expense (৳)')),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: paidFrom,
                      dropdownColor: const Color(0xFF2A2A2A),
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(labelText: 'Paid From Account'),
                      items: const [
                        DropdownMenuItem(value: 'Shop Bank - DS', child: Text('Shop Bank - DS')),
                        DropdownMenuItem(value: 'Cash - DS', child: Text('Cash - DS')),
                      ],
                      onChanged: (val) => setDialogState(() => paidFrom = val!),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final princ = double.tryParse(principalCtrl.text.trim()) ?? 0.0;
                          final intr = double.tryParse(interestCtrl.text.trim()) ?? 0.0;
                          if (princ <= 0 && intr <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.recordLoanEmi(
                              loanRecord: loanTitleCtrl.text.trim(),
                              principalAmount: princ,
                              interestAmount: intr,
                              paidFromAccount: paidFrom,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Loan EMI split posted successfully.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                  child: const Text('Post Loan EMI', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showOpenRegisterDialog() {
    final rootContext = context;
    final floatCtrl = TextEditingController(text: '1000');
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Open Cash Register Shift', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: floatCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Opening Cash Float (৳)')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final fl = double.tryParse(floatCtrl.text.trim()) ?? 0.0;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.openCashSession(
                              openingBalance: fl,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Cash register shift opened.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                  child: const Text('Start Shift', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showCloseRegisterDialog() {
    final rootContext = context;
    final countedCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Close Cash Register Shift', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: countedCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Counted Closing Cash (৳)')),
                    const SizedBox(height: 12),
                    TextField(controller: reasonCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Discrepancy Explanation (if any)')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final cnt = double.tryParse(countedCtrl.text.trim()) ?? 0.0;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.closeCashSession(
                              countedClosing: cnt,
                              discrepancyReason: reasonCtrl.text.trim().isNotEmpty ? reasonCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Cash register shift closed.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
                  child: const Text('Close & Finalize', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showDenominationCalculator() {
    final Map<int, TextEditingController> noteCtrls = {
      1000: TextEditingController(text: '0'),
      500: TextEditingController(text: '0'),
      200: TextEditingController(text: '0'),
      100: TextEditingController(text: '0'),
      50: TextEditingController(text: '0'),
      20: TextEditingController(text: '0'),
      10: TextEditingController(text: '0'),
      5: TextEditingController(text: '0'),
      2: TextEditingController(text: '0'),
      1: TextEditingController(text: '0'),
    };

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            double total = 0.0;
            noteCtrls.forEach((denom, ctrl) {
              final count = int.tryParse(ctrl.text.trim()) ?? 0;
              total += denom * count;
            });

            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Taka Denomination Calculator', style: TextStyle(color: Colors.white, fontSize: 16)),
                  Text('Total: ৳${total.toStringAsFixed(0)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF34D399))),
                ],
              ),
              content: SizedBox(
                width: 420,
                height: 400,
                child: ListView(
                  children: noteCtrls.entries.map((entry) {
                    final denom = entry.key;
                    final ctrl = entry.value;
                    final count = int.tryParse(ctrl.text.trim()) ?? 0;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          SizedBox(width: 80, child: Text('৳$denom note', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold))),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: ctrl,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white),
                              decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
                              onChanged: (_) => setDialogState(() {}),
                            ),
                          ),
                          const SizedBox(width: 16),
                          SizedBox(width: 90, child: Text('= ৳${(denom * count)}', textAlign: TextAlign.right, style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold))),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () {
                    _countedCashController.text = total.toStringAsFixed(0);
                    _fetchReconciliation();
                    Navigator.pop(ctx);
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                  child: const Text('Apply to Counted Cash', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showReconciliationDialog() {
    _showReconciliationDialogFor('Shop Bank - DS', _overview?.canonicalAccounts.bank ?? 0.0);
  }

  void _showReconciliationDialogFor(String account, double bookBalance) {
    final rootContext = context;
    final dateCtrl = TextEditingController(text: DateTime.now().toIso8601String().split('T')[0]);
    final stmtBalanceCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final stmtBal = double.tryParse(stmtBalanceCtrl.text.trim()) ?? bookBalance;
            final diff = stmtBal - bookBalance;

            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Text('Reconcile $account', style: const TextStyle(color: Colors.white, fontSize: 16)),
              content: SizedBox(
                width: 380,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: dateCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Statement Date (YYYY-MM-DD)')),
                    const SizedBox(height: 12),
                    TextField(
                      controller: stmtBalanceCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(labelText: 'Statement Ending Balance (৳)', hintText: bookBalance.toStringAsFixed(0)),
                      onChanged: (_) => setDialogState(() {}),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(6)),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Variance / Difference:', style: TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
                          Text('${diff >= 0 ? '+' : ''}৳${diff.toStringAsFixed(0)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: diff == 0 ? const Color(0xFF34D399) : const Color(0xFFEF4444))),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(controller: notesCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Verification Notes')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final bal = double.tryParse(stmtBalanceCtrl.text.trim()) ?? bookBalance;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.reconcileAccount(
                              account: account,
                              statementDate: dateCtrl.text.trim(),
                              statementBalance: bal,
                              notes: notesCtrl.text.trim().isNotEmpty ? notesCtrl.text.trim() : null,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(const SnackBar(content: Text('Account reconciliation record logged.')));
                            }
                            _loadAllData();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                  child: const Text('Save Reconciliation', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddObligationDialog() {
    final rootContext = context;
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final dayCtrl = TextEditingController(text: '1');
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Add Recurring Obligation', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: titleCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Obligation Title (e.g. Shop Rent)')),
                    const SizedBox(height: 12),
                    TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Amount (৳)')),
                    const SizedBox(height: 12),
                    TextField(controller: dayCtrl, keyboardType: TextInputType.number, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Due Day of Month (1-31)')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final amt = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                          final day = int.tryParse(dayCtrl.text.trim()) ?? 1;
                          if (amt <= 0 || titleCtrl.text.trim().isEmpty) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.createRecurringObligation(
                              title: titleCtrl.text.trim(),
                              amount: amt,
                              dayOfMonth: day,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            _loadRecurringAndBudgets();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                  child: const Text('Add Obligation', style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showAddBudgetDialog() {
    final rootContext = context;
    final catCtrl = TextEditingController(text: 'Store Tea & Snacks');
    final budgetCtrl = TextEditingController();
    bool isSubmitting = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: const Text('Set Monthly Budget Cap', style: TextStyle(color: Colors.white)),
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(controller: catCtrl, style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Category / Department')),
                    const SizedBox(height: 12),
                    TextField(controller: budgetCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), style: const TextStyle(color: Colors.white), decoration: const InputDecoration(labelText: 'Monthly Budget (৳)')),
                  ],
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          final bgt = double.tryParse(budgetCtrl.text.trim()) ?? 0.0;
                          if (bgt <= 0) return;
                          setDialogState(() => isSubmitting = true);
                          try {
                            await widget.apiService.setBudget(
                              category: catCtrl.text.trim(),
                              monthlyBudget: bgt,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            _loadRecurringAndBudgets();
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (rootContext.mounted) {
                              ScaffoldMessenger.of(rootContext).showSnackBar(SnackBar(content: Text('Error: $e')));
                            }
                          }
                        },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                  child: Text(context.loc.setBudget, style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _approveVoucher(String name) async {
    try {
      await widget.apiService.approveExpenseVoucher(voucherName: name);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Voucher $name approved.')));
      _loadExpenseVouchers();
      _loadFinance();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Approval failed: $e')));
    }
  }

  Future<void> _rejectVoucher(String name) async {
    try {
      await widget.apiService.rejectExpenseVoucher(voucherName: name);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Voucher $name rejected.')));
      _loadExpenseVouchers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Rejection failed: $e')));
    }
  }

  Future<void> _exportCashbook() async {
    try {
      final csv = await widget.apiService.exportCashbookCsv(
        account: _cashbookAccountFilter,
      );
      if (mounted) {
        showDialog(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: const Color(0xFF1F1F23),
            title: const Text('Cashbook CSV Export', style: TextStyle(color: Colors.white)),
            content: SizedBox(
              width: 500,
              height: 300,
              child: SingleChildScrollView(
                child: SelectableText(csv, style: const TextStyle(color: Color(0xFFCCCCCC), fontFamily: 'monospace', fontSize: 11)),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            ],
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Export failed: $e')));
    }
  }

  void _showTransactionDetail(CashbookTransaction tx) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('Voucher: ${tx.voucherNo}', style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildDetailRow('Voucher Type', tx.voucherType),
            _buildDetailRow('Posting Date', tx.postingDate),
            _buildDetailRow('Account', tx.account),
            _buildDetailRow('Flow Type', tx.type.toUpperCase()),
            _buildDetailRow('Amount', '৳${tx.amount.toStringAsFixed(0)}'),
            _buildDetailRow('Running Balance', '৳${tx.runningBalance.toStringAsFixed(0)}'),
            _buildDetailRow('Narration / Remarks', tx.remarks.isEmpty ? '—' : tx.remarks),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Dismiss')),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFFA0A0A0))),
          Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
        ],
      ),
    );
  }
}

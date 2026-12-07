// Tillpost Money — the simple, human view of the shop's money. One screen for the PC and the phone:
// Overview (charts), Accounts (cash, banks, wallets), Activity, Bills & budgets, and one "+ Add" sheet.
// The full accountant view (registers, approvals, loans, card batches, policy) stays in MoneyScreen ("Advanced").

import '../../utils/guarded.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/finance_model.dart';
import '../../services/localization_service.dart';
import '../../services/money_widget.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import '../mobile/mobile_theme.dart';
import 'halkhata_screen.dart';

part 'money_accounts.dart';
part 'money_design.dart';
part 'money_pages.dart';

String _t(String en, String bn) => LocalizationService().isBangla ? bn : en;

/// ৳ 1,25,000 (Bangladeshi grouping, no paisa).
String tk(double v) => '${v < 0 ? '−' : ''}৳ ${formatBdAmountText(v.abs().toStringAsFixed(0))}';

Color get _green => Zinc.ok;
Color get _red => Zinc.error;
Color get _amber => Zinc.warn;
Color get _blue => Zinc.info;

/// Everyday spending categories; each becomes its own expense account the first time it's used.
const expenseCategories = <(String, String, IconData)>[
  ('Shop Rent', 'দোকান ভাড়া', Icons.store_outlined),
  ('Electricity', 'বিদ্যুৎ', Icons.bolt_outlined),
  ('Staff Salary', 'কর্মচারী বেতন', Icons.badge_outlined),
  ('Tea & Food', 'চা-নাস্তা', Icons.local_cafe_outlined),
  ('Transport', 'যাতায়াত', Icons.directions_bus_outlined),
  ('Packaging', 'প্যাকেজিং', Icons.inventory_2_outlined),
  ('Internet & Phone', 'ইন্টারনেট ও ফোন', Icons.wifi),
  ('Repairs', 'মেরামত', Icons.build_outlined),
  ('Marketing', 'বিজ্ঞাপন', Icons.campaign_outlined),
  ('Bank Charges', 'ব্যাংক চার্জ', Icons.account_balance_outlined),
  ('Fair Stall', 'মেলার স্টল', Icons.festival_outlined),
  ('Other Expenses', 'অন্যান্য', Icons.more_horiz),
];

enum MoneyEntry { spent, received, move, owner }

class MoneyHome extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onOpenAdvanced;
  final VoidCallback? onReturnHome;

  /// Opens this entry form once Money has loaded (a tap on the phone's home-screen widget).
  final MoneyEntry? openEntry;

  /// The app keeps this screen alive; becoming shown again refreshes it (old numbers stay until then).
  final bool isActive;
  const MoneyHome({super.key, required this.apiService, this.onOpenAdvanced, this.onReturnHome, this.openEntry, this.isActive = true});

  @override
  State<MoneyHome> createState() => _MoneyHomeState();
}

class _MoneyHomeState extends State<MoneyHome> with SingleTickerProviderStateMixin {
  @override
  void didUpdateWidget(MoneyHome old) {
    super.didUpdateWidget(old);
    if (widget.isActive && !old.isActive) _load();
  }

  late final TabController _tabs = TabController(length: 4, vsync: this);
  String _period = 'today';
  FinancialOverviewModel? _ov;
  Map<String, dynamic>? _trends;
  List<RecurringObligationModel> _allBills = [];
  List<RecurringObligationModel> get _bills => _allBills.where((b) => b.isActive).toList();
  String _billFilter = 'all', _billSort = 'due';
  bool _showHidden = false;
  void _toggleShowHidden() => setState(() => _showHidden = !_showHidden);
  List<BudgetModel> _budgets = [];
  List<CashbookTransaction> _activity = [];
  Map<String, dynamic> _book = const {};
  List<Map<String, dynamic>> _thisMonth = const [], _lastMonth = const [];
  double _lastMonthCost = 0;
  List<Map<String, dynamic>> _shortcuts = const [];
  String? _error;
  bool _loading = true;

  PosApiService get _api => widget.apiService;

  static const _periods = {'today': ('Today', 'আজ'), '7d': ('7 days', '৭ দিন'), 'this_month': ('This month', 'এই মাস'), 'last_month': ('Last month', 'গত মাস')};

  List<FinancialAccountItem> get _accounts => _ov == null ? [] : [..._ov!.cashAccounts, ..._ov!.bankAccounts, ..._ov!.walletAccounts];

  @override
  void initState() {
    super.initState();
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging && mounted) setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final r = await Future.wait([
        _api.getMoneyOverview(period: _period),
        // A single day makes a poor chart: "Today" still charts the last 7 days.
        _api.getMoneyTrends(period: _period == 'today' ? '7d' : _period),
        _api.getRecurringObligations().catchError((_) => <RecurringObligationModel>[]),
        _api.getBudgets().catchError((_) => <BudgetModel>[]),
        _api.getCashbook(pageLength: 60),
        // An older shop server has no accounts book yet: show balances without details.
        _api.getAccountsBook().catchError((_) => <String, dynamic>{}),
        _api.getMoneyTrends(period: 'this_month'),
        _api.getMoneyTrends(period: 'last_month'),
        _api.getMoneyShortcuts().catchError((_) => <Map<String, dynamic>>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _ov = r[0] as FinancialOverviewModel;
        _trends = r[1] as Map<String, dynamic>;
        _allBills = r[2] as List<RecurringObligationModel>;
        _budgets = r[3] as List<BudgetModel>;
        _activity = ((r[4] as Map<String, dynamic>)['transactions'] as List).cast<CashbookTransaction>();
        _book = r[5] as Map<String, dynamic>;
        _thisMonth = (((r[6] as Map)['days'] as List?) ?? const []).cast<Map<String, dynamic>>();
        _lastMonth = (((r[7] as Map)['days'] as List?) ?? const []).cast<Map<String, dynamic>>();
        _lastMonthCost = ((r[7] as Map)['total_cost'] as num?)?.toDouble() ?? 0;
        _shortcuts = r[8] as List<Map<String, dynamic>>;
        _error = null;
        _loading = false;
      });
      _feedWidget();
      if (widget.openEntry != null && !_openedEntry) {
        _openedEntry = true;
        _add(widget.openEntry!);
      }
    } catch (e) {
      if (mounted) setState(() => (_error = e.toString().replaceAll('Exception: ', ''), _loading = false));
    }
  }

  bool _openedEntry = false;

  /// Keeps the phone's home-screen widget showing today's numbers.
  void _feedWidget() {
    final today = _ymd(DateTime.now());
    final out = _thisMonth.where((d) => d['date'] == today).fold(0.0, (s, d) => s + ((d['money_out'] as num?)?.toDouble() ?? 0));
    final now = TimeOfDay.now();
    MoneyWidget.update({
      'label': _t('Shop money', 'দোকানের টাকা'),
      'balance': tk(_ov!.totalLiquid),
      'today': '${_t('Out today', 'আজ খরচ')} ${tk(out)}',
      'updated': '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      'spent': _t('+ Spent', '+ খরচ'),
      'received': _t('+ Received', '+ আয়'),
    });
  }

  Future<void> _toggleWidgetAmounts() async {
    final masked = !await MoneyWidget.masked();
    await MoneyWidget.setMasked(masked);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(masked ? _t('Home-screen widget now hides the amounts.', 'হোম-স্ক্রিন উইজেটে টাকা লুকানো।') : _t('Home-screen widget shows the amounts.', 'হোম-স্ক্রিন উইজেটে টাকা দেখাবে।'))),
      );
    }
  }

  Future<void> _add(MoneyEntry type, {String? fromAccount}) async {
    final saved = await showMoneyEntry(context, _api, _accounts, type: type, fromAccount: fromAccount, shortcuts: _shortcuts);
    if (saved == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyN, alt: true): () => _add(MoneyEntry.spent)},
      child: Focus(
        autofocus: !compact,
        child: Scaffold(
          backgroundColor: Zinc.canvas,
          floatingActionButton: compact && _ov != null
              ? FloatingActionButton.extended(
                  backgroundColor: Zinc.accent,
                  onPressed: () => _add(MoneyEntry.spent),
                  icon: Icon(Icons.add, color: Zinc.onAccent),
                  label: Text(
                    _t('Add', 'যোগ করুন'),
                    style: TextStyle(color: Zinc.onAccent, fontWeight: FontWeight.bold),
                  ),
                )
              : null,
          bottomNavigationBar: compact
              ? NavigationBar(
                  height: 64,
                  backgroundColor: Zinc.card,
                  indicatorColor: Zinc.accent.withValues(alpha: 0.18),
                  labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
                  selectedIndex: _tabs.index,
                  onDestinationSelected: (i) => setState(() => _tabs.index = i),
                  destinations: [
                    for (final (icon, sel, en, bn) in [
                      (Icons.space_dashboard_outlined, Icons.space_dashboard, 'Overview', 'সারসংক্ষেপ'),
                      (Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Accounts', 'অ্যাকাউন্ট'),
                      (Icons.receipt_long_outlined, Icons.receipt_long, 'Activity', 'লেনদেন'),
                      (Icons.event_repeat_outlined, Icons.event_repeat, 'Bills', 'বিল'),
                    ])
                      NavigationDestination(
                        icon: Icon(icon, color: Zinc.muted),
                        selectedIcon: Icon(sel, color: Zinc.accent),
                        label: _t(en, bn),
                      ),
                  ],
                )
              : null,
          body: Column(
            children: [
              _header(compact),
              if (!compact)
                Container(
                  color: Zinc.card,
                  child: TabBar(
                    controller: _tabs,
                    isScrollable: compact,
                    tabAlignment: compact ? TabAlignment.start : null,
                    indicatorColor: Zinc.accent,
                    labelColor: Zinc.text,
                    unselectedLabelColor: Zinc.muted,
                    tabs: [
                      Tab(text: _t('Overview', 'সারসংক্ষেপ')),
                      Tab(text: _t('Accounts', 'অ্যাকাউন্ট')),
                      Tab(text: _t('Activity', 'লেনদেন')),
                      Tab(text: _t('Bills & budgets', 'বিল ও বাজেট')),
                    ],
                  ),
                ),
              Expanded(
                child: _loading && _ov == null
                    ? Center(child: CircularProgressIndicator(color: Zinc.accent))
                    : _error != null && _ov == null
                    ? _errorView()
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: TabBarView(controller: _tabs, children: [_overviewTab(compact), _accountsTab(compact), _activityTab(), _billsTab(compact)]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _errorView() => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.cloud_off, color: _red, size: 36),
        const SizedBox(height: 8),
        Text(
          _error!,
          style: TextStyle(color: _red),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        OutlinedButton(onPressed: _load, child: Text(_t('Try again', 'আবার চেষ্টা'))),
      ],
    ),
  );

  Widget _header(bool compact) {
    final chips = Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final e in _periods.entries)
          ChoiceChip(
            label: Text(_t(e.value.$1, e.value.$2)),
            selected: _period == e.key,
            showCheckmark: false,
            selectedColor: Zinc.accent,
            backgroundColor: Zinc.raised,
            side: BorderSide(color: Zinc.border),
            labelStyle: TextStyle(color: _period == e.key ? Zinc.text : Zinc.muted, fontSize: 12),
            onSelected: (_) {
              setState(() => _period = e.key);
              _load();
            },
          ),
      ],
    );
    return Container(
      color: Zinc.card,
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 10, compact ? 12 : 20, 8),
      child: compact
          ? Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: MPillTabs<String>(
                      items: [for (final e in _periods.entries) (e.key, _t(e.value.$1, e.value.$2))],
                      value: _period,
                      onChanged: (v) {
                        setState(() => _period = v);
                        _load();
                      },
                    ),
                  ),
                ),
                _menu(),
              ],
            )
          : Row(
              children: [
                Icon(Icons.account_balance_wallet_outlined, color: Zinc.accent),
                const SizedBox(width: 10),
                Text(
                  context.loc.moneyOps,
                  style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(width: 20),
                Expanded(child: chips),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                  onPressed: _ov == null ? null : () => _add(MoneyEntry.spent),
                  icon: const Icon(Icons.add, size: 18),
                  label: Row(mainAxisSize: MainAxisSize.min, children: [Text(_t('Add', 'যোগ করুন')), const SizedBox(width: 6), const _Kbd('Alt+N')]),
                ),
                const SizedBox(width: 6),
                _menu(),
              ],
            ),
    );
  }

  Widget _menu() => PopupMenuButton<String>(
    icon: Icon(Icons.more_vert, color: Zinc.muted),
    color: Zinc.raised,
    onSelected: (v) => switch (v) {
      'refresh' => _load(),
      'advanced' => widget.onOpenAdvanced?.call(),
      'halkhata' => openHalkhata(context, widget.apiService).then((_) => _load()),
      'home' => widget.onReturnHome?.call(),
      'widget' => _toggleWidgetAmounts(),
      _ => null,
    },
    itemBuilder: (_) => [
      PopupMenuItem(value: 'refresh', child: Text(_t('Refresh', 'রিফ্রেশ'))),
      PopupMenuItem(value: 'halkhata', child: Text(_t('Halkhata — enter the old paper book', 'হালখাতা — পুরনো খাতা তুলুন'))),
      if (widget.onOpenAdvanced != null)
        PopupMenuItem(value: 'advanced', child: Text(_t('Advanced (cash drawer counts, expense approvals, rules)', 'বিস্তারিত (ক্যাশ গণনা, অনুমোদন, নিয়ম)'))),
      if (widget.onReturnHome != null) PopupMenuItem(value: 'home', child: Text(_t('Back to POS', 'পিওএস-এ ফিরুন'))),
      if (MoneyWidget.supported) PopupMenuItem(value: 'widget', child: Text(_t('Home-screen widget: show / hide amounts', 'হোম-স্ক্রিন উইজেট: টাকা দেখান / লুকান'))),
    ],
  );

  // ---------------- Overview ----------------
  List<Upcoming> get _upcoming => [
    for (final b in _bills)
      if (DateTime.tryParse(b.nextDueDate ?? '') case final d?)
        (
          date: d,
          amount: b.amount,
          title: b.title,
          icon: Icons.receipt_long_outlined,
          onPay: () => _payBill(b),
          onOpen: () => _push(context, _BillPage(home: this, bill: b)).then((_) => _load()),
        ),
    for (final l in _loans)
      if (DateTime.tryParse('${l['next_due_date'] ?? ''}') case final d? when _num(l['monthly_emi']) > 0 && l['status'] != 'Paid Off')
        (
          date: d,
          amount: _num(l['monthly_emi']),
          title: '${l['loan_title']}',
          icon: Icons.credit_score,
          onPay: () => _payInstallment(l),
          onOpen: () => _push(context, _LoanPage(home: this, loan: l)).then((_) => _load()),
        ),
  ]..sort((a, b) => a.date.compareTo(b.date));

  double _sum(List<Map<String, dynamic>> days, String k) => days.fold(0.0, (s, d) => s + ((d[k] as num?)?.toDouble() ?? 0));

  Widget _overviewTab(bool compact) {
    final o = _ov!;
    final f = o.flow;
    final days = ((_trends?['days'] as List?) ?? []).cast<Map<String, dynamic>>();
    final cats = ((_trends?['categories'] as List?) ?? []).cast<Map<String, dynamic>>();
    final avgCost = (_trends?['avg_daily_cost'] as num?)?.toDouble() ?? 0;
    final chartTitle = _period == 'today' ? _t('last 7 days', 'গত ৭ দিন') : _t(_periods[_period]!.$1.toLowerCase(), _periods[_period]!.$2);

    final monthNet = _sum(_thisMonth, 'money_in') - _sum(_thisMonth, 'money_out');
    final monthlyCost = _lastMonthCost > 0 ? _lastMonthCost : _sum(_thisMonth, 'cost') / (_thisMonth.isEmpty ? 1 : _thisMonth.length) * 30;
    final runway = monthlyCost > 0 ? o.totalLiquid / monthlyCost : null;
    final runColor = runway == null ? Zinc.muted : (runway < 1 ? _red : (runway < 3 ? _amber : _green));

    final hero = MCard(
      title: _t('Money you have now', 'এখন হাতে আছে'),
      info: _t(
        'All the money you can spend today: cash boxes + bank accounts + bKash/Nagad wallets. It does not subtract what you owe — see Accounts → Loans and Dues for that.\n\n"Lasts" = how many months this money would pay the shop\'s running costs (rent, salary, bills…) at last month\'s rate. Under 1 month is tight, 3+ months is comfortable.',
        'আজ খরচ করা যায় এমন সব টাকা: ক্যাশ + ব্যাংক + বিকাশ/নগদ। দেনা বাদ দেওয়া হয়নি।\n\n"চলবে" = গত মাসের হারে এই টাকায় দোকানের খরচ (ভাড়া, বেতন, বিল…) কত মাস চলবে। ১ মাসের কম হলে টানাটানি, ৩ মাসের বেশি হলে ভালো।',
      ),
      action: TextButton(onPressed: () => _tabs.animateTo(1), child: Text(_t('Accounts', 'অ্যাকাউন্ট'))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mBig(tk(o.totalLiquid), size: compact ? 32 : 36),
          const SizedBox(height: 2),
          Text.rich(
            TextSpan(
              style: TextStyle(color: Zinc.muted, fontSize: 12),
              children: [
                TextSpan(
                  text: '${monthNet >= 0 ? '+' : '−'}${tk(monthNet.abs())}',
                  style: TextStyle(color: monthNet >= 0 ? _green : _red, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                ),
                TextSpan(text: _t(' this month', ' এই মাসে')),
              ],
            ),
          ),
          if (runway != null) ...[
            const SizedBox(height: 8),
            mPill(
              '${_t('Lasts', 'চলবে')} ${runway >= 10 ? runway.toStringAsFixed(0) : runway.toStringAsFixed(1)} ${_t('months of running costs', 'মাস খরচ চলবে')}',
              runColor,
              icon: Icons.shield_outlined,
            ),
          ],
          const SizedBox(height: 16),
          MSegmentBar(
            parts: [(_t('Cash', 'নগদ'), o.totalCash, _green), (_t('Bank', 'ব্যাংক'), o.totalBank, _blue), (_t('Wallets', 'ওয়ালেট'), o.totalWallets, _violet)],
          ),
          const SizedBox(height: 8),
          for (final a in ([..._accounts]..sort((x, y) => y.balance.compareTo(x.balance))).take(4))
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _push(context, _AccountPage(home: this, account: a)).then((_) => _load()),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    mLogo(a.name, _kindColor(this, a), icon: _kindIcon(this, a), size: 28),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        a.name,
                        style: TextStyle(color: Zinc.text, fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Text(
                      tk(a.balance),
                      style: TextStyle(color: Zinc.text, fontSize: 13, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
                    ),
                    Icon(Icons.chevron_right, size: 16, color: Zinc.muted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );

    Widget stat(String label, double v, Color c) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: Zinc.muted, fontSize: 11),
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              tk(v),
              style: TextStyle(color: c, fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
            ),
          ),
        ],
      ),
    );
    final vline = SizedBox(height: 30, child: VerticalDivider(color: Zinc.border, width: 20));
    final stats = MCard(
      title: '${_t('Money in & out', 'আয় ও ব্যয়')} — ${_t(_periods[_period]!.$1.toLowerCase(), _periods[_period]!.$2)}',
      info: _t(
        'Money in = what came into cash, bank and wallets (sales, collections, owner money). Money out = what left (purchases, bills, salaries, expenses). Moving money between your own accounts is not counted. Change the period with the buttons at the top.',
        'আয় = নগদ, ব্যাংক ও ওয়ালেটে যত টাকা এসেছে। ব্যয় = যত টাকা গেছে। নিজের এক অ্যাকাউন্ট থেকে আরেকটায় সরানো গোনা হয় না। উপরের বোতাম দিয়ে সময় বদলান।',
      ),
      child: Column(
        children: [
          Row(
            children: [
              stat(_t('Money in', 'আয়'), f.moneyIn, _green),
              vline,
              stat(_t('Money out', 'ব্যয়'), f.moneyOut, Zinc.text),
              vline,
              stat(_t('Left over', 'অবশিষ্ট'), f.netFlow, f.netFlow >= 0 ? _green : _red),
              if (!compact) ...[vline, stat(_t('Cost / day', 'দৈনিক খরচ'), avgCost, _amber)],
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              mLabel(chartTitle),
              const Spacer(),
              _legend([(_t('In', 'আয়'), _green), (_t('Out', 'ব্যয়'), _red)]),
            ],
          ),
          MoneyBars(
            days: days,
            series: const ['money_in', 'money_out'],
            colors: [_green, _red],
            onOpenDay: (d) => _showActivity(day: d),
          ),
        ],
      ),
    );

    final pace = MCard(
      title: _t('Spending pace', 'খরচের গতি'),
      info: _t(
        'Running costs this month (rent, salary, bills, tea… — not stock purchases), day by day. The dotted line shows where the month will end at this rate; the grey line is last month. Red pill = spending faster than last month, green = slower.',
        'এই মাসের দোকান চালানোর খরচ (ভাড়া, বেতন, বিল, চা… — মাল কেনা বাদে), দিন ধরে। ডটেড লাইন = এই হারে মাস শেষে কত হবে; ধূসর লাইন = গত মাস। লাল = গত মাসের চেয়ে বেশি খরচ, সবুজ = কম।',
      ),
      child: SpendingPace(thisMonth: _thisMonth, lastMonth: _lastMonth),
    );

    final up = _upcoming;
    final today = DateUtils.dateOnly(DateTime.now());
    final pa = o.pendingAttention;
    final coming = MCard(
      title: _t('Coming up', 'সামনে যা দিতে হবে'),
      info: _t(
        'Bills and loan installments due in the next 30 days. Taller bar = more money due that day; amber = this week, red = overdue. Tap a bar to see what is due. "Pay" records the payment and moves the bill to its next date.',
        'আগামী ৩০ দিনে যে বিল ও কিস্তি দিতে হবে। লম্বা দাগ = সেদিন বেশি টাকা; হলুদ = এই সপ্তাহে, লাল = তারিখ পেরিয়ে গেছে। দাগ চাপলে বিস্তারিত দেখবেন। "পরিশোধ" চাপলে টাকা কাটা হয় এবং পরের তারিখ সেট হয়।',
      ),
      action: TextButton(onPressed: () => _tabs.animateTo(3), child: Text(_t('All bills', 'সব বিল'))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          UpcomingStrip(items: up),
          const SizedBox(height: 10),
          if (up.isEmpty) _empty(_t('Nothing due. Add your shop rent under Bills.', 'কিছু বাকি নেই। বিল ট্যাবে দোকান ভাড়া যোগ করুন।')),
          for (final u in up.where((u) => u.date.difference(today).inDays < 30).take(4)) _upcomingRow(u),
          if (pa.upcomingPayablesCount > 0 || pa.overdueReceivablesCount > 0 || pa.pendingExpensesCount > 0) Divider(color: Zinc.border, height: 20),
          if (pa.upcomingPayablesCount > 0)
            _infoRow(
              Icons.local_shipping_outlined,
              _t('You owe suppliers', 'সরবরাহকারীর পাওনা'),
              pa.upcomingPayablesAmount,
              _red,
              '${pa.upcomingPayablesCount} ${_t('memos', 'মেমো')}',
            ),
          if (pa.overdueReceivablesCount > 0)
            _infoRow(
              Icons.people_outline,
              _t('Customers owe you', 'কাস্টমারের বাকি'),
              pa.overdueReceivablesAmount,
              _green,
              '${pa.overdueReceivablesCount} ${_t('sales', 'বিক্রি')}',
            ),
          if (pa.pendingExpensesCount > 0)
            _infoRow(
              Icons.hourglass_empty,
              _t('Expenses waiting for approval', 'অনুমোদনের অপেক্ষায় খরচ'),
              pa.pendingExpensesAmount,
              _amber,
              _t('open Advanced', 'বিস্তারিত দেখুন'),
            ),
        ],
      ),
    );

    final recent = MCard(
      title: _t('Recent', 'সাম্প্রতিক'),
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
      action: TextButton(onPressed: () => _tabs.animateTo(2), child: Text(_t('See all', 'সব দেখুন'))),
      child: Column(
        children: [
          if (_activity.isEmpty) _empty(_t('Nothing yet.', 'এখনো কিছু নেই।')),
          for (final t in _activity.take(5)) ActivityRow(t: t, onTap: () => _openEntry(t)),
        ],
      ),
    );

    final where = MCard(
      title: '${_t('Where the money went', 'টাকা কোথায় গেল')} — $chartTitle',
      info: _t(
        'Running costs split by category, biggest first. Small ones are grouped as "Everything else". Use it to see which costs to cut.',
        'খরচ কোন খাতে কত, বড় থেকে ছোট। কোন খরচ কমানো যায় তা দেখতে কাজে লাগে।',
      ),
      child: cats.isEmpty
          ? _empty(_t('No expenses yet.', 'এখনো কোনো খরচ নেই।'))
          : CategoryBars(
              categories: cats,
              onTap: (c) => _showActivity(search: c, range: _period == 'today' ? '7d' : _period),
            ),
    );

    return ListView(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, compact ? 12 : 20, compact ? 12 : 20, 96),
      children: compact
          ? _gap([hero, pace, coming, recent, stats, where])
          : [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: Column(children: _gap([hero, pace, stats]))),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: Column(children: _gap([coming, recent, where]))),
                ],
              ),
            ],
    );
  }

  Widget _upcomingRow(Upcoming u) {
    final today = DateUtils.dateOnly(DateTime.now());
    final n = DateUtils.dateOnly(u.date).difference(today).inDays;
    final color = n < 0 ? _red : (n <= 7 ? _amber : Zinc.muted);
    final when = n < 0
        ? _t('${-n} days late', '${-n} দিন দেরি')
        : n == 0
        ? _t('Due today', 'আজ')
        : n == 1
        ? _t('Tomorrow', 'আগামীকাল')
        : _t('In $n days', '$n দিন পর');
    return InkWell(
      onTap: u.onOpen,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            Container(
              width: 42,
              padding: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: Zinc.raised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: n <= 7 ? color.withValues(alpha: 0.5) : Zinc.border),
              ),
              child: Column(
                children: [
                  Text(
                    '${u.date.day}',
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w800, fontSize: 15, height: 1.1),
                  ),
                  Text(_monthName(u.date), style: TextStyle(color: Zinc.muted, fontSize: 10)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    u.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w500),
                  ),
                  Text(when, style: TextStyle(color: color, fontSize: 12)),
                ],
              ),
            ),
            Text(
              tk(u.amount),
              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
            ),
            if (u.onPay != null) ...[
              const SizedBox(width: 8),
              SizedBox(
                height: 30,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    side: BorderSide(color: Zinc.border),
                  ),
                  onPressed: u.onPay,
                  child: Text(_t('Pay', 'দিন'), style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _addAccount() async {
    final name = TextEditingController();
    final opening = TextEditingController();
    var kind = 'bank';
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('Add a place where money is kept', 'টাকা রাখার নতুন জায়গা'), style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  children: [
                    for (final k in [('bank', _t('Bank', 'ব্যাংক')), ('wallet', _t('bKash / Nagad', 'বিকাশ / নগদ')), ('cash', _t('Cash box', 'ক্যাশ বাক্স'))])
                      _chip(k.$2, kind == k.$1, () => set(() => kind = k.$1)),
                  ],
                ),
                const SizedBox(height: 12),
                _field(name, _t('Name, e.g. Pubali Bank, bKash Personal', 'নাম, যেমন পূবালী ব্যাংক'), autofocus: true),
                const SizedBox(height: 12),
                _field(opening, _t('Money in it today (optional)', 'আজ কত টাকা আছে (ঐচ্ছিক)'), money: true),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(err!, style: TextStyle(color: _red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_home:749', () async {
                try {
                  await _api.createMoneyAccount(name: name.text.trim(), kind: kind, openingBalance: parseBdAmount(opening.text));
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Add', 'যোগ করুন')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  // ---------------- Activity ----------------
  // Activity can be opened pre-filtered from other cards (a category, a day, a budget).
  String _activitySearch = '';
  String? _activityDay;
  String _activityRange = 'all';
  int _activitySeed = 0;

  void _showActivity({String search = '', String? day, String range = 'all'}) {
    setState(() {
      _activitySearch = search;
      _activityDay = day;
      _activityRange = range;
      _activitySeed++;
    });
    _tabs.animateTo(2);
  }

  Widget _activityTab() =>
      _ActivityView(key: ValueKey(_activitySeed), home: this, initialSearch: _activitySearch, initialDay: _activityDay, initialRange: _activityRange);

  /// Entry details, with Fix (re-enter it correctly) and Remove for mistakes.
  Future<void> _openEntry(CashbookTransaction t) async {
    final (icon, color) = activityLook(t);
    final (title, sub) = activityTitle(t);
    final undoable = t.voucherType == 'Journal Entry' || t.voucherType == 'Payment Entry';
    final cat = t.remarks.split(':').first.trim();
    final fixable = undoable && t.moneyOut > 0 && expenseCategories.any((c) => c.$1 == cat);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Zinc.card,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
                    child: Icon(icon, color: color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        if (sub.isNotEmpty) Text(sub, style: TextStyle(color: Zinc.muted)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              mBig('${t.moneyIn > 0 ? '+' : '−'}${tk(t.amount)}', color: t.moneyIn > 0 ? _green : Zinc.text),
              const SizedBox(height: 12),
              for (final (k, v) in [
                (_t('Date', 'তারিখ'), dayHeading(t.postingDate)),
                (t.moneyIn > 0 ? _t('Into', 'কোথায়') : _t('From', 'কোথা থেকে'), t.accountName.isNotEmpty ? t.accountName : t.account),
                if (t.party.isNotEmpty) (_t('Who', 'কে'), t.party),
                (_t('Record', 'রেকর্ড'), t.voucherNo),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 90,
                        child: Text(k, style: TextStyle(color: Zinc.muted)),
                      ),
                      Expanded(
                        child: Text(v, style: TextStyle(color: Zinc.text)),
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 16),
              if (!undoable)
                Text(
                  t.voucherType == 'Sales Invoice'
                      ? _t('Sales are undone with a return at the counter.', 'বিক্রি ফেরত কাউন্টার থেকে নিন।')
                      : _t('Purchases are changed from Purchasing.', 'কেনাকাটা পারচেজিং থেকে বদলান।'),
                  style: TextStyle(color: Zinc.muted, fontSize: 12),
                )
              else
                Row(
                  children: [
                    if (fixable)
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size(0, 46)),
                          onPressed: () => Navigator.pop(ctx, 'fix'),
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          label: Text(_t('Fix it', 'ঠিক করুন')),
                        ),
                      ),
                    if (fixable) const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _red,
                          side: BorderSide(color: _red.withValues(alpha: 0.5)),
                          minimumSize: const Size(0, 46),
                        ),
                        onPressed: () => Navigator.pop(ctx, 'remove'),
                        icon: const Icon(Icons.delete_outline, size: 18),
                        label: Text(_t('Remove', 'মুছুন')),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'remove') {
      final sure = await showDialog<bool>(
        context: context,
        barrierDismissible: false, // not closed by a stray tap while money is being saved
        builder: (ctx) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('Remove this entry?', 'এই লেনদেন মুছবেন?'), style: TextStyle(color: Zinc.text)),
          content: Text(
            '$title  ${tk(t.amount)}\n${_t('The money goes back to', 'টাকা ফেরত যাবে')} ${t.accountName}.',
            style: TextStyle(color: Zinc.muted),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Keep it', 'রাখুন'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: _red),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('Remove', 'মুছুন')),
            ),
          ],
        ),
      );
      if (sure != true) return;
      await _removeEntry(t);
    } else if (action == 'fix') {
      final saved = await showMoneyEntry(context, _api, _accounts, shortcuts: _shortcuts, fix: t);
      if (saved == true) await _load();
    }
  }

  Future<void> _removeEntry(CashbookTransaction t) async {
    try {
      await _api.deleteMoneyEntry(t.voucherType, t.voucherNo);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_t('Removed.', 'মুছে ফেলা হয়েছে।'))));
      await _load();
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().replaceAll('Exception: ', '').replaceAll('PosApiException: ', '');
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: _red, content: Text(msg)));
    }
  }

  // ---------------- Bills & budgets ----------------
  Widget _billsTab(bool compact) {
    final today = DateUtils.dateOnly(DateTime.now());
    // Bills and loan installments in one list, like MoneyMatter's recurring payments.
    final loanItems = [
      for (final l in _loans)
        if (_num(l['monthly_emi']) > 0) l,
    ];
    final bills = _allBills
        .where(
          (b) => switch (_billFilter) {
            'bills' => !const ['Salary', 'Loan EMI'].contains(b.obligationType),
            'salary' => b.obligationType == 'Salary',
            'loans' => false,
            _ => true,
          },
        )
        .toList();
    final showLoans = _billFilter == 'all' || _billFilter == 'loans';
    int? daysTo(String? ymd) => DateTime.tryParse(ymd ?? '')?.difference(today).inDays;
    int cmp(RecurringObligationModel a, RecurringObligationModel b) => switch (_billSort) {
      'amount' => b.amount.compareTo(a.amount),
      'name' => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
      _ => (daysTo(a.nextDueDate) ?? 9999).compareTo(daysTo(b.nextDueDate) ?? 9999),
    };
    final active = bills.where((b) => b.isActive).toList()..sort(cmp);
    bool within(RecurringObligationModel b, int lo, int hi) => switch (daysTo(b.nextDueDate)) {
      final n? => n >= lo && n < hi,
      null => false,
    };
    final groups = <(String, List<RecurringObligationModel>)>[
      (_t('Overdue', 'দেরি হয়ে গেছে'), active.where((b) => (daysTo(b.nextDueDate) ?? 0) < 0).toList()),
      (_t('Due this week', 'এই সপ্তাহে'), active.where((b) => within(b, 0, 7)).toList()),
      (_t('Later this month', 'এই মাসে পরে'), active.where((b) => within(b, 7, 31)).toList()),
      (_t('Upcoming', 'পরে'), active.where((b) => (daysTo(b.nextDueDate) ?? -1) >= 31 || b.nextDueDate == null).toList()),
      (_t('Paused', 'বন্ধ'), bills.where((b) => !b.isActive).toList()..sort(cmp)),
    ];
    final monthly =
        active.fold(0.0, (s, b) => s + monthlyCost(b.amount, b.frequency)) + (showLoans ? loanItems.fold(0.0, (s, l) => s + _num(l['monthly_emi'])) : 0);

    Widget billRow(RecurringObligationModel b) {
      final (typeLabel, icon, color) = billLook(b.obligationType);
      final n = daysTo(b.nextDueDate);
      final due = n == null
          ? _t('No date', 'তারিখ নেই')
          : n < 0
          ? _t('${-n} days late', '${-n} দিন দেরি')
          : n == 0
          ? _t('Today', 'আজ')
          : n == 1
          ? _t('Tomorrow', 'আগামীকাল')
          : _t('in $n days', '$n দিন পর');
      return MRow(
        leading: mLogo(b.title, color, icon: icon),
        title: b.title,
        subtitle: '$typeLabel · ${_freqLabel(b.frequency)}',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            mAmount(
              tk(b.amount),
              sub: b.isActive ? due : _t('paused', 'বন্ধ'),
              subColor: b.isActive ? (_dueColor(b.nextDueDate) == Zinc.muted ? null : _dueColor(b.nextDueDate)) : _amber,
            ),
            if (b.isActive) ...[
              const SizedBox(width: 8),
              SizedBox(
                height: 30,
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    side: BorderSide(color: Zinc.border),
                  ),
                  onPressed: () => _payBill(b),
                  child: Text(_t('Pay', 'দিন'), style: const TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ],
        ),
        onTap: () async {
          await _push(context, _BillPage(home: this, bill: b));
          await _load();
        },
      );
    }

    Widget loanRow(Map<String, dynamic> l) => MRow(
      leading: mLogo('${l['lender']}', _violet, icon: Icons.credit_score),
      title: '${l['loan_title']}',
      subtitle: '${_t('Installment', 'কিস্তি')} · ${l['lender']} · ${l['next_due_date'] ?? ''}',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          mAmount(
            tk(_num(l['monthly_emi'])),
            sub: _dueText(l['next_due_date']).split(' · ').last,
            subColor: _dueColor(l['next_due_date']) == Zinc.muted ? null : _dueColor(l['next_due_date']),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 30,
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                side: BorderSide(color: Zinc.border),
              ),
              onPressed: () => _payInstallment(l),
              child: Text(_t('Pay', 'দিন'), style: const TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
      onTap: () async {
        await _push(context, _LoanPage(home: this, loan: l));
        await _load();
      },
    );

    final summary = MCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: mMetric(_t('Monthly cost', 'মাসিক খরচ'), '~${tk(monthly)}', size: 22)),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent, visualDensity: VisualDensity.compact),
                onPressed: _addBill,
                icon: const Icon(Icons.add, size: 18),
                label: Text(_t('Add bill', 'বিল যোগ')),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: mMetric(_t('Per year', 'বছরে'), tk(monthly * 12))),
              Expanded(child: mMetric(_t('Active', 'চালু'), '${active.length + (showLoans ? loanItems.length : 0)}')),
              Expanded(
                child: mMetric(
                  _t('Next 30 days', '৩০ দিনে'),
                  tk(_upcoming.where((u) => u.date.difference(today).inDays < 30).fold(0.0, (s, u) => s + u.amount)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: MPillTabs<String>(
                    items: [('all', _t('All', 'সব')), ('bills', _t('Bills', 'বিল')), ('salary', _t('Salaries', 'বেতন')), ('loans', _t('Loans', 'ঋণ'))],
                    value: _billFilter,
                    onChanged: (v) => setState(() => _billFilter = v),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              PopupMenuButton<String>(
                tooltip: _t('Sort', 'সাজান'),
                color: Zinc.raised,
                initialValue: _billSort,
                onSelected: (v) => setState(() => _billSort = v),
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'due', child: Text(_t('Due date · soonest', 'তারিখ · আগে'))),
                  PopupMenuItem(value: 'amount', child: Text(_t('Amount · high to low', 'টাকা · বেশি আগে'))),
                  PopupMenuItem(value: 'name', child: Text(_t('Name · A–Z', 'নাম'))),
                ],
                child: Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.sort, color: Zinc.muted, size: 20),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    final budgetCard = Column(
      children: [
        mSection(
          _t('Monthly budgets', 'মাসিক বাজেট'),
          count: _budgets.isEmpty ? null : '${_budgets.length}',
          action: TextButton.icon(
            style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
            onPressed: _addBudget,
            icon: const Icon(Icons.add, size: 16),
            label: Text(_t('Set budget', 'বাজেট ঠিক করুন')),
          ),
        ),
        mList([
          for (final b in _budgets) _budgetRow(b),
        ], empty: mLabel(_t('Set a limit, e.g. Tea & Food ৳3,000 a month.', 'সীমা ঠিক করুন, যেমন চা-নাস্তা মাসে ৳৩,০০০।'))),
      ],
    );

    final list = [
      for (final (title, items) in groups)
        if (items.isNotEmpty) ...[
          mSection(title, count: '${items.length} · ${tk(items.fold(0.0, (s, b) => s + b.amount))}'),
          mList([for (final b in items) billRow(b)]),
        ],
      if (showLoans && loanItems.isNotEmpty) ...[
        mSection(_t('Loan installments', 'ঋণের কিস্তি'), count: '${loanItems.length}'),
        mList([for (final l in loanItems) loanRow(l)]),
      ],
      if (bills.isEmpty && !(showLoans && loanItems.isNotEmpty))
        Padding(
          padding: const EdgeInsets.only(top: 24),
          child: Center(child: mLabel(_t('No bills yet. Add your shop rent first.', 'এখনো বিল নেই। আগে দোকান ভাড়া যোগ করুন।'))),
        ),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, compact ? 12 : 20, compact ? 12 : 20, 96),
      children: compact
          ? [summary, ...list, budgetCard]
          : [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: Column(children: [summary, ...list])),
                  const SizedBox(width: 20),
                  Expanded(flex: 2, child: budgetCard),
                ],
              ),
            ],
    );
  }

  Widget _budgetRow(BudgetModel b) {
    final pct = b.budgetAmount <= 0 ? 0.0 : b.actualSpend / b.budgetAmount;
    final color = pct >= 1 ? _red : (pct >= 0.8 ? _amber : _green);
    final now = DateTime.now();
    final daysLeft = DateUtils.getDaysInMonth(now.year, now.month) - now.day + 1;
    final left = b.budgetAmount - b.actualSpend;
    final cat = expenseCategories.where((c) => c.$1 == b.category).firstOrNull;
    return MRow(
      leading: mLogo(b.category, color, icon: cat?.$3 ?? Icons.savings_outlined),
      title: cat == null ? b.category : _t(cat.$1, cat.$2),
      subtitle: left >= 0
          ? '${tk(left)} ${_t('left', 'বাকি')} · ${tk(left / daysLeft)}/${_t('day', 'দিন')}'
          : '${tk(-left)} ${_t('over the limit', 'সীমার বেশি')}',
      subtitleColor: left < 0 ? _red : null,
      trailing: mAmount(tk(b.actualSpend), sub: '${_t('of', 'মোট')} ${tk(b.budgetAmount)}'),
      bottom: mProgress(pct, color: color),
      onTap: () => _showActivity(search: b.category, range: 'this_month'),
    );
  }

  Future<void> _payBill(RecurringObligationModel b) async {
    String? account = b.paymentAccount?.isNotEmpty == true ? b.paymentAccount : _accounts.firstOrNull?.account;
    final amount = TextEditingController(text: formatBdAmountText(b.amount.toStringAsFixed(0)));
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text('${_t('Pay', 'পরিশোধ')} ${b.title}', style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field(amount, _t('Amount', 'পরিমাণ'), money: true),
                const SizedBox(height: 12),
                Text(_t('Paid from', 'কোথা থেকে'), style: TextStyle(color: Zinc.muted)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [for (final a in _accounts) _chip('${a.name}  ${tk(a.balance)}', account == a.account, () => set(() => account = a.account))],
                ),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(err!, style: TextStyle(color: _red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_home:1221', () async {
                try {
                  await _api.payRecurringObligation(obligation: b.name, dueDate: b.nextDueDate, paymentAccount: account, amount: parseBdAmount(amount.text));
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Pay now', 'এখন পরিশোধ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _addBill() async {
    final title = TextEditingController();
    final amount = TextEditingController();
    var type = 'Rent';
    var freq = 'Monthly';
    var due = DateTime.now();
    String? account = _accounts.firstOrNull?.account;
    String? err;
    const types = [
      ('Rent', 'ভাড়া'),
      ('Electricity', 'বিদ্যুৎ'),
      ('Salary', 'বেতন'),
      ('Internet', 'ইন্টারনেট'),
      ('Water', 'পানি'),
      ('Loan EMI', 'কিস্তি'),
      ('Other', 'অন্যান্য'),
    ];
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('New regular bill', 'নতুন নিয়মিত বিল'), style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final t in types)
                        _chip(
                          _t(t.$1, t.$2),
                          type == t.$1,
                          () => set(() {
                            type = t.$1;
                            if (title.text.isEmpty || types.any((x) => x.$1 == title.text || x.$2 == title.text)) title.text = _t(t.$1, t.$2);
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _field(title, _t('Name, e.g. Shop rent (Mirpur)', 'নাম, যেমন দোকান ভাড়া')),
                  const SizedBox(height: 12),
                  _field(amount, _t('Amount', 'পরিমাণ'), money: true),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final f in [('Weekly', 'সাপ্তাহিক'), ('Monthly', 'মাসিক'), ('Quarterly', 'ত্রৈমাসিক'), ('Annual', 'বার্ষিক')])
                        _chip(_t(f.$1, f.$2), freq == f.$1, () => set(() => freq = f.$1)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('${_t('Next due', 'পরবর্তী তারিখ')}: ${_ymd(due)}'),
                    onPressed: () => guarded('money_home:1299', () async {
                      final d = await showDatePicker(context: ctx, initialDate: due, firstDate: DateTime(2024), lastDate: DateTime(2035));
                      if (d != null) set(() => due = d);
                    }),
                  ),
                  const SizedBox(height: 12),
                  Text(_t('Usually paid from', 'সাধারণত কোথা থেকে'), style: TextStyle(color: Zinc.muted)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final a in _accounts) _chip(a.name, account == a.account, () => set(() => account = a.account))],
                  ),
                  if (err != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(err!, style: TextStyle(color: _red)),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_home:1325', () async {
                try {
                  await _api.createRecurringObligation(
                    title: title.text.trim(),
                    amount: parseBdAmount(amount.text),
                    obligationType: type,
                    frequency: freq,
                    dayOfMonth: due.day,
                    nextDueDate: _ymd(due),
                    paymentAccount: account,
                  );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Save', 'সংরক্ষণ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  Future<void> _addBudget() async {
    final amount = TextEditingController();
    var cat = expenseCategories.first.$1;
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('Monthly budget', 'মাসিক বাজেট'), style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(spacing: 6, runSpacing: 6, children: [for (final c in expenseCategories) _chip(_t(c.$1, c.$2), cat == c.$1, () => set(() => cat = c.$1))]),
                const SizedBox(height: 12),
                _field(amount, _t('Limit per month', 'মাসিক সীমা'), money: true),
                if (err != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(err!, style: TextStyle(color: _red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => guarded('money_home:1380', () async {
                try {
                  await _api.setBudget(category: cat, monthlyBudget: parseBdAmount(amount.text));
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  set(() => err = e.toString().replaceAll('Exception: ', ''));
                }
              }),
              child: Text(_t('Save', 'সংরক্ষণ')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _load();
  }

  // ---------------- small pieces ----------------
  List<Widget> _gap(List<Widget> w) => [for (final x in w) Padding(padding: const EdgeInsets.only(bottom: 12), child: x)];

  Widget _empty(String s) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(s, style: TextStyle(color: Zinc.muted)),
  );

  Widget _legend(List<(String, Color)> items) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Wrap(
      spacing: 14,
      children: [
        for (final (l, c) in items)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(width: 6),
              Text(l, style: TextStyle(color: Zinc.muted, fontSize: 12)),
            ],
          ),
      ],
    ),
  );

  Widget _infoRow(IconData icon, String label, double amount, Color color, String sub) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Icon(icon, color: Zinc.muted, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: Zinc.text)),
              if (sub.isNotEmpty) Text(sub, style: TextStyle(color: Zinc.muted, fontSize: 11)),
            ],
          ),
        ),
        Text(
          tk(amount),
          style: TextStyle(color: color, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular),
        ),
      ],
    ),
  );
}

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

Widget _chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
  label: Text(label),
  selected: selected,
  showCheckmark: false,
  selectedColor: Zinc.accent,
  backgroundColor: Zinc.card,
  side: BorderSide(color: Zinc.border),
  labelStyle: TextStyle(color: selected ? Zinc.text : Zinc.muted, fontFeatures: Zinc.tabular),
  onSelected: (_) => onTap(),
);

Widget _field(TextEditingController c, String label, {bool money = false, bool autofocus = false, ValueChanged<String>? onSubmitted, double fontSize = 15}) =>
    TextField(
      controller: c,
      autofocus: autofocus,
      onSubmitted: onSubmitted,
      keyboardType: money ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text,
      inputFormatters: money ? const [BdAmountInputFormatter()] : null,
      style: TextStyle(color: Zinc.text, fontSize: fontSize, fontFeatures: Zinc.tabular, fontWeight: money ? FontWeight.bold : null),
      decoration: InputDecoration(
        labelText: label,
        prefixText: money ? '৳ ' : null,
        labelStyle: TextStyle(color: Zinc.muted),
        filled: true,
        fillColor: Zinc.card,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Zinc.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: Zinc.accent),
        ),
      ),
    );

class _Kbd extends StatelessWidget {
  final String text;
  const _Kbd(this.text);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
    decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
    child: Text(text, style: TextStyle(fontSize: 10, color: Zinc.text)),
  );
}

// ======================= Charts =======================

/// Grouped day-by-day bars (e.g. money in vs out). Tap or hover a day to read its numbers.
class MoneyBars extends StatefulWidget {
  final List<Map<String, dynamic>> days;
  final List<String> series;
  final List<Color> colors;
  final ValueChanged<String>? onOpenDay;
  const MoneyBars({super.key, required this.days, required this.series, required this.colors, this.onOpenDay});

  @override
  State<MoneyBars> createState() => _MoneyBarsState();
}

class _MoneyBarsState extends State<MoneyBars> {
  int? _sel;

  double _v(int i, String s) => (widget.days[i][s] as num?)?.toDouble() ?? 0;

  @override
  Widget build(BuildContext context) {
    if (widget.days.isEmpty) return const SizedBox(height: 40);
    final i = _sel ?? widget.days.length - 1;
    final date = DateTime.tryParse(widget.days[i]['date'].toString());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [
            Text(date == null ? '' : '${date.day}/${date.month}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            for (var s = 0; s < widget.series.length; s++)
              Text(
                tk(_v(i, widget.series[s])),
                style: TextStyle(color: widget.colors[s], fontSize: 12, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular),
              ),
            if (widget.onOpenDay != null)
              GestureDetector(
                onTap: () => widget.onOpenDay!(widget.days[i]['date'].toString()),
                child: Text(
                  _t('See entries ›', 'লেনদেন দেখুন ›'),
                  style: TextStyle(color: Zinc.accent, fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, c) {
            void pick(Offset p) => setState(() => _sel = (p.dx / c.maxWidth * widget.days.length).floor().clamp(0, widget.days.length - 1));
            return MouseRegion(
              onHover: (e) => pick(e.localPosition),
              child: GestureDetector(
                onTapDown: (e) => pick(e.localPosition),
                onHorizontalDragUpdate: (e) => pick(e.localPosition),
                child: CustomPaint(
                  size: Size(c.maxWidth, 150),
                  painter: _BarsPainter(
                    [
                      for (final s in widget.series) [for (var d = 0; d < widget.days.length; d++) _v(d, s)],
                    ],
                    widget.colors,
                    [for (final d in widget.days) DateTime.tryParse(d['date'].toString())?.day.toString() ?? ''],
                    i,
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  final List<List<double>> series;
  final List<Color> colors;
  final List<String> labels;
  final int selected;
  _BarsPainter(this.series, this.colors, this.labels, this.selected);

  @override
  void paint(Canvas canvas, Size size) {
    const labelH = 16.0;
    final h = size.height - labelH;
    final n = labels.length;
    final maxV = series.expand((s) => s).fold(0.0, (a, b) => b > a ? b : a);
    final grid = Paint()..color = Zinc.border;
    for (var g = 0; g <= 3; g++) {
      final y = h - h * g / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final slot = size.width / n;
    final barW = (slot * 0.7 / series.length).clamp(1.0, 18.0);
    final every = (n / 10).ceil(); // at most ~10 day labels
    for (var d = 0; d < n; d++) {
      final x0 = d * slot + (slot - barW * series.length) / 2;
      if (d == selected) canvas.drawRect(Rect.fromLTWH(d * slot, 0, slot, h), Paint()..color = Zinc.raised);
      for (var s = 0; s < series.length; s++) {
        final v = series[s][d];
        if (maxV <= 0 || v <= 0) continue;
        final bh = (v / maxV * (h - 4)).clamp(2.0, h);
        canvas.drawRRect(
          RRect.fromRectAndCorners(Rect.fromLTWH(x0 + s * barW, h - bh, barW - 1, bh), topLeft: const Radius.circular(2), topRight: const Radius.circular(2)),
          Paint()..color = colors[s],
        );
      }
      if (d % every == 0 || d == n - 1) {
        final tp = TextPainter(
          text: TextSpan(
            text: labels[d],
            style: TextStyle(color: Zinc.muted, fontSize: 10),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(d * slot + (slot - tp.width) / 2, h + 3));
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.series != series || old.selected != selected;
}

/// "Where the money went": one bar per category, biggest first, with its share.
class CategoryBars extends StatelessWidget {
  final List<Map<String, dynamic>> categories;
  final ValueChanged<String>? onTap;
  const CategoryBars({super.key, required this.categories, this.onTap});

  static List<Color> get _palette => [Zinc.accent, _amber, _blue, Color(0xFFA78BFA), _green, Color(0xFF2DD4BF), Color(0xFFF472B6), Color(0xFFFACC15)];

  @override
  Widget build(BuildContext context) {
    final rows = categoryRows(categories);
    final total = rows.fold(0.0, (s, r) => s + r.$2);
    if (total <= 0) return const SizedBox.shrink();
    final top = rows.first.$2;
    return Column(
      children: [
        for (var i = 0; i < rows.length; i++)
          InkWell(
            // "Everything else" groups several categories, so it has nothing single to open.
            onTap: onTap == null || (i == rows.length - 1 && rows.length > 7 && rows[i].$1 == _t('Everything else', 'বাকি সব'))
                ? null
                : () => onTap!(rows[i].$1),
            borderRadius: BorderRadius.circular(6),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          rows[i].$1,
                          style: TextStyle(color: Zinc.text, fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${tk(rows[i].$2)}  ${(rows[i].$2 / total * 100).round()}%',
                        style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: (rows[i].$2 / top).clamp(0.02, 1.0),
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(color: _palette[i % _palette.length], borderRadius: BorderRadius.circular(4)),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Biggest 7 categories, the rest folded into "Everything else".
List<(String, double)> categoryRows(List<Map<String, dynamic>> categories, {int keep = 7}) {
  final all = [for (final c in categories) (c['category'].toString(), (c['amount'] as num).toDouble())]..sort((a, b) => b.$2.compareTo(a.$2));
  if (all.length <= keep + 1) return all;
  final rest = all.skip(keep).fold(0.0, (s, r) => s + r.$2);
  return [...all.take(keep), (_t('Everything else', 'বাকি সব'), rest)];
}

// ======================= "+ Add" (one sheet for every kind of entry) =======================

/// Opens the entry form as a bottom sheet on phones and a dialog on PCs. Returns true when saved.
Future<bool?> showMoneyEntry(
  BuildContext context,
  PosApiService api,
  List<FinancialAccountItem> accounts, {
  MoneyEntry type = MoneyEntry.spent,
  String? fromAccount,
  List<Map<String, dynamic>> shortcuts = const [],
  CashbookTransaction? fix,
}) {
  final form = MoneyEntryForm(api: api, accounts: accounts, type: type, fromAccount: fromAccount, shortcuts: shortcuts, fix: fix);
  if (MediaQuery.sizeOf(context).width < 700) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Zinc.card,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: form,
      ),
    );
  }
  return showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Zinc.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Zinc.border),
      ),
      child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: form),
    ),
  );
}

class MoneyEntryForm extends StatefulWidget {
  final PosApiService api;
  final List<FinancialAccountItem> accounts;
  final MoneyEntry type;
  final String? fromAccount;
  final List<Map<String, dynamic>> shortcuts;

  /// When set, the form re-enters this expense and removes the wrong one after saving.
  final CashbookTransaction? fix;
  const MoneyEntryForm({
    super.key,
    required this.api,
    required this.accounts,
    this.type = MoneyEntry.spent,
    this.fromAccount,
    this.shortcuts = const [],
    this.fix,
  });

  @override
  State<MoneyEntryForm> createState() => _MoneyEntryFormState();
}

class _MoneyEntryFormState extends State<MoneyEntryForm> {
  late MoneyEntry _type = widget.type;
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _other = TextEditingController();
  String _category = expenseCategories.first.$1;
  String _incomeKind = 'Other Income';
  bool _ownerIn = true;
  late String? _from = widget.fromAccount ?? _defaultAccount;
  String? _to;
  DateTime _date = DateTime.now();
  bool _saving = false;
  String? _error;
  late List<Map<String, dynamic>> _sc = [...widget.shortcuts];

  @override
  void initState() {
    super.initState();
    final f = widget.fix;
    if (f != null) {
      final r = f.remarks.split('\n').first;
      final i = r.indexOf(':');
      _type = MoneyEntry.spent;
      _category = i > 0 ? r.substring(0, i).trim() : _category;
      _note.text = i > 0 ? r.substring(i + 1).trim() : '';
      _amount.text = formatBdAmountText(f.amount.toStringAsFixed(0));
      _from = widget.accounts.any((a) => a.account == f.account) ? f.account : _from;
      _date = DateTime.tryParse(f.postingDate) ?? _date;
    }
  }

  String? get _defaultAccount => (widget.accounts.where((a) => a.type == 'Cash').firstOrNull ?? widget.accounts.firstOrNull)?.account;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _other.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amt = parseBdAmount(_amount.text);
    final date = _ymd(_date);
    final note = _note.text.trim();
    if (amt <= 0) return setState(() => _error = _t('Type the amount first.', 'আগে টাকার পরিমাণ লিখুন।'));
    if (_from == null) return setState(() => _error = _t('Pick an account.', 'একটি অ্যাকাউন্ট বাছুন।'));
    setState(() => (_saving = true, _error = null));
    try {
      switch (_type) {
        case MoneyEntry.spent:
          final cat = _category == 'Other Expenses' && _other.text.trim().isNotEmpty ? _other.text.trim() : _category;
          await widget.api.recordExpense(expenseAccount: cat, amount: amt, paymentAccount: _from, remarks: note.isEmpty ? cat : '$cat: $note', date: date);
        case MoneyEntry.received:
          await widget.api.recordOtherIncome(
            amount: amt,
            incomeCategory: _incomeKind,
            receivingAccount: _from,
            description: note.isEmpty ? _incomeKind : note,
            date: date,
          );
        case MoneyEntry.move:
          if (_to == null || _to == _from) throw Exception(_t('Pick a different account to move to.', 'অন্য একটি অ্যাকাউন্ট বাছুন।'));
          await widget.api.recordAccountTransfer(fromAccount: _from, toAccount: _to, amount: amt, date: date, description: note.isEmpty ? null : note);
        case MoneyEntry.owner:
          await widget.api.recordOwnerMoney(
            transactionType: _ownerIn ? 'Contribution' : 'Withdrawal',
            amount: amt,
            account: _from,
            description: note.isEmpty ? null : note,
            date: date,
          );
      }
      if (widget.fix != null) {
        try {
          await widget.api.deleteMoneyEntry(widget.fix!.voucherType, widget.fix!.voucherNo);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _saving = false;
            _error = _t('Saved the new one, but the wrong one could not be removed: $e', 'নতুনটা সংরক্ষণ হয়েছে, কিন্তু ভুলটা মোছা যায়নি: $e');
          });
          return;
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = e.toString().replaceAll('Exception: ', '')));
    }
  }

  // ---- shortcuts: one tap fills the form ----
  void _useShortcut(Map<String, dynamic> s) => setState(() {
    _type = s['type'] == 'received' ? MoneyEntry.received : MoneyEntry.spent;
    if (_type == MoneyEntry.spent && s['category'] != null) _category = '${s['category']}';
    if (_type == MoneyEntry.received && s['category'] != null) _incomeKind = '${s['category']}';
    final amt = (s['amount'] as num?)?.toDouble() ?? 0;
    _amount.text = amt > 0 ? formatBdAmountText(amt.toStringAsFixed(0)) : '';
    if (widget.accounts.any((a) => a.account == s['account'])) _from = '${s['account']}';
    _note.text = '';
    _error = null;
  });

  Future<void> _saveShortcut() async {
    final amt = parseBdAmount(_amount.text);
    final cat = _type == MoneyEntry.spent ? _category : _incomeKind;
    final label = expenseCategories.where((c) => c.$1 == cat).map((c) => _t(c.$1, c.$2)).firstOrNull ?? cat;
    final name = TextEditingController(text: label);
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text(_t('Save as shortcut', 'শর্টকাট হিসেবে রাখুন'), style: TextStyle(color: Zinc.text)),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _field(name, _t('Name, e.g. Morning tea', 'নাম, যেমন সকালের চা'), autofocus: true),
              const SizedBox(height: 10),
              Text(
                amt > 0
                    ? _t(
                        'Saves ${tk(amt)}, the category and the account. Next time: one tap, then Save.',
                        '${tk(amt)}, খাত ও অ্যাকাউন্ট সংরক্ষণ হবে। পরের বার: এক চাপ, তারপর সংরক্ষণ।',
                      )
                    : _t('No amount typed: you will type it each time.', 'টাকা লেখা নেই: প্রতিবার লিখে দেবেন।'),
                style: TextStyle(color: Zinc.muted, fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t('Save', 'সংরক্ষণ')),
          ),
        ],
      ),
    );
    if (ok != true || name.text.trim().isEmpty) return;
    final next = [
      ..._sc,
      {'name': name.text.trim(), 'type': _type == MoneyEntry.received ? 'received' : 'spent', 'category': cat, 'amount': amt, 'account': _from},
    ];
    try {
      await widget.api.saveMoneyShortcuts(next);
      setState(() => _sc = next);
    } catch (e) {
      setState(() => _error = e.toString().replaceAll('Exception: ', ''));
    }
  }

  Future<void> _removeShortcut(Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // not closed by a stray tap while money is being saved
      builder: (ctx) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text('${_t('Remove shortcut', 'শর্টকাট মুছবেন')} "${s['name']}"?', style: TextStyle(color: Zinc.text)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Keep', 'রাখুন'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: _red),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_t('Remove', 'মুছুন')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final next = [..._sc]..remove(s);
    try {
      await widget.api.saveMoneyShortcuts(next);
      setState(() => _sc = next);
    } catch (_) {}
  }

  Widget _shortcutBar() => SizedBox(
    height: 40,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final s in _sc)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: GestureDetector(
              onLongPress: () => _removeShortcut(s),
              onSecondaryTap: () => _removeShortcut(s),
              child: ActionChip(
                backgroundColor: Zinc.raised,
                side: BorderSide(color: Zinc.border),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
                avatar: Icon(
                  expenseCategories.where((c) => c.$1 == s['category']).map((c) => c.$3).firstOrNull ??
                      (s['type'] == 'received' ? Icons.south_west : Icons.bolt),
                  size: 16,
                  color: _amber,
                ),
                label: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '${s['name']}',
                        style: TextStyle(color: Zinc.text),
                      ),
                      if (((s['amount'] as num?) ?? 0) > 0)
                        TextSpan(
                          text: '  ${tk((s['amount'] as num).toDouble())}',
                          style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
                        ),
                    ],
                  ),
                ),
                onPressed: () => _useShortcut(s),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _accountChips(String? value, ValueChanged<String> onPick) => Wrap(
    spacing: 6,
    runSpacing: 6,
    children: [for (final a in widget.accounts) _chip('${a.name}  ${tk(a.balance)}', value == a.account, () => onPick(a.account))],
  );

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text(s, style: TextStyle(color: Zinc.muted, fontSize: 12)),
  );

  @override
  Widget build(BuildContext context) {
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): _save},
      // Save stays pinned under the scrolling form so it is always one tap away on a phone.
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.fix != null)
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: _amber.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined, color: _amber, size: 18),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _t(
                                'Fixing an entry: change what was wrong and Save. The old one is removed.',
                                'লেনদেন ঠিক করছেন: ভুলটা বদলে সংরক্ষণ করুন। পুরোনোটা মুছে যাবে।',
                              ),
                              style: TextStyle(color: _amber, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (widget.fix == null && _sc.isNotEmpty) ...[
                    Text(_t('Shortcuts', 'শর্টকাট'), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    const SizedBox(height: 6),
                    _shortcutBar(),
                    const SizedBox(height: 12),
                  ],
                  if (widget.fix == null)
                    SegmentedButton<MoneyEntry>(
                      showSelectedIcon: false,
                      style: SegmentedButton.styleFrom(
                        backgroundColor: Zinc.raised,
                        foregroundColor: Zinc.muted,
                        selectedBackgroundColor: Zinc.accent,
                        selectedForegroundColor: Zinc.text,
                        side: BorderSide(color: Zinc.border),
                      ),
                      segments: [
                        ButtonSegment(value: MoneyEntry.spent, label: Text(_t('Spent', 'খরচ'))),
                        ButtonSegment(value: MoneyEntry.received, label: Text(_t('Received', 'আয়'))),
                        ButtonSegment(value: MoneyEntry.move, label: Text(_t('Move', 'স্থানান্তর'))),
                        ButtonSegment(value: MoneyEntry.owner, label: Text(_t('Owner', 'মালিক'))),
                      ],
                      selected: {_type},
                      onSelectionChanged: (s) => setState(() => _type = s.first),
                    ),
                  const SizedBox(height: 16),
                  _field(_amount, _t('How much?', 'কত টাকা?'), money: true, autofocus: true, onSubmitted: (_) => _save(), fontSize: 26),
                  if (_type == MoneyEntry.spent) ...[
                    _label(_t('For what?', 'কিসের জন্য?')),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final c in expenseCategories)
                          ChoiceChip(
                            avatar: Icon(c.$3, size: 16, color: _category == c.$1 ? Zinc.text : Zinc.muted),
                            label: Text(_t(c.$1, c.$2)),
                            selected: _category == c.$1,
                            showCheckmark: false,
                            selectedColor: Zinc.accent,
                            backgroundColor: Zinc.card,
                            side: BorderSide(color: Zinc.border),
                            labelStyle: TextStyle(color: _category == c.$1 ? Zinc.text : Zinc.muted),
                            onSelected: (_) => setState(() => _category = c.$1),
                          ),
                      ],
                    ),
                    if (_category == 'Other Expenses') ...[
                      const SizedBox(height: 8),
                      _field(_other, _t('Name it (optional), e.g. Generator fuel', 'নাম দিন (ঐচ্ছিক)')),
                    ],
                    _label(_t('Paid from', 'কোথা থেকে দিলেন')),
                    _accountChips(_from, (a) => setState(() => _from = a)),
                  ],
                  if (_type == MoneyEntry.received) ...[
                    _label(_t('What kind?', 'কী ধরনের?')),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final k in [('Other Income', 'অন্যান্য আয়'), ('Commission', 'কমিশন'), ('Refund', 'ফেরত'), ('Interest', 'সুদ/মুনাফা')])
                          _chip(_t(k.$1, k.$2), _incomeKind == k.$1, () => setState(() => _incomeKind = k.$1)),
                      ],
                    ),
                    _label(_t('Received into', 'কোথায় এলো')),
                    _accountChips(_from, (a) => setState(() => _from = a)),
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _t('Sales and customer dues are recorded at the counter, not here.', 'বিক্রি ও কাস্টমারের বাকি কাউন্টারে নিন, এখানে নয়।'),
                        style: TextStyle(color: Zinc.muted, fontSize: 11),
                      ),
                    ),
                  ],
                  if (_type == MoneyEntry.move) ...[
                    _label(_t('From', 'থেকে')),
                    _accountChips(_from, (a) => setState(() => _from = a)),
                    _label(_t('To', 'তে')),
                    _accountChips(_to, (a) => setState(() => _to = a)),
                  ],
                  if (_type == MoneyEntry.owner) ...[
                    _label(_t('Owner', 'মালিক')),
                    Wrap(
                      spacing: 6,
                      children: [
                        _chip(_t('Put money in', 'টাকা দিলেন'), _ownerIn, () => setState(() => _ownerIn = true)),
                        _chip(_t('Took money out', 'টাকা নিলেন'), !_ownerIn, () => setState(() => _ownerIn = false)),
                      ],
                    ),
                    _label(_ownerIn ? _t('Into', 'কোথায়') : _t('From', 'কোথা থেকে')),
                    _accountChips(_from, (a) => setState(() => _from = a)),
                  ],
                  _label(_t('When?', 'কবে?')),
                  Wrap(
                    spacing: 6,
                    children: [
                      _chip(_t('Today', 'আজ'), DateUtils.isSameDay(_date, DateTime.now()), () => setState(() => _date = DateTime.now())),
                      _chip(_t('Yesterday', 'গতকাল'), DateUtils.isSameDay(_date, yesterday), () => setState(() => _date = yesterday)),
                      _chip(
                        DateUtils.isSameDay(_date, DateTime.now()) || DateUtils.isSameDay(_date, yesterday) ? _t('Pick date…', 'তারিখ…') : _ymd(_date),
                        !DateUtils.isSameDay(_date, DateTime.now()) && !DateUtils.isSameDay(_date, yesterday),
                        () async {
                          final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2024), lastDate: DateTime.now());
                          if (d != null) setState(() => _date = d);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _field(_note, _t('Note (optional)', 'নোট (ঐচ্ছিক)'), onSubmitted: (_) => _save()),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(_error!, style: TextStyle(color: _red)),
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
          if (widget.fix == null && (_type == MoneyEntry.spent || _type == MoneyEntry.received))
            Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: const EdgeInsets.only(left: 10),
                child: TextButton.icon(
                  onPressed: _saveShortcut,
                  icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                  label: Text(_t('Save as shortcut', 'শর্টকাট হিসেবে রাখুন')),
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                onPressed: _saving ? null : _save,
                child: _saving
                    ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.text))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_t('Save', 'সংরক্ষণ'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                          const SizedBox(width: 8),
                          const _Kbd('Enter'),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// Tillpost Reports — the shop's numbers in plain words, built like Finance (Money): one big number per card,
// "vs previous period" pills, charts you can touch, and a "What stands out" card that reads the numbers for you.
// The old detailed report screen (data health, AI advisor) stays one tap away under ⋮ → Advanced.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/localization_service.dart';
import '../../services/pos_api_service.dart';
import '../mobile/mobile_theme.dart';
import '../money/money_home.dart';

String _t(String en, String bn) => LocalizationService().isBangla ? bn : en;

Color get _green => Zinc.ok;
Color get _red => Zinc.error;
Color get _amber => Zinc.warn;
Color get _blue => Zinc.info;
const _violet = Color(0xFFA78BFA);
const _teal = Color(0xFF2DD4BF);

String _ymd(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
double _n(Object? v) => (v as num?)?.toDouble() ?? double.tryParse('${v ?? ''}') ?? 0;
List<Map<String, dynamic>> _list(Object? v) => ((v as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();

String _mon(DateTime d) {
  const en = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const bn = ['জানু', 'ফেব্রু', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', 'জুলাই', 'আগস্ট', 'সেপ্টে', 'অক্টো', 'নভে', 'ডিসে'];
  return _t(en[d.month - 1], bn[d.month - 1]);
}

/// The chosen period and the one before it, as (from, to) dates.
({DateTime from, DateTime to, DateTime prevFrom, DateTime prevTo}) reportRange(String period, DateTime now) {
  final t = DateTime(now.year, now.month, now.day);
  switch (period) {
    case 'today':
      final y = t.subtract(const Duration(days: 1));
      return (from: t, to: t, prevFrom: y, prevTo: y);
    case '7d':
      return (from: t.subtract(const Duration(days: 6)), to: t, prevFrom: t.subtract(const Duration(days: 13)), prevTo: t.subtract(const Duration(days: 7)));
    case 'last_month':
      return (from: DateTime(t.year, t.month - 1), to: DateTime(t.year, t.month, 0), prevFrom: DateTime(t.year, t.month - 2), prevTo: DateTime(t.year, t.month - 1, 0));
    default: // this month so far vs the same days of last month
      final lastDay = DateTime(t.year, t.month, 0).day;
      return (from: DateTime(t.year, t.month), to: t, prevFrom: DateTime(t.year, t.month - 1), prevTo: DateTime(t.year, t.month - 1, math.min(t.day, lastDay)));
  }
}

/// % change, or null when there is nothing to compare with.
double? pctChange(double now, double before) => before.abs() < 0.5 ? null : (now - before) / before.abs() * 100;

/// One plain-language finding for "What stands out".
typedef Insight = ({IconData icon, Color color, String text, int tab});

/// Reads the numbers and writes the few things worth knowing, most important first.
List<Insight> buildInsights({
  required Map<String, dynamic> sales,
  required Map<String, dynamic> prev,
  required Map<String, dynamic> stock,
  required Map<String, dynamic> customers,
  required String vsLabel,
}) {
  final out = <Insight>[];
  final s = (sales['summary'] as Map?) ?? const {}, p = (prev['summary'] as Map?) ?? const {};
  final gross = _n(s['gross_sales']), prevGross = _n(p['gross_sales']);
  final ch = pctChange(gross, prevGross);
  if (ch != null) {
    out.add((
      icon: ch >= 0 ? Icons.trending_up : Icons.trending_down,
      color: ch >= 0 ? _green : _red,
      text: _t('Sales ${ch >= 0 ? 'up' : 'down'} ${ch.abs().round()}% $vsLabel (${tk(gross)} vs ${tk(prevGross)}).', 'বিক্রি $vsLabel ${ch.abs().round()}% ${ch >= 0 ? 'বেশি' : 'কম'} (${tk(gross)} বনাম ${tk(prevGross)})।'),
      tab: 1,
    ));
  }
  final losers = _list(sales['loss_makers']);
  if (losers.isNotEmpty) {
    out.add((
      icon: Icons.warning_amber_rounded,
      color: _red,
      text: _t(
        '${losers.length} product${losers.length == 1 ? '' : 's'} sold below cost, e.g. ${losers.first['item_name']} (${tk(_n(losers.first['gross_profit']))}). Check its price or cost.',
        '${losers.length}টি পণ্য কেনা দামের নিচে বিক্রি হয়েছে, যেমন ${losers.first['item_name']} (${tk(_n(losers.first['gross_profit']))})। দাম বা খরচ দেখুন।',
      ),
      tab: 1,
    ));
  }
  final margin = _n(s['gross_margin_pct']);
  if (gross > 0) {
    out.add(
      margin >= 30
          ? (icon: Icons.verified_outlined, color: _green, text: _t('Healthy profit margin: ${margin.round()}% of sales is profit.', 'লাভের হার ভালো: বিক্রির ${margin.round()}% লাভ।'), tab: 1)
          : (
              icon: Icons.percent,
              color: margin >= 20 ? _amber : _red,
              text: _t('Profit margin is ${margin.round()}% — below the 30% a shop like ours aims for.', 'লাভের হার ${margin.round()}% — আমাদের মতো দোকানের লক্ষ্য ৩০%।'),
              tab: 1,
            ),
    );
  }
  final dead = (stock['dead_stock'] as Map?) ?? const {};
  final tied = _n(dead['total_tied_up_capital']);
  if (tied > 0) {
    out.add((
      icon: Icons.inventory_2_outlined,
      color: _amber,
      text: _t(
        '${tkShort(tied)} is stuck in ${dead['total_dead_stock_items']} products that haven\'t sold lately — good candidates for a fair discount.',
        '${tkShort(tied)} আটকে আছে ${dead['total_dead_stock_items']}টি পণ্যে যা অনেকদিন বিক্রি হয়নি — মেলায় ছাড় দেওয়ার মতো।',
      ),
      tab: 2,
    ));
  }
  final cats = _list(sales['category_performance']);
  if (cats.isNotEmpty && _n(cats.first['share_pct']) >= 30) {
    out.add((
      icon: Icons.category_outlined,
      color: _blue,
      text: _t('${cats.first['category']} brings ${_n(cats.first['share_pct']).round()}% of sales.', '${cats.first['category']} থেকে আসে বিক্রির ${_n(cats.first['share_pct']).round()}%।'),
      tab: 1,
    ));
  }
  final days = _list(sales['day_of_week_distribution'])..sort((a, b) => _n(b['sales']).compareTo(_n(a['sales'])));
  if (days.isNotEmpty && _n(days.first['sales']) > 0) {
    out.add((
      icon: Icons.event_available_outlined,
      color: _violet,
      text: _t('Busiest day: ${days.first['day']} (${tk(_n(days.first['sales']))}).', 'সবচেয়ে বেশি বিক্রির দিন: ${days.first['day']} (${tk(_n(days.first['sales']))})।'),
      tab: 1,
    ));
  }
  final hours = _list(sales['hourly_distribution'])..sort((a, b) => _n(b['sales']).compareTo(_n(a['sales'])));
  if (hours.isNotEmpty && _n(hours.first['sales']) > 0) {
    final h = int.tryParse('${hours.first['hour']}'.split(':').first) ?? 0;
    String fmt(int x) => '${x % 12 == 0 ? 12 : x % 12}${x < 12 ? 'am' : 'pm'}';
    out.add((
      icon: Icons.schedule,
      color: _teal,
      text: _t('Busiest hour: ${fmt(h)}–${fmt(h + 1)}. Keep the counter staffed then.', 'সবচেয়ে ব্যস্ত সময়: ${fmt(h)}–${fmt(h + 1)}। তখন কাউন্টারে লোক রাখুন।'),
      tab: 1,
    ));
  }
  final dues = _n(((customers['halkhata_ageing'] as Map?) ?? const {})['total_outstanding']);
  if (dues > 0) {
    out.add((
      icon: Icons.people_outline,
      color: _amber,
      text: _t('Customers owe ${tk(dues)} (halkhata).', 'কাস্টমারের বাকি ${tk(dues)} (হালখাতা)।'),
      tab: 3,
    ));
  }
  return out.take(6).toList();
}

class ReportsHome extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onOpenAdvanced;
  final VoidCallback? onReturnHome;
  /// The app keeps this screen alive; becoming shown again refreshes it (old numbers stay until then).
  final bool isActive;
  const ReportsHome({super.key, required this.apiService, this.onOpenAdvanced, this.onReturnHome, this.isActive = true});

  @override
  State<ReportsHome> createState() => _ReportsHomeState();
}

class _ReportsHomeState extends State<ReportsHome> with SingleTickerProviderStateMixin {
  @override
  void didUpdateWidget(ReportsHome old) {
    super.didUpdateWidget(old);
    if (widget.isActive && !old.isActive) _load();
  }

  late final TabController _tabs = TabController(length: 4, vsync: this);
  String _period = 'this_month';
  Map<String, dynamic> _sales = const {}, _prev = const {}, _stock = const {}, _customers = const {}, _vat = const {};
  bool _loading = true;
  String? _error;
  String _productSort = 'revenue';

  static const _periods = {'today': ('Today', 'আজ'), '7d': ('7 days', '৭ দিন'), 'this_month': ('This month', 'এই মাস'), 'last_month': ('Last month', 'গত মাস')};

  String get _vsLabel => switch (_period) {
    'today' => _t('vs yesterday', 'গতকালের চেয়ে'),
    '7d' => _t('vs the 7 days before', 'আগের ৭ দিনের চেয়ে'),
    'last_month' => _t('vs the month before', 'তার আগের মাসের চেয়ে'),
    _ => _t('vs the same days last month', 'গত মাসের একই সময়ের চেয়ে'),
  };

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
    final r = reportRange(_period, DateTime.now());
    final api = widget.apiService;
    Future<Map<String, dynamic>> get(String m, DateTime a, DateTime b) => api.getReportData(m, fromDate: _ymd(a), toDate: _ymd(b));
    try {
      final res = await Future.wait([
        get('get_sales_analytics', r.from, r.to),
        get('get_sales_analytics', r.prevFrom, r.prevTo),
        get('get_inventory_intelligence', r.from, r.to).catchError((_) => <String, dynamic>{}),
        get('get_customer_intelligence', r.from, r.to).catchError((_) => <String, dynamic>{}),
        // An older shop server has no VAT report yet.
        get('get_vat_report', r.from, r.to).catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      setState(() {
        _sales = res[0];
        _prev = res[1];
        _stock = res[2];
        _customers = res[3];
        _vat = res[4];
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (mounted) setState(() => (_error = e.toString().replaceAll('PosApiException: ', ''), _loading = false));
    }
  }

  Map get _sum => (_sales['summary'] as Map?) ?? const {};
  Map get _prevSum => (_prev['summary'] as Map?) ?? const {};

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    return Scaffold(
      backgroundColor: Zinc.canvas,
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
                  (Icons.insights_outlined, Icons.insights, 'Overview', 'সারসংক্ষেপ'),
                  (Icons.trending_up, Icons.trending_up, 'Sales', 'বিক্রি'),
                  (Icons.inventory_2_outlined, Icons.inventory_2, 'Stock', 'স্টক'),
                  (Icons.people_outline, Icons.people, 'Customers', 'কাস্টমার'),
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
                indicatorColor: Zinc.accent,
                labelColor: Zinc.text,
                unselectedLabelColor: Zinc.muted,
                tabs: [
                  Tab(text: _t('Overview', 'সারসংক্ষেপ')),
                  Tab(text: _t('Sales & profit', 'বিক্রি ও লাভ')),
                  Tab(text: _t('Stock', 'স্টক')),
                  Tab(text: _t('Customers & VAT', 'কাস্টমার ও ভ্যাট')),
                ],
              ),
            ),
          Expanded(
            child: _loading && _sales.isEmpty
                ? Center(child: CircularProgressIndicator(color: Zinc.accent))
                : _error != null && _sales.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, style: TextStyle(color: _red), textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        OutlinedButton(onPressed: _load, child: Text(_t('Try again', 'আবার চেষ্টা'))),
                      ],
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    child: TabBarView(controller: _tabs, children: [_overview(compact), _salesTab(compact), _stockTab(compact), _customersTab(compact)]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _header(bool compact) {
    final pills = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: MPillTabs<String>(
        items: [for (final e in _periods.entries) (e.key, _t(e.value.$1, e.value.$2))],
        value: _period,
        onChanged: (v) {
          setState(() => _period = v);
          _load();
        },
      ),
    );
    final menu = PopupMenuButton<String>(
      icon: Icon(Icons.more_vert, color: Zinc.muted),
      color: Zinc.raised,
      onSelected: (v) => switch (v) {
        'refresh' => _load(),
        'advanced' => widget.onOpenAdvanced?.call(),
        'home' => widget.onReturnHome?.call(),
        _ => null,
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'refresh', child: Text(_t('Refresh', 'রিফ্রেশ'))),
        if (widget.onOpenAdvanced != null) PopupMenuItem(value: 'advanced', child: Text(_t('Advanced (detailed reports, data health)', 'বিস্তারিত রিপোর্ট ও ডেটা হেলথ'))),
        if (widget.onReturnHome != null) PopupMenuItem(value: 'home', child: Text(_t('Back to POS', 'পিওএস-এ ফিরুন'))),
      ],
    );
    return Container(
      color: Zinc.card,
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, 10, compact ? 12 : 20, 8),
      child: Row(
        children: [
          if (!compact) ...[
            Icon(Icons.insights, color: Zinc.accent),
            const SizedBox(width: 10),
            Text(
              _t('Reports', 'রিপোর্ট'),
              style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(width: 20),
          ],
          Expanded(child: Align(alignment: Alignment.centerLeft, child: pills)),
          if (_loading) Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.accent))),
          menu,
        ],
      ),
    );
  }

  Widget _layout(bool compact, List<Widget> left, List<Widget> right) {
    List<Widget> gap(List<Widget> w) => [for (final x in w) Padding(padding: const EdgeInsets.only(bottom: 12), child: x)];
    return ListView(
      padding: EdgeInsets.fromLTRB(compact ? 12 : 20, compact ? 12 : 20, compact ? 12 : 20, 32),
      children: compact
          ? gap([...left, ...right])
          : [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: Column(children: gap(left))),
                  const SizedBox(width: 16),
                  Expanded(flex: 2, child: Column(children: gap(right))),
                ],
              ),
            ],
    );
  }

  Widget _delta(double now, double before, {bool upIsGood = true}) {
    final ch = pctChange(now, before);
    if (ch == null) return const SizedBox.shrink();
    final good = (ch >= 0) == upIsGood;
    return mPill('${ch.abs().round()}% ${_t('vs before', 'আগের চেয়ে')}', ch.abs() < 1 ? Zinc.muted : (good ? _green : _red), icon: ch >= 0 ? Icons.arrow_upward : Icons.arrow_downward);
  }

  // ---------------- Overview ----------------
  Widget _overview(bool compact) {
    final gross = _n(_sum['gross_sales']), prevGross = _n(_prevSum['gross_sales']);
    final count = _n(_sum['invoice_count']), units = _n(_sum['units_sold']);
    final profit = _n(_sum['gross_profit']), prevProfit = _n(_prevSum['gross_profit']);
    final margin = _n(_sum['gross_margin_pct']);
    final days = _list(_sales['daily_trend']), prevDays = _list(_prev['daily_trend']);

    final hero = MCard(
      title: _t('Sales', 'বিক্রি'),
      info: _t(
        'Everything customers paid for in this period (after returns), with the period before for comparison. The grey dashed line is the period before, day by day.',
        'এই সময়ে কাস্টমার যা কিনেছে (ফেরত বাদে), আগের সময়ের সাথে তুলনা। ধূসর ডটেড লাইন = আগের সময়।',
      ),
      action: _delta(gross, prevGross),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mBig(tk(gross), size: compact ? 32 : 36),
          const SizedBox(height: 2),
          Text(
            '${count.round()} ${_t('sales', 'বিক্রি')} · ${_t('avg', 'গড়')} ${tk(count > 0 ? gross / count : 0)}${units > 0 ? ' · ${units.round()} ${_t('pieces', 'পিস')}' : ''}',
            style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
          ),
          const SizedBox(height: 14),
          if (days.length > 1)
            MLineChart(
              height: 140,
              series: [
                (values: [for (final d in prevDays) _n(d['total'])], color: Zinc.muted, dashed: true, fill: false, label: _t('Before', 'আগে')),
                (values: [for (final d in days) _n(d['total'])], color: Zinc.accent, dashed: false, fill: true, label: _t('This period', 'এই সময়')),
              ],
              xLabel: (i) {
                final d = DateTime.tryParse('${days[math.min(i, days.length - 1)]['date']}');
                return d == null ? '' : '${d.day} ${_mon(d)}';
              },
            )
          else
            _HourBars(hours: _list(_sales['hourly_distribution'])),
        ],
      ),
    );

    final profitCard = MCard(
      title: _t('Profit', 'লাভ'),
      info: _t(
        'Sales minus what the goods cost us (cost of goods). Rent, salary and bills are not taken off here — see Finance for those. A shop like ours aims for 30% or more.',
        'বিক্রি থেকে মালের কেনা দাম বাদ দিয়ে। ভাড়া, বেতন, বিল এখানে বাদ নয় — ফাইন্যান্সে দেখুন। আমাদের মতো দোকানের লক্ষ্য ৩০% বা বেশি।',
      ),
      action: _delta(profit, prevProfit),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              mBig(tk(profit), size: 28, color: profit < 0 ? _red : Zinc.text),
              const SizedBox(width: 10),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: mPill('${margin.round()}% ${_t('margin', 'হার')}', margin >= 30 ? _green : (margin >= 20 ? _amber : _red)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          MSegmentBar(
            parts: [
              (_t('Cost of goods', 'মালের দাম'), math.max(0, gross - profit).toDouble(), Zinc.muted),
              (_t('Profit', 'লাভ'), math.max(0, profit).toDouble(), _green),
            ],
          ),
        ],
      ),
    );

    final insights = buildInsights(sales: _sales, prev: _prev, stock: _stock, customers: _customers, vsLabel: _vsLabel);
    final insightCard = MCard(
      title: _t('What stands out', 'যা চোখে পড়ার মতো'),
      info: _t('The app reads this period\'s numbers and writes down what is worth knowing. Tap one to see the details.', 'অ্যাপ এই সময়ের হিসাব পড়ে জানার মতো বিষয়গুলো লেখে। বিস্তারিত দেখতে চাপুন।'),
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
      child: Column(
        children: [
          if (insights.isEmpty) Padding(padding: const EdgeInsets.all(8), child: mLabel(_t('Nothing unusual — sell a few things and check back.', 'বিশেষ কিছু নেই।'))),
          for (final i in insights)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _tabs.animateTo(i.tab),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(color: i.color.withValues(alpha: 0.15), shape: BoxShape.circle),
                      child: Icon(i.icon, size: 16, color: i.color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(i.text, style: TextStyle(color: Zinc.text, fontSize: 13, height: 1.35)),
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 18, color: Zinc.muted),
                  ],
                ),
              ),
            ),
        ],
      ),
    );

    final top = _list(_sales['top_by_revenue']).take(5).toList();
    final best = top.isEmpty ? 1.0 : _n(top.first['revenue']);
    final topCard = MCard(
      title: _t('Best sellers', 'সেরা বিক্রি'),
      action: TextButton(onPressed: () => _tabs.animateTo(1), child: Text(_t('All', 'সব'))),
      child: Column(
        children: [
          if (top.isEmpty) mLabel(_t('No sales in this period.', 'এই সময়ে বিক্রি নেই।')),
          for (var i = 0; i < top.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 22,
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(color: Zinc.muted, fontWeight: FontWeight.w700),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${top[i]['item_name']}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: Zinc.text, fontSize: 13),
                              ),
                            ),
                            Text(
                              tk(_n(top[i]['revenue'])),
                              style: TextStyle(color: Zinc.text, fontSize: 13, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        mProgress(best <= 0 ? 0 : _n(top[i]['revenue']) / best, color: Zinc.accent, height: 4),
                        const SizedBox(height: 2),
                        Text('${_n(top[i]['qty_sold']).round()} ${_t('sold', 'বিক্রি')} · ${tk(_n(top[i]['gross_profit']))} ${_t('profit', 'লাভ')}', style: TextStyle(color: Zinc.muted, fontSize: 11)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    final pay = _list(_sales['payment_mix']);
    final payColors = [_green, Color(0xFFF472B6), _amber, _blue, _violet, _teal];
    final payCard = MCard(
      title: _t('How customers paid', 'কীভাবে টাকা দিয়েছে'),
      child: pay.isEmpty
          ? mLabel(_t('No payments yet.', 'এখনো কিছু নেই।'))
          : MSegmentBar(parts: [for (var i = 0; i < pay.length; i++) ('${pay[i]['mode']}', _n(pay[i]['total']), payColors[i % payColors.length])]),
    );

    final dead = (_stock['dead_stock'] as Map?) ?? const {};
    final stockCard = MCard(
      title: _t('Stock', 'স্টক'),
      action: TextButton(onPressed: () => _tabs.animateTo(2), child: Text(_t('Details', 'বিস্তারিত'))),
      child: Row(
        children: [
          Expanded(child: mMetric(_t('Stock value', 'স্টকের দাম'), tkShort(_n(_stock['total_valuation'])))),
          Expanded(child: mMetric(_t('Not selling', 'বিক্রি হচ্ছে না'), tkShort(_n(dead['total_tied_up_capital'])), color: _amber)),
          Expanded(child: mMetric(_t('Waiting to shelve', 'তাকে তোলা বাকি'), '${_n(((_stock['pending_intake'] as Map?) ?? const {})['total_pending_qty']).round()}')),
        ],
      ),
    );

    // Phones read top to bottom: the findings right after the headline number.
    return compact
        ? _layout(compact, [hero, insightCard, profitCard, topCard, payCard, stockCard], const [])
        : _layout(compact, [hero, profitCard, topCard], [insightCard, payCard, stockCard]);
  }

  // ---------------- Sales & profit ----------------
  Widget _salesTab(bool compact) {
    final days = _list(_sales['daily_trend']);
    final cats = _list(_sales['category_performance']);
    final products = _list(switch (_productSort) {
      'profit' => _sales['top_by_profit'],
      'units' => _sales['top_by_units'],
      _ => _sales['top_by_revenue'],
    });
    final losers = _list(_sales['loss_makers']), returns = _list(_sales['highest_return_products']);

    final daily = MCard(
      title: _t('Sales by day', 'দিন অনুযায়ী বিক্রি'),
      child: days.length > 1 ? MoneyBars(days: days, series: const ['total'], colors: [Zinc.accent]) : _HourBars(hours: _list(_sales['hourly_distribution'])),
    );
    final when = MCard(
      title: _t('When customers buy', 'কখন কাস্টমার কেনে'),
      info: _t('Sales by day of the week and by hour, so you know when to have more people at the counter. The busiest bar is highlighted.', 'সপ্তাহের দিন ও ঘণ্টা অনুযায়ী বিক্রি — কখন কাউন্টারে বেশি লোক দরকার বুঝতে। সবচেয়ে বেশি দাগটি উজ্জ্বল।'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mLabel(_t('By day of the week', 'সপ্তাহের দিন')),
          const SizedBox(height: 6),
          _Bars(values: [for (final d in _list(_sales['day_of_week_distribution'])) _n(d['sales'])], labels: [for (final d in _list(_sales['day_of_week_distribution'])) '${d['day']}'.substring(0, 3)]),
          const SizedBox(height: 14),
          mLabel(_t('By hour', 'ঘণ্টা')),
          const SizedBox(height: 6),
          _HourBars(hours: _list(_sales['hourly_distribution'])),
        ],
      ),
    );
    final catCard = MCard(
      title: _t('By category', 'ক্যাটাগরি অনুযায়ী'),
      info: _t('Sales, profit and margin for each category. The bar shows its share of all sales.', 'প্রতি ক্যাটাগরির বিক্রি, লাভ ও লাভের হার। দাগ = মোট বিক্রিতে অংশ।'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
      child: Column(
        children: [
          if (cats.isEmpty) Padding(padding: const EdgeInsets.all(12), child: mLabel(_t('No sales in this period.', 'এই সময়ে বিক্রি নেই।'))),
          for (final c in cats)
            MRow(
              leading: mLogo('${c['category']}', _blue),
              title: '${c['category']}',
              subtitle: '${_n(c['qty_sold']).round()} ${_t('sold', 'বিক্রি')} · ${_n(c['share_pct']).round()}% ${_t('of sales', 'বিক্রির')}',
              trailing: mAmount(tk(_n(c['revenue'])), sub: '${tk(_n(c['gross_profit']))} · ${_n(c['gross_margin_pct']).round()}%', subColor: _n(c['gross_profit']) < 0 ? _red : _green),
              bottom: mProgress(_n(c['share_pct']) / 100, color: _blue, height: 4),
            ),
        ],
      ),
    );
    final prodCard = MCard(
      title: _t('Products', 'পণ্য'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
      action: MPillTabs<String>(
        items: [('revenue', _t('Sales', 'বিক্রি')), ('profit', _t('Profit', 'লাভ')), ('units', _t('Pieces', 'পিস'))],
        value: _productSort,
        onChanged: (v) => setState(() => _productSort = v),
      ),
      child: Column(
        children: [
          if (products.isEmpty) Padding(padding: const EdgeInsets.all(12), child: mLabel(_t('No sales in this period.', 'এই সময়ে বিক্রি নেই।'))),
          for (var i = 0; i < products.length; i++)
            MRow(
              leading: SizedBox(
                width: 28,
                child: Center(
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(color: Zinc.muted, fontWeight: FontWeight.w800, fontSize: 15),
                  ),
                ),
              ),
              title: '${products[i]['item_name']}',
              subtitle: '${products[i]['category']} · ${_n(products[i]['qty_sold']).round()} ${_t('sold', 'বিক্রি')}',
              trailing: mAmount(
                _productSort == 'units' ? '${_n(products[i]['qty_sold']).round()} ${_t('pcs', 'পিস')}' : tk(_n(products[i][_productSort == 'profit' ? 'gross_profit' : 'revenue'])),
                sub: _productSort == 'profit' ? '${_n(products[i]['gross_margin_pct']).round()}% ${_t('margin', 'হার')}' : '${tk(_n(products[i]['gross_profit']))} ${_t('profit', 'লাভ')}',
                subColor: _n(products[i]['gross_profit']) < 0 ? _red : null,
              ),
            ),
        ],
      ),
    );
    final problems = [
      if (losers.isNotEmpty)
        MCard(
          title: _t('Sold below cost', 'কেনা দামের নিচে বিক্রি'),
          info: _t('These sold for less than they cost us. Check the selling price, the discount given, or the cost entered when buying.', 'এগুলো কেনা দামের চেয়ে কমে বিক্রি হয়েছে। বিক্রির দাম, ছাড় বা কেনার খরচ ঠিক আছে কিনা দেখুন।'),
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
          child: Column(
            children: [
              for (final p in losers)
                MRow(
                  leading: mLogo('', _red, icon: Icons.trending_down),
                  title: '${p['item_name']}',
                  subtitle: '${_t('sold', 'বিক্রি')} ${tk(_n(p['revenue']))} · ${_t('cost', 'খরচ')} ${tk(_n(p['cogs']))}',
                  trailing: mAmount(tk(_n(p['gross_profit'])), color: _red),
                ),
            ],
          ),
        ),
      if (returns.isNotEmpty)
        MCard(
          title: _t('Most returned', 'সবচেয়ে বেশি ফেরত'),
          padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
          child: Column(
            children: [
              for (final p in returns)
                MRow(
                  leading: mLogo('', _amber, icon: Icons.assignment_return_outlined),
                  title: '${p['item_name']}',
                  subtitle: '${_n(p['returns_qty']).round()} ${_t('returned of', 'ফেরত, মোট')} ${_n(p['qty_sold']).round()}',
                  trailing: mPill('${_n(p['return_rate_pct']).round()}%', _amber),
                ),
            ],
          ),
        ),
    ];
    return _layout(compact, [daily, prodCard], [when, catCard, ...problems]);
  }

  // ---------------- Stock ----------------
  Widget _stockTab(bool compact) {
    final value = _n(_stock['total_valuation']);
    final dead = (_stock['dead_stock'] as Map?) ?? const {};
    final pending = (_stock['pending_intake'] as Map?) ?? const {};
    final ages = _list(_stock['stock_ageing']);
    final ageColors = [_green, _amber, Zinc.warn, _red];
    final cats = _list(_stock['category_distribution'])..sort((a, b) => _n(b['value']).compareTo(_n(a['value'])));
    final topCat = cats.isEmpty ? 1.0 : _n(cats.first['value']);
    final turnover = _list(_stock['turnover_analysis']);

    final summary = MCard(
      title: _t('Stock value', 'স্টকের দাম'),
      info: _t(
        'What everything on the shelves cost us. "Age" shows how long it has been sitting: the more in the red, the more money is stuck.',
        'তাকে থাকা সব মালের কেনা দাম। "বয়স" = কতদিন ধরে পড়ে আছে; লাল যত বেশি, তত টাকা আটকে।',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mBig(tk(value), size: compact ? 30 : 34),
          Text(
            '${cats.fold(0.0, (s, c) => s + _n(c['qty'])).round()} ${_t('pieces', 'পিস')} · ${cats.fold(0.0, (s, c) => s + _n(c['item_count'])).round()} ${_t('products', 'পণ্য')}',
            style: TextStyle(color: Zinc.muted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          mLabel(_t('Age', 'বয়স')),
          const SizedBox(height: 6),
          MSegmentBar(parts: [for (var i = 0; i < ages.length; i++) ('${ages[i]['label']}', _n(ages[i]['value']), ageColors[i % ageColors.length])]),
        ],
      ),
    );
    final deadCard = MCard(
      title: _t('Not selling', 'বিক্রি হচ্ছে না'),
      info: _t('Products that haven\'t sold for a long time, with the money tied up in them. Good candidates for a discount at the fair.', 'অনেকদিন বিক্রি হয়নি এমন পণ্য, আর তাতে কত টাকা আটকে। মেলায় ছাড়ের জন্য ভালো।'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
      action: mPill('${tkShort(_n(dead['total_tied_up_capital']))} · ${dead['total_dead_stock_items'] ?? 0}', _amber),
      child: Column(
        children: [
          for (final d in _list(dead['items']).take(10))
            MRow(
              leading: mLogo('${d['item_name']}', _amber),
              title: '${d['item_name']}',
              subtitle: '${d['suggested_action'] ?? ''}',
              trailing: mAmount(tk(_n(d['stock_value'])), sub: '${_n(d['actual_qty']).round()} ${_t('pcs', 'পিস')}'),
            ),
          if (_list(dead['items']).isEmpty) Padding(padding: const EdgeInsets.all(12), child: mLabel(_t('Everything is selling. 👍', 'সবই বিক্রি হচ্ছে।'))),
        ],
      ),
    );
    final catCard = MCard(
      title: _t('Stock by category', 'ক্যাটাগরি অনুযায়ী স্টক'),
      child: Column(
        children: [
          for (final c in cats.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text('${c['category']}', style: TextStyle(color: Zinc.text, fontSize: 13), overflow: TextOverflow.ellipsis),
                      ),
                      Text(
                        '${tk(_n(c['value']))} · ${_n(c['qty']).round()} ${_t('pcs', 'পিস')}',
                        style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  mProgress(topCat <= 0 ? 0 : _n(c['value']) / topCat, color: _violet, height: 5),
                ],
              ),
            ),
        ],
      ),
    );
    Color moveColor(String s) => s.contains('Fast') ? _green : (s.contains('Slow') ? _amber : (s.contains('Dead') || s.contains('Non') ? _red : Zinc.muted));
    final moveCard = MCard(
      title: _t('Moving fast or slow', 'দ্রুত না ধীরে বিক্রি'),
      info: _t('How much of each product sold in the last 30 days against what is left on the shelf.', 'গত ৩০ দিনে কত বিক্রি হয়েছে আর তাকে কত আছে।'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
      child: Column(
        children: [
          for (final t in turnover.take(12))
            MRow(
              leading: mLogo('${t['item_name']}', moveColor('${t['movement_status']}')),
              title: '${t['item_name']}',
              subtitle: '${_n(t['sold_last_30d']).round()} ${_t('sold in 30 days', 'বিক্রি ৩০ দিনে')} · ${_n(t['qty_on_hand']).round()} ${_t('left', 'আছে')}',
              trailing: mPill('${t['movement_status']}', moveColor('${t['movement_status']}')),
            ),
        ],
      ),
    );
    final pendingCard = MCard(
      title: _t('Bought, not on the shelf yet', 'কেনা হয়েছে, তাকে ওঠেনি'),
      info: _t('Items from purchase memos still waiting to be allocated (sizes/colours and barcodes). Allocate them in Products so they can be sold.', 'কেনার মেমোর মাল যা এখনো ভাগ করা হয়নি (সাইজ/রং ও বারকোড)। বিক্রির জন্য প্রোডাক্টস-এ ভাগ করুন।'),
      child: Row(
        children: [
          Expanded(child: mMetric(_t('Pieces', 'পিস'), '${_n(pending['total_pending_qty']).round()}')),
          Expanded(child: mMetric(_t('Products', 'পণ্য'), '${_n(pending['total_pending_items']).round()}')),
          Expanded(child: mMetric(_t('Value', 'মূল্য'), tkShort(_n(pending['total_pending_value'])))),
        ],
      ),
    );
    return _layout(compact, [summary, deadCard], [pendingCard, catCard, moveCard]);
  }

  // ---------------- Customers & VAT ----------------
  Widget _customersTab(bool compact) {
    final ov = (_customers['customer_overview'] as Map?) ?? const {};
    final vip = _list(_customers['vip_customers']);
    final dues = (_customers['halkhata_ageing'] as Map?) ?? const {};
    final loyalty = (_customers['loyalty_metrics'] as Map?) ?? const {};
    final byRate = _list(_vat['by_rate']);
    final dueColors = [_green, _amber, Zinc.warn, _red];

    final vatCard = MCard(
      title: _t('VAT collected', 'আদায় করা ভ্যাট'),
      info: _t(
        'VAT added on top of prices at the counter in this period — the amount to pay in the VAT return. Split by rate with the sales it was charged on.',
        'এই সময়ে কাউন্টারে দামের উপর যোগ হওয়া ভ্যাট — ভ্যাট রিটার্নে যা দিতে হবে। হার অনুযায়ী ভাগ।',
      ),
      child: _vat.isEmpty
          ? mLabel(_t('The shop server needs updating for the VAT report.', 'ভ্যাট রিপোর্টের জন্য সার্ভার আপডেট দরকার।'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                mBig(tk(_n(_vat['total_vat'])), size: compact ? 30 : 34),
                Text('${_vat['invoices'] ?? 0} ${_t('sales with VAT', 'ভ্যাটসহ বিক্রি')}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                const SizedBox(height: 10),
                for (final r in byRate)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        mPill('${_n(r['rate']).toStringAsFixed(_n(r['rate']) % 1 == 0 ? 0 : 1)}%', _blue),
                        const SizedBox(width: 10),
                        Expanded(child: Text('${_t('on', 'বিক্রি')} ${tk(_n(r['taxable']))}', style: TextStyle(color: Zinc.muted, fontSize: 13))),
                        Text(
                          tk(_n(r['vat'])),
                          style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                        ),
                      ],
                    ),
                  ),
                if (byRate.isEmpty) mLabel(_t('No VAT products sold in this period.', 'এই সময়ে ভ্যাটযুক্ত পণ্য বিক্রি হয়নি।')),
              ],
            ),
    );
    final custCard = MCard(
      title: _t('Customers', 'কাস্টমার'),
      child: Row(
        children: [
          Expanded(child: mMetric(_t('Bought', 'কিনেছেন'), '${ov['active_customers'] ?? 0}')),
          Expanded(child: mMetric(_t('New', 'নতুন'), '${ov['new_in_period'] ?? 0}', color: _green)),
          Expanded(child: mMetric(_t('Registered', 'নিবন্ধিত'), '${ov['total_registered'] ?? 0}')),
        ],
      ),
    );
    final vipCard = MCard(
      title: _t('Best customers', 'সেরা কাস্টমার'),
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 4),
      child: Column(
        children: [
          if (vip.isEmpty) Padding(padding: const EdgeInsets.all(12), child: mLabel(_t('No customer sales yet.', 'এখনো নেই।'))),
          for (final c in vip.take(8))
            MRow(
              leading: mLogo('${c['customer_name']}', _violet),
              title: '${c['customer_name']}',
              subtitle: '${c['visit_count']} ${_t('visits', 'বার')} · ${_t('avg', 'গড়')} ${tk(_n(c['avg_basket']))}',
              trailing: mAmount(tk(_n(c['total_spent']))),
            ),
        ],
      ),
    );
    final buckets = _list(dues['buckets']);
    final duesCard = MCard(
      title: _t('Customer dues (halkhata)', 'কাস্টমারের বাকি (হালখাতা)'),
      info: _t('Money customers still owe, by how long it has been due. Collect it from Finance → Accounts.', 'কাস্টমারের বাকি, কতদিন ধরে। ফাইন্যান্স → অ্যাকাউন্ট থেকে আদায় করুন।'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          mBig(tk(_n(dues['total_outstanding'])), size: 24, color: _n(dues['total_outstanding']) > 0 ? _amber : Zinc.text),
          const SizedBox(height: 10),
          MSegmentBar(parts: [for (var i = 0; i < buckets.length; i++) ('${buckets[i]['label']}', _n(buckets[i]['total']), dueColors[i % dueColors.length])]),
        ],
      ),
    );
    final loyaltyCard = MCard(
      title: _t('Loyalty points', 'লয়্যালটি পয়েন্ট'),
      child: Row(
        children: [
          Expanded(child: mMetric(_t('Given', 'দেওয়া'), '${_n(loyalty['points_issued']).round()}')),
          Expanded(child: mMetric(_t('Used', 'ব্যবহার'), '${_n(loyalty['points_redeemed']).round()}')),
          Expanded(child: mMetric(_t('Owed as discount', 'ছাড় হিসেবে বাকি'), tk(_n(loyalty['liability_bdt'])), color: _amber)),
        ],
      ),
    );
    return _layout(compact, [vatCard, custCard, vipCard], [duesCard, loyaltyCard]);
  }
}

/// Simple bars with labels; the tallest one is highlighted. Tap a bar to read its value.
class _Bars extends StatefulWidget {
  final List<double> values;
  final List<String> labels;
  const _Bars({required this.values, required this.labels});

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> {
  int? _sel;

  @override
  Widget build(BuildContext context) {
    final v = widget.values;
    if (v.isEmpty) return const SizedBox(height: 20);
    final maxV = v.reduce(math.max);
    final best = v.indexOf(maxV);
    final show = _sel ?? best;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${widget.labels[show]}  ${tk(v[show])}',
          style: TextStyle(color: Zinc.text, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 70,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < v.length; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _sel = i),
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _sel = i),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        height: maxV <= 0 ? 3 : math.max(3, 70 * v[i] / maxV),
                        decoration: BoxDecoration(
                          color: i == best ? Zinc.accent : (i == _sel ? Zinc.muted : Zinc.raised),
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            for (var i = 0; i < v.length; i++)
              Expanded(
                child: Text(
                  v.length > 12 && i % 3 != 0 ? '' : widget.labels[i],
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: TextStyle(color: Zinc.muted, fontSize: 9),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Hour-of-day bars from get_sales_analytics' hourly_distribution ("08:00" → "8").
class _HourBars extends StatelessWidget {
  final List<Map<String, dynamic>> hours;
  const _HourBars({required this.hours});

  @override
  Widget build(BuildContext context) => _Bars(
    values: [for (final h in hours) _n(h['sales'])],
    labels: [for (final h in hours) '${int.tryParse('${h['hour']}'.split(':').first) ?? h['hour']}'],
  );
}

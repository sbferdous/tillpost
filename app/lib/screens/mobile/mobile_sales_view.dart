import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/sales_invoice_model.dart';
import '../../services/pos_api_service.dart';
import '../../widgets/piece_return.dart';
import '../online_orders_screen.dart';
import 'mobile_theme.dart';
import '../../widgets/motion.dart';

/// Sales as a sheet: one row per sale (time, customer, pay, pieces, total), grouped by day, with the totals of
/// EVERY sale the filters match pinned at the bottom (server-side, not just the rows loaded). Tap a row for the
/// full story of that sale (MobileSaleDetail).
class MobileSalesView extends StatefulWidget {
  final PosApiService apiService;
  const MobileSalesView({super.key, required this.apiService});

  @override
  State<MobileSalesView> createState() => _MobileSalesViewState();
}

class _MobileSalesViewState extends State<MobileSalesView> {
  static const _pageSize = 50;
  final _rows = <SalesInvoiceListItem>[];
  Map<String, dynamic> _totals = const {};
  String _q = '', _days = 'today', _status = 'All';
  int _page = 1, _count = 0;
  bool _loading = true, _more = false;
  String? _error;
  Timer? _debounce;
  late final _scroll = ScrollController()..addListener(_nearEnd);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _nearEnd() {
    if (_scroll.position.extentAfter < 400 && !_more && !_loading && _rows.length < _count) _load(append: true);
  }

  String _ymd(DateTime d) => d.toIso8601String().substring(0, 10);

  Future<void> _load({bool append = false}) async {
    setState(() => append ? _more = true : _loading = true);
    final now = DateTime.now();
    final back = {'today': 0, '7d': 6, '30d': 29}[_days];
    final page = append ? _page + 1 : 1;
    try {
      final res = await widget.apiService.getSalesInvoices(
        search: _q,
        status: _status,
        fromDate: back == null ? null : _ymd(now.subtract(Duration(days: back))),
        toDate: back == null ? null : _ymd(now),
        page: page,
        pageLength: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        if (!append) _rows.clear();
        _rows.addAll((res['invoices'] as List).cast<SalesInvoiceListItem>());
        _totals = (res['totals'] as Map?)?.cast<String, dynamic>() ?? const {};
        _count = res['total_count'] as int? ?? _rows.length;
        _page = page;
        _error = null;
        _loading = _more = false;
      });
    } catch (e) {
      if (mounted)
        setState(() {
          _error = 'Could not load sales: $e';
          _loading = _more = false;
        });
    }
  }

  void _set(VoidCallback f) {
    setState(f);
    _load();
  }

  Future<void> _open(SalesInvoiceListItem s) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MobileSaleDetail(apiService: widget.apiService, invoiceId: s.id),
      ),
    );
    if (changed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _filters(),
        _headerRow(),
        Expanded(child: _body()),
        _totalsBar(),
      ],
    );
  }

  Widget _filters() {
    const days = [('today', 'Today'), ('7d', '7 days'), ('30d', '30 days'), ('all', 'All')];
    const statuses = ['All', 'Paid', 'Unpaid', 'Overdue', 'Return', 'Cancelled'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 44,
                  child: TextField(
                    key: const ValueKey('mobile_sales_search'),
                    style: TextStyle(color: Zinc.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Sale no. or customer',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      filled: true,
                      fillColor: Zinc.card,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Zinc.border),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Zinc.border),
                      ),
                    ),
                    onChanged: (q) {
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 300), () => _set(() => _q = q.trim()));
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OnlineOrdersButton(apiService: widget.apiService),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final (v, label) in days)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      key: ValueKey('sales_days_$v'),
                      label: Text(label),
                      selected: _days == v,
                      showCheckmark: false,
                      onSelected: (_) => _set(() => _days = v),
                    ),
                  ),
                PopupMenuButton<String>(
                  key: const ValueKey('sales_status'),
                  tooltip: 'Status',
                  initialValue: _status,
                  onSelected: (v) => _set(() => _status = v),
                  itemBuilder: (_) => [for (final s in statuses) PopupMenuItem(value: s, child: Text(s == 'All' ? 'Any status' : s))],
                  child: Chip(
                    avatar: Icon(Icons.filter_list, size: 18, color: _status == 'All' ? Zinc.muted : Zinc.accent),
                    label: Text(_status == 'All' ? 'Any status' : _status, style: TextStyle(color: _status == 'All' ? Zinc.text : Zinc.accent)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static const _wTime = 48.0, _wPay = 70.0, _wQty = 30.0, _wTotal = 86.0;

  Widget _headerRow() {
    TextStyle h = TextStyle(color: Zinc.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Zinc.card,
        border: Border.symmetric(horizontal: BorderSide(color: Zinc.border)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: _wTime,
            child: Text('TIME', style: h),
          ),
          Expanded(child: Text('CUSTOMER', style: h)),
          SizedBox(
            width: _wPay,
            child: Text('PAID BY', style: h),
          ),
          SizedBox(
            width: _wQty,
            child: Text('PCS', style: h, textAlign: TextAlign.right),
          ),
          SizedBox(
            width: _wTotal,
            child: Text('TOTAL', style: h, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) return const SkeletonList(rowHeight: 64);
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Zinc.error),
              ),
              const SizedBox(height: 12),
              OutlinedButton(onPressed: _load, child: const Text('Try again')),
            ],
          ),
        ),
      );
    }
    if (_rows.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.receipt_long_outlined, size: 40, color: Zinc.muted),
            const SizedBox(height: 8),
            Text(_days == 'today' ? 'No sales yet today' : 'No sales found', style: TextStyle(color: Zinc.muted)),
            if (_days == 'today') TextButton(onPressed: () => _set(() => _days = '7d'), child: const Text('Show the last 7 days')),
          ],
        ),
      );
    }
    // rows with a day band whenever the date changes
    final items = <Object>[];
    for (final s in _rows) {
      if (items.isEmpty || (items.lastWhere((o) => o is SalesInvoiceListItem) as SalesInvoiceListItem).postingDate != s.postingDate) {
        items.add(s.postingDate);
      }
      items.add(s);
    }
    return RefreshIndicator(
      color: Zinc.accent,
      onRefresh: _load,
      child: ListView.builder(
        controller: _scroll,
        itemCount: items.length + (_rows.length < _count ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == items.length) {
            return Padding(
              padding: const EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator(color: Zinc.accent)),
            );
          }
          final o = items[i];
          return o is String ? _dayBand(o) : _row(o as SalesInvoiceListItem, i.isEven);
        },
      ),
    );
  }

  Widget _dayBand(String ymd) => Container(
    color: Zinc.raised,
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    child: Text(
      _dayLabel(ymd),
      style: TextStyle(color: Zinc.muted, fontSize: 12, fontWeight: FontWeight.w700),
    ),
  );

  static String _dayLabel(String ymd) {
    final d = DateTime.tryParse(ymd);
    if (d == null) return ymd;
    final today = DateTime.now();
    final diff = DateTime(today.year, today.month, today.day).difference(DateTime(d.year, d.month, d.day)).inDays;
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final date = '${d.day} ${m[d.month - 1]}${d.year == today.year ? '' : ' ${d.year}'}';
    return diff == 0
        ? 'Today · $date'
        : diff == 1
        ? 'Yesterday · $date'
        : date;
  }

  Widget _row(SalesInvoiceListItem s, bool zebra) {
    final returned = s.grandTotal < 0 || s.status == 'Return';
    final cancelled = s.docstatus == 2;
    final faded = cancelled ? Zinc.muted : Zinc.text;
    return Material(
      color: zebra ? Zinc.canvas : Zinc.card.withValues(alpha: 0.5),
      child: InkWell(
        key: ValueKey('sale_${s.id}'),
        onTap: () => _open(s),
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Zinc.border.withValues(alpha: 0.6))),
          ),
          child: Row(
            children: [
              SizedBox(
                width: _wTime,
                child: Text(
                  _hm(s.postingTime),
                  style: TextStyle(color: Zinc.muted, fontSize: 13, fontFeatures: Zinc.tabular),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _walkIn(s) ? 'Walk-in' : s.customerName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _walkIn(s) ? Zinc.muted : faded,
                        fontSize: 14,
                        fontWeight: _walkIn(s) ? FontWeight.w500 : FontWeight.w600,
                        decoration: cancelled ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    Text(
                      _shortNo(s.id) +
                          (cancelled
                              ? ' · cancelled'
                              : returned
                              ? ' · return'
                              : s.outstandingAmount > 0
                              ? ' · owes'
                              : ''),
                      style: TextStyle(color: returned || s.outstandingAmount > 0 ? Zinc.warn : Zinc.muted, fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: _wPay,
                child: Text(
                  s.pay.isEmpty ? '—' : s.pay,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Zinc.muted, fontSize: 12),
                ),
              ),
              SizedBox(
                width: _wQty,
                child: Text(
                  s.qty == 0 ? '' : s.qty.abs().toStringAsFixed(0),
                  textAlign: TextAlign.right,
                  style: TextStyle(color: Zinc.muted, fontSize: 13, fontFeatures: Zinc.tabular),
                ),
              ),
              SizedBox(
                width: _wTotal,
                child: Text(
                  Zinc.taka(s.grandTotal),
                  textAlign: TextAlign.right,
                  style: TextStyle(color: returned ? Zinc.warn : faded, fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static bool _walkIn(SalesInvoiceListItem s) => s.customerName.isEmpty || s.customerName.toLowerCase().startsWith('walk-in');

  static String _hm(String t) {
    final p = t.split(':');
    return p.length >= 2 ? '${p[0].padLeft(2, '0')}:${p[1]}' : t;
  }

  /// ACC-SINV-2026-00055 → #00055 (the full number is on the detail page)
  static String _shortNo(String id) => '#${id.split('-').last}';

  Widget _totalsBar() {
    if (_loading || _rows.isEmpty) return const SizedBox.shrink();
    final t = _totals;
    double n(String k) => (t[k] as num?)?.toDouble() ?? 0;
    final byMode = ((t['by_mode'] as Map?) ?? const {}).cast<String, dynamic>();
    final count = (t['count'] as num?)?.toInt() ?? _count;
    return Container(
      key: const ValueKey('sales_totals'),
      padding: EdgeInsets.fromLTRB(16, 14, 16, 12 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: Zinc.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Zinc.palette.isDark ? Border(top: BorderSide(color: Zinc.border)) : null,
        boxShadow: Zinc.palette.isDark ? null : const [BoxShadow(color: Color(0x141D1617), blurRadius: 24, offset: Offset(0, -6))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  '$count sales · ${n('qty').toStringAsFixed(0)} pcs',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Zinc.muted, fontSize: 13),
                ),
              ),
              Text(
                'TOTAL ',
                style: TextStyle(color: Zinc.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6),
              ),
              Flexible(
                child: FittedBox(
                  child: Text(
                    Zinc.taka(n('total')),
                    style: TextStyle(color: Zinc.text, fontSize: 22, fontWeight: FontWeight.w800, fontFeatures: Zinc.tabular),
                  ),
                ),
              ),
            ],
          ),
          if (byMode.isNotEmpty || n('returns') != 0 || n('outstanding') != 0) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 14,
              runSpacing: 4,
              alignment: WrapAlignment.end,
              children: [
                for (final e in byMode.entries) _cell(e.key, (e.value as num).toDouble(), Zinc.text),
                if (n('returns') != 0) _cell('Returns', n('returns'), Zinc.warn),
                if (n('outstanding') != 0) _cell('Still owed', n('outstanding'), Zinc.warn),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _cell(String label, double v, Color c) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$label ',
          style: TextStyle(color: Zinc.muted, fontSize: 12.5),
        ),
        TextSpan(
          text: Zinc.taka(v),
          style: TextStyle(color: c, fontSize: 13, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
        ),
      ],
    ),
  );
}

/// Everything about one sale: what was sold (and which sticker pieces), how it was paid, who sold it and when,
/// returns, "to check" notes, the receipt. Pops `true` when something changed (a piece taken back).
class MobileSaleDetail extends StatefulWidget {
  final PosApiService apiService;
  final String invoiceId;
  const MobileSaleDetail({super.key, required this.apiService, required this.invoiceId});

  @override
  State<MobileSaleDetail> createState() => _MobileSaleDetailState();
}

class _MobileSaleDetailState extends State<MobileSaleDetail> {
  SalesInvoiceDetail? _d;
  String? _error;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await widget.apiService.getSalesInvoiceDetail(widget.invoiceId);
      if (mounted) setState(() => (_d = d, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _takeBack(Map<String, dynamic> piece) async {
    final code = '${piece['code']}';
    try {
      await widget.apiService.lookupItem(code); // a sold sticker answers PieceSold; anything else is still on the shelf
      _toast('Sticker $code is not marked sold, so there is nothing to take back.');
    } on PieceSold catch (sold) {
      if (!mounted) return;
      final msg = await takeBackSoldPiece(context, widget.apiService, sold);
      if (msg != null) {
        _changed = true;
        _toast(msg);
        _load();
      }
    } catch (e) {
      _toast('$e');
    }
  }

  /// Forgot the discount or the customer's number: the shop replaces the sale with a fixed copy.
  Future<void> _fix(SalesInvoiceDetail d) async {
    final total = TextEditingController(text: d.grandTotal.toStringAsFixed(0)), phone = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Fix this sale'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              key: const ValueKey('sale_fix_total'),
              controller: total,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Money actually taken (৳)'),
            ),
            TextField(
              key: const ValueKey('sale_fix_phone'),
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Customer phone (optional)', hintText: '01XXXXXXXXX'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('sale_fix_ok'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Fix sale')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final t = double.tryParse(total.text.trim());
    if (t == null || t <= 0) return _toast('Type the money actually taken.');
    try {
      final id = await widget.apiService.fixSale(d.id, total: t, customerPhone: phone.text.trim().isEmpty ? null : phone.text.trim());
      if (!mounted) return;
      _toast('Sale fixed');
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<bool>(
          builder: (_) => MobileSaleDetail(apiService: widget.apiService, invoiceId: id),
        ),
        result: true,
      );
    } catch (e) {
      _toast('$e'.replaceAll('PosApiException: ', ''));
    }
  }

  void _toast(String m) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  void _receipt() => showModalBottomSheet<void>(
    context: context,
    backgroundColor: Zinc.card,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: SelectableText(
          _d!.receiptFormattedText ?? '',
          style: TextStyle(color: Zinc.text, fontFamily: 'monospace', fontSize: 12.5, height: 1.35),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(
          backgroundColor: Zinc.canvas,
          foregroundColor: Zinc.text,
          title: Text('Sale #${widget.invoiceId.split('-').last}', style: const TextStyle(fontWeight: FontWeight.w700)),
          actions: [
            if ((_d?.receiptFormattedText ?? '').isNotEmpty)
              IconButton(key: const ValueKey('sale_receipt'), tooltip: 'Receipt', icon: const Icon(Icons.receipt_outlined), onPressed: _receipt),
          ],
        ),
        body: _error != null
            ? Center(
                child: Text(_error!, style: TextStyle(color: Zinc.error)),
              )
            : _d == null
            ? Center(child: CircularProgressIndicator(color: Zinc.accent))
            : RefreshIndicator(color: Zinc.accent, onRefresh: _load, child: _content(_d!)),
      ),
    );
  }

  Widget _content(SalesInvoiceDetail d) {
    final cancelled = d.docstatus == 2;
    final statusColor = cancelled || d.isReturn || d.outstandingAmount > 0 ? Zinc.warn : Zinc.ok;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        // headline: the money, the status, who and when
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Zinc.cardBox(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      Zinc.taka(d.grandTotal),
                      style: TextStyle(color: Zinc.text, fontSize: 30, fontWeight: FontWeight.w800, fontFeatures: Zinc.tabular),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      cancelled ? 'Cancelled' : d.status,
                      style: TextStyle(color: statusColor, fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _kv(Icons.person_outline, d.customerName.isNotEmpty ? d.customerName : 'Walk-in'),
              _kv(Icons.schedule, '${d.postingDate} · ${d.postingTime.split('.').first}'),
              _kv(Icons.badge_outlined, 'Sold by ${d.cashier}'),
              _kv(Icons.tag, d.id),
              if (d.isReturn && (d.returnAgainst ?? '').isNotEmpty) _kv(Icons.undo, 'Return of ${d.returnAgainst}'),
            ],
          ),
        ),
        if (!cancelled && !d.isReturn)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton.icon(
              key: const ValueKey('sale_fix'),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Fix price or add customer phone'),
              onPressed: () => _fix(d),
            ),
          ),
        if (d.checks.isNotEmpty) ...[
          _title('To check'),
          for (final c in d.checks)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: Zinc.cardBox(color: Zinc.warn.withValues(alpha: 0.08)),
              child: Row(
                children: [
                  Icon(c['status'] == 'Done' ? Icons.check_circle_outline : Icons.error_outline, color: c['status'] == 'Done' ? Zinc.ok : Zinc.warn),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '${c['problem']} · sticker ${c['piece'] ?? '—'}${(c['resolution'] ?? '').toString().isEmpty ? '' : '\n${c['resolution']}'}',
                      style: TextStyle(color: Zinc.text, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),
        ],
        _title('Items'),
        Container(
          decoration: Zinc.cardBox(),
          child: Column(
            children: [
              for (final (i, it) in d.items.indexed)
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    border: i == 0 ? null : Border(top: BorderSide(color: Zinc.border)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              it.title.isNotEmpty ? it.title : it.itemName,
                              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
                            ),
                            if (it.title.isNotEmpty && it.subtitle.isNotEmpty && it.subtitle != it.title)
                              Text(it.subtitle, style: TextStyle(color: Zinc.text, fontSize: 13)),
                            const SizedBox(height: 2),
                            Text(
                              '${it.qty.toStringAsFixed(0)} × ${Zinc.taka(it.rate)}${it.discountAmount > 0 ? ' · −${Zinc.taka(it.discountAmount)} off' : ''}',
                              style: TextStyle(color: Zinc.muted, fontSize: 12.5, fontFeatures: Zinc.tabular),
                            ),
                            if (it.returnedQty > 0)
                              Text('${it.returnedQty.toStringAsFixed(0)} returned', style: TextStyle(color: Zinc.warn, fontSize: 12.5)),
                            for (final p in d.pieces.where((p) => p['item_code'] == it.itemCode))
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: InputChip(
                                  key: ValueKey('piece_${p['code']}'),
                                  avatar: const Icon(Icons.qr_code_2, size: 16),
                                  label: Text(
                                    '${p['code']}${p['status'] == 'Sold' ? '' : ' · ${p['status']}'}',
                                    style: TextStyle(fontFeatures: Zinc.tabular, fontSize: 12),
                                  ),
                                  tooltip: 'Take this piece back',
                                  onPressed: cancelled || p['status'] != 'Sold' ? null : () => _takeBack(p),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Text(
                        Zinc.taka(it.amount),
                        style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (d.pieces.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Tap a sticker to take that piece back.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          ),
        _title('Money'),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: Zinc.cardBox(),
          child: Column(
            children: [
              if (d.totalDiscount != 0) ...[
                _money('Before discount', d.netTotal + d.totalDiscount),
                _money('Discount', -d.totalDiscount, color: Zinc.ok),
              ],
              if (d.grandTotal != d.netTotal && d.totalDiscount == 0) _money('Before VAT', d.netTotal),
              _money('Total', d.grandTotal, bold: true),
              Divider(color: Zinc.border, height: 16),
              for (final p in d.payments.where((p) => p.amount != 0)) _money('Paid · ${p.modeOfPayment}', p.amount),
              if (d.changeAmount > 0) _money('Change given', -d.changeAmount),
              if (d.outstandingAmount != 0) _money('Still owed', d.outstandingAmount, color: Zinc.warn, bold: true),
            ],
          ),
        ),
        if (d.returns.isNotEmpty) ...[
          _title('Returns'),
          for (final r in d.returns)
            ListTile(
              tileColor: Zinc.card,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: Zinc.border),
              ),
              leading: Icon(Icons.undo, color: Zinc.warn),
              title: Text('${r['name']}', style: TextStyle(color: Zinc.text, fontSize: 14)),
              subtitle: Text('${r['posting_date']}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
              trailing: Text(
                Zinc.taka((r['grand_total'] as num?)?.toDouble() ?? 0),
                style: TextStyle(color: Zinc.warn, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MobileSaleDetail(apiService: widget.apiService, invoiceId: '${r['name']}'),
                ),
              ),
            ),
        ],
        if (d.auditHistory.isNotEmpty) ...[
          _title('History'),
          for (final h in d.auditHistory)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(h.replaceAll(RegExp(r'<[^>]*>'), ''), style: TextStyle(color: Zinc.muted, fontSize: 12.5)),
            ),
        ],
      ],
    );
  }

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      t.toUpperCase(),
      style: TextStyle(color: Zinc.muted, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1),
    ),
  );

  Widget _kv(IconData i, String v) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(
      children: [
        Icon(i, size: 16, color: Zinc.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(v, style: TextStyle(color: Zinc.text, fontSize: 13.5)),
        ),
      ],
    ),
  );

  Widget _money(String label, double v, {Color? color, bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(color: bold ? Zinc.text : Zinc.muted, fontWeight: bold ? FontWeight.w700 : null),
          ),
        ),
        Text(
          Zinc.taka(v),
          style: TextStyle(color: color ?? Zinc.text, fontWeight: bold ? FontWeight.w800 : FontWeight.w600, fontFeatures: Zinc.tabular),
        ),
      ],
    ),
  );
}

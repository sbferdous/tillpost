part of 'money_home.dart';

// Detail pages (account, loan, bill) and the searchable Activity list — MoneyMatter's page structure,
// drawn with Tillpost's cards. Pages borrow the Money screen's own dialogs (pay, edit, fix) through `home`.

/// Small-caps section header with a count and an action on the right.
Widget mSection(String title, {String? count, Widget? action}) => Padding(
  padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
  child: Row(
    children: [
      Expanded(
        child: Row(
          children: [
            Flexible(
              flex: 3,
              child: Text(
                title.toUpperCase(),
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: Zinc.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.3),
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  count,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Zinc.muted, fontSize: 11, fontFeatures: Zinc.tabular),
                ),
              ),
            ],
          ],
        ),
      ),
      ?action,
    ],
  ),
);

/// Rounded-square logo: an icon or the name's initials, tinted.
Widget mLogo(String name, Color color, {IconData? icon, double size = 38}) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  final initials = words.isEmpty
      ? '?'
      : (words.length == 1 ? words[0].substring(0, words[0].length.clamp(0, 2)) : '${words[0][0]}${words[1][0]}').toUpperCase();
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(size * 0.28)),
    alignment: Alignment.center,
    child: icon != null
        ? Icon(icon, size: size * 0.5, color: color)
        : Text(
            initials,
            style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: size * 0.34),
          ),
  );
}

/// Caps label over a value.
Widget mMetric(String label, String value, {Color? color, double size = 16}) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(
      label.toUpperCase(),
      style: TextStyle(color: Zinc.muted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 1.1),
      overflow: TextOverflow.ellipsis,
    ),
    const SizedBox(height: 3),
    FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Text(
        value,
        style: TextStyle(color: color ?? Zinc.text, fontSize: size, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
      ),
    ),
  ],
);

/// Metrics laid out 2 per row on phones, 3+ on wide screens.
Widget mMetricGrid(List<Widget> items) => LayoutBuilder(
  builder: (context, c) {
    final cols = c.maxWidth > 560 ? 3 : 2;
    final w = (c.maxWidth - 16 * (cols - 1)) / cols;
    return Wrap(
      spacing: 16,
      runSpacing: 14,
      children: [for (final i in items) SizedBox(width: w, child: i)],
    );
  },
);

/// One row in a list card: logo, title + subtitle, trailing, optional bottom (e.g. a progress bar).
class MRow extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? trailing;
  final Widget? bottom;
  final VoidCallback? onTap;
  const MRow({super.key, required this.leading, required this.title, this.subtitle, this.subtitleColor, this.trailing, this.bottom, this.onTap});

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    hoverColor: Zinc.raised,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        children: [
          Row(
            children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: subtitleColor ?? Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              if (onTap != null)
                Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: Icon(Icons.chevron_right, size: 18, color: Zinc.muted),
                ),
            ],
          ),
          if (bottom != null) Padding(padding: const EdgeInsets.only(top: 10), child: bottom),
        ],
      ),
    ),
  );
}

/// A card holding rows with hairline dividers.
Widget mList(List<Widget> rows, {Widget? empty}) => MCard(
  padding: const EdgeInsets.symmetric(vertical: 2),
  child: rows.isEmpty
      ? Padding(padding: const EdgeInsets.all(14), child: empty ?? const SizedBox.shrink())
      : Column(
          children: [
            for (var i = 0; i < rows.length; i++) ...[if (i > 0) Divider(height: 1, color: Zinc.border, indent: 64), rows[i]],
          ],
        ),
);

/// Right-aligned amount with a small line under it.
Widget mAmount(String amount, {String? sub, Color? color, Color? subColor}) => Column(
  crossAxisAlignment: CrossAxisAlignment.end,
  mainAxisSize: MainAxisSize.min,
  children: [
    Text(
      amount,
      style: TextStyle(color: color ?? Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
    ),
    if (sub != null)
      Text(
        sub,
        style: TextStyle(color: subColor ?? Zinc.muted, fontSize: 11, fontFeatures: Zinc.tabular),
      ),
  ],
);

/// Line chart for a few series (balance over time, loan payoff). Tap/hover reads the values at that point.
class MLineChart extends StatefulWidget {
  final List<({List<double> values, Color color, bool dashed, bool fill, String label})> series;
  final String Function(int i) xLabel;
  final double height;
  const MLineChart({super.key, required this.series, required this.xLabel, this.height = 150});

  @override
  State<MLineChart> createState() => _MLineChartState();
}

class _MLineChartState extends State<MLineChart> {
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final n = widget.series.fold(0, (m, s) => math.max(m, s.values.length));
    if (n < 2) {
      return SizedBox(
        height: widget.height,
        child: Center(child: mLabel(_t('Not enough history yet.', 'এখনো যথেষ্ট তথ্য নেই।'))),
      );
    }
    final h = _hover;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: 18,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (h != null) Text('${widget.xLabel(h)}   ', style: TextStyle(color: Zinc.text, fontSize: 11)),
                for (final s in widget.series) ...[
                  Container(width: 10, height: 3, color: s.color),
                  const SizedBox(width: 5),
                  Text(
                    h == null ? s.label : '${s.label} ${h < s.values.length ? tkShort(s.values[h]) : '—'}',
                    style: TextStyle(color: h == null ? Zinc.muted : Zinc.text, fontSize: 11, fontFeatures: Zinc.tabular),
                  ),
                  const SizedBox(width: 12),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, c) {
            void pick(Offset p) => setState(() => _hover = (p.dx / c.maxWidth * (n - 1)).round().clamp(0, n - 1));
            return MouseRegion(
              onHover: (e) => pick(e.localPosition),
              onExit: (_) => setState(() => _hover = null),
              child: GestureDetector(
                onTapDown: (e) => pick(e.localPosition),
                onHorizontalDragUpdate: (e) => pick(e.localPosition),
                child: CustomPaint(size: Size(c.maxWidth, widget.height), painter: _LinePainter(widget.series, n, _hover)),
              ),
            );
          },
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final i in [0, (n - 1) ~/ 2, n - 1]) Text(widget.xLabel(i), style: TextStyle(color: Zinc.muted, fontSize: 10)),
          ],
        ),
      ],
    );
  }
}

class _LinePainter extends CustomPainter {
  final List<({List<double> values, Color color, bool dashed, bool fill, String label})> series;
  final int n;
  final int? hover;
  _LinePainter(this.series, this.n, this.hover);

  @override
  void paint(Canvas canvas, Size size) {
    final all = series.expand((s) => s.values);
    var lo = all.reduce(math.min), hi = all.reduce(math.max);
    if (lo > 0) lo = 0;
    if (hi - lo < 1) hi = lo + 1;
    double x(int i) => size.width * i / (n - 1);
    double y(double v) => size.height - size.height * (v - lo) / (hi - lo);
    final grid = Paint()..color = Zinc.border;
    for (var g = 0; g <= 3; g++) {
      final yy = size.height * g / 3;
      for (var xx = 0.0; xx < size.width; xx += 6) {
        canvas.drawLine(Offset(xx, yy), Offset(xx + 2, yy), grid);
      }
      final v = hi - (hi - lo) * g / 3;
      TextPainter(
          text: TextSpan(
            text: tkShort(v),
            style: TextStyle(color: Zinc.muted, fontSize: 9),
          ),
          textDirection: TextDirection.ltr,
        )
        ..layout()
        ..paint(canvas, Offset(0, (yy - 12).clamp(0, size.height - 12)));
    }
    for (final s in series) {
      if (s.values.length < 2) continue;
      final p = Path()..moveTo(x(0), y(s.values[0]));
      for (var i = 1; i < s.values.length; i++) {
        p.lineTo(x(i), y(s.values[i]));
      }
      if (s.fill) {
        final area = Path.from(p)
          ..lineTo(x(s.values.length - 1), size.height)
          ..lineTo(0, size.height)
          ..close();
        canvas.drawPath(
          area,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [s.color.withValues(alpha: 0.22), s.color.withValues(alpha: 0)],
            ).createShader(Offset.zero & size),
        );
      }
      final stroke = Paint()
        ..color = s.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round;
      if (!s.dashed) {
        canvas.drawPath(p, stroke);
      } else {
        for (final m in p.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 9) {
            canvas.drawPath(m.extractPath(d, math.min(d + 5, m.length)), stroke);
          }
        }
      }
      final last = Offset(x(s.values.length - 1), y(s.values.last));
      canvas.drawCircle(last, 4, Paint()..color = s.color);
      canvas.drawCircle(
        last,
        4,
        Paint()
          ..color = Zinc.card
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    if (hover != null) {
      canvas.drawLine(Offset(x(hover!), 0), Offset(x(hover!), size.height), Paint()..color = Zinc.muted.withValues(alpha: 0.6));
    }
  }

  @override
  bool shouldRepaint(_LinePainter o) => o.series != series || o.hover != hover;
}

/// Balances month by month for a loan paid `pay` a month (stops at zero or after 40 years).
List<double> loanSchedule(double owed, double ratePct, double pay) {
  final r = ratePct / 1200;
  final out = [owed];
  var b = owed;
  while (b > 0.5 && out.length < 480) {
    final next = b + b * r - pay;
    if (next >= b) break; // payment doesn't cover the interest
    b = math.max(0, next);
    out.add(b);
  }
  return out;
}

Future<void> _push(BuildContext context, Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

Scaffold _page(String title, List<Widget> children, {List<Widget>? actions, Widget? bottom}) => Scaffold(
  backgroundColor: Zinc.canvas,
  appBar: AppBar(
    backgroundColor: Zinc.canvas,
    surfaceTintColor: Colors.transparent,
    foregroundColor: Zinc.text,
    title: Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
    actions: actions,
  ),
  bottomNavigationBar: bottom == null
      ? null
      : SafeArea(
          child: Padding(padding: const EdgeInsets.fromLTRB(12, 6, 12, 10), child: bottom),
        ),
  body: Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 760),
      child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 24), children: children),
    ),
  ),
);

/// Activity rows grouped under day headings, each day with its net.
List<Widget> dayGroups(List<CashbookTransaction> txs, void Function(CashbookTransaction) onTap) {
  final groups = <String, List<CashbookTransaction>>{};
  for (final t in txs) {
    groups.putIfAbsent(t.postingDate, () => []).add(t);
  }
  return [
    for (final e in groups.entries) ...[
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 14, 8, 6),
        child: Row(
          children: [
            Text(
              dayHeading(e.key),
              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600, fontSize: 13),
            ),
            const Spacer(),
            Builder(
              builder: (_) {
                final net = e.value.fold(0.0, (s, t) => s + t.moneyIn - t.moneyOut);
                return Text(
                  '${net >= 0 ? '+' : '−'}${tk(net.abs())}',
                  style: TextStyle(color: net >= 0 ? _green : Zinc.muted, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
                );
              },
            ),
          ],
        ),
      ),
      MCard(
        padding: const EdgeInsets.all(4),
        child: Column(
          children: [for (final t in e.value) ActivityRow(t: t, onTap: () => onTap(t))],
        ),
      ),
    ],
  ];
}

Color _kindColor(_MoneyHomeState home, FinancialAccountItem a) =>
    a.type == 'Cash' ? _green : (home._ov?.walletAccounts.any((w) => w.account == a.account) == true ? _violet : _blue);

IconData _kindIcon(_MoneyHomeState home, FinancialAccountItem a) => a.type == 'Cash'
    ? Icons.payments_outlined
    : (home._ov?.walletAccounts.any((w) => w.account == a.account) == true ? Icons.phone_android : Icons.account_balance_outlined);

// ======================= Account page =======================

class _AccountPage extends StatefulWidget {
  final _MoneyHomeState home;
  final FinancialAccountItem account;
  const _AccountPage({required this.home, required this.account});

  @override
  State<_AccountPage> createState() => _AccountPageState();
}

class _AccountPageState extends State<_AccountPage> {
  List<CashbookTransaction> _txs = [];
  bool _loading = true;

  _MoneyHomeState get home => widget.home;
  FinancialAccountItem get a =>
      [...home._accounts, ...?home._ov?.hiddenAccounts].where((x) => x.account == widget.account.account).firstOrNull ?? widget.account;
  bool get _hidden => home._ov?.hiddenAccounts.any((x) => x.account == widget.account.account) ?? false;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final r = await home._api.getCashbook(account: a.account, pageLength: 100);
      _txs = ((r['transactions'] as List?) ?? []).cast<CashbookTransaction>();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _after(Future<void> f) async {
    await f;
    await _fetch();
  }

  /// End-of-day balance for the last 30 days, walked back from today's balance.
  List<double> _trend() {
    final today = DateUtils.dateOnly(DateTime.now());
    final oldest = _txs.isEmpty ? today : DateUtils.dateOnly(DateTime.tryParse(_txs.last.postingDate) ?? today);
    final full = _txs.length < 100; // otherwise days before the oldest loaded entry are unknown
    return [
      for (var i = 29; i >= 0; i--)
        if (full || !today.subtract(Duration(days: i)).isBefore(oldest))
          a.balance -
              _txs
                  .where((t) => (DateTime.tryParse(t.postingDate) ?? today).isAfter(today.subtract(Duration(days: i))))
                  .fold(0.0, (s, t) => s + t.moneyIn - t.moneyOut),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final d = home._details(a.account);
    final color = _kindColor(home, a);
    final trend = _trend();
    final today = DateUtils.dateOnly(DateTime.now());
    final dueHere = home._bills.where((b) {
      final due = DateTime.tryParse(b.nextDueDate ?? '');
      return b.paymentAccount == a.account && due != null && due.difference(today).inDays < 30;
    }).toList();
    final dueSum = dueHere.fold(0.0, (s, b) => s + b.amount);
    final change = trend.length > 1 ? trend.last - trend.first : 0.0;
    final details = [
      (_t('Bank / provider', 'ব্যাংক / প্রতিষ্ঠান'), d['bank_name']),
      (_t('Branch', 'শাখা'), d['branch']),
      (_t('Account / wallet number', 'অ্যাকাউন্ট / ওয়ালেট নম্বর'), d['account_number']),
      (_t('Account holder', 'অ্যাকাউন্টধারী'), d['holder_name']),
      (_t('Type', 'ধরন'), d['account_type']),
      (_t('Notes', 'নোট'), d['notes']),
    ].where((r) => '${r.$2 ?? ''}'.isNotEmpty);

    Widget quick(IconData icon, String label, MoneyEntry type) => Expanded(
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: Zinc.text,
          side: BorderSide(color: Zinc.border),
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: () => _after(home._add(type, fromAccount: a.account)),
        icon: Icon(icon, size: 16),
        label: FittedBox(child: Text(label)),
      ),
    );

    return _page(a.name, [
      if (_hidden)
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: _amber.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
          child: Row(
            children: [
              Icon(Icons.visibility_off_outlined, color: _amber, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _t('Hidden: its money is not counted in Finance totals.', 'লুকানো: এর টাকা ফাইন্যান্সের হিসাবে ধরা হয় না।'),
                  style: TextStyle(color: _amber, fontSize: 12),
                ),
              ),
              TextButton(onPressed: _toggleHidden, child: Text(_t('Show again', 'দেখান'))),
            ],
          ),
        ),
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                mLogo(a.name, color, icon: _kindIcon(home, a), size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        a.name,
                        style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      Text(home._detailLine(a), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            mLabel(_t('Balance', 'ব্যালান্স')),
            mBig(tk(a.balance), color: a.balance < 0 ? _red : Zinc.text),
            if (dueHere.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text.rich(
                  TextSpan(
                    style: TextStyle(color: Zinc.muted, fontSize: 12),
                    children: [
                      TextSpan(text: _t('After bills due in 30 days: ', '৩০ দিনের বিল দেওয়ার পর: ')),
                      TextSpan(
                        text: tk(a.balance - dueSum),
                        style: TextStyle(color: a.balance - dueSum < 0 ? _red : Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                      ),
                      TextSpan(text: '  (${dueHere.length} ${_t('bills', 'বিল')})'),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 16),
            Row(
              children: [
                quick(Icons.north_east, _t('Spent', 'খরচ'), MoneyEntry.spent),
                const SizedBox(width: 8),
                quick(Icons.south_west, _t('Received', 'আয়'), MoneyEntry.received),
                const SizedBox(width: 8),
                quick(Icons.swap_horiz, _t('Move', 'স্থানান্তর'), MoneyEntry.move),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      MCard(
        title: _t('Balance, last 30 days', 'ব্যালান্স, গত ৩০ দিন'),
        action: trend.length > 1
            ? mPill(
                '${change >= 0 ? '+' : '−'}${tkShort(change.abs())}',
                change >= 0 ? _green : _red,
                icon: change >= 0 ? Icons.arrow_upward : Icons.arrow_downward,
              )
            : null,
        child: _loading
            ? SizedBox(
                height: 150,
                child: Center(child: CircularProgressIndicator(color: Zinc.accent)),
              )
            : MLineChart(
                series: [(values: trend, color: color, dashed: false, fill: true, label: _t('Balance', 'ব্যালান্স'))],
                xLabel: (i) {
                  final day = today.subtract(Duration(days: trend.length - 1 - i));
                  return '${day.day} ${_monthName(day)}';
                },
              ),
      ),
      const SizedBox(height: 12),
      MCard(
        title: _t('Details', 'বিবরণ'),
        action: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const ValueKey('check_statement'),
              onPressed: () => _after(home._checkStatement(a)),
              child: Text(_t('Check statement', 'স্টেটমেন্ট মেলান')),
            ),
            TextButton(key: const ValueKey('edit_account_details'), onPressed: () => _after(home._editDetails(a)), child: Text(_t('Edit', 'বদলান'))),
          ],
        ),
        child: details.isEmpty
            ? mLabel(_t('No details yet — tap Edit to add the account number.', 'এখনো বিবরণ নেই — "বদলান" চাপুন।'))
            : Column(
                children: [
                  for (final (label, value) in details)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 150,
                            child: Text(label, style: TextStyle(color: Zinc.muted, fontSize: 13)),
                          ),
                          Expanded(
                            child: SelectableText(
                              '$value',
                              style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
                            ),
                          ),
                          if (label == _t('Account / wallet number', 'অ্যাকাউন্ট / ওয়ালেট নম্বর'))
                            IconButton(
                              tooltip: _t('Copy', 'কপি'),
                              visualDensity: VisualDensity.compact,
                              icon: Icon(Icons.copy, size: 16, color: Zinc.muted),
                              onPressed: () {
                                Clipboard.setData(ClipboardData(text: '$value'));
                                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_t('Number copied', 'নম্বর কপি হয়েছে'))));
                              },
                            ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      mSection(_t('Transactions', 'লেনদেন'), count: _loading ? null : '${_txs.length}'),
      if (!_loading && _txs.isEmpty) mList(const [], empty: mLabel(_t('No movements yet.', 'এখনো কোনো লেনদেন নেই।'))),
      ...dayGroups(_txs, (t) => _after(home._openEntry(t))),
      const SizedBox(height: 20),
      OutlinedButton.icon(
        key: const ValueKey('hide_account'),
        style: OutlinedButton.styleFrom(
          foregroundColor: Zinc.text,
          side: BorderSide(color: Zinc.border),
          minimumSize: const Size.fromHeight(44),
        ),
        onPressed: _toggleHidden,
        icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
        label: Text(_hidden ? _t('Show it again in Finance', 'আবার ফাইন্যান্সে দেখান') : _t('Hide (not our spending money)', 'লুকান (আমাদের খরচের টাকা নয়)')),
      ),
      const SizedBox(height: 10),
      OutlinedButton.icon(
        key: const ValueKey('close_account'),
        style: OutlinedButton.styleFrom(
          foregroundColor: _red,
          side: BorderSide(color: _red.withValues(alpha: 0.5)),
          minimumSize: const Size.fromHeight(44),
        ),
        onPressed: _close,
        icon: const Icon(Icons.block, size: 18),
        label: Text(_t('Close this account (no longer used)', 'অ্যাকাউন্ট বন্ধ করুন (আর ব্যবহার হয় না)')),
      ),
    ]);
  }

  Future<void> _toggleHidden() async {
    final hide = !_hidden;
    if (hide) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('Hide ${a.name}?', '${a.name} লুকাবেন?'), style: TextStyle(color: Zinc.text)),
          content: Text(
            _t(
              'For money that isn\'t the shop\'s to spend — kept for someone, borrowed, or an account not in use. It keeps its ${tk(a.balance)} and its history, but leaves "Money you have now" and the account lists. You can show it again any time from Finance → Accounts → Hidden.',
              'যে টাকা দোকানের খরচের নয় — কারো রাখা টাকা, ধার, বা অব্যবহৃত অ্যাকাউন্ট। ${tk(a.balance)} ও ইতিহাস থেকে যাবে, কিন্তু "এখন হাতে আছে" ও তালিকা থেকে সরে যাবে। অ্যাকাউন্ট → লুকানো থেকে আবার দেখাতে পারবেন।',
            ),
            style: TextStyle(color: Zinc.muted),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(_t('Hide', 'লুকান')),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await home._api.setAccountHidden(a.account, hide);
      await home._load();
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: _red, content: Text(e.toString().replaceAll('PosApiException: ', ''))));
    }
  }

  /// Closing needs an empty account: otherwise offer to move the money out first.
  Future<void> _close() async {
    final empty = a.balance.abs() < 0.01;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text(
          empty ? _t('Close ${a.name}?', '${a.name} বন্ধ করবেন?') : _t('Move the money out first', 'আগে টাকা সরান'),
          style: TextStyle(color: Zinc.text),
        ),
        content: Text(
          empty
              ? _t(
                  'It disappears from Finance and can\'t be picked for new entries. Its past entries stay in Activity.',
                  'ফাইন্যান্স থেকে সরে যাবে, নতুন লেনদেনে বাছাই করা যাবে না। আগের লেনদেন থেকে যাবে।',
                )
              : _t(
                  '${a.name} still has ${tk(a.balance)}. Move it to another account, then close this one.',
                  '${a.name}-এ এখনো ${tk(a.balance)} আছে। অন্য অ্যাকাউন্টে সরিয়ে তারপর বন্ধ করুন।',
                ),
          style: TextStyle(color: Zinc.muted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: empty ? _red : Zinc.accent),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(empty ? _t('Close account', 'বন্ধ করুন') : _t('Move money', 'টাকা সরান')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (!empty) return _after(home._add(MoneyEntry.move, fromAccount: a.account));
    try {
      await home._api.closeMoneyAccount(a.account);
      await home._load();
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: _red, content: Text(e.toString().replaceAll('PosApiException: ', ''))));
    }
  }
}

// ======================= Loan page =======================

class _LoanPage extends StatefulWidget {
  final _MoneyHomeState home;
  final Map<String, dynamic> loan;
  const _LoanPage({required this.home, required this.loan});

  @override
  State<_LoanPage> createState() => _LoanPageState();
}

class _LoanPageState extends State<_LoanPage> {
  List<CashbookTransaction> _payments = [];
  double _extra = 0;
  final _extraCtl = TextEditingController();

  _MoneyHomeState get home => widget.home;
  Map<String, dynamic> get l => home._loans.where((x) => x['name'] == widget.loan['name']).firstOrNull ?? widget.loan;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void dispose() {
    _extraCtl.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    final acc = '${l['loan_account'] ?? ''}';
    if (acc.isEmpty) return;
    try {
      final r = await home._api.getCashbook(account: acc, pageLength: 60);
      // Money in on the loan account = an installment that reduced it.
      _payments = ((r['transactions'] as List?) ?? []).cast<CashbookTransaction>().where((t) => t.moneyIn > 0).toList();
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _after(Future<void> f) async {
    await f;
    await _fetch();
  }

  Future<void> _useAsInstallment(double emi) async {
    try {
      await home._api.saveLoan({
        for (final f in ['name', 'loan_title', 'lender', 'loan_type', 'interest_rate_pct', 'tenure_months', 'disbursement_date', 'next_due_date', 'notes'])
          f: l[f],
        'monthly_emi': emi,
      });
      _extraCtl.clear();
      setState(() => _extra = 0);
      await _after(home._load());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: _red, content: Text('$e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final principal = _num(l['principal_amount']), owed = _num(l['outstanding_balance']);
    final rate = _num(l['interest_rate_pct']), emi = _num(l['monthly_emi']);
    final paid = principal <= 0 ? 0.0 : ((principal - owed) / principal).clamp(0.0, 1.0);
    final proj = loanProjection(owed, rate, emi);
    final withExtra = _extra > 0 ? loanProjection(owed, rate, emi, extra: _extra) : null;
    final nextInterest = loanInterestPart(owed, rate);
    final now = DateTime.now();
    String monthLabel(int i) {
      final d = DateTime(now.year, now.month + i);
      return '${_monthName(d)} ${d.year % 100}';
    }

    return _page(
      '${l['loan_title']}',
      [
        MCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  mLogo('${l['lender']}', _violet, icon: Icons.credit_score, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${l['loan_title']}',
                          style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600),
                        ),
                        Text('${l['lender']} · ${l['loan_type']}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _after(home._loanForm(loan: l)),
                    child: Text(_t('Edit', 'বদলান')),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              mLabel(_t('Still owed', 'এখনো বাকি')),
              mBig(tk(owed)),
              Text('${_t('of', 'মোট')} ${tk(principal)}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
              const SizedBox(height: 12),
              mProgress(paid, height: 8),
              const SizedBox(height: 6),
              Row(
                children: [
                  Text(
                    '${(paid * 100).round()}% ${_t('paid', 'শোধ')}',
                    style: TextStyle(color: _green, fontWeight: FontWeight.w700, fontSize: 12),
                  ),
                  const Spacer(),
                  if (proj != null) Text('${proj.months} ${_t('months left', 'মাস বাকি')}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                ],
              ),
              const SizedBox(height: 16),
              mMetricGrid([
                mMetric(_t('Interest rate', 'সুদের হার'), rate > 0 ? '${rate.toStringAsFixed(rate % 1 == 0 ? 0 : 1)}% / yr' : _t('None', 'নেই')),
                mMetric(_t('Installment', 'কিস্তি'), emi > 0 ? tk(emi) : '—'),
                mMetric(
                  _t('Next due', 'পরবর্তী'),
                  _dueText(l['next_due_date']).split(' · ').first,
                  color: _dueColor(l['next_due_date']) == Zinc.muted ? Zinc.text : _dueColor(l['next_due_date']),
                ),
                mMetric(_t('Repaid so far', 'এ পর্যন্ত শোধ'), tk(_num(l['total_principal_paid']))),
                mMetric(_t('Interest paid', 'সুদ দেওয়া'), tk(_num(l['total_interest_paid']))),
                if (_num(l['tenure_months']) > 0) mMetric(_t('Term', 'মেয়াদ'), '${_num(l['tenure_months']).toInt()} ${_t('months', 'মাস')}'),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 12),
        MCard(
          title: _t('Projection', 'পূর্বাভাস'),
          info: _t(
            'If you keep paying the same installment every month: when the loan ends and how much interest is still to come. Next month\'s installment splits into interest (the bank\'s charge) and principal (what actually reduces the loan).',
            'প্রতি মাসে একই কিস্তি দিলে কবে ঋণ শেষ হবে আর আরও কত সুদ দিতে হবে। পরের কিস্তির কত টাকা সুদ আর কত টাকা আসল ঋণ কমায়।',
          ),
          child: proj == null
              ? Text(
                  emi <= 0
                      ? _t('Set the monthly installment (Edit) to see when the loan ends.', 'কবে শেষ হবে দেখতে মাসিক কিস্তি দিন (বদলান)।')
                      : _t('The installment doesn\'t cover the monthly interest — the loan will grow.', 'কিস্তি মাসিক সুদও ঢাকে না — ঋণ বাড়বে।'),
                  style: TextStyle(color: emi <= 0 ? Zinc.muted : _red),
                )
              : mMetricGrid([
                  mMetric(_t('Paid off by', 'শেষ হবে'), '${_monthName(proj.payoff)} ${proj.payoff.year}'),
                  mMetric(_t('Months left', 'বাকি মাস'), '${proj.months}'),
                  mMetric(_t('Interest still to pay', 'আরও সুদ'), tk(proj.interestLeft), color: _amber),
                  mMetric(_t('Next interest', 'পরের সুদ'), tk(nextInterest)),
                  mMetric(_t('Next principal', 'পরের আসল'), tk(math.max(0, emi - nextInterest)), color: _green),
                ]),
        ),
        if (proj != null) ...[
          const SizedBox(height: 12),
          MCard(
            title: _t('What if I pay more?', 'বেশি দিলে কী হবে?'),
            info: _t(
              'Try a bigger monthly payment and see how much sooner the loan ends and how much interest you save. "Make it the installment" saves it as the new monthly amount.',
              'মাসে বেশি দিলে কত আগে ঋণ শেষ হবে আর কত সুদ বাঁচবে দেখুন। "কিস্তি করুন" চাপলে এটাই নতুন মাসিক কিস্তি হবে।',
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final x in [1000.0, 2000.0, 5000.0])
                      _chip('+${tkShort(x)}', _extra == x, () {
                        _extraCtl.text = formatBdAmountText(x.toStringAsFixed(0));
                        setState(() => _extra = x);
                      }),
                    SizedBox(
                      width: 160,
                      child: TextField(
                        controller: _extraCtl,
                        keyboardType: TextInputType.number,
                        inputFormatters: const [BdAmountInputFormatter()],
                        onChanged: (v) => setState(() => _extra = parseBdAmount(v)),
                        style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
                        decoration: InputDecoration(
                          isDense: true,
                          prefixText: '+৳ ',
                          hintText: _t('extra / month', 'মাসে বাড়তি'),
                          hintStyle: TextStyle(color: Zinc.muted),
                          filled: true,
                          fillColor: Zinc.canvas,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: Zinc.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: Zinc.border),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                MLineChart(
                  series: [
                    (values: loanSchedule(owed, rate, emi), color: Zinc.muted, dashed: true, fill: false, label: '${_t('Now', 'এখন')} ${tkShort(emi)}'),
                    if (_extra > 0) (values: loanSchedule(owed, rate, emi + _extra), color: _green, dashed: false, fill: true, label: tkShort(emi + _extra)),
                  ],
                  xLabel: monthLabel,
                ),
                if (withExtra != null) ...[
                  const SizedBox(height: 12),
                  Text.rich(
                    TextSpan(
                      style: TextStyle(color: Zinc.muted, fontSize: 13),
                      children: [
                        TextSpan(text: _t('Paid off ', 'শেষ হবে ')),
                        TextSpan(
                          text: _t('${proj.months - withExtra.months} months sooner', '${proj.months - withExtra.months} মাস আগে'),
                          style: TextStyle(color: _green, fontWeight: FontWeight.w700),
                        ),
                        TextSpan(text: ' (${_monthName(withExtra.payoff)} ${withExtra.payoff.year}) · ${_t('saves', 'সুদ বাঁচবে')} '),
                        TextSpan(
                          text: tk(proj.interestLeft - withExtra.interestLeft),
                          style: TextStyle(color: _green, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                        ),
                        TextSpan(text: _t(' interest', '')),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () => _useAsInstallment(emi + _extra),
                    child: Text('${_t('Make', '')} ${tk(emi + _extra)} ${_t('the installment', 'কিস্তি করুন')}'),
                  ),
                ],
              ],
            ),
          ),
        ],
        mSection(_t('Payments', 'কিস্তি দেওয়া হয়েছে'), count: '${_payments.length}'),
        mList([
          for (final t in _payments)
            MRow(
              leading: Container(
                width: 42,
                padding: const EdgeInsets.symmetric(vertical: 4),
                decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(8)),
                child: Column(
                  children: [
                    Text(
                      '${DateTime.tryParse(t.postingDate)?.day ?? ''}',
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w800, height: 1.1),
                    ),
                    Text(
                      DateTime.tryParse(t.postingDate) == null ? '' : _monthName(DateTime.parse(t.postingDate)),
                      style: TextStyle(color: Zinc.muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              title: _t('Installment', 'কিস্তি'),
              subtitle: t.remarks.replaceFirst('Loan EMI: ', '').split(' (').first.replaceAll('.00', ''),
              trailing: mAmount(tk(t.moneyIn), sub: _t('off the loan', 'ঋণ কমেছে'), color: _green),
              onTap: () => _after(home._openEntry(t)),
            ),
        ], empty: mLabel(_t('No installments recorded yet.', 'এখনো কোনো কিস্তি দেওয়া হয়নি।'))),
      ],
      bottom: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(48)),
        onPressed: () => _after(home._payInstallment(l)),
        icon: const Icon(Icons.payments_outlined),
        label: Text(_t('Record a payment', 'কিস্তি দিন')),
      ),
    );
  }
}

// ======================= Bill page =======================

List<(String, String, IconData, Color)> get _billTypes => [
  ('Rent', 'ভাড়া', Icons.store_outlined, Zinc.info),
  ('Electricity', 'বিদ্যুৎ', Icons.bolt_outlined, Zinc.warn),
  ('Salary', 'বেতন', Icons.badge_outlined, Zinc.ok),
  ('Internet', 'ইন্টারনেট', Icons.wifi, Color(0xFF2DD4BF)),
  ('Water', 'পানি', Icons.water_drop_outlined, Zinc.info),
  ('Loan EMI', 'কিস্তি', Icons.credit_score, _violet),
  ('Other', 'অন্যান্য', Icons.receipt_long_outlined, Zinc.muted),
];

(String, IconData, Color) billLook(String type) {
  final t = _billTypes.where((x) => x.$1 == type).firstOrNull ?? _billTypes.last;
  return (_t(t.$1, t.$2), t.$3, t.$4);
}

String _freqLabel(String f) => switch (f) {
  'Weekly' => _t('Weekly', 'সাপ্তাহিক'),
  'Quarterly' => _t('Every 3 months', 'প্রতি ৩ মাসে'),
  'Annual' => _t('Yearly', 'বার্ষিক'),
  _ => _t('Monthly', 'মাসিক'),
};

/// Per-month cost of a bill, whatever its frequency.
double monthlyCost(double amount, String frequency) =>
    amount *
    switch (frequency) {
      'Weekly' => 52 / 12,
      'Quarterly' => 1 / 3,
      'Annual' => 1 / 12,
      _ => 1.0,
    };

class _BillPage extends StatefulWidget {
  final _MoneyHomeState home;
  final RecurringObligationModel bill;
  const _BillPage({required this.home, required this.bill});

  @override
  State<_BillPage> createState() => _BillPageState();
}

class _BillPageState extends State<_BillPage> {
  List<CashbookTransaction> _history = [];
  bool _loading = true;

  _MoneyHomeState get home => widget.home;
  RecurringObligationModel get b => home._allBills.where((x) => x.name == widget.bill.name).firstOrNull ?? widget.bill;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final r = await home._api.getCashbook(search: 'Bill paid: ${b.title} (', pageLength: 60);
      _history = ((r['transactions'] as List?) ?? []).cast<CashbookTransaction>().where((t) => t.moneyOut > 0).toList();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _after(Future<void> f) async {
    await f;
    await _fetch();
  }

  Future<void> _act(String action, [Map<String, dynamic> fields = const {}]) async {
    try {
      await home._api.updateRecurringObligation(b.name, action, fields);
      if (action == 'delete') {
        await home._load();
        if (mounted) Navigator.pop(context);
        return;
      }
      await _after(home._load());
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(backgroundColor: _red, content: Text(e.toString().replaceAll('PosApiException: ', ''))));
    }
  }

  Future<bool> _confirm(String title, String body, String yes, {Color? color}) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(title, style: TextStyle(color: Zinc.text)),
          content: Text(body, style: TextStyle(color: Zinc.muted)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Cancel', 'বাতিল'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: color ?? Zinc.accent),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _edit() async {
    final title = TextEditingController(text: b.title);
    final amount = TextEditingController(text: formatBdAmountText(b.amount.toStringAsFixed(0)));
    var freq = b.frequency, type = b.obligationType;
    var due = DateTime.tryParse(b.nextDueDate ?? '') ?? DateTime.now();
    String? account = b.paymentAccount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(_t('Edit bill', 'বিল বদলান'), style: TextStyle(color: Zinc.text)),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final t in _billTypes) _chip(_t(t.$1, t.$2), type == t.$1, () => set(() => type = t.$1))]),
                  const SizedBox(height: 12),
                  _field(title, _t('Name', 'নাম')),
                  const SizedBox(height: 12),
                  _field(amount, _t('Amount', 'পরিমাণ'), money: true),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final f in ['Weekly', 'Monthly', 'Quarterly', 'Annual']) _chip(_freqLabel(f), freq == f, () => set(() => freq = f)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.event, size: 18),
                    label: Text('${_t('Next due', 'পরবর্তী তারিখ')}: ${_ymd(due)}'),
                    onPressed: () async {
                      final d = await showDatePicker(context: ctx, initialDate: due, firstDate: DateTime(2024), lastDate: DateTime(2035));
                      if (d != null) set(() => due = d);
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(_t('Usually paid from', 'সাধারণত কোথা থেকে'), style: TextStyle(color: Zinc.muted)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final a in home._accounts) _chip(a.name, account == a.account, () => set(() => account = a.account))],
                  ),
                ],
              ),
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
      ),
    );
    if (ok != true) return;
    await _act('edit', {
      'title': title.text.trim(),
      'amount': parseBdAmount(amount.text),
      'frequency': freq,
      'obligation_type': type,
      'next_due_date': _ymd(due),
      'payment_account': account,
    });
  }

  @override
  Widget build(BuildContext context) {
    final (typeLabel, icon, color) = billLook(b.obligationType);
    final n = _daysUntil(b.nextDueDate);
    final due = DateTime.tryParse(b.nextDueDate ?? '');
    final total = _history.fold(0.0, (s, t) => s + t.moneyOut);
    final account = home._accounts.where((a) => a.account == b.paymentAccount).firstOrNull?.name;
    return _page(b.title, [
      MCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                mLogo(b.title, color, icon: icon, size: 44),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        b.title,
                        style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 6,
                        children: [
                          mPill(typeLabel, color),
                          if (!b.isActive) mPill(_t('Paused', 'বন্ধ'), _amber, icon: Icons.pause),
                        ],
                      ),
                    ],
                  ),
                ),
                TextButton(onPressed: _edit, child: Text(_t('Edit', 'বদলান'))),
              ],
            ),
            const SizedBox(height: 16),
            mBig(tk(b.amount)),
            Text(
              '${_freqLabel(b.frequency)}${account == null ? '' : ' · ${_t('paid from', 'দেওয়া হয়')} $account'}',
              style: TextStyle(color: Zinc.muted, fontSize: 12),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      MCard(
        title: _t('Next payment', 'পরবর্তী পরিশোধ'),
        child: !b.isActive
            ? Row(
                children: [
                  Expanded(child: mLabel(_t('Paused — no reminders until you resume it.', 'বন্ধ — চালু না করা পর্যন্ত মনে করানো হবে না।'))),
                  FilledButton(
                    style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                    onPressed: () => _act('resume'),
                    child: Text(_t('Resume', 'চালু করুন')),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 48,
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        decoration: BoxDecoration(
                          color: Zinc.raised,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _dueColor(b.nextDueDate) == Zinc.muted ? Zinc.border : _dueColor(b.nextDueDate)),
                        ),
                        child: Column(
                          children: [
                            Text(
                              '${due?.day ?? '–'}',
                              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w800, fontSize: 18, height: 1.1),
                            ),
                            Text(due == null ? '' : _monthName(due), style: TextStyle(color: Zinc.muted, fontSize: 11)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n == null
                                  ? _t('No date set', 'তারিখ নেই')
                                  : n < 0
                                  ? _t('Overdue by ${-n} days', '${-n} দিন দেরি')
                                  : n == 0
                                  ? _t('Due today', 'আজ দিতে হবে')
                                  : _t('Due in $n days', '$n দিন পর'),
                              style: TextStyle(
                                color: _dueColor(b.nextDueDate) == Zinc.muted ? Zinc.text : _dueColor(b.nextDueDate),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              tk(b.amount),
                              style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size(0, 44)),
                          onPressed: () => _after(home._payBill(b)),
                          icon: const Icon(Icons.check, size: 18),
                          label: Text(_t('Mark paid', 'পরিশোধ হয়েছে')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Zinc.text,
                            side: BorderSide(color: Zinc.border),
                            minimumSize: const Size(0, 44),
                          ),
                          onPressed: () async {
                            if (await _confirm(
                              _t('Skip this payment?', 'এবারের টাকা বাদ দেবেন?'),
                              _t('Nothing is paid; the bill moves to its next date.', 'কোনো টাকা কাটা হবে না; বিল পরের তারিখে যাবে।'),
                              _t('Skip', 'বাদ দিন'),
                            )) {
                              await _act('skip');
                            }
                          },
                          icon: const Icon(Icons.skip_next_outlined, size: 18),
                          label: Text(_t('Skip', 'বাদ দিন')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
      const SizedBox(height: 12),
      MCard(
        title: _t('Payment history', 'পরিশোধের ইতিহাস'),
        info: _t(
          'Every time this bill was paid. Tap a payment to undo the latest one if it was a mistake.',
          'এই বিল যতবার দেওয়া হয়েছে। ভুল হলে সর্বশেষটা চেপে বাতিল করুন।',
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            mMetricGrid([
              mMetric(_t('Total paid', 'মোট দেওয়া'), tk(total)),
              mMetric(_t('Average', 'গড়'), _history.isEmpty ? '—' : tk(total / _history.length)),
              mMetric(_t('Last payment', 'সর্বশেষ'), _history.isEmpty ? '—' : dayHeading(_history.first.postingDate)),
            ]),
            const SizedBox(height: 8),
            if (_loading) LinearProgressIndicator(color: Zinc.accent),
            if (!_loading && _history.isEmpty)
              Padding(padding: const EdgeInsets.only(top: 8), child: mLabel(_t('Not paid through Finance yet.', 'এখনো ফাইন্যান্স থেকে দেওয়া হয়নি।'))),
            for (final t in _history)
              MRow(
                leading: mLogo('', _green, icon: Icons.check, size: 30),
                title: dayHeading(t.postingDate),
                subtitle:
                    '${t.accountName} · ${t.remarks.contains('(due ') ? '${_t('for', 'যে তারিখের')} ${t.remarks.split('(due ').last.replaceAll(')', '')}' : ''}',
                trailing: mAmount(tk(t.moneyOut)),
                onTap: () => _after(home._openEntry(t)),
              ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      MCard(
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Zinc.text,
                  side: BorderSide(color: Zinc.border),
                  minimumSize: const Size(0, 42),
                ),
                onPressed: () => _act(b.isActive ? 'pause' : 'resume'),
                icon: Icon(b.isActive ? Icons.pause : Icons.play_arrow, size: 18),
                label: Text(b.isActive ? _t('Pause', 'বন্ধ রাখুন') : _t('Resume', 'চালু করুন')),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: _red,
                  side: BorderSide(color: _red.withValues(alpha: 0.5)),
                  minimumSize: const Size(0, 42),
                ),
                onPressed: () async {
                  if (await _confirm(
                    _t('Delete this bill?', 'বিলটি মুছবেন?'),
                    _t('Past payments stay in Activity.', 'আগের পরিশোধ লেনদেনে থেকে যাবে।'),
                    _t('Delete', 'মুছুন'),
                    color: _red,
                  )) {
                    await _act('delete');
                  }
                },
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(_t('Delete', 'মুছুন')),
              ),
            ),
          ],
        ),
      ),
    ]);
  }
}

// ======================= Activity (search + filters) =======================

class _ActivityView extends StatefulWidget {
  final _MoneyHomeState home;
  final String initialSearch;
  final String? initialDay;
  final String initialRange;
  const _ActivityView({super.key, required this.home, this.initialSearch = '', this.initialDay, this.initialRange = 'all'});

  @override
  State<_ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<_ActivityView> {
  static const _pageSize = 50;
  late final _search = TextEditingController(text: widget.initialSearch);
  Timer? _debounce;
  String _flow = 'all';
  late String _range = widget.initialDay != null ? 'day' : widget.initialRange;
  String? _account;
  List<CashbookTransaction> _txs = [];
  int _page = 1;
  bool _more = false, _loading = true;

  _MoneyHomeState get home => widget.home;

  static final _ranges = {
    'all': ('All time', 'সব সময়'),
    'today': ('Today', 'আজ'),
    '7d': ('Last 7 days', 'গত ৭ দিন'),
    'this_month': ('This month', 'এই মাস'),
    'last_month': ('Last month', 'গত মাস'),
  };

  @override
  void initState() {
    super.initState();
    _fetch(reset: true);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  (String?, String?) get _dates {
    final now = DateTime.now();
    return switch (_range) {
      'day' => (widget.initialDay, widget.initialDay),
      'today' => (_ymd(now), _ymd(now)),
      '7d' => (_ymd(now.subtract(const Duration(days: 6))), _ymd(now)),
      'this_month' => (_ymd(DateTime(now.year, now.month)), _ymd(now)),
      'last_month' => (_ymd(DateTime(now.year, now.month - 1)), _ymd(DateTime(now.year, now.month, 0))),
      _ => (null, null),
    };
  }

  int _req = 0; // only the newest search may fill the list (typing fires several)

  Future<void> _fetch({bool reset = false}) async {
    if (reset) _page = 1;
    final req = ++_req;
    setState(() => _loading = true);
    final (from, to) = _dates;
    try {
      final r = await home._api.getCashbook(page: _page, pageLength: _pageSize, fromDate: from, toDate: to, account: _account, search: _search.text.trim());
      final got = ((r['transactions'] as List?) ?? []).cast<CashbookTransaction>();
      if (!mounted || req != _req) return;
      setState(() {
        _txs = reset ? got : [..._txs, ...got];
        _more = got.length == _pageSize;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Widget _menuChip<T>(String label, bool active, List<(T, String)> items, ValueChanged<T> onPick) => PopupMenuButton<T>(
    color: Zinc.raised,
    onSelected: onPick,
    itemBuilder: (_) => [for (final (v, l) in items) PopupMenuItem(value: v, child: Text(l))],
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: active ? Zinc.accent.withValues(alpha: 0.15) : Zinc.canvas,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: active ? Zinc.accent.withValues(alpha: 0.6) : Zinc.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(color: active ? Zinc.text : Zinc.muted, fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 4),
          Icon(Icons.expand_more, size: 16, color: active ? Zinc.text : Zinc.muted),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final shown = _txs
        .where(
          (t) => switch (_flow) {
            'in' => t.moneyIn > 0,
            'out' => t.moneyOut > 0,
            _ => true,
          },
        )
        .toList();
    final totalIn = shown.fold(0.0, (s, t) => s + t.moneyIn), totalOut = shown.fold(0.0, (s, t) => s + t.moneyOut);
    final accountName = home._accounts.where((a) => a.account == _account).firstOrNull?.name;
    final filtered = _range != 'all' || _account != null || _search.text.isNotEmpty || _flow != 'all';
    return RefreshIndicator(
      onRefresh: () => _fetch(reset: true),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
        children: [
          TextField(
            controller: _search,
            style: TextStyle(color: Zinc.text),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 400), () => _fetch(reset: true));
              setState(() {});
            },
            decoration: InputDecoration(
              isDense: true,
              hintText: _t('Search notes, names, record no…', 'নোট, নাম, নম্বর খুঁজুন…'),
              hintStyle: TextStyle(color: Zinc.muted),
              prefixIcon: Icon(Icons.search, color: Zinc.muted, size: 20),
              suffixIcon: _search.text.isEmpty
                  ? null
                  : IconButton(
                      icon: Icon(Icons.close, size: 18, color: Zinc.muted),
                      onPressed: () {
                        _search.clear();
                        _fetch(reset: true);
                      },
                    ),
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
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Zinc.accent),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MPillTabs<String>(
                items: [('all', _t('All', 'সব')), ('in', _t('In', 'আয়')), ('out', _t('Out', 'ব্যয়'))],
                value: _flow,
                onChanged: (v) => setState(() => _flow = v),
              ),
              _menuChip<String>(
                _range == 'day' ? dayHeading(widget.initialDay!) : _t(_ranges[_range]!.$1, _ranges[_range]!.$2),
                _range != 'all',
                [for (final e in _ranges.entries) (e.key, _t(e.value.$1, e.value.$2))],
                (v) {
                  _range = v;
                  _fetch(reset: true);
                },
              ),
              _menuChip<String>(
                accountName ?? _t('All accounts', 'সব অ্যাকাউন্ট'),
                _account != null,
                [('', _t('All accounts', 'সব অ্যাকাউন্ট')), for (final a in home._accounts) (a.account, a.name)],
                (v) {
                  _account = v.isEmpty ? null : v;
                  _fetch(reset: true);
                },
              ),
              if (filtered)
                TextButton(
                  onPressed: () {
                    _search.clear();
                    _flow = 'all';
                    _range = 'all';
                    _account = null;
                    _fetch(reset: true);
                  },
                  child: Text(_t('Reset', 'মুছুন')),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text('${shown.length}${_more ? '+' : ''} ${_t('entries', 'টি')}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
              const Spacer(),
              Text(
                '+${tk(totalIn)}',
                style: TextStyle(color: _green, fontSize: 12, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
              ),
              const SizedBox(width: 10),
              Text(
                '−${tk(totalOut)}',
                style: TextStyle(color: Zinc.text, fontSize: 12, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
              ),
              InfoDot(
                title: _t('Every money movement', 'সব লেনদেন'),
                text: _t(
                  'Every taka that moved in or out of any account, newest first. Search a note or a name, or narrow by date and account. Tap an entry to see it, fix it or remove it if it was a mistake. Sales are undone with a return at the counter.',
                  'যেকোনো অ্যাকাউন্টে টাকা আসা-যাওয়ার পুরো তালিকা, নতুন আগে। নোট বা নাম খুঁজুন, তারিখ ও অ্যাকাউন্ট দিয়ে ছাঁকুন। কোনো লেনদেন চাপলে দেখতে, ঠিক করতে বা ভুল হলে মুছতে পারবেন।',
                ),
              ),
            ],
          ),
          if (_loading && _txs.isEmpty)
            Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator(color: Zinc.accent)),
            ),
          if (!_loading && shown.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Center(
                child: mLabel(filtered ? _t('Nothing matches these filters.', 'এই ছাঁকনিতে কিছু নেই।') : _t('Nothing here yet.', 'এখানে এখনো কিছু নেই।')),
              ),
            ),
          ...dayGroups(shown, (t) async {
            await home._openEntry(t);
            _fetch(reset: true);
          }),
          if (_more)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: OutlinedButton(
                  onPressed: _loading
                      ? null
                      : () {
                          _page++;
                          _fetch();
                        },
                  child: Text(_loading ? _t('Loading…', 'লোড হচ্ছে…') : _t('Show more', 'আরও দেখুন')),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

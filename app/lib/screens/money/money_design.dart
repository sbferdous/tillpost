part of 'money_home.dart';

// Money's look: soft cards, one big number per card, small coloured "vs last month" pills,
// thin charts with a dotted grid. Layout ideas borrowed from MoneyMatter, drawn in Tillpost's zinc + rose.

const _violet = Color(0xFFA78BFA);

/// ৳850 · ৳68.4k · ৳1.25L · ৳2.1Cr — short amounts for chart labels and tight spaces.
String tkShort(double v) {
  final a = v.abs(), s = v < 0 ? '−' : '';
  String f(double x) => x >= 100 ? x.toStringAsFixed(0) : x.toStringAsFixed(x >= 10 ? 1 : 2).replaceFirst(RegExp(r'\.?0+$'), '');
  if (a >= 1e7) return '$s৳${f(a / 1e7)}Cr';
  if (a >= 1e5) return '$s৳${f(a / 1e5)}L';
  if (a >= 1e3) return '$s৳${f(a / 1e3)}k';
  return '$s৳${a.toStringAsFixed(0)}';
}

/// A Money card: title row (with ⓘ and an optional action on the right), then the content.
class MCard extends StatelessWidget {
  final String? title;
  final String? info;
  final Widget? action;
  final Widget child;
  final EdgeInsets padding;
  const MCard({super.key, this.title, this.info, this.action, required this.child, this.padding = const EdgeInsets.fromLTRB(16, 14, 16, 16)});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: padding,
    decoration: BoxDecoration(
      color: Zinc.card,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: Zinc.border),
      boxShadow: const [BoxShadow(color: Color(0x40000000), blurRadius: 18, offset: Offset(0, 6))],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          title!,
                          style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600, fontSize: 14, letterSpacing: -0.1),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (info != null) InfoDot(title: title!, text: info!),
                    ],
                  ),
                ),
                ?action,
              ],
            ),
          ),
        child,
      ],
    ),
  );
}

/// Small rounded tag: "▲ 12% vs Oct", "Lasts 2.4 months".
Widget mPill(String text, Color color, {IconData? icon}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
  decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(99)),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (icon != null) ...[Icon(icon, size: 12, color: color), const SizedBox(width: 4)],
      Flexible(
        child: Text(
          text,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
        ),
      ),
    ],
  ),
);

/// Big headline number.
Widget mBig(String text, {double size = 28, Color? color}) => Text(
  text,
  style: TextStyle(color: color ?? Zinc.text, fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -0.6, fontFeatures: Zinc.tabular),
);

Widget mLabel(String text) => Text(text, style: TextStyle(color: Zinc.muted, fontSize: 12));

/// Pill-shaped segmented switch (MoneyMatter's PillTabs).
class MPillTabs<T> extends StatelessWidget {
  final List<(T, String)> items;
  final T value;
  final ValueChanged<T> onChanged;
  const MPillTabs({super.key, required this.items, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Zinc.canvas,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: Zinc.border),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final (v, label) in items)
          GestureDetector(
            onTap: () => onChanged(v),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: v == value ? Zinc.raised : Colors.transparent, borderRadius: BorderRadius.circular(99)),
              child: Text(
                label,
                style: TextStyle(color: v == value ? Zinc.text : Zinc.muted, fontSize: 11, fontWeight: FontWeight.w600),
              ),
            ),
          ),
      ],
    ),
  );
}

/// Thin rounded bar split into coloured parts (e.g. cash / bank / wallets).
class MSegmentBar extends StatelessWidget {
  final List<(String, double, Color)> parts;
  const MSegmentBar({super.key, required this.parts});

  @override
  Widget build(BuildContext context) {
    final shown = parts.where((p) => p.$2 > 0).toList();
    final total = shown.fold(0.0, (s, p) => s + p.$2);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: SizedBox(
            height: 8,
            child: total <= 0
                ? Container(color: Zinc.raised)
                : Row(
                    children: [
                      for (var i = 0; i < shown.length; i++) ...[
                        if (i > 0) const SizedBox(width: 2),
                        Expanded(
                          flex: (shown[i].$2 / total * 1000).round().clamp(1, 1000),
                          child: Container(color: shown[i].$3),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            for (final p in parts)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: p.$3, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text(p.$1, style: TextStyle(color: Zinc.muted, fontSize: 12)),
                  const SizedBox(width: 6),
                  Text(
                    tkShort(p.$2),
                    style: TextStyle(color: Zinc.text, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// Thin progress bar with a soft gradient (loans, budgets).
Widget mProgress(double value, {Color? color, double height = 6}) => ClipRRect(
  borderRadius: BorderRadius.circular(99),
  child: Container(
    height: height,
    color: Zinc.raised,
    alignment: Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: value.clamp(0.0, 1.0),
      child: Container(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [(color ?? _green).withValues(alpha: 0.55), color ?? _green])),
      ),
    ),
  ),
);

// ======================= Spending pace =======================

/// "Spent this month so far, where it's heading, and how that compares with last month."
class SpendingPace extends StatefulWidget {
  /// get_money_trends day rows for this month and last month; `cost` = running costs.
  final List<Map<String, dynamic>> thisMonth, lastMonth;
  const SpendingPace({super.key, required this.thisMonth, required this.lastMonth});

  @override
  State<SpendingPace> createState() => _SpendingPaceState();
}

class _SpendingPaceState extends State<SpendingPace> {
  int? _hover;

  static List<double> _cum(List<Map<String, dynamic>> days) {
    var s = 0.0;
    return [for (final d in days) s += (d['cost'] as num?)?.toDouble() ?? 0];
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final monthDays = DateUtils.getDaysInMonth(now.year, now.month);
    final cur = _cum(widget.thisMonth);
    final prev = _cum(widget.lastMonth);
    final today = cur.length.clamp(1, monthDays);
    final spent = cur.isEmpty ? 0.0 : cur.last;
    final forecast = spent / today * monthDays;
    final prevByToday = prev.isEmpty ? 0.0 : prev[(today - 1).clamp(0, prev.length - 1)];
    final prevTotal = prev.isEmpty ? 0.0 : prev.last;
    final diff = prevByToday > 0 ? (spent - prevByToday) / prevByToday * 100 : null;
    final tone = diff == null || diff.abs() < 5 ? Zinc.muted : (diff > 0 ? _red : _green);
    final lastName = _monthName(DateTime(now.year, now.month - 1));

    String? hoverText;
    if (_hover != null) {
      final h = _hover!;
      final day = h + 1;
      final parts = <String>['$day ${_monthName(now)}'];
      if (h < cur.length) {
        parts.add('${_t('spent', 'খরচ')} ${tk(cur[h])}');
      } else {
        parts.add('${_t('heading for', 'সম্ভাব্য')} ~${tk(spent + (forecast - spent) * (day - today) / (monthDays - today).clamp(1, 99))}');
      }
      if (h < prev.length) parts.add('$lastName ${tk(prev[h])}');
      hoverText = parts.join('  ·  ');
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        mLabel('${_t('Running costs in', 'খরচ —')} ${_monthName(now)}'),
        const SizedBox(height: 2),
        mBig(tk(spent), size: 26),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(color: Zinc.muted, fontSize: 12),
                children: [
                  TextSpan(text: _t('On track for ', 'মাস শেষে প্রায় ')),
                  TextSpan(
                    text: '~${tk(forecast)}',
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                  ),
                ],
              ),
            ),
            if (diff != null) mPill('${diff.abs().round()}% ${_t('vs', 'বনাম')} $lastName', tone, icon: diff >= 0 ? Icons.arrow_upward : Icons.arrow_downward),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 18,
          child: hoverText == null
              ? FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _key(Zinc.accent, _t('This month', 'এই মাস')),
                      const SizedBox(width: 12),
                      _key(tone == Zinc.muted ? Zinc.muted : tone, _t('Forecast', 'পূর্বাভাস'), dashed: true),
                      const SizedBox(width: 12),
                      _key(Zinc.muted.withValues(alpha: 0.5), lastName),
                    ],
                  ),
                )
              : Text(
                  hoverText,
                  style: TextStyle(color: Zinc.text, fontSize: 11, fontFeatures: Zinc.tabular),
                ),
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, c) {
            void pick(Offset p) => setState(() => _hover = (p.dx / c.maxWidth * monthDays).floor().clamp(0, monthDays - 1));
            return MouseRegion(
              onHover: (e) => pick(e.localPosition),
              onExit: (_) => setState(() => _hover = null),
              child: GestureDetector(
                onTapDown: (e) => pick(e.localPosition),
                onHorizontalDragUpdate: (e) => pick(e.localPosition),
                onHorizontalDragEnd: (_) => setState(() => _hover = null),
                child: CustomPaint(
                  size: Size(c.maxWidth, 150),
                  painter: _PacePainter(cur: cur, prev: prev, monthDays: monthDays, forecast: forecast, tone: tone, hover: _hover),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: _stat('$lastName ${_t('by today', 'এই দিন পর্যন্ত')}', tk(prevByToday))),
            Expanded(child: _stat('$lastName ${_t('total', 'মোট')}', tk(prevTotal))),
            Expanded(child: _stat(_t('Per day', 'দৈনিক'), tk(spent / today))),
          ],
        ),
      ],
    );
  }

  Widget _stat(String label, String value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: TextStyle(color: Zinc.muted, fontSize: 11),
        overflow: TextOverflow.ellipsis,
      ),
      Text(
        value,
        style: TextStyle(color: Zinc.text, fontSize: 14, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
      ),
    ],
  );

  Widget _key(Color c, String label, {bool dashed = false}) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 14,
        height: 3,
        decoration: BoxDecoration(
          color: dashed ? null : c,
          borderRadius: BorderRadius.circular(2),
          border: dashed ? Border(bottom: BorderSide(color: c, width: 2)) : null,
        ),
      ),
      const SizedBox(width: 5),
      Text(label, style: TextStyle(color: Zinc.muted, fontSize: 11)),
    ],
  );
}

String _monthName(DateTime d) {
  const en = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  const bn = ['জানু', 'ফেব্রু', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', 'জুলাই', 'আগস্ট', 'সেপ্টে', 'অক্টো', 'নভে', 'ডিসে'];
  return _t(en[d.month - 1], bn[d.month - 1]);
}

class _PacePainter extends CustomPainter {
  final List<double> cur, prev;
  final int monthDays;
  final double forecast;
  final Color tone;
  final int? hover;
  _PacePainter({required this.cur, required this.prev, required this.monthDays, required this.forecast, required this.tone, this.hover});

  @override
  void paint(Canvas canvas, Size size) {
    const top = 8.0, bottom = 16.0;
    final h = size.height - top - bottom;
    final maxV = [forecast, if (prev.isNotEmpty) prev.last, if (cur.isNotEmpty) cur.last, 1.0].reduce((a, b) => a > b ? a : b) * 1.1;
    double x(num day) => size.width * (day / monthDays);
    double y(double v) => top + h - h * (v / maxV);

    // dotted grid + compact labels
    final grid = Paint()
      ..color = Zinc.border
      ..strokeWidth = 1;
    for (var g = 0; g <= 3; g++) {
      final v = maxV / 1.1 * g / 3;
      final yy = y(v);
      for (var xx = 0.0; xx < size.width; xx += 6) {
        canvas.drawLine(Offset(xx, yy), Offset(xx + 2, yy), grid);
      }
      if (g > 0) _text(canvas, tkShort(v), Offset(0, yy - 12), 9);
    }
    // day labels
    for (final d in [1, 10, 20, monthDays]) {
      final tp = _tp('$d', 9);
      tp.paint(canvas, Offset((x(d - 0.5) - tp.width / 2).clamp(0, size.width - tp.width), size.height - 12));
    }

    Path line(List<double> vals) {
      final p = Path();
      for (var i = 0; i < vals.length; i++) {
        final o = Offset(x(i + 1), y(vals[i]));
        i == 0 ? p.moveTo(x(0), y(0)) : null;
        p.lineTo(o.dx, o.dy);
      }
      return p;
    }

    // last month, faint
    if (prev.isNotEmpty) {
      canvas.drawPath(
        line(prev.take(monthDays).toList()),
        Paint()
          ..color = Zinc.muted.withValues(alpha: 0.4)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
    if (cur.isEmpty) return;
    // this month: soft area + line
    final l = line(cur);
    final area = Path.from(l)
      ..lineTo(x(cur.length), y(0))
      ..close();
    canvas.drawPath(
      area,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Zinc.accent.withValues(alpha: 0.22), Zinc.accent.withValues(alpha: 0.0)],
        ).createShader(Rect.fromLTWH(0, top, size.width, h)),
    );
    canvas.drawPath(
      l,
      Paint()
        ..color = Zinc.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.25
        ..strokeJoin = StrokeJoin.round,
    );
    // forecast: dotted from today to month end
    final from = Offset(x(cur.length), y(cur.last)), to = Offset(x(monthDays), y(forecast));
    if (cur.length < monthDays) {
      final dots = Paint()
        ..color = tone == Zinc.muted ? Zinc.muted : tone
        ..strokeWidth = 2.25
        ..strokeCap = StrokeCap.round;
      final len = (to - from).distance;
      for (var t = 0.0; t < len; t += 6) {
        canvas.drawPoints(PointMode.points, [Offset.lerp(from, to, t / len)!], dots);
      }
      canvas.drawCircle(to, 4.5, Paint()..color = tone == Zinc.muted ? Zinc.muted : tone);
      canvas.drawCircle(
        to,
        4.5,
        Paint()
          ..color = Zinc.card
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    canvas.drawCircle(from, 4.5, Paint()..color = Zinc.accent);
    canvas.drawCircle(
      from,
      4.5,
      Paint()
        ..color = Zinc.card
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    if (hover != null) {
      final hx = x(hover! + 1);
      canvas.drawLine(Offset(hx, top), Offset(hx, top + h), Paint()..color = Zinc.muted.withValues(alpha: 0.6));
    }
  }

  TextPainter _tp(String s, double size) => TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(color: Zinc.muted, fontSize: size, fontFeatures: Zinc.tabular),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _text(Canvas c, String s, Offset o, double size) => _tp(s, size).paint(c, o);

  @override
  bool shouldRepaint(_PacePainter o) => o.cur != cur || o.prev != prev || o.hover != hover || o.forecast != forecast;
}

// ======================= Next 30 days =======================

/// One upcoming payment: a bill or a loan installment.
typedef Upcoming = ({DateTime date, double amount, String title, IconData icon, VoidCallback? onPay, VoidCallback? onOpen});

/// 30 little bars, one per day, tall where a lot is due. Overdue = red, this week = amber.
class UpcomingStrip extends StatelessWidget {
  final List<Upcoming> items;
  const UpcomingStrip({super.key, required this.items});

  static const days = 30;

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final perDay = List<double>.filled(days, 0);
    final titles = List<List<String>>.generate(days, (_) => []);
    for (final u in items) {
      final i = DateUtils.dateOnly(u.date).difference(today).inDays.clamp(0, days); // overdue counts on today
      if (i >= days) continue;
      perDay[i] += u.amount;
      titles[i].add('${u.title} ${tk(u.amount)}');
    }
    final maxV = perDay.fold(0.0, (a, b) => b > a ? b : a);
    final total = perDay.fold(0.0, (a, b) => a + b);
    final overdue = items.any((u) => DateUtils.dateOnly(u.date).isBefore(today));
    String dd(int i) {
      final d = today.add(Duration(days: i));
      return '${d.day} ${_monthName(d)}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            mLabel(_t('Next 30 days', 'আগামী ৩০ দিন')),
            const Spacer(),
            Flexible(
              child: Text.rich(
                overflow: TextOverflow.ellipsis,

                TextSpan(
                  style: TextStyle(color: Zinc.muted, fontSize: 12),
                  children: [
                    TextSpan(
                      text: tk(total),
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                    ),
                    TextSpan(text: _t(' going out', ' যাবে')),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 34,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < days; i++)
                Expanded(
                  child: Tooltip(
                    message: titles[i].isEmpty ? dd(i) : '${dd(i)}\n${titles[i].join('\n')}',
                    triggerMode: TooltipTriggerMode.tap,
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 1),
                      height: perDay[i] <= 0 || maxV <= 0 ? 3 : 8 + 26 * perDay[i] / maxV,
                      decoration: BoxDecoration(
                        color: perDay[i] <= 0
                            ? Zinc.raised
                            : (i == 0 && overdue)
                            ? _red
                            : i < 7
                            ? _amber
                            : Zinc.accent.withValues(alpha: 0.75),
                        borderRadius: const BorderRadius.vertical(top: Radius.circular(2)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final l in [_t('Today', 'আজ'), dd(10), dd(20), dd(29)])
              Text(
                l,
                style: TextStyle(color: Zinc.muted, fontSize: 10, fontFeatures: Zinc.tabular),
              ),
          ],
        ),
      ],
    );
  }
}

// ======================= Activity rows =======================

/// Icon + colour for an activity row, from its note ("Tea & Food: …") or kind.
(IconData, Color) activityLook(CashbookTransaction t) {
  final cat = t.remarks.split(':').first.trim();
  for (final c in expenseCategories) {
    if (c.$1 == cat) return (c.$3, _amber);
  }
  if (t.voucherType == 'Sales Invoice') return (Icons.storefront_outlined, _green);
  if (t.voucherType == 'Purchase Invoice') return (Icons.local_shipping_outlined, _blue);
  final r = t.remarks.toLowerCase();
  if (r.startsWith('bill paid')) return (Icons.receipt_long_outlined, _amber);
  if (r.startsWith('loan')) return (Icons.credit_score, _violet);
  if (r.contains('owner') || r.contains('capital')) return (Icons.person_outline, _violet);
  if (r.startsWith('opening balance')) return (Icons.flag_outlined, Zinc.muted);
  return switch (t.transactionType) {
    'Account Transfer' => (Icons.swap_horiz, Zinc.muted),
    'Customer Collection' => (Icons.people_outline, _green),
    'Supplier Payment' => (Icons.local_shipping_outlined, _blue),
    _ => (t.moneyIn > 0 ? Icons.south_west : Icons.north_east, t.moneyIn > 0 ? _green : _red),
  };
}

/// "Tea & Food: staff tea" → ("Tea & Food", "staff tea"); sales and other kinds get a friendly title.
(String, String) activityTitle(CashbookTransaction t) {
  final r = t.remarks.trim();
  if (t.voucherType == 'Sales Invoice') return (_t('Sale', 'বিক্রি'), r.replaceFirst('POS Cashier: ', ''));
  if (t.voucherType == 'Purchase Invoice') return (_t('Stock purchase', 'মাল কেনা'), r.replaceFirst('Against Supplier Invoice ', ''));
  final firstLine = r.split('\n').first.replaceAll(RegExp(r'\.00\b'), '');
  // Payment Entry notes from ERPNext: "Amount BDT 500.0 transferred from Cash - DS to Shop Bank - DS" etc.
  String acc(String a) => a.replaceAll(RegExp(r' - [A-Z]+$'), '').trim();
  final pe = RegExp(r'^Amount \S+ [\d.,]+ (transferred from (.+) to (.+)|paid to (.+)|received from (.+))$').firstMatch(firstLine);
  if (pe != null) {
    if (pe.group(2) != null) return (_t('Transfer', 'স্থানান্তর'), '${acc(pe.group(2)!)} → ${acc(pe.group(3)!)}');
    if (pe.group(4) != null) return (_t('Paid supplier', 'সরবরাহকারীকে দেওয়া'), pe.group(4)!);
    return (_t('Collected from customer', 'কাস্টমার থেকে নেওয়া'), pe.group(5)!);
  }
  final i = firstLine.indexOf(':');
  if (i > 0 && i < 40) {
    final head = firstLine.substring(0, i).trim();
    final known = expenseCategories.where((c) => c.$1 == head).firstOrNull;
    return (known != null ? _t(known.$1, known.$2) : head, firstLine.substring(i + 1).trim());
  }
  if (firstLine.isNotEmpty) return (firstLine, t.party);
  return (t.party.isNotEmpty ? t.party : t.transactionType, '');
}

class ActivityRow extends StatelessWidget {
  final CashbookTransaction t;
  final VoidCallback? onTap;
  const ActivityRow({super.key, required this.t, this.onTap});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = activityLook(t);
    final (title, sub) = activityTitle(t);
    final isIn = t.moneyIn > 0;
    final account = t.accountName.isNotEmpty ? t.accountName : t.account;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      hoverColor: Zinc.raised,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), shape: BoxShape.circle),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w500),
                  ),
                  Text(
                    sub.isEmpty ? account : '$sub · $account',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Zinc.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '${isIn ? '+' : '−'}${tk(t.amount)}',
              style: TextStyle(color: isIn ? _green : Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Today", "Yesterday", "Sat 8 Nov".
String dayHeading(String ymd) {
  final d = DateTime.tryParse(ymd);
  if (d == null) return ymd;
  final today = DateUtils.dateOnly(DateTime.now());
  final diff = today.difference(DateUtils.dateOnly(d)).inDays;
  if (diff == 0) return _t('Today', 'আজ');
  if (diff == 1) return _t('Yesterday', 'গতকাল');
  const wd = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const wdBn = ['সোম', 'মঙ্গল', 'বুধ', 'বৃহঃ', 'শুক্র', 'শনি', 'রবি'];
  return '${_t(wd[d.weekday - 1], wdBn[d.weekday - 1])} ${d.day} ${_monthName(d)}';
}

// ======================= Loan maths =======================

/// Months left, payoff month and interest still to pay for a loan paid by a fixed monthly installment.
/// Null when there's no installment, or it doesn't even cover the monthly interest.
({int months, DateTime payoff, double interestLeft})? loanProjection(double owed, double ratePct, double emi, {double extra = 0}) {
  final pay = emi + extra;
  if (owed <= 0 || pay <= 0) return null;
  final r = ratePct / 1200;
  int n;
  if (r <= 0) {
    n = (owed / pay).ceil();
  } else {
    if (pay <= owed * r) return null;
    n = (-math.log(1 - r * owed / pay) / math.log(1 + r)).ceil();
  }
  // walk the schedule for an exact interest figure (last payment is smaller)
  var bal = owed, interest = 0.0;
  for (var i = 0; i < n && bal > 0; i++) {
    final it = bal * r;
    interest += it;
    bal = bal + it - pay;
  }
  final now = DateTime.now();
  return (months: n, payoff: DateTime(now.year, now.month + n), interestLeft: interest);
}

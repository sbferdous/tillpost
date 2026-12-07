import 'package:flutter/material.dart';

import '../../services/localization_service.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import '../mobile/mobile_theme.dart';

String _t(String en, String bn) => LocalizationService().isBangla ? bn : en;
Color get _green => Zinc.ok;
Color get _red => Zinc.error;

String _iso(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _nice(String iso) {
  final d = DateTime.parse(iso);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

double _n(Object? v) => (v as num?)?.toDouble() ?? 0;

/// The old paper book (halkhata), one page per day: opening cash, total sold, total expenses.
/// Information only: the days are kept as old-sales records (Reports read them) and never change Finance's cash.
/// When a day opens with less cash than the day before closed, the difference shows as "money gone without a record".
/// Keyboard-first: type Sold, Tab, Expenses, Enter → saved, and the next day is ready with its opening filled in.
class HalkhataScreen extends StatefulWidget {
  final PosApiService apiService;
  const HalkhataScreen({super.key, required this.apiService});

  @override
  State<HalkhataScreen> createState() => _HalkhataScreenState();
}

class _HalkhataScreenState extends State<HalkhataScreen> {
  static final _firstDay = DateTime(2026, 2, 25); // the book starts here

  List<Map<String, dynamic>> _days = [];
  Map<String, dynamic> _totals = {};
  bool _loading = true, _saving = false;
  String? _error, _saved;

  DateTime _date = _firstDay;
  final _opening = TextEditingController(), _sold = TextEditingController(), _expenses = TextEditingController();
  final _soldFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_opening, _sold, _expenses]) {
      c.dispose();
    }
    _soldFocus.dispose();
    super.dispose();
  }

  void _apply(Map<String, dynamic> r) {
    _days = [for (final d in (r['days'] as List? ?? [])) Map<String, dynamic>.from(d as Map)];
    _totals = Map<String, dynamic>.from(r['totals'] as Map? ?? {});
  }

  Future<void> _load() async {
    try {
      final r = await widget.apiService.getHalkhataDays();
      if (!mounted) return;
      setState(() {
        _apply(r);
        _loading = false;
        _nextDay();
      });
    } catch (e) {
      if (mounted) setState(() => (_error = '$e', _loading = false));
    }
  }

  /// Closing cash of the last day before [d] — what the book should open with on [d].
  double _expectedOpening(DateTime d) {
    final before = _days.where((x) => x['date'].compareTo(_iso(d)) < 0);
    return before.isEmpty ? 0 : _n(before.last['closing']);
  }

  void _fill(DateTime d) {
    _date = d;
    final existing = _days.where((x) => x['date'] == _iso(d)).firstOrNull;
    String a(double v) => formatBdAmountText(v.toStringAsFixed(0));
    if (existing != null) {
      _opening.text = a(_n(existing['opening']));
      _sold.text = a(_n(existing['sold']));
      _expenses.text = a(_n(existing['expenses']));
    } else {
      final exp = _expectedOpening(d);
      _opening.text = _days.isEmpty && exp == 0 ? '' : a(exp);
      _sold.clear();
      _expenses.clear();
    }
  }

  void _nextDay() {
    final last = _days.isEmpty ? null : DateTime.parse(_days.last['date'] as String);
    var next = last == null ? _firstDay : last.add(const Duration(days: 1));
    final today = DateTime.now();
    if (next.isAfter(today)) next = DateTime(today.year, today.month, today.day);
    _fill(next);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_opening.text.trim().isEmpty) {
      return setState(() => _error = _t('Type the opening cash written on the page.', 'পাতায় লেখা শুরুর ক্যাশ লিখুন।'));
    }
    setState(() => (_saving = true, _error = null, _saved = null));
    try {
      final r = await widget.apiService.saveHalkhataDay(
        date: _iso(_date),
        opening: parseBdAmount(_opening.text),
        sold: parseBdAmount(_sold.text),
        expenses: parseBdAmount(_expenses.text),
      );
      if (!mounted) return;
      final saved = _nice(_iso(_date));
      setState(() {
        _apply(r);
        _saving = false;
        _saved = _t('Saved $saved.', '$saved সেভ হয়েছে।');
        _nextDay();
      });
      _soldFocus.requestFocus();
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = e.toString().replaceAll('Exception: ', '')));
    }
  }

  Future<void> _delete(String iso) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_t('Remove ${_nice(iso)}?', '${_nice(iso)} মুছবেন?')),
        content: Text(_t('It is removed from the old records. The next day keeps the opening cash written in the book.',
            'এই দিনটি পুরোনো রেকর্ড থেকে মুছে যাবে।')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(_t('Keep', 'রাখুন'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(_t('Remove', 'মুছুন'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final r = await widget.apiService.deleteHalkhataDay(iso);
      if (mounted) {
        setState(() {
          _apply(r);
          _nextDay();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceAll('Exception: ', ''));
    }
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: today);
    if (d != null && mounted) setState(() => _fill(d));
  }

  Widget _metric(String label, String value, {Color? color, Key? key}) => Container(
        key: key,
        padding: const EdgeInsets.all(12),
        decoration: Zinc.cardBox(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(value, style: TextStyle(color: color ?? Zinc.text, fontSize: 20, fontWeight: FontWeight.w800, fontFeatures: Zinc.tabular)),
          ),
        ]),
      );

  Widget _field(String label, TextEditingController c, {Key? key, FocusNode? focus, bool last = false}) => TextField(
        key: key,
        controller: c,
        focusNode: focus,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: const [BdAmountInputFormatter()],
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        onSubmitted: last ? (_) => _save() : null,
        onChanged: (_) => setState(() {}),
        style: TextStyle(color: Zinc.text, fontSize: 16, fontFeatures: Zinc.tabular),
        decoration: InputDecoration(labelText: label, prefixText: '৳ '),
      );

  @override
  Widget build(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: Zinc.accent));
    final expected = _expectedOpening(_date);
    final hasBefore = _days.any((x) => x['date'].compareTo(_iso(_date)) < 0);
    final opening = parseBdAmount(_opening.text);
    final diff = opening - expected;
    final closing = opening + parseBdAmount(_sold.text) - parseBdAmount(_expenses.text);
    final editing = _days.any((x) => x['date'] == _iso(_date));
    final gone = _n(_totals['money_gone']);

    return ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 40), children: [
      Text(
        _t('Copy each page of the paper book: the opening cash, the total sold and the total spent that day. '
            'Kept as a record only: it does not change the cash in Finance.',
            'খাতার প্রতিটি পাতা তুলুন: শুরুর ক্যাশ, মোট বিক্রি, মোট খরচ। শুধু রেকর্ড: ফাইন্যান্সের ক্যাশে কিছু বদলাবে না।'),
        style: TextStyle(color: Zinc.muted, fontSize: 12),
      ),
      const SizedBox(height: 12),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth > 700 ? 4 : 2;
        final w = (c.maxWidth - 10 * (cols - 1)) / cols;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final m in [
            _metric(_t('Days entered', 'দিন'), '${_days.length}'),
            _metric(_t('Sold', 'বিক্রি'), taka(_n(_totals['sold'])), color: _green),
            _metric(_t('Spent', 'খরচ'), taka(_n(_totals['expenses']))),
            _metric(_t('Money gone without a record', 'হিসাব ছাড়া চলে যাওয়া টাকা'), taka(gone),
                color: gone > 0 ? _red : Zinc.text, key: const ValueKey('hk_money_gone')),
          ])
            SizedBox(width: w, child: m),
        ]);
      }),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(14),
        decoration: Zinc.cardBox(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text(editing ? _t('Fixing ${_nice(_iso(_date))}', '${_nice(_iso(_date))} ঠিক করছেন') : _t('Next page', 'পরের পাতা'),
                  style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
            ),
            OutlinedButton.icon(
              key: const ValueKey('hk_date'),
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today, size: 16),
              label: Text(_nice(_iso(_date))),
            ),
          ]),
          const SizedBox(height: 12),
          Wrap(spacing: 12, runSpacing: 12, children: [
            for (final f in [
              _field(_t('Opening cash', 'শুরুর ক্যাশ'), _opening, key: const ValueKey('hk_opening')),
              _field(_t('Total sold', 'মোট বিক্রি'), _sold, key: const ValueKey('hk_sold'), focus: _soldFocus),
              _field(_t('Total spent', 'মোট খরচ'), _expenses, key: const ValueKey('hk_expenses'), last: true),
            ])
              SizedBox(width: 200, child: f),
          ]),
          const SizedBox(height: 10),
          if (hasBefore && _opening.text.trim().isNotEmpty && diff.abs() >= 1)
            Text(
              diff < 0
                  ? _t('${taka(-diff)} less than the day before closed with (${taka(expected)}) → counted as money gone without a record.',
                      'আগের দিনের চেয়ে ${taka(-diff)} কম → হিসাব ছাড়া চলে যাওয়া টাকা।')
                  : _t('${taka(diff)} more than the day before closed with (${taka(expected)}) → counted as money added.',
                      'আগের দিনের চেয়ে ${taka(diff)} বেশি → যোগ করা টাকা।'),
              key: const ValueKey('hk_gap_hint'),
              style: TextStyle(color: diff < 0 ? _red : _green, fontSize: 12),
            ),
          Text(_t('Closing cash: ${taka(closing)}', 'দিন শেষের ক্যাশ: ${taka(closing)}'),
              style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: _red))),
          if (_saved != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_saved!, style: TextStyle(color: _green))),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              key: const ValueKey('hk_save'),
              onPressed: _saving ? null : _save,
              icon: const Icon(Icons.check, size: 18),
              label: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(_saving ? _t('Saving…', 'সেভ হচ্ছে…') : _t('Save day', 'দিন সেভ')),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(4)),
                  child: const Text('Enter', style: TextStyle(fontSize: 10)),
                ),
              ]),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 16),
      for (final d in _days.reversed)
        Card(
          margin: const EdgeInsets.only(bottom: 6),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            key: ValueKey('hk_day_${d['date']}'),
            dense: true,
            onTap: () => setState(() => _fill(DateTime.parse(d['date'] as String))),
            title: Text(_nice(d['date'] as String), style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
            subtitle: Text(
              '${taka(_n(d['opening']))} → ${taka(_n(d['closing']))} · ${_t('sold', 'বিক্রি')} ${taka(_n(d['sold']))} · ${_t('spent', 'খরচ')} ${taka(_n(d['expenses']))}',
              style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
            ),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (d != _days.first && _n(d['gap']).abs() >= 1)
                Text(_n(d['gap']) < 0 ? '−${taka(-_n(d['gap']))}' : '+${taka(_n(d['gap']))}',
                    style: TextStyle(color: _n(d['gap']) < 0 ? _red : _green, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular)),
              IconButton(
                tooltip: _t('Remove this day', 'এই দিন মুছুন'),
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () => _delete(d['date'] as String),
              ),
            ]),
          ),
        ),
    ]);
  }
}

/// Opens the halkhata as its own page (Finance ⋮ → Halkhata).
Future<void> openHalkhata(BuildContext context, PosApiService api) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(title: Text(_t('Halkhata — old paper book', 'হালখাতা — পুরনো খাতা'))),
        body: SafeArea(child: HalkhataScreen(apiService: api)),
      ),
    ));

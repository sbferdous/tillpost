// Buying trip: note every piece you buy while going shop to shop (works with no connection to the shop),
// then "Send to shop" turns it into one purchase memo per shop. Pieces without a selling price arrive as
// "pending" products to finish on the PC (sizes, barcodes, labels); pieces with one are ready to sell.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';

import '../../models/finance_model.dart';

import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import '../money/money_home.dart' show tk;
import 'mobile_theme.dart';
import '../../services/app_home.dart';

class TripLine {
  final String shop, category, name;
  final int qty;
  final double buy, sell;
  const TripLine({required this.shop, required this.category, this.name = '', this.qty = 1, required this.buy, this.sell = 0});

  double get total => qty * buy;

  Map<String, dynamic> toJson() => {'shop': shop, 'category': category, 'name': name, 'qty': qty, 'buy': buy, 'sell': sell};
  factory TripLine.fromJson(Map<String, dynamic> j) => TripLine(
        shop: j['shop'] as String,
        category: j['category'] as String,
        name: j['name'] as String? ?? '',
        qty: (j['qty'] as num).toInt(),
        buy: (j['buy'] as num).toDouble(),
        sell: (j['sell'] as num? ?? 0).toDouble(),
      );

  /// The purchase-memo line the server expects.
  Map<String, dynamic> toItem() => {
        'item_name': name.isNotEmpty ? name : '$category ($shop)',
        'item_group': category,
        'qty': qty,
        'rate': buy,
        if (sell > 0) ...{'is_new': true, 'selling_price': sell} else 'is_pending': true,
      };
}

/// One trip, kept in a file on the phone until every shop's memo reached the server.
class BuyingTrip {
  String id;
  String date;
  List<TripLine> lines;
  Map<String, String> pay; // shop -> account it was paid from, or 'due'
  Map<String, String> sent; // shop -> purchase memo id on the server
  double transport;
  bool transportSent;
  // Cached from the server so the trip works offline.
  List<String> categories, knownShops;
  Map<String, String> accounts; // account id -> name

  BuyingTrip({
    required this.id,
    required this.date,
    List<TripLine>? lines,
    Map<String, String>? pay,
    Map<String, String>? sent,
    this.transport = 0,
    this.transportSent = false,
    List<String>? categories,
    List<String>? knownShops,
    Map<String, String>? accounts,
  })  : lines = lines ?? [],
        pay = pay ?? {},
        sent = sent ?? {},
        categories = categories ?? [],
        knownShops = knownShops ?? [],
        accounts = accounts ?? {};

  factory BuyingTrip.fresh([BuyingTrip? keepCache]) {
    final now = DateTime.now();
    return BuyingTrip(
      id: now.millisecondsSinceEpoch.toRadixString(36).toUpperCase(),
      date: now.toIso8601String().substring(0, 10),
      categories: keepCache?.categories,
      knownShops: keepCache?.knownShops,
      accounts: keepCache?.accounts,
    );
  }

  List<String> get shops => {for (final l in lines) l.shop}.toList();
  List<TripLine> linesOf(String shop) => lines.where((l) => l.shop == shop).toList();
  double totalOf(String shop) => linesOf(shop).fold(0.0, (s, l) => s + l.total);
  double get total => lines.fold(0.0, (s, l) => s + l.total);
  int get pieces => lines.fold(0, (s, l) => s + l.qty);
  bool get allSent => lines.isNotEmpty && shops.every(sent.containsKey) && (transport <= 0 || transportSent);

  /// Stable per shop, so a resend after a dropped connection is recognised by the server.
  /// Hashed because shop names are often Bangla.
  String billNo(String shop) => 'TRIP-$id-${sha1.convert(utf8.encode(shop)).toString().substring(0, 8).toUpperCase()}';

  Map<String, dynamic> toJson() => {
        'id': id, 'date': date, 'lines': [for (final l in lines) l.toJson()], 'pay': pay, 'sent': sent,
        'transport': transport, 'transport_sent': transportSent,
        'categories': categories, 'known_shops': knownShops, 'accounts': accounts,
      };

  factory BuyingTrip.fromJson(Map<String, dynamic> j) => BuyingTrip(
        id: j['id'] as String,
        date: j['date'] as String,
        lines: [for (final l in j['lines'] as List) TripLine.fromJson(l as Map<String, dynamic>)],
        pay: (j['pay'] as Map).cast<String, String>(),
        sent: (j['sent'] as Map).cast<String, String>(),
        transport: (j['transport'] as num? ?? 0).toDouble(),
        transportSent: j['transport_sent'] == true,
        categories: (j['categories'] as List? ?? []).cast<String>(),
        knownShops: (j['known_shops'] as List? ?? []).cast<String>(),
        accounts: (j['accounts'] as Map? ?? {}).cast<String, String>(),
      );
}

class TripStore {
  final File file;
  TripStore(this.file);

  // Same app data dir as PairingStore.device().
  factory TripStore.device() {
    final base = Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost';
    return TripStore(File('$base/tillpost_buying_trip.json'));
  }

  BuyingTrip load() {
    try {
      if (file.existsSync()) return BuyingTrip.fromJson(jsonDecode(file.readAsStringSync()) as Map<String, dynamic>);
    } catch (_) {}
    return BuyingTrip.fresh();
  }

  void save(BuyingTrip t) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(t.toJson()));
  }
}

/// Sends every shop not sent yet; saves progress after each memo so a failure halfway loses nothing.
Future<void> sendTrip(PosApiService api, BuyingTrip trip, void Function() save) async {
  for (final shop in trip.shops) {
    if (trip.sent.containsKey(shop)) continue;
    final from = trip.pay[shop];
    final total = trip.totalOf(shop);
    final res = await api.createPurchaseIntake(
      supplier: shop,
      billNo: trip.billNo(shop),
      postingDate: trip.date,
      items: [for (final l in trip.linesOf(shop)) l.toItem()],
      paymentStatus: from == 'due' ? 'Unpaid' : 'Paid',
      amountPaid: from == 'due' ? 0 : total,
      paidFrom: from == 'due' ? null : from,
      remarks: 'Buying trip ${trip.date} (phone)',
    );
    trip.sent[shop] = res['invoice_id']?.toString() ?? 'sent';
    save();
  }
  if (trip.transport > 0 && !trip.transportSent) {
    await api.recordExpense(
      expenseAccount: 'Transport',
      amount: trip.transport,
      remarks: 'Transport: buying trip ${trip.date}',
      date: trip.date,
      clientTxId: 'TRIP-${trip.id}-transport',
    );
    trip.transportSent = true;
    save();
  }
}

const _fallbackCategories = ['Saree', 'Three Piece', 'Kurti', 'Panjabi', 'Shirt', 'Pant', 'Kids', 'Orna', 'Others'];

class BuyingTripView extends StatefulWidget {
  final PosApiService apiService;
  final TripStore? store;
  const BuyingTripView({super.key, required this.apiService, this.store});

  @override
  State<BuyingTripView> createState() => _BuyingTripViewState();
}

class _BuyingTripViewState extends State<BuyingTripView> {
  late final TripStore _store = widget.store ?? TripStore.device();
  late BuyingTrip _trip = _store.load();
  late final _transport = TextEditingController(text: _trip.transport > 0 ? _trip.transport.toStringAsFixed(0) : '');
  bool _sending = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refreshCache();
  }

  @override
  void dispose() {
    _transport.dispose();
    super.dispose();
  }

  void _save() => _store.save(_trip);

  /// Categories, past shops and money accounts, remembered for when there's no connection.
  Future<void> _refreshCache() async {
    final api = widget.apiService;
    try {
      final r = await Future.wait([api.getItemGroups(), api.getPurchaseSources(), api.getMoneyOverview()]);
      final ov = r[2] as FinancialOverviewModel;
      if (!mounted) return;
      setState(() {
        _trip.categories = (r[0] as List<String>).where((c) => c != 'All Item Groups').toList();
        _trip.knownShops = r[1] as List<String>;
        _trip.accounts = {for (final a in [...ov.cashAccounts, ...ov.bankAccounts, ...ov.walletAccounts]) a.account: a.name};
      });
      _save();
    } catch (_) {} // offline: keep the cached lists
  }

  Future<void> _send() async {
    _trip.transport = parseBdAmount(_transport.text);
    setState(() => (_sending = true, _message = null));
    try {
      await sendTrip(widget.apiService, _trip, _save);
      _message = 'Sent. Sort pending pieces into sizes and colours: Products → Add products (or the PC: Products → Pending Intake).';
    } catch (e) {
      _message = 'Not sent: ${e.toString().replaceAll('Exception: ', '')}\nYour trip is saved on this phone — send again when you are on the shop Wi-Fi.';
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _newTrip() async {
    if (!_trip.allSent && _trip.lines.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text('Throw away this trip?', style: TextStyle(color: Zinc.text)),
          content: Text('Some pieces were not sent to the shop yet.', style: TextStyle(color: Zinc.muted)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Throw away', style: TextStyle(color: Zinc.accent))),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() {
      _trip = BuyingTrip.fresh(_trip);
      _transport.clear();
      _message = null;
    });
    _save();
  }

  Future<void> _addPiece() async {
    final last = _trip.lines.lastOrNull;
    final added = await showModalBottomSheet<List<TripLine>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Zinc.card,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: _PieceForm(
          shops: [..._trip.shops.reversed, ..._trip.knownShops.where((s) => !_trip.shops.contains(s))],
          categories: _trip.categories.isNotEmpty ? _trip.categories : _fallbackCategories,
          shop: last?.shop ?? '',
          category: last?.category,
          lockedShops: _trip.sent.keys.toSet(),
        ),
      ),
    );
    if (added == null || added.isEmpty) return;
    setState(() => _trip.lines.addAll(added));
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final t = _trip;
    final unsent = t.shops.where((s) => !t.sent.containsKey(s)).length;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('trip_add_piece'),
        backgroundColor: Zinc.accent,
        onPressed: _addPiece,
        icon: Icon(Icons.add, color: Zinc.onAccent),
        label: Text('Add piece', style: TextStyle(color: Zinc.onAccent, fontWeight: FontWeight.bold)),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: Zinc.cardBox(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Trip ${t.date}', style: TextStyle(color: Zinc.muted)),
            Text(tk(t.total), style: TextStyle(color: Zinc.text, fontSize: 28, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
            Text('${t.pieces} pieces · ${t.shops.length} shops', style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular)),
            const SizedBox(height: 6),
            Text('Saved on this phone — works without internet. Send when back at the shop.',
                style: TextStyle(color: Zinc.muted, fontSize: 12)),
          ]),
        ),
        if (t.lines.isEmpty)
          Padding(
            padding: EdgeInsets.all(24),
            child: Text('Tap "Add piece" for every item you buy: shop, category, price.\nNo shop connection needed.',
                textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
          ),
        for (final shop in t.shops) _shopCard(shop),
        if (t.lines.isNotEmpty) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _transport,
            enabled: !t.transportSent,
            keyboardType: TextInputType.number,
            inputFormatters: const [BdAmountInputFormatter()],
            onChanged: (v) {
              t.transport = parseBdAmount(v);
              _save();
            },
            style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
            decoration: InputDecoration(
              labelText: t.transportSent ? 'Transport recorded in Finance' : 'Rickshaw / transport for this trip (optional)',
              labelStyle: TextStyle(color: Zinc.muted),
              prefixText: '৳ ',
              filled: true,
              fillColor: Zinc.card,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(height: 12),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(_message!, style: TextStyle(color: _message!.startsWith('Sent') ? Zinc.ok : Zinc.warn)),
            ),
          if (!t.allSent)
            SizedBox(
              height: 48,
              child: FilledButton.icon(
                key: const ValueKey('trip_send'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                onPressed: _sending ? null : _send,
                icon: _sending
                    ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.text))
                    : const Icon(Icons.cloud_upload_outlined),
                label: Text('Send to shop ($unsent ${unsent == 1 ? 'memo' : 'memos'})'),
              ),
            ),
          TextButton(onPressed: _newTrip, child: Text(t.allSent ? 'Start a new trip' : 'Throw away and start over')),
        ],
      ]),
    );
  }

  Widget _shopCard(String shop) {
    final t = _trip;
    final sent = t.sent[shop];
    final pay = t.pay[shop];
    Widget chip(String label, String? value) => ChoiceChip(
          label: Text(label),
          selected: pay == value,
          showCheckmark: false,
          selectedColor: Zinc.accent,
          backgroundColor: Zinc.raised,
          side: BorderSide(color: Zinc.border),
          labelStyle: TextStyle(color: pay == value ? Zinc.text : Zinc.muted, fontSize: 12),
          onSelected: (_) {
            setState(() => value == null ? t.pay.remove(shop) : t.pay[shop] = value);
            _save();
          },
        );
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: Zinc.cardBox(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.storefront_outlined, color: Zinc.muted, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(shop, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 16))),
          Text(tk(t.totalOf(shop)), style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
        ]),
        for (final l in t.linesOf(shop))
          Row(children: [
            Expanded(
              child: Text('${l.category}${l.name.isNotEmpty ? ' · ${l.name}' : ''}${l.sell > 0 ? '' : '  (finish on PC)'}',
                  style: TextStyle(color: Zinc.muted), overflow: TextOverflow.ellipsis),
            ),
            Text('${l.qty} × ${tk(l.buy)}', style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular)),
            if (sent == null)
              IconButton(
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 18, color: Zinc.muted),
                tooltip: 'Remove',
                onPressed: () {
                  setState(() => t.lines.remove(l));
                  _save();
                },
              ),
          ]),
        const SizedBox(height: 6),
        if (sent != null)
          Text('Sent ✓ $sent', style: TextStyle(color: Zinc.ok, fontSize: 12))
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            chip('Paid cash', null),
            for (final e in t.accounts.entries.where((e) => !e.key.startsWith('Cash -'))) chip('Paid ${e.value}', e.key),
            chip('Owe them', 'due'),
          ]),
      ]),
    );
  }
}

/// Add one or more pieces; "Add & next" keeps the shop and category for the next piece.
class _PieceForm extends StatefulWidget {
  final List<String> shops, categories;
  final String shop;
  final String? category;
  final Set<String> lockedShops;
  const _PieceForm({required this.shops, required this.categories, required this.shop, this.category, required this.lockedShops});

  @override
  State<_PieceForm> createState() => _PieceFormState();
}

class _PieceFormState extends State<_PieceForm> {
  late final _shop = TextEditingController(text: widget.lockedShops.contains(widget.shop) ? '' : widget.shop);
  final _name = TextEditingController();
  final _buy = TextEditingController();
  final _sell = TextEditingController();
  late String _category = widget.category ?? widget.categories.first;
  int _qty = 1;
  final List<TripLine> _added = [];
  String? _error;

  @override
  void dispose() {
    for (final c in [_shop, _name, _buy, _sell]) {
      c.dispose();
    }
    super.dispose();
  }

  bool _take() {
    final shop = _shop.text.trim();
    final buy = parseBdAmount(_buy.text);
    final err = shop.isEmpty
        ? 'Which shop?'
        : widget.lockedShops.contains(shop)
            ? 'This shop\'s memo was already sent. Use another name, e.g. "$shop 2".'
            : buy <= 0
                ? 'Type the buying price.'
                : null;
    setState(() => _error = err);
    if (err != null) return false;
    _added.add(TripLine(shop: shop, category: _category, name: _name.text.trim(), qty: _qty, buy: buy, sell: parseBdAmount(_sell.text)));
    return true;
  }

  InputDecoration _deco(String label, {bool money = false}) => InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: Zinc.muted),
        prefixText: money ? '৳ ' : null,
        filled: true,
        fillColor: Zinc.raised,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
      );

  @override
  Widget build(BuildContext context) {
    final white = TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular);
    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
          label: Text(label),
          selected: selected,
          showCheckmark: false,
          selectedColor: Zinc.accent,
          backgroundColor: Zinc.raised,
          side: BorderSide(color: Zinc.border),
          labelStyle: TextStyle(color: selected ? Zinc.text : Zinc.muted, fontSize: 12),
          onSelected: (_) => onTap(),
        );
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Flexible(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            if (_added.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('${_added.length} added — keep going or tap Done', style: TextStyle(color: Zinc.ok)),
              ),
            TextField(key: const ValueKey('piece_shop'), controller: _shop, style: white, decoration: _deco('Shop'), onChanged: (_) => setState(() {})),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in widget.shops.where((s) => !widget.lockedShops.contains(s)).take(8))
                chip(s, _shop.text.trim() == s, () => setState(() => _shop.text = s)),
            ]),
            const SizedBox(height: 12),
            Text('Category', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in widget.categories) chip(c, _category == c, () => setState(() => _category = c)),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _name, style: white, decoration: _deco('What is it? (optional) e.g. Red Jamdani')),
            const SizedBox(height: 12),
            Row(children: [
              IconButton.filledTonal(onPressed: _qty > 1 ? () => setState(() => _qty--) : null, icon: const Icon(Icons.remove)),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Text('$_qty pcs', style: white.copyWith(fontSize: 18))),
              IconButton.filledTonal(onPressed: () => setState(() => _qty++), icon: const Icon(Icons.add)),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('piece_buy'),
                  controller: _buy,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [BdAmountInputFormatter()],
                  style: white.copyWith(fontWeight: FontWeight.bold),
                  decoration: _deco('Bought for (each)', money: true),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _sell,
                  keyboardType: TextInputType.number,
                  inputFormatters: const [BdAmountInputFormatter()],
                  style: white,
                  decoration: _deco('Sell for (optional)', money: true),
                ),
              ),
            ]),
            Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text('No selling price → finish it on the PC (sizes, barcode, price).', style: TextStyle(color: Zinc.muted, fontSize: 11)),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Zinc.accent))),
          ]),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('piece_next'),
              onPressed: () {
                if (!_take()) return;
                setState(() {
                  _error = null;
                  _qty = 1;
                  for (final c in [_name, _buy, _sell]) {
                    c.clear();
                  }
                });
              },
              child: const Text('Add & next'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              key: const ValueKey('piece_done'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () {
                // Done with an empty form just closes; a filled form is added first.
                if (_buy.text.isNotEmpty && !_take()) return;
                Navigator.pop(context, _added);
              },
              child: const Text('Done'),
            ),
          ),
        ]),
      ),
    ]);
  }
}

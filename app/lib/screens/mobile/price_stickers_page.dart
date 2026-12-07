import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import '../../services/sticker_print.dart';
import 'mobile_theme.dart';

/// Price stickers (Products ⋮): one ৳<price> sticker for undergarments and anything that gets no sticker per piece.
/// The list is every price used by products switched to "Price sticker only" (product page → Print stickers); any
/// other price can be typed. At the till, scanning one lists everything in stock at that price to pick from.
class PriceStickersPage extends StatefulWidget {
  final PosApiService api;
  const PriceStickersPage({super.key, required this.api});

  @override
  State<PriceStickersPage> createState() => _PriceStickersPageState();
}

class _PriceStickersPageState extends State<PriceStickersPage> {
  List<Map<String, dynamic>>? _prices;
  String? _error;
  final _qty = <int, int>{};
  int? _printing;
  final _custom = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _custom.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final p = await widget.api.priceStickerPrices();
      if (mounted) setState(() => (_prices = p, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  void _say(String m, {bool error = false}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(backgroundColor: error ? Zinc.error : null, content: Text(m)));

  Future<void> _print(int price, int qty) async {
    setState(() => _printing = price);
    try {
      final (where, r) = await printFromPhone(widget.api, {'price': price, 'qty': qty});
      _say('Printed ${r['printed']} of ${r['total']} ৳$price stickers on $where.');
    } catch (e) {
      _say('$e'.replaceAll('PosApiException: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _printing = null);
    }
  }

  Widget _row(int price, String note, int defaultQty) {
    final q = _qty[price] ?? defaultQty.clamp(1, 200);
    return Container(
      key: ValueKey('price_row_$price'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: Zinc.cardBox(),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('৳ $price', style: TextStyle(color: Zinc.text, fontSize: 20, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular)),
            Text(note, style: TextStyle(color: Zinc.muted, fontSize: 12)),
          ]),
        ),
        IconButton(
          key: ValueKey('price_minus_$price'),
          onPressed: q > 1 ? () => setState(() => _qty[price] = q - 1) : null,
          icon: const Icon(Icons.remove),
        ),
        SizedBox(
          width: 36,
          child: Text('$q', key: ValueKey('price_qty_$price'), textAlign: TextAlign.center,
              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular)),
        ),
        IconButton(
          key: ValueKey('price_plus_$price'),
          onPressed: q < 200 ? () => setState(() => _qty[price] = q + 1) : null,
          icon: const Icon(Icons.add),
        ),
        FilledButton(
          key: ValueKey('price_print_$price'),
          style: FilledButton.styleFrom(backgroundColor: Zinc.accent, foregroundColor: Zinc.onAccent),
          onPressed: _printing == null ? () => _print(price, q) : null,
          child: _printing == price
              ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.onAccent))
              : const Icon(Icons.print),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final typed = int.tryParse(_custom.text.trim()) ?? 0;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(title: const Text('Price stickers')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          Text('One sticker for everything at a price: no sticker per piece. At the till, scanning it lists what is in stock '
              'at that price, and you tap the one the customer took.',
              style: TextStyle(color: Zinc.muted, fontSize: 13)),
          const SizedBox(height: 12),
          if (_error != null) Text(_error!, style: TextStyle(color: Zinc.error)),
          if (_prices == null && _error == null) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
          if (_prices != null && _prices!.isEmpty)
            Text('No product is on price stickers yet. Open a product → Print stickers → "Price sticker only".',
                key: const ValueKey('price_empty'), style: TextStyle(color: Zinc.text)),
          for (final p in _prices ?? const <Map<String, dynamic>>[])
            _row((p['price'] as num).toInt(), '${p['products']} products · ${(p['in_stock'] as num).toInt()} pcs in stock',
                (p['in_stock'] as num).toInt()),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('price_custom'),
            controller: _custom,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Another price', prefixText: '৳ '),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          if (typed > 0) _row(typed, 'Typed price', 1),
        ]),
      ),
    );
  }
}

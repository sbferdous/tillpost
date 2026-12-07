import 'package:flutter/material.dart';

import '../../models/item_model.dart';
import '../../services/catalog_store.dart';
import '../../services/pos_api_service.dart';
import '../../services/stock_outbox.dart';
import 'mobile_theme.dart';

/// "More came in": add pieces to a product the shop already has (same code, same barcode, same tags),
/// instead of adding it again as a new product. Lists every size/colour whose name matches [name].
/// Returns the number of pieces added (0 if nothing was saved).
Future<int> openRestock(BuildContext context, PosApiService api, {required String name}) async {
  final added = await showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Zinc.card,
    builder: (_) => RestockSheet(api: api, name: name),
  );
  return added ?? 0;
}

class RestockSheet extends StatefulWidget {
  final PosApiService api;
  final String name;
  const RestockSheet({super.key, required this.api, required this.name});

  @override
  State<RestockSheet> createState() => _RestockSheetState();
}

class _RestockSheetState extends State<RestockSheet> {
  List<ItemModel> _items = [];
  final Map<String, int> _add = {};
  bool _loading = true, _saving = false, _offline = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final want = widget.name.trim().toLowerCase();
    try {
      List<ItemModel> all;
      try {
        final res = await widget.api.getProducts(search: widget.name, pageLength: 60).timeout(const Duration(seconds: 8));
        all = (res['products'] as List).cast<ItemModel>();
      } on PosApiException {
        rethrow;
      } catch (_) {
        // shop out of reach: the phone's own copy lists the sizes/colours
        all = CatalogStore.instance.products.where((p) => p.itemName.toLowerCase().contains(want)).toList();
        _offline = true;
      }
      // The same product, any size/colour: "Cotton Kurti", "Cotton Kurti - Red - M"; not "Cotton Kurti Long".
      final mine = all.where((p) {
        final n = p.itemName.trim().toLowerCase();
        return n == want || n.startsWith('$want - ');
      }).toList();
      if (mounted) setState(() => (_items = mine.isEmpty ? all : mine, _loading = false));
    } catch (e) {
      if (mounted) setState(() => (_error = '$e'.replaceAll('PosApiException: ', ''), _loading = false));
    }
  }

  int get _total => _add.values.fold(0, (s, n) => s + n);

  Future<void> _save() async {
    setState(() => (_saving = true, _error = null));
    try {
      final sent = await StockOutbox.instance.send(
        widget.api,
        purpose: 'Material Receipt',
        remarks: 'More pieces came in (added from phone)',
        lines: [
          for (final p in _items)
            if ((_add[p.itemCode] ?? 0) > 0)
              {'item_code': p.itemCode, 'qty': _add[p.itemCode], if (p.buyingPrice > 0) 'basic_rate': p.buyingPrice},
        ],
      );
      if (!mounted) return;
      if (!sent) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved on this phone: it goes to the shop when the connection is back.')));
      }
      Navigator.pop(context, _total);
    } catch (e) {
      if (mounted) setState(() => (_error = '$e'.replaceAll('PosApiException: ', ''), _saving = false));
    }
  }

  Widget _row(ItemModel p) {
    final n = _add[p.itemCode] ?? 0;
    // Reads the count at tap time: quick taps between two frames must all count.
    void bump(int by) => setState(() => _add[p.itemCode] = ((_add[p.itemCode] ?? 0) + by).clamp(0, 999));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.variant.isNotEmpty ? p.variant : p.itemName, style: TextStyle(color: Zinc.text)),
            Text('${p.itemGroup} · now ${p.stockAvailable.toStringAsFixed(0)} in stock',
                style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular)),
          ]),
        ),
        IconButton(key: ValueKey('rs_minus_${p.itemCode}'), onPressed: n > 0 ? () => bump(-1) : null, icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(
          width: 36,
          child: Text('+$n', textAlign: TextAlign.center,
              style: TextStyle(color: n > 0 ? Zinc.text : Zinc.muted, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
        ),
        IconButton(key: ValueKey('rs_plus_${p.itemCode}'), onPressed: () => bump(1), icon: const Icon(Icons.add_circle_outline)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + MediaQuery.of(context).viewInsets.bottom),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('More came in: ${widget.name}', style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold)),
          Text(_offline ? 'Shop out of reach: saved on this phone, sent later.' : 'Same product, same tags. Tap + for each new piece.',
              key: const ValueKey('rs_hint'), style: TextStyle(color: _offline ? Zinc.warn : Zinc.muted, fontSize: 12)),
          const SizedBox(height: 8),
          if (_loading) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
          if (!_loading && _items.isEmpty && _error == null) Text('Not found in the shop.', style: TextStyle(color: Zinc.muted)),
          if (_items.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
              child: ListView(shrinkWrap: true, children: [for (final p in _items) _row(p)]),
            ),
          if (_error != null) Text(_error!, style: TextStyle(color: Zinc.error)),
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('rs_save'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(48)),
            onPressed: _total == 0 || _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Add $_total piece${_total == 1 ? '' : 's'}'),
          ),
        ]),
      ),
    );
  }
}

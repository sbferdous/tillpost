import 'package:flutter/material.dart';

import '../../models/item_model.dart';
import '../../models/product_editor_model.dart';
import '../../models/settings_models.dart';
import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';
import '../../services/sticker_print.dart';
import '../../utils/bd_amount_format.dart';
import 'mobile_theme.dart';
import 'new_fabric.dart';

/// Fix a whole product from the phone (owner, 5 Dec 2026): its type, fabric and design (the name is built from
/// them), the name on its stickers, its supplier, and each colour/size piece (colour, size, prices, on/off). Item
/// codes and stickers stay; stickers already printed with old text are offered for reprint (same numbers).
/// Server: product_titles.save_product_titles + product_editor.save_product_editor (all or nothing each).
Future<bool> openProductEdit(BuildContext context, PosApiService api, ItemModel item) async =>
    await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MobileProductEditPage(api: api, item: item))) == true;

class MobileProductEditPage extends StatefulWidget {
  final PosApiService api;
  final ItemModel item;
  const MobileProductEditPage({super.key, required this.api, required this.item});

  @override
  State<MobileProductEditPage> createState() => _MobileProductEditPageState();
}

class _Piece {
  final EditorVariant v;
  final TextEditingController colour, sell, buy;
  String size;
  bool active;
  _Piece(this.v)
      : colour = TextEditingController(text: v.colour),
        sell = TextEditingController(text: _n(v.sellingPrice)),
        buy = TextEditingController(text: _n(v.buyingPrice)),
        size = v.size,
        active = !v.isDisabled;
  static String _n(double x) => x == 0 ? '' : x.toStringAsFixed(x.truncateToDouble() == x ? 0 : 2);

  Map<String, dynamic>? changes() {
    final m = <String, dynamic>{
      if (colour.text.trim() != v.colour) 'colour': colour.text.trim(),
      if (size != v.size) 'size': size,
      if (parseBdAmount(sell.text) != v.sellingPrice) 'selling_price': parseBdAmount(sell.text),
      if (parseBdAmount(buy.text) != v.buyingPrice) 'buying_price': parseBdAmount(buy.text),
      if (active == v.isDisabled) 'is_disabled': !active,
    };
    return m.isEmpty ? null : {'item_code': v.itemCode, ...m};
  }
}

class _MobileProductEditPageState extends State<MobileProductEditPage> {
  EditorData? _d;
  List<CategoryModel> _cats = [];
  List<Map<String, dynamic>> _suppliers = [];
  List<_Piece> _pieces = [];
  late String _type = widget.item.itemGroup, _fabric = widget.item.fabric;
  late String _supplier = widget.item.supplierName;
  late final _design = TextEditingController(text: widget.item.design);
  final _short = TextEditingController(), _allSell = TextEditingController(), _allBuy = TextEditingController();
  String? _error, _done;
  List<String> _reprint = [];
  bool _saving = false;

  String get _family => widget.item.variantOf.isNotEmpty ? widget.item.variantOf : widget.item.itemCode;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_design, _short, _allSell, _allBuy]) {
      c.dispose();
    }
    for (final p in _pieces) {
      for (final c in [p.colour, p.sell, p.buy]) {
        c.dispose();
      }
    }
    super.dispose();
  }

  static String _clean(Object e) => '$e'.replaceAll('PosApiException: ', '');

  Future<void> _load() async {
    try {
      final r = await Future.wait([widget.api.productEditor(widget.item.itemCode), widget.api.getCategoriesDetail(), widget.api.getSupplierChoices()]);
      final d = r[0] as EditorData;
      setState(() {
        _d = d;
        _cats = r[1] as List<CategoryModel>;
        _suppliers = r[2] as List<Map<String, dynamic>>;
        _pieces = [for (final v in d.variants) _Piece(v)];
        _short.text = d.family.short;
        _error = null;
      });
    } catch (e) {
      setState(() => _error = _clean(e));
    }
  }

  /// Where products can go: any category or type (a product may stay in a category without picking a type).
  List<String> get _leaves => [for (final c in _cats) c.name]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

  String get _title => [_fabric, _type].where((x) => x.isNotEmpty).join(' ');

  Future<void> _save() async {
    final d = _d;
    if (d == null) return;
    setState(() => (_saving = true, _error = null, _done = null, _reprint = []));
    final notes = <String>[];
    try {
      final design = _design.text.trim();
      if (_type != widget.item.itemGroup || _fabric != widget.item.fabric || design != widget.item.design) {
        await widget.api.saveProductTitles([{'item_code': _family, 'fabric': _fabric, 'design': design, 'category': _type}]);
        notes.add('name');
      }
      final rows = [for (final p in _pieces) ?p.changes()];
      final short = _short.text.trim();
      if (rows.isNotEmpty || short != d.family.short) {
        final r = await widget.api.saveProductEditor(widget.item.itemCode, family: {if (short != d.family.short) 'short': short}, variants: rows);
        _reprint = r.reprintPieces;
        notes.add(r.message);
      }
      if (_supplier.isNotEmpty && _supplier != widget.item.supplierName) {
        await widget.api.setItemsSupplier([_family, for (final p in _pieces) p.v.itemCode], _supplier);
        notes.add('supplier');
      }
      try {
        await widget.api.refreshCatalog();
      } catch (_) {}
      await _load();
      setState(() => _done = notes.isEmpty ? 'Nothing changed.' : 'Saved (${notes.join(', ')}).');
    } catch (e) {
      setState(() => _error = _clean(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _reprintOld() async {
    try {
      final (where, r) = await printFromPhone(widget.api, {'piece_nos': _reprint});
      setState(() => (_done = 'Printed ${r['printed'] ?? _reprint.length} stickers on $where: swap them on the pieces.', _reprint = []));
    } catch (e) {
      setState(() => _error = _clean(e));
    }
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 6),
        child: Text(t, style: TextStyle(color: Zinc.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
      );

  Widget _piece(_Piece p, List<String> sizes) => Container(
        key: ValueKey('ed_piece_${p.v.itemCode}'),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(10),
        decoration: Zinc.cardBox(),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: p.colour,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Colour', isDense: true),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: sizes.contains(p.size) ? p.size : null,
                isDense: true,
                decoration: InputDecoration(labelText: 'Size', isDense: true, hintText: p.size),
                items: [for (final s in sizes) DropdownMenuItem(value: s, child: Text(s))],
                onChanged: (s) => setState(() => p.size = s ?? p.size),
              ),
            ),
          ]),
          Row(children: [
            Expanded(child: TextField(controller: p.buy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Buying', prefixText: '৳ ', isDense: true))),
            const SizedBox(width: 10),
            Expanded(child: TextField(controller: p.sell, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Selling', prefixText: '৳ ', isDense: true))),
          ]),
          Row(children: [
            Text('${p.v.stock.toStringAsFixed(0)} in stock · ${p.v.stickered} stickers', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            const Spacer(),
            Text('On sale', style: TextStyle(color: Zinc.text, fontSize: 13)),
            Switch(value: p.active, activeThumbColor: Zinc.accent, onChanged: (v) => setState(() => p.active = v)),
          ]),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final sizes = {...?d?.sizesAllowed, for (final p in _pieces) if (p.v.size.isNotEmpty) p.v.size}.toList();
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text('Edit product')),
      body: d == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!, style: TextStyle(color: Zinc.error)))
          : ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 110), children: [
              Text.rich(
                key: const ValueKey('ed_title'),
                TextSpan(text: _title.isEmpty ? widget.item.itemName : _title, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w800, fontSize: 20), children: [
                  if (_design.text.trim().isNotEmpty) TextSpan(text: '\n${_design.text.trim()}', style: TextStyle(fontWeight: FontWeight.w500, fontSize: 15)),
                ]),
              ),
              _label('Type'),
              DropdownButtonFormField<String>(
                key: const ValueKey('ed_type'),
                initialValue: _leaves.contains(_type) ? _type : null,
                isExpanded: true,
                decoration: const InputDecoration(isDense: true),
                items: [for (final t in _leaves) DropdownMenuItem(value: t, child: Text(t))],
                onChanged: (t) => setState(() => _type = t ?? _type),
              ),
              _label('Fabric'),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final f in AppConfig.instance.fabrics)
                  ChoiceChip(key: ValueKey('ed_fabric_$f'), label: Text(f), selected: _fabric == f, onSelected: (_) => setState(() => _fabric = f)),
                ActionChip(
                  key: const ValueKey('ed_fabric_new'),
                  avatar: const Icon(Icons.add, size: 18),
                  label: const Text('New fabric'),
                  onPressed: () async {
                    final f = await addNewFabric(context, widget.api);
                    if (f != null && mounted) setState(() => _fabric = f);
                  },
                ),
              ]),
              _label('Design (optional)'),
              TextField(key: const ValueKey('ed_design'), controller: _design, textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(isDense: true), onChanged: (_) => setState(() {})),
              _label('Name on the stickers'),
              TextField(
                key: const ValueKey('ed_short'),
                controller: _short,
                decoration: InputDecoration(isDense: true, hintText: d.family.shortGuess.isEmpty ? _title : d.family.shortGuess,
                    helperText: 'Empty = the product name above'),
              ),
              _label('Supplier'),
              DropdownButtonFormField<String>(
                key: const ValueKey('ed_supplier'),
                initialValue: _suppliers.any((s) => s['name'] == _supplier) ? _supplier : null,
                isExpanded: true,
                decoration: InputDecoration(isDense: true, hintText: _supplier.isEmpty ? 'Pick the supplier' : _supplier),
                items: [for (final s in _suppliers) DropdownMenuItem(value: '${s['name']}', child: Text('${s['name']}'))],
                onChanged: (s) => setState(() => _supplier = s ?? _supplier),
              ),
              _label('Colours & sizes · ${_pieces.length}'),
              if (_pieces.length > 1)
                Row(children: [
                  Expanded(child: TextField(controller: _allBuy, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Buying, all', isDense: true))),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(controller: _allSell, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Selling, all', isDense: true))),
                  TextButton(
                    key: const ValueKey('ed_apply_all'),
                    onPressed: () => setState(() {
                      for (final p in _pieces) {
                        if (_allBuy.text.trim().isNotEmpty) p.buy.text = _allBuy.text.trim();
                        if (_allSell.text.trim().isNotEmpty) p.sell.text = _allSell.text.trim();
                      }
                    }),
                    child: const Text('Apply'),
                  ),
                ]),
              const SizedBox(height: 8),
              for (final p in _pieces) _piece(p, sizes),
              if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, key: const ValueKey('ed_error'), style: TextStyle(color: Zinc.error))),
              if (_done != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_done!, key: const ValueKey('ed_done'), style: TextStyle(color: Zinc.ok))),
              if (_reprint.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: OutlinedButton.icon(
                    key: const ValueKey('ed_reprint'),
                    onPressed: _reprintOld,
                    icon: const Icon(Icons.print),
                    label: Text('Reprint ${_reprint.length} stickers that show the old text'),
                  ),
                ),
            ]),
      bottomNavigationBar: d == null
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  key: const ValueKey('ed_save'),
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent, padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save changes'),
                ),
              ),
            ),
    );
  }
}

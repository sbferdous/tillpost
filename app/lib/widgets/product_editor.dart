import 'package:flutter/material.dart';

import '../models/product_editor_model.dart';
import '../services/pos_api_service.dart';
import '../services/sticker_print.dart';
import '../services/thermal_printer.dart';

/// Fix a product in one place: the whole product (name, category, sticker name, brand, VAT, description) and every
/// size/colour/quality piece (its attributes, prices, barcode, active). Edit the cells; changed ones turn amber; "Set for
/// ticked" fixes many pieces at once (a whole product saved as Standard that is Luxury: tick all, quality Luxury, Apply).
///
/// Item codes never change. A fix that would make two pieces the same, or use a wrong size, is refused with the
/// reason and nothing is saved. Stickers already printed with the old text are offered for reprint (same numbers).
/// Returns true when something was saved.
Future<bool?> showProductEditor(BuildContext context, PosApiService api, String itemCode, {List<String> itemGroups = const []}) =>
    showDialog<bool>(context: context, barrierDismissible: false, builder: (_) => _ProductEditor(api: api, itemCode: itemCode, itemGroups: itemGroups));

class _Row {
  final EditorVariant v;
  final TextEditingController colour, size, quality, sell, buy, barcode;
  bool active, ticked = false;
  _Row(this.v)
      : colour = TextEditingController(text: v.colour),
        size = TextEditingController(text: v.size),
        quality = TextEditingController(text: v.quality),
        sell = TextEditingController(text: v.sellingPrice == 0 ? '' : v.sellingPrice.toStringAsFixed(v.sellingPrice.truncateToDouble() == v.sellingPrice ? 0 : 2)),
        buy = TextEditingController(text: v.buyingPrice == 0 ? '' : v.buyingPrice.toStringAsFixed(v.buyingPrice.truncateToDouble() == v.buyingPrice ? 0 : 2)),
        barcode = TextEditingController(text: v.barcode),
        active = !v.isDisabled;

  void dispose() {
    for (final c in [colour, size, quality, sell, buy, barcode]) {
      c.dispose();
    }
  }

  static double _n(String s) => double.tryParse(s.trim()) ?? 0;

  /// Only what differs from what was loaded (null = nothing to send for this piece).
  Map<String, dynamic>? changes(bool withAttributes) {
    final m = <String, dynamic>{};
    if (withAttributes) {
      if (colour.text.trim() != v.colour) m['colour'] = colour.text.trim();
      if (size.text.trim() != v.size) m['size'] = size.text.trim();
      if (quality.text.trim() != v.quality) m['quality'] = quality.text.trim();
    }
    if (_n(sell.text) != v.sellingPrice) m['selling_price'] = _n(sell.text);
    if (_n(buy.text) != v.buyingPrice) m['buying_price'] = _n(buy.text);
    if (barcode.text.trim().isNotEmpty && barcode.text.trim() != v.barcode) m['barcode'] = barcode.text.trim();
    if (active == v.isDisabled) m['is_disabled'] = !active;
    if (m.isEmpty) return null;
    m['item_code'] = v.itemCode;
    return m;
  }
}

class _ProductEditor extends StatefulWidget {
  final PosApiService api;
  final String itemCode;
  final List<String> itemGroups;
  const _ProductEditor({required this.api, required this.itemCode, required this.itemGroups});

  @override
  State<_ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<_ProductEditor> {
  static const _muted = Color(0xFFA1A1AA), _line = Color(0xFF27272A), _accent = Color(0xFFE11D48), _amber = Color(0xFFFBBF24);
  static const _vats = [0.0, 5.0, 7.5, 10.0, 15.0];

  EditorData? _data;
  String? _error;
  bool _busy = false;
  final _name = TextEditingController(), _brand = TextEditingController(), _desc = TextEditingController(), _short = TextEditingController();
  String _group = '';
  double _vat = 0;
  List<_Row> _rows = [];
  final _bulk = {for (final k in ['colour', 'size', 'quality', 'sell', 'buy']) k: TextEditingController()};

  bool get _isFamily => _data?.isFamily ?? false;

  @override
  void initState() {
    super.initState();
    widget.api.productEditor(widget.itemCode).then((d) {
      if (!mounted) return;
      setState(() {
        _data = d;
        _name.text = d.family.itemName;
        _brand.text = d.family.brand;
        _desc.text = d.family.description;
        _short.text = d.family.short.isNotEmpty ? d.family.short : d.family.shortGuess;
        _group = d.family.itemGroup;
        _vat = d.family.vatRate;
        _rows = [for (final v in d.variants) _Row(v)];
      });
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    });
  }

  @override
  void dispose() {
    for (final c in [_name, _brand, _desc, _short, ..._bulk.values]) {
      c.dispose();
    }
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  // ------------------------------------------------------------------ what changed

  Map<String, dynamic> _familyChanges() {
    final f = _data!.family, m = <String, dynamic>{};
    if (_name.text.trim() != f.itemName) m['item_name'] = _name.text.trim();
    if (_group != f.itemGroup) m['item_group'] = _group;
    if (_brand.text.trim() != f.brand) m['brand'] = _brand.text.trim();
    if (_desc.text.trim() != f.description) m['description'] = _desc.text.trim();
    if (_vat != f.vatRate) m['vat_rate'] = _vat;
    final shownShort = f.short.isNotEmpty ? f.short : f.shortGuess;
    if (_short.text.trim() != shownShort) m['short'] = _short.text.trim();
    return m;
  }

  List<Map<String, dynamic>> _variantChanges() => [for (final r in _rows) ?r.changes(_isFamily)];

  int get _changeCount => _data == null ? 0 : _familyChanges().length + _variantChanges().fold(0, (s, m) => s + m.length - 1);

  bool _cellChanged(_Row r, String field) {
    final m = r.changes(_isFamily);
    return m != null && m.containsKey(field);
  }

  // ------------------------------------------------------------------ bulk

  int get _tickedCount => _rows.where((r) => r.ticked).length;

  void _applyBulk() {
    setState(() {
      for (final r in _rows.where((r) => r.ticked)) {
        if (_bulk['colour']!.text.trim().isNotEmpty) r.colour.text = _bulk['colour']!.text.trim();
        if (_bulk['size']!.text.trim().isNotEmpty) r.size.text = _bulk['size']!.text.trim();
        if (_bulk['quality']!.text.trim().isNotEmpty) r.quality.text = _bulk['quality']!.text.trim();
        if (_bulk['sell']!.text.trim().isNotEmpty) r.sell.text = _bulk['sell']!.text.trim();
        if (_bulk['buy']!.text.trim().isNotEmpty) r.buy.text = _bulk['buy']!.text.trim();
      }
    });
  }

  // ------------------------------------------------------------------ save

  Future<void> _save() async {
    setState(() => (_busy = true, _error = null));
    try {
      final res = await widget.api.saveProductEditor(widget.itemCode, family: _familyChanges(), variants: _variantChanges());
      if (!mounted) return;
      if (res.reprintPieces.isNotEmpty && ThermalPrinter.supported) {
        await showDialog<void>(context: context, builder: (_) => _ReprintPrompt(api: widget.api, pieceNos: res.reprintPieces));
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  // ------------------------------------------------------------------ pieces of UI

  InputDecoration _dec(String label, {bool changed = false}) => InputDecoration(
        isDense: true,
        labelText: label,
        labelStyle: TextStyle(color: changed ? _amber : _muted, fontSize: 12),
        enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: changed ? _amber : _line)),
      );

  Widget _famField(String key, TextEditingController c, String label, String original, {double width = 250, int lines = 1}) => SizedBox(
        width: width,
        child: TextField(
          key: ValueKey(key),
          controller: c,
          maxLines: lines,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: _dec(label, changed: c.text.trim() != original),
          onChanged: (_) => setState(() {}),
        ),
      );

  /// A typed cell with a menu of the values the shop already has.
  Widget _combo(String key, TextEditingController c, List<String> options, double width, {bool changed = false, String? hint}) => SizedBox(
        width: width,
        child: TextField(
          key: ValueKey(key),
          controller: c,
          style: TextStyle(color: changed ? _amber : Colors.white, fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: changed ? _amber : _line)),
            suffixIconConstraints: const BoxConstraints(maxHeight: 24, maxWidth: 26),
            suffixIcon: options.isEmpty
                ? null
                : PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    icon: const Icon(Icons.arrow_drop_down, size: 18, color: _muted),
                    onSelected: (v) => setState(() => c.text = v),
                    itemBuilder: (_) => [for (final o in options) PopupMenuItem(value: o, child: Text(o))],
                  ),
          ),
          onChanged: (_) => setState(() {}),
        ),
      );

  Widget _num(String key, TextEditingController c, double width, bool changed) => SizedBox(
        width: width,
        child: TextField(
          key: ValueKey(key),
          controller: c,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.right,
          style: TextStyle(color: changed ? _amber : Colors.white, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()]),
          decoration: InputDecoration(isDense: true, enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: changed ? _amber : _line))),
          onChanged: (_) => setState(() {}),
        ),
      );

  Widget _head(String t, double w, {TextAlign align = TextAlign.left}) => SizedBox(width: w, child: Text(t, textAlign: align, style: const TextStyle(color: _muted, fontSize: 11, fontWeight: FontWeight.w600)));

  List<double> get _cols => _isFamily ? [40, 150, 130, 130, 76, 76, 130, 54, 52, 64] : [40, 0, 0, 0, 76, 76, 130, 54, 52, 64];

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final opts = d?.options ?? const <String, List<String>>{};
    final cols = _cols;
    final groups = {...widget.itemGroups, if (_group.isNotEmpty) _group}.toList();
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1060, maxHeight: 780),
        child: d == null
            ? SizedBox(height: 220, child: Center(child: _error == null ? const CircularProgressIndicator(color: _accent) : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.red)))))
            : Padding(
                padding: const EdgeInsets.all(20),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.build_circle_outlined, color: _accent),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Fix product', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
                    Text('${d.variants.length} piece${d.variants.length == 1 ? '' : 's'} · codes never change', style: const TextStyle(color: _muted, fontSize: 12)),
                  ]),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Wrap(spacing: 16, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.end, children: [
                          _famField('fix_name', _name, 'Product name', d.family.itemName, width: 360),
                          SizedBox(
                            width: 200,
                            child: DropdownButtonFormField<String>(
                              key: const ValueKey('fix_group'),
                              initialValue: groups.contains(_group) ? _group : null,
                              isExpanded: true,
                              dropdownColor: const Color(0xFF1F1F23),
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              decoration: _dec('Category', changed: _group != d.family.itemGroup),
                              items: [for (final g in groups) DropdownMenuItem(value: g, child: Text(g))],
                              onChanged: (g) => setState(() => _group = g ?? _group),
                            ),
                          ),
                          _famField('fix_short', _short, 'Name on the sticker', d.family.short.isNotEmpty ? d.family.short : d.family.shortGuess, width: 220),
                          _famField('fix_brand', _brand, 'Brand', d.family.brand, width: 160),
                          SizedBox(
                            width: 110,
                            child: DropdownButtonFormField<double>(
                              key: const ValueKey('fix_vat'),
                              initialValue: _vats.contains(_vat) ? _vat : null,
                              dropdownColor: const Color(0xFF1F1F23),
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              decoration: _dec('VAT %', changed: _vat != d.family.vatRate),
                              items: [for (final v in _vats) DropdownMenuItem(value: v, child: Text(v == 0 ? 'none' : '${v.toStringAsFixed(v == v.truncateToDouble() ? 0 : 1)}%'))],
                              onChanged: (v) => setState(() => _vat = v ?? _vat),
                            ),
                          ),
                          _famField('fix_desc', _desc, 'Description', d.family.description, width: 520, lines: 2),
                        ]),
                        const Divider(height: 28, color: _line),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(8), border: Border.all(color: _line)),
                          child: Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.end, children: [
                            Text('Set for ticked ($_tickedCount):', key: const ValueKey('fix_ticked'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12)),
                            if (_isFamily) ...[
                              _combo('bulk_colour', _bulk['colour']!, opts['Colour'] ?? const [], 130, hint: 'Colour'),
                              _combo('bulk_size', _bulk['size']!, d.sizesAllowed.isNotEmpty ? d.sizesAllowed : opts['Size'] ?? const [], 110, hint: 'Size'),
                              _combo('bulk_quality', _bulk['quality']!, opts['Quality'] ?? const [], 120, hint: 'Quality'),
                            ],
                            _num('bulk_sell', _bulk['sell']!, 80, false),
                            const Text('sell', style: TextStyle(color: _muted, fontSize: 11)),
                            _num('bulk_buy', _bulk['buy']!, 80, false),
                            const Text('buy', style: TextStyle(color: _muted, fontSize: 11)),
                            FilledButton(key: const ValueKey('btn_apply_bulk'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: _tickedCount == 0 ? null : _applyBulk, child: const Text('Apply')),
                            TextButton(
                              key: const ValueKey('btn_tick_all'),
                              onPressed: () => setState(() {
                                final all = _rows.every((r) => r.ticked);
                                for (final r in _rows) {
                                  r.ticked = !all;
                                }
                              }),
                              child: Text(_rows.every((r) => r.ticked) ? 'Untick all' : 'Tick all'),
                            ),
                          ]),
                        ),
                        const SizedBox(height: 10),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              _head('', cols[0]),
                              if (_isFamily) ...[_head('Colour', cols[1]), _head('Size', cols[2]), _head('Quality', cols[3])],
                              _head('Sell ৳', cols[4], align: TextAlign.right),
                              _head('Buy ৳', cols[5], align: TextAlign.right),
                              const SizedBox(width: 10),
                              _head('Barcode', cols[6]),
                              _head('Active', cols[7]),
                              _head('Stock', cols[8], align: TextAlign.right),
                              _head('Sticks', cols[9], align: TextAlign.right),
                            ]),
                            for (final r in _rows)
                              Padding(
                                key: ValueKey('fixrow_${r.v.itemCode}'),
                                padding: const EdgeInsets.symmetric(vertical: 3),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                  SizedBox(width: cols[0], child: Checkbox(key: ValueKey('tick_${r.v.itemCode}'), value: r.ticked, activeColor: _accent, onChanged: (v) => setState(() => r.ticked = v ?? false))),
                                  if (_isFamily) ...[
                                    _combo('colour_${r.v.itemCode}', r.colour, opts['Colour'] ?? const [], cols[1] - 8, changed: _cellChanged(r, 'colour')),
                                    const SizedBox(width: 8),
                                    _combo('size_${r.v.itemCode}', r.size, d.sizesAllowed.isNotEmpty ? d.sizesAllowed : opts['Size'] ?? const [], cols[2] - 8, changed: _cellChanged(r, 'size')),
                                    const SizedBox(width: 8),
                                    _combo('quality_${r.v.itemCode}', r.quality, opts['Quality'] ?? const [], cols[3] - 8, changed: _cellChanged(r, 'quality')),
                                    const SizedBox(width: 8),
                                  ],
                                  _num('sell_${r.v.itemCode}', r.sell, cols[4] - 4, _cellChanged(r, 'selling_price')),
                                  const SizedBox(width: 4),
                                  _num('buy_${r.v.itemCode}', r.buy, cols[5] - 4, _cellChanged(r, 'buying_price')),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: cols[6],
                                    child: TextField(
                                      key: ValueKey('barcode_${r.v.itemCode}'),
                                      controller: r.barcode,
                                      style: TextStyle(color: _cellChanged(r, 'barcode') ? _amber : Colors.white, fontSize: 12),
                                      decoration: InputDecoration(isDense: true, hintText: 'none', enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: _cellChanged(r, 'barcode') ? _amber : _line))),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  SizedBox(width: cols[7], child: Switch(key: ValueKey('active_${r.v.itemCode}'), value: r.active, activeThumbColor: _accent, onChanged: (v) => setState(() => r.active = v))),
                                  SizedBox(width: cols[8], child: Text(r.v.stock.toStringAsFixed(0), textAlign: TextAlign.right, style: const TextStyle(color: Colors.white, fontSize: 12))),
                                  SizedBox(width: cols[9], child: Text('${r.v.stickered}', textAlign: TextAlign.right, style: const TextStyle(color: _muted, fontSize: 12))),
                                ]),
                              ),
                          ]),
                        ),
                        if (_rows.any((r) => _cellChanged(r, 'barcode')))
                          const Padding(padding: EdgeInsets.only(top: 6), child: Text('A new barcode replaces the old one: older stickers with the old barcode stop scanning (stickers with a piece number are not affected).', style: TextStyle(color: _amber, fontSize: 11))),
                      ]),
                    ),
                  ),
                  if (_error != null)
                    Container(
                      key: const ValueKey('fix_error'),
                      width: double.infinity,
                      margin: const EdgeInsets.only(top: 10),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(6), border: Border.all(color: Colors.red.withValues(alpha: 0.6))),
                      child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
                    ),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: Text(_changeCount == 0 ? 'No changes yet. Changed cells turn amber.' : '$_changeCount change${_changeCount == 1 ? '' : 's'} to save', key: const ValueKey('fix_summary'), style: TextStyle(color: _changeCount == 0 ? _muted : _amber, fontSize: 12))),
                    TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
                    const SizedBox(width: 8),
                    FilledButton(key: const ValueKey('btn_save_fixes'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: _busy || _changeCount == 0 ? null : _save, child: Text(_busy ? 'Saving…' : 'Save fixes')),
                  ]),
                ]),
              ),
      ),
    );
  }
}

/// After a fix: printed stickers say the old text. Reprint them with their own numbers on the roll in the printer.
class _ReprintPrompt extends StatefulWidget {
  final PosApiService api;
  final List<String> pieceNos;
  const _ReprintPrompt({required this.api, required this.pieceNos});

  @override
  State<_ReprintPrompt> createState() => _ReprintPromptState();
}

class _ReprintPromptState extends State<_ReprintPrompt> {
  List<String> _sizes = const ['38x25', '45x35'];
  late String _size = ThermalPrinter.lastSize.isEmpty ? '38x25' : ThermalPrinter.lastSize;
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.api.stickerSizes().then((s) {
      if (mounted && s.isNotEmpty) setState(() => _sizes = [for (final z in s) z.key]);
    }).catchError((_) {});
  }

  Future<void> _go() async {
    setState(() => (_busy = true, _msg = 'Printing…'));
    try {
      final run = PrintRun(widget.api, await widget.api.reprintJob(pieceNos: widget.pieceNos, size: _size));
      await run.start();
      if (!mounted) return;
      if (run.phase == PrintPhase.done) {
        Navigator.pop(context);
      } else {
        setState(() => (_busy = false, _msg = run.error ?? 'The printer stopped. Try again from Print history.'));
      }
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _msg = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Reprint the stickers?', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${widget.pieceNos.length} sticker${widget.pieceNos.length == 1 ? '' : 's'} already printed for this product carry the old text. They print again with the same numbers.',
            key: const ValueKey('reprint_prompt'), style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 13)),
        const SizedBox(height: 12),
        const Text('Roll in the printer:', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
        Wrap(spacing: 8, children: [
          for (final s in _sizes) ChoiceChip(key: ValueKey('reprint_size_$s'), label: Text(s.replaceAll('x', '×')), selected: _size == s, onSelected: _busy ? null : (_) => setState(() => _size = s)),
        ]),
        if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12))),
      ]),
      actions: [
        TextButton(key: const ValueKey('btn_reprint_later'), onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Later')),
        FilledButton(key: const ValueKey('btn_reprint_now'), style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)), onPressed: _busy ? null : _go, child: const Text('Reprint now')),
      ],
    );
  }
}

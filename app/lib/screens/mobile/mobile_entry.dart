import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../../models/settings_models.dart';
import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';
import '../../services/studio_queue.dart';
import '../../services/sticker_print.dart';
import '../../utils/bd_amount_format.dart';
import 'mobile_categories.dart';
import 'mobile_colour_camera.dart';
import 'mobile_theme.dart';
import 'new_fabric.dart';
import 'product_photos.dart';

const _root = 'All Item Groups';
String _v(dynamic e) => e is Map ? '${e['value'] ?? e['abbr'] ?? ''}' : '$e';

/// Shop re-entry, one product at a time (owner, 5 Dec 2026): category > type, supplier, fabric, design, prices, then
/// how many of each colour x size; Save prints the stickers on this phone's printer. Only the selling price is
/// required (owner: "if we skip anything we have our reason"); a picked chip is un-picked by tapping it again. Type, supplier, fabric and
/// prices stay for the next product, so a shelf of one type goes fast. The name is built, never typed:
/// "{fabric} {type}", design underneath (Settings > Product names). Same type+fabric+design+supplier again adds
/// pieces to that product.
class MobileEntryPage extends StatefulWidget {
  final PosApiService api;
  const MobileEntryPage({super.key, required this.api});

  @override
  State<MobileEntryPage> createState() => _MobileEntryPageState();
}

class _MobileEntryPageState extends State<MobileEntryPage> {
  List<CategoryModel> _cats = [];
  List<Map<String, dynamic>> _suppliers = [];
  List<String> _colours = [];

  /// Colours used on this phone first (newest first), then the shop's list.
  List<String> get _suggested {
    final recent = AppConfig.instance.recentColours;
    final low = {for (final c in recent) c.toLowerCase()};
    return [...recent, ..._colours.where((c) => !low.contains(c.toLowerCase()))];
  }

  Map<String, List<String>> _sizes = {};
  final List<String> _extraSizes = []; // sizes typed for this product: any product can have any size
  String? _top, _type, _supplier, _fabric, _error, _done;
  final _design = TextEditingController(), _buy = TextEditingController(), _sell = TextEditingController(), _newColour = TextEditingController();
  final Map<String, Map<String, int>> _grid = {}; // colour -> size -> pieces (insertion order = the order added)
  final List<File> _photos = [];
  bool _loading = true, _saving = false;
  int _products = 0, _pieces = 0;
  String _entryId = StudioQueue.newShotId(); // a resend after a lost answer never adds the stock twice

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [_design, _buy, _sell, _newColour]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([widget.api.getCategoriesDetail(), widget.api.getSupplierChoices(), widget.api.getProductMeta()]);
      final meta = r[2] as Map<String, dynamic>;
      setState(() {
        _cats = r[0] as List<CategoryModel>;
        _suppliers = r[1] as List<Map<String, dynamic>>;
        _colours = [for (final c in ((meta['attributes'] as Map?)?['Colour'] as List? ?? const [])) _v(c)]..removeWhere((c) => c.isEmpty);
        _sizes = {
          for (final e in ((meta['category_sizes'] as Map?) ?? const {}).entries) '${e.key}': [for (final s in (e.value as List? ?? const [])) _v(s)],
        };
        if (_top != null && !_cats.any((c) => c.name == _top)) {
          _top = null;
          _type = null;
        }
        _loading = false;
      });
    } catch (e) {
      setState(() => (_error = _clean(e), _loading = false));
    }
  }

  static String _clean(Object e) => '$e'.replaceAll('PosApiException: ', '').replaceAll('Exception: ', '');

  List<CategoryModel> _kids(String parent) => [
    for (final c in _cats)
      if (c.parent == parent) c,
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// Sizes of the type: its own list, else its category's (the server answers the same way).
  List<String> get _typeSizes {
    final byName = {for (final c in _cats) c.name: c};
    for (String? g = _type ?? _top; g != null && g != _root; g = byName[g]?.parent) {
      final s = _sizes[g];
      if (s != null && s.isNotEmpty) return s;
    }
    return const ['Free Size'];
  }

  String get _title => [_fabric ?? '', _type ?? _top ?? ''].where((x) => x.isNotEmpty).join(' ');
  int get _counted => _grid.values.fold(0, (a, m) => a + m.values.fold(0, (b, n) => b + n));

  void _pickTop(String top) => setState(() {
    _top = _top == top ? null : top;
    _type = null; // no type picked: the product goes into the category itself
    _grid.clear();
    _extraSizes.clear();
  });

  /// Size rows: the type's sizes, plus "No size" ('') unless the only size is Free Size.
  List<String> get _sizeRows {
    final s = _typeSizes;
    final low = {for (final x in s) x.toLowerCase()};
    final all = [
      ...s,
      for (final x in _extraSizes)
        if (low.add(x.toLowerCase())) x,
    ];
    return [...all, if (!(all.length == 1 && all.first == 'Free Size')) ''];
  }

  Future<void> _newSize() async {
    final c = TextEditingController();
    final known = {for (final l in _sizes.values) ...l}.where((x) => x != 'Free Size' && !_sizeRows.contains(x)).toList();
    final n = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Add size'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('en_new_size_text'),
              controller: c,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'e.g. XL, 32, 6 yr, 2.5'),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
            if (known.isNotEmpty) ...[
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [for (final k in known) ActionChip(label: Text(k), onPressed: () => Navigator.pop(ctx, k))],
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('en_new_size_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Add')),
        ],
      ),
    );
    final name = (n ?? '').trim().split(RegExp(r'\s+')).join(' ');
    if (name.isNotEmpty) setState(() => _extraSizes.add(name));
  }

  static String _colourLabel(String c) => c.isEmpty ? 'No colour' : c;
  static String _sizeLabel(String s) => s.isEmpty ? 'No size' : s;

  Future<void> _newSupplier() async {
    final c = TextEditingController();
    final n = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New supplier'),
        content: TextField(
          key: const ValueKey('en_new_supplier_text'),
          controller: c,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Shop / supplier name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('en_new_supplier_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Use')),
        ],
      ),
    );
    final name = n?.trim() ?? '';
    if (name.isEmpty) return;
    setState(() {
      _suppliers = [
        {'name': name, 'label': name},
        ..._suppliers.where((s) => s['name'] != name),
      ];
      _supplier = name;
    });
  }

  /// '' = the pieces have no colour to name.
  void _addColour(String c) {
    final name = c.trim();
    setState(() {
      _grid.putIfAbsent(name.isEmpty ? '' : name[0].toUpperCase() + name.substring(1), () => {});
      _newColour.clear();
    });
  }

  Future<void> _colourByCamera() async {
    final c = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const MobileColourCamera()));
    if (c != null) _addColour(c);
  }

  Future<void> _shoot() async {
    try {
      final files = await shootWithPhoneCamera();
      if (files.isNotEmpty) setState(() => _photos.addAll(files));
    } catch (e) {
      setState(() => _error = 'Camera: ${_clean(e)}');
    }
  }

  String? _missing() => parseBdAmount(_sell.text) <= 0 ? 'Type the selling price.' : null;

  Future<void> _save() async {
    final miss = _missing();
    if (miss != null) return setState(() => (_error = miss, _done = null));
    setState(() => (_saving = true, _error = null, _done = null));
    final Map<String, dynamic> r;
    try {
      r = await widget.api.addProduct({
        'entry_id': _entryId,
        'item_group': _type ?? _top ?? '',
        'fabric': _fabric ?? '',
        'design': _design.text.trim(),
        'supplier': _supplier ?? '',
        'buying_price': parseBdAmount(_buy.text),
        'selling_price': parseBdAmount(_sell.text),
        'pieces': [
          for (final c in _grid.entries)
            for (final s in c.value.entries)
              if (s.value > 0) {'colour': c.key, 'size': s.key, 'qty': s.value},
        ],
      });
    } catch (e) {
      return setState(() => (_saving = false, _error = _clean(e)));
    }
    // Saved: the rest (photos, stickers) must not lose it, so the form is cleared before they run.
    final family = '${r['item_code']}', title = '${r['title']}', counted = _counted, photos = List.of(_photos);
    AppConfig.instance.useColours(_grid.keys.toList().reversed); // last added first: it stays in the suggestions
    setState(() {
      _products++;
      _pieces += counted;
      _entryId = StudioQueue.newShotId();
      _grid.clear();
      _photos.clear();
      _design.clear();
    });
    if (photos.isNotEmpty) await queueProductPhotos(widget.api, photos, family: family, name: title);
    unawaited(widget.api.refreshCatalog().catchError((_) {})); // the Products list shows it right away
    var printed = '';
    if ((r['labels'] as List? ?? const []).isNotEmpty) {
      try {
        final (where, p) = await printFromPhone(widget.api, {'labels': r['labels']});
        printed = ' Printed ${p['printed'] ?? ''} stickers on $where.';
      } catch (e) {
        printed = ' Stickers NOT printed (${_clean(e)}): print them from the product page.';
      }
    }
    if (mounted) {
      setState(() {
        _saving = false;
        _done = '${r['message']}$printed${photos.isEmpty ? '' : ' ${photos.length} photos sending.'}';
      });
    }
  }

  Widget _label(String t, {bool need = false}) => Padding(
    padding: const EdgeInsets.only(top: 14, bottom: 6),
    child: Text.rich(
      TextSpan(
        text: t,
        children: [
          if (need)
            TextSpan(
              text: ' *',
              style: TextStyle(color: Zinc.accent),
            ),
        ],
      ),
      style: TextStyle(color: Zinc.muted, fontSize: 12.5, fontWeight: FontWeight.w600),
    ),
  );

  Widget _chip(String label, bool on, VoidCallback tap, {Key? key}) =>
      ChoiceChip(key: key ?? ValueKey('en_$label'), label: Text(label), selected: on, onSelected: (_) => tap());

  Widget _sizeRow(String colour) {
    final counts = _grid[colour]!;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
      decoration: BoxDecoration(color: Zinc.canvas, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _colourLabel(colour),
                  style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '${counts.values.fold(0, (a, b) => a + b)} pcs',
                style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular),
              ),
              IconButton(
                key: ValueKey('en_drop_$colour'),
                tooltip: 'Remove ${_colourLabel(colour)}',
                visualDensity: VisualDensity.compact,
                icon: Icon(Icons.close, size: 18, color: Zinc.muted),
                onPressed: () => setState(() => _grid.remove(colour)),
              ),
            ],
          ),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final s in _sizeRows)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: (counts[s] ?? 0) > 0 ? Zinc.accent.withValues(alpha: .12) : Zinc.card,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Zinc.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      InkWell(
                        key: ValueKey('en_minus_${colour}_$s'),
                        onTap: (counts[s] ?? 0) > 0 ? () => setState(() => counts[s] = counts[s]! - 1) : null,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.remove, size: 18, color: Zinc.muted),
                        ),
                      ),
                      Text(
                        '${_sizeLabel(s)}  ${counts[s] ?? 0}',
                        style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
                      ),
                      InkWell(
                        key: ValueKey('en_plus_${colour}_$s'),
                        onTap: () => setState(() => counts[s] = (counts[s] ?? 0) + 1),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(Icons.add, size: 18, color: Zinc.accent),
                        ),
                      ),
                    ],
                  ),
                ),
              ActionChip(
                key: ValueKey('en_add_size_$colour'),
                avatar: const Icon(Icons.add, size: 16),
                label: const Text('Size'),
                onPressed: _newSize,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fabrics = AppConfig.instance.fabrics;
    final types = _top == null ? const <CategoryModel>[] : _kids(_top!);
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        backgroundColor: Zinc.card,
        foregroundColor: Zinc.text,
        title: const Text('Enter products'),
        actions: [
          IconButton(
            key: const ValueKey('en_categories'),
            tooltip: 'Categories',
            icon: const Icon(Icons.account_tree_outlined),
            onPressed: () async {
              await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MobileCategoriesPage(api: widget.api)));
              await _load();
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
              children: [
                if (_products > 0)
                  Container(
                    key: const ValueKey('en_progress'),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Zinc.ok.withValues(alpha: .12), borderRadius: BorderRadius.circular(12)),
                    child: Text(
                      'This visit: $_products products · $_pieces pieces',
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
                    ),
                  ),
                _label('Category'),
                Wrap(spacing: 6, runSpacing: 6, children: [for (final c in _kids(_root)) _chip(c.name, _top == c.name, () => _pickTop(c.name))]),
                if (types.isNotEmpty) ...[
                  _label('Type of $_top'),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final t in types)
                        _chip(
                          t.name,
                          _type == t.name,
                          () => setState(() {
                            _type = _type == t.name ? null : t.name;
                            _grid.clear();
                          }),
                        ),
                    ],
                  ),
                ],
                _label('Supplier'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final s in _suppliers)
                      _chip('${s['name']}', _supplier == s['name'], () => setState(() => _supplier = _supplier == s['name'] ? null : '${s['name']}')),
                    ActionChip(
                      key: const ValueKey('en_supplier_new'),
                      avatar: const Icon(Icons.add, size: 16),
                      label: const Text('New supplier'),
                      onPressed: _newSupplier,
                    ),
                  ],
                ),
                _label('Fabric'),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final f in fabrics)
                      _chip(f, _fabric == f, () => setState(() => _fabric = _fabric == f ? null : f), key: ValueKey('en_fabric_$f')),
                    ActionChip(
                      key: const ValueKey('en_fabric_new'),
                      avatar: const Icon(Icons.add, size: 18),
                      label: const Text('New fabric'),
                      onPressed: () async {
                        final f = await addNewFabric(context, widget.api);
                        if (f != null && mounted) setState(() => _fabric = f);
                      },
                    ),
                  ],
                ),
                _label('Design (optional)'),
                TextField(
                  key: const ValueKey('en_design'),
                  controller: _design,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'e.g. Stone Wash', isDense: true),
                  onChanged: (_) => setState(() {}),
                ),
                if (_title.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text.rich(
                      key: const ValueKey('en_title'),
                      TextSpan(
                        text: 'Name: ',
                        style: TextStyle(color: Zinc.muted),
                        children: [
                          TextSpan(
                            text: _title,
                            style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w800, fontSize: 17),
                          ),
                          if (_design.text.trim().isNotEmpty)
                            TextSpan(
                              text: '  ·  ${_design.text.trim()}',
                              style: TextStyle(color: Zinc.text),
                            ),
                        ],
                      ),
                    ),
                  ),
                _label('Price'),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('en_buy'),
                        controller: _buy,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Buying price (optional)', prefixText: '৳ ', isDense: true),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('en_sell'),
                        controller: _sell,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: 'Selling price *', prefixText: '৳ ', isDense: true),
                      ),
                    ),
                  ],
                ),
                _label('Colours and sizes'),
                ...[
                  for (final c in _grid.keys.toList()) _sizeRow(c),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (!_grid.containsKey(''))
                        ActionChip(key: const ValueKey('en_colour_none'), label: const Text('No colour'), onPressed: () => _addColour('')),
                      for (final c in _suggested.where((c) => !_grid.containsKey(c)).take(18))
                        ActionChip(key: ValueKey('en_colour_$c'), label: Text(c), onPressed: () => _addColour(c)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('en_colour_text'),
                          controller: _newColour,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(hintText: 'Another colour', isDense: true),
                          onSubmitted: (v) => v.trim().isEmpty ? null : _addColour(v),
                        ),
                      ),
                      IconButton(
                        key: const ValueKey('en_colour_add'),
                        tooltip: 'Add colour',
                        icon: const Icon(Icons.add),
                        onPressed: () {
                          if (_newColour.text.trim().isNotEmpty) _addColour(_newColour.text);
                        },
                      ),
                      if (Platform.isAndroid)
                        IconButton(tooltip: 'Find the colour with the camera', icon: const Icon(Icons.colorize_outlined), onPressed: _colourByCamera),
                    ],
                  ),
                ],
                _label('Photos'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in _photos)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(f, width: 72, height: 96, fit: BoxFit.cover, cacheWidth: 150),
                      ),
                    OutlinedButton.icon(
                      key: const ValueKey('en_photos'),
                      onPressed: _shoot,
                      icon: const Icon(Icons.add_a_photo_outlined),
                      label: Text(_photos.isEmpty ? 'Take photos' : 'More'),
                    ),
                  ],
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      _error!,
                      key: const ValueKey('en_error'),
                      style: TextStyle(color: Zinc.error),
                    ),
                  ),
                if (_done != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Text(
                      _done!,
                      key: const ValueKey('en_done'),
                      style: TextStyle(color: Zinc.ok),
                    ),
                  ),
              ],
            ),
      bottomNavigationBar: _loading
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton.icon(
                  key: const ValueKey('en_save'),
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent, padding: const EdgeInsets.symmetric(vertical: 16)),
                  onPressed: _saving ? null : _save,
                  icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print),
                  label: Text(_saving ? 'Saving…' : (_counted > 0 ? 'Save & print $_counted stickers' : 'Save')),
                ),
              ),
            ),
    );
  }
}

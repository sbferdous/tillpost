import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../models/item_model.dart';
import '../../models/purchase_model.dart';
import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import '../../widgets/vat_picker.dart';
import 'mobile_colour_camera.dart';
import 'mobile_product_names.dart';
import 'mobile_theme.dart';

String _attr(dynamic e) => e is Map ? (e['value'] ?? e['abbr'] ?? '').toString() : e.toString();

/// Phone version of the PC "Add product": one product per size (same as the PC), plus how many are on the shelf,
/// so stock in the shop is counted in the same step. Everything saves straight to the shop server.
/// With [pending] it is the PC's Pending Intake instead: the pieces bought on a purchase memo are split
/// into sizes and colours (same server step as the PC), so no new stock is invented.
class MobileAddProductView extends StatefulWidget {
  final PosApiService apiService;

  /// Opens the colour finder; tests replace it. Defaults to the camera on Android only.
  final Future<String?> Function(BuildContext)? pickColour;
  final PendingProduct? pending;

  /// Undergarment packet: one sticker for many pieces (type × size × colour), each counted.
  final bool packet;
  const MobileAddProductView({super.key, required this.apiService, this.pickColour, this.pending, this.packet = false});

  @override
  State<MobileAddProductView> createState() => _MobileAddProductViewState();
}

class _MobileAddProductViewState extends State<MobileAddProductView> {
  final _name = TextEditingController();
  // product title fields (owner, 3 Dec): Fabric picked from Settings > Product names, Design typed
  final _design = TextEditingController();
  String _fabric = '';
  bool _titleTouched = false; // once the person picks/types here, the name box stops filling these
  final _colour = TextEditingController();
  final _buy = TextEditingController();
  final _sell = TextEditingController();
  List<String> _groups = [], _colours = [], _qualities = [];
  Map<String, List<String>> _sizesByGroup = {};
  String? _group, _quality;
  String? _supplier; // who this batch came from: its short code goes on the tags
  List<Map<String, dynamic>> _suppliers = [];
  bool _supplierCodes = false; // the shop server knows supplier codes (older servers don't)
  double _vat = 0;
  final Map<String, int> _qty = {}; // size -> pieces on the shelf
  String? _error, _done;
  bool _loading = true, _saving = false;
  double _allocated = 0; // pieces of [pending] already split this visit

  // Fast listing: suggestions for the chosen category, the shop's cost share, and what was listed this visit.
  static const _noSize = ''; // the "No size" row: size not written on it (tried on in the trial room)
  static const _patterns = ['Multicolour', 'Printed', 'Embroidered'];
  List<String> _nameHints = [];
  List<double> _priceHints = [];
  double? _costPct;
  final List<String> _sessionNames = [];
  int _listedProducts = 0, _listedPieces = 0;
  final _type = TextEditingController(); // packet: push-up, T-shirt… (optional)
  final List<Map<String, dynamic>> _packetLines = [];
  bool get _isPacket => widget.packet && _pending == null;

  PendingProduct? get _pending => widget.pending;
  int get _picked => _qty.values.fold(0, (a, b) => a + b);
  double get _left => (_pending?.stockQty ?? 0) - _allocated;

  Future<String?> Function(BuildContext)? get _picker =>
      widget.pickColour ??
      (Platform.isAndroid ? (ctx) => Navigator.push<String>(ctx, MaterialPageRoute(builder: (_) => const MobileColourCamera())) : null);

  @override
  void initState() {
    super.initState();
    if (_pending case final p?) {
      _name.text = p.itemName.replaceFirst(RegExp(r'^Pending\s+'), '');
      if (p.valuationRate > 0) _buy.text = p.valuationRate.toStringAsFixed(0);
    }
    _loadMeta();
    _loadSuppliers();
  }

  Future<void> _loadSuppliers() async {
    try {
      final list = await widget.apiService.getSupplierChoices();
      if (mounted) setState(() => (_suppliers = list, _supplierCodes = true));
    } catch (_) {
      // An older shop server has no supplier codes: the picker stays hidden.
    }
  }

  Future<void> _newSupplier() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New supplier'),
        content: TextField(
          key: const ValueKey('ap_new_supplier_text'),
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Shop / supplier name'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('ap_new_supplier_ok'), onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Use')),
        ],
      ),
    );
    final n = name?.trim() ?? '';
    if (n.isEmpty || !mounted) return;
    setState(() {
      _suppliers = [
        {'name': n, 'label': n, 'code': ''},
        ..._suppliers.where((s) => s['name'] != n),
      ];
      _supplier = n;
    });
  }

  /// Puts the chosen supplier on the saved pieces; returns " Tags: CODE." for the message (or why not).
  Future<String> _stampSupplier(List<String> codes) async {
    final sup = _supplier;
    if (sup == null || codes.isEmpty) return '';
    try {
      final code = await widget.apiService.setItemsSupplier(codes, sup);
      unawaited(_loadSuppliers());
      return code.isEmpty ? '' : ' Tags show supplier code $code.';
    } catch (e) {
      return ' (Supplier not saved: ${'$e'.replaceAll('PosApiException: ', '')})';
    }
  }

  Future<void> _loadMeta() async {
    try {
      final m = await widget.apiService.getProductMeta();
      final attrs = (m['attributes'] as Map?)?.cast<String, dynamic>() ?? {};
      setState(() {
        _groups = [for (final g in (m['item_groups'] as List? ?? [])) '$g'];
        _colours = [for (final c in (attrs['Colour'] as List? ?? [])) _attr(c)]..removeWhere((c) => c.isEmpty);
        _qualities = [for (final q in (attrs['Quality'] as List? ?? [])) _attr(q)]..removeWhere((q) => q.isEmpty);
        _sizesByGroup = {
          for (final e in ((m['category_sizes'] as Map?) ?? {}).entries) '${e.key}': [for (final s in (e.value as List? ?? [])) _attr(s)],
        };
        if (_pending case final p? when _groups.contains(p.itemGroup)) _group = p.itemGroup;
        _loading = false;
      });
      if (_group != null) _loadHints(_group!);
    } catch (e) {
      setState(() => (_error = '$e', _loading = false));
    }
  }

  @override
  void dispose() {
    for (final c in [_name, _design, _colour, _buy, _sell, _type]) {
      c.dispose();
    }
    super.dispose();
  }

  List<String> get _sizes => _sizesByGroup[_group] ?? const [];

  /// Size rows to show: the category's sizes, plus "No size" unless the category has just one size (Saree: Free Size).
  /// Allocation always needs a real size, so no "No size" there.
  List<String> get _sizeRows => [..._sizes, if (_pending == null && _sizes.length != 1) _noSize];

  Future<void> _loadHints(String group) async {
    try {
      final h = await widget.apiService.getListingHints(group);
      if (!mounted || group != _group) return;
      setState(() {
        _nameHints = [for (final n in (h['names'] as List? ?? [])) '$n'];
        _priceHints = [for (final p in (h['prices'] as List? ?? [])) (p as num).toDouble()];
        _costPct = (h['cost_pct'] as num?)?.toDouble();
      });
    } catch (_) {
      // Suggestions are a convenience; typing still works.
    }
  }

  /// Asks the owners once what share of the selling price they usually pay; saved for every device.
  Future<double?> _askCostPct() async {
    final ctrl = TextEditingController(text: _costPct?.toStringAsFixed(0) ?? '');
    final pct = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Buying price unknown'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Roughly what do you pay compared to the selling price? Used only when the buying price is left empty.',
              style: TextStyle(color: Zinc.muted),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final v in [50, 60, 70, 80])
                  ActionChip(key: ValueKey('cost_pct_$v'), label: Text('$v%'), onPressed: () => Navigator.pop(ctx, v.toDouble())),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('cost_pct_field'),
              controller: ctrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Or type it', suffixText: '%'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim())), child: const Text('Use this')),
        ],
      ),
    );
    ctrl.dispose();
    if (pct == null) return null;
    try {
      final saved = await widget.apiService.saveCostEstimate(pct);
      if (mounted) setState(() => _costPct = saved);
      return saved;
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceAll('Exception: ', ''));
      return null;
    }
  }

  Future<void> _allocate({required bool next}) async {
    final p = _pending!, name = _nameOrTitle, sell = parseBdAmount(_sell.text), buy = parseBdAmount(_buy.text);
    if (name.isEmpty || _group == null || sell <= 0) {
      return setState(() => _error = 'Fill in the name, category and selling price.');
    }
    if (_picked <= 0) return setState(() => _error = 'Tap + next to the sizes to say how many pieces of each.');
    if (_picked > _left) return setState(() => _error = 'Only ${_left.toStringAsFixed(0)} pieces are left on this memo.');
    setState(() => (_saving = true, _error = null, _done = null));
    final colour = _colour.text.trim();
    try {
      await widget.apiService.allocatePendingProduct(
        pendingItemCode: p.itemCode,
        templateName: name,
        itemGroup: _group != p.itemGroup ? _group : null,
        allocations: [
          for (final e in _qty.entries)
            {
              'size': e.key,
              'colour': colour.isEmpty ? 'Standard' : colour,
              'quality': _quality ?? 'Standard',
              'qty': e.value,
              'selling_price': sell,
              'buying_price': buy > 0 ? buy : p.valuationRate,
            },
        ],
      );
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = e.toString().replaceAll('Exception: ', '')));
      return;
    }
    if (!mounted) return;
    final done = _qty.entries.map((e) => '${e.key} × ${e.value}').join(', ');
    setState(() {
      _allocated += _picked;
      _saving = false;
      _done = _left <= 0
          ? 'All pieces are in stock now ($done). Print their labels on the PC: Products → select → Print labels.'
          : 'Saved ${colour.isEmpty ? name : '$name, $colour'}: $done. ${_left.toStringAsFixed(0)} pieces left — pick the next colour.';
      _colour.clear();
      _qty.clear();
    });
    if (_left <= 0 || !next) {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      if (mounted) Navigator.of(context).maybePop(true);
    }
  }

  /// Packet: the current type/colour and its size counts become lines of the packet.
  bool _addToPacket() {
    if (_qty.isEmpty) {
      setState(() => _error = 'Tap + next to the sizes to say how many of this type/colour are in the packet.');
      return false;
    }
    setState(() {
      for (final e in _qty.entries) {
        _packetLines.add({'type': _type.text.trim(), 'size': e.key, 'colour': _colour.text.trim(), 'qty': e.value});
      }
      _qty.clear();
      _colour.clear();
      _type.clear();
      _error = null;
    });
    return true;
  }

  Future<void> _savePacket() async {
    if (_qty.isNotEmpty && !_addToPacket()) return;
    final name = _name.text.trim(), sell = parseBdAmount(_sell.text);
    var buy = parseBdAmount(_buy.text);
    if (name.isEmpty || _group == null || sell <= 0) {
      return setState(() => _error = 'Fill in the packet name, category and selling price.');
    }
    if (_packetLines.isEmpty) return setState(() => _error = 'Add the pieces in this packet first.');
    if (buy <= 0) {
      final pct = _costPct ?? await _askCostPct();
      if (pct == null) return setState(() => _error = 'Type the buying price, or set the usual cost share.');
      buy = (sell * pct / 100).roundToDouble();
    }
    setState(() => (_saving = true, _error = null, _done = null));
    try {
      final r = await widget.apiService.createPacket(
        name: name,
        itemGroup: _group!,
        sellingPrice: sell,
        buyingPrice: buy,
        lines: List.of(_packetLines),
      );
      if (!mounted) return;
      final pieces = _packetLines.fold<int>(0, (a, l) => a + (l['qty'] as int));
      final packet = (r['packet'] as Map?) ?? {};
      final note = await _stampSupplier(
        [
          '${packet['item_code'] ?? ''}',
          for (final p in (packet['pieces'] as List? ?? [])) '${(p as Map)['item_code'] ?? ''}',
        ].where((c) => c.isNotEmpty).toList(),
      );
      if (!mounted) return;
      setState(() {
        _saving = false;
        _listedProducts++;
        _listedPieces += pieces;
        _done =
            'Packet saved: $pieces pieces. Sticker barcode ${r['barcode']} — print it on the PC: '
            'Products → search "$name" → Print labels.$note';
        _packetLines.clear();
        _sessionNames
          ..remove(name)
          ..insert(0, name);
        _name.clear();
      });
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = e.toString().replaceAll('Exception: ', '')));
    }
  }

  Future<void> _save({required bool next}) async {
    if (_pending != null) return _allocate(next: next);
    if (_isPacket) {
      if (next) {
        _addToPacket();
        return;
      }
      return _savePacket();
    }
    final name = _nameOrTitle, sell = parseBdAmount(_sell.text);
    var buy = parseBdAmount(_buy.text);
    if (name.isEmpty || _group == null || sell <= 0) {
      return setState(() => _error = 'Pick the category and fabric (or type a name), and the selling price.');
    }
    if (buy <= 0) {
      final pct = _costPct ?? await _askCostPct();
      if (pct == null) return setState(() => _error = 'Type the buying price, or set the usual cost share.');
      buy = (sell * pct / 100).roundToDouble(); // estimated: no supplier invoice for old stock
    }
    final sizes = _qty.isEmpty ? <String?>[null] : _qty.keys.toList();
    setState(() => (_saving = true, _error = null, _done = null));
    final saved = <String>[], failed = <String>[];
    final existing = await _existingPieces(name);
    final touched = <String>[]; // pieces of this batch: they get the supplier
    for (final size in sizes) {
      try {
        // This colour/size is already in the shop: the new pieces go onto it (same tags), no second product.
        if (_sameAs(existing, size) case final match?) {
          final pieces = size == null ? 0 : _qty[size]!;
          if (pieces > 0) {
            await widget.apiService.createStockEntry(
              purpose: 'Material Receipt',
              remarks: 'More pieces came in (added from phone)',
              items: [
                {'item_code': match.itemCode, 'qty': pieces, 'basic_rate': buy},
              ],
            );
          }
          touched.add(match.itemCode);
          saved.add(
            '${size == null
                ? name
                : size == _noSize
                ? 'No size'
                : size} +$pieces (already had it)',
          );
          _listedPieces += pieces;
          continue;
        }
        final res = await widget.apiService.createProduct(
          itemName: name,
          itemGroup: _group,
          sellingPrice: sell,
          buyingPrice: buy,
          vatRate: _vat > 0 ? _vat : null,
          attributes: {
            if (size != null && size != _noSize) 'Size': size,
            if (_colour.text.trim().isNotEmpty) 'Colour': _colour.text.trim(),
            'Quality': ?_quality,
          },
        );
        final code = '${(res['product'] as Map?)?['item_code'] ?? ''}';
        if (code.isNotEmpty) touched.add(code);
        final pieces = size == null ? 0 : _qty[size]!;
        if (pieces > 0 && code.isNotEmpty) {
          await widget.apiService.createStockEntry(
            purpose: 'Material Receipt',
            remarks: 'Counted on the shelf (added from phone)',
            items: [
              {'item_code': code, 'qty': pieces, 'basic_rate': buy},
            ],
          );
        }
        saved.add(size == null ? name : '${size == _noSize ? 'No size' : size} × $pieces');
        _listedProducts++;
        _listedPieces += pieces;
      } catch (e) {
        failed.add('${size ?? name}: ${e.toString().replaceAll('Exception: ', '')}');
      }
    }
    final note = await _stampSupplier(touched);
    if (touched.isNotEmpty && (_fabric.isNotEmpty || _design.text.trim().isNotEmpty)) {
      try {
        // one row is enough: a size/colour names its whole family
        await widget.apiService.saveProductTitles([
          {'item_code': touched.first, 'fabric': _fabric, 'design': _design.text.trim()},
        ]);
      } catch (e) {
        failed.add('Name not saved (${'$e'.replaceAll('PosApiException: ', '')}); name it later in Products > ⋮ > Name products.');
      }
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _done = saved.isEmpty
          ? null
          : 'Saved $name in $_group — ${saved.join(', ')}. It is at the top of Products. Print its labels on the PC: Products → select → Print labels.$note';
      _error = failed.isEmpty ? null : failed.join('\n');
      if (failed.isEmpty) {
        _sessionNames
          ..remove(name)
          ..insert(0, name);
        _colour.clear();
        _qty.clear();
        if (!next) {
          _name.clear();
          _design.clear();
          _fabric = '';
          _titleTouched = false;
        }
      }
    });
  }

  /// A size the category's list doesn't have yet (pant 44, 5XL, 32B…): saved to the list for next time.
  Future<void> _addOtherSize() async {
    final group = _group;
    if (group == null) return;
    final ctrl = TextEditingController();
    final typed = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('New size for $group'),
        content: TextField(
          key: const ValueKey('ap_other_size_text'),
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'e.g. 44, 5XL, 32B'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('ap_other_size_ok'), onPressed: () => Navigator.pop(ctx, ctrl.text), child: const Text('Add size')),
        ],
      ),
    );
    var size = typed?.trim() ?? '';
    if (size.isEmpty || !mounted) return;
    // "44" in a category sized in inches is "44 inch", like the sizes already there.
    if (RegExp(r'^\d+$').hasMatch(size) && _sizes.any((x) => x.endsWith(' inch'))) size = '$size inch';
    try {
      final r = await widget.apiService.addSizeToCategoryProfile(category: group, sizeValue: size);
      final added = '${r['added_size'] ?? size}';
      setState(() {
        _sizesByGroup[group] = [for (final x in (r['sizes'] as List? ?? [])) _attr(x)]..removeWhere((x) => x.isEmpty);
        if (!_sizesByGroup[group]!.contains(added)) _sizesByGroup[group]!.add(added);
        _qty[added] = (_qty[added] ?? 0) + 1;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not add size $size: ${'$e'.replaceAll('PosApiException: ', '')}');
    }
  }

  /// Every size/colour the shop already has under this name and category.
  Future<List<ItemModel>> _existingPieces(String name) async {
    final want = name.toLowerCase();
    try {
      final res = await widget.apiService.getProducts(search: name, itemGroup: _group, pageLength: 100);
      return (res['products'] as List).cast<ItemModel>().where((p) {
        final n = p.itemName.trim().toLowerCase();
        return p.itemGroup == _group && (n == want || n.startsWith('$want - '));
      }).toList();
    } catch (_) {
      return []; // can't check: save as before (a new product)
    }
  }

  /// The existing piece with the same size, colour and type, if any. "Size: 36 inch · Colour: Sky · Quality: Standard".
  ItemModel? _sameAs(List<ItemModel> existing, String? size) {
    String norm(String? v) => (v ?? '').trim().toLowerCase();
    final wantSize = size == null || size == _noSize ? '' : norm(size);
    final wantColour = norm(_colour.text);
    final wantType = _quality == null || norm(_quality) == 'standard' ? '' : norm(_quality);
    for (final p in existing) {
      final a = {
        for (final part in p.variant.split(' · '))
          if (part.contains(': ')) norm(part.substring(0, part.indexOf(': '))): norm(part.substring(part.indexOf(': ') + 2)),
      };
      final type = a['quality'] == 'standard' ? '' : a['quality'] ?? '';
      if ((a['size'] ?? '') == wantSize && (a['colour'] ?? '') == wantColour && type == wantType) return p;
    }
    return null;
  }

  /// The typed name is a product the shop already has (in this category): offer "add pieces" instead.
  String? get _existing {
    final typed = _name.text.trim().toLowerCase();
    if (typed.isEmpty || _isPacket || _pending != null) return null;
    return {..._sessionNames, ..._nameHints}.where((n) => n.toLowerCase() == typed).firstOrNull;
  }

  /// Names typed this visit first, then the category's existing names, matching what's typed so far.
  Iterable<String> get _nameSuggestions {
    final typed = _name.text.trim().toLowerCase();
    return {..._sessionNames, ..._nameHints}.where((n) => n.toLowerCase() != typed && (typed.isEmpty || n.toLowerCase().contains(typed))).take(8);
  }

  /// The typed name, else the title built from fabric + category + design (owner: titles are built, not typed).
  String get _nameOrTitle {
    final typed = _name.text.trim();
    if (typed.isNotEmpty || _isPacket || _group == null || (_fabric.isEmpty && _design.text.trim().isEmpty)) return typed;
    final cfg = AppConfig.instance;
    final title = cfg.titleFor(fabric: _fabric, category: _group!, design: _design.text.trim());
    final sub = cfg.subtitleFor(fabric: _fabric, category: _group!, design: _design.text.trim());
    return [title, if (sub.isNotEmpty && sub != title) sub].join(' ').trim();
  }

  /// A card with a heading: the form reads as three steps instead of one long list.
  Widget _section(String title, List<Widget> children) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
    decoration: Zinc.cardBox(),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          title,
          style: TextStyle(color: Zinc.text, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        ...children,
      ],
    ),
  );

  List<Widget> _titleFields() {
    final cfg = AppConfig.instance;
    final title = cfg.titleFor(fabric: _fabric, category: _group ?? '', design: _design.text.trim());
    final sub = cfg.subtitleFor(fabric: _fabric, category: _group ?? '', design: _design.text.trim());
    return [
      _label('Fabric'),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final f in cfg.fabrics)
            _chip(f, _fabric == f, () => setState(() => (_fabric = _fabric == f ? '' : f, _titleTouched = true)), key: ValueKey('ap_fabric_$f')),
        ],
      ),
      const SizedBox(height: 10),
      TextField(
        key: const ValueKey('ap_design'),
        controller: _design,
        textCapitalization: TextCapitalization.words,
        style: TextStyle(color: Zinc.text),
        decoration: _box('Design name (optional), e.g. Mesi Khali'),
        onChanged: (_) => setState(() => _titleTouched = true),
      ),
      if (_fabric.isNotEmpty || _design.text.trim().isNotEmpty)
        Padding(
          key: const ValueKey('ap_title_preview'),
          padding: const EdgeInsets.only(top: 8),
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: 'Shown as  ',
                  style: TextStyle(color: Zinc.muted, fontSize: 12.5),
                ),
                TextSpan(
                  text: title,
                  style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700),
                ),
                if (sub.isNotEmpty && sub != title)
                  TextSpan(
                    text: '  ·  $sub',
                    style: TextStyle(color: Zinc.text),
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  Widget _label(String s) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 6),
    child: Text(s, style: TextStyle(color: Zinc.muted, fontSize: 12)),
  );

  Widget _chip(String label, bool on, VoidCallback tap, {Key? key}) => ChoiceChip(
    key: key,
    label: Text(label),
    selected: on,
    showCheckmark: false,
    selectedColor: Zinc.accent,
    backgroundColor: Zinc.raised,
    side: BorderSide(color: Zinc.border),
    labelStyle: TextStyle(color: on ? Zinc.text : Zinc.muted),
    onSelected: (_) => tap(),
  );

  InputDecoration _box(String label, {String? prefix}) => InputDecoration(
    labelText: label,
    prefixText: prefix,
    labelStyle: TextStyle(color: Zinc.muted),
    filled: true,
    fillColor: Zinc.card,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: BorderSide(color: Zinc.border),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) return Center(child: CircularProgressIndicator(color: Zinc.accent));
    final picker = _picker;
    final typed = _colour.text.trim().toLowerCase();
    final suggestions = {..._patterns, ..._colours}.where((c) => typed.isEmpty || c.toLowerCase().contains(typed)).take(14);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
      children: [
        if (_pending case final p?)
          Container(
            key: const ValueKey('ap_pending_banner'),
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: Zinc.cardBox(),
            child: Text(
              'From the purchase memo: ${_left.toStringAsFixed(0)} of ${p.stockQty.toStringAsFixed(0)} pieces left'
              '${p.valuationRate > 0 ? ' · bought at ${taka(p.valuationRate)} each' : ''}'
              '${_picked > 0 ? ' · $_picked picked now' : ''}',
              style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
            ),
          ),
        if (_pending == null && _listedProducts > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              'Listed this visit: $_listedProducts products · $_listedPieces pieces',
              key: const ValueKey('ap_listed'),
              style: TextStyle(color: Zinc.ok, fontWeight: FontWeight.w600),
            ),
          ),
        if (_isPacket) ...[
          Text(
            'One sticker for the whole packet. Add each type/colour with its sizes, then save the packet.',
            style: TextStyle(color: Zinc.muted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (_packetLines.isNotEmpty)
            Container(
              key: const ValueKey('ap_packet_lines'),
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: Zinc.cardBox(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'In this packet: ${_packetLines.fold<int>(0, (a, l) => a + (l['qty'] as int))} pieces',
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  for (final (i, l) in _packetLines.indexed)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${[l['type'], l['size'] == _noSize ? 'No size' : l['size'], l['colour']].where((v) => '$v'.isNotEmpty).join(' · ')} × ${l['qty']}',
                            style: TextStyle(color: Zinc.muted),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close, size: 16, color: Zinc.muted),
                          onPressed: () => setState(() => _packetLines.removeAt(i)),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
        _section('What is it', [
          _label('Category'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final g in _groups)
                _chip(g, _group == g, () {
                  setState(() {
                    _group = g;
                    _qty.removeWhere((s, _) => !_sizeRows.contains(s));
                    _nameHints = [];
                    _priceHints = [];
                  });
                  _loadHints(g);
                }),
            ],
          ),
          if (!_isPacket) ..._titleFields(),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('ap_name'),
            controller: _name,
            style: TextStyle(color: Zinc.text),
            decoration: _box(_isPacket ? 'Packet name, e.g. Cotton bra (black/white)' : 'Name (optional: empty = the title above)'),
            onChanged: (t) => setState(() {
              if (_isPacket || _titleTouched) return;
              final (f, d) = suggestTitle(t, AppConfig.instance.fabrics); // a fabric from the list in the name: fill both
              _fabric = f;
              _design.text = d;
            }),
          ),
          if (_existing != null)
            Padding(
              key: ValueKey('ap_exists'),
              padding: EdgeInsets.only(top: 6),
              // Save already adds to the sizes/colours the shop has; this only confirms the name matched.
              child: Text(
                '✓ আগে থেকেই আছে — Save চাপলে মিলে যাওয়া সাইজ/কালারে সংখ্যা বাড়বে, নতুন হলে যোগ হবে',
                style: TextStyle(color: Zinc.ok, fontSize: 12),
              ),
            ),
          if (_nameSuggestions.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final n in _nameSuggestions) _chip(n, false, () => setState(() => _name.text = n), key: ValueKey('ap_name_hint_$n'))],
            ),
          ],
          if (_pending == null && _supplierCodes) ...[
            _label('Supplier (optional) — their short code goes on the tags'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in _suppliers.take(12))
                  _chip(
                    '${s['label']}${'${s['code'] ?? ''}'.isEmpty ? '' : ' · ${s['code']}'}',
                    _supplier == s['name'],
                    () => setState(() => _supplier = _supplier == s['name'] ? null : '${s['name']}'),
                    key: ValueKey('ap_supplier_${s['name']}'),
                  ),
                ActionChip(
                  key: const ValueKey('ap_supplier_new'),
                  avatar: const Icon(Icons.add, size: 16),
                  label: const Text('New supplier'),
                  onPressed: _newSupplier,
                ),
              ],
            ),
          ],
        ]),
        _section(_isPacket ? 'Pieces' : 'Colour & sizes', [
          _label('Colour (optional — patterns too)'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('ap_colour'),
                  controller: _colour,
                  style: TextStyle(color: Zinc.text),
                  decoration: _box('Colour (type, pick, or use the camera)'),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (picker != null) ...[
                const SizedBox(width: 8),
                IconButton.filled(
                  key: const ValueKey('ap_camera'),
                  style: IconButton.styleFrom(backgroundColor: Zinc.accent),
                  tooltip: 'Find the colour with the camera',
                  icon: Icon(Icons.colorize, color: Zinc.onAccent),
                  onPressed: () async {
                    final c = await picker(context);
                    if (c != null && mounted) setState(() => _colour.text = c);
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final c in suggestions) _chip(c, _colour.text == c, () => setState(() => _colour.text = c))],
          ),
          if (_isPacket) ...[
            _label('Type (optional) — push-up, T-shirt, sports…'),
            TextField(
              key: const ValueKey('ap_type'),
              controller: _type,
              style: TextStyle(color: Zinc.text),
              decoration: _box('Type'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final q in _qualities.where((q) => q != 'Standard')) _chip(q, _type.text == q, () => setState(() => _type.text = q))],
            ),
          ] else if (_qualities.isNotEmpty) ...[
            _label('Quality (optional)'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final q in _qualities) _chip(q, _quality == q, () => setState(() => _quality = _quality == q ? null : q))],
            ),
          ],
          _label(
            _group == null
                ? 'Sizes — pick a category first'
                : _pending != null
                ? 'Sizes and how many of these pieces (this colour)'
                : 'How many of each size (no size written? use "No size")',
          ),
          for (final s in _sizeRows)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: Zinc.cardBox(),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s == _noSize ? 'No size' : s,
                      style: TextStyle(color: _qty.containsKey(s) ? Zinc.text : Zinc.muted, fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.remove_circle_outline, color: Zinc.muted),
                    onPressed: !_qty.containsKey(s) ? null : () => setState(() => _qty[s]! <= 1 ? _qty.remove(s) : _qty[s] = _qty[s]! - 1),
                  ),
                  SizedBox(
                    width: 32,
                    child: Text(
                      '${_qty[s] ?? 0}',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Zinc.text, fontSize: 16, fontFeatures: Zinc.tabular),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('ap_size_add_${s == _noSize ? 'none' : s}'),
                    icon: Icon(Icons.add_circle, color: Zinc.accent),
                    onPressed: () => setState(() => _qty[s] = (_qty[s] ?? 0) + 1),
                  ),
                ],
              ),
            ),
          if (_group != null)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('ap_other_size'),
                icon: const Icon(Icons.add),
                label: const Text('Other size (type it)'),
                onPressed: _saving ? null : _addOtherSize,
              ),
            ),
        ]),
        _section('Price', [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('ap_buy'),
                  controller: _buy,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: const [BdAmountInputFormatter()],
                  style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
                  decoration: _box('Buying price (optional)', prefix: '৳ '),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  key: const ValueKey('ap_sell'),
                  controller: _sell,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: const [BdAmountInputFormatter()],
                  style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular, fontWeight: FontWeight.bold),
                  decoration: _box('Selling price', prefix: '৳ '),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
          ),
          if (_priceHints.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in _priceHints)
                  _chip(
                    taka(p),
                    parseBdAmount(_sell.text) == p,
                    () => setState(() => _sell.text = formatBdAmountText(p.toStringAsFixed(0))),
                    key: ValueKey('ap_price_${p.toStringAsFixed(0)}'),
                  ),
              ],
            ),
          ],
          if (_pending == null && _buy.text.trim().isEmpty) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: ActionChip(
                key: const ValueKey('ap_cost_pct'),
                avatar: Icon(Icons.edit, size: 14, color: Zinc.muted),
                label: Text(
                  _costPct == null
                      ? 'Buying price unknown? Set the usual cost share'
                      : 'No buying price → cost ≈ ${_costPct!.toStringAsFixed(0)}% of price'
                            '${parseBdAmount(_sell.text) > 0 ? ' (${taka(parseBdAmount(_sell.text) * _costPct! / 100)})' : ''}',
                ),
                onPressed: _askCostPct,
              ),
            ),
          ],
          const SizedBox(height: 14),
          // shortcut: allocation has no VAT field on the server; set VAT afterwards on the PC (Fix product) if needed.
          if (_pending == null && !_isPacket) VatPicker(value: _vat, onChanged: (v) => setState(() => _vat = v)),
        ]),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_error!, style: TextStyle(color: Zinc.error)),
          ),
        if (_done != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _done!,
              key: const ValueKey('ap_done'),
              style: TextStyle(color: Zinc.ok),
            ),
          ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                key: const ValueKey('ap_save_next'),
                onPressed: _saving ? null : () => _save(next: true),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(_isPacket ? 'Add to packet' : 'Save & add next colour'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const ValueKey('ap_save'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                onPressed: _saving ? null : () => _save(next: false),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(_saving ? 'Saving…' : (_isPacket ? 'Save packet' : 'Save')),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

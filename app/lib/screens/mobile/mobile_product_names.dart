import 'package:flutter/material.dart';

import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';
import 'mobile_theme.dart';

/// Read a typed/memo name against the shop's fabric list, same rule as the server (product_titles.suggest):
/// the fabric word if one from the list is in it, and the words before it as the design. Not a guess: no fabric word
/// in the name, nothing suggested. "MESI Khali jamdani" -> (Jamdani, Mesi Khali).
(String fabric, String design) suggestTitle(String name, List<String> fabrics) {
  final words = name.split(' - ').first.replaceAll(RegExp(r'-\s*SL\s*\d+', caseSensitive: false), ' ').split(RegExp(r'\s+'))
    ..removeWhere((w) => w.isEmpty);
  final low = [for (final w in words) w.toLowerCase()];
  for (final fab in [...fabrics]..sort((a, b) => b.split(' ').length.compareTo(a.split(' ').length))) {
    final fw = fab.toLowerCase().split(' ');
    for (var i = 0; i + fw.length <= low.length; i++) {
      if (List.generate(fw.length, (k) => low[i + k] == fw[k]).every((x) => x)) {
        final before = words.take(i).where((w) => !RegExp(r'^[0-9a-f]{4}$').hasMatch(w.toLowerCase()));
        return (fab, before.map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase()).join(' '));
      }
    }
  }
  return ('', '');
}

/// Pick a product's Fabric and Category from lists and type its Design name; the title is built from them with the
/// patterns in Settings > Product names. Nothing is guessed: [suggestFabric]/[suggestDesign] (read from the memo
/// text against the fabric list) only pre-fill the boxes for a person to check. Returns true when saved.
Future<bool> editProductName(
  BuildContext context,
  PosApiService api, {
  required String itemCode,
  required String currentName,
  required String category,
  String fabric = '',
  String design = '',
  List<String>? categories,
}) async {
  final cats = categories ?? (await api.getItemGroups().catchError((_) => <String>[])).where((g) => g != 'All Item Groups').toList();
  if (!context.mounted) return false;
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Zinc.card,
    builder: (_) => _NameSheet(api: api, itemCode: itemCode, currentName: currentName, category: category, fabric: fabric, design: design, categories: cats),
  );
  return saved == true;
}

class _NameSheet extends StatefulWidget {
  final PosApiService api;
  final String itemCode, currentName, category, fabric, design;
  final List<String> categories;
  const _NameSheet({
    required this.api,
    required this.itemCode,
    required this.currentName,
    required this.category,
    required this.fabric,
    required this.design,
    required this.categories,
  });

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  final _cfg = AppConfig.instance;
  late String _fabric = _cfg.fabrics.contains(widget.fabric) ? widget.fabric : '';
  late String _category = widget.category;
  late final _design = TextEditingController(text: widget.design);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _design.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => (_saving = true, _error = null));
    try {
      await widget.api.saveProductTitles([
        {'item_code': widget.itemCode, 'fabric': _fabric, 'design': _design.text.trim(), 'category': _category},
      ]);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = _design.text.trim();
    final title = _cfg.titleFor(fabric: _fabric, category: _category, design: d);
    final sub = _cfg.subtitleFor(fabric: _fabric, category: _category, design: d);
    final cats = {...widget.categories, if (_category.isNotEmpty) _category}.toList()..sort();
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Product name', style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Now: ${widget.currentName}', style: TextStyle(color: Zinc.muted, fontSize: 12.5)),
          const SizedBox(height: 16),
          // live preview, exactly as lists and the product page will show it
          Container(
            key: const ValueKey('name_preview'),
            padding: const EdgeInsets.all(14),
            decoration: Zinc.cardBox(color: Zinc.raised),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title.isEmpty ? 'Pick a fabric or type a design' : title,
                  style: TextStyle(color: title.isEmpty ? Zinc.muted : Zinc.text, fontSize: 20, fontWeight: FontWeight.w800)),
              if (sub.isNotEmpty && sub != title) Text(sub, style: TextStyle(color: Zinc.muted, fontSize: 14)),
            ]),
          ),
          const SizedBox(height: 16),
          DropdownButtonFormField<String>(
            key: const ValueKey('name_fabric'),
            initialValue: _fabric,
            decoration: const InputDecoration(labelText: 'Fabric'),
            items: [
              const DropdownMenuItem(value: '', child: Text('No fabric')),
              for (final f in _cfg.fabrics) DropdownMenuItem(value: f, child: Text(f)),
            ],
            onChanged: (v) => setState(() => _fabric = v ?? ''),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const ValueKey('name_category'),
            initialValue: _category.isEmpty ? null : _category,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [for (final c in cats) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('name_design'),
            controller: _design,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Design name', hintText: 'e.g. Mesi Khali'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 6),
          Text('Missing a fabric? Add it in Settings > Product names > Fabrics.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Zinc.error))),
          const SizedBox(height: 16),
          FilledButton(
            key: const ValueKey('name_save'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent, foregroundColor: Zinc.onAccent, minimumSize: const Size.fromHeight(48)),
            onPressed: _saving || title.isEmpty ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save name'),
          ),
        ]),
      ),
    );
  }
}

/// Name products: every product family, the ones without a title first. Each shows what its name would become from
/// the memo text (only when a fabric from the list is in it); a person taps Use it, or Edit to change it.
class ProductNamesPage extends StatefulWidget {
  final PosApiService api;
  const ProductNamesPage({super.key, required this.api});

  @override
  State<ProductNamesPage> createState() => _ProductNamesPageState();
}

class _ProductNamesPageState extends State<ProductNamesPage> {
  List<Map<String, dynamic>> _fams = [];
  List<String> _categories = [];
  String _show = 'todo', _q = '';
  bool _loading = true, _changed = false;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.getTitleReview();
      if (!mounted) return;
      setState(() {
        _fams = [for (final f in (r['families'] as List? ?? [])) Map<String, dynamic>.from(f as Map)];
        _categories = [for (final c in (r['categories'] as List? ?? [])) '$c'];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => (_loading = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  Future<void> _use(Map<String, dynamic> f) async {
    final s = Map<String, dynamic>.from(f['suggest'] as Map);
    final code = '${f['item_code']}';
    setState(() => _busy.add(code));
    try {
      await widget.api.saveProductTitles([
        {'item_code': code, 'fabric': s['fabric'], 'design': s['design']},
      ]);
      setState(() => f..['fabric'] = s['fabric']..['design'] = s['design']..['named'] = true);
      _changed = true;
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceAll('PosApiException: ', ''))));
    } finally {
      if (mounted) setState(() => _busy.remove(code));
    }
  }

  /// Families shown that are not named and have a fabric match: the ones "Use all" would name.
  List<Map<String, dynamic>> _ready(List<Map<String, dynamic>> shown) => [
        for (final f in shown)
          if (f['named'] != true && '${(f['suggest'] as Map?)?['fabric'] ?? ''}'.isNotEmpty) f,
      ];

  /// One check, then every suggestion on screen is saved together (the server takes all or none).
  Future<void> _useAll(List<Map<String, dynamic>> ready) async {
    final cfg = AppConfig.instance;
    final ex = ready.take(3).map((f) {
      final s = f['suggest'] as Map;
      return cfg.titleFor(fabric: '${s['fabric']}', category: '${f['category']}', design: '${s['design']}');
    }).join(', ');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Name ${ready.length} products?'),
        content: Text('Each gets the title shown on its card, e.g. $ex. Names with no fabric word are left for you. '
            'You can still change any of them later.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('names_use_all_ok'), onPressed: () => Navigator.pop(c, true), child: Text('Name ${ready.length}')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await widget.api.saveProductTitles([
        for (final f in ready) {'item_code': f['item_code'], 'fabric': (f['suggest'] as Map)['fabric'], 'design': (f['suggest'] as Map)['design']},
      ]);
      _changed = true;
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${ready.length} products named.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e'.replaceAll('PosApiException: ', ''))));
    }
    await _load();
  }

  Future<void> _edit(Map<String, dynamic> f) async {
    final s = Map<String, dynamic>.from((f['suggest'] as Map?) ?? {});
    final named = f['named'] == true;
    final ok = await editProductName(
      context,
      widget.api,
      itemCode: '${f['item_code']}',
      currentName: '${f['item_name']}',
      category: '${f['category']}',
      fabric: named ? '${f['fabric']}' : '${s['fabric'] ?? ''}',
      design: named ? '${f['design']}' : '${s['design'] ?? ''}',
      categories: _categories,
    );
    if (ok) {
      _changed = true;
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cfg = AppConfig.instance;
    final todo = _fams.where((f) => f['named'] != true).length;
    final words = _q.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final shown = _fams.where((f) {
      if (_show == 'todo' && f['named'] == true) return false;
      if (_show == 'done' && f['named'] != true) return false;
      final hay = '${f['item_name']} ${f['supplier']} ${f['category']} ${f['fabric']} ${f['design']}'.toLowerCase();
      return words.every(hay.contains);
    }).toList();
    final ready = _ready(shown);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(backgroundColor: Zinc.canvas, foregroundColor: Zinc.text, title: const Text('Name products')),
        bottomNavigationBar: _loading || ready.isEmpty
            ? null
            : SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton.icon(
                    key: const ValueKey('names_use_all'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                    icon: const Icon(Icons.done_all),
                    label: Text('Use all ${ready.length} suggestions'),
                    onPressed: () => _useAll(ready),
                  ),
                ),
              ),
        body: _loading
            ? Center(child: CircularProgressIndicator(color: Zinc.accent))
            : _error != null
                ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: TextStyle(color: Zinc.error))))
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text(
                          'Each title is built from Fabric + Category, with the Design name under it. Where the name has '
                          'a fabric from your list, a suggestion is ready: check it, then Use it, or Edit.',
                          style: TextStyle(color: Zinc.muted, fontSize: 12.5)),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(children: [
                        for (final (v, label) in [('todo', 'To name · $todo'), ('done', 'Named'), ('all', 'All')])
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              key: ValueKey('names_$v'),
                              label: Text(label),
                              selected: _show == v,
                              showCheckmark: false,
                              onSelected: (_) => setState(() => _show = v),
                            ),
                          ),
                      ]),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: TextField(
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Find by name, supplier, category',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          filled: true,
                          fillColor: Zinc.card,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: Zinc.border)),
                        ),
                        onChanged: (q) => setState(() => _q = q.trim()),
                      ),
                    ),
                    Expanded(
                      child: shown.isEmpty
                          ? Center(child: Text(_show == 'todo' ? 'Every product has a name.' : 'Nothing here', style: TextStyle(color: Zinc.muted)))
                          : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                              itemCount: shown.length,
                              itemBuilder: (_, i) => _card(cfg, shown[i]),
                            ),
                    ),
                  ]),
      ),
    );
  }

  Widget _card(AppConfig cfg, Map<String, dynamic> f) {
    final named = f['named'] == true;
    final s = Map<String, dynamic>.from((f['suggest'] as Map?) ?? {});
    final fab = named ? '${f['fabric']}' : '${s['fabric'] ?? ''}';
    final des = named ? '${f['design']}' : '${s['design'] ?? ''}';
    final has = fab.isNotEmpty || des.isNotEmpty;
    final title = cfg.titleFor(fabric: fab, category: '${f['category']}', design: des);
    final sub = cfg.subtitleFor(fabric: fab, category: '${f['category']}', design: des);
    final code = '${f['item_code']}';
    return Container(
      key: ValueKey('family_$code'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: Zinc.cardBox(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${f['item_name']}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.muted, fontSize: 12)),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(named ? Icons.check_circle : has ? Icons.auto_awesome_outlined : Icons.edit_note,
              size: 20, color: named ? Zinc.ok : has ? Zinc.info : Zinc.muted),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(has ? title : 'No fabric found in the name',
                  style: TextStyle(color: has ? Zinc.text : Zinc.muted, fontSize: 16, fontWeight: FontWeight.w700)),
              if (has && sub.isNotEmpty && sub != title) Text(sub, style: TextStyle(color: Zinc.text, fontSize: 13.5)),
              Text([if ('${f['supplier']}'.isNotEmpty) '${f['supplier']}', '${f['category']}'].join(' · '),
                  style: TextStyle(color: Zinc.muted, fontSize: 12)),
            ]),
          ),
        ]),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton.icon(
            key: ValueKey('edit_$code'),
            icon: const Icon(Icons.edit_outlined, size: 18),
            label: Text(named || !has ? 'Edit' : 'Change'),
            onPressed: () => _edit(f),
          ),
          if (!named && has) ...[
            const SizedBox(width: 6),
            FilledButton.icon(
              key: ValueKey('use_$code'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent, foregroundColor: Zinc.onAccent),
              icon: _busy.contains(code)
                  ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.onAccent))
                  : const Icon(Icons.check, size: 18),
              label: const Text('Use it'),
              onPressed: _busy.contains(code) ? null : () => _use(f),
            ),
          ],
        ]),
      ]),
    );
  }
}

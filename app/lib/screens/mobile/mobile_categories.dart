import 'package:flutter/material.dart';

import '../../models/settings_models.dart';
import '../../services/pos_api_service.dart';
import 'mobile_theme.dart';

/// Categories and their types, shaped by the shop (owner, 5 Dec 2026): Pants > Jeans, Plazo Jeans, Pajama…
/// Products go into the innermost one (a type, or a category with no types). Tap a row to add a type inside it,
/// rename, move or remove it. A type uses its category's sizes unless it is given its own.
class MobileCategoriesPage extends StatefulWidget {
  final PosApiService api;
  const MobileCategoriesPage({super.key, required this.api});

  @override
  State<MobileCategoriesPage> createState() => _MobileCategoriesPageState();
}

const _root = 'All Item Groups';

class _MobileCategoriesPageState extends State<MobileCategoriesPage> {
  List<CategoryModel>? _all;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final all = await widget.api.getCategoriesDetail();
      if (mounted) setState(() => (_all = all, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = _clean(e));
    }
  }

  static String _clean(Object e) => '$e'.replaceAll('PosApiException: ', '');

  Future<void> _run(Future<void> Function() job, String done) async {
    final m = ScaffoldMessenger.of(context);
    try {
      await job();
      m.showSnackBar(SnackBar(content: Text(done)));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text(_clean(e))));
    }
    await _load();
  }

  Future<String?> _ask(String title, {String initial = '', String hint = '', bool secret = false}) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const ValueKey('cat_text'),
          controller: c,
          autofocus: true,
          obscureText: secret,
          textCapitalization: TextCapitalization.words,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('cat_ok'), onPressed: () => Navigator.pop(ctx, c.text), child: const Text('OK')),
        ],
      ),
    );
  }

  Future<void> _add(String parent) async {
    final name = (await _ask(parent == _root ? 'New category' : 'New type inside $parent',
            hint: parent == _root ? 'e.g. Pants' : 'e.g. Plazo Jeans'))
        ?.trim();
    if (name == null || name.isEmpty) return;
    await _run(() => widget.api.createItemGroup(name, parent: parent), 'Added $name.');
  }

  Future<void> _rename(CategoryModel c) async {
    final name = (await _ask('Rename ${c.name}', initial: c.name))?.trim();
    if (name == null || name.isEmpty || name == c.name) return;
    await _run(() => widget.api.renameItemGroup(c.name, name), 'Renamed to $name. Its products are renamed with it.');
  }

  Future<void> _move(CategoryModel c) async {
    final all = _all ?? const [];
    final options = [_root, for (final g in all) if (g.name != c.name && !_inside(g.name, c.name)) g.name];
    final to = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Zinc.card,
      builder: (ctx) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: const EdgeInsets.all(16), child: Text('Move ${c.name} into…', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600))),
          for (final o in options)
            ListTile(title: Text(o == _root ? 'Top level (a category)' : o), onTap: () => Navigator.pop(ctx, o)),
        ]),
      ),
    );
    if (to == null || to == c.parent) return;
    await _run(() => widget.api.moveItemGroup(c.name, to), 'Moved ${c.name}.');
  }

  /// Is [name] somewhere inside [ancestor]? (a category can't move into its own type)
  bool _inside(String name, String ancestor) {
    final byName = {for (final g in _all ?? const <CategoryModel>[]) g.name: g};
    for (var p = byName[name]?.parent; p != null && p != _root; p = byName[p]?.parent) {
      if (p == ancestor) return true;
    }
    return false;
  }

  Future<void> _remove(CategoryModel c) async {
    final kids = (_all ?? const <CategoryModel>[]).where((g) => g.parent == c.name).length;
    final where = c.parent == _root ? 'no category' : c.parent;
    final pass = await _ask(
      'Remove ${c.name}?',
      hint: 'Master Control password',
      secret: true,
    );
    if (pass == null || pass.isEmpty) return;
    await _run(
      () => widget.api.deleteItemGroups([c.name], reassignTo: c.parent == _root ? null : c.parent, masterPassword: pass),
      'Removed ${c.name}.${c.productCount + kids > 0 ? ' What was inside moved to $where.' : ''}',
    );
  }

  Future<void> _menu(CategoryModel c) async {
    final a = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Zinc.card,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(c.name, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700)),
              subtitle: Text('${c.productCount} products')),
          ListTile(key: const ValueKey('cat_add_type'), leading: const Icon(Icons.add), title: const Text('Add a type inside'), onTap: () => Navigator.pop(ctx, 'add')),
          ListTile(key: const ValueKey('cat_rename'), leading: const Icon(Icons.edit_outlined), title: const Text('Rename'), onTap: () => Navigator.pop(ctx, 'rename')),
          ListTile(key: const ValueKey('cat_move'), leading: const Icon(Icons.drive_file_move_outline), title: const Text('Move'), onTap: () => Navigator.pop(ctx, 'move')),
          ListTile(key: const ValueKey('cat_remove'), leading: Icon(Icons.delete_outline, color: Zinc.error), title: Text('Remove', style: TextStyle(color: Zinc.error)),
              onTap: () => Navigator.pop(ctx, 'remove')),
        ]),
      ),
    );
    switch (a) {
      case 'add':
        await _add(c.name);
      case 'rename':
        await _rename(c);
      case 'move':
        await _move(c);
      case 'remove':
        await _remove(c);
    }
  }

  List<Widget> _branch(String parent, int depth) {
    final kids = [for (final g in _all!) if (g.parent == parent) g]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [
      for (final g in kids) ...[
        Padding(
          padding: EdgeInsets.fromLTRB(12.0 + depth * 22, 0, 12, depth == 0 ? 4 : 2),
          child: Material(
            color: depth == 0 ? Zinc.card : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
            child: ListTile(
              key: ValueKey('cat_${g.name}'),
              dense: depth > 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: Icon(depth == 0 ? Icons.folder_outlined : Icons.subdirectory_arrow_right, color: Zinc.muted, size: 20),
              title: Text(g.name, style: TextStyle(color: Zinc.text, fontWeight: depth == 0 ? FontWeight.w600 : FontWeight.w500)),
              trailing: Text('${g.productCount}', style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular)),
              onTap: () => _menu(g),
            ),
          ),
        ),
        ..._branch(g.name, depth + 1),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text('Categories')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('btn_new_category'),
        backgroundColor: Zinc.accent,
        foregroundColor: Zinc.onAccent,
        onPressed: () => _add(_root),
        icon: const Icon(Icons.add),
        label: const Text('New category'),
      ),
      body: _all == null
          ? Center(child: _error == null ? const CircularProgressIndicator() : Text(_error!, style: TextStyle(color: Zinc.error)))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.only(top: 8, bottom: 96), children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text('Tap one to add a type inside it, rename, move or remove it. Products go into the innermost one.',
                      style: TextStyle(color: Zinc.muted, fontSize: 13)),
                ),
                ..._branch(_root, 0),
              ]),
            ),
    );
  }
}

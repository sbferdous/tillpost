import 'package:flutter/material.dart';

import '../../services/app_config.dart';
import '../../services/pos_api_service.dart';
import '../../services/thermal_printer.dart';
import '../mobile/phone_account_settings.dart';
import '../mobile/phone_printer_tile.dart';

/// Settings drawn from the shop's list of options (server SCHEMA in tillpost/api/app_config.py): a new option on the
/// server shows up here with no app change. Changes wait in a draft until "Save"; the server checks them all at once.
class AppSettingsView extends StatefulWidget {
  final PosApiService apiService;
  final AppConfig? config;
  const AppSettingsView({super.key, required this.apiService, this.config});

  @override
  State<AppSettingsView> createState() => _AppSettingsViewState();
}

class _AppSettingsViewState extends State<AppSettingsView> {
  late final AppConfig _cfg = widget.config ?? AppConfig.instance;
  final Map<String, dynamic> _draft = {};
  String? _error;
  bool _saving = false, _loading = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() => (_loading = true, _error = null));
    try {
      await widget.apiService.refreshAppConfig();
    } catch (e) {
      // offline: the kept copy is shown; saving needs the shop
      if (mounted && _cfg.schema.isEmpty) setState(() => _error = 'Connect to the shop once to load the settings. ($e)');
    }
    if (mounted) setState(() => _loading = false);
  }

  dynamic _value(String key) => _draft.containsKey(key) ? _draft[key] : _cfg.values[key];

  void _set(String key, dynamic v) => setState(() {
        _error = null;
        if (_sameAs(_cfg.values[key], v)) {
          _draft.remove(key);
        } else {
          _draft[key] = v;
        }
      });

  static bool _sameAs(dynamic a, dynamic b) => a is List && b is List ? a.join('\u0000') == b.join('\u0000') : a == b;

  Future<void> _save() async {
    setState(() => (_saving = true, _error = null));
    try {
      await widget.apiService.saveAppConfig(Map.of(_draft));
      if (!mounted) return;
      setState(() => _draft.clear());
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. Every phone and PC gets it on its next check.')));
    } catch (e) {
      if (mounted) setState(() => _error = e is PosApiException ? e.message : '$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _label(Map<String, dynamic> s, String option) => ((s['option_labels'] as Map?) ?? {})[option]?.toString() ?? option;

  Widget _tile(Map<String, dynamic> s) {
    final key = s['key'].toString();
    final label = s['label'].toString();
    final help = s['help']?.toString();
    final v = _value(key);
    final changed = _draft.containsKey(key);
    final title = Text(label, style: TextStyle(fontWeight: changed ? FontWeight.bold : FontWeight.normal));
    final sub = help == null ? null : Text(help);
    switch (s['type']) {
      case 'bool':
        return SwitchListTile(key: ValueKey('set_$key'), title: title, subtitle: sub, value: v == true, onChanged: (b) => _set(key, b));
      case 'int':
        final n = (v as num?)?.toInt() ?? 0;
        final min = (s['min'] as num?)?.toInt(), max = (s['max'] as num?)?.toInt();
        return ListTile(
          key: ValueKey('set_$key'),
          title: title,
          subtitle: sub,
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              tooltip: 'Less',
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: min != null && n <= min ? null : () => _set(key, n - 1),
            ),
            Text('$n', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, fontFeatures: [FontFeature.tabularFigures()])),
            IconButton(
              tooltip: 'More',
              icon: const Icon(Icons.add_circle_outline),
              onPressed: max != null && n >= max ? null : () => _set(key, n + 1),
            ),
          ]),
        );
      case 'choice':
        final options = [for (final o in s['options'] as List) o.toString()];
        return Padding(
          key: ValueKey('set_$key'),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            title,
            if (sub != null) DefaultTextStyle.merge(style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12), child: sub),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: [for (final o in options) ButtonSegment(value: o, label: Text(_label(s, o)))],
              selected: {if (options.contains(v)) v as String},
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              onSelectionChanged: (sel) => sel.isEmpty ? null : _set(key, sel.first),
            ),
          ]),
        );
      case 'multi_order':
        final chosen = [for (final x in (v as List? ?? [])) x.toString()];
        return ListTile(
          key: ValueKey('set_$key'),
          title: title,
          subtitle: Text(chosen.map((o) => _label(s, o)).join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final picked = await Navigator.of(context).push<List<String>>(MaterialPageRoute(
              builder: (_) => _OrderPicker(
                setting: s,
                chosen: chosen,
                labelOf: (o) => _label(s, o),
                detailOf: key == 'sales.payment_modes' ? (o) => _cfg.paymentAccounts[o] ?? '' : null,
              ),
            ));
            if (picked != null) _set(key, picked);
          },
        );
      case 'list':
        final items = [for (final x in (v as List? ?? [])) x.toString()];
        return ListTile(
          key: ValueKey('set_$key'),
          title: title,
          subtitle: Text('${items.length}: ${items.join(' · ')}', maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final edited = await Navigator.of(context).push<List<String>>(
                MaterialPageRoute(builder: (_) => _ListEditor(title: label, help: help ?? '', items: items)));
            if (edited != null) _set(key, edited);
          },
        );
      default: // text, pattern
        return ListTile(
          key: ValueKey('set_$key'),
          title: title,
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextFormField(initialValue: v?.toString() ?? '', onChanged: (t) => _set(key, t)),
            if (sub != null) Padding(padding: const EdgeInsets.only(top: 4), child: sub),
          ]),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _cfg,
      builder: (context, _) {
        final groups = <String, List<Map<String, dynamic>>>{};
        for (final s in _cfg.schema) {
          groups.putIfAbsent(s['group']?.toString() ?? 'Other', () => []).add(s);
        }
        final scheme = Theme.of(context).colorScheme;
        return Column(children: [
          if (_loading) const LinearProgressIndicator(minHeight: 2),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _reload,
              child: ListView(padding: const EdgeInsets.only(bottom: 120), children: [
                if (_error != null)
                  Padding(
                    key: const ValueKey('settings_error'),
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!, style: TextStyle(color: scheme.error)),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: Text('Theme (this phone)', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.bold, letterSpacing: .4)),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: SegmentedButton<String>(
                    key: const ValueKey('device_theme'),
                    segments: const [
                      ButtonSegment(value: '', icon: Icon(Icons.brightness_auto_outlined), label: Text('System')),
                      ButtonSegment(value: 'light', icon: Icon(Icons.light_mode_outlined), label: Text('Light')),
                      ButtonSegment(value: 'dark', icon: Icon(Icons.dark_mode_outlined), label: Text('Dark')),
                    ],
                    selected: {_cfg.deviceTheme},
                    showSelectedIcon: false,
                    onSelectionChanged: (sel) => _cfg.deviceTheme = sel.first, // saved on this phone at once, no Save needed
                  ),
                ),
                PhoneAccountSettings(api: widget.apiService),
                if (ThermalPrinter.supported) PhonePrinterTile(api: widget.apiService),
                for (final g in groups.entries) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
                    child: Text(g.key, style: TextStyle(color: scheme.primary, fontWeight: FontWeight.bold, letterSpacing: .4)),
                  ),
                  for (final s in g.value) _tile(s),
                ],
                if (_cfg.updated.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Last changed ${_cfg.updated}', style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
                  ),
              ]),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            child: _draft.isEmpty
                ? const SizedBox(width: double.infinity)
                : SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      child: Row(children: [
                        TextButton(onPressed: _saving ? null : () => setState(_draft.clear), child: const Text('Undo')),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton(
                            key: const ValueKey('settings_save'),
                            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                            onPressed: _saving ? null : _save,
                            child: Text(_saving ? 'Saving…' : 'Save ${_draft.length} change${_draft.length == 1 ? '' : 's'}'),
                          ),
                        ),
                      ]),
                    ),
                  ),
          ),
        ]);
      },
    );
  }
}

/// Tick and drag: which options, in which order. Options the setting requires stay ticked.
class _OrderPicker extends StatefulWidget {
  final Map<String, dynamic> setting;
  final List<String> chosen;
  final String Function(String) labelOf;
  final String Function(String)? detailOf;
  const _OrderPicker({required this.setting, required this.chosen, required this.labelOf, this.detailOf});

  @override
  State<_OrderPicker> createState() => _OrderPickerState();
}

class _OrderPickerState extends State<_OrderPicker> {
  late final List<String> _order = [
    ...widget.chosen,
    for (final o in widget.setting['options'] as List) if (!widget.chosen.contains(o.toString())) o.toString(),
  ];
  late final Set<String> _on = {...widget.chosen};
  late final Set<String> _required = {for (final r in (widget.setting['required'] as List? ?? [])) r.toString()};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.setting['label'].toString()), actions: [
        TextButton(
          key: const ValueKey('order_done'),
          onPressed: _on.isEmpty ? null : () => Navigator.pop(context, [for (final o in _order) if (_on.contains(o)) o]),
          child: const Text('Done'),
        ),
      ]),
      body: ReorderableListView(
        onReorderItem: (from, to) => setState(() => _order.insert(to, _order.removeAt(from))),
        children: [
          for (final o in _order)
            CheckboxListTile(
              key: ValueKey('opt_$o'),
              value: _on.contains(o),
              title: Text(widget.labelOf(o)),
              subtitle: widget.detailOf == null || widget.detailOf!(o).isEmpty ? null : Text('Money goes to ${widget.detailOf!(o)}'),
              secondary: const Icon(Icons.drag_handle),
              onChanged: _required.contains(o) ? null : (b) => setState(() => b == true ? _on.add(o) : _on.remove(o)),
            ),
        ],
      ),
    );
  }
}

/// A list the shop types itself (fabrics...): add, remove, drag to order. Returns the new list on Done.
class _ListEditor extends StatefulWidget {
  final String title, help;
  final List<String> items;
  const _ListEditor({required this.title, required this.help, required this.items});

  @override
  State<_ListEditor> createState() => _ListEditorState();
}

class _ListEditorState extends State<_ListEditor> {
  late final _items = [...widget.items];
  final _add = TextEditingController();

  @override
  void dispose() {
    _add.dispose();
    super.dispose();
  }

  void _addOne() {
    final t = _add.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (t.isEmpty) return;
    if (!_items.any((x) => x.toLowerCase() == t.toLowerCase())) setState(() => _items.add(t));
    _add.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.title), actions: [
        TextButton(key: const ValueKey('list_done'), onPressed: () => Navigator.pop(context, _items), child: const Text('Done')),
      ]),
      body: Column(children: [
        if (widget.help.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 0), child: Text(widget.help)),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const ValueKey('list_add_field'),
                controller: _add,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(hintText: 'Add one', isDense: true),
                onSubmitted: (_) => _addOne(),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(key: const ValueKey('list_add'), onPressed: _addOne, child: const Text('Add')),
          ]),
        ),
        Expanded(
          child: ReorderableListView(
            onReorderItem: (a, b) => setState(() => _items.insert(b, _items.removeAt(a))),
            children: [
              for (final (i, x) in _items.indexed)
                ListTile(
                  key: ValueKey('list_item_$x'),
                  title: Text(x),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: 'Remove $x', icon: const Icon(Icons.close), onPressed: () => setState(() => _items.removeAt(i))),
                    const SizedBox(width: 24), // room for the drag handle
                  ]),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

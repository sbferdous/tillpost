import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/pos_api_service.dart';
import 'mobile/mobile_theme.dart';
import 'product_web_screen.dart';
import 'web_page_words.dart';
import 'studio/studio_picture.dart';

/// Picks one picture from the phone's gallery or the PC's files; tests replace it.
typedef PickWebPicture = Future<Uint8List?> Function();

Future<Uint8List?> _pickPicture() async {
  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
  return f?.readAsBytes();
}

/// The website's admin, inside the POS: page words, collections, products on the website and messages.
/// Everything is kept in the POS and goes to the website with the shop's sync job (every 2 minutes, or "Send now").
class WebsiteAdminScreen extends StatefulWidget {
  final PosApiService api;
  final PickWebPicture pickPicture;
  const WebsiteAdminScreen({super.key, required this.api, this.pickPicture = _pickPicture});

  @override
  State<WebsiteAdminScreen> createState() => _WebsiteAdminScreenState();
}

class _WebsiteAdminScreenState extends State<WebsiteAdminScreen> {
  Map<String, dynamic>? _status;
  String _tab = 'pages';

  @override
  void initState() {
    super.initState();
    _loadStatus();
  }

  Future<void> _loadStatus() async {
    try {
      final st = await widget.api.getWebStatus();
      if (mounted) setState(() => _status = st);
    } catch (_) {}
  }

  Future<void> _sendNow() async {
    try {
      await widget.api.publishWebsiteNow();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Sending to the website now. It shows online in a minute.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    await Future<void>.delayed(const Duration(seconds: 3));
    await _loadStatus();
  }

  String _ago(String at) {
    final t = DateTime.tryParse(at);
    if (t == null) return 'never';
    final m = DateTime.now().difference(t).inMinutes;
    return m < 1 ? 'just now' : m < 60 ? '$m min ago' : m < 1440 ? '${m ~/ 60} h ago' : '${m ~/ 1440} days ago';
  }

  Widget _statusBar() {
    final st = _status;
    if (st == null) return const SizedBox.shrink();
    final linked = st['linked'] == true;
    final errors = (st['errors'] as List? ?? const []);
    final last = [st['catalog_at'], st['content_at']].map((x) => '${x ?? ''}').where((x) => x.isNotEmpty).toList()..sort();
    return Container(
      key: const ValueKey('web_status'),
      color: linked ? Zinc.card : const Color(0x33F59E0B),
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      child: Row(children: [
        Icon(linked ? (errors.isEmpty ? Icons.cloud_done_outlined : Icons.cloud_off_outlined) : Icons.link_off,
            size: 18, color: linked ? (errors.isEmpty ? Zinc.ok : Zinc.warn) : Zinc.warn),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            !linked
                ? 'The website link is off. Changes are kept here and go out once the shop is linked to the website.'
                : errors.isNotEmpty
                    ? 'Last problem sending: ${(errors.first as Map)['what']} (${_ago('${(errors.first as Map)['at']}')}). It is retried every 2 minutes.'
                    : 'Changes go out every 2 minutes. Last sent ${last.isEmpty ? 'never' : _ago(last.last)}.',
            style: TextStyle(color: Zinc.text, fontSize: 12),
          ),
        ),
        if (linked) TextButton(key: const ValueKey('web_send_now'), onPressed: _sendNow, child: const Text('Send now')),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final newMessages = (_status?['new_messages'] as num?) ?? 0;
    return Material(
      color: Zinc.canvas,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _statusBar(),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: SegmentedButton<String>(
            key: const ValueKey('web_tabs'),
            showSelectedIcon: false,
            segments: [
              const ButtonSegment(value: 'pages', icon: Icon(Icons.article_outlined), label: Text('Pages')),
              const ButtonSegment(value: 'collections', icon: Icon(Icons.collections_bookmark_outlined), label: Text('Collections')),
              const ButtonSegment(value: 'products', icon: Icon(Icons.checkroom_outlined), label: Text('Products')),
              ButtonSegment(value: 'messages', icon: const Icon(Icons.mail_outline), label: Text(newMessages > 0 ? 'Messages · $newMessages' : 'Messages')),
            ],
            selected: {_tab},
            onSelectionChanged: (s) => setState(() => _tab = s.first),
          ),
        ),
        Expanded(
          child: switch (_tab) {
            'pages' => _PagesTab(api: widget.api, sections: ((_status?['sections'] as List?) ?? const []).cast<Map>(), pickPicture: widget.pickPicture),
            'collections' => _CollectionsTab(api: widget.api),
            'products' => _ProductsTab(api: widget.api),
            _ => _MessagesTab(api: widget.api, onChanged: _loadStatus),
          },
        ),
      ]),
    );
  }
}

/// The page sections the website has (home, story, shop details…). Words come from the website's own starting words.
class _PagesTab extends StatelessWidget {
  final PosApiService api;
  final List<Map> sections;
  final PickWebPicture pickPicture;
  const _PagesTab({required this.api, required this.sections, required this.pickPicture});

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('The website\'s pages appear here after the shop is linked to the website the first time. '
              'Then every word and photo on every page can be changed here.', textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
        ),
      );
    }
    return ListView.separated(
      itemCount: sections.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: Zinc.border),
      itemBuilder: (_, i) {
        final s = sections[i];
        return ListTile(
          key: ValueKey('web_page_${s['key']}'),
          title: Text('${s['title'] ?? s['key']}', style: TextStyle(color: Zinc.text)),
          subtitle: '${s['help'] ?? ''}'.isEmpty ? null : Text('${s['help']}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          trailing: Icon(Icons.chevron_right, color: Zinc.muted),
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => PageWordsScreen(api: api, section: '${s['key']}', title: '${s['title'] ?? s['key']}', pickPicture: pickPicture))),
        );
      },
    );
  }
}

/// Products switched on for the website; each opens its Website page (photos, words, collection, featured…).
class _ProductsTab extends StatefulWidget {
  final PosApiService api;
  const _ProductsTab({required this.api});
  @override
  State<_ProductsTab> createState() => _ProductsTabState();
}

class _ProductsTabState extends State<_ProductsTab> {
  List<Map<String, dynamic>>? _list;
  String? _error;
  final _search = TextEditingController();

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final l = await widget.api.getShootList(filter: _search.text.trim().isEmpty ? 'on_website' : 'all', search: _search.text.trim(), limit: 200);
      if (mounted) setState(() => (_list = l, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: TextField(
          key: const ValueKey('web_products_search'),
          controller: _search,
          style: TextStyle(color: Zinc.text),
          decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Find any product to put it online'),
          onSubmitted: (_) => _reload(),
        ),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: Zinc.error))),
      Expanded(
        child: list == null
            ? Center(child: CircularProgressIndicator(color: Zinc.accent))
            : list.isEmpty
                ? Center(child: Text('No product is on the website yet. Search for one above.', style: TextStyle(color: Zinc.muted)))
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => Divider(height: 1, color: Zinc.border),
                    itemBuilder: (_, i) {
                      final p = list[i];
                      final cover = '${p['cover_photo'] ?? ''}';
                      return ListTile(
                        key: ValueKey('web_product_${p['product']}'),
                        leading: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: cover.isEmpty
                              ? Container(width: 40, height: 50, color: Zinc.raised, child: Icon(Icons.image_not_supported_outlined, color: Zinc.muted, size: 18))
                              : StudioPicture(api: widget.api, kind: 'photo', id: cover, width: 40, height: 50),
                        ),
                        title: Text('${p['name']}', style: TextStyle(color: Zinc.text)),
                        subtitle: Text('${p['category'] ?? ''} · ${p['photos'] ?? 0} photos', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                        trailing: Icon(Icons.chevron_right, color: Zinc.muted),
                        onTap: () async {
                          await openProductWeb(context, widget.api, '${p['product']}', '${p['name']}');
                          await _reload();
                        },
                      );
                    },
                  ),
      ),
    ]);
  }
}

/// Contact-form messages from the website.
class _MessagesTab extends StatefulWidget {
  final PosApiService api;
  final VoidCallback onChanged;
  const _MessagesTab({required this.api, required this.onChanged});
  @override
  State<_MessagesTab> createState() => _MessagesTabState();
}

class _MessagesTabState extends State<_MessagesTab> {
  List<Map<String, dynamic>>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run(widget.api.getWebMessages);
  }

  Future<void> _run(Future<List<Map<String, dynamic>>> Function() call) async {
    try {
      final l = await call();
      if (mounted) setState(() => (_list = l, _error = null));
      widget.onChanged();
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    if (list == null) {
      return Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : Text(_error!, style: TextStyle(color: Zinc.error)));
    }
    if (list.isEmpty) {
      return Center(child: Text('No messages from the website yet.', style: TextStyle(color: Zinc.muted)));
    }
    return ListView.separated(
      itemCount: list.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: Zinc.border),
      itemBuilder: (_, i) {
        final m = list[i];
        final isNew = m['status'] == 'new';
        return ListTile(
          key: ValueKey('web_message_${m['msg_id']}'),
          title: Text('${m['sender_name']} · ${m['phone']}', style: TextStyle(color: Zinc.text, fontWeight: isNew ? FontWeight.bold : FontWeight.normal)),
          subtitle: SelectableText(
            [
              '${m['message']}',
              if ('${m['product'] ?? ''}'.isNotEmpty) 'About: ${m['product']}',
              '${'${m['received_at']}'.split('.').first}${isNew ? '' : ' · answered'}',
            ].join('\n'),
            style: TextStyle(color: Zinc.muted, fontSize: 12),
          ),
          isThreeLine: true,
          trailing: PopupMenuButton<String>(
            onSelected: (st) => _run(() => widget.api.setWebMessage('${m['msg_id']}', st)),
            itemBuilder: (_) => [
              if (isNew) const PopupMenuItem(value: 'answered', child: Text('Mark answered')),
              if (!isNew) const PopupMenuItem(value: 'new', child: Text('Mark not answered')),
              const PopupMenuItem(value: 'deleted', child: Text('Delete')),
            ],
          ),
        );
      },
    );
  }
}

class _CollectionsTab extends StatefulWidget {
  final PosApiService api;
  const _CollectionsTab({required this.api});

  @override
  State<_CollectionsTab> createState() => _CollectionsTabState();
}

class _CollectionsTabState extends State<_CollectionsTab> {

  List<Map<String, dynamic>>? _list;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final l = await widget.api.getWebCollections();
      if (mounted) setState(() => (_list = l, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _edit(Map<String, dynamic>? c) async {
    final saved = await Navigator.of(context).push<List<Map<String, dynamic>>>(
        MaterialPageRoute(builder: (_) => CollectionEditScreen(api: widget.api, collection: c)));
    if (saved != null && mounted) setState(() => _list = saved);
  }

  @override
  Widget build(BuildContext context) {
    final list = _list;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
        child: Row(children: [
          Expanded(
            child: Text('Collections', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 16)),
          ),
          FilledButton.icon(
            key: const ValueKey('web_collection_add'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
            onPressed: () => _edit(null),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('New'),
          ),
        ]),
      ),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 16),
        child: Text('Put a product in a collection on its Website page. Changes show online within a few minutes.',
            style: TextStyle(color: Zinc.muted, fontSize: 12)),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: TextStyle(color: Zinc.error))),
      Expanded(
        child: list == null
            ? Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : const SizedBox.shrink())
            : list.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('No collections yet. The website\'s own collections are brought over the first time the shop syncs, or add one here.',
                          textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView.separated(
                      itemCount: list.length,
                      separatorBuilder: (_, _) => Divider(height: 1, color: Zinc.border),
                      itemBuilder: (_, i) {
                        final c = list[i];
                        final n = c['products'] as num? ?? 0;
                        return ListTile(
                          key: ValueKey('web_collection_${c['slug']}'),
                          title: Text('${c['name_en']}${'${c['name_bn'] ?? ''}'.isEmpty ? '' : ' · ${c['name_bn']}'}',
                              style: TextStyle(color: c['visible'] == true ? Zinc.text : Zinc.muted)),
                          subtitle: Text('${c['visible'] == true ? '' : 'Hidden · '}$n product${n == 1 ? '' : 's'} · /${c['slug']}',
                              style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular)),
                          trailing: Icon(Icons.chevron_right, color: Zinc.muted),
                          onTap: () => _edit(c),
                        );
                      },
                    ),
                  ),
      ),
    ]);
  }
}

/// One collection: English and Bangla side by side. Returns the new list after saving or deleting.
class CollectionEditScreen extends StatefulWidget {
  final PosApiService api;
  final Map<String, dynamic>? collection; // null = new
  const CollectionEditScreen({super.key, required this.api, this.collection});

  @override
  State<CollectionEditScreen> createState() => _CollectionEditScreenState();
}

class _CollectionEditScreenState extends State<CollectionEditScreen> {
  static const _texts = ['name_en', 'name_bn', 'line_en', 'line_bn', 'specs_en', 'specs_bn', 'alt_en', 'alt_bn', 'sort'];
  late final Map<String, TextEditingController> _c = {
    for (final k in _texts) k: TextEditingController(text: '${widget.collection?[k] ?? ''}' == '0' && k == 'sort' ? '' : '${widget.collection?[k] ?? ''}'),
  };
  late String _kind = '${widget.collection?['kind'] ?? 'clothing'}';
  late bool _visible = widget.collection?['visible'] != false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save({bool delete = false}) async {
    setState(() => (_busy = true, _error = null));
    try {
      final list = await widget.api.saveWebCollection(delete
          ? {'slug': widget.collection!['slug'], 'delete': true}
          : {
              'slug': ?widget.collection?['slug'],
              for (final k in _texts) k: k == 'sort' ? (int.tryParse(_c[k]!.text.trim()) ?? 0) : _c[k]!.text.trim(),
              'kind': _kind,
              'visible': _visible,
            });
      if (mounted) Navigator.of(context).pop(list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _pair(String label, String en, String bn, {int lines = 1}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final (k, l) in [(en, label), (bn, '$label (বাংলা)')]) ...[
            Expanded(
              child: TextField(
                key: ValueKey('web_collection_$k'),
                controller: _c[k],
                maxLines: lines,
                style: TextStyle(color: Zinc.text),
                decoration: InputDecoration(labelText: l),
              ),
            ),
            if (k == en) const SizedBox(width: 12),
          ],
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final existing = widget.collection != null;
    final used = (widget.collection?['products'] as num? ?? 0) > 0;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        title: Text(existing ? '${widget.collection!['name_en']}' : 'New collection'),
        actions: [
          if (existing)
            IconButton(
              key: const ValueKey('web_collection_delete'),
              tooltip: used ? 'Products are in it: hide it instead' : 'Delete',
              onPressed: _busy || used ? null : () => _save(delete: true),
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_busy) LinearProgressIndicator(color: Zinc.accent, minHeight: 2),
        _pair('Name', 'name_en', 'name_bn'),
        _pair('Line under the name', 'line_en', 'line_bn', lines: 2),
        _pair('Details', 'specs_en', 'specs_bn', lines: 3),
        _pair('Picture description', 'alt_en', 'alt_bn'),
        Row(children: [
          SegmentedButton<String>(
            key: const ValueKey('web_collection_kind'),
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: 'saree', label: Text('Sarees')), ButtonSegment(value: 'clothing', label: Text('Clothing'))],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 90,
            child: TextField(
              key: const ValueKey('web_collection_sort'),
              controller: _c['sort'],
              keyboardType: TextInputType.number,
              style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
              decoration: const InputDecoration(labelText: 'Order'),
            ),
          ),
        ]),
        SwitchListTile(
          key: const ValueKey('web_collection_visible'),
          contentPadding: EdgeInsets.zero,
          activeThumbColor: Zinc.accent,
          title: Text('Show on the website', style: TextStyle(color: Zinc.text)),
          value: _visible,
          onChanged: (v) => setState(() => _visible = v),
        ),
        if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: TextStyle(color: Zinc.error))),
        FilledButton(
          key: const ValueKey('web_collection_save'),
          style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(44)),
          onPressed: _busy ? null : () => _save(),
          child: const Text('Save'),
        ),
      ]),
    );
  }
}

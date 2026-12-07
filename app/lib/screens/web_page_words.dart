import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/pos_api_service.dart';
import 'mobile/mobile_theme.dart';
import 'studio/studio_picture.dart';

/// Every word and photo of one website page, English and Bangla side by side. The form is drawn from the
/// website's own words (like the website's old /admin), so a field the website adds later shows up here by itself.
class PageWordsScreen extends StatefulWidget {
  final PosApiService api;
  final String section, title;
  final Future<Uint8List?> Function() pickPicture;
  const PageWordsScreen({super.key, required this.api, required this.section, required this.title, required this.pickPicture});

  @override
  State<PageWordsScreen> createState() => _PageWordsScreenState();
}

/// Plain words for the website's field names (same wording as the website's admin page).
const _labels = {
  'seo': 'Google and link previews', 'title': 'Title', 'description': 'Description', 'eyebrow': 'Small label above the heading',
  'h1': 'Main heading', 'h': 'Heading', 'lead': 'Intro text', 'text': 'Text', 'p': 'Text', 'link': 'Link words', 'btn': 'Button words',
  'btn2': 'Second button', 'img': 'Photo', 'hero_img': 'Main photo', 'hero_img2': 'Small photo', 'card_img': 'Photo beside the visit card',
  'chip': 'Floating label on the photo', 'coll': 'Collections section', 'new': '"New in" section', 'why_head': '"Why buy from us" heading',
  'why': '"Why buy from us" cards', 'story': 'The dark story panel', 'craft_head': 'Craft section heading', 'craft': 'Craft steps',
  'visit': 'Visit section', 'trust': 'Small facts under the buttons', 'icon': 'Icon', 'announce': 'Top announcement (one per line)',
  'address': 'Street address', 'town': 'Town', 'hours': 'Opening hours', 'days': 'Days', 'time': 'Hours', 'pay': 'Ways to pay (one per line)',
  'tagline': 'Footer line', 'marquee': 'Scrolling collection names (one per line)', 'wa_hello': 'WhatsApp greeting', 'band': '"Not in Demo Town?" band',
  'phone': 'Phone', 'whatsapp': 'WhatsApp number', 'email': 'Email', 'maps_url': 'Google Maps link', 'facebook': 'Facebook page link',
  'instagram': 'Instagram page link', 'proprietor': 'Proprietor', 'price_note': '"How prices work" note', 'empty': 'Text on an empty collection',
  'label': 'Label', 'big': 'Big number', 'map_btn': 'Map button words', 'form_h': 'Form heading', 'form_p': 'Form intro', 'form': 'Form words',
  'name': 'Name label', 'message': 'Message label', 'button': 'Send button', 'sections': 'Sections', 'id': 'Link name (no spaces)',
  'alt': 'Photo description (for blind visitors and Google)',
};
String _label(String k) => _labels[k] ?? (k.isEmpty ? k : '${k[0].toUpperCase()}${k.substring(1).replaceAll('_', ' ')}');
const _long = {'text', 'p', 'lead', 'description', 'tagline', 'form_p', 'empty'};
bool _isImage(Object? v) => v is Map && v.containsKey('src') && v.containsKey('alt');
dynamic _copy(Object? v) => v == null ? null : jsonDecode(jsonEncode(v));

/// An empty item shaped like [model] (for "Add one more").
dynamic _blank(Object? model) => switch (model) {
      Map m => {for (final e in m.entries) e.key: e.key == 'icon' || e.key == 'src' ? e.value : _blank(e.value)},
      List _ => <dynamic>[],
      num _ => 0,
      _ => '',
    };

class _PageWordsScreenState extends State<PageWordsScreen> {
  dynamic _en, _bn;
  bool _shared = false, _busy = false, _dirty = false;
  List<String> _icons = const [];
  Map<String, dynamic> _previews = {};
  String? _error;
  int _rev = 0; // bumped when items are added/removed or a page is reloaded, so text fields start fresh

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _take(Map<String, dynamic> d) {
    _en = _copy(d['en']);
    _shared = d['bn'] == null;
    _bn = _shared ? null : _copy(d['bn']);
    _icons = [for (final i in (d['icons'] as List? ?? const [])) '$i'];
    _previews = Map<String, dynamic>.from(d['previews'] as Map? ?? const {});
    _rev++;
    _dirty = false;
  }

  Future<void> _load() async {
    try {
      final d = await widget.api.getWebContent(widget.section);
      if (mounted) {
        setState(() {
          _take(d);
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _save() async {
    setState(() => (_busy = true, _error = null));
    try {
      final d = await widget.api.saveWebContent(widget.section, _en as Object, _shared ? null : _bn as Object?);
      if (!mounted) return;
      setState(() => _take(d));
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved. It shows on the website within a few minutes.')));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePicture(Map en, Map? bn) async {
    final bytes = await widget.pickPicture();
    if (bytes == null) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.addWebPicture(bytes: bytes);
      setState(() {
        en['src'] = r['ref'];
        bn?['src'] = r['ref'];
        _previews['${r['ref']}'] = r['preview'];
        _dirty = true;
      });
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- the form

  Widget _text(String path, String label, Object? value, void Function(String) set, {bool long = false}) => Expanded(
        child: TextFormField(
          key: ValueKey('w$_rev:$path'),
          initialValue: '${value ?? ''}',
          minLines: 1,
          maxLines: long ? 5 : 2,
          style: TextStyle(color: Zinc.text),
          decoration: InputDecoration(labelText: label, isDense: true),
          onChanged: (v) {
            set(v);
            if (!_dirty) setState(() => _dirty = true);
          },
        ),
      );

  Widget _row(List<Widget> children) =>
      Padding(padding: const EdgeInsets.only(bottom: 10), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: children));

  /// One value: [en] / [bn] are the containers (Map or List) holding it under [key].
  Widget _field(String path, Object key, dynamic enParent, dynamic bnParent) {
    final enV = enParent[key];
    var bnV = bnParent?[key];
    final name = key is int ? 'Item ${key + 1}' : _label('$key');

    if (_isImage(enV)) {
      if (bnParent != null && !_isImage(bnV)) bnParent[key] = bnV = _copy(enV);
      final p = Map<String, dynamic>.from(_previews['${enV['src']}'] as Map? ?? const {});
      final pic = p['photo_id'] != null
          ? StudioPicture(api: widget.api, kind: 'photo', id: '${p['photo_id']}', width: 96, height: 120)
          : p['url'] != null
              ? Image.network('${p['url']}', width: 96, height: 120, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(width: 96, height: 120, color: Zinc.raised, child: Icon(Icons.image_outlined, color: Zinc.muted)))
              : Container(width: 96, height: 120, color: Zinc.raised, child: Icon(Icons.image_outlined, color: Zinc.muted));
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(name, style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 4),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              key: ValueKey('web_pic_$path'),
              onTap: _busy ? null : () => _changePicture(enV as Map, bnV as Map?),
              child: Stack(children: [
                ClipRRect(borderRadius: BorderRadius.circular(8), child: pic),
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                    child: Icon(Icons.edit, size: 14, color: Zinc.text),
                  ),
                ),
              ]),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(children: [
                _row([_text('$path.alt.en', 'EN · ${_label('alt')}', enV['alt'], (v) => enV['alt'] = v)]),
                if (bnV != null) _row([_text('$path.alt.bn', 'বাংলা · ছবির বিবরণ', bnV['alt'], (v) => bnV['alt'] = v)]),
              ]),
            ),
          ]),
        ]),
      );
    }

    if (enV is List && enV.every((x) => x is String)) {
      String lines(List v) => v.join('\n');
      List<String> split(String v) => v.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
      return _row([
        _text('$path.en', '$name · EN', lines(enV), (v) => enParent[key] = split(v), long: true),
        if (bnParent != null) ...[
          const SizedBox(width: 12),
          _text('$path.bn', 'বাংলা', lines((bnV as List?) ?? const []), (v) => bnParent[key] = split(v), long: true),
        ],
      ]);
    }

    if (enV is List) {
      if (bnParent != null && bnV is! List) bnParent[key] = bnV = _copy(enV);
      return _group(name, [
        for (var i = 0; i < enV.length; i++)
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
            decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(8)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('${i + 1}', style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular)),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    enV.removeAt(i);
                    if (bnV is List && bnV.length > i) bnV.removeAt(i);
                    _rev++;
                    _dirty = true;
                  }),
                  child: const Text('Remove'),
                ),
              ]),
              ..._children('$path.$i', enV[i], (bnV is List && i < bnV.length) ? bnV[i] : null, enV, bnV, i),
            ]),
          ),
        TextButton.icon(
          key: ValueKey('web_add_$path'),
          onPressed: () => setState(() {
            final item = enV.isEmpty ? '' : _blank(enV.last);
            enV.add(item);
            if (bnV is List) bnV.add(_copy(item));
            _rev++;
            _dirty = true;
          }),
          icon: const Icon(Icons.add),
          label: const Text('Add one more'),
        ),
      ]);
    }

    if (enV is Map) {
      if (bnParent != null && bnV is! Map) bnParent[key] = bnV = _copy(enV);
      return _group(name, [for (final k in enV.keys.toList()) _field('$path.$k', k, enV, bnV)]);
    }

    if (key == 'icon' && _icons.isNotEmpty) {
      return _row([
        Text('$name  ', style: TextStyle(color: Zinc.muted)),
        DropdownButton<String>(
          value: _icons.contains('$enV') ? '$enV' : null,
          dropdownColor: Zinc.card,
          items: [for (final i in _icons) DropdownMenuItem(value: i, child: Text(i))],
          onChanged: (v) => setState(() {
            enParent[key] = v;
            if (bnParent != null) bnParent[key] = v;
            _dirty = true;
          }),
        ),
      ]);
    }

    final long = _long.contains('$key') || '${enV ?? ''}'.length > 70;
    return _row([
      _text('$path.en', bnParent == null ? name : '$name · EN', enV, (v) => enParent[key] = v, long: long),
      if (bnParent != null) ...[
        const SizedBox(width: 12),
        _text('$path.bn', 'বাংলা', bnV, (v) => bnParent[key] = v, long: long),
      ],
    ]);
  }

  /// The fields inside one list item (a Map), or the item itself when it is plain words.
  List<Widget> _children(String path, dynamic en, dynamic bn, List enList, dynamic bnList, int i) {
    if (en is Map) {
      if (bnList is List && bn is! Map) {
        while (bnList.length <= i) {
          bnList.add(_copy(en));
        }
        bn = bnList[i] = bnList[i] is Map ? bnList[i] : _copy(en);
      }
      return [for (final k in en.keys.toList()) _field('$path.$k', k, en, bn)];
    }
    return [_field(path, i, enList, bnList is List ? bnList : null)];
  }

  Widget _group(String title, List<Widget> children) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        decoration: BoxDecoration(color: Zinc.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: Zinc.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...children,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final en = _en;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Leave without saving?'),
            content: const Text('Your changes on this page are not saved yet.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep editing')),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
            ],
          ),
        );
        if (leave == true && context.mounted) {
          setState(() => _dirty = false); // canPop flips on the rebuild, so pop on the next frame
          WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? Navigator.pop(context) : null);
        }
      },
      child: Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(title: Text(widget.title)),
      body: en is! Map
          ? Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: TextStyle(color: Zinc.error))))
          : Column(children: [
              if (_busy) LinearProgressIndicator(color: Zinc.accent, minHeight: 2),
              Expanded(
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  for (final k in en.keys.toList()) _field('${widget.section}.$k', k, en, _bn),
                ]),
              ),
              if (_error != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(_error!, style: TextStyle(color: Zinc.error))),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: FilledButton(
                    key: const ValueKey('web_page_save'),
                    style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(46)),
                    onPressed: _busy || !_dirty ? null : _save,
                    child: Text(_dirty ? 'Save this page' : 'No changes'),
                  ),
                ),
              ),
            ]),
      ),
    );
  }
}

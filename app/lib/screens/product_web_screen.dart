import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/pos_api_service.dart';
import 'mobile/mobile_theme.dart';
import '../services/studio_queue.dart';
import 'studio/studio_camera_screen.dart';
import 'studio/studio_picture.dart';

/// Picks one picture; [camera] = take a new one (phones only). Tests replace it.
typedef PickPhoto = Future<Uint8List?> Function(bool camera);

Future<Uint8List?> _pickPhoto(bool camera) async {
  // The server shrinks every photo anyway; shrinking here too saves the phone's upload.
  final f = await ImagePicker()
      .pickImage(source: camera ? ImageSource.camera : ImageSource.gallery, maxWidth: 1600, maxHeight: 1600, imageQuality: 85);
  return f?.readAsBytes();
}

/// What one product shows on the website: the switch, its photos and its description.
/// Works from any size/colour of the product; the server stores it on the product itself.
Future<void> openProductWeb(BuildContext context, PosApiService api, String itemCode, String name) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProductWebScreen(apiService: api, itemCode: itemCode, name: name)));

class ProductWebScreen extends StatefulWidget {
  final PosApiService apiService;
  final String itemCode, name;
  final PickPhoto pickPhoto;
  const ProductWebScreen({super.key, required this.apiService, required this.itemCode, required this.name, this.pickPhoto = _pickPhoto});

  @override
  State<ProductWebScreen> createState() => _ProductWebScreenState();
}

class _ProductWebScreenState extends State<ProductWebScreen> {
  Map<String, dynamic>? _p;
  String? _error;
  bool _busy = false;
  final _en = TextEditingController(), _bn = TextEditingController(), _nameBn = TextEditingController();
  final _optionsBn = TextEditingController(), _sort = TextEditingController();
  List<Map<String, dynamic>> _collections = const [];

  @override
  void initState() {
    super.initState();
    _run(() => widget.apiService.getProductWeb(widget.itemCode), fillText: true);
    widget.apiService.getWebCollections().then((c) => mounted ? setState(() => _collections = c) : null).catchError((_) => null);
  }

  @override
  void dispose() {
    _en.dispose();
    _bn.dispose();
    _nameBn.dispose();
    _optionsBn.dispose();
    _sort.dispose();
    super.dispose();
  }

  /// Every server call answers with the product's new state.
  Future<void> _run(Future<Map<String, dynamic>> Function() call, {bool fillText = false}) async {
    setState(() => (_busy = true, _error = null));
    try {
      final p = await call();
      if (!mounted) return;
      if (fillText) {
        _en.text = '${p['description'] ?? ''}';
        _bn.text = '${p['description_bn'] ?? ''}';
        _nameBn.text = '${p['name_bn'] ?? ''}';
        _optionsBn.text = '${p['options_bn'] ?? ''}';
        _sort.text = '${p['sort'] ?? 0}' == '0' ? '' : '${p['sort']}';
      }
      setState(() => _p = p);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(bool camera) async {
    if (camera && widget.pickPhoto == _pickPhoto) {
      // Phone camera = Tillpost Studios: the full-size original is kept, a 1600 px copy lands here.
      await Navigator.of(context).push<int>(MaterialPageRoute(
          builder: (_) => StudioCameraScreen(api: widget.apiService, itemCode: widget.itemCode, productName: widget.name)));
      await StudioQueue.instance.sendAll(widget.apiService);
      if (mounted) await _run(() => widget.apiService.getProductWeb(widget.itemCode));
      return;
    }
    final bytes = await widget.pickPhoto(camera);
    if (bytes != null && mounted) await _run(() => widget.apiService.uploadProductPhoto(widget.itemCode, bytes));
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final photos = ((p?['photos'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final phone = Platform.isAndroid || Platform.isIOS;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(title: Text('${widget.name} · website')),
      body: p == null
          ? Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : Text(_error!, style: TextStyle(color: Zinc.error)))
          : ListView(padding: const EdgeInsets.all(16), children: [
              if (_busy) LinearProgressIndicator(color: Zinc.accent, minHeight: 2),
              if (_error != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_error!, style: TextStyle(color: Zinc.error))),
              Card(
                child: SwitchListTile(
                  key: const ValueKey('web_show'),
                  activeThumbColor: Zinc.accent,
                  title: Text('Show on website', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                      p['show'] == true
                          ? (photos.isEmpty ? 'Online, but it has no photo yet.' : 'Customers can see and order it.')
                          : 'Hidden from the website.',
                      style: TextStyle(color: Zinc.muted, fontSize: 12)),
                  value: p['show'] == true,
                  onChanged: _busy ? null : (v) => _run(() => widget.apiService.saveProductWeb(widget.itemCode, show: v)),
                ),
              ),
              Card(
                child: Column(children: [
                  if (_collections.isNotEmpty)
                    ListTile(
                      title: Text('Collection', style: TextStyle(color: Zinc.text)),
                      trailing: DropdownButton<String>(
                        key: const ValueKey('web_collection'),
                        value: _collections.any((c) => c['slug'] == p['collection']) ? '${p['collection']}' : '',
                        dropdownColor: Zinc.card,
                        items: [
                          const DropdownMenuItem(value: '', child: Text('None')),
                          for (final c in _collections) DropdownMenuItem(value: '${c['slug']}', child: Text('${c['name_en']}')),
                        ],
                        onChanged: _busy ? null : (v) => _run(() => widget.apiService.saveProductWeb(widget.itemCode, collection: v ?? '')),
                      ),
                    ),
                  SwitchListTile(
                    key: const ValueKey('web_featured'),
                    activeThumbColor: Zinc.accent,
                    title: Text('Featured on the home page', style: TextStyle(color: Zinc.text)),
                    value: p['featured'] == true,
                    onChanged: _busy ? null : (v) => _run(() => widget.apiService.saveProductWeb(widget.itemCode, featured: v)),
                  ),
                  SwitchListTile(
                    key: const ValueKey('web_show_price'),
                    activeThumbColor: Zinc.accent,
                    title: Text('Show the price', style: TextStyle(color: Zinc.text)),
                    subtitle: Text('Off: customers see “Ask for the price”.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    value: p['show_price'] != false,
                    onChanged: _busy ? null : (v) => _run(() => widget.apiService.saveProductWeb(widget.itemCode, showPrice: v)),
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              Text('Photos · ${photos.length} of 8', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
              Text('The first photo is the cover. Tap a photo to make it the cover or delete it.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final ph in photos)
                  PopupMenuButton<String>(
                    key: ValueKey('web_photo_${ph['id']}'),
                    tooltip: 'Photo options',
                    onSelected: (a) => _run(() => a == 'cover'
                        ? widget.apiService.setCoverPhoto(widget.itemCode, '${ph['id']}')
                        : widget.apiService.deleteProductPhoto(widget.itemCode, '${ph['id']}')),
                    itemBuilder: (_) => [
                      if (ph['cover'] != true) const PopupMenuItem(value: 'cover', child: Text('Make cover')),
                      const PopupMenuItem(value: 'delete', child: Text('Delete photo')),
                    ],
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Stack(children: [
                        StudioPicture(api: widget.apiService, kind: 'photo', id: '${ph['id']}', width: 96, height: 128),
                        if (ph['cover'] == true)
                          Positioned(left: 4, top: 4, child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(color: Zinc.accent, borderRadius: BorderRadius.circular(4)),
                            child: Text('Cover', style: TextStyle(color: Zinc.onAccent, fontSize: 10, fontWeight: FontWeight.bold)),
                          )),
                      ]),
                    ),
                  ),
                if (photos.length < 8) ...[
                  if (phone) _addTile(const ValueKey('web_add_camera'), Icons.photo_camera_outlined, 'Take photo', () => _add(true)),
                  _addTile(const ValueKey('web_add_file'), Icons.add_photo_alternate_outlined, phone ? 'From gallery' : 'Add picture', () => _add(false)),
                ],
              ]),
              const SizedBox(height: 16),
              TextField(
                key: const ValueKey('web_name_bn'),
                controller: _nameBn,
                style: TextStyle(color: Zinc.text),
                decoration: const InputDecoration(labelText: 'নাম (বাংলা)', hintText: 'Name on the Bangla website, e.g. সুতি কুর্তি'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('web_desc_en'),
                controller: _en,
                maxLines: 3,
                style: TextStyle(color: Zinc.text),
                decoration: const InputDecoration(labelText: 'Description (English)', hintText: 'Fabric, work, what makes it nice'),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('web_desc_bn'),
                controller: _bn,
                maxLines: 3,
                style: TextStyle(color: Zinc.text),
                decoration: const InputDecoration(labelText: 'বিবরণ (বাংলা)'),
              ),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    key: const ValueKey('web_options_bn'),
                    controller: _optionsBn,
                    maxLines: 2,
                    style: TextStyle(color: Zinc.text),
                    decoration: const InputDecoration(labelText: 'সাইজ ও রং (বাংলা)', hintText: 'One per line, e.g. লাল'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('web_sort'),
                    controller: _sort,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
                    decoration: const InputDecoration(labelText: 'Order', hintText: '1 = first'),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('web_save_desc'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(44)),
                onPressed: _busy
                    ? null
                    : () => _run(() => widget.apiService.saveProductWeb(widget.itemCode,
                        description: _en.text, descriptionBn: _bn.text, nameBn: _nameBn.text, optionsBn: _optionsBn.text, sort: int.tryParse(_sort.text.trim()) ?? 0)),
                child: const Text('Save texts'),
              ),
            ]),
    );
  }

  Widget _addTile(Key key, IconData icon, String label, VoidCallback onTap) => InkWell(
        key: key,
        onTap: _busy ? null : onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 96,
          height: 128,
          decoration: BoxDecoration(color: Zinc.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: Zinc.border)),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon, color: Zinc.muted),
            const SizedBox(height: 6),
            Text(label, textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted, fontSize: 11)),
          ]),
        ),
      );
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/pos_api_service.dart';
import '../../services/studio_queue.dart';
import '../studio/studio_picture.dart';
import 'mobile_theme.dart';

/// Photos through the phone's own camera app (owner, 5 Dec 2026: it processes pictures better than a camera inside
/// the app). The camera opens again after each picture; Back in the camera ends. Full size, untouched: Studios
/// removes the background and sharpens on the laptop, a person approves, and the website uses the same picture.
Future<List<File>> shootWithPhoneCamera() async {
  final out = <File>[];
  while (true) {
    final f = await ImagePicker().pickImage(source: ImageSource.camera, requestFullMetadata: false);
    if (f == null) break;
    out.add(File(f.path));
  }
  return out;
}

/// Queue the pictures for [family] (the product, not one size/colour) and start sending them.
Future<void> queueProductPhotos(PosApiService api, List<File> files, {required String family, required String name}) async {
  for (final f in files) {
    await StudioQueue.instance.add(f, itemCode: family, productName: name);
  }
  unawaited(StudioQueue.instance.sendAll(api));
}

/// The product's photos at the top of its page; none yet = a card asking for them.
class ProductPhotos extends StatefulWidget {
  final PosApiService api;
  final String family, name;
  const ProductPhotos({super.key, required this.api, required this.family, required this.name});

  @override
  State<ProductPhotos> createState() => _ProductPhotosState();
}

class _ProductPhotosState extends State<ProductPhotos> {
  List<String>? _ids; // null = still asking the shop (or offline)
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
    StudioQueue.instance.waiting.addListener(_queueChanged);
  }

  @override
  void dispose() {
    StudioQueue.instance.waiting.removeListener(_queueChanged);
    super.dispose();
  }

  int _sent = -1;
  void _queueChanged() {
    final n = _mine.length;
    if (_sent > n) _load(); // some reached the shop: they are photos now
    _sent = n;
    if (mounted) setState(() {});
  }

  List<QueuedShot> get _mine => [for (final s in StudioQueue.instance.waiting.value) if (s.itemCode == widget.family) s];

  Future<void> _load() async {
    try {
      final p = await widget.api.getProductWeb(widget.family);
      final ids = [for (final ph in (p['photos'] as List? ?? const [])) '${(ph as Map)['id']}'];
      if (mounted) setState(() => _ids = ids);
    } catch (_) {
      if (mounted) setState(() => _ids ??= const []);
    }
  }

  Future<void> _shoot() async {
    setState(() => _busy = true);
    try {
      final files = await shootWithPhoneCamera();
      if (files.isNotEmpty) await queueProductPhotos(widget.api, files, family: widget.family, name: widget.name);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Camera: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Tap a photo: see it big; Delete, or Delete & retake (owner, 6 Dec 2026). The shop drops its edits in progress too.
  Future<void> _open(String id) async {
    final a = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Zinc.card,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: ClipRRect(borderRadius: BorderRadius.circular(12),
                child: StudioPicture(api: widget.api, kind: 'photo', id: id, size: 'view', width: 300, height: 400, fit: BoxFit.contain)),
          ),
          ListTile(key: const ValueKey('photo_retake'), leading: Icon(Icons.add_a_photo_outlined, color: Zinc.text),
              title: const Text('Delete & retake'), onTap: () => Navigator.pop(ctx, 'retake')),
          ListTile(key: const ValueKey('photo_delete'), leading: Icon(Icons.delete_outline, color: Zinc.error),
              title: Text('Delete', style: TextStyle(color: Zinc.error)), onTap: () => Navigator.pop(ctx, 'delete')),
        ]),
      ),
    );
    if (a == null || !mounted) return;
    final m = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final r = await widget.api.deleteProductPhoto(widget.family, id);
      if (r['success'] == false) throw '${r['error']}';
      if (mounted) setState(() => _ids = [for (final x in _ids ?? const <String>[]) if (x != id) x]);
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text('Not deleted: ${'$e'.replaceAll('PosApiException: ', '')}')));
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (mounted) setState(() => _busy = false);
    if (a == 'retake' && mounted) await _shoot();
  }

  @override
  Widget build(BuildContext context) {
    final ids = _ids ?? const <String>[];
    final queued = _mine;
    if (_ids != null && ids.isEmpty && queued.isEmpty) {
      return Container(
        key: const ValueKey('photos_none'),
        padding: const EdgeInsets.all(16),
        decoration: Zinc.cardBox(),
        child: Row(children: [
          Icon(Icons.add_a_photo_outlined, color: Zinc.accent, size: 32),
          const SizedBox(width: 12),
          Expanded(child: Text('No photo yet. Take a few: front, back and a close-up of the fabric.', style: TextStyle(color: Zinc.text))),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('btn_take_photos'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
            onPressed: _busy ? null : _shoot,
            child: const Text('Take photos'),
          ),
        ]),
      );
    }
    return SizedBox(
      height: 132,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final id in ids)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              key: ValueKey('photo_$id'),
              onTap: _busy ? null : () => _open(id),
              child: ClipRRect(borderRadius: BorderRadius.circular(12), child: StudioPicture(api: widget.api, kind: 'photo', id: id, width: 99, height: 132)),
            ),
          ),
        for (final s in queued)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(children: [
                Image.file(File(s.path), width: 99, height: 132, fit: BoxFit.cover, cacheWidth: 200),
                Positioned(left: 0, right: 0, bottom: 0, child: Container(
                  color: Colors.black54,
                  padding: const EdgeInsets.all(3),
                  child: Text(s.error.isEmpty ? 'Sending…' : 'Waiting', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontSize: 11)),
                )),
              ]),
            ),
          ),
        InkWell(
          key: const ValueKey('btn_more_photos'),
          borderRadius: BorderRadius.circular(12),
          onTap: _busy ? null : _shoot,
          child: Container(
            width: 99,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Zinc.border)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.add_a_photo_outlined, color: Zinc.muted),
              const SizedBox(height: 4),
              Text('More', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            ]),
          ),
        ),
      ]),
    );
  }
}

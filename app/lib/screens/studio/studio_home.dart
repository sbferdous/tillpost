import 'dart:async';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../services/pos_api_service.dart';
import '../../services/studio_queue.dart';
import '../mobile/mobile_theme.dart';
import 'studio_camera_screen.dart';
import 'studio_picture.dart';
import '../../widgets/camera_scan.dart';
import 'studio_review.dart';

/// Opens the camera for one product; tests replace it. Returns how many photos were taken.
typedef OpenStudioCamera = Future<int?> Function(BuildContext context, String itemCode, String name);

/// Reads one barcode with the camera; tests replace it.
typedef ScanBarcode = Future<String?> Function(BuildContext context);

/// Tillpost Studios: photograph products (Shoot) and approve the edited pictures (Review).
class StudioHome extends StatefulWidget {
  final PosApiService api;
  final StudioQueue? queue;
  final bool cameraSupported;
  final OpenStudioCamera? openCamera;
  final ScanBarcode? scan;

  /// Opens the shop's normal "Add products" flow (a product that is not in the POS yet).
  final Future<void> Function(BuildContext context)? addProduct;
  const StudioHome({super.key, required this.api, this.queue, this.cameraSupported = true, this.openCamera, this.scan, this.addProduct});

  @override
  State<StudioHome> createState() => _StudioHomeState();
}

class _StudioHomeState extends State<StudioHome> {
  late final StudioQueue _queue = widget.queue ?? StudioQueue.instance;
  String _tab = 'shoot';
  String _filter = 'no_photo';
  final _search = TextEditingController();
  Timer? _debounce;
  List<Map<String, dynamic>>? _products;
  int _reviewCount = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_queue.sendAll(widget.api)); // the 30-second resend runs app-wide (MobileShell)
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel(); // the queue keeps sending after this page closes (started app-wide in MobileShell)
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final list = await widget.api.getShootList(filter: _filter, search: _search.text.trim());
      final review = await widget.api.getReviewQueue();
      if (mounted) setState(() => (_products = list, _reviewCount = review.length, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _openProduct(String itemCode, String name) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StudioProductScreen(api: widget.api, itemCode: itemCode, name: name, cameraSupported: widget.cameraSupported, openCamera: widget.openCamera, queue: _queue),
    ));
    unawaited(_reload());
  }

  Future<void> _scanToProduct() async {
    final code = await (widget.scan ?? scanWithCamera)(context);
    if (code == null || code.isEmpty || !mounted) return;
    try {
      final item = await widget.api.lookupItem(code);
      if (mounted) await _openProduct(item.itemCode, item.itemName);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('No product has barcode $code. Add it first, then take its photos.'),
        action: widget.addProduct == null ? null : SnackBarAction(label: 'Add product', onPressed: () => widget.addProduct!(context).then((_) => _reload())),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      _queueBar(),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: SegmentedButton<String>(
          key: const ValueKey('studio_tabs'),
          showSelectedIcon: false,
          segments: [
            const ButtonSegment(value: 'shoot', icon: Icon(Icons.photo_camera_outlined), label: Text('Shoot')),
            ButtonSegment(value: 'review', icon: const Icon(Icons.fact_check_outlined), label: Text(_reviewCount > 0 ? 'Review · $_reviewCount' : 'Review')),
          ],
          selected: {_tab},
          onSelectionChanged: (s) => setState(() => _tab = s.first),
        ),
      ),
      Expanded(child: _tab == 'shoot' ? _shoot() : StudioReviewList(api: widget.api, onChanged: _reload)),
    ]);
  }

  Widget _queueBar() => ValueListenableBuilder<List<QueuedShot>>(
        valueListenable: _queue.waiting,
        builder: (_, waiting, _) {
          if (waiting.isEmpty) return const SizedBox.shrink();
          final err = waiting.map((s) => s.error).firstWhere((e) => e.isNotEmpty, orElse: () => '');
          return Container(
            key: const ValueKey('studio_queue_bar'),
            color: const Color(0x33F59E0B),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(children: [
              Icon(Icons.cloud_upload_outlined, color: Zinc.warn, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${waiting.length} photo${waiting.length == 1 ? '' : 's'} on this phone, waiting to send${err.isEmpty ? '' : ' · $err'}',
                  style: TextStyle(color: Zinc.text, fontSize: 12, fontFeatures: Zinc.tabular),
                ),
              ),
              TextButton(onPressed: () => _queue.sendAll(widget.api).then((_) => _reload()), child: const Text('Send now')),
            ]),
          );
        },
      );

  Widget _shoot() {
    final products = _products;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        child: Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('studio_search'),
              controller: _search,
              style: TextStyle(color: Zinc.text),
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search), hintText: 'Name, code or barcode'),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), _reload);
              },
            ),
          ),
          if (widget.cameraSupported)
            IconButton(key: const ValueKey('studio_scan'), tooltip: 'Scan the product’s barcode', onPressed: _scanToProduct, icon: const Icon(Icons.qr_code_scanner)),
          if (widget.addProduct != null)
            IconButton(
                key: const ValueKey('studio_add_product'),
                tooltip: 'New product (not in the POS yet)',
                onPressed: () => widget.addProduct!(context).then((_) => _reload()),
                icon: const Icon(Icons.add_box_outlined)),
        ]),
      ),
      SizedBox(
        height: 44,
        child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), children: [
          for (final (v, label) in const [('no_photo', 'No photo yet'), ('all', 'All products'), ('waiting_review', 'Waiting for review')])
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                key: ValueKey('studio_filter_$v'),
                label: Text(label),
                selected: _filter == v,
                onSelected: (_) {
                  setState(() => _filter = v);
                  _reload();
                },
              ),
            ),
        ]),
      ),
      if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: Zinc.error))),
      Expanded(
        child: products == null
            ? Center(child: CircularProgressIndicator(color: Zinc.accent))
            : products.isEmpty
                ? Center(
                    child: Text(_filter == 'no_photo' ? 'Every product has a photo.' : 'Nothing here.', style: TextStyle(color: Zinc.muted)))
                : RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView.separated(
                      itemCount: products.length,
                      separatorBuilder: (_, _) => Divider(height: 1, color: Zinc.border),
                      itemBuilder: (_, i) {
                        final p = products[i];
                        final cover = '${p['cover_photo'] ?? ''}';
                        final photos = p['photos'] as num? ?? 0, waiting = p['waiting_review'] as num? ?? 0;
                        return ListTile(
                          key: ValueKey('studio_product_${p['product']}'),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: cover.isEmpty
                                ? Container(width: 44, height: 55, color: Zinc.raised, child: Icon(Icons.image_not_supported_outlined, color: Zinc.muted, size: 20))
                                : StudioPicture(api: widget.api, kind: 'photo', id: cover, width: 44, height: 55),
                          ),
                          title: Text('${p['name']}', style: TextStyle(color: Zinc.text)),
                          subtitle: Text(
                            [if ('${p['barcode'] ?? ''}'.isNotEmpty) '${p['barcode']}', '${p['category'] ?? ''}', '$photos photo${photos == 1 ? '' : 's'}']
                                .where((s) => s.isNotEmpty)
                                .join(' · '),
                            style: TextStyle(color: Zinc.muted, fontSize: 12, fontFeatures: Zinc.tabular),
                          ),
                          trailing: waiting > 0
                              ? Chip(label: Text('$waiting to review', style: const TextStyle(fontSize: 11)), backgroundColor: Zinc.accent.withValues(alpha: 0.2))
                              : Icon(Icons.chevron_right, color: Zinc.muted),
                          onTap: () => _openProduct('${p['product']}', '${p['name']}'),
                        );
                      },
                    ),
                  ),
      ),
    ]);
  }
}

/// One product in Studios: its website photos, the photos taken, and pictures waiting for review.
class StudioProductScreen extends StatefulWidget {
  final PosApiService api;
  final String itemCode, name;
  final bool cameraSupported;
  final OpenStudioCamera? openCamera;
  final StudioQueue? queue;

  /// Picks photos from the gallery (full size, never shrunk); tests replace it.
  final Future<List<XFile>> Function()? pickGallery;
  const StudioProductScreen(
      {super.key, required this.api, required this.itemCode, required this.name, this.cameraSupported = true, this.openCamera, this.queue, this.pickGallery});

  @override
  State<StudioProductScreen> createState() => _StudioProductScreenState();
}

class _StudioProductScreenState extends State<StudioProductScreen> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final d = await widget.api.getProductShots(widget.itemCode);
      if (mounted) setState(() => (_data = d, _error = null));
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// Photos already on the phone (taken with its own camera): full size, into the same queue as the Studios camera.
  Future<void> _gallery() async {
    final picked = await (widget.pickGallery ?? () => ImagePicker().pickMultiImage(requestFullMetadata: true))();
    if (picked.isEmpty) return;
    final queue = widget.queue ?? StudioQueue.instance;
    for (final x in picked) {
      await queue.add(File(x.path), itemCode: widget.itemCode, productName: widget.name, keepSource: true);
    }
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${picked.length} photo${picked.length == 1 ? '' : 's'} added. Sending to the shop…')));
    await queue.sendAll(widget.api);
    await _reload();
  }

  Future<void> _camera() async {
    final open = widget.openCamera ??
        (ctx, code, name) => Navigator.of(ctx).push<int>(MaterialPageRoute(builder: (_) => StudioCameraScreen(api: widget.api, itemCode: code, productName: name, queue: widget.queue)));
    await open(context, widget.itemCode, widget.name);
    await (widget.queue ?? StudioQueue.instance).sendAll(widget.api);
    await _reload();
  }

  static const _shotWords = {
    'captured': 'On the shop server',
    'collected': 'Being edited',
    'edited': 'Ready to review',
    'done': 'Finished',
    'skipped': 'No editing',
  };

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final product = (d?['product'] as Map?)?.cast<String, dynamic>();
    final photos = ((product?['photos'] as List?) ?? const []).cast<Map>();
    final shots = ((d?['shots'] as List?) ?? const []).cast<Map>();
    final outputs = ((d?['outputs'] as List?) ?? const []).cast<Map>();
    final candidates = outputs.where((o) => o['status'] == 'candidate').map((o) => o.cast<String, dynamic>()).toList();
    final h = TextStyle(color: Zinc.text, fontWeight: FontWeight.bold);
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(title: Text(widget.name, overflow: TextOverflow.ellipsis)),
      floatingActionButton: widget.cameraSupported
          ? FloatingActionButton.extended(
              key: const ValueKey('studio_take_photos'),
              backgroundColor: Zinc.accent,
              foregroundColor: Zinc.onAccent,
              onPressed: _camera,
              icon: const Icon(Icons.photo_camera),
              label: const Text('Take photos'),
            )
          : null,
      body: d == null
          ? Center(child: _error == null ? CircularProgressIndicator(color: Zinc.accent) : Text(_error!, style: TextStyle(color: Zinc.error)))
          : RefreshIndicator(
              onRefresh: _reload,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                Text('On the website · ${photos.length} of 8', style: h),
                const SizedBox(height: 8),
                _strip([for (final p in photos) ('photo', '${p['id']}', p['cover'] == true ? 'Cover' : '')]),
                if (candidates.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  Row(children: [
                    Expanded(child: Text('Waiting for review · ${candidates.length}', style: h)),
                    TextButton(
                      key: const ValueKey('studio_review_product'),
                      onPressed: () async {
                        await Navigator.of(context).push(MaterialPageRoute<void>(
                          builder: (_) => Scaffold(
                            backgroundColor: Zinc.canvas,
                            appBar: AppBar(title: Text('Review · ${widget.name}')),
                            body: StudioReviewList(api: widget.api, itemCode: widget.itemCode),
                          ),
                        ));
                        await _reload();
                      },
                      child: const Text('Review'),
                    ),
                  ]),
                  const SizedBox(height: 8),
                  _strip([for (final o in candidates) ('output', '${o['output_id']}', '${o['look']}')]),
                ],
                const SizedBox(height: 20),
                Row(children: [
                  Expanded(child: Text('Photos taken · ${shots.length}', style: h)),
                  TextButton.icon(
                    key: const ValueKey('studio_from_gallery'),
                    onPressed: _gallery,
                    icon: const Icon(Icons.photo_library_outlined, size: 18),
                    label: const Text('Add from gallery'),
                  ),
                ]),
                const SizedBox(height: 4),
                if (shots.isEmpty) Text('None yet. Tap “Take photos”.', style: TextStyle(color: Zinc.muted)),
                for (final s in shots)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                        borderRadius: BorderRadius.circular(6), child: StudioPicture(api: widget.api, kind: 'shot', id: '${s['shot_id']}', width: 44, height: 55)),
                    title: Text(_shotWords['${s['status']}'] ?? '${s['status']}', style: TextStyle(color: Zinc.text)),
                    subtitle: Text('${s['kind'] == 'closeup' ? 'Close-up' : 'Whole'}${'${s['look'] ?? ''}'.isEmpty ? '' : ' · ${s['look']}'}',
                        style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    trailing: s['status'] == 'captured' || s['status'] == 'collected'
                        ? TextButton(
                            onPressed: () => widget.api.skipShot('${s['shot_id']}').then((_) => _reload()),
                            child: const Text('No editing'),
                          )
                        : null,
                  ),
              ]),
            ),
    );
  }

  Widget _strip(List<(String, String, String)> items) {
    if (items.isEmpty) return Text('No photo yet.', style: TextStyle(color: Zinc.muted));
    return SizedBox(
      height: 128,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (final (kind, id, tag) in items)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(children: [
                StudioPicture(api: widget.api, kind: kind, id: id, width: 96, height: 120),
                if (tag.isNotEmpty)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: kind == 'photo' ? Zinc.accent : Colors.black54, borderRadius: BorderRadius.circular(4)),
                      child: Text(tag, style: TextStyle(color: Zinc.text, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                  ),
              ]),
            ),
          ),
      ]),
    );
  }
}


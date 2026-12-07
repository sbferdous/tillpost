import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import '../../services/studio_queue.dart';
import '../mobile/mobile_theme.dart';

/// Takes one photo for the Studios camera; returns the camera's JPEG file. Tests replace it.
typedef StudioCapture = Future<File?> Function();

/// Tillpost Studios camera for one product: full resolution, flash off, a 4:5 frame to aim with.
/// Every photo goes straight into the phone's queue (StudioQueue) and is sent to the shop in the background.
class StudioCameraScreen extends StatefulWidget {
  final PosApiService api;
  final String itemCode, productName;
  final StudioQueue? queue;

  /// Tests pass a fake capture and skip the real camera.
  final StudioCapture? capture;
  const StudioCameraScreen({super.key, required this.api, required this.itemCode, required this.productName, this.queue, this.capture});

  @override
  State<StudioCameraScreen> createState() => _StudioCameraScreenState();
}

class _StudioCameraScreenState extends State<StudioCameraScreen> {
  late final StudioQueue _queue = widget.queue ?? StudioQueue.instance;
  CameraController? _cam;
  String? _error;
  bool _busy = false;
  String _kind = 'whole';
  String _look = '';
  List<Map<String, dynamic>> _looks = const [];
  final List<String> _taken = []; // this session's photos, newest last (local files, for the strip)

  @override
  void initState() {
    super.initState();
    if (widget.capture == null) _start();
    widget.api.getLooks().then((l) => mounted ? setState(() => _looks = l.where((x) => x['enabled'] == true).toList()) : null).catchError((_) => null);
  }

  Future<void> _start() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.max, enableAudio: false, imageFormatGroup: ImageFormatGroup.jpeg);
      await c.initialize();
      await c.setFlashMode(FlashMode.off);
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() => _cam = c);
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera not available: $e');
    }
  }

  @override
  void dispose() {
    _cam?.dispose();
    super.dispose();
  }

  Future<File?> _captureReal() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return null;
    final x = await c.takePicture();
    return File(x.path);
  }

  Future<void> _shoot() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final file = await (widget.capture ?? _captureReal)();
      if (file == null) return;
      final shot = await _queue.add(file, itemCode: widget.itemCode, productName: widget.productName, kind: _kind, look: _look);
      if (mounted) setState(() => _taken.add(shot.path));
      unawaited(_queue.sendAll(widget.api));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Photo not taken: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cam = _cam;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Zinc.text,
        title: Text(widget.productName, overflow: TextOverflow.ellipsis),
        actions: [
          if (_looks.isNotEmpty)
            PopupMenuButton<String>(
              key: const ValueKey('studio_look'),
              tooltip: 'Look',
              initialValue: _look,
              onSelected: (v) => setState(() => _look = v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: '', child: Text('Look: usual for this type')),
                for (final l in _looks) PopupMenuItem(value: '${l['name']}', child: Text('${l['label'] ?? l['name']}')),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(children: [
                  const Icon(Icons.palette_outlined, size: 18),
                  const SizedBox(width: 4),
                  Text(_look.isEmpty ? 'Usual look' : _look, style: const TextStyle(fontSize: 13)),
                ]),
              ),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: Stack(alignment: Alignment.center, children: [
            if (cam != null)
              Center(child: CameraPreview(cam))
            else
              Center(
                child: Text(_error ?? (widget.capture != null ? 'Test camera' : 'Starting the camera…'),
                    textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
              ),
            // 4:5 frame: the website shape. Keep the product inside it with a little room around.
            IgnorePointer(
              child: AspectRatio(
                aspectRatio: 4 / 5,
                child: Container(margin: const EdgeInsets.all(12), decoration: BoxDecoration(border: Border.all(color: Zinc.muted, width: 1.5))),
              ),
            ),
          ]),
        ),
        if (_taken.isNotEmpty)
          SizedBox(
            height: 64,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), children: [
              for (final p in _taken.reversed)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.file(File(p), width: 42, height: 52, fit: BoxFit.cover, cacheWidth: 120,
                      errorBuilder: (_, _, _) => Container(width: 42, height: 52, color: Zinc.raised, child: Icon(Icons.cloud_done_outlined, color: Zinc.ok, size: 18)))),
                ),
            ]),
          ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                child: SegmentedButton<String>(
                  key: const ValueKey('studio_kind'),
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: 'whole', label: Text('Whole')), ButtonSegment(value: 'closeup', label: Text('Close-up'))],
                  selected: {_kind},
                  onSelectionChanged: (s) => setState(() => _kind = s.first),
                ),
              ),
              const SizedBox(width: 16),
              GestureDetector(
                key: const ValueKey('studio_shutter'),
                onTap: _shoot,
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Zinc.text, width: 4)),
                  padding: const EdgeInsets.all(4),
                  child: Container(decoration: BoxDecoration(shape: BoxShape.circle, color: _busy ? Zinc.muted : Zinc.text)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: FilledButton(
                  key: const ValueKey('studio_done'),
                  style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(44)),
                  onPressed: () => Navigator.of(context).pop(_taken.length),
                  child: Text(_taken.isEmpty ? 'Close' : 'Done · ${_taken.length}', style: const TextStyle(fontFeatures: Zinc.tabular)),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

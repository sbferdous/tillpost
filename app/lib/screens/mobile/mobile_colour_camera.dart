import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../services/colour_names.dart';
import 'mobile_theme.dart';

/// Point the camera at the cloth: the circle's average colour is named live ("Dusty rose", "Teal"…).
/// "Lock white" corrects for shop bulbs: aim at something white first. Returns the chosen name.
class MobileColourCamera extends StatefulWidget {
  const MobileColourCamera({super.key});

  @override
  State<MobileColourCamera> createState() => _MobileColourCameraState();
}

class _MobileColourCameraState extends State<MobileColourCamera> {
  CameraController? _cam;
  String? _error;
  (double, double, double)? _avg; // smoothed raw RGB in the circle
  (double, double, double)? _white;
  DateTime _last = DateTime(0);

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      final cams = await availableCameras();
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.low, enableAudio: false, imageFormatGroup: ImageFormatGroup.yuv420);
      await c.initialize();
      if (!mounted) return c.dispose();
      setState(() => _cam = c);
      await c.startImageStream(_onFrame);
    } catch (e) {
      if (mounted) setState(() => _error = 'Camera not available: $e');
    }
  }

  /// Average the centre ~10% of the frame; ~6 readings a second, smoothed so the name doesn't flicker.
  void _onFrame(CameraImage img) {
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 160 || img.planes.length < 3) return;
    _last = now;
    final y = img.planes[0], u = img.planes[1], v = img.planes[2];
    final uvStep = u.bytesPerPixel ?? 1;
    final r = (img.width < img.height ? img.width : img.height) ~/ 10;
    final cx = img.width ~/ 2, cy = img.height ~/ 2;
    var sr = 0.0, sg = 0.0, sb = 0.0, n = 0;
    for (var py = cy - r; py < cy + r; py += 2) {
      for (var px = cx - r; px < cx + r; px += 2) {
        final uvi = (py ~/ 2) * u.bytesPerRow + (px ~/ 2) * uvStep;
        final (cr, cg, cb) = yuvToRgb(
          y.bytes[py * y.bytesPerRow + px].toDouble(),
          u.bytes[uvi].toDouble(),
          v.bytes[(py ~/ 2) * v.bytesPerRow + (px ~/ 2) * uvStep].toDouble(),
        );
        sr += cr;
        sg += cg;
        sb += cb;
        n++;
      }
    }
    if (n == 0) return;
    final cur = (sr / n, sg / n, sb / n);
    final p = _avg;
    setState(() => _avg = p == null ? cur : (p.$1 * .6 + cur.$1 * .4, p.$2 * .6 + cur.$2 * .4, p.$3 * .6 + cur.$3 * .4));
  }

  @override
  void dispose() {
    _cam?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = _avg;
    final rgb = a == null ? null : whiteBalanced(a.$1.round(), a.$2.round(), a.$3.round(), _white);
    final names = rgb == null ? const <(String, int)>[] : nearestColours(rgb.$1, rgb.$2, rgb.$3);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(backgroundColor: Zinc.card, title: const Text('Colour finder')),
      body: _error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!, style: const TextStyle(color: Colors.white))))
          : _cam == null
              ? Center(child: CircularProgressIndicator(color: Zinc.accent))
              : Column(children: [
                  Expanded(
                    child: Stack(alignment: Alignment.center, children: [
                      Center(child: CameraPreview(_cam!)),
                      IgnorePointer(
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                        ),
                      ),
                    ]),
                  ),
                  Container(
                    color: Zinc.card,
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    child: SafeArea(
                      top: false,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                        Row(children: [
                          if (rgb != null)
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: Color.fromARGB(255, rgb.$1, rgb.$2, rgb.$3),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: Zinc.border),
                              ),
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Text(names.isEmpty ? 'Aim the circle at the cloth' : names.first.$1,
                                  key: const ValueKey('colour_name'),
                                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold)),
                              if (names.length > 1) Text('or ${names[1].$1}', style: TextStyle(color: Zinc.muted)),
                            ]),
                          ),
                        ]),
                        const SizedBox(height: 12),
                        Row(children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: a == null ? null : () => setState(() => _white = _white == null ? a : null),
                              icon: Icon(_white == null ? Icons.wb_incandescent_outlined : Icons.check, size: 18),
                              label: Text(_white == null ? 'Lock white' : 'White locked (tap to reset)'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (names.length > 1)
                            OutlinedButton(onPressed: () => Navigator.pop(context, names[1].$1), child: Text(names[1].$1)),
                          const SizedBox(width: 8),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                            onPressed: names.isEmpty ? null : () => Navigator.pop(context, names.first.$1),
                            child: const Text('Use this'),
                          ),
                        ]),
                        const SizedBox(height: 6),
                        Text('Tip: point at something white and tap "Lock white" first, so shop bulbs don\'t tint the colour.',
                            style: TextStyle(color: Zinc.muted, fontSize: 11)),
                      ]),
                    ),
                  ),
                ]),
    );
  }
}

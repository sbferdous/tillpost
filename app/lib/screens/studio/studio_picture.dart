import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import '../mobile/mobile_theme.dart';

/// A picture from the shop server via /api/ (works on phones that go through the shop PC). Small memory cache.
class StudioPicture extends StatefulWidget {
  final PosApiService api;
  final String kind, id, size;
  final double? width, height;
  final BoxFit fit;
  const StudioPicture({super.key, required this.api, required this.kind, required this.id, this.size = 'thumb', this.width, this.height, this.fit = BoxFit.cover});

  static final _cache = <String, Uint8List>{}; // insertion-ordered: oldest first
  static void _remember(String k, Uint8List v) {
    _cache[k] = v;
    while (_cache.length > 120) {
      _cache.remove(_cache.keys.first);
    }
  }

  @override
  State<StudioPicture> createState() => _StudioPictureState();
}

class _StudioPictureState extends State<StudioPicture> {
  Uint8List? _bytes;
  bool _failed = false;

  String get _key => '${widget.kind}/${widget.id}/${widget.size}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(StudioPicture old) {
    super.didUpdateWidget(old);
    if (old.kind != widget.kind || old.id != widget.id || old.size != widget.size) _load();
  }

  Future<void> _load() async {
    final hit = StudioPicture._cache[_key];
    if (hit != null) return setState(() => (_bytes = hit, _failed = false));
    setState(() => (_bytes = null, _failed = false));
    try {
      final b = await widget.api.getPicture(widget.kind, widget.id, size: widget.size);
      StudioPicture._remember(_key, b);
      if (mounted) setState(() => _bytes = b);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b != null) return Image.memory(b, width: widget.width, height: widget.height, fit: widget.fit, gaplessPlayback: true);
    return Container(
      width: widget.width,
      height: widget.height,
      color: Zinc.raised,
      alignment: Alignment.center,
      child: _failed
          ? Icon(Icons.broken_image_outlined, color: Zinc.muted)
          : SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.muted)),
    );
  }
}

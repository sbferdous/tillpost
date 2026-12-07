import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/sticker_model.dart';
import '../services/pos_api_service.dart';
import '../services/thermal_printer.dart';

/// The shop's sticker sizes: any width × height that fits the roll (20–48 mm wide, 15–100 mm high). A new size shows a
/// live preview of the real sticker and can print a test sticker (with a border) to check the roll. Saved on the shop
/// server, so every computer has the same list. Returns the saved list.
Future<List<StickerSize>?> manageStickerSizes(BuildContext context, PosApiService api, List<StickerSize> sizes, {String? previewItem}) =>
    showDialog<List<StickerSize>>(context: context, builder: (_) => _SizesDialog(api: api, sizes: sizes, previewItem: previewItem));

class _SizesDialog extends StatefulWidget {
  final PosApiService api;
  final List<StickerSize> sizes;
  final String? previewItem;
  const _SizesDialog({required this.api, required this.sizes, this.previewItem});

  @override
  State<_SizesDialog> createState() => _SizesDialogState();
}

class _SizesDialogState extends State<_SizesDialog> {
  late List<StickerSize> _sizes = [...widget.sizes];
  final _w = TextEditingController(text: '30'), _h = TextEditingController(text: '20'), _gap = TextEditingController(text: '2');
  Future<Uint8List>? _preview;
  String? _previewKey, _msg;
  bool _busy = false;

  StickerSize? get _draft => StickerSize.tryParse('${_w.text}x${_h.text}', int.tryParse(_gap.text) ?? 2);

  String? get _problem {
    final d = _draft;
    if (d == null) return 'Enter the width and height in mm.';
    if (d.w < 20 || d.w > 48) return 'Width must be 20–48 mm (the printer prints 48 mm across).';
    if (d.h < 15 || d.h > 100) return 'Height must be 15–100 mm.';
    if (_sizes.any((s) => s.key == d.key)) return '${d.label} is already in the list.';
    return null;
  }

  @override
  void dispose() {
    _w.dispose();
    _h.dispose();
    _gap.dispose();
    super.dispose();
  }

  Future<void> _save(List<StickerSize> next) async {
    setState(() => (_busy = true, _msg = null));
    try {
      final saved = await widget.api.saveStickerSizes(next);
      if (mounted) setState(() => _sizes = saved);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    final d = _draft;
    if (d == null) return;
    setState(() => _msg = 'Printing a test sticker…');
    final err = await ThermalPrinter.print(widget.api.thermalBytes('test_bytes', {'size': d.key}));
    if (mounted) setState(() => _msg = err ?? 'Test sticker sent: the thin frame shows where a real sticker prints, the border its edge.');
  }

  @override
  Widget build(BuildContext context) {
    final d = _draft, problem = _problem;
    if (d != null && problem == null && widget.previewItem != null && _previewKey != d.key) {
      _previewKey = d.key;
      _preview = widget.api.thermalPreview(widget.previewItem!, d.key);
    }
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Sticker sizes', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: SizedBox(
        width: 560,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Sizes on this shop\'s printers (the same on every computer):', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final s in _sizes)
              InputChip(
                key: ValueKey('size_${s.key}'),
                label: Text('${s.label}${s.gap == 2 ? '' : ' · gap ${s.gap}'}'),
                onDeleted: _sizes.length > 1 && !_busy ? () => _save([for (final x in _sizes) if (x != s) x]) : null,
              ),
          ]),
          const Divider(height: 28, color: Color(0xFF27272A)),
          const Text('Add a size', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final (key, ctrl, label) in [('size_w', _w, 'Width mm'), ('size_h', _h, 'Height mm'), ('size_gap', _gap, 'Gap mm')]) ...[
              SizedBox(
                width: 96,
                child: TextField(
                  key: ValueKey(key),
                  controller: ctrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(isDense: true, labelText: label),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ],
            FilledButton(
              key: const ValueKey('btn_add_size'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: problem != null || _busy ? null : () => _save([..._sizes, d!]),
              child: const Text('Add'),
            ),
            OutlinedButton(
              key: const ValueKey('btn_test_size'),
              onPressed: d == null || problem != null && !problem.contains('already') ? null : _test,
              child: const Text('Test sticker'),
            ),
          ]),
          if (problem != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(problem, style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12))),
          if (_msg != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_msg!, style: TextStyle(fontSize: 12, color: _msg!.startsWith('Test') || _msg!.startsWith('Printing') ? const Color(0xFF10B981) : Colors.red))),
          if (_preview != null && problem == null)
            FutureBuilder<Uint8List>(
              future: _preview,
              builder: (_, snap) => Padding(
                padding: const EdgeInsets.only(top: 12),
                child: snap.hasData
                    ? Container(color: Colors.white, padding: const EdgeInsets.all(4), child: Image.memory(snap.data!, filterQuality: FilterQuality.none, height: d!.h * 4.0, fit: BoxFit.contain))
                    : snap.hasError
                        ? Text('${snap.error}', style: const TextStyle(color: Colors.red, fontSize: 12))
                        : const LinearProgressIndicator(),
              ),
            ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, _sizes), child: const Text('Done'))],
    );
  }
}

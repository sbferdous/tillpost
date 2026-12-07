import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/sticker_model.dart';
import '../../services/pos_api_service.dart';
import '../../services/thermal_printer.dart';

/// Settings → Sticker printer (this phone): the Bluetooth printer this phone prints on, its roll and a test sticker.
/// None chosen = the phone prints on the counter's printer, as before. Pairing happens once in the phone's Bluetooth
/// settings; the stickers are drawn by the shop server, so they match the PC's exactly.
class PhonePrinterTile extends StatefulWidget {
  final PosApiService api;
  const PhonePrinterTile({super.key, required this.api});

  @override
  State<PhonePrinterTile> createState() => _PhonePrinterTileState();
}

class _PhonePrinterTileState extends State<PhonePrinterTile> {
  String _target = ThermalPrinter.target, _size = ThermalPrinter.lastSize;
  List<StickerSize> _sizes = const [];
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    widget.api.stickerSizes().then((s) {
      if (!mounted) return;
      setState(() {
        _sizes = s;
        if (_size.isEmpty && s.isNotEmpty) _size = s.first.key;
      });
    }).catchError((_) {});
  }

  void _say(String m, {bool error = false}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(backgroundColor: error ? Theme.of(context).colorScheme.error : null, content: Text(m)));

  Future<void> _choose() async {
    List<(String, String)> found;
    try {
      found = await ThermalPrinter.find();
    } on PlatformException catch (e) {
      return _say(e.message ?? e.code, error: true); // Bluetooth off / permission refused: the message says what to do
    }
    if (!mounted) return;
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const ListTile(title: Text('Choose the sticker printer', style: TextStyle(fontWeight: FontWeight.bold))),
          for (final (value, label) in found)
            ListTile(
              key: ValueKey('printer_$value'),
              leading: const Icon(Icons.print_outlined),
              title: Text(label),
              trailing: value == _target ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(c, value),
            ),
          if (found.isEmpty) const ListTile(title: Text('No paired printer yet. Pair it once in Bluetooth settings (PIN is often 0000 or 1234).')),
          ListTile(
            key: const ValueKey('printer_pair'),
            leading: const Icon(Icons.bluetooth_searching),
            title: const Text('Pair a new printer'),
            onTap: () {
              Navigator.pop(c);
              unawaited(ThermalPrinter.openBluetoothSettings().catchError((_) {}));
            },
          ),
          if (_target.isNotEmpty)
            ListTile(
              key: const ValueKey('printer_none'),
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('No printer: print on the counter'),
              onTap: () => Navigator.pop(c, ''),
            ),
        ]),
      ),
    );
    if (picked == null) return;
    ThermalPrinter.target = picked;
    setState(() => _target = picked);
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    final err = await ThermalPrinter.print(widget.api.thermalBytes('test_bytes', {'size': _size.isEmpty ? '38x25' : _size}));
    if (!mounted) return;
    setState(() => _testing = false);
    _say(err ?? 'Test sticker sent. Is it straight and complete?', error: err != null);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text('Sticker printer (this phone)', style: TextStyle(color: scheme.primary, fontWeight: FontWeight.bold, letterSpacing: .4)),
      ),
      ListTile(
        key: const ValueKey('phone_printer'),
        leading: const Icon(Icons.print_outlined),
        title: Text(_target.isEmpty ? 'None: prints on the counter' : 'Bluetooth $_target'),
        subtitle: Text(_target.isEmpty ? 'Choose the printer to print straight from this phone' : 'Tap to change'),
        trailing: const Icon(Icons.chevron_right),
        onTap: _choose,
      ),
      if (_target.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final s in _sizes)
              ChoiceChip(
                key: ValueKey('printer_size_${s.key}'),
                label: Text(s.label),
                selected: _size == s.key,
                onSelected: (_) {
                  ThermalPrinter.lastSize = s.key;
                  setState(() => _size = s.key);
                },
              ),
            OutlinedButton.icon(
              key: const ValueKey('printer_test'),
              onPressed: _testing ? null : _test,
              icon: _testing ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.receipt_long_outlined),
              label: const Text('Test sticker'),
            ),
          ]),
        ),
    ]);
  }
}

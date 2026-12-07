import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';

import '../services/pos_api_service.dart';
import '../utils/bd_amount_format.dart';

/// After a packet sticker is scanned: pick the piece the customer took (type · size · colour, with what's left).
/// Returns its item code, or null. Size chips narrow a long packet down quickly.
Future<String?> pickFromPacket(BuildContext context, PacketScanned packet) => showDialog<String>(
      context: context,
      builder: (_) => _PacketPicker(packet: packet),
    );

class _PacketPicker extends StatefulWidget {
  final PacketScanned packet;
  const _PacketPicker({required this.packet});

  @override
  State<_PacketPicker> createState() => _PacketPickerState();
}

class _PacketPickerState extends State<_PacketPicker> {
  String? _size;

  String _label(Map<String, dynamic> p) {
    final parts = [p['type'], p['size'], p['colour']].map((v) => '${v ?? ''}').where((v) => v.isNotEmpty).toList();
    return parts.isEmpty ? 'No size / colour' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final pieces = widget.packet.pieces;
    final sizes = {for (final p in pieces) '${p['size'] ?? ''}'}.where((s) => s.isNotEmpty).toList();
    final shown = pieces.where((p) => _size == null || p['size'] == _size).toList()
      ..sort((a, b) => ((b['stock'] as num? ?? 0) > 0 ? 1 : 0).compareTo((a['stock'] as num? ?? 0) > 0 ? 1 : 0));
    return AlertDialog(
      title: Text(widget.packet.name),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Which piece did the customer take?', style: TextStyle(color: Zinc.muted)),
          if (sizes.length > 1) ...[
            const SizedBox(height: 10),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final s in sizes)
                ChoiceChip(
                  key: ValueKey('packet_size_$s'),
                  label: Text(s),
                  selected: _size == s,
                  onSelected: (_) => setState(() => _size = _size == s ? null : s),
                ),
            ]),
          ],
          const SizedBox(height: 8),
          Flexible(
            child: ListView(shrinkWrap: true, children: [
              for (final p in shown)
                ListTile(
                  key: ValueKey('packet_piece_${p['item_code']}'),
                  contentPadding: EdgeInsets.zero,
                  enabled: (p['stock'] as num? ?? 0) > 0,
                  title: Text(_label(p), style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${(p['stock'] as num? ?? 0).toStringAsFixed(0)} left'),
                  trailing: Text(taka((p['price'] as num? ?? 0).toDouble()), style: const TextStyle(fontWeight: FontWeight.bold)),
                  onTap: () => Navigator.pop(context, '${p['item_code']}'),
                ),
            ]),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }
}

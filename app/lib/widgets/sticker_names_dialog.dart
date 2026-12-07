import 'package:flutter/material.dart';

import '../services/pos_api_service.dart';

/// The short name each product family prints on its stickers ("Royal Grace", not "MESI KHALI JAMDANI ROYAL
/// GRACE-SL4"). Unchecked ones come first with a guess filled in; Save keeps every name shown.
class StickerNamesDialog extends StatefulWidget {
  final PosApiService api;
  const StickerNamesDialog({super.key, required this.api});

  @override
  State<StickerNamesDialog> createState() => _StickerNamesDialogState();
}

class _StickerNamesDialogState extends State<StickerNamesDialog> {
  List<Map<String, dynamic>>? _rows;
  final _ctrls = <String, TextEditingController>{};
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.api.getStickerNames().then((rows) {
      if (!mounted) return;
      setState(() {
        _rows = rows;
        for (final r in rows) {
          final saved = '${r['tag_name'] ?? ''}';
          _ctrls['${r['item_code']}'] = TextEditingController(text: saved.isNotEmpty ? saved : '${r['guess'] ?? ''}');
        }
      });
    }).catchError((Object e) {
      if (mounted) setState(() => _msg = '$e');
    });
  }

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => (_busy = true, _msg = null));
    try {
      final n = await widget.api.saveStickerNames([
        for (final e in _ctrls.entries)
          if (e.value.text.trim().isNotEmpty) {'item_code': e.key, 'tag_name': e.value.text.trim()},
      ]);
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _msg = '$e'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Names on stickers', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: SizedBox(
        width: 640,
        height: 520,
        child: rows == null
            ? Center(child: _msg == null ? const CircularProgressIndicator() : Text(_msg!, style: const TextStyle(color: Colors.red)))
            : Column(children: [
                const Text('The short name printed on each product\'s stickers. Not yet checked: a guess, highlighted. '
                    'The full name (memo text, SL) stays on the product.',
                    style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFF27272A)),
                    itemBuilder: (_, i) {
                      final r = rows[i];
                      final unchecked = '${r['tag_name'] ?? ''}'.isEmpty;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Expanded(
                            child: Text('${r['item_name']}\n${r['item_group'] ?? ''}',
                                style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 12)),
                          ),
                          const SizedBox(width: 12),
                          SizedBox(
                            width: 220,
                            child: TextField(
                              key: ValueKey('sticker_name_${r['item_code']}'),
                              controller: _ctrls['${r['item_code']}'],
                              maxLength: 60,
                              style: TextStyle(color: unchecked ? const Color(0xFFFBBF24) : Colors.white, fontSize: 13),
                              decoration: const InputDecoration(isDense: true, counterText: ''),
                            ),
                          ),
                        ]),
                      );
                    },
                  ),
                ),
                if (_msg != null) Text(_msg!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        FilledButton(
          key: const ValueKey('btn_save_sticker_names'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          onPressed: rows == null || _busy ? null : _save,
          child: const Text('Save names'),
        ),
      ],
    );
  }
}

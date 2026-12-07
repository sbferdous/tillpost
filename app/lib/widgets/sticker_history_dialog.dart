import 'package:flutter/material.dart';

import '../services/pos_api_service.dart';
import '../services/sticker_print.dart';

/// Print history: recent jobs (how many printed), older batches made before jobs were tracked (say how many really came
/// out and the rest are flagged "Not printed", ready for "Print the rest"), and reprinting one damaged sticker with
/// its own number. [size] is the roll loaded (used for reprints). Returns true when something changed.
Future<bool?> showStickerHistory(BuildContext context, PosApiService api, String size) =>
    showDialog<bool>(context: context, builder: (_) => _History(api: api, size: size));

class _History extends StatefulWidget {
  final PosApiService api;
  final String size;
  const _History({required this.api, required this.size});

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  Map<String, dynamic>? _h;
  String? _msg;
  bool _changed = false;
  final _printed = <String, TextEditingController>{};
  final _pieceCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _printed.values) {
      c.dispose();
    }
    _pieceCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final h = await widget.api.printHistory();
      if (mounted) setState(() => _h = h);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _recover(Map<String, dynamic> b) async {
    final n = int.tryParse(_printed['${b['first']}']?.text.trim() ?? '');
    if (n == null || n < 0 || n > (b['total'] as num)) {
      setState(() => _msg = 'Enter how many stickers of this batch really came out (0 to ${b['total']}).');
      return;
    }
    try {
      final r = await widget.api.recoverBatch('${b['first']}', '${b['last']}', n);
      _changed = true;
      setState(() => _msg = r.flagged == 0 ? 'Nothing to fix: all ${b['total']} are counted as printed.' : '${r.flagged} stickers are now marked "not printed". Close this and press "Print the rest".');
      await _load();
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _reprintOne() async {
    final no = _pieceCtrl.text.trim();
    if (no.isEmpty) return;
    setState(() => _msg = 'Printing…');
    try {
      final run = PrintRun(widget.api, await widget.api.reprintJob(pieceNos: [no], size: widget.size));
      await run.start();
      if (mounted) setState(() => _msg = run.error ?? 'Sticker $no printed again (same number).');
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  String _when(String t) => t.split('.').first.replaceFirst('T', ' ');

  @override
  Widget build(BuildContext context) {
    final h = _h;
    final jobs = (h?['jobs'] as List? ?? const []).cast<Map>(), batches = (h?['batches'] as List? ?? const []).cast<Map>();
    const muted = TextStyle(color: Color(0xFFA1A1AA), fontSize: 12);
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Print history', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: SizedBox(
        width: 620,
        height: 520,
        child: h == null
            ? Center(child: _msg == null ? const CircularProgressIndicator() : Text(_msg!, style: const TextStyle(color: Colors.red)))
            : ListView(children: [
                const Text('Reprint one damaged sticker (keeps its number)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                Row(children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('history_piece_field'),
                      controller: _pieceCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(isDense: true, hintText: 'Piece number, e.g. 2000000017 (the number under the barcode)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(key: const ValueKey('history_reprint'), onPressed: _reprintOne, child: Text('Reprint on ${widget.size.replaceAll('x', '×')} mm')),
                ]),
                if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, style: TextStyle(fontSize: 12, color: _msg!.startsWith('Enter') || _msg!.contains('refused') ? const Color(0xFFFBBF24) : const Color(0xFF10B981)))),
                const Divider(height: 28, color: Color(0xFF27272A)),
                const Text('Recent print jobs', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                if (jobs.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('None yet.', style: muted)),
                for (final j in jobs)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${_when('${j['created']}')} · ${'${j['size']}'.replaceAll('x', '×')} mm', style: const TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: Text('${j['total']} stickers', style: muted),
                    trailing: (j['not_printed'] as num) > 0
                        ? Text('${j['not_printed']} not printed', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.w600))
                        : const Text('all printed', style: TextStyle(color: Color(0xFF10B981), fontSize: 12)),
                  ),
                const Divider(height: 28, color: Color(0xFF27272A)),
                const Text('Older batches (made before print jobs were tracked)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                const Text('If one of these stopped part-way, say how many stickers really came out: the rest are marked "not printed" so you can print them.', style: muted),
                for (final b in batches)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Expanded(
                        child: Text('${_when('${b['created']}')} · ${b['total']} stickers${(b['sold'] as num) > 0 ? ' (${b['sold']} already sold)' : ''}\n${b['first']} → ${b['last']}',
                            style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 12)),
                      ),
                      SizedBox(
                        width: 90,
                        child: TextField(
                          key: ValueKey('recover_${b['first']}'),
                          controller: _printed.putIfAbsent('${b['first']}', () => TextEditingController()),
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: Colors.white),
                          decoration: const InputDecoration(isDense: true, labelText: 'Came out'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(key: ValueKey('recover_btn_${b['first']}'), onPressed: () => _recover(b.cast<String, dynamic>()), child: const Text('Fix')),
                    ]),
                  ),
              ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, _changed), child: const Text('Close'))],
    );
  }
}

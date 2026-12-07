import 'package:flutter/material.dart';

import '../../services/pos_api_service.dart';
import 'mobile_theme.dart';

/// Sales to check: sales the shop server could not match to their sticker (two phones sold the same piece offline,
/// a sticker that already left, another product's sticker). The money is kept; a person finds out what happened
/// and writes it down. Server: tillpost.api.pieces.get_sale_checks / resolve_sale_check.
class MobileSaleChecksView extends StatefulWidget {
  final PosApiService apiService;
  const MobileSaleChecksView({super.key, required this.apiService});

  @override
  State<MobileSaleChecksView> createState() => _MobileSaleChecksViewState();
}

class _MobileSaleChecksViewState extends State<MobileSaleChecksView> {
  String _status = 'Open';
  List<Map<String, dynamic>>? _checks;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await widget.apiService.saleChecks(status: _status);
      if (mounted) setState(() => _checks = [for (final c in r['checks'] as List) Map<String, dynamic>.from(c as Map)]);
    } catch (e) {
      if (mounted) setState(() => (_error = '$e', _checks ??= []));
    }
  }

  Future<void> _resolve(Map<String, dynamic> c) async {
    final done = await showDialog<String>(context: context, builder: (_) => const _AnswerDialog());
    if (done == null || !mounted) return;
    try {
      // shortcut: phones have no login yet, so who checked is written in the answer; set `by` once per-device keys exist
      await widget.apiService.resolveSaleCheck(c['name'].toString(), done);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  static String _sale(Map<String, dynamic> c, String key) {
    final inv = c[key]?.toString() ?? '';
    if (inv.isEmpty) return '';
    final i = (c['${key}_info'] as Map?) ?? {};
    final when = '${i['posting_date'] ?? ''} ${(i['posting_time'] ?? '').toString().split('.').first}'.trim();
    return [inv, i['customer_name'], when].where((s) => s != null && '$s'.isNotEmpty).join(' · ');
  }

  Widget _card(Map<String, dynamic> c) {
    final open = c['status'] == 'Open';
    final rows = <(String, String)>[
      ('Sticker', c['piece']?.toString() ?? ''),
      ('This sale', _sale(c, 'sales_invoice')),
      ('Earlier sale', _sale(c, 'earlier_invoice')),
      ('What happened', c['details']?.toString() ?? ''),
      if (!open) ('What was done', [c['resolution'], c['resolved_on']].where((s) => '${s ?? ''}'.isNotEmpty).join(' · ')),
    ].where((r) => r.$2.isNotEmpty);
    return Card(
      key: ValueKey('check_${c['name']}'),
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(open ? Icons.error_outline : Icons.check_circle_outline, color: open ? Zinc.accent : Zinc.muted, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(c['problem']?.toString() ?? '',
                  style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.bold)),
            ),
          ]),
          if ('${c['item_name'] ?? ''}'.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(c['item_name'].toString(), style: TextStyle(color: Zinc.muted)),
            ),
          const SizedBox(height: 8),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                SizedBox(width: 104, child: Text(r.$1, style: TextStyle(color: Zinc.muted, fontSize: 12))),
                Expanded(child: Text(r.$2, style: TextStyle(color: Zinc.text, fontSize: 13, fontFeatures: Zinc.tabular))),
              ]),
            ),
          if (open)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                key: ValueKey('check_resolve_${c['name']}'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size(0, 44)),
                icon: const Icon(Icons.done),
                label: const Text('Checked'),
                onPressed: () => _resolve(c),
              ),
            ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final checks = _checks;
    return RefreshIndicator(
      color: Zinc.accent,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'Open', label: Text('To check')), ButtonSegment(value: 'Done', label: Text('Done'))],
            selected: {_status},
            onSelectionChanged: (s) {
              setState(() => (_status = s.first, _checks = null));
              _load();
            },
          ),
          const SizedBox(height: 8),
          Text('A sale lands here when its sticker didn\'t add up, most often because two phones sold the same sticker '
              'while there was no network. The money is always kept. Find out which piece each customer really got, '
              'then tap Checked and write what you did.',
              style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 12),
          if (_error != null) Text(_error!, style: TextStyle(color: Zinc.error)),
          if (checks == null)
            Padding(padding: EdgeInsets.only(top: 40), child: Center(child: CircularProgressIndicator(color: Zinc.accent)))
          else if (checks.isEmpty && _error == null)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(
                child: Text(_status == 'Open' ? 'Nothing to check.' : 'Nothing checked yet.', style: TextStyle(color: Zinc.muted)),
              ),
            )
          else
            for (final c in checks) _card(c),
        ],
      ),
    );
  }
}

/// Owns its text box, so it is freed only after the closing animation (disposing it earlier crashes the dialog).
class _AnswerDialog extends StatefulWidget {
  const _AnswerDialog();

  @override
  State<_AnswerDialog> createState() => _AnswerDialogState();
}

class _AnswerDialogState extends State<_AnswerDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: Zinc.card,
        title: Text('What was done?', style: TextStyle(color: Zinc.text)),
        content: TextField(
          key: const ValueKey('check_resolution'),
          controller: _text,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          style: TextStyle(color: Zinc.text),
          decoration: const InputDecoration(hintText: 'e.g. second customer got the other piece; and who checked'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('check_save'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
            onPressed: () => _text.text.trim().isEmpty ? null : Navigator.pop(context, _text.text.trim()),
            child: const Text('Done'),
          ),
        ],
      );
}

import 'package:flutter/material.dart';

import '../models/purchase_model.dart';
import '../services/pos_api_service.dart';

/// Pick a recent purchase memo (to select all of its products for stickers). Returns (memo id, "Supplier · date").
Future<(String, String)?> pickMemo(BuildContext context, PosApiService api) =>
    showDialog<(String, String)>(context: context, builder: (_) => _MemoPicker(api: api));

class _MemoPicker extends StatefulWidget {
  final PosApiService api;
  const _MemoPicker({required this.api});

  @override
  State<_MemoPicker> createState() => _MemoPickerState();
}

class _MemoPickerState extends State<_MemoPicker> {
  List<PurchaseInvoiceListItem>? _memos;
  String? _error;
  String _q = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.getPurchaseInvoices(search: _q.isEmpty ? null : _q, pageLength: 40);
      if (mounted) setState(() => _memos = (r['invoices'] as List).cast<PurchaseInvoiceListItem>().where((m) => !m.isReturn).toList());
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  @override
  Widget build(BuildContext context) {
    final memos = _memos;
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Select a whole memo', style: TextStyle(color: Colors.white, fontSize: 17)),
      content: SizedBox(
        width: 520,
        height: 440,
        child: Column(children: [
          TextField(
            key: const ValueKey('memo_picker_search'),
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 18), hintText: 'Supplier or memo number'),
            onChanged: (v) {
              _q = v.trim();
              _load();
            },
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _error != null
                ? Text(_error!, style: const TextStyle(color: Colors.red))
                : memos == null
                    ? const Center(child: CircularProgressIndicator())
                    : memos.isEmpty
                        ? const Center(child: Text('No memos found', style: TextStyle(color: Color(0xFFA1A1AA))))
                        : ListView.separated(
                            itemCount: memos.length,
                            separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFF27272A)),
                            itemBuilder: (_, i) {
                              final m = memos[i];
                              return ListTile(
                                key: ValueKey('memo_${m.id}'),
                                dense: true,
                                title: Text(m.supplierName.isEmpty ? m.supplier : m.supplierName, style: const TextStyle(color: Colors.white)),
                                subtitle: Text('${m.id} · ${m.postingDate}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                                trailing: Text('৳ ${m.grandTotal.toStringAsFixed(0)}', style: const TextStyle(color: Color(0xFFE4E4E7))),
                                onTap: () => Navigator.pop(context, (m.id, '${m.supplierName.isEmpty ? m.supplier : m.supplierName} · ${m.postingDate}')),
                              );
                            },
                          ),
          ),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel'))],
    );
  }
}

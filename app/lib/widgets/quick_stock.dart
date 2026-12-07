import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';

import '../services/pos_api_service.dart';
import 'error_bubble.dart';

/// Stock of one product with Add / Remove / Set: a single stock entry each, with a reason in its remarks.
/// [onChanged] gets the new stock after a save.
class QuickStock extends StatefulWidget {
  final PosApiService api;
  final String itemCode, itemName;
  final double stock, buyingPrice;
  final ValueChanged<double>? onChanged;
  const QuickStock({super.key, required this.api, required this.itemCode, required this.itemName, required this.stock, this.buyingPrice = 0, this.onChanged});

  @override
  State<QuickStock> createState() => _QuickStockState();
}

enum _Mode { add, remove, set }

class _QuickStockState extends State<QuickStock> {
  late double _stock = widget.stock;
  bool _busy = false;

  @override
  void didUpdateWidget(QuickStock old) {
    super.didUpdateWidget(old);
    if (old.itemCode != widget.itemCode || old.stock != widget.stock) _stock = widget.stock;
  }

  static const _reasons = {
    _Mode.add: ['More came in', 'Found in count', 'Returned by customer'],
    _Mode.remove: ['Damaged', 'Lost', 'Given back to supplier/partner', 'Count fix'],
    _Mode.set: ['Counted', 'Count fix'],
  };

  Future<void> _change(_Mode mode) async {
    final title = switch (mode) { _Mode.add => 'Add stock', _Mode.remove => 'Remove stock', _Mode.set => 'Set stock to' };
    final r = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _QtyDialog(title: '$title · ${widget.itemName}', stock: _stock, isSet: mode == _Mode.set, reasons: _reasons[mode]!),
    );
    if (r == null || !mounted) return;
    final (text, reason) = r;
    final n = double.tryParse(text.trim());
    if (n == null || n < 0 || (mode != _Mode.set && n == 0)) return showErrorBubble(context, 'Type a number of pieces.');
    final delta = switch (mode) { _Mode.add => n, _Mode.remove => -n, _Mode.set => n - _stock };
    if (delta == 0) return;
    if (-delta > _stock) return showErrorBubble(context, 'Only ${_stock.toStringAsFixed(0)} in stock; you can\'t remove ${(-delta).toStringAsFixed(0)}.');
    setState(() => _busy = true);
    try {
      await widget.api.createStockEntry(
        purpose: delta > 0 ? 'Material Receipt' : 'Material Issue',
        items: [
          {'item_code': widget.itemCode, 'qty': delta.abs(), if (delta > 0 && widget.buyingPrice > 0) 'basic_rate': widget.buyingPrice}
        ],
        remarks: '$title: $reason (${delta > 0 ? '+' : ''}${delta.toStringAsFixed(0)})',
      );
      setState(() => _stock += delta);
      widget.onChanged?.call(_stock);
    } catch (e) {
      if (mounted) showErrorBubble(context, 'Stock not changed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget btn(String key, String label, IconData icon, _Mode m) => OutlinedButton.icon(
          key: ValueKey(key),
          onPressed: _busy ? null : () => _change(m),
          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
          icon: Icon(icon, size: 15),
          label: Text(label, style: const TextStyle(fontSize: 12)),
        );
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('In stock: ${_stock.toStringAsFixed(0)}',
          key: const ValueKey('quick_stock_now'),
          style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontFeatures: [FontFeature.tabularFigures()])),
      btn('quick_stock_add', 'Add', Icons.add, _Mode.add),
      btn('quick_stock_remove', 'Remove', Icons.remove, _Mode.remove),
      btn('quick_stock_set', 'Set to…', Icons.edit, _Mode.set),
    ]);
  }
}

/// How many + why. Pops (text, reason) or null.
class _QtyDialog extends StatefulWidget {
  final String title;
  final double stock;
  final bool isSet;
  final List<String> reasons;
  const _QtyDialog({required this.title, required this.stock, required this.isSet, required this.reasons});

  @override
  State<_QtyDialog> createState() => _QtyDialogState();
}

class _QtyDialogState extends State<_QtyDialog> {
  late final _qty = TextEditingController(text: widget.isSet ? widget.stock.toStringAsFixed(0) : '1');
  late String _reason = widget.reasons.first;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, (_qty.text, _reason));

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title, style: const TextStyle(fontSize: 15)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Now in stock: ${widget.stock.toStringAsFixed(0)}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('quick_stock_qty'),
            controller: _qty,
            autofocus: true,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: widget.isSet ? 'Pieces really here' : 'How many'),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 4, children: [
            for (final r in widget.reasons)
              ChoiceChip(label: Text(r, style: const TextStyle(fontSize: 11)), selected: _reason == r, onSelected: (_) => setState(() => _reason = r)),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('quick_stock_save'), onPressed: _save, child: const Text('Save')),
        ],
      );
}


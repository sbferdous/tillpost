import 'package:flutter/material.dart';

import '../../models/purchase_model.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import 'mobile_add_product.dart';
import 'mobile_entry.dart';
import 'mobile_theme.dart';

/// Products → + Add products: a brand-new product, or the PC's Pending Intake — pieces logged on a purchase memo
/// (or a buying trip) without sizes/colours yet. Tap one to split it into sizes and colours; it goes into stock with barcodes.
class MobilePendingPiecesView extends StatefulWidget {
  final PosApiService apiService;
  final Future<String?> Function(BuildContext)? pickColour;
  const MobilePendingPiecesView({super.key, required this.apiService, this.pickColour});

  @override
  State<MobilePendingPiecesView> createState() => _MobilePendingPiecesViewState();
}

class _MobilePendingPiecesViewState extends State<MobilePendingPiecesView> {
  List<PendingProduct>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final items = await widget.apiService.getPendingProducts();
      if (mounted) setState(() => _items = items.where((p) => p.stockQty > 0).toList());
    } catch (e) {
      if (mounted) setState(() => (_error = '$e', _items ??= []));
    }
  }

  Future<void> _newProduct({bool packet = false}) async {
    if (!packet) {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MobileEntryPage(api: widget.apiService)));
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(title: Text(packet ? 'New packet (one sticker)' : 'New product')),
        body: MobileAddProductView(apiService: widget.apiService, pickColour: widget.pickColour, packet: packet),
      ),
    ));
  }

  Future<void> _open(PendingProduct p) async {
    await Navigator.of(context).push(MaterialPageRoute<bool>(
      builder: (_) => Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(title: Text(p.itemName.replaceFirst(RegExp(r'^Pending\s+'), ''))),
        body: MobileAddProductView(apiService: widget.apiService, pending: p, pickColour: widget.pickColour),
      ),
    ));
    if (mounted) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    if (items == null) return Center(child: CircularProgressIndicator(color: Zinc.accent));
    return RefreshIndicator(
      color: Zinc.accent,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
        children: [
          FilledButton.icon(
            key: const ValueKey('btn_new_product'),
            style: FilledButton.styleFrom(backgroundColor: Zinc.accent, minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.add_box_outlined),
            label: const Text('Enter products', style: TextStyle(fontWeight: FontWeight.w600)),
            onPressed: _newProduct,
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('btn_new_packet'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: const Icon(Icons.inventory_outlined),
            label: const Text('Undergarment packet (one sticker for many pieces)'),
            onPressed: () => _newProduct(packet: true),
          ),
          const SizedBox(height: 20),
          Text('Waiting from purchases${items.isEmpty ? '' : ' · ${items.length}'}',
              style: TextStyle(color: Zinc.text, fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          Text('Pieces from purchase memos and buying trips that still need sizes and colours. Tap one to sort it into stock.',
              style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 12),
          if (_error != null) Text(_error!, style: TextStyle(color: Zinc.error)),
          if (items.isEmpty && _error == null)
            Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(child: Text('Nothing waiting — every piece is sorted.', style: TextStyle(color: Zinc.muted))),
            ),
          for (final p in items)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                key: ValueKey('pending_${p.itemCode}'),
                onTap: () => _open(p),
                title: Text(p.itemName.replaceFirst(RegExp(r'^Pending\s+'), ''),
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  [p.itemGroup, if (p.valuationRate > 0) '${taka(p.valuationRate)} each', if (p.creation.length >= 10) p.creation.substring(0, 10)]
                      .join(' · '),
                  style: TextStyle(color: Zinc.muted, fontSize: 12),
                ),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Text('${p.stockQty.toStringAsFixed(0)} pcs',
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontFeatures: Zinc.tabular)),
                  Icon(Icons.chevron_right, color: Zinc.muted),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../models/sticker_model.dart';
import '../services/pos_api_service.dart';
import 'quick_stock.dart';

/// Everything known about one product, so it is easy to tell which is which by the supplier's memo: the name the
/// sticker prints (editable here), size/colour/quality, prices and profit, stock, supplier, memo, place on the memo,
/// the stickers made (in stock / not printed / sold / back), sold so far, and the barcode (editable).
///
/// Shows [product] at once and refreshes from the server's product trace (memo, sold, last printed).
class ProductFactsCard extends StatefulWidget {
  final PosApiService api;
  final StickerProduct product;

  /// Opens the purchase memo (Purchasing screen). Null hides the button.
  final void Function(String memo)? onOpenMemo;

  /// Called after the sticker name or the barcode was changed, so a list showing it can reload.
  final VoidCallback? onChanged;

  /// Opens the fix editor for this product (every attribute, price, barcode...). Null hides the button.
  final VoidCallback? onFix;

  /// Prints one reusable product-barcode sticker for a garment whose sticker tore off. Null hides the button.
  final VoidCallback? onTornSticker;
  const ProductFactsCard({super.key, required this.api, required this.product, this.onOpenMemo, this.onChanged, this.onFix, this.onTornSticker});

  @override
  State<ProductFactsCard> createState() => _ProductFactsCardState();
}

class _ProductFactsCardState extends State<ProductFactsCard> {
  late StickerProduct _p = widget.product;
  String? _error;
  bool _editingName = false, _busy = false;
  final _nameCtrl = TextEditingController(), _barcodeCtrl = TextEditingController();

  static const _muted = Color(0xFFA1A1AA), _line = Color(0xFF27272A), _accent = Color(0xFFE11D48);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ProductFactsCard old) {
    super.didUpdateWidget(old);
    if (old.product.itemCode != widget.product.itemCode) {
      _p = widget.product;
      _editingName = false;
      _error = null;
      _load();
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _barcodeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final code = widget.product.itemCode;
    _barcodeCtrl.text = widget.product.barcode;
    try {
      final t = await widget.api.productTrace(code);
      if (mounted && widget.product.itemCode == code) {
        setState(() {
          _p = t;
          _barcodeCtrl.text = t.barcode;
        });
      }
    } catch (e) {
      if (mounted && widget.product.itemCode == code) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _saveName() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    setState(() => (_busy = true, _error = null));
    try {
      await widget.api.saveStickerNames([{'item_code': _p.family, 'tag_name': name}]);
      widget.onChanged?.call();
      _editingName = false;
      await _load();
    } catch (e) {
      _error = '$e'.replaceAll('PosApiException: ', '');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveBarcode() async {
    final code = _barcodeCtrl.text.trim();
    if (code.isEmpty) return;
    setState(() => (_busy = true, _error = null));
    try {
      final ok = await widget.api.assignBarcode(_p.itemCode, code);
      if (!ok) _error = 'That barcode is already used by another product.';
      widget.onChanged?.call();
      if (ok) await _load();
    } catch (e) {
      _error = '$e'.replaceAll('PosApiException: ', '');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(String label, Widget value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 118, child: Text(label, style: const TextStyle(color: _muted, fontSize: 12))),
          Expanded(child: Align(alignment: Alignment.centerRight, child: value)),
        ]),
      );

  Widget _text(String v, {bool bold = true}) => Text(v,
      textAlign: TextAlign.right,
      style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: bold ? FontWeight.w600 : FontWeight.normal, fontFeatures: const [FontFeature.tabularFigures()]));

  String _taka(double v) => '৳ ${v.toStringAsFixed(0).replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',')}';

  Widget _pill(String t, Color c) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10), border: Border.all(color: c.withValues(alpha: 0.5))),
        child: Text(t, style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    final p = _p, m = p.memo;
    return Container(
      key: const ValueKey('product_facts'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(8), border: Border.all(color: _line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(p.itemName, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
        const SizedBox(height: 2),
        Text('${p.itemCode}${p.itemGroup.isEmpty ? '' : ' · ${p.itemGroup}'}', style: const TextStyle(color: _muted, fontSize: 11)),
        const Divider(height: 18, color: _line),
        if (_editingName)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('facts_name_field'),
                  controller: _nameCtrl,
                  autofocus: true,
                  maxLength: 60,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: const InputDecoration(isDense: true, counterText: '', labelText: 'Name on the sticker (all colours of this product)'),
                  onSubmitted: (_) => _saveName(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(key: const ValueKey('facts_name_save'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: _busy ? null : _saveName, child: const Text('Save')),
              TextButton(onPressed: () => setState(() => _editingName = false), child: const Text('Cancel')),
            ]),
          )
        else
          _row(
              'Name on sticker',
              Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: _text(p.short.isEmpty ? '—' : p.short)),
                if (!p.shortSaved) Padding(padding: const EdgeInsets.only(left: 6), child: _pill('guess', const Color(0xFFFBBF24))),
                IconButton(
                  key: const ValueKey('facts_name_edit'),
                  tooltip: 'Change the name printed on stickers',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.edit_outlined, size: 15, color: _muted),
                  onPressed: () => setState(() {
                    _nameCtrl.text = p.short;
                    _editingName = true;
                  }),
                ),
              ])),
        if (p.details.isNotEmpty) _row('Size · colour · quality', _text(p.details)),
        _row('Selling price', _text(_taka(p.sellingPrice))),
        _row('Bought for', _text(p.buyingPrice > 0 ? _taka(p.buyingPrice) : 'not known')),
        if (p.buyingPrice > 0) _row('Profit per piece', _text(_taka(p.profit))),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: QuickStock(api: widget.api, itemCode: p.itemCode, itemName: p.itemName, stock: p.stock, buyingPrice: p.buyingPrice, onChanged: (_) {
            widget.onChanged?.call();
            _load();
          }),
        ),
        const Divider(height: 18, color: _line),
        _row('Supplier', _text(m?.supplierName ?? m?.supplier ?? 'not known')),
        _row('Memo', _text(m?.memo == null ? 'none (listed without a purchase memo)' : '${m!.memo}${m.memoDate == null ? '' : ' · ${m.memoDate}'}')),
        if (m?.memoLine != null) _row('Place on the memo', _text('SL${m!.memoLine}')),
        const Divider(height: 18, color: _line),
        _row(
            'Stickers',
            Wrap(spacing: 6, runSpacing: 4, alignment: WrapAlignment.end, children: [
              _pill('${p.inStock} in stock', const Color(0xFF10B981)),
              if (p.notPrinted > 0) _pill('${p.notPrinted} not printed', const Color(0xFFFBBF24)),
              if (p.soldPieces > 0) _pill('${p.soldPieces} sold', const Color(0xFF60A5FA)),
              if (p.backPieces > 0) _pill('${p.backPieces} back to supplier', _muted),
              if (p.stickered == 0 && p.soldPieces == 0) _pill('none yet', _muted),
            ])),
        if (p.toSticker > 0) _row('Still to sticker', _text('${p.toSticker} (stock without a piece sticker)')),
        if (p.soldQty != null) _row('Sold so far', _text('${p.soldQty!.toStringAsFixed(0)}${p.lastSale.isEmpty ? '' : ' · last ${p.lastSale}'}')),
        if (p.lastPrinted.isNotEmpty) _row('Last printed', _text(p.lastPrinted.split('.').first)),
        const Divider(height: 18, color: _line),
        Row(children: [
          const SizedBox(width: 118, child: Text('Product barcode', style: TextStyle(color: _muted, fontSize: 12))),
          Expanded(
            child: TextField(
              key: const ValueKey('facts_barcode_field'),
              controller: _barcodeCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 12),
              decoration: const InputDecoration(isDense: true, hintText: 'none yet'),
              onSubmitted: (_) => _saveBarcode(),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton(key: const ValueKey('facts_barcode_save'), onPressed: _busy ? null : _saveBarcode, child: const Text('Update')),
        ]),
        if (widget.onTornSticker != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('facts_torn_sticker'),
                onPressed: widget.onTornSticker,
                icon: const Icon(Icons.healing, size: 16),
                label: const Text('Sticker torn off? Print a replacement'),
              ),
            ),
          ),
        if (widget.onFix != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('facts_fix_product'),
                onPressed: widget.onFix,
                icon: const Icon(Icons.build_circle_outlined, size: 16),
                label: const Text('Fix product…'),
              ),
            ),
          ),
        if (m?.memo != null && widget.onOpenMemo != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('facts_open_memo'),
                onPressed: () => widget.onOpenMemo!(m!.memo!),
                icon: const Icon(Icons.receipt_long_outlined, size: 16),
                label: Text('Open memo ${m!.memo}'),
              ),
            ),
          ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 12))),
      ]),
    );
  }
}

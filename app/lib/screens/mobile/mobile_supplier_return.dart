import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/barcode_camera.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../models/item_model.dart';
import '../../services/pos_api_service.dart';
import '../../services/scan_beep.dart';
import 'mobile_theme.dart';
import 'supplier_return_basket.dart';

/// Scan to return: point the camera at the stickers of the pieces going back to a supplier (or type a sticker number).
/// Each one lands in a list grouped by its memo, with its place on the memo (SL) and what it cost. Then Return (one
/// supplier return per memo) or Exchange (one memo at a time: pick what the supplier gives instead).
///
/// A piece that was sold, already went back, or has no memo is refused with the reason, so a wrong return is caught
/// while you are still holding the garment.
class SupplierReturnPage extends StatefulWidget {
  final PosApiService api;

  /// Phones have a camera; tests and laptops use the sticker-number box.
  final bool cameraSupported;
  const SupplierReturnPage({super.key, required this.api, this.cameraSupported = true});

  @override
  State<SupplierReturnPage> createState() => _SupplierReturnPageState();
}

class _SupplierReturnPageState extends State<SupplierReturnPage> {
  final _basket = ReturnBasket();
  final _codeCtrl = TextEditingController();
  final _reason = TextEditingController(text: 'Returned to supplier');
  MobileScannerController? _scanner;
  final _lookingUp = <String>{};
  String? _msg;
  bool _msgError = false, _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.cameraSupported) _scanner = barcodeController();
  }

  @override
  void dispose() {
    _scanner?.dispose();
    _codeCtrl.dispose();
    _reason.dispose();
    _basket.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) => setState(() => (_msg = m, _msgError = error));

  Future<void> _onCode(String raw) async {
    final code = raw.trim();
    if (code.isEmpty || _lookingUp.contains(code)) return;
    if (_basket.hasPiece(code)) {
      ScanBeep.error();
      return _say('Sticker $code is already in the list.', error: true);
    }
    _lookingUp.add(code);
    try {
      final piece = await widget.api.scanPiece(code);
      final why = _basket.add(piece);
      if (why != null) {
        ScanBeep.error();
        _say(why, error: true);
      } else {
        ScanBeep.ok();
        _say('Added ${piece['item_name'] ?? piece['item_code']}');
      }
    } catch (e) {
      ScanBeep.error();
      _say('$e'.replaceAll('PosApiException: ', ''), error: true);
    } finally {
      _lookingUp.remove(code);
    }
  }

  void _typed() {
    final c = _codeCtrl.text;
    _codeCtrl.clear();
    unawaited(_onCode(c));
  }

  String get _reasonText => _reason.text.trim().isEmpty ? 'Returned to supplier' : _reason.text.trim();

  Future<void> _return() async {
    setState(() => _busy = true);
    final lines = <String>[];
    for (final memo in List.of(_basket.memos.values)) {
      final label = '${memo.supplierName.isEmpty ? '' : '${memo.supplierName} · '}${memo.memo}';
      try {
        final eligible = await widget.api.getEligiblePurchaseReturnItems(memo.memo);
        final p = ReturnBasket.payloadFor(memo, eligible);
        if (p.problems.isNotEmpty) {
          lines.add('✗ $label: ${p.problems.join(' ')}');
          continue;
        }
        final r = await widget.api.createPurchaseReturn(invoiceId: memo.memo, items: p.items, remarks: _reasonText, pieces: p.pieceNos);
        lines.add('✓ $label: ${memo.pieces} piece(s) sent back${r['grand_total'] == null ? '' : ', ৳${((r['grand_total'] as num).abs()).toStringAsFixed(0)} off what you owe'}.');
        _basket.clearMemo(memo.memo);
      } catch (e) {
        lines.add('✗ $label: ${'$e'.replaceAll('PosApiException: ', '')}');
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        key: const ValueKey('return_results'),
        backgroundColor: Zinc.raised,
        title: Text('Supplier return', style: TextStyle(color: Zinc.text, fontSize: 17)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final l in lines) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(l, style: TextStyle(color: l.startsWith('✓') ? Zinc.ok : Colors.redAccent, fontSize: 13))),
          if (lines.any((l) => l.startsWith('✗'))) Text('Pieces that could not go back are still in your list.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
  }

  Future<void> _exchange() async {
    final memo = _basket.memos.values.single;
    final done = await showDialog<bool>(context: context, builder: (_) => _ExchangeDialog(api: widget.api, memo: memo, reason: _reasonText));
    if (done == true && mounted) {
      _basket.clearMemo(memo.memo);
      _say('Exchange recorded for ${memo.memo}.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text('Scan to return')),
      body: ListenableBuilder(
        listenable: _basket,
        builder: (context, _) => Column(children: [
          if (_scanner != null)
            SizedBox(
              height: 260,
              child: BarcodeCamera(controller: _scanner!, onCode: (v) => unawaited(_onCode(v))),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('return_code_field'),
                  controller: _codeCtrl,
                  style: TextStyle(color: Zinc.text),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      isDense: true, hintText: widget.cameraSupported ? 'Or type the sticker number' : 'Type the sticker number', hintStyle: TextStyle(color: Zinc.muted), filled: true, fillColor: Zinc.card),
                  onSubmitted: (_) => _typed(),
                ),
              ),
              IconButton(key: const ValueKey('btn_add_code'), onPressed: _typed, icon: Icon(Icons.add_circle, color: Zinc.accent)),
            ]),
          ),
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              child: Align(alignment: Alignment.centerLeft, child: Text(_msg!, key: const ValueKey('return_msg'), style: TextStyle(color: _msgError ? Colors.redAccent : Zinc.ok, fontSize: 13))),
            ),
          Expanded(
            child: _basket.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Scan the stickers of the pieces you are sending back.\nThey are grouped by purchase memo.', textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
                    ),
                  )
                : ListView(padding: const EdgeInsets.all(12), children: [for (final m in _basket.memos.values) _memoCard(m)]),
          ),
          if (!_basket.isEmpty)
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              decoration: BoxDecoration(color: Zinc.card, border: Border(top: BorderSide(color: Zinc.border))),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  key: const ValueKey('return_reason'),
                  controller: _reason,
                  style: TextStyle(color: Zinc.text, fontSize: 13),
                  decoration: const InputDecoration(isDense: true, labelText: 'Reason (goes on the supplier return)'),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(
                    child: FilledButton(
                      key: const ValueKey('btn_return_all'),
                      style: FilledButton.styleFrom(backgroundColor: Zinc.accent, padding: const EdgeInsets.symmetric(vertical: 14)),
                      onPressed: _busy ? null : _return,
                      child: Text(_busy ? 'Returning…' : 'Return ${_basket.pieces} piece${_basket.pieces == 1 ? '' : 's'}'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: const ValueKey('btn_exchange'),
                    onPressed: _busy || _basket.memos.length != 1 ? null : _exchange,
                    child: const Text('Exchange…'),
                  ),
                ]),
                if (_basket.memos.length > 1) Padding(padding: EdgeInsets.only(top: 4), child: Text('Exchange works on one memo at a time.', style: TextStyle(color: Zinc.muted, fontSize: 11))),
              ]),
            ),
        ]),
      ),
    );
  }

  Widget _memoCard(MemoBasket m) => Container(
        key: ValueKey('memo_${m.memo}'),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: Zinc.cardBox(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
            child: Row(children: [
              Expanded(
                child: Text('${m.supplierName.isEmpty ? 'Supplier' : m.supplierName} · ${m.memo}${m.memoDate.isEmpty ? '' : ' · ${m.memoDate}'}',
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 13)),
              ),
              Text('${m.pieces} · ${Zinc.taka(m.value)}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            ]),
          ),
          for (final l in m.lines)
            ListTile(
              key: ValueKey('line_${l.pieceNo ?? l.itemCode}'),
              dense: true,
              title: Text(l.itemName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.text, fontSize: 13)),
              subtitle: Text([if (l.memoLine != null) 'SL${l.memoLine}', if (l.pieceNo != null) 'sticker ${l.pieceNo}' else 'older sticker', Zinc.taka(l.buyRate)].join(' · '), style: TextStyle(color: Zinc.muted, fontSize: 11)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                if (l.pieceNo == null) ...[
                  IconButton(key: ValueKey('qty_minus_${l.itemCode}'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 16), onPressed: l.qty > 1 ? () => _basket.setQty(l, l.qty - 1) : null),
                  Text('${l.qty}', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
                  IconButton(key: ValueKey('qty_plus_${l.itemCode}'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 16), onPressed: () => _basket.setQty(l, l.qty + 1)),
                ],
                IconButton(key: ValueKey('remove_${l.pieceNo ?? l.itemCode}'), visualDensity: VisualDensity.compact, icon: Icon(Icons.close, size: 18, color: Zinc.muted), onPressed: () => _basket.remove(m.memo, l)),
              ]),
            ),
        ]),
      );
}

/// Exchange: the scanned pieces go back and the supplier gives other products instead (one memo). Pick the replacements
/// (search), their quantity and cost, and whether the difference is paid in cash or left as supplier credit.
class _ExchangeDialog extends StatefulWidget {
  final PosApiService api;
  final MemoBasket memo;
  final String reason;
  const _ExchangeDialog({required this.api, required this.memo, required this.reason});

  @override
  State<_ExchangeDialog> createState() => _ExchangeDialogState();
}

class _Repl {
  final ItemModel item;
  int qty = 1;
  late final TextEditingController rate = TextEditingController(text: item.buyingPrice > 0 ? item.buyingPrice.toStringAsFixed(0) : '');
  _Repl(this.item);
}

class _ExchangeDialogState extends State<_ExchangeDialog> {
  final _repl = <_Repl>[];
  final _search = TextEditingController();
  List<ItemModel> _found = const [];
  String _settle = 'Cash';
  String? _error;
  bool _busy = false;
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    for (final r in _repl) {
      r.rate.dispose();
    }
    super.dispose();
  }

  void _find(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (q.trim().isEmpty) return setState(() => _found = const []);
      try {
        final res = await widget.api.getProducts(search: q.trim(), pageLength: 8);
        if (mounted) setState(() => _found = (res['products'] as List).cast<ItemModel>());
      } catch (_) {}
    });
  }

  Future<void> _submit() async {
    final reps = [for (final r in _repl) {'item_code': r.item.itemCode, 'qty': r.qty, 'rate': double.tryParse(r.rate.text.trim()) ?? 0}];
    if (reps.isEmpty) return setState(() => _error = 'Add what the supplier gives instead.');
    if (reps.any((r) => (r['rate'] as double) <= 0)) return setState(() => _error = 'Enter the cost of each replacement.');
    setState(() => (_busy = true, _error = null));
    try {
      final eligible = await widget.api.getEligiblePurchaseReturnItems(widget.memo.memo);
      final p = ReturnBasket.payloadFor(widget.memo, eligible);
      if (p.problems.isNotEmpty) throw p.problems.join(' ');
      await widget.api.createPurchaseExchange(
          returnInvoiceId: widget.memo.memo, returnedItems: p.items, replacementItems: reps, settlementMode: _settle, remarks: widget.reason, pieces: p.pieceNos);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => (_busy = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Zinc.raised,
      title: Text('Exchange · ${widget.memo.memo}', style: TextStyle(color: Zinc.text, fontSize: 16)),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Going back: ${widget.memo.pieces} piece(s), ${Zinc.taka(widget.memo.value)}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            const SizedBox(height: 10),
            Text('The supplier gives instead:', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
            for (final r in _repl)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(children: [
                  Expanded(child: Text(r.item.itemName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.text, fontSize: 12))),
                  IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 15), onPressed: r.qty > 1 ? () => setState(() => r.qty--) : null),
                  Text('${r.qty}', key: ValueKey('repl_qty_${r.item.itemCode}'), style: TextStyle(color: Zinc.text)),
                  IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 15), onPressed: () => setState(() => r.qty++)),
                  SizedBox(width: 64, child: TextField(key: ValueKey('repl_rate_${r.item.itemCode}'), controller: r.rate, keyboardType: TextInputType.number, style: TextStyle(color: Zinc.text, fontSize: 12), decoration: const InputDecoration(isDense: true, hintText: 'cost'))),
                  IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.close, size: 16), onPressed: () => setState(() => _repl.remove(r))),
                ]),
              ),
            TextField(
              key: const ValueKey('repl_search'),
              controller: _search,
              style: TextStyle(color: Zinc.text),
              decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 18), hintText: 'Find a product to add'),
              onChanged: _find,
            ),
            for (final f in _found)
              ListTile(
                key: ValueKey('repl_pick_${f.itemCode}'),
                dense: true,
                title: Text(f.itemName, style: TextStyle(color: Zinc.text, fontSize: 12)),
                subtitle: Text('${f.stockAvailable.toStringAsFixed(0)} in stock', style: TextStyle(color: Zinc.muted, fontSize: 11)),
                onTap: () => setState(() {
                  if (!_repl.any((r) => r.item.itemCode == f.itemCode)) _repl.add(_Repl(f));
                  _found = const [];
                  _search.clear();
                }),
              ),
            const SizedBox(height: 10),
            SegmentedButton<String>(
              key: const ValueKey('repl_settle'),
              segments: const [ButtonSegment(value: 'Cash', label: Text('Pay the difference in cash')), ButtonSegment(value: 'Credit', label: Text('Keep as credit'))],
              selected: {_settle},
              onSelectionChanged: (s) => setState(() => _settle = s.first),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(key: const ValueKey('btn_confirm_exchange'), style: FilledButton.styleFrom(backgroundColor: Zinc.accent), onPressed: _busy ? null : _submit, child: Text(_busy ? 'Saving…' : 'Exchange')),
      ],
    );
  }
}

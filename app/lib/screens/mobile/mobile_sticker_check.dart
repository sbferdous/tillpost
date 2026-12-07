import 'dart:async';

import 'package:flutter/material.dart';
import '../../widgets/barcode_camera.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../models/item_model.dart';
import '../../models/sticker_model.dart';
import '../../services/pos_api_service.dart';
import '../../services/scan_beep.dart';
import '../../services/scan_filter.dart';
import '../../services/sticker_check_session.dart';
import '../../services/sticker_print.dart';
import 'mobile_theme.dart';

/// Sticker check: walk along the garments and scan every sticker. A sticker that is fine beeps and is counted; one that
/// is dead (sold, converted, sent back) is flagged so you can peel it off. A sticker that won't scan is the spoiled
/// one: you set the garment aside. Then "What's missing?" lists the products with more stock than stickers seen, and
/// each row prints its missing stickers on the laptop's printer.
class StickerCheckPage extends StatefulWidget {
  final PosApiService api;

  /// Phones have a camera; tests and laptops use the sticker-number box.
  final bool cameraSupported;

  /// The saved list of what was scanned (the phone's own by default).
  final StickerCheckSession? session;
  const StickerCheckPage({super.key, required this.api, this.cameraSupported = true, this.session});

  @override
  State<StickerCheckPage> createState() => _StickerCheckPageState();
}

class _StickerCheckPageState extends State<StickerCheckPage> {
  final _codeCtrl = TextEditingController();
  MobileScannerController? _scanner;
  final _lookingUp = <String>{};
  String? _msg;
  bool _msgError = false, _printing = false;
  String? _latest; // the row just scanned: highlighted at the top
  bool _autoPrint = false; // 'Print on scan': each scan prints its sticker at once (a torn sticker's replacement)
  final _printQueue = <({String? pieceNo, String? itemCode, String name})>[];

  StickerCheckSession get _s => widget.session ?? StickerCheckSession.instance;

  @override
  void initState() {
    super.initState();
    if (widget.cameraSupported) _scanner = barcodeController();
  }

  @override
  void dispose() {
    _scanner?.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  void _say(String m, {bool error = false}) {
    if (mounted) setState(() => (_msg = m, _msgError = error));
  }

  Future<void> _onCode(String raw) async {
    final code = raw.trim();
    if (code.isEmpty || isWebLink(code) || _lookingUp.contains(code)) return;
    if (_s.pieces.containsKey(code) && !_autoPrint) {
      ScanBeep.ok();
      _s.touch(code);
      setState(() => _latest = code);
      return _say('Already checked, moved to the top: ${_s.pieces[code]!.split(' - ').first}');
    }
    _lookingUp.add(code);
    try {
      final p = await widget.api.scanPiece(code);
      final name = '${p['item_name'] ?? p['item_code']}';
      final status = p['status'] as String?;
      if (p['piece_no'] == null) {
        // an older product sticker (or a box sticker): it counts for its product, once per scan
        _s.addProduct('${p['item_code']}', name);
        _latest = '${p['item_code']}';
        _ok(name);
        if (_autoPrint) _queuePrint(itemCode: '${p['item_code']}', name: name.split(' - ').first);
      } else if (status == 'In stock') {
        _s.addPiece(code, name);
        _latest = code;
        _ok(name);
        if (_autoPrint) _queuePrint(pieceNo: code, name: name.split(' - ').first);
      } else {
        final why = switch (status) {
          'Sold' => 'was sold${p['sale_date'] == null ? '' : ' on ${p['sale_date']}'}',
          'Converted' => 'was converted into another product',
          'Back to supplier' => 'went back to the supplier',
          _ => 'is not in stock',
        };
        ScanBeep.error();
        final line = '$name ($code) $why: peel this sticker off.';
        _s.addBad(line);
        _say(line, error: true);
      }
    } catch (e) {
      ScanBeep.error();
      _say('$code: ${'$e'.replaceAll('PosApiException: ', '')}', error: true);
    } finally {
      _lookingUp.remove(code);
    }
  }

  void _ok(String name) {
    ScanBeep.ok();
    _say('✓ $name');
  }

  void _typed() {
    final c = _codeCtrl.text;
    _codeCtrl.clear();
    unawaited(_onCode(c));
  }

  /// Scans can come faster than the printer: they wait their turn, none is lost.
  void _queuePrint({String? pieceNo, String? itemCode, required String name}) {
    _printQueue.add((pieceNo: pieceNo, itemCode: itemCode, name: name));
    if (!_printing) unawaited(_drainPrints());
  }

  Future<void> _drainPrints() async {
    while (_printQueue.isNotEmpty && mounted) {
      final j = _printQueue.removeAt(0);
      await _print(pieceNo: j.pieceNo, itemCode: j.itemCode, name: j.name);
    }
  }

  /// Print from the list: a piece sticker reprints itself (same number); an old product sticker prints one product sticker.
  Future<void> _print({String? pieceNo, String? itemCode, String? name}) async {
    if (_printing) return;
    setState(() => (_printing = true, _msg = null));
    try {
      final (_, r) = await printFromPhone(widget.api, pieceNo != null
          ? {'piece_nos': [pieceNo]}
          : {'labels': [{'item_code': itemCode, 'qty': 1}], 'box': true});
      if ((r['printed'] as num? ?? 0) > 0) _s.markPrinted(pieceNo ?? itemCode!);
      _say('Printed ${r['printed']} of ${r['total']}: ${name ?? pieceNo}. Stick it on.');
    } catch (e) {
      _say('$e'.replaceAll('PosApiException: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _startOver() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start over?'),
        content: Text('This clears the list of ${_s.checked} checked stickers. You will have to scan them again.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep it')),
          FilledButton(key: const ValueKey('btn_check_clear_yes'), onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear the list')),
        ],
      ),
    );
    if (ok == true) {
      _s.clear();
      _say('List cleared.');
    }
  }

  void _finish() => Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => StickerGapsPage(api: widget.api, pieces: _s.pieces.keys.toList(), products: Map.of(_s.products), checked: _s.checked)));

  /// One scanned sticker: tap for its details, swipe away if it was scanned by mistake.
  Widget _row(String code) {
    final isPiece = _s.pieces.containsKey(code);
    final full = isPiece ? _s.pieces[code]! : (_s.productNames[code] ?? code);
    final parts = full.split(' - ');
    final printed = _s.printed.contains(code), latest = code == _latest;
    final sub = [...parts.skip(1), isPiece ? code : 'product sticker × ${_s.products[code]}'].join(' · ');
    return Dismissible(
      key: ValueKey('check_row_$code'),
      direction: DismissDirection.endToStart,
      background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 16), color: const Color(0xFF7F1D1D), child: Text('Remove', style: TextStyle(color: Zinc.text))),
      onDismissed: (_) => _s.remove(code),
      child: Container(
        key: ValueKey(isPiece ? 'check_piece_$code' : 'check_product_$code'),
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(color: Zinc.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: latest ? Zinc.accent : Zinc.border)),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => _details(code, isPiece),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(parts.first, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.text, fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.muted, fontSize: 11, fontFeatures: Zinc.tabular)),
                ]),
              ),
              if (printed)
                Container(
                  key: ValueKey('check_printed_$code'),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: const Color(0xFF14532D), borderRadius: BorderRadius.circular(6)),
                  child: Text('printed', style: TextStyle(color: Zinc.text, fontSize: 10)),
                ),
              _printButton(ValueKey('check_print_$code'), () => isPiece ? _print(pieceNo: code, name: parts.first) : _print(itemCode: code, name: parts.first)),
            ]),
          ),
        ),
      ),
    );
  }

  /// Everything about a scanned sticker: price, stock, supplier, memo, status; print it again or take it off the list.
  Future<void> _details(String code, bool isPiece) async {
    Future<(ItemModel?, Map<String, dynamic>?)> load() async {
      ItemModel? item;
      Map<String, dynamic>? piece;
      try {
        item = await widget.api.lookupItem(code);
      } catch (_) {}
      try {
        piece = await widget.api.scanPiece(code);
      } catch (_) {}
      return (item, piece);
    }

    final name = isPiece ? _s.pieces[code]! : (_s.productNames[code] ?? code);
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Zinc.card,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: FutureBuilder(
            future: load(),
            builder: (ctx, snap) {
              final (item, piece) = snap.data ?? (null, null);
              Widget fact(String k, String v) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(children: [
                      Text(k, style: TextStyle(color: Zinc.muted)),
                      const SizedBox(width: 12),
                      Expanded(child: Text(v, textAlign: TextAlign.right, style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular))),
                    ]),
                  );
              return Column(key: const ValueKey('check_details'), mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name.split(' - ').first, style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold)),
                if (name.contains(' - ')) Text(name.split(' - ').skip(1).join(' · '), style: TextStyle(color: Zinc.muted)),
                const SizedBox(height: 10),
                if (snap.connectionState != ConnectionState.done)
                  const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))
                else ...[
                  if (item != null) ...[
                    fact('Price', Zinc.taka(item.sellingPrice)),
                    fact('In stock', item.stockAvailable.toStringAsFixed(0)),
                    fact('Category', item.itemGroup),
                  ],
                  fact(isPiece ? 'Sticker' : 'Product code', code),
                  if (piece?['status'] != null) fact('Status', '${piece!['status']}'),
                  if (piece?['supplier_name'] ?? piece?['supplier'] case final sup?) fact('Supplier', '$sup'),
                  if (piece?['purchase_invoice'] case final memo?) fact('Memo', '$memo · SL${piece!['memo_line'] ?? '?'}'),
                  if (piece?['memo_date'] case final d?) fact('Bought on', '$d'),
                  if (item == null && piece == null) const Text('Could not load the details (is the phone on the laptop\'s Wi-Fi?).', style: TextStyle(color: Colors.redAccent)),
                ],
                const SizedBox(height: 14),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const ValueKey('details_remove'),
                      icon: const Icon(Icons.delete_outline, size: 18),
                      label: const Text('Remove'),
                      onPressed: () {
                        _s.remove(code);
                        Navigator.pop(ctx);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey('details_print'),
                      style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
                      icon: const Icon(Icons.print, size: 18),
                      label: const Text('Print again'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        isPiece ? _print(pieceNo: code, name: name.split(' - ').first) : _print(itemCode: code, name: name.split(' - ').first);
                      },
                    ),
                  ),
                ]),
              ]);
            },
          ),
        ),
      ),
    );
  }

  Widget _printButton(Key key, VoidCallback onTap) => IconButton(
        key: key,
        tooltip: 'Print this sticker again',
        visualDensity: VisualDensity.compact,
        onPressed: _printing ? null : onTap,
        icon: Icon(Icons.print, size: 20, color: Zinc.accent),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        backgroundColor: Zinc.card,
        foregroundColor: Zinc.text,
        title: const Text('Sticker check'),
        actions: [
          ListenableBuilder(
            listenable: _s,
            builder: (_, _) => IconButton(
              key: const ValueKey('btn_check_start_over'),
              tooltip: 'Start over (clear the list)',
              onPressed: _s.isEmpty ? null : _startOver,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _s,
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
                  key: const ValueKey('check_code_field'),
                  controller: _codeCtrl,
                  style: TextStyle(color: Zinc.text),
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                      isDense: true,
                      hintText: widget.cameraSupported ? 'Or type the sticker number' : 'Type the sticker number',
                      hintStyle: TextStyle(color: Zinc.muted),
                      filled: true,
                      fillColor: Zinc.card),
                  onSubmitted: (_) => _typed(),
                ),
              ),
              IconButton(key: const ValueKey('btn_check_add'), onPressed: _typed, icon: Icon(Icons.add_circle, color: Zinc.accent)),
            ]),
          ),
          SwitchListTile(
            key: const ValueKey('switch_auto_print'),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14),
            title: Text('Print on scan', style: TextStyle(color: Zinc.text, fontSize: 14)),
            subtitle: Text('Each scan prints its sticker on the laptop at once', style: TextStyle(color: Zinc.muted, fontSize: 11)),
            value: _autoPrint,
            onChanged: (v) => setState(() => _autoPrint = v),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
            child: Row(children: [
              Text('${_s.checked} checked', key: const ValueKey('check_count'), style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(width: 12),
              if (_s.printed.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 12), child: Text('${_s.printed.length} printed', key: const ValueKey('check_printed_count'), style: TextStyle(color: Zinc.ok))),
              if (_s.bad.isNotEmpty) Text('${_s.bad.length} dead', key: const ValueKey('check_dead'), style: const TextStyle(color: Colors.redAccent)),
              const Spacer(),
              if (!_s.isEmpty) Text('saved', style: TextStyle(color: Zinc.muted, fontSize: 11)),
            ]),
          ),
          if (_msg != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Align(alignment: Alignment.centerLeft, child: Text(_msg!, key: const ValueKey('check_msg'), style: TextStyle(color: _msgError ? Colors.redAccent : Zinc.ok, fontSize: 13))),
            ),
          Expanded(
            child: _s.isEmpty
                ? Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Scan every sticker, garment by garment.\nA sticker that will not scan is a spoiled one: put that garment aside.\nThe list is saved: you can leave and come back.\nThen tap "What\'s missing?".',
                          textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted)),
                    ),
                  )
                : ListView(padding: const EdgeInsets.all(12), children: [
                    for (var i = 0; i < _s.bad.length; i++)
                      Row(key: ValueKey('check_bad_$i'), children: [
                        Expanded(child: Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('✗ ${_s.bad[i]}', style: const TextStyle(color: Colors.redAccent, fontSize: 13)))),
                        IconButton(tooltip: 'Done (peeled off)', visualDensity: VisualDensity.compact, onPressed: () => _s.removeBad(i), icon: Icon(Icons.close, size: 16, color: Zinc.muted)),
                      ]),
                    for (final code in _s.order) _row(code),
                  ]),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            decoration: BoxDecoration(color: Zinc.card, border: Border(top: BorderSide(color: Zinc.border))),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('btn_check_finish'),
                style: FilledButton.styleFrom(backgroundColor: Zinc.accent, padding: const EdgeInsets.symmetric(vertical: 14)),
                onPressed: _s.checked == 0 ? null : _finish,
                child: const Text("What's missing?"),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// The products with more stock than stickers seen. Print a row's missing stickers, or all of them, on the laptop.
class StickerGapsPage extends StatefulWidget {
  final PosApiService api;
  final List<String> pieces;
  final Map<String, int> products;
  final int checked;
  const StickerGapsPage({super.key, required this.api, required this.pieces, required this.products, required this.checked});

  @override
  State<StickerGapsPage> createState() => _StickerGapsPageState();
}

class _StickerGapsPageState extends State<StickerGapsPage> {
  List<StickerGap>? _rows;
  String? _group; // one category at a time: the shelves are counted category by category
  int _big = 0;
  String? _error, _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.stickerCheck(widget.pieces, widget.products);
      if (mounted) setState(() => (_rows = r.rows, _big = r.skippedBig));
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    }
  }


  Future<void> _print(List<StickerGap> rows) async {
    if (rows.isEmpty || _busy) return;
    setState(() => (_busy = true, _msg = null, _error = null));
    try {
      final (where, r) = await printFromPhone(widget.api, {'labels': [for (final g in rows) {'item_code': g.itemCode, 'qty': g.missing}]});
      setState(() {
        _rows = [for (final g in _rows!) if (!rows.contains(g)) g];
        _msg = 'Printed ${r['printed']} of ${r['total']} on $where. Stick them on.';
      });
    } catch (e) {
      setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = _rows;
    final groups = {for (final g in all ?? const <StickerGap>[]) g.group}.toList()..sort();
    final rows = all == null ? null : [for (final g in all) if (_group == null || g.group == _group) g];
    final total = (rows ?? const <StickerGap>[]).fold(0, (a, r) => a + r.missing);
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text("What's missing")),
      body: rows == null && _error == null
          ? const Center(child: CircularProgressIndicator())
          : Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '${widget.checked} checked · ${rows?.length ?? 0} product${rows?.length == 1 ? '' : 's'} with stock but no sticker seen'
                    '${_big > 0 ? ' · $_big box-sticker product${_big == 1 ? '' : 's'} skipped' : ''}',
                    key: const ValueKey('gaps_summary'),
                    style: TextStyle(color: Zinc.muted, fontSize: 12),
                  ),
                ),
              ),
              if (groups.length > 1)
                SizedBox(
                  height: 44,
                  child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), children: [
                    for (final g in [null, ...groups])
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: ValueKey('gaps_group_${g ?? 'all'}'),
                          label: Text(g ?? 'All'),
                          selected: _group == g,
                          onSelected: (_) => setState(() => _group = g),
                        ),
                      ),
                  ]),
                ),
              if (_error != null) Padding(padding: const EdgeInsets.all(12), child: SelectableText(_error!, key: const ValueKey('gaps_error'), style: const TextStyle(color: Colors.redAccent))),
              if (_msg != null) Padding(padding: const EdgeInsets.all(12), child: Text(_msg!, key: const ValueKey('gaps_msg'), style: TextStyle(color: Zinc.ok))),
              Expanded(
                child: rows == null || rows.isEmpty
                    ? Center(child: Text('Nothing missing.', style: TextStyle(color: Zinc.muted)))
                    : ListView(padding: const EdgeInsets.all(12), children: [
                        for (final g in rows)
                          Container(
                            key: ValueKey('gap_${g.itemCode}'),
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(color: Zinc.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: Zinc.border)),
                            child: Row(children: [
                              Expanded(
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(g.itemName.split(' - ').first, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
                                  Text([if (g.details.isNotEmpty) g.details, g.group].join(' · '), style: TextStyle(color: Zinc.muted, fontSize: 12)),
                                  Text(g.never ? 'No sticker was ever made · stock ${g.stock}' : 'Stock ${g.stock} · stickers seen ${g.seen}',
                                      style: TextStyle(color: Zinc.muted, fontSize: 12)),
                                ]),
                              ),
                              FilledButton(
                                key: ValueKey('gap_print_${g.itemCode}'),
                                style: FilledButton.styleFrom(backgroundColor: Zinc.accent, visualDensity: VisualDensity.compact),
                                onPressed: _busy ? null : () => _print([g]),
                                child: Text('Print ${g.missing}'),
                              ),
                              IconButton(
                                key: ValueKey('gap_skip_${g.itemCode}'),
                                tooltip: 'Not here (at the shop, or not yet unpacked)',
                                visualDensity: VisualDensity.compact,
                                onPressed: () => setState(() => _rows = [for (final x in _rows!) if (x != g) x]),
                                icon: Icon(Icons.close, size: 18, color: Zinc.muted),
                              ),
                            ]),
                          ),
                      ]),
              ),
              if (rows != null && rows.isNotEmpty)
                Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  decoration: BoxDecoration(color: Zinc.card, border: Border(top: BorderSide(color: Zinc.border))),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const ValueKey('btn_gaps_print_all'),
                      style: FilledButton.styleFrom(backgroundColor: Zinc.accent, padding: const EdgeInsets.symmetric(vertical: 14)),
                      onPressed: _busy ? null : () => _print(List.of(rows)),
                      icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.print),
                      label: Text('Print all $total${_group == null ? '' : ' · $_group'}'),
                    ),
                  ),
                ),
            ]),
    );
  }
}

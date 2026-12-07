import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/sticker_model.dart';
import '../../services/pos_api_service.dart';
import '../../services/sticker_print.dart';
import '../../services/thermal_printer.dart';
import '../../widgets/memo_picker_dialog.dart';
import '../mobile/mobile_theme.dart' show Zinc;
import '../../widgets/product_editor.dart';
import '../../widgets/product_facts.dart';
import '../../widgets/sticker_history_dialog.dart';
import '../../widgets/sticker_sizes_dialog.dart';

/// The Barcode tab of Products: pick products fast, see what each one is (supplier, memo, place on it, stock, stickers
/// made), choose the roll, print, and see exactly which stickers printed.
///
/// - Tap a row: preview + full details. Tick the box: select it. Selection survives paging, searching and filters.
/// - Select shown / Unselect shown / Clear all, a whole memo at once, shift-click a range, arrows + Space.
/// - Copies per product; "Fill what's missing" = stock without a piece sticker.
/// - Any size that fits the roll; the print shows live progress and, after a stop, what printed and what did not.
class BarcodeStudio extends StatefulWidget {
  final PosApiService api;
  final void Function(String memo)? onOpenMemo;

  /// The A4 sheet (a PDF, the old way) for the chosen products and their copies.
  final void Function(List<StickerProduct> products, Map<String, int> copies)? onA4Sheet;

  /// The Catalog's "Generate Printable Barcode": a product code to show and tick here.
  final ValueNotifier<String?>? focus;
  const BarcodeStudio({super.key, required this.api, this.onOpenMemo, this.onA4Sheet, this.focus});

  @override
  State<BarcodeStudio> createState() => _BarcodeStudioState();
}

class _BarcodeStudioState extends State<BarcodeStudio> {
  static const _muted = Color(0xFFA1A1AA), _line = Color(0xFF27272A), _card = Color(0xFF141417), _accent = Color(0xFFE11D48);
  static const _pageSize = 50;

  final _searchCtrl = TextEditingController();
  final _listFocus = FocusNode();
  Timer? _debounce;
  int _loadSerial = 0;

  List<String> _groups = const [];
  String _group = 'All', _filter = 'all', _memo = '', _memoLabel = '';
  List<StickerProduct> _rows = [];
  int _total = 0, _page = 1;
  bool _loading = true, _loadingMore = false, _starting = false;
  String? _error, _msg;

  final Map<String, StickerProduct> _picks = {}; // in the order they were ticked
  final Map<String, int> _copies = {};

  /// Box sticker: the product's barcode instead of a new piece number; scanned again for every piece sold.
  bool _box = false;

  final _scanCtrl = TextEditingController();
  final _scanFocus = FocusNode();
  final _scanQueue = <String>[];
  final _scanLog = <(String, bool)>[]; // what the last scans were (details) and whether they printed
  int _allCopies = 1;
  int? _anchor;
  StickerProduct? _current;

  List<StickerSize> _sizes = const [StickerSize(38, 25), StickerSize(45, 35)];
  late StickerSize _size = _sizes.first;
  String? _previewKey;
  Future<(Uint8List?, String?)>? _previewFuture; // (picture, error): never throws, so a replaced request can't leak an error
  int _previewBump = 0;

  PrintRun? _run;
  List<UnprintedJob> _unprinted = const [];

  @override
  void initState() {
    super.initState();
    widget.focus?.addListener(_onFocusRequest);
    _load();
    _loadSizes();
    _loadUnprinted();
    widget.api.getItemGroups().then((g) {
      if (mounted) setState(() => _groups = g);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    widget.focus?.removeListener(_onFocusRequest);
    _debounce?.cancel();
    _searchCtrl.dispose();
    _listFocus.dispose();
    _scanCtrl.dispose();
    _scanFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ loading

  Future<void> _load({bool more = false}) async {
    final serial = ++_loadSerial;
    setState(() {
      if (more) {
        _loadingMore = true;
      } else {
        _loading = true;
        _page = 1;
      }
      _error = null;
    });
    try {
      final r = await widget.api.stickerCandidates(
          search: _searchCtrl.text.trim(),
          itemGroup: _group == 'All' ? '' : _group,
          filter: _filter,
          memo: _memo,
          page: more ? _page + 1 : 1,
          pageLength: _pageSize);
      if (!mounted || serial != _loadSerial) return;
      setState(() {
        _rows = more ? [..._rows, ...r.products] : r.products;
        _total = r.total;
        if (more) _page++;
        // keep the ticked products' numbers fresh without changing who is ticked
        for (final p in r.products) {
          if (_picks.containsKey(p.itemCode)) _picks[p.itemCode] = p;
        }
        if (!more && _current == null && _rows.isNotEmpty) _current = _rows.first;
      });
    } catch (e) {
      if (mounted && serial == _loadSerial) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted && serial == _loadSerial) setState(() => (_loading = false, _loadingMore = false));
    }
  }

  Future<void> _loadSizes() async {
    try {
      final sizes = await widget.api.stickerSizes();
      if (!mounted || sizes.isEmpty) return;
      setState(() {
        _sizes = sizes;
        _size = sizes.firstWhere((s) => s.key == ThermalPrinter.lastSize, orElse: () => sizes.first);
      });
    } catch (_) {}
  }

  Future<void> _loadUnprinted() async {
    try {
      final jobs = await widget.api.unprintedJobs();
      if (mounted) setState(() => _unprinted = jobs);
    } catch (_) {}
  }

  void _search(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _load);
  }

  void _onFocusRequest() {
    final code = widget.focus?.value;
    if (code == null) return;
    widget.focus!.value = null;
    _searchCtrl.text = code;
    _filter = 'all';
    _memo = _memoLabel = '';
    _load().then((_) {
      final hit = _rows.where((p) => p.itemCode == code).firstOrNull;
      if (hit != null && mounted) {
        setState(() => _current = hit);
        _tick(hit, _rows.indexOf(hit), true);
      }
    });
  }

  // ------------------------------------------------------------------ selecting

  bool get _allShownPicked => _rows.isNotEmpty && _rows.every((p) => _picks.containsKey(p.itemCode));

  void _show(StickerProduct p, int index) {
    _listFocus.requestFocus();
    setState(() {
      _current = p;
      _anchor = index;
    });
  }

  void _tick(StickerProduct p, int index, bool on) {
    setState(() {
      final shift = HardwareKeyboard.instance.isShiftPressed;
      final range = shift && _anchor != null ? (_anchor! < index ? [for (var i = _anchor!; i <= index; i++) i] : [for (var i = index; i <= _anchor!; i++) i]) : [index];
      for (final i in range) {
        if (i < 0 || i >= _rows.length) continue;
        final q = _rows[i];
        if (on) {
          _picks[q.itemCode] = q;
          _copies.putIfAbsent(q.itemCode, () => 1);
        } else {
          _picks.remove(q.itemCode);
          _copies.remove(q.itemCode);
        }
      }
      _anchor = index;
    });
  }

  void _selectShown(bool on) => setState(() {
        for (final p in _rows) {
          if (on) {
            _picks[p.itemCode] = p;
            _copies.putIfAbsent(p.itemCode, () => 1);
          } else {
            _picks.remove(p.itemCode);
            _copies.remove(p.itemCode);
          }
        }
      });

  void _clearAll() => setState(() {
        _picks.clear();
        _copies.clear();
      });

  void _setCopies(String code, int n) => setState(() => _copies[code] = n.clamp(1, 500));

  void _setAllCopies(int n) => setState(() {
        _allCopies = n.clamp(1, 500);
        for (final k in _picks.keys) {
          _copies[k] = _allCopies;
        }
      });

  void _fillMissing() {
    var set = 0;
    setState(() {
      for (final p in _picks.values) {
        if (p.toSticker > 0) {
          _copies[p.itemCode] = p.toSticker.clamp(1, 500);
          set++;
        }
      }
      _msg = set == 0
          ? 'Every ticked product already has a sticker for each piece in stock (older stickers without a piece number are not counted).'
          : 'Copies set to what is still missing for $set product(s); the others keep their copies.';
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent || _rows.isEmpty) return KeyEventResult.ignored;
    final i = _current == null ? -1 : _rows.indexWhere((p) => p.itemCode == _current!.itemCode);
    if (e.logicalKey == LogicalKeyboardKey.arrowDown || e.logicalKey == LogicalKeyboardKey.arrowUp) {
      final n = (i + (e.logicalKey == LogicalKeyboardKey.arrowDown ? 1 : -1)).clamp(0, _rows.length - 1);
      setState(() {
        _current = _rows[n];
        _anchor = n;
      });
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.space && i >= 0) {
      _tick(_rows[i], i, !_picks.containsKey(_rows[i].itemCode));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _pickMemo() async {
    final m = await pickMemo(context, widget.api);
    if (m == null || !mounted) return;
    setState(() {
      _memo = m.$1;
      _memoLabel = m.$2;
      _filter = 'all';
    });
    await _load();
    if (!mounted) return;
    // a memo has at most a few dozen products: load them all and tick them
    while (_rows.length < _total && mounted) {
      await _load(more: true);
    }
    _selectShown(true);
  }

  // ------------------------------------------------------------------ printing

  Future<bool> _confirmBig(int total, int products) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          title: const Text('Print this many stickers?', style: TextStyle(color: Colors.white, fontSize: 17)),
          content: Text('$total stickers: $products products on the ${_size.label} roll.', style: const TextStyle(color: Color(0xFFE4E4E7))),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(key: const ValueKey('btn_confirm_big_print'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: () => Navigator.pop(ctx, true), child: Text('Print $total')),
          ],
        ),
      ) ??
      false;

  List<StickerProduct> get _toPrint => _picks.isNotEmpty ? _picks.values.toList() : [?_current];
  int _copiesOf(StickerProduct p) => _picks.isNotEmpty ? (_copies[p.itemCode] ?? 1) : _allCopies;
  int get _stickerTotal => _toPrint.fold(0, (s, p) => s + _copiesOf(p));

  /// Scan to print: an old piece sticker reprints exactly (same number, today's name); a product or box sticker
  /// prints one sticker of that product (a box sticker when the Box switch is on).
  Future<void> _scanToPrint(String raw) async {
    final code = raw.trim();
    _scanCtrl.clear();
    _scanFocus.requestFocus(); // ready for the next scan
    if (code.isEmpty) return;
    if (!ThermalPrinter.supported) return setState(() => _msg = 'Printing works on the PC and laptop app.');
    _scanQueue.add(code); // a fast scanner can beat the printer: scans wait their turn, none is lost
    if (_starting) return;
    setState(() => (_starting = true, _msg = null));
    try {
      while (_scanQueue.isNotEmpty && mounted) {
        final c = _scanQueue.removeAt(0);
        setState(() => _msg = 'Looking up $c…${_scanQueue.isEmpty ? '' : ' (${_scanQueue.length} more waiting)'}');
        try {
          final item = await widget.api.lookupItem(c);
          final piece = item.pieceNo;
          final batch = piece != null && piece.isNotEmpty
              ? await widget.api.reprintJob(pieceNos: [piece], size: _size.key)
              : await widget.api.stickerJob([{'item_code': item.itemCode, 'qty': 1}], _size.key, box: _box);
          final what = [item.itemName, if (item.variant.isNotEmpty) item.variant, Zinc.taka(item.sellingPrice), 'stock ${item.stockAvailable.toStringAsFixed(0)}', if (piece != null && piece.isNotEmpty) 'sticker $piece'];
          setState(() => _scanLog.insert(0, (what.join(' · '), true)));
          await _runBatch(PrintRun(widget.api, batch), clearPicks: false);
        } on PieceSold catch (sold) {
          if (mounted) setState(() => _scanLog.insert(0, ('$c: ${sold.message}', false)));
        } catch (e) {
          if (mounted) setState(() => _scanLog.insert(0, ('$c: ${'$e'.replaceAll('PosApiException: ', '')}', false)));
        }
        if (_scanLog.length > 6) _scanLog.removeLast();
      }
    } finally {
      if (mounted) setState(() => (_starting = false, _msg = null));
    }
  }

  /// A garment's sticker tore off: one reusable product-barcode sticker, no new piece number.
  Future<void> _printReplacement(StickerProduct p) async {
    if (_starting || !ThermalPrinter.supported) return;
    setState(() => (_starting = true, _msg = 'Printing a replacement sticker…'));
    try {
      final batch = await widget.api.stickerJob([{'item_code': p.itemCode, 'qty': 1}], _size.key, box: true);
      await _runBatch(PrintRun(widget.api, batch), clearPicks: false);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Products whose sticker name is only a guess (that is how "Tat -6" got printed): name them first, or print anyway.
  Future<bool> _checkNames(List<StickerProduct> items) async {
    final byFamily = <String, StickerProduct>{for (final p in items.where((p) => !p.shortSaved)) p.family: p};
    if (byFamily.isEmpty) return true;
    final r = await showDialog<Map<String, String>>(context: context, builder: (_) => _NameCheckDialog(byFamily));
    if (r == null) return false;
    final names = Map.of(r)..remove('');
    if (names.isNotEmpty) {
      try {
        await widget.api.saveStickerNames([for (final e in names.entries) if (e.value.isNotEmpty) {'item_code': e.key, 'tag_name': e.value}]);
      } catch (e) {
        if (mounted) setState(() => _msg = 'Names not saved: $e');
        return false;
      }
    }
    return true;
  }

  Future<void> _print() async {
    final items = _toPrint;
    if (items.isEmpty || _starting) return;
    if (!ThermalPrinter.supported) {
      setState(() => _msg = 'Printing to the sticker printer works on the PC and laptop app, not on phones.');
      return;
    }
    final total = _stickerTotal;
    if (total > 12 && !await _confirmBig(total, items.length)) return;
    if (!await _checkNames(items)) return;
    setState(() => (_starting = true, _msg = 'Making $total sticker(s)…'));
    try {
      final batch = await widget.api.stickerJob([for (final p in items) {'item_code': p.itemCode, 'qty': _copiesOf(p)}], _size.key, box: _box);
      ThermalPrinter.lastSize = _size.key;
      await _runBatch(PrintRun(widget.api, batch), clearPicks: true);
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _runBatch(PrintRun run, {bool clearPicks = false}) async {
    setState(() {
      _run = run;
      _msg = null;
    });
    await run.start();
    if (!mounted) return;
    if (run.phase == PrintPhase.done && clearPicks) {
      setState(() {
        _picks.clear();
        _copies.clear();
      });
    }
    _previewBump++;
    unawaited(_load());
    unawaited(_loadUnprinted());
  }

  Future<void> _printRest(PrintRun run) async {
    try {
      await _runBatch(await run.printTheRest());
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _discard(String job) async {
    try {
      final n = await widget.api.discardJob(job);
      if (mounted) {
        setState(() {
          _msg = 'Discarded $n unprinted sticker(s). Their numbers are gone; nothing was sold on them.';
          if (_run?.batch.job == job) _run = null;
        });
        unawaited(_loadUnprinted());
        unawaited(_load());
      }
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _printUnprinted(UnprintedJob j) async {
    try {
      await _runBatch(PrintRun(widget.api, await widget.api.reprintJob(job: j.job, size: j.size.isEmpty ? _size.key : j.size)));
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _testSticker() async {
    setState(() => _msg = 'Printing a test sticker…');
    final err = await ThermalPrinter.print(widget.api.thermalBytes('test_bytes', {'size': _size.key}));
    if (mounted) setState(() => _msg = err ?? 'Test sticker sent (${_size.label}).');
  }

  Future<void> _generateBarcodes() async {
    try {
      final r = await widget.api.generateMissingBarcodes(itemCodes: _picks.isEmpty ? null : _picks.keys.toList(), allMissing: _picks.isEmpty);
      if (mounted) setState(() => _msg = 'Gave barcodes to ${r['generated_count'] ?? 0} product(s).');
      unawaited(_load());
    } catch (e) {
      if (mounted) setState(() => _msg = '$e'.replaceAll('PosApiException: ', ''));
    }
  }

  Future<void> _manageSizes() async {
    final sizes = await manageStickerSizes(context, widget.api, _sizes, previewItem: _current?.itemCode);
    if (sizes == null || !mounted || sizes.isEmpty) return;
    setState(() {
      _sizes = sizes;
      if (!sizes.contains(_size) && !sizes.any((s) => s.key == _size.key)) _size = sizes.first;
    });
  }

  // ------------------------------------------------------------------ pieces of UI

  Widget _chip(String key, String label, bool on, VoidCallback tap) => ChoiceChip(
        key: ValueKey(key),
        label: Text(label, style: const TextStyle(fontSize: 11)),
        selected: on,
        selectedColor: _accent,
        onSelected: (_) => tap(),
      );

  Widget _toolbar() => Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 260,
          child: TextField(
            key: const ValueKey('studio_search'),
            controller: _searchCtrl,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: const InputDecoration(isDense: true, prefixIcon: Icon(Icons.search, size: 18), hintText: 'Name, SKU, barcode or sticker number'),
            onChanged: _search,
          ),
        ),
        DropdownButton<String>(
          key: const ValueKey('studio_group'),
          value: _groups.contains(_group) || _group == 'All' ? _group : 'All',
          dropdownColor: const Color(0xFF1F1F23),
          style: const TextStyle(color: Colors.white, fontSize: 13),
          items: [for (final g in ['All', ..._groups]) DropdownMenuItem(value: g, child: Text(g == 'All' ? 'All categories' : g))],
          onChanged: (g) {
            _group = g ?? 'All';
            _load();
          },
        ),
        _chip('filter_all', 'All', _filter == 'all', () {
          _filter = 'all';
          _load();
        }),
        _chip('filter_needs', 'Still to sticker', _filter == 'needs', () {
          _filter = 'needs';
          _load();
        }),
        _chip('filter_no_barcode', 'No barcode', _filter == 'no_barcode', () {
          _filter = 'no_barcode';
          _load();
        }),
        _chip('filter_recent', 'New (2 weeks)', _filter == 'recent', () {
          _filter = 'recent';
          _load();
        }),
        OutlinedButton.icon(key: const ValueKey('btn_pick_memo'), onPressed: _pickMemo, icon: const Icon(Icons.receipt_long_outlined, size: 16), label: const Text('Select a whole memo')),
        if (_memo.isNotEmpty)
          InputChip(
            key: const ValueKey('memo_chip'),
            label: Text('Memo: $_memoLabel', style: const TextStyle(fontSize: 11)),
            onDeleted: () {
              _memo = _memoLabel = '';
              _load();
            },
          ),
      ]);

  Widget _selectionBar() => Row(children: [
        Text(_picks.isEmpty ? 'Nothing selected' : '${_picks.length} selected · $_stickerTotal stickers', key: const ValueKey('selection_count'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(width: 12),
        TextButton(
          key: const ValueKey('btn_select_shown'),
          onPressed: _rows.isEmpty ? null : () => _selectShown(!_allShownPicked),
          child: Text(_allShownPicked ? 'Unselect shown' : 'Select shown (${_rows.length})'),
        ),
        TextButton(key: const ValueKey('btn_clear_all'), onPressed: _picks.isEmpty ? null : _clearAll, child: const Text('Clear all')),
        const Spacer(),
        Text('${_rows.length} of $_total shown', style: const TextStyle(color: _muted, fontSize: 12)),
      ]);

  Widget _tray() => Container(
        constraints: const BoxConstraints(maxHeight: 76),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: SingleChildScrollView(
          child: Wrap(spacing: 6, runSpacing: 4, children: [
            for (final p in _picks.values)
              InputChip(
                key: ValueKey('tray_${p.itemCode}'),
                label: Text('${p.short.isEmpty ? p.itemName : p.short}${p.details.isEmpty ? '' : ' · ${p.details}'}', style: const TextStyle(fontSize: 11)),
                onPressed: () => setState(() => _current = p),
                onDeleted: () => setState(() {
                  _picks.remove(p.itemCode);
                  _copies.remove(p.itemCode);
                }),
              ),
          ]),
        ),
      );

  String _taka(double v) => '৳ ${v.toStringAsFixed(0).replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',')}';

  Widget _row(StickerProduct p, int i) {
    final picked = _picks.containsKey(p.itemCode), current = _current?.itemCode == p.itemCode;
    final memo = p.memo;
    return Material(
      color: current ? const Color(0xFF1F1F23) : Colors.transparent,
      child: InkWell(
        key: ValueKey('studio_row_${p.itemCode}'),
        onTap: () => _show(p, i),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
          child: Row(children: [
            Checkbox(key: ValueKey('pick_${p.itemCode}'), value: picked, activeColor: _accent, onChanged: (v) => _tick(p, i, v ?? false)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${p.short.isEmpty ? p.itemName : p.short}${p.details.isEmpty ? '' : '  ·  ${p.details}'}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                Text(
                    [memo == null ? 'no purchase memo' : '${memo.short}${memo.memoDate == null ? '' : ' · ${memo.memoDate}'}', if (p.barcode.isEmpty) 'no barcode'].join('  ·  '),
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.barcode.isEmpty ? const Color(0xFFFBBF24) : _muted, fontSize: 11)),
              ]),
            ),
            SizedBox(
              width: 130,
              child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text('${p.stock.toStringAsFixed(0)} in stock', style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 12)),
                Text(p.toSticker > 0 ? '${p.stickered} stickered · ${p.toSticker} to go' : '${p.stickered} stickered',
                    style: TextStyle(color: p.toSticker > 0 ? const Color(0xFFFBBF24) : const Color(0xFF10B981), fontSize: 11)),
              ]),
            ),
            SizedBox(width: 74, child: Text(_taka(p.sellingPrice), textAlign: TextAlign.right, style: const TextStyle(color: _accent, fontSize: 12, fontWeight: FontWeight.bold))),
            SizedBox(
              width: 104,
              child: picked
                  ? Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                      IconButton(key: ValueKey('copies_minus_${p.itemCode}'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 15), onPressed: () => _setCopies(p.itemCode, (_copies[p.itemCode] ?? 1) - 1)),
                      Text('${_copies[p.itemCode] ?? 1}', key: ValueKey('copies_${p.itemCode}'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      IconButton(key: ValueKey('copies_plus_${p.itemCode}'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 15), onPressed: () => _setCopies(p.itemCode, (_copies[p.itemCode] ?? 1) + 1)),
                    ])
                  : null,
            ),
          ]),
        ),
      ),
    );
  }

  Widget _list() {
    if (_loading && _rows.isEmpty) return const Center(child: CircularProgressIndicator(color: _accent));
    if (_error != null && _rows.isEmpty) return Center(child: Text(_error!, style: const TextStyle(color: Colors.red)));
    if (_rows.isEmpty) return const Center(child: Text('No products match', style: TextStyle(color: _muted)));
    return Focus(
      focusNode: _listFocus,
      onKeyEvent: _onKey,
      child: ListView.separated(
        itemCount: _rows.length + (_rows.length < _total ? 1 : 0),
        separatorBuilder: (_, _) => const Divider(height: 1, color: _line),
        itemBuilder: (_, i) => i == _rows.length
            ? Padding(
                padding: const EdgeInsets.all(8),
                child: TextButton(key: const ValueKey('btn_load_more'), onPressed: _loadingMore ? null : () => _load(more: true), child: Text(_loadingMore ? 'Loading…' : 'Load more (${_total - _rows.length} left)')),
              )
            : _row(_rows[i], i),
      ),
    );
  }

  Widget _preview() {
    final p = _current;
    if (p == null) return const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('Tap a product to see its sticker and details', style: TextStyle(color: _muted))));
    final key = '${p.itemCode}|${_size.key}|$_previewBump';
    if (_previewKey != key) {
      _previewKey = key;
      _previewFuture = widget.api
          .thermalPreview(p.itemCode, _size.key)
          .then<(Uint8List?, String?)>((b) => (b, null), onError: (Object e) => (null, '$e'.replaceAll('PosApiException: ', '')));
    }
    final scale = [330 / (_size.w * 8), 300 / (_size.h * 8), 1.0].reduce((a, b) => a < b ? a : b);
    return FutureBuilder<(Uint8List?, String?)>(
      future: _previewFuture,
      builder: (ctx, snap) => Center(
        child: Container(
          width: _size.w * 8 * scale,
          height: _size.h * 8 * scale,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 10, offset: const Offset(0, 4))]),
          alignment: Alignment.center,
          child: snap.data?.$1 != null
              ? Image.memory(snap.data!.$1!, key: ValueKey('sticker_preview_$key'), fit: BoxFit.contain, filterQuality: FilterQuality.none)
              : snap.data?.$2 != null
                  ? Padding(padding: const EdgeInsets.all(10), child: Text('Preview: ${snap.data!.$2}', style: const TextStyle(color: Colors.red, fontSize: 11)))
                  : const CircularProgressIndicator(strokeWidth: 2, color: _accent),
        ),
      ),
    );
  }

  Widget _unprintedBanner() => Column(children: [
        for (final j in _unprinted.where((j) => j.job != _run?.batch.job))
          Container(
            key: ValueKey('unprinted_${j.job}'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: const Color(0xFF2A2110), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFFBBF24).withValues(alpha: 0.6))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${j.notPrinted} sticker(s) from an earlier print never came out',
                  style: const TextStyle(color: Color(0xFFFBBF24), fontWeight: FontWeight.bold, fontSize: 13)),
              const SizedBox(height: 2),
              Text(j.products.take(4).map((p) => '${p.$1} ×${p.$2}').join(', ') + (j.products.length > 4 ? ' …' : ''), style: const TextStyle(color: _muted, fontSize: 11)),
              Wrap(spacing: 8, children: [
                FilledButton(key: ValueKey('btn_unprinted_print_${j.job}'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: () => _printUnprinted(j), child: const Text('Print the rest')),
                TextButton(key: ValueKey('btn_unprinted_discard_${j.job}'), onPressed: () => _discard(j.job), child: const Text('Discard them')),
              ]),
            ]),
          ),
      ]);

  Widget _runCard(PrintRun run) => ListenableBuilder(
        listenable: run,
        builder: (context, _) {
          final accepted = run.parts.take(run.accepted).fold(0, (s, p) => s + p.qty);
          final nowPrinting = run.accepted < run.parts.length ? run.parts[run.accepted] : null;
          Widget box(Color c, List<Widget> kids) => Container(
                key: const ValueKey('run_card'),
                margin: const EdgeInsets.only(top: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: c.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(8), border: Border.all(color: c.withValues(alpha: 0.6))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: kids),
              );
          if (run.phase == PrintPhase.printing) {
            return box(const Color(0xFF60A5FA), [
              Text('Printing $accepted of ${run.totalStickers} stickers…', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
              if (nowPrinting != null) Text(nowPrinting.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: _muted, fontSize: 11)),
              const SizedBox(height: 8),
              LinearProgressIndicator(value: run.totalStickers == 0 ? null : accepted / run.totalStickers, color: _accent, backgroundColor: _line),
            ]);
          }
          if (run.phase == PrintPhase.done) {
            return box(const Color(0xFF10B981), [
              Text('Printed ${run.totalStickers} sticker(s) · ${run.parts.length} product(s) ✓', style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 13)),
              if (run.error != null) Text(run.error!, style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11)),
              Align(alignment: Alignment.centerRight, child: TextButton(onPressed: () => setState(() => _run = null), child: const Text('OK'))),
            ]);
          }
          final unc = run.uncertain, rest = run.notSent;
          final restStickers = rest.fold(0, (s, p) => s + p.qty) + (unc?.qty ?? 0);
          return box(Colors.red, [
            Text('Stopped after ${run.printedStickers} of ${run.totalStickers} stickers', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 13)),
            const SizedBox(height: 2),
            Text(run.error ?? '', style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 12)),
            const SizedBox(height: 8),
            Text('✓ Printed (${run.printed.length} products)${run.printed.isEmpty ? '' : ': ${run.printed.take(3).map((p) => p.label).join(', ')}${run.printed.length > 3 ? ' …' : ''}'}',
                key: const ValueKey('run_printed'), style: const TextStyle(color: Color(0xFF10B981), fontSize: 12)),
            if (unc != null) ...[
              const SizedBox(height: 6),
              Text('? Check the roll: ${unc.label} ×${unc.qty} may or may not have come out.', key: const ValueKey('run_uncertain'), style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12)),
              Wrap(children: [
                TextButton(key: const ValueKey('btn_uncertain_printed'), onPressed: run.markUncertainPrinted, child: const Text('It printed')),
                const Text('or press "Print the rest" to print it again.', style: TextStyle(color: _muted, fontSize: 11)),
              ]),
            ],
            const SizedBox(height: 6),
            Text('✗ Not printed ($restStickers stickers, ${rest.length + (unc == null ? 0 : 1)} products): ${[if (unc != null) unc.label, ...rest.map((p) => p.label)].take(4).join(', ')}${rest.length + (unc == null ? 0 : 1) > 4 ? ' …' : ''}',
                key: const ValueKey('run_not_printed'), style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              FilledButton(key: const ValueKey('btn_print_rest'), style: FilledButton.styleFrom(backgroundColor: _accent), onPressed: () => _printRest(run), child: const Text('Print the rest')),
              OutlinedButton(key: const ValueKey('btn_discard_rest'), onPressed: run.batch.job == null ? null : () => _discard(run.batch.job!), child: const Text('Discard the rest')),
            ]),
          ]);
        },
      );

  Widget _printPanel() {
    final items = _toPrint, many = _picks.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(8), border: Border.all(color: _line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          key: const ValueKey('scan_to_print'),
          controller: _scanCtrl,
          focusNode: _scanFocus,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: const InputDecoration(
            isDense: true,
            prefixIcon: Icon(Icons.qr_code_scanner, size: 18),
            labelText: 'Scan to print',
            helperText: 'Old sticker: reprints it (same number). Product/box sticker: prints one.',
          ),
          onSubmitted: _scanToPrint,
        ),
        for (final (line, ok) in _scanLog)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('${ok ? '✓' : '✗'} $line', key: ValueKey('scan_log_$line'), style: TextStyle(color: ok ? Colors.white : const Color(0xFFF43F5E), fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 10),
        Text(many ? '${items.length} products · $_stickerTotal stickers on ${_size.label}' : items.isEmpty ? 'Tap or tick a product' : 'Prints the product shown (nothing ticked)',
            key: const ValueKey('print_summary'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
          const Text('Copies each', style: TextStyle(color: _muted, fontSize: 12)),
          IconButton(key: const ValueKey('all_copies_minus'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.remove, size: 15), onPressed: _allCopies > 1 ? () => _setAllCopies(_allCopies - 1) : null),
          Text('$_allCopies', key: const ValueKey('all_copies'), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          IconButton(key: const ValueKey('all_copies_plus'), visualDensity: VisualDensity.compact, icon: const Icon(Icons.add, size: 15), onPressed: () => _setAllCopies(_allCopies + 1)),
          Tooltip(
            message: 'Sets each ticked product to the pieces in stock that have no piece sticker yet',
            child: OutlinedButton(key: const ValueKey('btn_fill_missing'), onPressed: many && !_box ? _fillMissing : null, child: const Text("Fill what's missing")),
          ),
        ]),
        Tooltip(
          message: 'One sticker for a box of identical pieces (e.g. 300 rings at one price): it carries the product barcode, '
              'not a piece number, so it is scanned again for every piece sold. Usually 1 copy.',
          child: Row(children: [
            Switch(key: const ValueKey('box_sticker'), value: _box, onChanged: (v) => setState(() => _box = v)),
            const Flexible(child: Text('Box sticker (scan it for every piece sold)', style: TextStyle(color: Colors.white, fontSize: 12))),
          ]),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const ValueKey('btn_print_stickers'),
            style: FilledButton.styleFrom(backgroundColor: _accent, padding: const EdgeInsets.symmetric(vertical: 14)),
            onPressed: items.isEmpty || _starting || _run?.phase == PrintPhase.printing ? null : _print,
            icon: const Icon(Icons.print, size: 17),
            label: Text(items.isEmpty ? 'Print stickers' : 'Print $_stickerTotal sticker${_stickerTotal == 1 ? '' : 's'}', style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
        ),
        if (_run != null) _runCard(_run!),
        if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!, key: const ValueKey('studio_msg'), style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12))),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 4, children: [
          TextButton.icon(key: const ValueKey('btn_test_sticker'), onPressed: _testSticker, icon: const Icon(Icons.crop_free, size: 15), label: const Text('Test sticker')),
          TextButton.icon(
            key: const ValueKey('btn_history'),
            onPressed: () async {
              if (await showStickerHistory(context, widget.api, _size.key) == true) unawaited(_loadUnprinted());
            },
            icon: const Icon(Icons.history, size: 15),
            label: const Text('Print history'),
          ),
          TextButton.icon(key: const ValueKey('btn_generate_barcodes'), onPressed: _generateBarcodes, icon: const Icon(Icons.auto_fix_high, size: 15), label: Text(many ? 'Give barcodes to ticked' : 'Give barcodes to all without')),
          if (widget.onA4Sheet != null)
            TextButton.icon(key: const ValueKey('btn_a4_sheet'), onPressed: items.isEmpty ? null : () => widget.onA4Sheet!(items, {for (final p in items) p.itemCode: _copiesOf(p)}), icon: const Icon(Icons.table_chart, size: 15), label: const Text('A4 sheet')),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 5,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Sticker studio', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            const Text('Tap a product for its sticker and details · tick the box to print it', style: TextStyle(color: _muted, fontSize: 12)),
            const SizedBox(height: 12),
            _toolbar(),
            const SizedBox(height: 8),
            _selectionBar(),
            if (_picks.isNotEmpty) _tray(),
            const Divider(height: 8, color: _line),
            Expanded(child: _list()),
          ]),
        ),
        const SizedBox(width: 20),
        SizedBox(
          width: 390,
          child: ListView(children: [
            _unprintedBanner(),
            Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final s in _sizes) _chip('sticker_size_${s.key}', s.label, _size.key == s.key, () => setState(() => _size = s)),
              ActionChip(key: const ValueKey('btn_manage_sizes'), avatar: const Icon(Icons.add, size: 14), label: const Text('Size', style: TextStyle(fontSize: 11)), onPressed: _manageSizes),
            ]),
            const SizedBox(height: 12),
            _preview(),
            const SizedBox(height: 12),
            _printPanel(),
            const SizedBox(height: 12),
            if (_current != null)
              ProductFactsCard(
                api: widget.api,
                product: _current!,
                onOpenMemo: widget.onOpenMemo,
                onTornSticker: () => _printReplacement(_current!),
                onFix: () async {
                  final saved = await showProductEditor(context, widget.api, _current!.itemCode, itemGroups: _groups);
                  if (saved == true && mounted) {
                    _previewBump++;
                    unawaited(_load());
                  }
                },
                onChanged: () {
                  _previewBump++;
                  unawaited(_load());
                },
              ),
          ]),
        ),
      ]),
    );
  }
}

/// Returns {family: name} to save (or {'': ''} for "print anyway"); null = cancel.
class _NameCheckDialog extends StatefulWidget {
  final Map<String, StickerProduct> byFamily;
  const _NameCheckDialog(this.byFamily);

  @override
  State<_NameCheckDialog> createState() => _NameCheckDialogState();
}

class _NameCheckDialogState extends State<_NameCheckDialog> {
  late final _ctrls = {for (final e in widget.byFamily.entries) e.key: TextEditingController(text: e.value.short)};

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Check the name on these stickers'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('These names are only a guess from the memo text. Fix them once; they are saved for every sticker after.',
                  style: TextStyle(fontSize: 12)),
              const SizedBox(height: 8),
              for (final e in widget.byFamily.entries)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: TextField(
                    key: ValueKey('name_check_${e.key}'),
                    controller: _ctrls[e.key],
                    maxLength: 60,
                    decoration: InputDecoration(isDense: true, counterText: '', labelText: e.value.itemName.split(' - ').first),
                  ),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(key: const ValueKey('name_check_anyway'), onPressed: () => Navigator.pop(context, const {'': ''}), child: const Text('Print anyway')),
          FilledButton(
            key: const ValueKey('name_check_save'),
            onPressed: () => Navigator.pop(context, {for (final e in _ctrls.entries) e.key: e.value.text.trim()}),
            child: const Text('Save names & print'),
          ),
        ],
      );
}


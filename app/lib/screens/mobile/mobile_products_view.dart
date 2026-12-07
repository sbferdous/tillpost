import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/item_model.dart';
import '../../services/catalog_store.dart';
import '../../services/pos_api_service.dart';
import '../../services/sticker_print.dart';
import '../../widgets/camera_scan.dart';
import '../../widgets/motion.dart';
import '../../widgets/piece_return.dart';
import '../../widgets/quick_stock.dart';
import '../product_web_screen.dart';
import '../studio/studio_picture.dart';
import 'mobile_categories.dart';
import 'mobile_product_edit.dart';
import 'mobile_product_names.dart';
import 'mobile_restock.dart';
import 'price_stickers_page.dart';
import 'mobile_sticker_check.dart';
import 'mobile_theme.dart';
import 'product_photos.dart';

enum ProductSort { newest, name, priceHigh, priceLow, stockMost, stockLeast, supplier }

const _sortLabels = {
  ProductSort.newest: 'Newest first',
  ProductSort.name: 'Name A–Z',
  ProductSort.priceHigh: 'Price: high to low',
  ProductSort.priceLow: 'Price: low to high',
  ProductSort.stockMost: 'Most in stock',
  ProductSort.stockLeast: 'Least in stock',
  ProductSort.supplier: 'Supplier',
};

/// Products, from the phone's own copy of the catalogue (CatalogStore): instant search, sort and filters, offline too.
/// Opening the page refreshes the copy from the shop when there is network. The Scan button (bottom left) reads a
/// sticker and opens its product with the sticker's story (Check) and printing together.
class MobileProductsView extends StatefulWidget {
  final PosApiService apiService;
  final bool cameraSupported;
  const MobileProductsView({super.key, required this.apiService, this.cameraSupported = true});

  @override
  State<MobileProductsView> createState() => _MobileProductsViewState();
}

class _MobileProductsViewState extends State<MobileProductsView> {
  final _store = CatalogStore.instance;
  String _q = '', _group = '', _stock = 'all';
  ProductSort _sort = ProductSort.newest;
  bool _refreshing = false;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    if (_store.isEmpty || _store.isStale(const Duration(minutes: 2))) _refresh();
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    _debounce?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    setState(() => _refreshing = true);
    try {
      await widget.apiService.refreshCatalog();
      _error = null;
    } catch (e) {
      // offline: the saved copy still works; only an empty phone has nothing to show
      _error = _store.isEmpty ? 'No product list on this phone yet. Connect to the shop once to get it.' : null;
    }
    if (mounted) setState(() => _refreshing = false);
  }

  List<ItemModel> _shown(List<ItemModel> all) {
    final words = _q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final out = all.where((p) {
      if (_group.isNotEmpty && p.itemGroup != _group) return false;
      final ok = switch (_stock) {
        'in' => p.stockAvailable > 0,
        'low' => p.stockAvailable > 0 && p.stockAvailable <= 2,
        'out' => p.stockAvailable <= 0,
        _ => true,
      };
      if (!ok) return false;
      if (words.isEmpty) return true;
      final hay = '${p.title} ${p.subtitle} ${p.itemName} ${p.itemCode} ${p.barcode} ${p.variant} ${p.supplierName} ${p.memoNo} ${p.itemGroup}'.toLowerCase();
      return words.every(hay.contains);
    }).toList();
    int byName(ItemModel a, ItemModel b) => a.itemName.toLowerCase().compareTo(b.itemName.toLowerCase());
    switch (_sort) {
      case ProductSort.newest:
        break; // the copy is already newest first
      case ProductSort.name:
        out.sort(byName);
      case ProductSort.priceHigh:
        out.sort((a, b) => b.sellingPrice.compareTo(a.sellingPrice));
      case ProductSort.priceLow:
        out.sort((a, b) => a.sellingPrice.compareTo(b.sellingPrice));
      case ProductSort.stockMost:
        out.sort((a, b) => b.stockAvailable.compareTo(a.stockAvailable));
      case ProductSort.stockLeast:
        out.sort((a, b) => a.stockAvailable.compareTo(b.stockAvailable));
      case ProductSort.supplier:
        out.sort((a, b) {
          final s = (a.supplierName.isEmpty ? '~' : a.supplierName.toLowerCase()).compareTo(b.supplierName.isEmpty ? '~' : b.supplierName.toLowerCase());
          return s != 0 ? s : byName(a, b);
        });
    }
    return out;
  }

  /// Scan any sticker: open its product with the sticker's story and printing together.
  Future<void> _scan() async {
    final code = await scanWithCamera(context);
    if (code == null || !mounted) return;
    await openProductBySticker(context, widget.apiService, code);
  }

  @override
  Widget build(BuildContext context) {
    final all = _store.products;
    final groups = ({for (final p in all) p.itemGroup}..removeAll(['', 'All Item Groups'])).toList()..sort();
    final shown = _shown(all);
    final families = _families(shown);
    final pcs = shown.fold(0.0, (s, p) => s + (p.stockAvailable > 0 ? p.stockAvailable : 0));
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: TextField(
                        key: const ValueKey('mobile_products_search'),
                        style: TextStyle(color: Zinc.text, fontSize: 16),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: 'Name, code, supplier, memo…',
                          prefixIcon: const Icon(Icons.search, size: 20),
                          filled: true,
                          fillColor: Zinc.card,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(color: Zinc.border),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide(color: Zinc.border),
                          ),
                        ),
                        onChanged: (q) {
                          _debounce?.cancel();
                          _debounce = Timer(const Duration(milliseconds: 150), () => setState(() => _q = q.trim()));
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<ProductSort>(
                    key: const ValueKey('products_sort'),
                    tooltip: 'Sort',
                    icon: Icon(Icons.swap_vert, color: _sort == ProductSort.newest ? Zinc.text : Zinc.accent),
                    initialValue: _sort,
                    onSelected: (s) => setState(() => _sort = s),
                    itemBuilder: (_) => [
                      for (final e in _sortLabels.entries) PopupMenuItem(key: ValueKey('sort_${e.key.name}'), value: e.key, child: Text(e.value)),
                    ],
                  ),
                  PopupMenuButton<String>(
                    key: const ValueKey('products_more'),
                    tooltip: 'More',
                    icon: Icon(Icons.more_vert, color: Zinc.text),
                    onSelected: (v) {
                      if (v == 'shelf') Navigator.of(context).push(MaterialPageRoute(builder: (_) => StickerCheckPage(api: widget.apiService)));
                      if (v == 'refresh') _refresh();
                      if (v == 'categories') Navigator.of(context).push(MaterialPageRoute(builder: (_) => MobileCategoriesPage(api: widget.apiService)));
                      if (v == 'price') Navigator.of(context).push(MaterialPageRoute(builder: (_) => PriceStickersPage(api: widget.apiService)));
                      if (v == 'names') {
                        Navigator.of(context)
                            .push<bool>(MaterialPageRoute(builder: (_) => ProductNamesPage(api: widget.apiService)))
                            .then((changed) => changed == true ? _refresh() : null);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        key: ValueKey('menu_categories'),
                        value: 'categories',
                        child: ListTile(leading: Icon(Icons.account_tree_outlined), title: Text('Categories'), contentPadding: EdgeInsets.zero),
                      ),
                      PopupMenuItem(
                        key: ValueKey('menu_name_products'),
                        value: 'names',
                        child: ListTile(leading: Icon(Icons.title), title: Text('Name products'), contentPadding: EdgeInsets.zero),
                      ),
                      PopupMenuItem(
                        key: ValueKey('mobile_sticker_check'),
                        value: 'shelf',
                        child: ListTile(leading: Icon(Icons.fact_check_outlined), title: Text('Shelf sticker check'), contentPadding: EdgeInsets.zero),
                      ),
                      PopupMenuItem(
                        key: ValueKey('menu_price_stickers'),
                        value: 'price',
                        child: ListTile(leading: Icon(Icons.sell_outlined), title: Text('Price stickers'), contentPadding: EdgeInsets.zero),
                      ),
                      PopupMenuItem(
                        value: 'refresh',
                        child: ListTile(leading: Icon(Icons.sync), title: Text('Refresh from the shop'), contentPadding: EdgeInsets.zero),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  for (final (v, label) in const [('all', 'All'), ('in', 'In stock'), ('low', 'Low (≤2)'), ('out', 'Sold out')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        key: ValueKey('chip_$v'),
                        label: Text(label),
                        selected: _stock == v,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => _stock = v),
                      ),
                    ),
                  Container(width: 1, margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 8), color: Zinc.border),
                  for (final g in groups)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: ChoiceChip(
                        key: ValueKey('chip_$g'),
                        label: Text(g),
                        selected: _group == g,
                        showCheckmark: false,
                        onSelected: (on) => setState(() => _group = on ? g : ''),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${families.length} products · ${pcs.toStringAsFixed(0)} pcs',
                      key: const ValueKey('products_count'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Zinc.muted, fontSize: 12.5),
                    ),
                  ),
                  if (_refreshing) SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.muted)),
                  Flexible(
                    child: Text(
                      [if (!_refreshing && _store.age != null) _ago(_store.age!), _sortLabels[_sort]!].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: TextStyle(color: Zinc.muted, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: _list(all, families)),
          ],
        ),
        Positioned(
          left: 16,
          bottom: 16,
          child: FloatingActionButton.extended(
            key: const ValueKey('mobile_scan_sticker'),
            heroTag: 'products_scan',
            backgroundColor: Zinc.text,
            foregroundColor: Zinc.canvas,
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan', style: TextStyle(fontWeight: FontWeight.w700)),
            tooltip: 'Scan a sticker: find the product, check the sticker, print',
            onPressed: widget.cameraSupported ? _scan : () => _askCode(),
          ),
        ),
      ],
    );
  }

  /// No camera (desktop preview): type the sticker number instead.
  Future<void> _askCode() async {
    final c = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sticker number'),
        content: TextField(controller: c, autofocus: true, keyboardType: TextInputType.number, onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Open')),
        ],
      ),
    );
    if (code != null && code.trim().isNotEmpty && mounted) await openProductBySticker(context, widget.apiService, code.trim());
  }

  static String _ago(DateTime t) {
    final m = DateTime.now().difference(t).inMinutes;
    return m < 1
        ? 'up to date'
        : m < 60
        ? '$m min ago'
        : m < 1440
        ? '${m ~/ 60} h ago'
        : '${m ~/ 1440} d ago';
  }

  /// One row per product: its sizes/colours (one ERPNext family) together, in the order of the first one shown.
  static List<List<ItemModel>> _families(List<ItemModel> shown) {
    final out = <String, List<ItemModel>>{};
    for (final p in shown) {
      out.putIfAbsent(p.variantOf.isNotEmpty ? p.variantOf : p.itemCode, () => []).add(p);
    }
    return out.values.toList();
  }

  Widget _list(List<ItemModel> all, List<List<ItemModel>> shown) {
    if (all.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: _refreshing
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Zinc.accent),
                    const SizedBox(height: 12),
                    Text('Getting the product list from the shop…', style: TextStyle(color: Zinc.muted)),
                  ],
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error ?? 'No products',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Zinc.muted),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _refresh, child: const Text('Try again')),
                  ],
                ),
        ),
      );
    }
    if (shown.isEmpty)
      return Center(
        child: Text('No products match', style: TextStyle(color: Zinc.muted)),
      );
    return RefreshIndicator(
      color: Zinc.accent,
      onRefresh: _refresh,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 4, bottom: 96), // room for the Scan and Add buttons
        itemCount: shown.length,
        itemExtent: 92, // fixed height: long lists scroll without measuring every row
        itemBuilder: (_, i) => _row(shown[i]),
      ),
    );
  }

  /// Category tiles take one of the brand's warm tones (blush, kraft, paper-ink…), the same tone every time.
  static const _tones = [Color(0xFFF3D9D4), Color(0xFFE9D8C1), Color(0xFFDCE3D3), Color(0xFFE4DAE6), Color(0xFFD9E2E8), Color(0xFFF1E3C6)];
  static const _tonesDark = [Color(0xFF3A2224), Color(0xFF3A3024), Color(0xFF283126), Color(0xFF32283A), Color(0xFF243039), Color(0xFF3A3322)];

  Widget _row(List<ItemModel> f) {
    final p = f.firstWhere((x) => x.stockAvailable > 0, orElse: () => f.first);
    final stock = f.fold(0.0, (a, x) => a + (x.stockAvailable > 0 ? x.stockAvailable : 0));
    final prices = [for (final x in f) x.sellingPrice]..sort();
    final out = stock <= 0, low = !out && stock <= 2;
    final stockColor = out ? Zinc.error : (low ? Zinc.warn : Zinc.ok);
    final tone = p.itemGroup.codeUnits.fold(0, (a, c) => a + c) % _tones.length;
    // Jamdani Saree / Mesi Khali · White · Free Size / Jaganeswar & Co (owner's order, 3 Dec)
    String count(String attr) {
      final n = {
        for (final x in f)
          for (final kv in x.variant.split(' · '))
            if (kv.startsWith('$attr: ')) kv,
      }.length;
      return n > 1 ? '$n ${attr.toLowerCase()}s' : '';
    }

    final sub = [
      if (p.title.isNotEmpty && p.subtitle != p.title) p.subtitle,
      if (f.length > 1) ...[count('Colour'), count('Size')] else productVariantShort(p.variant),
    ].where((x) => x.isNotEmpty).join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: DecoratedBox(
        decoration: Zinc.cardBox(radius: 16),
        child: Pressable(
          key: ValueKey('product_${p.itemCode}'),
          onTap: () => openProductPage(context, widget.apiService, p, family: f),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 10),
            child: Row(
              children: [
                if (p.image.isNotEmpty)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: StudioPicture(api: widget.apiService, kind: 'photo', id: p.image, width: 52, height: 64),
                  )
                else
                  Container(
                    width: 52,
                    height: 64,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: (Zinc.palette.isDark ? _tonesDark : _tones)[tone], borderRadius: BorderRadius.circular(12)),
                    child: Text(
                      _initials(p.itemGroup.isEmpty || p.itemGroup.startsWith('All ') ? p.displayName : p.itemGroup),
                      style: TextStyle(color: Zinc.text.withValues(alpha: .75), fontWeight: FontWeight.w600, fontSize: 16, letterSpacing: .5),
                    ),
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        p.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600, fontSize: 16, height: 1.2),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        sub.isEmpty ? p.itemGroup : sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Zinc.text.withValues(alpha: 0.8), fontSize: 13.5),
                      ),
                      if (p.supplierName.isNotEmpty)
                        Text(
                          p.supplierName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Zinc.muted, fontSize: 12.5),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      prices.first == prices.last ? Zinc.taka(prices.first) : '${Zinc.taka(prices.first)}+',
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600, fontSize: 16, fontFeatures: Zinc.tabular),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(color: stockColor, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          out ? 'Sold out' : '${stock.toStringAsFixed(0)} in stock',
                          style: TextStyle(color: out ? Zinc.error : Zinc.muted, fontSize: 12.5, fontWeight: FontWeight.w500, fontFeatures: Zinc.tabular),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _initials(String g) {
    final w = g.split(RegExp(r'[\s/&-]+')).where((x) => x.isNotEmpty).toList();
    if (w.isEmpty) return '?';
    return (w.length == 1 ? w[0].substring(0, w[0].length.clamp(1, 2)) : '${w[0][0]}${w[1][0]}').toUpperCase();
  }
}

/// "Size: Free Size · Colour: White · Quality: Standard" → "Free Size · White · Standard"
String productVariantShort(String v) => v
    .split(' · ')
    .map((x) => x.contains(': ') ? x.split(': ').last : x)
    .where((x) => x.isNotEmpty && x != 'Standard')
    .join(' · '); // the default quality says nothing

/// Any sticker: its product's page with what the sticker says (memo, supplier, sold to whom). A sold sticker shows
/// its sale with "Take it back". Unknown codes say so.
Future<void> openProductBySticker(BuildContext context, PosApiService api, String code) async {
  final messenger = ScaffoldMessenger.of(context);
  ItemModel? item;
  Map<String, dynamic>? sold;
  try {
    item = await api.lookupItem(code);
    final local = CatalogStore.instance.lookup(item.itemCode); // the till's answer has no size/colour or supplier
    if (local != null) {
      item = item.copyWith(
        variant: item.variant.isEmpty ? local.variant : null,
        supplierName: item.supplierName.isEmpty ? local.supplierName : null,
        memoNo: item.memoNo.isEmpty ? local.memoNo : null,
        title: local.title,
        subtitle: local.subtitle,
        priceSticker: local.priceSticker,
        fabric: local.fabric,
        design: local.design,
      );
    }
  } on PieceSold catch (s) {
    sold = s.piece;
    item = CatalogStore.instance.lookup('${s.piece['item_code']}');
  } catch (_) {}
  var lines = <String>[];
  try {
    lines = pieceLines(await api.scanPiece(code));
  } catch (_) {} // a product/box sticker has no memo line of its own; offline there is none either
  if (!context.mounted) return;
  if (item == null && sold == null && lines.isEmpty) {
    messenger.showSnackBar(SnackBar(content: Text('Sticker $code: not found in this shop.')));
    return;
  }
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => MobileProductPage(api: api, item: item, scanned: code, stickerLines: lines, soldPiece: sold),
    ),
  );
}

Future<void> openProductPage(BuildContext context, PosApiService api, ItemModel item, {List<ItemModel> family = const []}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => MobileProductPage(api: api, item: item, family: family),
  ),
);

/// One product: price and stock up top, the scanned sticker's story (Check), Print, stock changes, details, website.
class MobileProductPage extends StatefulWidget {
  final PosApiService api;
  final ItemModel? item; // null: a sold sticker whose product left the phone's copy
  final String? scanned;
  final List<String> stickerLines;
  final Map<String, dynamic>? soldPiece;
  final List<ItemModel> family; // its other sizes/colours: picked at the top, the page then shows that one
  const MobileProductPage({super.key, required this.api, this.item, this.scanned, this.stickerLines = const [], this.soldPiece, this.family = const []});

  @override
  State<MobileProductPage> createState() => _MobileProductPageState();
}

class _MobileProductPageState extends State<MobileProductPage> {
  late ItemModel? _p = widget.item;
  var _copies = 1;
  var _box = false, _printing = false, _tookBack = false;

  void _toast(String m, {bool error = false}) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(backgroundColor: error ? Zinc.error : null, content: Text(m)));

  Future<void> _print() async {
    setState(() => _printing = true);
    try {
      final p = _p!;
      final (where, r) = await printFromPhone(
        widget.api,
        p.priceSticker
            ? {'price': p.sellingPrice.round(), 'qty': _copies}
            : {
                'labels': [
                  {'item_code': p.itemCode, 'qty': _copies},
                ],
                'box': _box,
              },
      );
      _toast('Printed ${r['printed']} of ${r['total']} on $where.');
    } catch (e) {
      _toast('$e'.replaceAll('PosApiException: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  /// Undergarments and the like: one ৳<price> sticker for the whole family, scanned at the till to pick the item.
  Future<void> _setPriceSticker(bool on) async {
    final p = _p!;
    setState(() => _p = p.copyWith(priceSticker: on));
    try {
      await widget.api.setPriceSticker(p.itemCode, on);
      unawaited(widget.api.refreshCatalog().catchError((_) {}));
    } catch (e) {
      if (mounted) setState(() => _p = p);
      _toast('$e'.replaceAll('PosApiException: ', ''), error: true);
    }
  }

  Future<void> _takeBack() async {
    final msg = await takeBackSoldPiece(context, widget.api, PieceSold('', widget.soldPiece!));
    if (msg != null && mounted) {
      setState(() => _tookBack = true);
      _toast(msg);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final sold = widget.soldPiece;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        backgroundColor: Zinc.canvas,
        foregroundColor: Zinc.text,
        title: const Text('Product'), // the scanned number shows in the Sticker check card
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        children: [
          if (p != null) ...[
            ProductPhotos(api: widget.api, family: p.variantOf.isNotEmpty ? p.variantOf : p.itemCode, name: p.displayName),
            const SizedBox(height: 12),
            _header(p),
            if (widget.family.length > 1) ...[
              _title('Colours & sizes · ${widget.family.length}'),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final x in widget.family)
                    ChoiceChip(
                      key: ValueKey('piece_${x.itemCode}'),
                      label: Text(
                        '${productVariantShort(x.variant).isEmpty ? x.itemCode : productVariantShort(x.variant)} · ${x.stockAvailable.toStringAsFixed(0)}',
                      ),
                      selected: x.itemCode == p.itemCode,
                      onSelected: (_) => setState(() => (_p = x, _copies = 1)),
                    ),
                ],
              ),
            ],
          ] else
            _soldOnlyHeader(sold),
          if (widget.scanned != null) ...[
            _title('Sticker check · ${widget.scanned}'),
            Container(
              key: const ValueKey('sticker_check_card'),
              padding: const EdgeInsets.all(14),
              decoration: Zinc.cardBox(color: sold != null && !_tookBack ? Zinc.warn.withValues(alpha: 0.08) : null),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        sold != null && !_tookBack ? Icons.sell_outlined : Icons.verified_outlined,
                        color: sold != null && !_tookBack ? Zinc.warn : Zinc.ok,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _tookBack
                              ? 'Taken back: on the shelf again'
                              : sold != null
                              ? 'This piece was sold'
                              : 'On the shelf, OK to sell',
                          style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (final l in widget.stickerLines)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(l, style: TextStyle(color: Zinc.muted, fontSize: 13)),
                    ),
                  if (widget.stickerLines.isEmpty)
                    Text('A product or box sticker (no single piece), or no network to read the memo.', style: TextStyle(color: Zinc.muted, fontSize: 13)),
                  if (sold != null && !_tookBack) ...[
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      key: const ValueKey('btn_take_back'),
                      style: FilledButton.styleFrom(backgroundColor: Zinc.accent, foregroundColor: Zinc.onAccent, minimumSize: const Size.fromHeight(44)),
                      icon: const Icon(Icons.undo),
                      label: const Text('Customer returned it: take it back'),
                      onPressed: _takeBack,
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (p != null) ...[
            _title('Print stickers'),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: Zinc.cardBox(),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text(
                        'Copies',
                        style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600),
                      ),
                      const Spacer(),
                      IconButton.outlined(
                        key: const ValueKey('phone_print_minus'),
                        tooltip: 'Fewer',
                        onPressed: _copies > 1 ? () => setState(() => _copies--) : null,
                        icon: const Icon(Icons.remove),
                      ),
                      SizedBox(
                        width: 44,
                        child: Text(
                          '$_copies',
                          key: const ValueKey('phone_print_copies'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                        ),
                      ),
                      IconButton.outlined(
                        key: const ValueKey('phone_print_plus'),
                        tooltip: 'More',
                        onPressed: _copies < 50 ? () => setState(() => _copies++) : null,
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  Material(
                    type: MaterialType.transparency,
                    child: SwitchListTile(
                      key: const ValueKey('phone_price_sticker'),
                      contentPadding: EdgeInsets.zero,
                      value: p.priceSticker,
                      onChanged: _setPriceSticker,
                      title: Text('Price sticker only', style: TextStyle(color: Zinc.text, fontSize: 14)),
                      subtitle: Text(
                        p.priceSticker
                            ? 'Prints the shop\'s ৳${p.sellingPrice.toStringAsFixed(0)} sticker; at the till, scanning it lists everything at that price'
                            : 'For undergarments and the like: no sticker per piece',
                        style: TextStyle(color: Zinc.muted, fontSize: 12),
                      ),
                    ),
                  ),
                  if (!p.priceSticker)
                    Material(
                      type: MaterialType.transparency, // the tap ripple shows on the card
                      child: SwitchListTile(
                        key: const ValueKey('phone_print_box'),
                        contentPadding: EdgeInsets.zero,
                        value: _box,
                        onChanged: (v) => setState(() => _box = v),
                        title: Text('Box or torn-sticker replacement', style: TextStyle(color: Zinc.text, fontSize: 14)),
                        subtitle: Text('Reusable, no new piece number', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                      ),
                    ),
                  FilledButton.icon(
                    key: const ValueKey('phone_print'),
                    style: FilledButton.styleFrom(backgroundColor: Zinc.accent, foregroundColor: Zinc.onAccent, minimumSize: const Size.fromHeight(48)),
                    icon: _printing
                        ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.onAccent))
                        : const Icon(Icons.print),
                    label: Text(p.priceSticker ? 'Print $_copies × ৳${p.sellingPrice.toStringAsFixed(0)}' : 'Print $_copies'),
                    onPressed: _printing ? null : _print,
                  ),
                ],
              ),
            ),
            _title('Stock'),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: Zinc.cardBox(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  QuickStock(
                    api: widget.api,
                    itemCode: p.itemCode,
                    itemName: p.itemName,
                    stock: p.stockAvailable,
                    buyingPrice: p.buyingPrice,
                    onChanged: (n) => setState(() => _p = p.copyWith(stockAvailable: n)),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const ValueKey('btn_product_restock'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                    icon: const Icon(Icons.add_box_outlined),
                    label: const Text('More came in: add pieces'),
                    onPressed: () async {
                      final n = await openRestock(context, widget.api, name: p.itemName.split(' - ').first); // all its sizes/colours
                      if (n > 0 && mounted) {
                        _toast('Added $n piece${n == 1 ? '' : 's'}. Print their stickers above.');
                        widget.api.refreshCatalog().catchError((_) {});
                      }
                    },
                  ),
                ],
              ),
            ),
            _title('Details'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: Zinc.cardBox(),
              child: Column(
                children: [
                  if (p.buyingPrice > 0) _kv('Bought for', Zinc.taka(p.buyingPrice)),
                  if (p.buyingPrice > 0) _kv('Profit per piece', Zinc.taka(p.sellingPrice - p.buyingPrice)),
                  if (p.supplierName.isNotEmpty) _kv('Supplier', p.supplierName),
                  if (p.memoNo.isNotEmpty) _kv('Memo', p.memoNo),
                  _kv('Category', p.itemGroup),
                  if (p.brand.isNotEmpty) _kv('Brand', p.brand),
                  _kv('Code', p.itemCode),
                  if (p.barcode.isNotEmpty && p.barcode != p.itemCode) _kv('Barcode', p.barcode),
                ],
              ),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              key: const ValueKey('btn_product_website'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
              icon: const Icon(Icons.public),
              label: const Text('Website: photos & description'),
              onPressed: () => openProductWeb(context, widget.api, p.itemCode, p.itemName),
            ),
          ],
        ],
      ),
    );
  }

  /// Everything about the product (name parts, sticker name, supplier, each colour/size); then show it fresh.
  Future<void> _edit(ItemModel p) async {
    await openProductEdit(context, widget.api, p);
    final fresh = CatalogStore.instance.lookup(p.itemCode);
    if (fresh != null && mounted) setState(() => _p = fresh);
  }

  Widget _header(ItemModel p) {
    final out = p.stockAvailable <= 0, low = !out && p.stockAvailable <= 2;
    final c = out
        ? Zinc.error
        : low
        ? Zinc.warn
        : Zinc.ok;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: Zinc.cardBox(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  p.displayName,
                  key: const ValueKey('product_title'),
                  style: TextStyle(color: Zinc.text, fontSize: p.title.isEmpty ? 18 : 22, fontWeight: FontWeight.w800, height: 1.2),
                ),
              ),
              IconButton(
                key: const ValueKey('btn_edit_name'),
                tooltip: 'Edit this product',
                visualDensity: VisualDensity.compact,
                icon: Icon(p.title.isEmpty ? Icons.edit_note : Icons.edit_outlined, color: p.title.isEmpty ? Zinc.accent : Zinc.muted),
                onPressed: () => _edit(p),
              ),
            ],
          ),
          if (p.title.isNotEmpty && p.subtitle.isNotEmpty && p.subtitle != p.title)
            Text(
              p.subtitle,
              style: TextStyle(color: Zinc.text, fontSize: 15.5, fontWeight: FontWeight.w500),
            ),
          if (p.variant.isNotEmpty) ...[const SizedBox(height: 4), Text(productVariantShort(p.variant), style: TextStyle(color: Zinc.muted, fontSize: 13.5))],
          if (p.supplierName.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                [p.supplierName, if (p.memoNo.isNotEmpty) 'memo ${p.memoNo.split('-').last}'].join(' · '),
                style: TextStyle(color: Zinc.muted, fontSize: 13),
              ),
            ),
          if (p.title.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Not named yet: tap ✎ to pick its fabric and design.', style: TextStyle(color: Zinc.warn, fontSize: 12.5)),
            ),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text(
                    Zinc.taka(p.sellingPrice),
                    style: TextStyle(color: Zinc.text, fontSize: 28, fontWeight: FontWeight.w800, fontFeatures: Zinc.tabular),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: c.withValues(alpha: 0.13), borderRadius: BorderRadius.circular(20)),
                child: Text(
                  out ? 'Sold out' : '${p.stockAvailable.toStringAsFixed(0)} in stock',
                  key: const ValueKey('product_stock'),
                  style: TextStyle(color: c, fontWeight: FontWeight.w700, fontFeatures: Zinc.tabular),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _soldOnlyHeader(Map<String, dynamic>? sold) => Container(
    padding: const EdgeInsets.all(16),
    decoration: Zinc.cardBox(),
    child: Text(
      '${sold?['item_name'] ?? sold?['item_code'] ?? 'Unknown product'}',
      style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.w700),
    ),
  );

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      t.toUpperCase(),
      style: TextStyle(color: Zinc.muted, fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1),
    ),
  );

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Text(k, style: TextStyle(color: Zinc.muted)),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            v,
            textAlign: TextAlign.right,
            style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular),
          ),
        ),
      ],
    ),
  );
}

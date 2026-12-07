// v2: the phone's own copy of the catalog (server: tillpost.api.catalog.get_catalog_snapshot).
// Scan and sell from it with no network; the server stays the only truth (sales queue + sync).
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/item_model.dart';
import 'app_home.dart';

class CatalogStore extends ChangeNotifier {
  static CatalogStore? _instance;
  static CatalogStore get instance => _instance ??= CatalogStore();
  static void setInstance(CatalogStore s) => _instance = s;

  final File? _customFile;
  CatalogStore({File? file}) : _customFile = file;

  Map<String, dynamic> _items = {}; // item_code -> item json
  Map<String, String> _byBarcode = {}; // item barcode -> item_code
  Map<String, Map<String, dynamic>> _pieces = {}; // piece code -> piece json (sellable)
  Map<String, String> _soldHere = {}; // piece code -> ISO time it was sold on this phone
  String generatedAt = '', currency = 'BDT';

  bool get isEmpty => _items.isEmpty;
  int get itemCount => _items.length;
  int get pieceCount => _pieces.length;
  DateTime? get age => DateTime.tryParse(generatedAt);

  /// Older than [maxAge] (or never loaded): time to refresh when the server answers.
  bool isStale(Duration maxAge) => age == null || DateTime.now().difference(age!) > maxAge;

  File _file() {
    if (_customFile != null) return _customFile;
    final dir = Platform.isAndroid ? Directory.systemTemp.parent : Directory('$tillpostHome/.tillpost');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/catalog_snapshot.json');
  }

  /// Reads the saved copy (call once at app start). All file IO here is sync: async IO hangs under fake-async tests.
  void load() {
    try {
      final f = _file();
      if (!f.existsSync()) return;
      final body = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      _apply(body);
      _soldHere = Map<String, String>.from((body['sold_here'] as Map?) ?? {});
    } catch (e) {
      debugPrint('[Catalog] unreadable copy ignored: $e'); // the next refresh from the server replaces it
    }
  }

  /// Replaces the copy with a server snapshot (the answer of get_catalog_snapshot) and saves it.
  /// [unsyncedPieces] = pieces in sales the server has not taken yet: it still shows them in stock, so keep them gone.
  /// [soldMemory]: a piece sold on this phone stays out this long, whatever the snapshot says (it can be older than
  /// the sale). Setting offline.sold_memory_days; the server knows long before it runs out.
  void replace(Map<String, dynamic> snapshot, {Set<String> unsyncedPieces = const {}, Duration soldMemory = const Duration(days: 3)}) {
    final body = snapshot['message'] is Map ? Map<String, dynamic>.from(snapshot['message'] as Map) : snapshot;
    if (body['success'] != true) throw StateError('Catalog snapshot refused: ${body['error']}');
    // an empty answer is only believed when the server says the shop really has no products (archived, 5 Dec 2026)
    if ((body['items'] as List? ?? []).isEmpty && body['shop_empty'] != true) throw StateError('Catalog snapshot has no products: kept the old copy');
    _apply(body);
    final cutoff = DateTime.now().subtract(soldMemory);
    _soldHere.removeWhere((_, at) => (DateTime.tryParse(at) ?? DateTime(2000)).isBefore(cutoff));
    _pieces.removeWhere((code, _) => unsyncedPieces.contains(code) || _soldHere.containsKey(code));
    _save(force: true);
    notifyListeners();
  }

  void _apply(Map<String, dynamic> body) {
    _items = {for (final i in (body['items'] as List? ?? [])) (i as Map)['item_code'].toString(): Map<String, dynamic>.from(i)};
    _byBarcode = {
      for (final i in _items.values) for (final b in (i['barcodes'] as List? ?? [])) b.toString(): i['item_code'].toString(),
    };
    _pieces = {for (final p in (body['pieces'] as List? ?? [])) (p as Map)['code'].toString(): Map<String, dynamic>.from(p)};
    generatedAt = body['generated_at']?.toString() ?? '';
    currency = body['currency']?.toString() ?? 'BDT';
  }

  void _save({bool force = false}) {
    if (_items.isEmpty && !force) return; // nothing loaded yet: never overwrite a good copy with an empty one
    final body = {
      'success': true, 'generated_at': generatedAt, 'currency': currency,
      'items': _items.values.toList(), 'pieces': _pieces.values.toList(), 'sold_here': _soldHere,
    };
    final f = _file();
    final tmp = File('${f.path}.tmp')..writeAsStringSync(jsonEncode(body), flush: true);
    tmp.renameSync(f.path); // atomic: a crash never leaves half a catalog
  }

  /// Every product in the copy, newest first (the server sends them in that order). Products page lists from this.
  List<ItemModel> get products => [for (final i in _items.values) ItemModel.fromJson({...i, 'currency': currency})];

  /// What the till would get from the server for this barcode; null = not in the phone's copy
  /// (a sold or unknown piece, a packet sticker): offline we can't say more, so the caller shows "not found".
  ItemModel? lookup(String barcode) {
    final code = barcode.trim();
    final piece = _pieces[code];
    final itemCode = piece != null ? piece['item_code'].toString() : (_byBarcode[code] ?? (_items.containsKey(code) ? code : null));
    final i = itemCode == null ? null : _items[itemCode];
    if (i == null) return null;
    return ItemModel.fromJson({...i, 'currency': currency, 'barcode': code, 'piece_no': piece?['piece_no']});
  }

  /// Stock changed on this phone while offline (StockOutbox): the copy shows it until the next refresh.
  void addStock(Map<String, double> byItem) {
    for (final e in byItem.entries) {
      final i = _items[e.key];
      if (i != null) i['stock_available'] = ((i['stock_available'] as num?) ?? 0).toDouble() + e.value;
    }
    _save();
    notifyListeners();
  }

  /// A price sticker (P900) scanned with the shop out of reach: the same pick list the server gives
  /// (tillpost/api/price_stickers.py `scanned`), from this phone's copy. null = not a price-sticker code.
  ({String name, List<Map<String, dynamic>> pieces})? priceSticker(String code) {
    final m = RegExp(r'^P(\d{1,7})$', caseSensitive: false).firstMatch(code.trim());
    if (m == null) return null;
    final price = int.parse(m[1]!);
    String part(String variant, String key) =>
        RegExp('$key: ([^·]+)').firstMatch(variant)?.group(1)?.trim() ?? '';
    final rows = _items.values.where((i) =>
        i['price_sticker'] == true && ((i['stock_available'] as num?) ?? 0) > 0 && ((i['selling_price'] as num?) ?? 0).round() == price);
    final pieces = [
      for (final i in rows)
        {
          'item_code': i['item_code'],
          'item_name': '${(i['title'] ?? '').toString().isNotEmpty ? i['title'] : i['item_name']}',
          'type': [
            (i['title'] ?? '').toString().isNotEmpty ? i['title'] : '${i['item_name']}'.split(' - ').first,
            if ((i['subtitle'] ?? '').toString().isNotEmpty) i['subtitle'],
          ].join(' · '),
          'size': switch (part('${i['variant'] ?? ''}', 'Size')) { 'Free Size' => '', final s => s },
          'colour': switch (part('${i['variant'] ?? ''}', 'Colour')) { 'Standard' => '', final c => c },
          'stock': i['stock_available'],
          'price': i['selling_price'],
        },
    ]..sort((a, b) => '${a['item_name']}'.compareTo('${b['item_name']}'));
    return (name: 'Price sticker ৳$price', pieces: pieces);
  }

  /// A sale was taken on this phone, online or queued (payload of submit_sale): its pieces are gone and stock is
  /// lower until the next refresh. Saved now: after a restart a sold piece must not be sellable again.
  void applySale(Map<String, dynamic> payload) {
    final now = DateTime.now().toIso8601String();
    for (final p in (payload['pieces'] as List? ?? [])) {
      _pieces.remove(p.toString());
      _soldHere[p.toString()] = now;
    }
    for (final it in (payload['items'] as List? ?? [])) {
      final i = _items[(it as Map)['item_code']];
      if (i != null) i['stock_available'] = ((i['stock_available'] as num?) ?? 0).toDouble() - ((it['qty'] as num?) ?? 1).toDouble();
    }
    _save();
    notifyListeners();
  }
}

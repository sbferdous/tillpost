import 'dart:convert';
import 'dart:typed_data';

/// Where a product came from: the purchase memo it was bought on (shown beside every product in the sticker studio).
class StickerMemo {
  final String? memo, supplier, supplierName, memoDate;
  final int? memoLine;
  const StickerMemo({this.memo, this.supplier, this.supplierName, this.memoDate, this.memoLine});

  factory StickerMemo.fromJson(Map<String, dynamic> j) => StickerMemo(
        memo: j['memo'] as String?,
        supplier: j['supplier'] as String?,
        supplierName: j['supplier_name'] as String?,
        memoDate: j['memo_date'] as String?,
        memoLine: (j['memo_line'] as num?)?.toInt(),
      );

  /// "Gausia Market · SL4" (the supplier and the place on the memo), for one-line rows.
  String get short => [if ((supplierName ?? supplier) != null) supplierName ?? supplier!, if (memoLine != null) 'SL$memoLine'].join(' · ');
}

/// One product row in the sticker studio and its detail panel: stock, stickers made, memo, sold so far.
class StickerProduct {
  final String itemCode, family, itemName, itemGroup, details, short, barcode; // family: the product all colours/sizes belong to
  final bool shortSaved;
  final double sellingPrice, buyingPrice, stock;
  final int inStock, notPrinted, soldPieces, backPieces, toSticker;
  final StickerMemo? memo;
  final double? soldQty; // only from the product trace
  final String lastSale, lastPrinted;

  const StickerProduct({
    required this.itemCode,
    required this.itemName,
    String? family,
    this.itemGroup = '',
    this.details = '',
    this.short = '',
    this.shortSaved = false,
    this.barcode = '',
    this.sellingPrice = 0,
    this.buyingPrice = 0,
    this.stock = 0,
    this.inStock = 0,
    this.notPrinted = 0,
    this.soldPieces = 0,
    this.backPieces = 0,
    this.toSticker = 0,
    this.memo,
    this.soldQty,
    this.lastSale = '',
    this.lastPrinted = '',
  }) : family = family ?? itemCode;

  factory StickerProduct.fromJson(Map<String, dynamic> j) {
    final pc = (j['pieces'] as Map?)?.cast<String, dynamic>() ?? const {};
    int n(String k) => (pc[k] as num?)?.toInt() ?? 0;
    return StickerProduct(
      itemCode: '${j['item_code']}',
      family: j['family'] as String?,
      itemName: '${j['item_name'] ?? j['item_code']}',
      itemGroup: '${j['item_group'] ?? ''}',
      details: '${j['details'] ?? ''}',
      short: '${j['short'] ?? ''}',
      shortSaved: j['short_saved'] == true,
      barcode: '${j['barcode'] ?? ''}',
      sellingPrice: (j['selling_price'] as num?)?.toDouble() ?? 0,
      buyingPrice: (j['buying_price'] as num?)?.toDouble() ?? 0,
      stock: (j['stock'] as num?)?.toDouble() ?? 0,
      inStock: n('in_stock'),
      notPrinted: n('not_printed'),
      soldPieces: n('sold'),
      backPieces: n('back'),
      toSticker: (j['to_sticker'] as num?)?.toInt() ?? 0,
      memo: j['memo'] is Map ? StickerMemo.fromJson((j['memo'] as Map).cast<String, dynamic>()) : null,
      soldQty: (j['sold_qty'] as num?)?.toDouble(),
      lastSale: '${j['last_sale'] ?? ''}',
      lastPrinted: '${j['last_printed'] ?? ''}',
    );
  }

  /// Stickers already made for pieces still in stock (printed or on their way).
  int get stickered => inStock + notPrinted;

  double get profit => sellingPrice - buyingPrice;
}

/// One product's stickers inside a print job: the printer bytes and the piece numbers they carry.
class StickerPart {
  final String itemCode, name, short, details;
  final int qty;
  final List<String> pieceNos;
  final Uint8List bytes;
  const StickerPart({required this.itemCode, required this.name, required this.short, required this.details, required this.qty, required this.pieceNos, required this.bytes});

  factory StickerPart.fromJson(Map<String, dynamic> j) => StickerPart(
        itemCode: '${j['item_code']}',
        name: '${j['name'] ?? j['item_code']}',
        short: '${j['short'] ?? ''}',
        details: '${j['details'] ?? ''}',
        qty: (j['qty'] as num?)?.toInt() ?? 1,
        pieceNos: [for (final p in (j['piece_nos'] as List? ?? const [])) '$p'],
        bytes: base64Decode('${j['data']}'),
      );

  /// What to call it on screen: "Royal Grace · Free Size · White · Standard".
  String get label => [if (short.isNotEmpty) short else name, if (details.isNotEmpty) details].join(' · ');
}

/// A print job as the server made it: the pieces exist as "Not printed" until the printer is known to have taken them.
class StickerBatch {
  final String? job;
  final String size;
  final List<StickerPart> parts;
  const StickerBatch({required this.job, required this.size, required this.parts});

  factory StickerBatch.fromJson(Map<String, dynamic> j) => StickerBatch(
        job: j['job'] as String?,
        size: '${j['size'] ?? ''}',
        parts: [for (final p in (j['parts'] as List? ?? const [])) StickerPart.fromJson((p as Map).cast<String, dynamic>())],
      );

  int get count => parts.fold(0, (s, p) => s + p.qty);
}

/// A saved sticker size ("38x25", gap 2 mm between stickers on the roll).
class StickerSize {
  final int w, h, gap;
  const StickerSize(this.w, this.h, [this.gap = 2]);

  /// Parses "38x25" / "38×25" (null when it isn't one).
  static StickerSize? tryParse(String s, [int gap = 2]) {
    final m = RegExp(r'^\s*(\d{1,3})\s*[x×]\s*(\d{1,3})\s*$', caseSensitive: false).firstMatch(s);
    return m == null ? null : StickerSize(int.parse(m[1]!), int.parse(m[2]!), gap);
  }

  String get key => '${w}x$h';
  String get label => '$w×$h mm';

  @override
  bool operator ==(Object other) => other is StickerSize && other.w == w && other.h == h && other.gap == gap;

  @override
  int get hashCode => Object.hash(w, h, gap);
}

/// A print job that still has stickers nobody confirmed printed.
class UnprintedJob {
  final String job, size, created;
  final int notPrinted, total;
  final List<(String name, int count)> products;
  const UnprintedJob({required this.job, required this.size, required this.created, required this.notPrinted, required this.total, required this.products});

  factory UnprintedJob.fromJson(Map<String, dynamic> j) => UnprintedJob(
        job: '${j['job']}',
        size: '${j['size'] ?? ''}',
        created: '${j['created'] ?? ''}',
        notPrinted: (j['not_printed'] as num?)?.toInt() ?? 0,
        total: (j['total'] as num?)?.toInt() ?? 0,
        products: [for (final p in (j['products'] as List? ?? const [])) ('${(p as Map)['item_name']}', (p['count'] as num?)?.toInt() ?? 0)],
      );
}

/// A product with more stock than stickers seen in a shelf check: [missing] garments have no readable sticker.
class StickerGap {
  final String itemCode, itemName, details, group;
  final int stock, seen, missing;

  /// No sticker was ever made for it.
  final bool never;
  const StickerGap({required this.itemCode, required this.itemName, required this.details, required this.group, required this.stock, required this.seen, required this.missing, required this.never});

  factory StickerGap.fromJson(Map<String, dynamic> j) => StickerGap(
        itemCode: '${j['item_code']}',
        itemName: '${j['item_name']}',
        details: '${j['details'] ?? ''}',
        group: '${j['item_group'] ?? ''}',
        stock: (j['stock'] as num?)?.toInt() ?? 0,
        seen: (j['seen'] as num?)?.toInt() ?? 0,
        missing: (j['missing'] as num?)?.toInt() ?? 0,
        never: j['never'] == true,
      );
}

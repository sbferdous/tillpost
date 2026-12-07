/// A product family as the fix editor shows it: the whole-product fields and one row per size/colour/quality piece.
class EditorFamily {
  final String itemCode, itemName, itemGroup, brand, description, short, shortGuess;
  final double vatRate;
  const EditorFamily({
    required this.itemCode,
    required this.itemName,
    required this.itemGroup,
    this.brand = '',
    this.description = '',
    this.short = '',
    this.shortGuess = '',
    this.vatRate = 0,
  });

  factory EditorFamily.fromJson(Map<String, dynamic> j) => EditorFamily(
        itemCode: '${j['item_code']}',
        itemName: '${j['item_name'] ?? ''}',
        itemGroup: '${j['item_group'] ?? ''}',
        brand: '${j['brand'] ?? ''}',
        description: '${j['description'] ?? ''}',
        short: '${j['short'] ?? ''}',
        shortGuess: '${j['short_guess'] ?? ''}',
        vatRate: (j['vat_rate'] as num?)?.toDouble() ?? 0,
      );
}

class EditorVariant {
  final String itemCode, itemName, colour, size, quality, barcode;
  final double sellingPrice, buyingPrice, stock;
  final bool isDisabled;
  final int stickered, sold;
  const EditorVariant({
    required this.itemCode,
    required this.itemName,
    this.colour = '',
    this.size = '',
    this.quality = '',
    this.barcode = '',
    this.sellingPrice = 0,
    this.buyingPrice = 0,
    this.stock = 0,
    this.isDisabled = false,
    this.stickered = 0,
    this.sold = 0,
  });

  factory EditorVariant.fromJson(Map<String, dynamic> j) {
    final p = (j['pieces'] as Map?)?.cast<String, dynamic>() ?? const {};
    int n(String k) => (p[k] as num?)?.toInt() ?? 0;
    return EditorVariant(
      itemCode: '${j['item_code']}',
      itemName: '${j['item_name'] ?? ''}',
      colour: '${j['colour'] ?? ''}',
      size: '${j['size'] ?? ''}',
      quality: '${j['quality'] ?? ''}',
      barcode: '${j['barcode'] ?? ''}',
      sellingPrice: (j['selling_price'] as num?)?.toDouble() ?? 0,
      buyingPrice: (j['buying_price'] as num?)?.toDouble() ?? 0,
      stock: (j['stock'] as num?)?.toDouble() ?? 0,
      isDisabled: j['is_disabled'] == true,
      stickered: n('in_stock') + n('not_printed'),
      sold: n('sold'),
    );
  }
}

class EditorData {
  final bool isFamily;
  final EditorFamily family;
  final List<EditorVariant> variants;
  final Map<String, List<String>> options; // Colour / Size / Quality values the shop already has
  final List<String> sizesAllowed; // sizes of the product's category
  const EditorData({required this.isFamily, required this.family, required this.variants, required this.options, required this.sizesAllowed});

  factory EditorData.fromJson(Map<String, dynamic> j) => EditorData(
        isFamily: j['is_family'] == true,
        family: EditorFamily.fromJson((j['family'] as Map).cast<String, dynamic>()),
        variants: [for (final v in (j['variants'] as List)) EditorVariant.fromJson((v as Map).cast<String, dynamic>())],
        options: {for (final e in ((j['options'] as Map?) ?? const {}).entries) '${e.key}': [for (final v in (e.value as List)) '$v']},
        sizesAllowed: [for (final s in (j['sizes_allowed'] as List? ?? const [])) '$s'],
      );
}

/// What a save did: how many pieces changed, which names, and which printed stickers now carry old text.
class FixResult {
  final int changedItems;
  final List<({String oldName, String newName})> names;
  final List<String> reprintPieces;
  final String message;
  const FixResult({required this.changedItems, required this.names, required this.reprintPieces, required this.message});

  factory FixResult.fromJson(Map<String, dynamic> j) => FixResult(
        changedItems: (j['changed_items'] as num?)?.toInt() ?? 0,
        names: [for (final n in (j['names'] as List? ?? const [])) (oldName: '${(n as Map)['old']}', newName: '${n['new']}')],
        reprintPieces: [for (final p in (((j['reprint'] as Map?)?['piece_nos']) as List? ?? const [])) '$p'],
        message: '${j['message'] ?? ''}',
      );
}

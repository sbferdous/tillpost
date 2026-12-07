class ItemModel {
  final String itemCode;
  final String itemName;
  final String itemGroup;
  final double sellingPrice;
  final double buyingPrice;
  final String currency;
  final double stockAvailable;
  final String uom;
  final String barcode;
  final String brand;
  final bool hasVariants;
  final String variantOf;
  final String variant; // e.g. "Size: M · Colour: Navy"
  /// VAT % added on top of the selling price at checkout (0 = no VAT).
  final double vatRate;

  /// The piece sticker that was scanned for this product (every sticker is one piece); null = product barcode.
  final String? pieceNo;

  /// Who gave it to us and on which purchase memo (from its latest memo line); empty when it has none.
  final String supplierName, memoNo;

  /// Built on the server from the picked Fabric / Category / Design (settings patterns); title '' = not named yet.
  final String title, subtitle, fabric, design;

  /// Its family gets one ৳<price> sticker for all (undergarments), no sticker per piece.
  final bool priceSticker;

  /// The family's cover photo: its File id for StudioPicture (kind 'photo'); '' = no photo yet.
  final String image;

  /// What people read: the built title, else the ERPNext name (a size/colour piece: only its product part,
  /// "Saree - Red - M - Standard" -> "Saree"; the colour and size show on their own line).
  String get displayName => title.isNotEmpty ? title : (variantOf.isNotEmpty ? itemName.split(' - ').first : itemName);

  const ItemModel({
    required this.itemCode,
    required this.itemName,
    required this.itemGroup,
    required this.sellingPrice,
    this.buyingPrice = 0.0,
    required this.currency,
    required this.stockAvailable,
    required this.uom,
    this.barcode = '',
    this.brand = '',
    this.hasVariants = false,
    this.variantOf = '',
    this.variant = '',
    this.vatRate = 0.0,
    this.pieceNo,
    this.supplierName = '',
    this.memoNo = '',
    this.title = '',
    this.subtitle = '',
    this.priceSticker = false,
    this.fabric = '',
    this.design = '',
    this.image = '',
  });

  factory ItemModel.fromJson(Map<String, dynamic> json) {
    // Handle root data, nested message.data, or direct object
    Map<String, dynamic> rawData = json;
    if (json['data'] is Map<String, dynamic>) {
      rawData = json['data'] as Map<String, dynamic>;
    } else if (json['message'] is Map<String, dynamic>) {
      final msg = json['message'] as Map<String, dynamic>;
      if (msg['data'] is Map<String, dynamic>) {
        rawData = msg['data'] as Map<String, dynamic>;
      } else {
        rawData = msg;
      }
    }

    return ItemModel(
      itemCode: rawData['item_code']?.toString() ?? '',
      itemName: rawData['item_name']?.toString() ?? '',
      itemGroup: rawData['item_group']?.toString() ?? '',
      sellingPrice: (rawData['selling_price'] as num?)?.toDouble() ?? 0.0,
      buyingPrice: (rawData['buying_price'] as num?)?.toDouble() ?? 0.0,
      currency: rawData['currency']?.toString() ?? 'BDT',
      stockAvailable: (rawData['stock_available'] as num?)?.toDouble() ?? 0.0,
      uom: rawData['uom']?.toString() ?? 'Nos',
      barcode: rawData['barcode']?.toString() ?? '',
      brand: rawData['brand']?.toString() ?? '',
      hasVariants: rawData['has_variants'] == true || rawData['has_variants'] == 1,
      variantOf: rawData['variant_of']?.toString() ?? '',
      variant: rawData['variant']?.toString() ?? '',
      vatRate: (rawData['vat_rate'] as num?)?.toDouble() ?? 0.0,
      pieceNo: rawData['piece_no']?.toString(),
      supplierName: rawData['supplier_name']?.toString() ?? '',
      memoNo: rawData['memo_no']?.toString() ?? '',
      title: rawData['title']?.toString() ?? '',
      subtitle: rawData['subtitle']?.toString() ?? '',
      priceSticker: rawData['price_sticker'] == true,
      fabric: rawData['fabric']?.toString() ?? '',
      design: rawData['design']?.toString() ?? '',
      image: rawData['image']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'item_code': itemCode,
      'item_name': itemName,
      'item_group': itemGroup,
      'selling_price': sellingPrice,
      'buying_price': buyingPrice,
      'currency': currency,
      'stock_available': stockAvailable,
      'uom': uom,
      'barcode': barcode,
      'brand': brand,
      'has_variants': hasVariants,
      'variant_of': variantOf,
      'variant': variant,
      'vat_rate': vatRate,
      'piece_no': pieceNo,
      'image': image,
    };
  }

  ItemModel copyWith({
    String? itemCode,
    String? itemName,
    String? itemGroup,
    double? sellingPrice,
    double? buyingPrice,
    String? currency,
    double? stockAvailable,
    String? uom,
    String? barcode,
    String? brand,
    bool? hasVariants,
    String? variantOf,
    String? variant,
    double? vatRate,
    String? pieceNo,
    String? supplierName,
    String? memoNo,
    String? title,
    String? subtitle,
    bool? priceSticker,
    String? fabric,
    String? design,
    String? image,
  }) {
    return ItemModel(
      itemCode: itemCode ?? this.itemCode,
      itemName: itemName ?? this.itemName,
      itemGroup: itemGroup ?? this.itemGroup,
      sellingPrice: sellingPrice ?? this.sellingPrice,
      buyingPrice: buyingPrice ?? this.buyingPrice,
      currency: currency ?? this.currency,
      stockAvailable: stockAvailable ?? this.stockAvailable,
      uom: uom ?? this.uom,
      barcode: barcode ?? this.barcode,
      brand: brand ?? this.brand,
      hasVariants: hasVariants ?? this.hasVariants,
      variantOf: variantOf ?? this.variantOf,
      variant: variant ?? this.variant,
      vatRate: vatRate ?? this.vatRate,
      pieceNo: pieceNo ?? this.pieceNo,
      supplierName: supplierName ?? this.supplierName,
      memoNo: memoNo ?? this.memoNo,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      priceSticker: priceSticker ?? this.priceSticker,
      fabric: fabric ?? this.fabric,
      design: design ?? this.design,
      image: image ?? this.image,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ItemModel &&
          runtimeType == other.runtimeType &&
          itemCode == other.itemCode;

  @override
  int get hashCode => itemCode.hashCode;

  @override
  String toString() =>
      'ItemModel($itemCode, $itemName, ৳$sellingPrice, stock: $stockAvailable $uom)';
}

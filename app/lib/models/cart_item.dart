import 'item_model.dart';

class CartItem {
  final ItemModel item;
  final int qty;

  /// Piece stickers scanned for this line (at most qty); pieces sold without a sticker scan aren't listed.
  final List<String> pieces;

  const CartItem({
    required this.item,
    required this.qty,
    this.pieces = const [],
  });

  double get lineTotal => item.sellingPrice * qty;
  String get itemCode => item.itemCode;
  String get itemName => item.itemName;
  double get unitPrice => item.sellingPrice;
  String get uom => item.uom;
  int get quantity => qty;

  CartItem copyWith({
    ItemModel? item,
    int? qty,
    List<String>? pieces,
  }) {
    return CartItem(
      item: item ?? this.item,
      qty: qty ?? this.qty,
      pieces: pieces ?? this.pieces,
    );
  }

  Map<String, dynamic> toSaleItemPayload() {
    return {
      'item_code': item.itemCode,
      'qty': qty,
      'rate': item.sellingPrice,
      if (item.itemCode.startsWith('QUICK-SALE')) 'item_name': item.itemName, // a quick sale: the typed name is the record
    };
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is CartItem &&
          runtimeType == other.runtimeType &&
          item == other.item &&
          qty == other.qty;

  @override
  int get hashCode => Object.hash(item, qty);

  @override
  String toString() => 'CartItem(${item.itemCode}, qty: $qty, lineTotal: ৳$lineTotal)';
}

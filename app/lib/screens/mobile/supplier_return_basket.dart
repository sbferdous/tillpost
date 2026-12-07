import 'package:flutter/foundation.dart';

import '../../models/purchase_model.dart';

/// One scanned piece (or, for an older sticker with only a product barcode, a product counted by quantity).
class BasketLine {
  final String? pieceNo; // null = an older sticker: no piece number, counted by quantity
  final String itemCode, itemName;
  final int? memoLine; // SL: the place on the memo
  final double buyRate;
  int qty;
  BasketLine({this.pieceNo, required this.itemCode, required this.itemName, this.memoLine, this.buyRate = 0, this.qty = 1});

  double get value => buyRate * qty;
}

/// Everything scanned from one memo (a supplier return is booked against one memo at a time).
class MemoBasket {
  final String memo, supplierName, memoDate;
  final List<BasketLine> lines = [];
  MemoBasket(this.memo, this.supplierName, this.memoDate);

  int get pieces => lines.fold(0, (s, l) => s + l.qty);
  double get value => lines.fold(0.0, (s, l) => s + l.value);
}

/// What goes to the server for one memo, and what could not be matched to a line of that memo.
class ReturnPayload {
  final List<Map<String, dynamic>> items;
  final List<String> pieceNos;
  final List<String> problems;
  const ReturnPayload(this.items, this.pieceNos, this.problems);
}

/// The return basket: scanned stickers grouped by memo. Pure logic (no screens, no network) so the rules are tested
/// on their own: what is refused and why, how old stickers count, and how a memo's pieces map onto its lines.
class ReturnBasket extends ChangeNotifier {
  final Map<String, MemoBasket> memos = {};

  int get pieces => memos.values.fold(0, (s, m) => s + m.pieces);
  bool get isEmpty => memos.isEmpty;

  bool hasPiece(String no) => memos.values.any((m) => m.lines.any((l) => l.pieceNo == no));

  /// Adds a scanned sticker ([piece] is the server's scan_piece answer). Returns why it was refused, or null when added.
  String? add(Map<String, dynamic> piece) {
    final name = '${piece['item_name'] ?? piece['item_code']}';
    final no = piece['piece_no'] as String?;
    final status = piece['status'] as String?;
    final memo = piece['purchase_invoice'] as String?;
    if (status == 'Sold') {
      return '$name was sold on ${piece['sale_date'] ?? 'an earlier day'} to ${piece['customer_name'] ?? 'a customer'}: take it back at the Counter first.';
    }
    if (status == 'Back to supplier') return '$name already went back to the supplier.';
    if (status == 'Not printed') return '$name has no sticker yet (not printed).';
    if (memo == null) return '$name has no purchase memo: it was listed without one, so it cannot be returned to a supplier.';
    if (no != null && hasPiece(no)) return 'Sticker $no is already in the list.';

    final m = memos.putIfAbsent(memo, () => MemoBasket(memo, '${piece['supplier_name'] ?? piece['supplier'] ?? ''}', '${piece['memo_date'] ?? ''}'));
    if (no == null) {
      // an older sticker is the same for every piece of that product: scanning it again adds one more
      final same = m.lines.where((l) => l.pieceNo == null && l.itemCode == piece['item_code']).firstOrNull;
      if (same != null) {
        same.qty++;
        notifyListeners();
        return null;
      }
    }
    m.lines.add(BasketLine(
        pieceNo: no,
        itemCode: '${piece['item_code']}',
        itemName: name,
        memoLine: (piece['memo_line'] as num?)?.toInt(),
        buyRate: (piece['buy_rate'] as num?)?.toDouble() ?? 0));
    notifyListeners();
    return null;
  }

  void remove(String memo, BasketLine line) {
    memos[memo]?.lines.remove(line);
    if (memos[memo]?.lines.isEmpty ?? false) memos.remove(memo);
    notifyListeners();
  }

  void setQty(BasketLine line, int qty) {
    line.qty = qty.clamp(1, 999);
    notifyListeners();
  }

  void clearMemo(String memo) {
    memos.remove(memo);
    notifyListeners();
  }

  void clear() {
    memos.clear();
    notifyListeners();
  }

  /// A memo's lines in the shape create_purchase_return / create_purchase_exchange expect. [eligible] is what the server
  /// says can still go back from that memo. A product sorted out of a pending memo line goes back as pieces of that
  /// line (several colours/sizes can share one line); a product bought as itself goes back by quantity.
  static ReturnPayload payloadFor(MemoBasket m, List<EligiblePurchaseReturnItem> eligible) {
    final byLine = <String, Map<String, dynamic>>{};
    final problems = <String>[];
    final qtyByItem = <String, int>{};
    final nameOf = <String, String>{};
    for (final l in m.lines) {
      qtyByItem[l.itemCode] = (qtyByItem[l.itemCode] ?? 0) + l.qty;
      nameOf[l.itemCode] = l.itemName;
    }
    for (final e in qtyByItem.entries) {
      final code = e.key, qty = e.value;
      final direct = eligible.where((x) => x.itemCode == code).firstOrNull;
      final line = direct ?? eligible.where((x) => x.pieces.any((p) => p.itemCode == code)).firstOrNull;
      if (line == null) {
        problems.add("${nameOf[code]}: not on a line of memo ${m.memo} that can still go back (already returned?).");
        continue;
      }
      final entry = byLine.putIfAbsent(line.purchaseInvoiceItem, () => {'purchase_invoice_item': line.purchaseInvoiceItem, 'qty': 0, 'pieces': <Map<String, dynamic>>[]});
      if (direct != null && line.pieces.isEmpty) {
        if (qty > line.maxReturnableQty) {
          problems.add('${nameOf[code]}: only ${line.maxReturnableQty.toStringAsFixed(0)} can go back from this memo.');
          continue;
        }
        entry['qty'] = (entry['qty'] as int) + qty;
      } else {
        final stock = line.pieces.where((p) => p.itemCode == code).firstOrNull?.stock ?? 0;
        if (qty > stock) {
          problems.add('${nameOf[code]}: only ${stock.toStringAsFixed(0)} in stock to send back.');
          continue;
        }
        (entry['pieces'] as List<Map<String, dynamic>>).add({'item_code': code, 'qty': qty});
        entry['qty'] = (entry['qty'] as int) + qty;
      }
    }
    final items = [
      for (final v in byLine.values)
        if ((v['qty'] as int) > 0) {if ((v['pieces'] as List).isEmpty) ...{'purchase_invoice_item': v['purchase_invoice_item'], 'qty': v['qty']} else ...v}
    ];
    return ReturnPayload(items, [for (final l in m.lines) ?l.pieceNo], problems);
  }
}

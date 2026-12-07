import 'package:app/models/purchase_model.dart';
import 'package:app/screens/mobile/supplier_return_basket.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _piece(String no, String code, {String memo = 'M1', int sl = 4, String? status = 'In stock', double rate = 2200, String supplier = 'Gausia Market'}) => {
      'piece_no': no, 'item_code': code, 'item_name': 'Royal Grace $code', 'status': status, 'purchase_invoice': memo,
      'memo_line': sl, 'buy_rate': rate, 'supplier_name': supplier, 'memo_date': '2026-11-10',
    };

EligiblePurchaseReturnItem _line(String row, String code, {double max = 5, List<(String, double)> variants = const []}) => EligiblePurchaseReturnItem(
    purchaseInvoiceItem: row, itemCode: code, itemName: code, rate: 2200, originalQty: 5, alreadyReturnedQty: 0, remainingInvoiceQty: max,
    currentStock: 5, maxReturnableQty: max, pieces: [for (final v in variants) (itemCode: v.$1, itemName: v.$1, stock: v.$2)]);

void main() {
  test('refusals say why, in plain words', () {
    final b = ReturnBasket();
    expect(b.add({..._piece('2000000001', 'A'), 'status': 'Sold', 'customer_name': 'Rina', 'sale_date': '2026-11-12'}), contains('take it back at the Counter first'));
    expect(b.add(_piece('2000000002', 'A', status: 'Back to supplier')), contains('already went back'));
    expect(b.add(_piece('2000000003', 'A', status: 'Not printed')), contains('no sticker yet'));
    expect(b.add({..._piece('2000000004', 'A'), 'purchase_invoice': null}), contains('no purchase memo'));
    expect(b.isEmpty, isTrue, reason: 'a refused sticker never enters the list');
  });

  test('stickers are grouped by memo; the same sticker twice is refused', () {
    final b = ReturnBasket();
    expect(b.add(_piece('2000000001', 'A')), isNull);
    expect(b.add(_piece('2000000002', 'B', sl: 5)), isNull);
    expect(b.add(_piece('2000000009', 'C', memo: 'M2', supplier: 'Other')), isNull);
    expect(b.add(_piece('2000000001', 'A')), contains('already in the list'));
    expect(b.memos.keys, ['M1', 'M2']);
    expect((b.memos['M1']!.pieces, b.memos['M1']!.value, b.pieces), (2, 4400.0, 3));
    expect(b.memos['M1']!.lines.map((l) => l.memoLine), [4, 5]);
  });

  test('an older sticker (no piece number) counts by quantity: scanning it again adds one', () {
    final b = ReturnBasket();
    final old = {..._piece('x', 'OLD'), 'piece_no': null, 'status': null};
    expect(b.add(old), isNull);
    expect(b.add(old), isNull);
    expect(b.memos['M1']!.lines.single.qty, 2);
    expect(b.pieces, 2);
    b.setQty(b.memos['M1']!.lines.single, 5);
    expect(b.pieces, 5);
    b.remove('M1', b.memos['M1']!.lines.single);
    expect(b.isEmpty, isTrue, reason: 'an empty memo disappears');
  });

  group('payload for the server', () {
    test('pieces sorted out of a pending memo line go back as pieces of that line (several variants share it)', () {
      final b = ReturnBasket();
      b.add(_piece('2000000001', 'WHITE'));
      b.add(_piece('2000000002', 'WHITE'));
      b.add(_piece('2000000003', 'RED'));
      final p = ReturnBasket.payloadFor(b.memos['M1']!, [
        _line('ROW1', 'PND-1', variants: [('WHITE', 3), ('RED', 2)]),
        _line('ROW2', 'OTHER'),
      ]);
      expect(p.problems, isEmpty);
      expect(p.items, [
        {
          'purchase_invoice_item': 'ROW1',
          'qty': 3,
          'pieces': [
            {'item_code': 'WHITE', 'qty': 2},
            {'item_code': 'RED', 'qty': 1},
          ],
        }
      ]);
      expect(p.pieceNos, ['2000000001', '2000000002', '2000000003']);
    });

    test('a product bought as itself goes back by quantity', () {
      final b = ReturnBasket();
      b.add(_piece('2000000001', 'DIRECT'));
      final p = ReturnBasket.payloadFor(b.memos['M1']!, [_line('ROW9', 'DIRECT')]);
      expect(p.items, [
        {'purchase_invoice_item': 'ROW9', 'qty': 1}
      ]);
    });

    test('what cannot go back is named, not silently dropped', () {
      final b = ReturnBasket();
      b.add(_piece('2000000001', 'GONE'));
      b.add(_piece('2000000002', 'WHITE'));
      b.add(_piece('2000000003', 'WHITE'));
      final p = ReturnBasket.payloadFor(b.memos['M1']!, [_line('ROW1', 'PND-1', variants: [('WHITE', 1)])]);
      expect(p.problems.length, 2);
      expect(p.problems.any((x) => x.contains('GONE') && x.contains('not on a line')), isTrue);
      expect(p.problems.any((x) => x.contains('only 1 in stock')), isTrue, reason: '2 scanned but 1 left in stock');
      expect(p.items, isEmpty);
    });
  });
}

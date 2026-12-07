import 'package:flutter/material.dart';
import '../screens/mobile/mobile_theme.dart';

import '../services/pos_api_service.dart';

/// A sold piece's sticker was scanned: the customer brought it back. Shows the sale it left in and, on "Take it
/// back", returns exactly that piece against that sale. Returns what to tell the cashier (refund split, exchange
/// hint), or null when cancelled. For an exchange the cashier then scans the new piece as a normal sale.
Future<String?> takeBackSoldPiece(BuildContext context, PosApiService api, PieceSold sold) async {
  final p = sold.piece;
  final paid = (p['paid'] as num?)?.toStringAsFixed(0) ?? '?';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: Zinc.raised,
      title: Text('Already sold: return or exchange?', style: TextStyle(color: Zinc.text, fontSize: 17)),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final line in [
          '${p['item_name'] ?? p['item_code']}',
          'Sold ${p['sale_date'] ?? ''} · ${p['sales_invoice'] ?? ''}',
          'Customer: ${p['customer_name'] ?? 'Walk-in'} · paid ৳$paid',
          'Sticker ${p['piece_no']}  ${p['tag_code'] ?? ''}',
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(line, style: TextStyle(color: Zinc.text, fontSize: 13)),
          ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          key: const ValueKey('btn_take_back_piece'),
          style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Take it back'),
        ),
      ],
    ),
  );
  if (ok != true) return null;
  final res = await api.createSalesReturn(
    invoiceId: '${p['sales_invoice']}',
    items: [{'item_code': p['item_code'], 'qty': 1}],
    remarks: 'Piece ${p['piece_no']} brought back at the counter',
    pieces: ['${p['piece_no']}'],
  );
  return [
    'Returned ${res['return_invoice_id'] ?? ''}',
    for (final r in (res['refunds'] as List? ?? const [])) 'Give back ${r['mode_of_payment']} ${r['amount']}',
    if (((res['credit_to_dues'] as num?) ?? 0) > 0) 'Taken off dues ${res['credit_to_dues']}',
    'Exchange: scan the new piece now',
  ].join(' · ');
}

/// What a scanned sticker tells, as lines: where the piece came from and where it went.
List<String> pieceLines(Map<String, dynamic> p) {
  final memo = p['purchase_invoice'];
  return [
    if (p['piece_no'] != null) 'Sticker ${p['piece_no']}  ${p['tag_code'] ?? ''}',
    'Supplier: ${p['supplier_name'] ?? p['supplier'] ?? 'not known'}',
    if (memo != null) 'Memo $memo · ${p['memo_date'] ?? ''} · place SL${p['memo_line'] ?? '?'}',
    if (p['buy_rate'] != null) 'Bought for ৳${(p['buy_rate'] as num).toStringAsFixed(0)}',
    if (p['status'] != null) 'Now: ${p['status']}',
    if (p['status'] == 'Sold') 'Sold ${p['sale_date'] ?? ''} to ${p['customer_name'] ?? 'Walk-in'} (${p['sales_invoice']})',
    if (memo == null) 'No memo found: this product was listed without a purchase memo.',
  ];
}

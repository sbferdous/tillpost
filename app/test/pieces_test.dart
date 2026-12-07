import 'dart:convert';

import 'package:app/models/item_model.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/piece_return.dart';
import 'package:app/widgets/sticker_names_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) =>
    http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

ItemModel _piece(String no) => ItemModel(
    itemCode: 'RG-WHI', itemName: 'Royal Grace', itemGroup: 'Saree', sellingPrice: 4500, currency: 'BDT',
    stockAvailable: 2, uom: 'Nos', pieceNo: no);

void main() {
  test('cart keeps each scanned sticker once and trims them with the quantity', () {
    final cart = CartController();
    cart.addItemWithQty(_piece('2000000001'), 1);
    cart.addItemWithQty(_piece('2000000002'), 1);
    expect(cart.items.single.qty, 2);
    expect(cart.pieces, ['2000000001', '2000000002']);
    expect(cart.hasPiece('2000000002'), isTrue);
    cart.updateQuantity('RG-WHI', 1);
    expect(cart.pieces, ['2000000001'], reason: 'one piece left in the cart, one sticker');
  });

  test('a sold sticker comes back as PieceSold with its sale', () async {
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((_) async => _json({
            'success': false, 'already_sold': true, 'error': 'This piece was sold on 2026-11-18 (SINV-1).',
            'piece': {'piece_no': '2000000001', 'item_code': 'RG-WHI', 'sales_invoice': 'SINV-1', 'paid': 4500},
          })),
    );
    await expectLater(api.lookupItem('2000000001'),
        throwsA(isA<PieceSold>().having((e) => e.piece['sales_invoice'], 'sale', 'SINV-1')));
  });

  testWidgets('take it back returns exactly that piece against its sale', (tester) async {
    Map<String, dynamic>? sent;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return _json({'success': true, 'return_invoice_id': 'SINV-RET-1', 'refunds': [{'mode_of_payment': 'Cash', 'amount': 4500}], 'credit_to_dues': 0});
      }),
    );
    final sold = PieceSold('sold', {'piece_no': '2000000001', 'item_code': 'RG-WHI', 'item_name': 'Royal Grace',
        'sales_invoice': 'SINV-1', 'sale_date': '2026-11-18', 'customer_name': 'Rina', 'paid': 4500, 'tag_code': 'FER02010-SL4-Q2'});
    String? msg;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (ctx) => TextButton(
        onPressed: () async => msg = await takeBackSoldPiece(ctx, api, sold), child: const Text('scan')))));
    await tester.tap(find.text('scan'));
    await tester.pumpAndSettle();
    expect(find.textContaining('paid ৳4500'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('btn_take_back_piece')));
    await tester.pumpAndSettle();
    expect(sent!['invoice_id'], 'SINV-1');
    expect(sent!['pieces'], ['2000000001']);
    expect(sent!['items'], [{'item_code': 'RG-WHI', 'qty': 1}]);
    expect(msg, contains('Give back Cash 4500'));
    expect(msg, contains('scan the new piece'));
  });

  testWidgets('sticker names: unchecked ones get the guess, saving sends every name', (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? saved;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.endsWith('save_sticker_names')) {
          saved = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'success': true, 'saved': 2});
        }
        return _json({'success': true, 'names': [
          {'item_code': 'TMPL-MESI', 'item_name': 'MESI KHALI JAMDANI ROYAL GRACE-SL4', 'tag_name': '', 'guess': 'Royal Grace'},
          {'item_code': 'TMPL-HAND', 'item_name': 'HANDWOVEN SHAWL -SL14', 'tag_name': 'Handwoven Shawl', 'guess': 'Handwoven Shawl'},
        ]});
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StickerNamesDialog(api: api))));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Royal Grace'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('sticker_name_TMPL-MESI')), 'Royal Grace Jamdani');
    await tester.tap(find.byKey(const ValueKey('btn_save_sticker_names')));
    await tester.pumpAndSettle();
    expect(saved!['names'], [
      {'item_code': 'TMPL-MESI', 'tag_name': 'Royal Grace Jamdani'},
      {'item_code': 'TMPL-HAND', 'tag_name': 'Handwoven Shawl'},
    ]);
  });
}

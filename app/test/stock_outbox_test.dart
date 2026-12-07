import 'dart:convert';
import 'dart:io';

import 'package:app/screens/mobile/mobile_restock.dart';
import 'package:app/services/catalog_store.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/stock_outbox.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  var online = false;
  final sent = <Map<String, dynamic>>[];

  setUp(() {
    dir = Directory.systemTemp.createTempSync('stock_outbox');
    online = false;
    sent.clear();
    StockOutbox.instance = StockOutbox(File('${dir.path}/stock_outbox.json'));
    CatalogStore.setInstance(CatalogStore(file: File('${dir.path}/catalog.json'))
      ..replace({
        'success': true,
        'items': [
          {'item_code': 'KURTI-M', 'item_name': 'Cotton Kurti - M', 'variant': 'Size: M', 'selling_price': 900.0, 'stock_available': 2.0},
        ],
        'pieces': [],
      }));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  PosApiService api() => PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          if (!online) throw const SocketException('no shop');
          sent.add(jsonDecode(req.body) as Map<String, dynamic>);
          return http.Response(jsonEncode({'message': {'success': true, 'voucher_no': 'MAT-1'}}), 200, headers: {'content-type': 'application/json'});
        }),
      );

  testWidgets('restock offline: kept on the phone, stock shows at once, sent once when the shop is back', (tester) async {
    final a = api();
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: RestockSheet(api: a, name: 'Cotton Kurti'))));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Shop out of reach'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('rs_plus_KURTI-M')));
    await tester.tap(find.byKey(const ValueKey('rs_plus_KURTI-M')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('rs_save')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(StockOutbox.instance.pending, 1);
    expect(CatalogStore.instance.lookup('KURTI-M')!.stockAvailable, 4, reason: 'the phone copy counts them now');

    await tester.runAsync(() => StockOutbox.instance.flush(a));
    expect(StockOutbox.instance.pending, 1, reason: 'still offline: kept');
    online = true;
    await tester.runAsync(() => StockOutbox.instance.flush(a));
    expect(StockOutbox.instance.pending, 0);
    expect(sent, hasLength(1));
    expect(sent.single['items'], [{'item_code': 'KURTI-M', 'qty': 2}]);
    expect('${sent.single['client_tx_id']}', startsWith('phone-stock-'));
    expect(StockOutbox(File('${dir.path}/stock_outbox.json')).pending, 0, reason: 'the file is emptied too');
  });
}

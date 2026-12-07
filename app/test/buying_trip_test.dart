import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/mobile/mobile_buying_trip.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

/// Fake shop server; `failShop` makes that shop's memo fail (dropped connection).
PosApiService _api(List<Map<String, dynamic>> posts, {String? failShop}) => PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (req.method != 'POST') return _json({'success': false});
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        posts.add({'method': m, ...body});
        if (m == 'create_purchase_intake') {
          if (body['supplier'] == failShop) throw http.ClientException('no route to host');
          return _json({'success': true, 'invoice_id': 'PINV-${posts.length}'});
        }
        return _json({'success': true});
      }),
    );

BuyingTrip _trip() => BuyingTrip(id: 'T1', date: '2026-11-08', lines: [
      const TripLine(shop: 'Rahim Fashion', category: 'Saree', name: 'Red Jamdani', buy: 2500, sell: 3800),
      const TripLine(shop: 'Rahim Fashion', category: 'Kurti', qty: 3, buy: 600),
      const TripLine(shop: 'বসুন্ধরা শাড়ি ঘর', category: 'Saree', qty: 2, buy: 1800),
    ], pay: {'বসুন্ধরা শাড়ি ঘর': 'due', 'Rahim Fashion': 'bKash - DS'}, transport: 150);

void main() {
  test('one memo per shop: priced pieces are ready to sell, the rest pending; due shops unpaid; fare goes to Money', () async {
    final posts = <Map<String, dynamic>>[];
    final trip = _trip();
    await sendTrip(_api(posts), trip, () {});

    final memos = posts.where((p) => p['method'] == 'create_purchase_intake').toList();
    expect(memos.length, 2);
    final rahim = memos.firstWhere((m) => m['supplier'] == 'Rahim Fashion');
    expect(rahim['payment_status'], 'Paid');
    expect(rahim['paid_from'], 'bKash - DS');
    expect(rahim['amount_paid'], 2500 + 3 * 600);
    expect((rahim['items'] as List)[0], containsPair('is_new', true));
    expect((rahim['items'] as List)[0], containsPair('selling_price', 3800));
    expect((rahim['items'] as List)[1], containsPair('is_pending', true));
    final due = memos.firstWhere((m) => m['supplier'] == 'বসুন্ধরা শাড়ি ঘর');
    expect(due['payment_status'], 'Unpaid');
    expect(due.containsKey('paid_from'), isFalse);
    expect(due['bill_no'], matches(RegExp(r'^TRIP-T1-[0-9A-F]{8}$')), reason: 'Bangla shop names still get a usable memo number');
    expect(due['bill_no'], isNot(rahim['bill_no']));
    expect(posts.last, containsPair('method', 'record_expense'));
    expect(posts.last['amount'], 150);
    expect(trip.allSent, isTrue);
  });

  test('a dropped connection keeps what was sent and resends only the rest, with the same memo number', () async {
    final trip = _trip();
    final first = <Map<String, dynamic>>[];
    await expectLater(sendTrip(_api(first, failShop: 'বসুন্ধরা শাড়ি ঘর'), trip, () {}), throwsA(anything));
    expect(trip.sent.keys, ['Rahim Fashion']);
    final failedBill = first.last['bill_no'];

    final second = <Map<String, dynamic>>[];
    await sendTrip(_api(second), trip, () {});
    final memos = second.where((p) => p['method'] == 'create_purchase_intake').toList();
    expect(memos.map((m) => m['supplier']), ['বসুন্ধরা শাড়ি ঘর']);
    expect(memos.single['bill_no'], failedBill);
    expect(trip.allSent, isTrue);
  });

  test('the trip survives an app restart', () {
    final dir = Directory.systemTemp.createTempSync('trip');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = TripStore(File('${dir.path}/t.json'));
    final t = _trip()..sent['Rahim Fashion'] = 'PINV-9';
    store.save(t);
    final back = store.load();
    expect(back.lines.length, 3);
    expect(back.pay['বসুন্ধরা শাড়ি ঘর'], 'due');
    expect(back.sent, {'Rahim Fashion': 'PINV-9'});
    expect(back.total, 2500 + 1800 + 3600);
  });

  testWidgets('adding pieces with "Add & next" keeps the shop and category', (tester) async {
    tester.view.physicalSize = const Size(420, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final dir = Directory.systemTemp.createTempSync('trip');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = TripStore(File('${dir.path}/t.json'));
    await tester.pumpWidget(MaterialApp(home: BuyingTripView(apiService: _api([]), store: store)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('trip_add_piece')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('piece_shop')), 'Karim Store');
    await tester.tap(find.text('Kurti'));
    await tester.enterText(find.byKey(const ValueKey('piece_buy')), '700');
    await tester.tap(find.byKey(const ValueKey('piece_next')));
    await tester.pumpAndSettle();
    expect(find.text('1 added — keep going or tap Done'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('piece_buy')), '900');
    await tester.tap(find.byKey(const ValueKey('piece_done')));
    await tester.pumpAndSettle();

    final saved = store.load();
    expect(saved.lines.map((l) => (l.shop, l.category, l.buy)), [('Karim Store', 'Kurti', 700.0), ('Karim Store', 'Kurti', 900.0)]);
    expect(find.text('Karim Store'), findsOneWidget);
    expect(find.text('Send to shop (1 memo)'), findsOneWidget);
  });
}

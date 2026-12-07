import 'dart:convert';

import 'package:app/screens/mobile/mobile_sticker_check.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/sticker_check_session.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  late List<Map<String, dynamic>> checkCalls, printCalls;
  late PosApiService api;

  setUp(() {
    checkCalls = [];
    printCalls = [];
    api = PosApiService(
      baseUrl: 'http://192.168.0.106:8088/backend',
      client: MockClient((req) async {
        final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
        final path = req.url.path;
        if (path.endsWith('/print')) {
          printCalls.add(body);
          final n = (body['labels'] as List).fold<int>(0, (a, l) => a + ((l as Map)['qty'] as int)) + ((body['piece_nos'] as List?)?.length ?? 0);
          return http.Response(jsonEncode({'success': true, 'printed': n, 'total': n}), 200);
        }
        switch (path.split('tillpost.').last) {
          case 'api.pieces.scan_piece':
            final code = req.url.queryParameters['code'] ?? body['code'];
            return switch (code) {
              '2000000101' => _json({'success': true, 'piece': {'piece_no': code, 'item_code': 'TEAL', 'item_name': 'Jamdani - Teal', 'status': 'In stock'}}),
              '2000000102' => _json({'success': true, 'piece': {'piece_no': code, 'item_code': 'TEAL', 'item_name': 'Jamdani - Teal', 'status': 'In stock'}}),
              '2000000151' => _json({'success': true, 'piece': {'piece_no': code, 'item_code': 'OLIVE', 'item_name': 'Jamdani - Olive', 'status': 'Converted'}}),
              _ => _json({'success': false, 'error': "No product or piece with the code '$code'."}),
            };
          case 'api.pieces.sticker_check':
            checkCalls.add(body);
            return _json({'success': true, 'checked': 2, 'skipped_big': 1, 'rows': [
              {'item_code': 'TEAL', 'item_name': 'Jamdani - Teal', 'details': 'Free Size · Teal', 'item_group': 'Saree', 'stock': 3, 'seen': 2, 'missing': 1, 'never': false},
              {'item_code': 'LEMON', 'item_name': 'Jamdani - Lemon', 'details': 'Free Size · Lemon', 'item_group': 'Saree', 'stock': 2, 'seen': 0, 'missing': 2, 'never': true},
            ]});
        }
        return _json({'success': true});
      }),
    );
  });

  Future<void> scan(WidgetTester tester, String code) async {
    await tester.enterText(find.byKey(const ValueKey('check_code_field')), code);
    await tester.tap(find.byKey(const ValueKey('btn_check_add')));
    await tester.pumpAndSettle();
  }

  testWidgets('scan the shelf: good stickers count once, dead ones are flagged, then the missing list prints', (tester) async {
    await tester.pumpWidget(MaterialApp(home: StickerCheckPage(api: api, cameraSupported: false, session: StickerCheckSession())));
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('btn_check_finish'))).onPressed, isNull, reason: 'nothing scanned yet');

    await scan(tester, '2000000101');
    await scan(tester, '2000000102');
    await scan(tester, '2000000101'); // the same sticker again
    expect(find.text('2 checked'), findsOneWidget, reason: 'a sticker counts once');
    expect(find.textContaining('Already checked'), findsOneWidget);

    await scan(tester, '2000000151');
    expect(find.textContaining('was converted into another product: peel this sticker off'), findsWidgets);
    expect(find.text('1 dead'), findsOneWidget);
    expect(find.text('2 checked'), findsOneWidget, reason: 'a dead sticker does not count as checked');

    await tester.tap(find.byKey(const ValueKey('btn_check_finish')));
    await tester.pumpAndSettle();
    expect(checkCalls.single['pieces'], ['2000000101', '2000000102']);
    expect(find.byKey(const ValueKey('gap_TEAL')), findsOneWidget);
    expect(find.text('No sticker was ever made · stock 2'), findsOneWidget);
    expect(find.textContaining('1 box-sticker product skipped'), findsOneWidget);

    // one row
    await tester.tap(find.byKey(const ValueKey('gap_print_LEMON')));
    await tester.pumpAndSettle();
    expect(printCalls.single['labels'], [{'item_code': 'LEMON', 'qty': 2}]);
    expect(printCalls.single['box'], false, reason: 'normal piece stickers');
    expect(find.byKey(const ValueKey('gap_LEMON')), findsNothing, reason: 'printed rows leave the list');
    expect(find.textContaining('Printed 2 of 2'), findsOneWidget);

    // "not here" hides a row without printing
    await tester.tap(find.byKey(const ValueKey('gap_skip_TEAL')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gap_TEAL')), findsNothing);
    expect(printCalls.length, 1);
    expect(find.text('Nothing missing.'), findsOneWidget);
  });

  testWidgets('Print on scan: each scan prints its own sticker at once (same number), even one already checked', (tester) async {
    await tester.pumpWidget(MaterialApp(home: StickerCheckPage(api: api, cameraSupported: false, session: StickerCheckSession())));
    await scan(tester, '2000000101');
    expect(printCalls, isEmpty, reason: 'off by default: scanning only checks');
    await tester.tap(find.byKey(const ValueKey('switch_auto_print')));
    await tester.pump();
    await scan(tester, '2000000102');
    await scan(tester, '2000000101'); // already checked: a torn sticker is still replaced
    expect(printCalls.map((c) => c['piece_nos']).toList(), [['2000000102'], ['2000000101']]);
    expect(find.textContaining('Printed 1 of 1'), findsOneWidget);
    await scan(tester, '2000000151'); // dead sticker: nothing printed
    expect(printCalls.length, 2);
  });

  testWidgets('scanning a sticker again moves it to the top; tap = details; printed rows are marked; swipe removes', (tester) async {
    final session = StickerCheckSession();
    await tester.pumpWidget(MaterialApp(home: StickerCheckPage(api: api, cameraSupported: false, session: session)));
    await scan(tester, '2000000101');
    await scan(tester, '2000000102');
    expect(session.order, ['2000000102', '2000000101'], reason: 'latest scan on top');
    await scan(tester, '2000000101'); // again
    expect(session.order, ['2000000101', '2000000102']);
    expect(find.textContaining('moved to the top'), findsOneWidget);
    expect(find.text('2 checked'), findsOneWidget, reason: 'still counted once');
    final top = tester.getTopLeft(find.byKey(const ValueKey('check_piece_2000000101'))).dy;
    expect(top, lessThan(tester.getTopLeft(find.byKey(const ValueKey('check_piece_2000000102'))).dy));

    await tester.tap(find.byKey(const ValueKey('check_piece_2000000102')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('check_details')), findsOneWidget);
    expect(find.text('In stock'), findsWidgets, reason: 'the status from the sticker');
    await tester.tap(find.byKey(const ValueKey('details_print')));
    await tester.pumpAndSettle();
    expect(printCalls.single['piece_nos'], ['2000000102']);
    expect(find.byKey(const ValueKey('check_printed_2000000102')), findsOneWidget);
    expect(find.text('1 printed'), findsOneWidget);

    await tester.drag(find.byKey(const ValueKey('check_row_2000000101')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(session.order, ['2000000102']);
    expect(find.text('1 checked'), findsOneWidget);
  });

  testWidgets('the list is kept when you leave and come back, and any row can print itself again', (tester) async {
    final session = StickerCheckSession();
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(home: StickerCheckPage(api: api, cameraSupported: false, session: session)));
      await tester.pumpAndSettle();
    }

    await open();
    await scan(tester, '2000000101');
    await scan(tester, '2000000102');
    await scan(tester, '2000000151');
    expect(find.text('2 checked'), findsOneWidget);

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('somewhere else')))); // leave the screen
    await open(); // come back
    expect(find.text('2 checked'), findsOneWidget, reason: 'nothing was lost');
    expect(find.text('1 dead'), findsOneWidget);
    expect(find.byKey(const ValueKey('check_piece_2000000101')), findsOneWidget);

    // print one of them again: the same sticker, same number
    await tester.tap(find.byKey(const ValueKey('check_print_2000000102')));
    await tester.pumpAndSettle();
    expect(printCalls.single['piece_nos'], ['2000000102']);
    expect(printCalls.single['labels'], isEmpty);
    expect(find.textContaining('Printed 1 of 1'), findsOneWidget);

    // start over asks first
    await tester.tap(find.byKey(const ValueKey('btn_check_start_over')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep it'));
    await tester.pumpAndSettle();
    expect(find.text('2 checked'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('btn_check_start_over')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_check_clear_yes')));
    await tester.pumpAndSettle();
    expect(find.text('0 checked'), findsOneWidget);
    expect(session.isEmpty, isTrue);
  });

  test('the saved list survives closing the app (it is a file) and a damaged file starts a fresh list', () {
    final dir = Directory.systemTemp.createTempSync('check_session');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/check.json');
    final a = StickerCheckSession(f)
      ..addPiece('2000000101', 'Jamdani - Teal')
      ..addProduct('OLD', 'Old Saree - Red')
      ..addProduct('OLD', 'Old Saree - Red')
      ..addBad('Olive (2000000151) was converted: peel this sticker off.');
    final b = StickerCheckSession(f); // the app was closed and opened again
    expect(b.pieces, {'2000000101': 'Jamdani - Teal'});
    expect(b.products, {'OLD': 2});
    expect((b.checked, b.bad.length), (3, 1));
    expect(b.productNames['OLD'], 'Old Saree - Red');
    expect(a.checked, 3);
    a
      ..addPiece('2000000102', 'Jamdani - Teal')
      ..markPrinted('2000000101')
      ..touch('2000000101');
    final c = StickerCheckSession(f);
    expect(c.order.first, '2000000101', reason: 'scan order is saved');
    expect(c.printed, {'2000000101'});
    f.writeAsStringSync('{ not json');
    expect(StickerCheckSession(f).isEmpty, isTrue);
  });

  testWidgets('print all sends every missing sticker in one request', (tester) async {
    await tester.pumpWidget(MaterialApp(home: StickerGapsPage(api: api, pieces: const ['2000000101'], products: const {}, checked: 1)));
    await tester.pumpAndSettle();
    expect(find.text('Print all 3'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('btn_gaps_print_all')));
    await tester.pumpAndSettle();
    expect(printCalls.single['labels'], [{'item_code': 'TEAL', 'qty': 1}, {'item_code': 'LEMON', 'qty': 2}]);
    expect(find.text('Nothing missing.'), findsOneWidget);
  });

  testWidgets('printing away from the laptop explains itself and keeps the rows', (tester) async {
    final away = PosApiService(baseUrl: 'http://fedora:8000', client: MockClient((req) async => _json({'success': true, 'checked': 1, 'skipped_big': 0, 'rows': [
      {'item_code': 'TEAL', 'item_name': 'Jamdani - Teal', 'details': '', 'item_group': 'Saree', 'stock': 2, 'seen': 1, 'missing': 1, 'never': false}]})));
    await tester.pumpWidget(MaterialApp(home: StickerGapsPage(api: away, pieces: const [], products: const {'TEAL': 1}, checked: 1)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_gaps_print_all')));
    await tester.pumpAndSettle();
    expect(find.textContaining('same Wi-Fi as the laptop'), findsOneWidget);
    expect(find.byKey(const ValueKey('gap_TEAL')), findsOneWidget);
  });
}

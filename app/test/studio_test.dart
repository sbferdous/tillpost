import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';

import 'package:app/screens/studio/studio_camera_screen.dart';
import 'package:app/screens/studio/studio_home.dart';
import 'package:app/screens/studio/studio_review.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/studio_queue.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode({'message': body}), status, headers: {'content-type': 'application/json; charset=utf-8'});

/// Pictures are not decoded in these tests: the server "has none" and the screen shows a placeholder.
http.Response _noPicture() => _json({'success': false, 'error': 'Picture not found.'}, 404);

String _method(http.Request r) => r.url.pathSegments.last.split('.').last;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('studio_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  File cameraFile(List<int> bytes) => File('${tmp.path}/cam-${DateTime.now().microsecondsSinceEpoch}.jpg')..writeAsBytesSync(bytes);

  group('Phone queue', () {
    test('a photo stays on the phone until the shop accepts it; the exact bytes and their hash are sent', () async {
      final queue = StudioQueue(Directory('${tmp.path}/q'));
      var online = false;
      final sent = <http.Request>[];
      final api = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          if (!online) throw const SocketException('no network');
          sent.add(req);
          return _json({'success': true, 'shot': {}, 'product': {}});
        }),
      );
      final photo = List<int>.generate(5000, (i) => i % 251);
      final shot = await queue.add(cameraFile(photo), itemCode: 'K-RED-M', productName: 'Kurti', kind: 'closeup', look: 'marble-luxe');
      expect(queue.waiting.value.single.shotId, shot.shotId);

      expect(await queue.sendAll(api), 0);
      expect(queue.waiting.value.single.error, contains('no connection'));
      expect(File(shot.path).existsSync(), isTrue, reason: 'kept while offline');

      // the app was closed and opened again: a fresh queue on the same folder still has it
      final reopened = StudioQueue(Directory('${tmp.path}/q'));
      online = true;
      expect(await reopened.sendAll(api), 1);
      expect(reopened.waiting.value, isEmpty);
      expect(File(shot.path).existsSync(), isFalse);

      final r = sent.single;
      expect(_method(r), 'upload_shot');
      expect(r.headers['content-type'], 'image/jpeg');
      expect(r.bodyBytes, photo);
      expect(r.url.queryParameters['sha256'], sha256.convert(photo).toString());
      expect(r.url.queryParameters['shot_id'], shot.shotId);
      expect(r.url.queryParameters['item_code'], 'K-RED-M');
      expect(r.url.queryParameters['kind'], 'closeup');
      expect(r.url.queryParameters['look'], 'marble-luxe');
    });

    test('a photo the shop refuses is kept with the reason; the others still go', () async {
      final queue = StudioQueue(Directory('${tmp.path}/q'));
      final a = await queue.add(cameraFile([1]), itemCode: 'GONE', productName: 'Old');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await queue.add(cameraFile([2]), itemCode: 'K', productName: 'Kurti');
      final api = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async => req.url.queryParameters['item_code'] == 'GONE'
            ? _json({'success': false, 'error': 'Product not found.'})
            : _json({'success': true})),
      );
      expect(await queue.sendAll(api), 1);
      expect(queue.waiting.value.single.shotId, a.shotId);
      expect(queue.waiting.value.single.error, 'Product not found.');
      await queue.discard(queue.waiting.value.single);
      expect(queue.waiting.value, isEmpty);
    });
  });

  testWidgets('camera: each photo goes into the queue at full size and is sent', (tester) async {
    final queue = StudioQueue(Directory('${tmp.path}/q'));
    final uploads = <List<int>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (_method(req) == 'get_looks') return _json({'success': true, 'looks': []});
        uploads.add(req.bodyBytes);
        return _json({'success': true});
      }),
    );
    final big = List<int>.filled(3 * 1024 * 1024, 7); // a camera photo is never shrunk on the phone
    await tester.pumpWidget(MaterialApp(
      home: StudioCameraScreen(api: api, itemCode: 'K', productName: 'Kurti', queue: queue, capture: () async => cameraFile(big)),
    ));
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('studio_shutter')));
      for (var i = 0; i < 50 && uploads.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pump();
    expect(uploads.single.length, big.length);
    expect(find.text('Done · 1'), findsOneWidget);
  });

  testWidgets('shoot list: no-photo filter first, open a product, camera from the product page', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queries = <Map<String, String>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        switch (_method(req)) {
          case 'get_shoot_list':
            queries.add(req.url.queryParameters);
            return _json({
              'success': true,
              'products': [
                {'product': 'TMPL-K', 'name': 'Cotton Kurti', 'barcode': 'FER01042', 'category': 'Kurti', 'photos': 0, 'shots': 0, 'waiting_review': 0, 'cover_photo': ''},
              ],
            });
          case 'get_review_queue':
            return _json({'success': true, 'items': []});
          case 'lookup_item':
            return _json({'success': true, 'item': {'item_code': 'K-RED-M', 'item_name': 'Cotton Kurti'}, 'item_code': 'K-RED-M', 'item_name': 'Cotton Kurti'});
          case 'get_product_shots':
            return _json({
              'success': true,
              'product': {'photos': []},
              'shots': [
                {'shot_id': 's1', 'status': 'captured', 'kind': 'whole', 'look': ''},
              ],
              'outputs': [],
            });
          default:
            return _noPicture();
        }
      }),
    );
    final opened = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StudioHome(
          api: api,
          queue: StudioQueue(Directory('${tmp.path}/q')),
          scan: (_) async => 'FER01042',
          openCamera: (_, code, name) async {
            opened.add(code);
            return 2;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(queries.first['filter'], 'no_photo');
    expect(find.text('Cotton Kurti'), findsOneWidget);
    expect(find.textContaining('FER01042'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('studio_filter_all')));
    await tester.pumpAndSettle();
    expect(queries.last['filter'], 'all');

    await tester.tap(find.byKey(const ValueKey('studio_product_TMPL-K')));
    await tester.pumpAndSettle();
    expect(find.text('On the shop server'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('studio_take_photos')));
    await tester.pumpAndSettle();
    expect(opened, ['TMPL-K']);
  });

  testWidgets('review: use on website, reject, and ask for more with an own background', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final decisions = <Map<String, dynamic>>[];
    final items = [
      for (final id in ['o1', 'o2', 'o3'])
        {
          'output_id': id, 'product': 'TMPL-K', 'name': 'Cotton Kurti', 'channel': 'website', 'look': 'plain-dark', 'engine': 'local',
          'status': 'candidate', 'before': [{'shot_id': 's1'}],
        },
    ];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        switch (_method(req)) {
          case 'decide_output':
            decisions.add(jsonDecode(req.body) as Map<String, dynamic>);
            return _json({'success': true, 'output': {}, 'product': {}});
          case 'get_looks':
            return _json({'success': true, 'looks': [{'name': 'marble-luxe', 'label': 'Marble luxe', 'enabled': true}]});
          default:
            return _noPicture();
        }
      }),
    );
    await tester.pumpWidget(MaterialApp(home: StudioReviewScreen(api: api, items: items)));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('studio_approve')));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget, reason: 'decided pictures leave the list');

    await tester.tap(find.byKey(const ValueKey('studio_reject')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('studio_more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Marble luxe'));
    await tester.enterText(find.byKey(const ValueKey('studio_more_prompt')), 'on a jute mat');
    await tester.tap(find.byKey(const ValueKey('studio_more_send')));
    await tester.pumpAndSettle();

    expect(decisions.map((d) => '${d['output_id']}:${d['action']}'), ['o1:approve', 'o2:reject', 'o3:more']);
    expect(decisions.last['look'], 'marble-luxe');
    expect(decisions.last['prompt'], 'on a jute mat');
    expect(find.text('1 / 1'), findsOneWidget, reason: '"more" keeps the picture in review');
  });

  testWidgets('review list says what to expect when empty', (tester) async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => _json({'success': true, 'items': []})));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: StudioReviewList(api: api))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nothing to review'), findsOneWidget);
  });

  testWidgets('product page: photos from the gallery go into the queue at full size', (tester) async {
    final queue = StudioQueue(Directory('${tmp.path}/q'));
    final uploads = <int>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        switch (_method(req)) {
          case 'upload_shot':
            uploads.add(req.bodyBytes.length);
            return _json({'success': true});
          case 'get_product_shots':
            return _json({'success': true, 'product': {'photos': []}, 'shots': [], 'outputs': []});
          default:
            return _noPicture();
        }
      }),
    );
    final big = List<int>.filled(2 * 1024 * 1024, 9);
    await tester.pumpWidget(MaterialApp(
      home: StudioProductScreen(api: api, itemCode: 'K', name: 'Saree', queue: queue,
          pickGallery: () async => [XFile(cameraFile(big).path), XFile(cameraFile(big).path)]),
    ));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('studio_from_gallery')));
      for (var i = 0; i < 100 && uploads.length < 2; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    expect(uploads, [big.length, big.length]);
  });
}

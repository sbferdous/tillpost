import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/online_orders_screen.dart';
import 'package:app/screens/product_web_screen.dart';
import 'package:app/screens/web_page_words.dart';
import 'package:app/screens/website_admin_screen.dart';
import 'package:app/services/pos_api_service.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('product website page: switch on, add a photo, save the description', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final product = <String, dynamic>{'success': true, 'item_code': 'TMPL-K', 'item_name': 'Kurti', 'show': false, 'description': '', 'description_bn': '', 'photos': <dynamic>[]};
    final calls = <String>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        calls.add(m);
        final b = req.method == 'POST' ? jsonDecode(req.body) as Map<String, dynamic> : const <String, dynamic>{};
        if (m == 'save_product_web') {
          if (b.containsKey('show')) product['show'] = b['show'];
          if (b.containsKey('description')) product['description'] = b['description'];
          if (b.containsKey('name_bn')) product['name_bn'] = b['name_bn'];
        }
        if (m == 'upload_product_photo') {
          expect(base64Decode(b['image_base64'] as String), [1, 2, 3]);
          (product['photos'] as List).add({'id': 'f1', 'url': '/files/k.jpg', 'cover': true});
        }
        return _json(product);
      }),
    );
    await tester.pumpWidget(MaterialApp(
      home: ProductWebScreen(apiService: api, itemCode: 'K-RED-M', name: 'Kurti', pickPhoto: (_) async => Uint8List.fromList([1, 2, 3])),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Hidden from the website.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('web_show')));
    await tester.pumpAndSettle();
    expect(product['show'], true);
    expect(find.text('Online, but it has no photo yet.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('web_add_file')));
    await tester.pumpAndSettle();
    expect(find.text('Photos · 1 of 8'), findsOneWidget);
    expect(find.text('Cover'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('web_name_bn')), 'সুতি কুর্তি');
    await tester.enterText(find.byKey(const ValueKey('web_desc_en')), 'Soft cotton');
    await tester.ensureVisible(find.byKey(const ValueKey('web_save_desc')));
    await tester.tap(find.byKey(const ValueKey('web_save_desc')));
    await tester.pumpAndSettle();
    expect(product['description'], 'Soft cotton');
    expect(product['name_bn'], 'সুতি কুর্তি');
    expect(calls.where((c) => c != 'get_picture' && c != 'get_web_collections'), ['get_product_web', 'save_product_web', 'upload_product_photo', 'save_product_web']);
    expect(calls, contains('get_picture'), reason: 'previews load through /api/ so phones behind the shop PC see them');
  });

  testWidgets('online orders: confirm, mark sent with the courier, record the sale; cancel needs a reason', (tester) async {
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Map<String, dynamic> order(String name, String payment) => {
          'order': name, 'web_order_id': 'W-$name', 'status': 'New', 'customer_name': 'Rina $name', 'phone': '01712345678',
          'address': 'Demo Town', 'payment': payment, 'trx_id': payment == 'COD' ? '' : 'TX1', 'delivery_charge': 80.0, 'total': 1800.0,
          'note': '', 'invoice': '', 'created': '2026-11-12', 'lines': [{'item_code': 'K', 'item_name': 'Kurti - Red', 'qty': 2.0, 'rate': 900.0, 'amount': 1800.0}],
        };
    final orders = {'SO-1': order('SO-1', 'COD'), 'SO-2': order('SO-2', 'bKash')};
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'get_web_orders') {
          final st = req.url.queryParameters['status'];
          final open = const ['New', 'Confirmed', 'Sent'];
          return _json({'success': true, 'new_count': 0, 'orders': [for (final o in orders.values) if (st == 'open' ? open.contains(o['status']) : o['status'] == st) o]});
        }
        final b = jsonDecode(req.body) as Map<String, dynamic>;
        final o = orders[b['order']]!;
        if (m == 'update_web_order') {
          o['status'] = b['status'];
          if (b['note'] != null) o['note'] = b['note'];
        }
        if (m == 'complete_web_order') {
          o['status'] = 'Done';
          o['delivery_added'] = b['add_delivery'];
        }
        if (m == 'cancel_web_order') {
          o['status'] = 'Cancelled';
          o['note'] = b['reason'];
        }
        return _json({'success': true, 'order': o});
      }),
    );
    await tester.pumpWidget(MaterialApp(home: OnlineOrdersScreen(apiService: api)));
    await tester.pumpAndSettle();
    expect(find.text('Rina SO-1'), findsOneWidget);
    expect(find.byKey(const ValueKey('oo_done_SO-1')), findsNothing, reason: 'a new order is confirmed first');

    await tester.tap(find.byKey(const ValueKey('oo_confirm_SO-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oo_sent_SO-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('oo_text')), 'Steadfast 123');
    await tester.tap(find.byKey(const ValueKey('oo_text_ok')));
    await tester.pumpAndSettle();
    expect(orders['SO-1']!['status'], 'Sent');
    expect(find.text('Note: Steadfast 123'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('oo_done_SO-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('records a cash sale'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oo_add_delivery')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('oo_done_ok')));
    await tester.pumpAndSettle();
    expect(orders['SO-1']!['status'], 'Done');
    expect(orders['SO-1']!['delivery_added'], 1, reason: 'the shop delivered: the charge goes to the sale');
    expect(find.text('Rina SO-1'), findsNothing, reason: 'finished orders leave the to-do list');

    await tester.tap(find.byKey(const ValueKey('oo_cancel_SO-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('must be refunded by hand'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('oo_text_ok')));
    await tester.pumpAndSettle();
    expect(orders['SO-2']!['status'], 'New', reason: 'no reason, no cancel');
    await tester.enterText(find.byKey(const ValueKey('oo_text')), 'fake');
    await tester.tap(find.byKey(const ValueKey('oo_text_ok')));
    await tester.pumpAndSettle();
    expect(orders['SO-2']!['status'], 'Cancelled');
    expect(find.text('No website orders waiting.'), findsOneWidget);
  });

  testWidgets('website product page: collection, featured, price shown, order and Bangla options', (tester) async {
    tester.view.physicalSize = const Size(900, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final product = <String, dynamic>{
      'success': true, 'item_code': 'TMPL-K', 'item_name': 'Kurti', 'show': true, 'description': '', 'description_bn': '', 'photos': <dynamic>[],
      'collection': '', 'featured': false, 'show_price': true, 'sort': 0, 'options_bn': '',
    };
    final saves = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'get_web_collections') {
          return _json({'success': true, 'collections': [{'slug': 'jamdani', 'name_en': 'Jamdani'}]});
        }
        if (m == 'save_product_web') {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          saves.add(b);
          for (final k in ['collection', 'featured', 'show_price', 'sort', 'options_bn']) {
            if (b.containsKey(k)) product[k] = b[k];
          }
        }
        return _json(product);
      }),
    );
    await tester.pumpWidget(MaterialApp(home: ProductWebScreen(apiService: api, itemCode: 'K-RED-M', name: 'Kurti')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('web_collection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jamdani').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('web_featured')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('web_show_price')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('web_options_bn')), 'লাল');
    await tester.enterText(find.byKey(const ValueKey('web_sort')), '2');
    await tester.ensureVisible(find.byKey(const ValueKey('web_save_desc')));
    await tester.tap(find.byKey(const ValueKey('web_save_desc')));
    await tester.pumpAndSettle();

    expect(saves[0]['collection'], 'jamdani');
    expect(saves[1]['featured'], true);
    expect(saves[2]['show_price'], false);
    expect(saves[3]['options_bn'], 'লাল');
    expect(saves[3]['sort'], 2);
  });

  testWidgets('website collections: list, add one, edit Bangla, used ones cannot be deleted', (tester) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var list = <Map<String, dynamic>>[
      {'slug': 'jamdani', 'name_en': 'Jamdani', 'name_bn': 'জামদানি', 'kind': 'saree', 'visible': true, 'sort': 1, 'products': 3},
    ];
    final saved = <Map<String, dynamic>>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.endsWith('save_web_collection')) {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          saved.add(b);
          list = [...list, {...b, 'slug': 'new-one', 'products': 0}];
        }
        return _json({'success': true, 'collections': list});
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WebsiteAdminScreen(api: api))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collections'));
    await tester.pumpAndSettle();
    expect(find.text('Jamdani · জামদানি'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('web_collection_jamdani')));
    await tester.pumpAndSettle();
    final delete = tester.widget<IconButton>(find.byKey(const ValueKey('web_collection_delete')));
    expect(delete.onPressed, isNull, reason: 'products are in it');
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('web_collection_add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('web_collection_name_en')), 'Katan');
    await tester.enterText(find.byKey(const ValueKey('web_collection_name_bn')), 'কাতান');
    await tester.tap(find.text('Sarees'));
    await tester.tap(find.byKey(const ValueKey('web_collection_save')));
    await tester.pumpAndSettle();
    expect(saved.single['name_en'], 'Katan');
    expect(saved.single['name_bn'], 'কাতান');
    expect(saved.single['kind'], 'saree');
    expect(saved.single.containsKey('slug'), isFalse, reason: 'the server makes the slug from the name');
    expect(find.text('Katan · কাতান'), findsOneWidget);
  });

  testWidgets('website pages: status, page list, then every word and photo of a page in both languages', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Map<String, dynamic>? saved;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        switch (m) {
          case 'get_web_status':
            return _json({'success': true, 'linked': true, 'catalog_at': '', 'content_at': '', 'errors': [], 'new_messages': 1,
              'sections': [{'key': 'home', 'title': 'Home page', 'help': 'Every word and photo on the home page.'}]});
          case 'get_web_content':
            return _json({'success': true, 'section': {'key': 'home'}, 'icons': ['spool', 'camera'], 'previews': {},
              'en': {'h1': 'Handwoven', 'hero_img': {'src': 'stock:f1', 'alt': 'A saree'}, 'why': [{'icon': 'spool', 'title': 'A'}], 'pay': ['Cash']},
              'bn': {'h1': 'হাতে বোনা', 'hero_img': {'src': 'stock:f1', 'alt': 'শাড়ি'}, 'why': [{'icon': 'spool', 'title': 'ক'}], 'pay': ['নগদ']}});
          case 'add_web_picture':
            return _json({'success': true, 'ref': 'media:web-abc@0.8', 'preview': {}});
          case 'save_web_content':
            saved = jsonDecode(req.body) as Map<String, dynamic>;
            return _json({'success': true, 'section': {'key': 'home'}, 'icons': [], 'previews': {}, 'en': saved!['en'], 'bn': saved!['bn']});
          default:
            return _json({'success': false, 'error': 'no picture'});
        }
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WebsiteAdminScreen(api: api, pickPicture: () async => Uint8List.fromList([1, 2])))));
    await tester.pumpAndSettle();
    expect(find.textContaining('Changes go out every 2 minutes'), findsOneWidget);
    expect(find.text('Messages · 1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('web_page_home')));
    await tester.pumpAndSettle();
    expect(find.byType(PageWordsScreen), findsOneWidget);
    expect(find.text('হাতে বোনা'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'হাতে বোনা'), 'টাঙ্গাইলের শাড়ি');
    await tester.pump();
    await tester.pageBack(); // unsaved: asks first
    await tester.pumpAndSettle();
    expect(find.text('Leave without saving?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.byType(PageWordsScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('web_add_home.why')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('web_pic_home.hero_img')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('web_page_save')));
    await tester.pumpAndSettle();

    final en = saved!['en'] as Map, bn = saved!['bn'] as Map;
    expect(saved!['section'], 'home');
    expect(en['h1'], 'Handwoven');
    expect(bn['h1'], 'টাঙ্গাইলের শাড়ি');
    expect((en['why'] as List).length, 2);
    expect((bn['why'] as List).length, 2, reason: 'Bangla gets the new card too');
    expect((en['why'] as List).last['icon'], 'spool', reason: 'a new card starts with the same icon, empty words');
    expect(en['hero_img']['src'], 'media:web-abc@0.8');
    expect(bn['hero_img']['src'], 'media:web-abc@0.8', reason: 'one photo for both languages');
    expect(en['pay'], ['Cash']);

    await tester.enterText(find.widgetWithText(TextFormField, 'Handwoven'), 'Woven');
    await tester.pump();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave'));
    await tester.pumpAndSettle();
    expect(find.byType(PageWordsScreen), findsNothing, reason: 'chose to leave: the edit is dropped');
  });

  testWidgets('website messages: read and mark answered', (tester) async {
    final statuses = <String>[];
    var msgs = [
      {'msg_id': 'M-1', 'sender_name': 'Rina', 'phone': '01712345678', 'message': 'Is the red one there?', 'product': 'Kurti', 'received_at': '2026-11-16 10:00:00', 'status': 'new'},
    ];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'set_web_message') {
          final b = jsonDecode(req.body) as Map<String, dynamic>;
          statuses.add('${b['msg_id']}:${b['status']}');
          msgs = [{...msgs.first, 'status': b['status']}];
        }
        if (m == 'get_web_status') return _json({'success': true, 'linked': false, 'errors': [], 'new_messages': 1, 'sections': []});
        return _json({'success': true, 'messages': msgs});
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: WebsiteAdminScreen(api: api))));
    await tester.pumpAndSettle();
    expect(find.textContaining('The website link is off'), findsOneWidget);
    await tester.tap(find.text('Messages · 1'));
    await tester.pumpAndSettle();
    expect(find.text('Rina · 01712345678'), findsOneWidget);
    expect(find.textContaining('Is the red one there?'), findsOneWidget);
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark answered'));
    await tester.pumpAndSettle();
    expect(statuses, ['M-1:answered']);
  });
}

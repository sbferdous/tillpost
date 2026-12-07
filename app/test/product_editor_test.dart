import 'dart:convert';
import 'dart:typed_data';

import 'package:app/services/pos_api_service.dart';
import 'package:app/services/thermal_printer.dart';
import 'package:app/widgets/product_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _ok(Map<String, dynamic> m) => http.Response(jsonEncode({'message': {'success': true, ...m}}), 200, headers: {'content-type': 'application/json'});
http.Response _err(String e) => http.Response(jsonEncode({'message': {'success': false, 'error': e}}), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _variant(String code, String colour, {String quality = 'Standard', double sell = 4500, double stock = 3}) => {
      'item_code': code, 'item_name': 'ROYAL GRACE - $colour - Free Size - $quality', 'colour': colour, 'size': 'Free Size', 'quality': quality,
      'selling_price': sell, 'buying_price': 2200.0, 'is_disabled': false, 'stock': stock, 'barcode': 'BC-$code', 'pieces': {'in_stock': 2, 'not_printed': 0, 'sold': 0, 'back': 0},
    };

class _Shop {
  final bodies = <String, List<Map<String, dynamic>>>{};
  String? refuse; // a reason the next save is refused for
  bool family = true;

  Future<http.Response> handle(http.Request req) async {
    final m = req.url.path.split('tillpost.').last;
    final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
    bodies.putIfAbsent(m, () => []).add(body);
    switch (m) {
      case 'api.product_editor.get_product_editor':
        return _ok({
          'is_family': family,
          'family': {'item_code': 'TMPL-RG', 'item_name': 'ROYAL GRACE', 'item_group': 'Saree', 'brand': '', 'description': '', 'vat_rate': 0.0, 'short': '', 'short_guess': 'Royal Grace'},
          'variants': family ? [_variant('RG-WHI', 'White'), _variant('RG-PIS', 'Pista green')] : [_variant('SOLO', '')],
          'options': {'Colour': ['White', 'Pista green', 'Red'], 'Size': ['Free Size'], 'Quality': ['Standard', 'Premium']},
          'sizes_allowed': ['Free Size'],
        });
      case 'api.product_editor.save_product_editor':
        if (refuse != null) return _err(refuse!);
        return _ok({'changed_items': 2, 'names': [], 'reprint': {'count': 4, 'piece_nos': ['2000000001', '2000000002', '2000000003', '2000000004']}, 'message': 'Fixed 2 piece(s).'});
      case 'thermal.get_sticker_sizes':
        return _ok({'sizes': [{'size': '38x25', 'gap': 2}, {'size': '45x35', 'gap': 2}]});
      case 'thermal.reprint_bytes':
        return _ok({'job': null, 'size': body['size'], 'count': 4, 'parts': [
          {'item_code': 'RG-WHI', 'name': 'x', 'short': 'x', 'details': '', 'qty': 4, 'piece_nos': body['piece_nos'], 'data': base64Encode([1, 2])}
        ]});
    }
    return _err('unexpected $m');
  }
}

void main() {
  late _Shop shop;
  late PosApiService api;
  final printed = <int>[];

  Future<void> open(WidgetTester tester, {List<bool>? result}) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(useMaterial3: true),
      home: Builder(
        builder: (ctx) => Scaffold(body: TextButton(onPressed: () async {
          final saved = await showProductEditor(ctx, api, 'RG-WHI', itemGroups: ['Saree', 'Kurti']);
          result?.add(saved ?? false);
        }, child: const Text('open'))),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); // the fake server answers
    await tester.pumpAndSettle();
  }

  setUp(() {
    shop = _Shop();
    printed.clear();
    api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient(shop.handle));
  });
  tearDown(() => ThermalPrinter.sendOverride = null);

  testWidgets('a whole product saved as Standard is fixed to Luxury in one go, then its stickers are reprinted', (tester) async {
    ThermalPrinter.sendOverride = (parts, onAccepted) async {
      printed.add(parts.length);
      onAccepted?.call(parts.length);
      return SendResult(parts.length);
    };
    final result = <bool>[];
    await open(tester, result: result);
    expect(find.text('Fix product'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('btn_save_fixes'))).onPressed, isNull, reason: 'nothing changed yet');

    await tester.tap(find.byKey(const ValueKey('btn_tick_all')));
    await tester.pumpAndSettle();
    expect(find.text('Set for ticked (2):'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('bulk_quality')), 'Luxury');
    await tester.tap(find.byKey(const ValueKey('btn_apply_bulk')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byKey(const ValueKey('quality_RG-WHI'))).controller!.text, 'Luxury');
    expect(tester.widget<TextField>(find.byKey(const ValueKey('quality_RG-PIS'))).controller!.text, 'Luxury');
    expect(find.text('2 changes to save'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('btn_save_fixes')));
    await tester.pumpAndSettle();
    final save = shop.bodies['api.product_editor.save_product_editor']!.single;
    expect(save['family'], isEmpty, reason: 'only what changed is sent');
    expect(save['variants'], [
      {'quality': 'Luxury', 'item_code': 'RG-WHI'},
      {'quality': 'Luxury', 'item_code': 'RG-PIS'},
    ]);

    expect(find.byKey(const ValueKey('reprint_prompt')), findsOneWidget);
    expect(find.textContaining('4 stickers already printed'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reprint_size_45x35')));
    await tester.tap(find.byKey(const ValueKey('btn_reprint_now')));
    await tester.pumpAndSettle();
    final re = shop.bodies['thermal.reprint_bytes']!.single;
    expect(re['piece_nos'], ['2000000001', '2000000002', '2000000003', '2000000004'], reason: 'the same numbers, no new ones');
    expect(re['size'], '45x35');
    expect(printed, [1]);
    expect(result, [true]);
  });

  testWidgets('one piece, one field: only that cell is sent; family fields go in family', (tester) async {
    await open(tester);
    await tester.enterText(find.byKey(const ValueKey('sell_RG-PIS')), '5200');
    await tester.enterText(find.byKey(const ValueKey('fix_name')), 'ROYAL GRACE LUXE');
    await tester.pumpAndSettle();
    expect(find.text('2 changes to save'), findsOneWidget);
    ThermalPrinter.sendOverride = (parts, onAccepted) async => SendResult(parts.length);
    await tester.tap(find.byKey(const ValueKey('btn_save_fixes')));
    await tester.pumpAndSettle();
    final save = shop.bodies['api.product_editor.save_product_editor']!.single;
    expect(save['family'], {'item_name': 'ROYAL GRACE LUXE'});
    expect(save['variants'], [
      {'selling_price': 5200.0, 'item_code': 'RG-PIS'}
    ]);
  });

  testWidgets('a refused fix keeps the editor open and says why', (tester) async {
    shop.refuse = "'ROYAL GRACE - Red' and 'ROYAL GRACE - White' would be the same piece (White · Free Size · Standard).";
    final result = <bool>[];
    await open(tester, result: result);
    await tester.enterText(find.byKey(const ValueKey('colour_RG-PIS')), 'White');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('btn_save_fixes')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('fix_error')), findsOneWidget);
    expect(find.textContaining('would be the same piece'), findsOneWidget);
    expect(find.text('Fix product'), findsOneWidget, reason: 'still open: nothing was saved');
    expect(result, isEmpty);
  });

  testWidgets('a product without sizes/colours shows no attribute columns', (tester) async {
    shop.family = false;
    await open(tester);
    expect(find.byKey(const ValueKey('colour_SOLO')), findsNothing);
    expect(find.byKey(const ValueKey('quality_SOLO')), findsNothing);
    expect(find.byKey(const ValueKey('sell_SOLO')), findsOneWidget);
  });
}

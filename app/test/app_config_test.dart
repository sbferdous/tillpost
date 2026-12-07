import 'dart:convert';
import 'dart:io';

import 'package:app/models/item_model.dart';
import 'package:app/screens/settings/app_settings_view.dart';
import 'package:app/services/app_config.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/screens/mobile/mobile_theme.dart';
import 'package:app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _ok(Map<String, dynamic> m) =>
    http.Response(jsonEncode({'message': {'success': true, ...m}}), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _answer({Map<String, dynamic> values = const {}}) => {
      'success': true,
      'schema': [
        {'key': 'offline.catalog_refresh_hours', 'group': 'Offline', 'label': 'Refresh every (hours)', 'type': 'int', 'min': 1, 'max': 72, 'default': 12},
        {'key': 'appearance.animations', 'group': 'Appearance', 'label': 'Smooth animations', 'type': 'bool', 'default': true},
        {
          'key': 'sales.payment_modes', 'group': 'Selling', 'label': 'Payment methods', 'type': 'multi_order',
          'options': ['Cash', 'bKash', 'Rocket'], 'default': ['Cash'],
        },
      ],
      'values': {'offline.catalog_refresh_hours': 12, 'appearance.animations': true, 'sales.payment_modes': ['Cash', 'bKash'], ...values},
      'payment_accounts': {'Cash': 'Cash - DS', 'bKash': 'bKash Wallet - DS', 'Rocket': 'Shop Bank - DS'},
      'payment_types': {'Cash': 'Cash', 'bKash': 'Bank', 'Rocket': 'Bank'},
    };

void main() {
  late File f;
  setUp(() {
    f = File('${Directory.systemTemp.createTempSync().path}/cfg.json');
    AppConfig.setInstance(AppConfig(file: f));
  });

  test('values come from the server answer, are kept for an offline start, and fall back only before the first answer', () {
    final c = AppConfig.instance;
    expect(c.catalogRefresh, const Duration(hours: 12)); // fallback
    expect(c.isCashMode('Cash'), isTrue);
    c.apply({'message': _answer(values: {'offline.catalog_refresh_hours': 3})});
    expect(c.catalogRefresh, const Duration(hours: 3));
    expect(c.isCashMode('bKash'), isFalse);

    final restarted = AppConfig(file: f)..load();
    expect(restarted.catalogRefresh, const Duration(hours: 3));
    expect(restarted.paymentModes, ['Cash', 'bKash']);

    restarted.apply({'success': true, 'values': {..._answer()['values'] as Map, 'offline.catalog_refresh_hours': 5}}); // a save answers values only
    expect(restarted.catalogRefresh, const Duration(hours: 5));
    expect(restarted.schema, isNotEmpty, reason: 'the schema is kept');
    expect(() => restarted.apply({'success': false, 'error': 'no'}), throwsStateError);
  });

  test('the fallback has exactly the server SCHEMA keys (app_config.py)', () {
    final py = File('../backend/tillpost/api/app_config.py').readAsStringSync();
    final keys = RegExp(r'"key": "([^"]+)"').allMatches(py).map((m) => m.group(1)).toSet();
    expect(AppConfig.fallback.keys.toSet(), keys);
  });

  testWidgets('settings screen: drawn from the schema, changes wait for Save, a refusal shows the reason', (tester) async {
    final saved = <Map<String, dynamic>>[];
    var refuse = true;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (req.url.path.endsWith('get_app_config')) return _ok(_answer());
        if (req.url.path.endsWith('save_app_config')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (refuse) {
            refuse = false;
            return http.Response(jsonEncode({'message': {'success': false, 'error': 'Refresh every (hours): between 1 and 72.'}}), 200);
          }
          saved.add(body);
          return _ok({'values': {..._answer()['values'] as Map, ...body['values'] as Map}});
        }
        return http.Response('{}', 404);
      }),
    );
    tester.view.physicalSize = const Size(420, 1800); // tall: the phone's printer section sits above the shop settings
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: AppSettingsView(apiService: api))));
    await tester.pumpAndSettle();
    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Cash · bKash'), findsOneWidget);
    expect(find.byKey(const ValueKey('settings_save')), findsNothing);

    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    expect(find.text('13'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('settings_save')));
    await tester.pumpAndSettle();
    expect(find.text('Refresh every (hours): between 1 and 72.'), findsOneWidget);
    expect(saved, isEmpty);

    // payment modes: tick Rocket, shows where the money goes
    await tester.tap(find.byKey(const ValueKey('set_sales.payment_modes')));
    await tester.pumpAndSettle();
    expect(find.text('Money goes to Shop Bank - DS'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('opt_Rocket')));
    await tester.tap(find.byKey(const ValueKey('order_done')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('settings_save')));
    await tester.pumpAndSettle();
    expect(saved.single['values'], {'offline.catalog_refresh_hours': 13, 'sales.payment_modes': ['Cash', 'bKash', 'Rocket']});
    expect(AppConfig.instance.paymentModes, ['Cash', 'bKash', 'Rocket']);
    expect(find.byKey(const ValueKey('settings_save')), findsNothing, reason: 'draft cleared after save');
  });

  testWidgets('the till shows the shop\'s payment modes in its order; a non-cash one takes the exact amount', (tester) async {
    AppConfig.instance.apply(_answer(values: {'sales.payment_modes': ['Rocket', 'Cash']}));
    tester.view.physicalSize = const Size(1400, 1100);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final cart = CartController()
      ..addItem(const ItemModel(itemCode: 'H1', itemName: 'Hijab', itemGroup: 'Hijab', sellingPrice: 300, currency: 'BDT', stockAvailable: 9, uom: 'Nos'));
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => http.Response('{}', 200)));
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: CashTenderModal(cartController: cart, apiService: api)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Rocket'), findsOneWidget);
    expect(find.text('Card'), findsNothing, reason: 'not offered by the shop');
    expect(tester.getTopLeft(find.text('Rocket')).dx, lessThan(tester.getTopLeft(find.text('Cash')).dx));
    await tester.tap(find.text('Rocket'));
    await tester.pumpAndSettle();
    expect(cart.paymentMode, 'Rocket');
  });

  test('light/dark is chosen on each phone and kept on the device only', () {
    final c = AppConfig.instance..apply(_answer());
    c.deviceTheme = '';
    expect(c.themeMode, ThemeMode.system, reason: 'nothing chosen = follow the phone');
    c.deviceTheme = 'light';
    expect(c.themeMode, ThemeMode.light);
    final restarted = AppConfig(file: f)..load();
    expect(restarted.themeMode, ThemeMode.light, reason: 'device choice survives a restart');
    restarted.deviceTheme = 'dark';
    expect(restarted.themeMode, ThemeMode.dark);
  });

  test('colours used on this phone come first, newest first, and survive a restart', () {
    final c = AppConfig.instance..apply(_answer());
    c.useColours(['Red', 'Mint Green']);
    c.useColours(['red', '']);
    expect(c.recentColours, ['red', 'Mint Green']);
    expect((AppConfig(file: f)..load()).recentColours, ['red', 'Mint Green']);
  });

  test('both palettes keep text readable: ink/white on their canvas, white on the accent', () {
    double lum(Color c) => c.computeLuminance();
    double ratio(Color a, Color b) {
      final l1 = lum(a), l2 = lum(b);
      return (l1 > l2 ? l1 + .05 : l2 + .05) / (l1 > l2 ? l2 + .05 : l1 + .05);
    }

    for (final p in [Palette.dark, Palette.light]) {
      expect(ratio(p.text, p.canvas), greaterThan(7), reason: '${p.brightness} text');
      expect(ratio(p.muted, p.canvas), greaterThan(4.5), reason: '${p.brightness} muted');
      expect(ratio(p.muted, p.card), greaterThan(4.5), reason: '${p.brightness} muted on card');
      expect(ratio(p.onAccent, p.accent), greaterThan(4.5), reason: '${p.brightness} button text');
      expect(ratio(p.warn, p.card), greaterThan(4.5), reason: '${p.brightness} amber');
      expect(ratio(p.info, p.card), greaterThan(4.5), reason: '${p.brightness} blue');
      expect(ratio(p.ok, p.card), greaterThan(4.5), reason: '${p.brightness} green');
    }
    Zinc.palette = Palette.light;
    expect(Zinc.canvas, const Color(0xFFFAFAFA), reason: 'light canvas');
    Zinc.palette = Palette.dark;
  });
}

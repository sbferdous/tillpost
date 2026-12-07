import 'dart:convert';
import 'dart:io';

import 'package:app/screens/mobile/phone_account_settings.dart';
import 'package:app/screens/mobile/phone_sign_in.dart';
import 'package:app/services/pairing.dart';
import 'package:app/services/phone_account.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body) => http.Response(jsonEncode({'message': body}), 200, headers: {'content-type': 'application/json'});

void main() {
  late Directory dir;
  late PhoneAccountStore store;
  late List<String> calls;
  var resumeAnswer = <String, dynamic>{'success': true, 'session_token': 'fresh', 'operator': 'Samiu Bin Ferdous', 'cashier_id': 'HR-EMP-2'};

  setUp(() {
    dir = Directory.systemTemp.createTempSync('phone_sign_in');
    store = PhoneAccountStore(File('${dir.path}/phone_account.json'));
    calls = [];
    PhoneBiometrics.availableOverride = () async => true;
    PhoneBiometrics.unlockOverride = () async => true;
  });
  tearDown(() {
    PhoneBiometrics.availableOverride = null;
    PhoneBiometrics.unlockOverride = null;
    dir.deleteSync(recursive: true);
  });

  PosApiService api() => PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          final m = req.url.pathSegments.last.split('.').last;
          calls.add(m);
          return switch (m) {
            'get_security_status' => _json({
                'success': true,
                'owner_username': 'owner@shop',
                'owner_name': 'Karima Akter',
                'cashiers': [
                  {'id': 'HR-EMP-2', 'name': 'Samiu Bin Ferdous', 'designation': 'Manager', 'status': 'Active'},
                  {'id': 'HR-EMP-3', 'name': 'Gone Person', 'designation': 'Cashier', 'status': 'Left'},
                ],
              }),
            'register_phone' => (jsonDecode(req.body) as Map)['pin'] == '482913'
                ? _json({'success': true, 'session_token': 't1', 'operator': 'Samiu Bin Ferdous', 'cashier_id': 'HR-EMP-2', 'role': 'Cashier',
                    'device_id': 'dev1', 'device_key': 'k' * 64})
                : _json({'success': false, 'error': 'Invalid cashier PIN. 4 attempt(s) remaining before temporary lockout.'}),
            'resume_phone' => _json(resumeAnswer),
            _ => _json({'success': false, 'error': 'not mocked'}),
          };
        }),
      );

  Future<void> pump(WidgetTester tester, PosApiService a) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PhoneGate(api: a, store: store, pairing: PairingStore(File('${dir.path}/pair.json')), child: const Scaffold(body: Text('THE APP'))),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  Future<void> typePin(WidgetTester tester, String pin) async {
    for (final d in pin.split('')) {
      await tester.tap(find.byKey(ValueKey('pin_$d')));
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
  }

  testWidgets('first time: pick your name, PIN once, fingerprint on; a wrong PIN says so', (tester) async {
    final a = api();
    await pump(tester, a);
    expect(find.text("Who's using this phone?"), findsOneWidget);
    expect(find.text('Karima Akter'), findsOneWidget, reason: 'the owner signs in with the password');
    expect(find.text('Gone Person'), findsNothing, reason: 'staff who left are not listed');

    await tester.tap(find.byKey(const ValueKey('person_HR-EMP-2')));
    await tester.pumpAndSettle();
    await typePin(tester, '111111');
    expect(find.textContaining('Invalid cashier PIN'), findsOneWidget);
    expect(store.load(), isNull);

    await typePin(tester, '482913');
    expect(find.text('Open with your fingerprint?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bio_yes')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    expect(find.text('THE APP'), findsOneWidget);
    final saved = store.load()!;
    expect((saved.name, saved.deviceId, saved.biometric), ('Samiu Bin Ferdous', 'dev1', true));
    expect(saved.pinMatches('482913'), isTrue);
    expect(File(store.file.path).readAsStringSync(), isNot(contains('482913')), reason: 'the PIN is kept only as a salted hash');
    expect(a.cashierId, 'HR-EMP-2', reason: 'sales on this phone carry who sold');
  });

  testWidgets('next time: locked; the PIN works offline-checked, then the session is refreshed with the device key', (tester) async {
    store.save(PhoneAccount(deviceId: 'dev1', deviceKey: 'k' * 64, cashierId: 'HR-EMP-2', name: 'Samiu Bin Ferdous',
        pinSalt: 's', pinHash: PhoneAccount.hashPin('s', '482913')));
    final a = api();
    await pump(tester, a);
    expect(find.text('Welcome back, Samiu'), findsOneWidget);
    expect(find.byKey(const ValueKey('pin_bio')), findsNothing, reason: 'fingerprint was not turned on');

    await typePin(tester, '000000');
    expect(find.text('Wrong PIN · 4 tries left'), findsOneWidget);
    expect(calls, isNot(contains('resume_phone')));

    await typePin(tester, '482913');
    expect(find.text('THE APP'), findsOneWidget);
    expect(calls, contains('resume_phone'));
    expect(a.sessionToken, 'fresh');

    PhoneSession.instance.lock();
    await tester.pumpAndSettle();
    expect(find.text('Welcome back, Samiu'), findsOneWidget, reason: 'Lock in the menu');
  });

  testWidgets('a phone removed on the PC goes back to sign-in and says why', (tester) async {
    resumeAnswer = {'success': false, 'signed_out': true, 'error': 'This phone was removed on the PC: sign in again with your PIN.'};
    addTearDown(() => resumeAnswer = {'success': true, 'session_token': 'fresh', 'operator': 'Samiu Bin Ferdous', 'cashier_id': 'HR-EMP-2'});
    store.save(PhoneAccount(deviceId: 'dev1', deviceKey: 'k' * 64, cashierId: 'HR-EMP-2', name: 'Samiu Bin Ferdous',
        pinSalt: 's', pinHash: PhoneAccount.hashPin('s', '482913'), biometric: true));
    await pump(tester, api());
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sign_in_notice')), findsOneWidget);
    expect(store.load(), isNull);
  });

  testWidgets('5 wrong PINs on the lock screen sign the person out', (tester) async {
    store.save(PhoneAccount(deviceId: 'dev1', deviceKey: 'k' * 64, cashierId: 'HR-EMP-2', name: 'Samiu Bin Ferdous',
        pinSalt: 's', pinHash: PhoneAccount.hashPin('s', '482913')));
    await pump(tester, api());
    for (var i = 0; i < 5; i++) {
      await typePin(tester, '000000');
    }
    expect(store.load(), isNull);
    expect(find.text("Who's using this phone?"), findsOneWidget);
    expect(find.text('Wrong PIN 5 times: sign in again.'), findsOneWidget);
  });

  testWidgets('Settings → My account: fingerprint on, sign out goes back to the name list', (tester) async {
    store.save(PhoneAccount(deviceId: 'dev1', deviceKey: 'k' * 64, cashierId: 'HR-EMP-2', name: 'Samiu Bin Ferdous',
        pinSalt: 's', pinHash: PhoneAccount.hashPin('s', '482913')));
    final a = api();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PhoneGate(api: a, store: store, pairing: PairingStore(File('${dir.path}/pair.json')),
          child: Scaffold(body: ListView(children: [PhoneAccountSettings(api: a)]))),
    ));
    await tester.pumpAndSettle();
    await typePin(tester, '482913');
    expect(find.byKey(const ValueKey('account_name')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('account_biometric')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpAndSettle();
    expect(store.load()!.biometric, isTrue);
    await tester.tap(find.byKey(const ValueKey('account_sign_out')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sign_out_ok')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(store.load(), isNull);
    expect(find.text("Who's using this phone?"), findsOneWidget);
  });
}

import 'dart:convert';

import 'package:app/services/pos_api_service.dart';
import 'package:app/widgets/device_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('the PC lists signed-in phones and removes one', (tester) async {
    var revoked = <String>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        final m = req.url.pathSegments.last.split('.').last;
        if (m == 'revoke_phone') revoked.add('${(jsonDecode(req.body) as Map)['device_id']}');
        final phones = [
          {'device_id': 'a1', 'name': 'Samiu Bin Ferdous', 'device_name': 'Android phone', 'last_seen': 0, 'revoked': revoked.contains('a1')},
          {'device_id': 'b2', 'name': 'Old Phone', 'device_name': 'Android phone', 'last_seen': 0, 'revoked': true},
        ];
        return http.Response(jsonEncode({'message': {'success': true, 'phones': phones}}), 200, headers: {'content-type': 'application/json'});
      }),
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SignedInPhones(api: api))));
    await tester.pumpAndSettle();
    expect(find.text('Samiu Bin Ferdous'), findsOneWidget);
    expect(find.text('Old Phone'), findsNothing, reason: 'removed phones are not listed');
    await tester.tap(find.byKey(const Key('remove_phone_a1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('remove_phone_ok')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(revoked, ['a1']);
    expect(find.text('No phone is signed in yet.'), findsOneWidget);
  });
}

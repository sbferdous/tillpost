import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/services/pos_api_service.dart';

void main() {
  test('the owner login goes with every request, and a refused delete is an error, not "removed"', () async {
    final seen = <String?>[];
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        seen.add(req.headers['X-Tillpost-Session']);
        final ok = req.headers['X-Tillpost-Session'] == 'owner-token';
        return http.Response(
          jsonEncode({'message': ok ? {'success': true} : {'success': false, 'error': 'Access denied. Administrative role required.'}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await expectLater(api.deleteCashier('HR-EMP-00003'), throwsA(predicate((e) => '$e'.contains('Access denied'))));
    api.setSession(token: 'owner-token', role: 'Owner');
    expect(await api.deleteCashier('HR-EMP-00003'), isTrue);
    api.clearSession();
    await expectLater(api.deleteCashier('HR-EMP-00003'), throwsA(anything));
    expect(seen, [null, 'owner-token', null]);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:app/services/environment_config.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('offline phone: a page seen online opens from its saved copy; a new page says why; identity is never faked', () async {
    final dir = Directory.systemTemp.createTempSync('read_cache');
    var online = true;
    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((req) async {
        if (!online) throw const SocketException('Network is unreachable');
        return http.Response(jsonEncode({'message': {'success': true, 'suppliers': [{'name': 'Shopner Collection'}]}}), 200);
      }),
    )..readCache = File('${dir.path}/read_cache.json');

    final live = await api.getSuppliers();
    expect(api.savedCopy.value, isNull);

    online = false;
    final saved = await api.getSuppliers();
    expect(jsonEncode(saved), jsonEncode(live), reason: 'the same answer, from the phone');
    expect(api.savedCopy.value, isNotNull, reason: 'the page says it is a saved copy');

    await expectLater(api.getSuppliers(search: 'never asked'),
        throwsA(isA<PosApiException>().having((e) => e.message, 'message', startsWith('Offline:'))));
    await expectLater(api.switchEnvironment(TillpostEnvironment.test), throwsA(isA<SocketException>()),
        reason: 'the server identity check never comes from a saved copy');

    online = true;
    api.useLastKnown(TillpostEnvironment.test, 'http://127.0.0.1:8082'); // the phone's offline start after a failed check
    await api.getSuppliers();
    expect(api.savedCopy.value, isNull, reason: 'back online: live again');
    dir.deleteSync(recursive: true);
  });
}

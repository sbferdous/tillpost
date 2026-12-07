import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/services/lan_scanner_server.dart';
import 'package:app/services/update_service.dart';
import 'package:app/widgets/update_banner.dart';

const _secret = 'counter-secret';
final _linuxBytes = utf8.encode('fake linux build 8');
String _sha(List<int> b) => sha256.convert(b).toString();

String _manifest({int build = 8, String? linuxSha}) => jsonEncode({
      'build': build,
      'version': '1.0.0',
      'notes': 'Faster search',
      'linux': {'file': 'tillpost-linux-x64-$build.tar.gz', 'sha256': linuxSha ?? _sha(_linuxBytes)},
      'android': {'file': 'tillpost-android-arm64-$build.apk', 'sha256': _sha(utf8.encode('apk'))},
    });

String _sign(String m, [String key = _secret]) => Hmac(sha256, utf8.encode(key)).convert(utf8.encode(m)).toString();

http.Client _channel(String manifest, {String? sig, List<int>? linux}) => MockClient((req) async {
      final name = req.url.pathSegments.last;
      if (name == 'manifest.json') return http.Response(manifest, 200);
      if (name == 'manifest.sig') return http.Response(sig ?? _sign(manifest), 200);
      if (name.startsWith('tillpost-linux-x64-')) return http.Response.bytes(linux ?? _linuxBytes, 200);
      return http.Response('', 404);
    });

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('tillpost_update_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  UpdateService svc(http.Client c, {int build = 7}) => UpdateService(
        client: c,
        currentBuild: build,
        env: {'TILLPOST_UPDATE_URL': 'http://127.0.0.1:8088/updates/', 'TILLPOST_PAYMENT_TOKEN': _secret, 'TILLPOST_CLIENT_ROOT': tmp.path},
      );

  group('update channel', () {
    test('accepts a signed manifest and sees a newer build', () async {
      final s = svc(_channel(_manifest()));
      final r = (await s.fetchRelease())!;
      expect(r.build, 8);
      expect(r.label, '1.0.0 (build 8)');
      expect(s.isNewer(r), isTrue);
      expect(svc(_channel(_manifest()), build: 8).isNewer(r), isFalse);
      expect(svc(_channel(_manifest()), build: 0).isNewer(r), isFalse, reason: 'developer builds never auto-update');
    });

    test('rejects unsigned, wrongly signed or tampered manifests', () async {
      final m = _manifest();
      expect(await svc(_channel(m, sig: _sign(m, 'other-key'))).fetchRelease(), isNull);
      expect(await svc(_channel(m.replaceAll('Faster', 'Evil'), sig: _sign(m))).fetchRelease(), isNull);
      expect(await svc(MockClient((r) async => r.url.path.endsWith('.json') ? http.Response(m, 200) : http.Response('', 404)))
          .fetchRelease(), isNull);
    });

    test('downloads the new build, checks its SHA-256 and reports ready', () async {
      final s = svc(_channel(_manifest()));
      await s.checkDesktop();
      expect(s.status.value.phase, UpdatePhase.ready);
      expect(File(s.status.value.path!).readAsBytesSync(), _linuxBytes);
      expect(s.status.value.path, '${tmp.path}/updates/tillpost-linux-x64-8.tar.gz');
    });

    test('a corrupted download is not offered', () async {
      final s = svc(_channel(_manifest(), linux: utf8.encode('corrupted')));
      await s.checkDesktop();
      expect(s.status.value.phase, UpdatePhase.failed);
    });

    test('rejects file names that could escape the release folder', () {
      expect(ReleaseFile.fromJson({'file': '../../etc/passwd', 'sha256': _sha(_linuxBytes)}), isNull);
      expect(ReleaseFile.fromJson({'file': 'ok.tar.gz', 'sha256': 'nothex'}), isNull);
    });
  });

  group('counter serves the channel (/updates)', () {
    final server = LanScannerServer.instance;

    test('shop PC serves its release folder; no path tricks', () async {
      File('${tmp.path}/manifest.json').writeAsStringSync('{"build":8}');
      final env = {'TILLPOST_RELEASES_DIR': tmp.path};
      final (ok, type, body) = await server.serveUpdate('manifest.json', env: env);
      expect([ok, type, utf8.decode(body)], [200, 'application/json', '{"build":8}']);
      expect((await server.serveUpdate('..%2Fsecret', env: env)).$1, 404);
      expect((await server.serveUpdate('.env', env: env)).$1, 404);
      expect((await server.serveUpdate('missing.apk', env: env)).$1, 404);
    });

    test('companion forwards to the shop PC; never loops to itself', () async {
      final up = MockClient((r) async => http.Response('{"build":9}', 200, headers: {'content-type': 'application/json'}));
      final (s1, _, b1) = await server.serveUpdate('manifest.json',
          env: {'TILLPOST_UPDATE_URL': 'http://tillpost-shop:8088/updates'}, client: up);
      expect([s1, utf8.decode(b1)], [200, '{"build":9}']);
      expect((await server.serveUpdate('manifest.json', env: {'TILLPOST_UPDATE_URL': 'http://127.0.0.1:8088/updates'}, client: up)).$1,
          404);
    });
  });

  group('update banner', () {
    testWidgets('appears when ready, with the right action per platform', (tester) async {
      final s = svc(_channel(_manifest()));
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: UpdateBanner(service: s, android: false))));
      expect(find.byKey(const ValueKey('update_banner')), findsNothing);

      s.status.value = UpdateStatus(UpdatePhase.ready, release: Release.fromJson(jsonDecode(_manifest())), path: '/x');
      await tester.pump();
      expect(find.textContaining('Tillpost 1.0.0 (build 8) is ready — Faster search'), findsOneWidget);
      expect(find.text('Restart & update'), findsOneWidget);

      await tester.pumpWidget(MaterialApp(home: Scaffold(body: UpdateBanner(service: s, android: true))));
      expect(find.text('Install update'), findsOneWidget);
    });
  });
}

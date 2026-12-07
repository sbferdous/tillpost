import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// Baked in by scripts/build_linux.sh / build_apk.sh (`--dart-define`). 0 = developer build: never auto-updates.
const appBuild = int.fromEnvironment('TILLPOST_BUILD');
const appVersion = String.fromEnvironment('TILLPOST_VERSION', defaultValue: 'dev');

class ReleaseFile {
  final String file;
  final String sha256;
  const ReleaseFile(this.file, this.sha256);

  static ReleaseFile? fromJson(Object? j) {
    if (j is! Map) return null;
    final f = '${j['file'] ?? ''}', h = '${j['sha256'] ?? ''}'.toLowerCase();
    // Plain file names only: they become paths under the release folder.
    if (!RegExp(r'^[A-Za-z0-9._+-]+$').hasMatch(f) || f.startsWith('.') || !RegExp(r'^[0-9a-f]{64}$').hasMatch(h)) return null;
    return ReleaseFile(f, h);
  }
}

/// One entry of the update channel (`manifest.json`, written by scripts/release.sh).
class Release {
  final int build;
  final String version;
  final String notes;
  final ReleaseFile? linux;
  final ReleaseFile? android;
  const Release({required this.build, required this.version, this.notes = '', this.linux, this.android});

  String get label => '$version (build $build)';

  static Release? fromJson(Object? j) {
    if (j is! Map || j['build'] is! int) return null;
    return Release(
      build: j['build'] as int,
      version: '${j['version'] ?? ''}',
      notes: '${j['notes'] ?? ''}',
      linux: ReleaseFile.fromJson(j['linux']),
      android: ReleaseFile.fromJson(j['android']),
    );
  }
}

enum UpdatePhase { idle, downloading, ready, installing, failed }

class UpdateStatus {
  final UpdatePhase phase;
  final Release? release;
  final String? path;
  final String? message;
  const UpdateStatus(this.phase, {this.release, this.path, this.message});
  static const idle = UpdateStatus(UpdatePhase.idle);
}

/// App updates from the shop's update channel.
///
/// The channel is a folder with `manifest.json` + `manifest.sig` + the build files, served at
/// TILLPOST_UPDATE_URL (today the shop PC's POS on :8088/updates, later any server). Counters verify the
/// manifest with the counters' shared secret and each file's SHA-256; phones get it through their counter
/// and Android itself checks the APK signature.
class UpdateService {
  static final UpdateService instance = UpdateService();

  final http.Client _client;
  final Map<String, String> _env;
  final int currentBuild;

  UpdateService({http.Client? client, Map<String, String>? env, this.currentBuild = appBuild})
      : _client = client ?? http.Client(),
        _env = env ?? Platform.environment;

  final ValueNotifier<UpdateStatus> status = ValueNotifier(UpdateStatus.idle);
  Timer? _timer;

  String get baseUrl => (_env['TILLPOST_UPDATE_URL'] ?? '').trim().replaceAll(RegExp(r'/+$'), '');
  String get clientRoot => (_env['TILLPOST_CLIENT_ROOT'] ?? '').trim().isNotEmpty ? _env['TILLPOST_CLIENT_ROOT']!.trim() : '/opt/tillpost/client';
  String get _secret => (_env['TILLPOST_PAYMENT_TOKEN'] ?? '').trim();

  bool isNewer(Release r) => currentBuild > 0 && r.build > currentBuild;

  Future<http.Response?> _get(String url, Duration timeout) async {
    try {
      final r = await _client.get(Uri.parse(url)).timeout(timeout);
      return r.statusCode == 200 ? r : null;
    } catch (_) {
      return null;
    }
  }

  /// The channel's current release, or null if unreachable / unsigned / malformed.
  Future<Release?> fetchRelease({String? base, bool verify = true}) async {
    final b = (base ?? baseUrl).replaceAll(RegExp(r'/+$'), '');
    if (b.isEmpty) return null;
    final m = await _get('$b/manifest.json', const Duration(seconds: 10));
    if (m == null) return null;
    if (verify) {
      if (_secret.isEmpty) return null;
      final sig = await _get('$b/manifest.sig', const Duration(seconds: 10));
      final want = Hmac(sha256, utf8.encode(_secret)).convert(m.bodyBytes).toString();
      if (sig == null || !_equal(sig.body.trim().toLowerCase(), want)) return null;
    }
    try {
      return Release.fromJson(jsonDecode(utf8.decode(m.bodyBytes)));
    } catch (_) {
      return null;
    }
  }

  /// Downloads [file] from [base] into [dir] and checks its SHA-256 (reuses an earlier good download).
  Future<File?> _download(String base, ReleaseFile file, String dir) async {
    final target = File('$dir/${file.file}');
    if (await target.exists() && sha256.convert(await target.readAsBytes()).toString() == file.sha256) return target;
    final r = await _get('$base/${file.file}', const Duration(minutes: 10));
    if (r == null || sha256.convert(r.bodyBytes).toString() != file.sha256) return null;
    await target.parent.create(recursive: true);
    await target.writeAsBytes(r.bodyBytes, flush: true);
    return target;
  }

  // ------------------------------------------------------------------ desktop counters

  /// Checks the channel and downloads a newer Linux build in the background; status → ready.
  Future<void> checkDesktop() async {
    final phase = status.value.phase;
    if (phase == UpdatePhase.downloading || phase == UpdatePhase.ready || phase == UpdatePhase.installing) return;
    final r = await fetchRelease();
    if (r == null || !isNewer(r) || r.linux == null) return;
    status.value = UpdateStatus(UpdatePhase.downloading, release: r);
    final f = await _download(baseUrl, r.linux!, '$clientRoot/updates');
    status.value = f == null
        ? UpdateStatus(UpdatePhase.failed, release: r, message: 'Download of ${r.label} failed; will retry.')
        : UpdateStatus(UpdatePhase.ready, release: r, path: f.path);
  }

  /// Swaps in the downloaded build and restarts via the launcher, which rolls back if it won't start.
  Future<void> applyAndRestart() async {
    final s = status.value;
    if (s.phase != UpdatePhase.ready || s.path == null) return;
    status.value = UpdateStatus(UpdatePhase.installing, release: s.release, path: s.path);
    final r = await Process.run('$clientRoot/tillpost-update-app', [s.path!]);
    if (r.exitCode != 0) {
      status.value = UpdateStatus(UpdatePhase.failed, release: s.release, message: 'Install failed: ${r.stderr}'.trim());
      return;
    }
    await Process.start('$clientRoot/tillpost-launch', const [], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// Counters: check at start and every 30 minutes; clear the rollback marker once this build runs fine.
  void startDesktop() {
    if (currentBuild <= 0 || baseUrl.isEmpty || Platform.environment.containsKey('FLUTTER_TEST')) return;
    Timer(const Duration(seconds: 60), () {
      final pending = File('$clientRoot/update-pending');
      if (pending.existsSync()) pending.deleteSync();
    });
    unawaited(checkDesktop());
    _timer ??= Timer.periodic(const Duration(minutes: 30), (_) => checkDesktop());
  }

  // ------------------------------------------------------------------ phones

  static const _installer = MethodChannel('tillpost/installer');

  /// Phones: [counterBase] is the paired counter's `http://<ip>:8088/updates`. Downloads a newer APK.
  Future<void> checkAndroid(String counterBase) async {
    final phase = status.value.phase;
    if (phase == UpdatePhase.downloading || phase == UpdatePhase.ready) return;
    final r = await fetchRelease(base: counterBase, verify: false); // Android verifies the APK signature itself
    if (r == null || !isNewer(r) || r.android == null) return;
    status.value = UpdateStatus(UpdatePhase.downloading, release: r);
    final cache = await _installer.invokeMethod<String>('cacheDir');
    final f = cache == null ? null : await _download(counterBase, r.android!, '$cache/updates');
    status.value = f == null
        ? UpdateStatus(UpdatePhase.failed, release: r, message: 'Download failed; will retry.')
        : UpdateStatus(UpdatePhase.ready, release: r, path: f.path);
  }

  /// Opens Android's installer (first time it asks to allow installing from Tillpost).
  Future<String?> installAndroid() async {
    final p = status.value.path;
    if (p == null) return null;
    return _installer.invokeMethod<String>('install', {'path': p});
  }

  static bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var d = 0;
    for (var i = 0; i < a.length; i++) {
      d |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return d == 0;
  }
}

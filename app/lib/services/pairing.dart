import 'dart:convert';
import 'dart:io';

import 'pos_api_service.dart';
import 'app_home.dart';

/// What the desktop's login-screen QR carries so a phone can configure itself without typing:
/// the LAN scanner bridge (ip/port/token) plus the backend the phone should use.
class PairingInfo {
  final String lanHost;
  final int lanPort;
  final String token;

  /// Backend URL reachable from the phone (Tailscale / LAN), or null when the desktop only has loopback.
  final String? server;

  /// 'PRODUCTION' or 'TEST'; the phone's handshake must find exactly this environment.
  final String env;
  final List<String> tailscale;

  const PairingInfo({
    required this.lanHost,
    required this.lanPort,
    required this.token,
    this.server,
    this.env = 'PRODUCTION',
    this.tailscale = const [],
  });

  Map<String, dynamic> toJson() => {
        'ip': lanHost,
        'port': lanPort,
        'token': token,
        if (server != null) 'server': server,
        'env': env,
        if (tailscale.isNotEmpty) 'ts': tailscale,
      };

  /// Parses a scanned QR. Returns null for anything that is not a Tillpost pairing code.
  static PairingInfo? tryParse(String raw) {
    try {
      final d = jsonDecode(raw);
      if (d is! Map<String, dynamic>) return null;
      final ip = d['ip']?.toString() ?? '';
      final port = d['port'] is int ? d['port'] as int : int.tryParse('${d['port']}');
      final token = d['token']?.toString() ?? '';
      if (ip.isEmpty || port == null || token.isEmpty) return null;
      final server = d['server']?.toString();
      final serverUri = server == null ? null : Uri.tryParse(server);
      if (server != null && (serverUri == null || !serverUri.hasScheme || serverUri.host.isEmpty)) return null;
      final env = d['env']?.toString().toUpperCase() == 'TEST' ? 'TEST' : 'PRODUCTION';
      final ts = (d['ts'] is List) ? (d['ts'] as List).map((e) => e.toString()).toList() : <String>[];
      return PairingInfo(lanHost: ip, lanPort: port, token: token, server: server, env: env, tailscale: ts);
    } catch (_) {
      return null;
    }
  }

  /// Desktop side: build the QR payload from the running API service.
  static PairingInfo fromDesktop(PosApiService api, {required String lanHost, required int lanPort, required String token}) {
    bool loopback(String url) {
      final h = Uri.tryParse(url)?.host ?? '';
      return h.isEmpty || h == 'localhost' || h.startsWith('127.');
    }

    // The phone can't use 127.0.0.1; prefer a Tailscale route, else the desktop's own non-loopback URL.
    final reachable = api.discoveryCandidates.where((u) => !loopback(u)).toList();
    return PairingInfo(
      lanHost: lanHost,
      lanPort: lanPort,
      token: token,
      server: reachable.isEmpty ? null : reachable.first,
      env: api.config.environment == TillpostEnvironment.test ? 'TEST' : 'PRODUCTION',
      tailscale: api.tailscaleHosts,
    );
  }

  /// Same pairing, reached through a different counter (the phone moved to another Wi-Fi).
  PairingInfo withLanHost(String host) =>
      PairingInfo(lanHost: host, lanPort: lanPort, token: token, server: server, env: env, tailscale: tailscale);

  /// Phone side: reach the shop server through the counter on this Wi-Fi (`/backend` proxy, no Tailscale
  /// needed), else directly over Tailscale via [server]. Throws if neither answers as the right environment.
  /// No network: the last route, unchecked, so the phone shows its saved copies ([PosApiService.useLastKnown]).
  void applyOffline(PosApiService api) {
    api.tailscaleHosts = tailscale;
    api.requestHeaders['X-Tillpost-Device-Token'] = token;
    api.useLastKnown(env == 'TEST' ? TillpostEnvironment.test : TillpostEnvironment.production,
        'http://$lanHost:$lanPort/backend');
  }

  Future<void> applyTo(PosApiService api) async {
    api.tailscaleHosts = tailscale;
    api.requestHeaders['X-Tillpost-Device-Token'] = token;
    final target = env == 'TEST' ? TillpostEnvironment.test : TillpostEnvironment.production;
    try {
      await api.switchEnvironment(target, explicitUrl: 'http://$lanHost:$lanPort/backend');
    } catch (_) {
      if (server == null) rethrow;
      await api.switchEnvironment(target, explicitUrl: server);
    }
  }
}

/// Persists the last pairing on the device.
class PairingStore {
  final File file;
  PairingStore(this.file);

  // shortcut: no path_provider; the app data dir is systemTemp's parent on Android (…/<pkg>/cache).
  // Switch to getApplicationSupportDirectory() if path_provider is ever added.
  factory PairingStore.device() {
    final base = Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost';
    return PairingStore(File('$base/tillpost_pairing.json'));
  }

  PairingInfo? load() {
    try {
      return file.existsSync() ? PairingInfo.tryParse(file.readAsStringSync()) : null;
    } catch (_) {
      return null;
    }
  }

  void save(PairingInfo info) {
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(jsonEncode(info.toJson()));
  }

  void clear() {
    if (file.existsSync()) file.deleteSync();
  }
}

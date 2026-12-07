import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'payment_alert_notifier.dart';
import 'payment_sms.dart';

/// Embedded lightweight HTTP server running inside the Desktop POS.
/// Listens on LAN port 8088 to receive real-time barcode scans from
/// Android mobile scanner companions over the shop Wi-Fi.
class LanScannerServer {
  static LanScannerServer? _instance;
  static LanScannerServer get instance => _instance ??= LanScannerServer._();

  HttpServer? _server;
  final int port = 8088;

  /// Counter: prints stickers a paired phone asked for on this computer's sticker printer (POST /print).
  Future<Map<String, dynamic>> Function(Map<String, dynamic> request)? onPrintRequest;
  final ValueNotifier<bool> isRunning = ValueNotifier<bool>(false);
  final ValueNotifier<String?> serverAddress = ValueNotifier<String?>(null);
  final ValueNotifier<int> totalScansReceived = ValueNotifier<int>(0);
  final ValueNotifier<String?> lastScannedBarcode = ValueNotifier<String?>(null);

  Function(String barcode)? onBarcodeScanned;

  /// Per-run secret shown in the login-screen pairing QR; `/pair` requires it.
  // shortcut: /scan and /ping do not check the token yet, enforce once the Android app pairs via QR.
  final String pairingToken = _newToken();

  /// Names of phones that pinged or paired within [deviceTimeout], for the login-screen bubbles.
  final ValueNotifier<List<String>> pairedDevices = ValueNotifier<List<String>>(const []);
  static const Duration deviceTimeout = Duration(seconds: 15);
  final Map<String, DateTime> _lastSeen = {};
  final Set<String> _unpaired = {};
  Timer? _pruneTimer;

  /// Shared secret for `/api/payment-notify`: a fixed TILLPOST_PAYMENT_TOKEN for SMS forwarders,
  /// else this run's pairing token. Unauthenticated alerts could auto-complete sales, so it is mandatory.
  String get paymentToken {
    final fixed = Platform.environment['TILLPOST_PAYMENT_TOKEN']?.trim() ?? '';
    return fixed.isNotEmpty ? fixed : pairingToken;
  }

  /// Shop-wide phone token (identical on every counter, from /etc/tillpost/env), so a phone paired once
  /// can use whichever counter shares its Wi-Fi. Without it (developer machine) this run's pairing token.
  String get deviceToken {
    final fixed = Platform.environment['TILLPOST_DEVICE_TOKEN']?.trim() ?? '';
    return fixed.isNotEmpty ? fixed : pairingToken;
  }

  /// This counter's role ('master' = shop PC with the database, 'companion' = e.g. the fair laptop).
  String get role => Platform.environment['TILLPOST_ROLE']?.trim().isNotEmpty == true ? Platform.environment['TILLPOST_ROLE']!.trim() : 'master';

  /// Last payment-SMS outcome, shown in Settings → System Diagnostics to help set up the listener phone.
  final ValueNotifier<String?> lastSmsResult = ValueNotifier<String?>(null);

  /// `/api/sms-inbound`: a signed SMS from the listener phone. Valid payments go to the tender screen.
  PaymentSmsResult acceptSmsInbound(String raw, String? signature,
      {PaymentSmsConfig? config, PaymentAlertNotifier? notifier, DateTime? now}) {
    final r = handleSignedSms(raw, signature, config ?? PaymentSmsConfig.fromEnv(Platform.environment), now: now);
    if (r.alert != null) (notifier ?? PaymentAlertNotifier.instance).add(r.alert!);
    if (r.status != HttpStatus.unauthorized) {
      final t = now ?? DateTime.now();
      lastSmsResult.value = '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')} ${r.reason}';
    }
    return r;
  }

  /// This counter's shop-server URL; paired phones reach the database through `/backend/...`.
  String Function()? backendBaseUrl;
  http.Client? proxyClient;

  /// Largest body a phone may send through this counter: full-size Tillpost Studios photos (the server allows 25 MB).
  static const maxProxyBody = 26 * 1024 * 1024;

  /// The whole request body, or null when it is larger than [maxProxyBody] (never forwarded cut short).
  static Future<List<int>?> readProxyBody(Stream<List<int>> request, {int limit = maxProxyBody}) async {
    final body = BytesBuilder(copy: false);
    await for (final chunk in request) {
      body.add(chunk);
      if (body.length > limit) return null;
    }
    return body.takeBytes();
  }

  /// A phone dropping its connection or a bad request must not leave an uncaught error: answer 500 if still possible.
  Future<void> _guard(HttpRequest request, Future<void> Function() handle) async {
    try {
      await handle();
    } catch (e) {
      debugPrint('⚠️ [LAN Scanner Server] ${request.uri.path}: $e');
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  /// `/backend/api/...` for paired phones: forwards to this counter's shop server, so phones on the
  /// shop or fair Wi-Fi need no Tailscale. Only `/api/` paths, only with the phone token.
  Future<(int, String, List<int>)> proxyBackend({
    required String method,
    required String pathAndQuery,
    required Map<String, String> headers,
    required List<int> body,
  }) async {
    List<int> err(String m) => utf8.encode(jsonEncode({'success': false, 'error': m}));
    if (headers['x-tillpost-device-token'] != deviceToken) return (HttpStatus.forbidden, 'application/json', err('Phone not paired.'));
    final rest = pathAndQuery.substring('/backend'.length);
    // Decoded segments: "/api/..%2Fapp" must not climb out of /api/ once the shop server decodes the %2F.
    final sneaky = Uri.parse(rest).pathSegments.any((s) => s.contains('..') || s.contains('/') || s.contains('\\'));
    if (!rest.startsWith('/api/') || sneaky) return (HttpStatus.notFound, 'application/json', err('Only /api/ is forwarded.'));
    final base = backendBaseUrl?.call() ?? '';
    if (base.isEmpty) return (HttpStatus.serviceUnavailable, 'application/json', err('This counter has no shop server.'));

    final req = http.Request(method, Uri.parse('$base$rest'))..bodyBytes = body;
    for (final h in const ['content-type', 'accept', 'x-tillpost-session', 'x-master-token']) {
      if (headers[h] != null) req.headers[h] = headers[h]!;
    }
    final client = proxyClient ?? http.Client();
    try {
      final res = await http.Response.fromStream(await client.send(req).timeout(Duration(seconds: body.length > 2 * 1024 * 1024 ? 180 : 30)));
      return (res.statusCode, res.headers['content-type'] ?? 'application/json', res.bodyBytes);
    } catch (e) {
      return (HttpStatus.badGateway, 'application/json', err('Shop server not reachable from this counter: $e'));
    } finally {
      if (proxyClient == null) client.close();
    }
  }

  /// `/updates/<file>`: the app update channel for phones (and other counters). The shop PC serves its
  /// release folder (TILLPOST_RELEASES_DIR); a counter without one passes the request to TILLPOST_UPDATE_URL.
  Future<(int, String, List<int>)> serveUpdate(String name, {Map<String, String>? env, http.Client? client}) async {
    final e = env ?? Platform.environment;
    List<int> msg(String m) => utf8.encode(jsonEncode({'success': false, 'error': m}));
    if (!RegExp(r'^[A-Za-z0-9._+-]+$').hasMatch(name) || name.startsWith('.')) {
      return (HttpStatus.notFound, 'application/json', msg('No such file.'));
    }
    final type = name.endsWith('.json') ? 'application/json' : 'application/octet-stream';
    final dir = (e['TILLPOST_RELEASES_DIR'] ?? '').trim();
    if (dir.isNotEmpty) {
      final f = File('$dir/$name');
      return await f.exists()
          ? (HttpStatus.ok, type, await f.readAsBytes())
          : (HttpStatus.notFound, 'application/json', msg('No such file.'));
    }
    final upstream = (e['TILLPOST_UPDATE_URL'] ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    final host = Uri.tryParse(upstream)?.host ?? '';
    if (upstream.isEmpty || host == 'localhost' || host.startsWith('127.')) {
      return (HttpStatus.notFound, 'application/json', msg('This counter has no update channel.'));
    }
    final c = client ?? http.Client();
    try {
      final r = await c.get(Uri.parse('$upstream/$name')).timeout(const Duration(minutes: 5));
      return (r.statusCode, r.headers['content-type'] ?? type, r.bodyBytes);
    } catch (err) {
      return (HttpStatus.badGateway, 'application/json', msg('Update channel not reachable: $err'));
    }
  }

  /// `/api/payment-notify` body handling: returns (HTTP status, JSON body).
  (int, Map<String, dynamic>) acceptPaymentNotify(Map<String, dynamic> data, String? token,
      {PaymentAlertNotifier? notifier}) {
    if (token == null || token != paymentToken) {
      return (HttpStatus.forbidden, {'success': false, 'error': 'Invalid or missing token.'});
    }
    final alert = PaymentAlert.tryParse(data);
    if (alert == null) {
      return (HttpStatus.badRequest, {'success': false, 'error': 'Need amount > 0, trx_id and channel.'});
    }
    final added = (notifier ?? PaymentAlertNotifier.instance).add(alert);
    return added
        ? (HttpStatus.ok, {'success': true, 'trx_id': alert.trxId})
        : (HttpStatus.conflict, {'success': false, 'error': 'Duplicate trx_id.'});
  }

  LanScannerServer._();

  static String _newToken() {
    final rnd = Random.secure();
    return List.generate(16, (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// `/pair`: registers [name] when [token] matches; also re-allows a previously unpaired phone.
  bool pairDevice(String name, String token) {
    if (name.isEmpty || (token != pairingToken && token != deviceToken)) return false;
    _unpaired.remove(name);
    touchDevice(name);
    return true;
  }

  /// `/ping?device=`: keeps a phone listed. Phones the cashier unpaired stay hidden until they pair again.
  void touchDevice(String name, {DateTime? now}) {
    if (name.isEmpty || _unpaired.contains(name)) return;
    _lastSeen[name] = now ?? DateTime.now();
    pruneStaleDevices(now: now);
  }

  void unpairDevice(String name) {
    _unpaired.add(name);
    _lastSeen.remove(name);
    _publishDevices();
  }

  void pruneStaleDevices({DateTime? now}) {
    final cutoff = (now ?? DateTime.now()).subtract(deviceTimeout);
    _lastSeen.removeWhere((_, seen) => seen.isBefore(cutoff));
    _publishDevices();
  }

  void _publishDevices() {
    final names = _lastSeen.keys.toList()..sort();
    if (!listEquals(names, pairedDevices.value)) pairedDevices.value = names;
  }

  /// Starts the HTTP listener on 0.0.0.0:8088. Safe to call again to set the scan callback.
  Future<void> start({Function(String barcode)? onBarcodeScanned}) async {
    if (onBarcodeScanned != null) this.onBarcodeScanned = onBarcodeScanned;
    if (_server != null) return;

    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      isRunning.value = true;
      serverAddress.value = 'http://127.0.0.1:$port';
      return;
    }

    try {
      _server = await HttpServer.bind(InternetAddress.anyIPv4, port);
      isRunning.value = true;
      _pruneTimer = Timer.periodic(const Duration(seconds: 5), (_) => pruneStaleDevices());

      final localIp = await getLocalIpAddress();
      serverAddress.value = 'http://$localIp:$port';
      debugPrint('📱 [LAN Scanner Server] Active at http://$localIp:$port');

      _server!.listen((HttpRequest request) => _guard(request, () async {
        // Handle CORS for local web/client cross-calls
        request.response.headers.add('Access-Control-Allow-Origin', '*');
        request.response.headers.add('Access-Control-Allow-Methods', 'POST, GET, OPTIONS');
        request.response.headers.add('Access-Control-Allow-Headers', 'Content-Type, X-Tillpost-Token, X-Tillpost-Device-Token');

        if (request.method == 'OPTIONS') {
          request.response.statusCode = HttpStatus.ok;
          await request.response.close();
          return;
        }

        final path = request.uri.path;

        if (path.startsWith('/updates/') && request.method == 'GET') {
          final (status, type, bytes) = await serveUpdate(path.substring('/updates/'.length));
          request.response.statusCode = status;
          request.response.headers.set('content-type', type);
          request.response.add(bytes);
        } else if (path.startsWith('/backend/')) {
          final body = await readProxyBody(request);
          final headers = <String, String>{};
          request.headers.forEach((k, v) => headers[k.toLowerCase()] = v.join(','));
          final (status, type, bytes) = body == null
              ? (HttpStatus.requestEntityTooLarge, 'application/json',
                  utf8.encode(jsonEncode({'success': false, 'error': 'Too large: a photo can be at most 25 MB.'})))
              : await proxyBackend(method: request.method, pathAndQuery: request.uri.toString(), headers: headers, body: body);
          request.response.statusCode = status;
          request.response.headers.set('content-type', type);
          request.response.add(bytes);
        } else if (path == '/print' && request.method == 'POST') {
          var result = (HttpStatus.forbidden, <String, dynamic>{'success': false, 'error': 'Phone not paired.'});
          if (request.headers.value('x-tillpost-device-token') == deviceToken) {
            final data = request.contentLength > 65536 ? null : jsonDecode(await utf8.decoder.bind(request).join());
            final handler = onPrintRequest;
            result = data is! Map<String, dynamic>
                ? (HttpStatus.badRequest, {'success': false, 'error': 'Invalid request.'})
                : handler == null
                    ? (HttpStatus.serviceUnavailable, {'success': false, 'error': 'This counter has no sticker printer.'})
                    : (HttpStatus.ok, await handler(data));
          }
          request.response.statusCode = result.$1;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(result.$2));
        } else if (path == '/api/sms-inbound' && request.method == 'POST') {
          final raw = request.contentLength > 16384 ? '' : await utf8.decoder.bind(request).join();
          final r = acceptSmsInbound(raw, request.headers.value('x-signature'));
          request.response.statusCode = r.status;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({'accepted': r.alert != null, 'reason': r.reason}));
        } else if (path == '/scan' && request.method == 'POST') {
          try {
            final content = await utf8.decoder.bind(request).join();
            final data = jsonDecode(content) as Map<String, dynamic>;
            final barcode = data['barcode']?.toString().trim();

            if (barcode != null && barcode.isNotEmpty) {
              totalScansReceived.value++;
              lastScannedBarcode.value = barcode;

              // Dispatch scan to Desktop POS Cart on the main UI thread
              this.onBarcodeScanned?.call(barcode);

              request.response.statusCode = HttpStatus.ok;
              request.response.headers.contentType = ContentType.json;
              request.response.write(jsonEncode({
                'success': true,
                'barcode': barcode,
                'message': 'Barcode received by POS',
                'timestamp': DateTime.now().toIso8601String(),
              }));
            } else {
              request.response.statusCode = HttpStatus.badRequest;
              request.response.headers.contentType = ContentType.json;
              request.response.write(jsonEncode({
                'success': false,
                'error': 'Missing or empty barcode parameter.',
              }));
            }
          } catch (e) {
            request.response.statusCode = HttpStatus.internalServerError;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({
              'success': false,
              'error': 'Internal server error processing scan: $e',
            }));
          }
        } else if (path == '/api/payment-notify' && request.method == 'POST') {
          var result = (HttpStatus.badRequest, <String, dynamic>{'success': false, 'error': 'Invalid JSON body.'});
          try {
            final data = request.contentLength > 4096 ? null : jsonDecode(await utf8.decoder.bind(request).join());
            if (data is Map<String, dynamic>) {
              result = acceptPaymentNotify(
                  data, request.headers.value('x-tillpost-token') ?? data['token']?.toString());
            }
          } catch (_) {}
          request.response.statusCode = result.$1;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(result.$2));
        } else if (path == '/pair' && request.method == 'POST') {
          try {
            final data = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
            final ok = pairDevice(data['device']?.toString().trim() ?? '', data['token']?.toString() ?? '');
            request.response.statusCode = ok ? HttpStatus.ok : HttpStatus.forbidden;
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode({'success': ok}));
          } catch (_) {
            request.response.statusCode = HttpStatus.badRequest;
          }
        } else if ((path == '/ping' || path == '/health') && request.method == 'GET') {
          touchDevice(request.uri.queryParameters['device']?.trim() ?? '');
          request.response.statusCode = HttpStatus.ok;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'success': true,
            'status': 'ready',
            'terminal': Platform.localHostname,
            'role': role,
            'app': 'Tillpost Retail POS',
            'service': 'LAN Barcode Scanner Receiver',
            'port': port,
            'scans_received': totalScansReceived.value,
          }));
        } else {
          request.response.statusCode = HttpStatus.notFound;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode({
            'success': false,
            'error': 'Endpoint not found',
          }));
        }

        await request.response.close();
      }), onError: (Object e) => debugPrint('⚠️ [LAN Scanner Server] listener: $e'));
    } catch (e) {
      debugPrint('⚠️ [LAN Scanner Server] Error binding to port $port: $e');
      isRunning.value = false;
      serverAddress.value = null;
    }
  }

  /// Stops the HTTP listener.
  Future<void> stop() async {
    _pruneTimer?.cancel();
    _pruneTimer = null;
    await _server?.close(force: true);
    _server = null;
    isRunning.value = false;
    serverAddress.value = null;
  }

  /// Discovers the active LAN IP address on Wi-Fi or Ethernet.
  Future<String> getLocalIpAddress() async {
    try {
      final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4, includeLinkLocal: false);
      return pickLanAddress([
        for (final i in interfaces)
          for (final a in i.addresses)
            if (!a.isLoopback) (i.name, a.address),
      ]);
    } catch (_) {
      return '127.0.0.1';
    }
  }

  /// The address phones on the same Wi-Fi can reach: real Wi-Fi/Ethernet first, never Docker bridges,
  /// VPN or VM networks (a PC running Docker has several 172.x bridges phones can't reach).
  @visibleForTesting
  static String pickLanAddress(List<(String, String)> addresses) {
    final virtual = RegExp(r'^(docker|br-|veth|virbr|vmnet|vboxnet|tailscale|tun|tap|wg|zt|lxc|lxd|podman|cni|flannel)');
    final usable = addresses.where((a) => !virtual.hasMatch(a.$1)).map((a) => a.$2).toList();
    for (final prefix in [RegExp(r'^192\.168\.'), RegExp(r'^10\.'), RegExp(r'^172\.(1[6-9]|2\d|3[01])\.')]) {
      final hit = usable.where(prefix.hasMatch).firstOrNull;
      if (hit != null) return hit;
    }
    return usable.firstOrNull ?? '127.0.0.1';
  }
}

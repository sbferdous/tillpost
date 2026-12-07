import 'dart:async';
import 'dart:convert';
import 'app_config.dart';
import 'catalog_store.dart';
import 'offline_queue_service.dart';
import 'dart:io' show Directory, File, Platform, SocketException;
import 'dart:typed_data' show Uint8List;
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:http/http.dart' as http;
import '../models/cashier_model.dart';
import '../models/sticker_model.dart';
import '../models/product_editor_model.dart';
import '../models/customer_model.dart';
import '../models/finance_model.dart';
import '../models/historical_sales_model.dart';
import '../models/item_model.dart';
import '../models/purchase_model.dart';
import '../models/report_models.dart';
import '../models/sale_response.dart';
import '../models/sales_invoice_model.dart';
import '../models/settings_models.dart' hide CashReconciliationModel;
import '../models/stock_model.dart';
import '../models/supplier_model.dart';
import '../models/system_info_model.dart';
import 'environment_config.dart';
import 'update_service.dart' show appBuild;
import 'app_home.dart';

export 'environment_config.dart';

/// The PC removed this phone (or the person left): sign in again with the PIN.
class PhoneSignedOut implements Exception {
  final String message;
  PhoneSignedOut(this.message);
  @override
  String toString() => message;
}

class PosApiException implements Exception {
  final String message;
  final int? statusCode;

  PosApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

/// A piece sticker that was already sold was scanned: the customer is bringing it back. [piece] has the sale
/// (sales_invoice, sale_date, customer_name, paid), the product (item_code, item_name) and its memo line.
class PieceSold extends PosApiException {
  final Map<String, dynamic> piece;
  PieceSold(super.message, this.piece);
}

/// A packet sticker was scanned (undergarments): not a piece itself. [pieces] are what's inside, each with
/// item_code, item_name, type, size, colour, stock and price; the cashier picks the one the customer took.
class PacketScanned extends PosApiException {
  final String name;
  final List<Map<String, dynamic>> pieces;
  PacketScanned(this.name, this.pieces) : super('Packet sticker: pick the piece.');
}

/// Adds [PosApiService.requestHeaders] to every request.
class _HeaderClient extends http.BaseClient {
  final http.Client inner;
  final Map<String, String> headers = {};
  _HeaderClient(this.inner);

  /// Phones: the last good answer of every read (GET), shown when the shop can't be reached. Null = off (PC, tests).
  File? readCache;
  /// When the page on screen came from [readCache]: the time it was saved; null when it is live.
  final ValueNotifier<DateTime?> savedCopy = ValueNotifier(null);
  Map<String, dynamic>? _saved;
  Timer? _write;
  // Never from the cache: the server identity check (a saved copy would fake it), pings and the big catalog
  // (it has its own store).
  static final _live = RegExp(r'get_environment_info|\.ping|get_catalog_snapshot|check_in');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    headers.forEach((k, v) => request.headers.putIfAbsent(k, () => v));
    final file = readCache;
    final key = '${request.url.path}?${request.url.query}'; // no host: LAN and Tailscale routes share one copy
    if (file == null || request.method != 'GET' || _live.hasMatch(key)) return inner.send(request);
    final saved = _saved ??= _readSaved(file);
    try {
      final res = await inner.send(request).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return res;
      final bytes = await res.stream.toBytes();
      if (bytes.length < 512 * 1024) {
        saved[key] = {'at': DateTime.now().millisecondsSinceEpoch, 'body': utf8.decode(bytes, allowMalformed: true)};
        if (saved.length > 300) saved.remove(saved.keys.first); // oldest first (insertion order)
        _write ??= Timer(const Duration(seconds: 2), () {
          _write = null;
          final tmp = File('${file.path}.tmp')..writeAsStringSync(jsonEncode(saved));
          tmp.renameSync(file.path);
        });
      }
      savedCopy.value = null;
      return http.StreamedResponse(Stream.value(bytes), 200,
          headers: res.headers, request: request, contentLength: bytes.length, reasonPhrase: res.reasonPhrase);
    } on Exception catch (e) {
      if (e is! SocketException && e is! http.ClientException && e is! TimeoutException) rethrow;
      final hit = saved[key];
      if (hit is! Map) {
        throw PosApiException('Offline: the shop is out of reach, and this page was never opened online on this '
            'phone. Connect to the shop Wi-Fi or the internet, then try again.', statusCode: 0);
      }
      savedCopy.value = DateTime.fromMillisecondsSinceEpoch(hit['at'] as int);
      final bytes = utf8.encode(hit['body'] as String);
      return http.StreamedResponse(Stream.value(bytes), 200,
          headers: {'content-type': 'application/json'}, request: request, contentLength: bytes.length);
    }
  }

  static Map<String, dynamic> _readSaved(File f) {
    try {
      return f.existsSync() ? Map<String, dynamic>.from(jsonDecode(f.readAsStringSync()) as Map) : {};
    } catch (_) {
      return {}; // a damaged file: start again
    }
  }

  @override
  void close() => inner.close();
}

/// Which backend route the health monitor last reached.
enum BackendLink { unknown, lan, tailscale, offline }

class PosApiService {
  TillpostEnvironmentConfig _config;
  String _baseUrl;
  final http.Client _client;
  final bool _isCustomClient;

  TillpostEnvironmentConfig get config => _config;

  /// Sent with every request. Phones put the shop's device token here so a counter's `/backend` proxy accepts them.
  Map<String, String> get requestHeaders => (_client as _HeaderClient).headers;

  /// Phones: file for the saved copies of every read (see [_HeaderClient.readCache]); [savedCopy] is set while a
  /// page shows one (the time it was saved).
  set readCache(File? f) => (_client as _HeaderClient).readCache = f;
  ValueNotifier<DateTime?> get savedCopy => (_client as _HeaderClient).savedCopy;

  /// A phone that starts with no network can't check the server's identity: aim at the last paired counter
  /// anyway, so pages show their saved copies. The next connection that works runs the full check.
  void useLastKnown(TillpostEnvironment env, String url) {
    if (_config.isConfigured && _baseUrl.isNotEmpty) return;
    _config = TillpostEnvironmentConfig.forEnvironment(env, explicitUrl: url);
    _baseUrl = _config.baseUrl;
    link.value = BackendLink.offline;
  }

  /// Claims a payment TrxID for this counter on the shop server, so two counters can't both use one payment.
  /// Null when the server can't answer (offline counter, or a server without the endpoint): callers proceed.
  Future<({bool claimed, String? by})?> claimPaymentReference(String trxId, String terminal) async {
    try {
      final res = await _client
          .post(_buildUri('/api/method/tillpost.api.payments.claim_payment_reference'),
              headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
              body: jsonEncode({'trx_id': trxId, 'terminal': terminal}))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final d = _extractData(jsonDecode(res.body));
      if (d['success'] != true || d['claimed'] is! bool) return null;
      return (claimed: d['claimed'] as bool, by: d['claimed_by']?.toString());
    } catch (_) {
      return null;
    }
  }
  String get baseUrl => _baseUrl;

  // Master Control elevated session state
  String? _masterToken;
  DateTime? _masterTokenExpiresAt;

  // Authenticated user session state (Phase 2 Role-Based Auth)
  String? _sessionToken;
  String? _operatorRole;
  String? _operatorName;
  String? _cashierId;

  String? get sessionToken => _sessionToken;
  String? get operatorRole => _operatorRole;
  String? get operatorName => _operatorName;
  String? get cashierId => _cashierId;
  bool get isAuthenticated => _sessionToken != null;

  void setSession({
    required String token,
    required String role,
    String? operatorName,
    String? cashierId,
  }) {
    _sessionToken = token;
    // Staff management, approvals… check the logged-in owner/manager on the server: send it with every request.
    requestHeaders['X-Tillpost-Session'] = token;
    _operatorRole = role;
    _operatorName = operatorName;
    _cashierId = cashierId;
  }

  void clearSession() {
    _sessionToken = null;
    requestHeaders.remove('X-Tillpost-Session');
    _operatorRole = null;
    _operatorName = null;
    _cashierId = null;
  }

  bool get isMasterUnlocked {
    if (_masterToken == null || _masterTokenExpiresAt == null) return false;
    return DateTime.now().isBefore(_masterTokenExpiresAt!);
  }

  String? get masterToken => isMasterUnlocked ? _masterToken : null;

  int get masterTokenRemainingSeconds {
    if (!isMasterUnlocked) return 0;
    return _masterTokenExpiresAt!.difference(DateTime.now()).inSeconds;
  }

  void setMasterSession(String token, int expiresInSeconds) {
    _masterToken = token;
    _masterTokenExpiresAt = DateTime.now().add(Duration(seconds: expiresInSeconds));
  }

  void clearMasterSession() {
    _masterToken = null;
    _masterTokenExpiresAt = null;
  }

  PosApiService({
    String? baseUrl,
    http.Client? client,
    TillpostEnvironmentConfig? config,
    List<String>? tailscaleHosts,
  })  : _tailscaleHosts = tailscaleHosts ??
            [Platform.environment['TILLPOST_TAILSCALE_HOST'], Platform.environment['TILLPOST_TAILSCALE_IP']]
                .whereType<String>()
                .toList(),
        _config = config ?? TillpostEnvironmentConfig.resolve(explicitBaseUrl: baseUrl),
        _baseUrl = (config ?? TillpostEnvironmentConfig.resolve(explicitBaseUrl: baseUrl)).baseUrl,
        _client = _HeaderClient(client ?? http.Client()),
        _isCustomClient = client != null {
    _config.logDiagnostic();
  }

  /// Centralized URI builder ensuring absolute URL with valid scheme and host.
  /// Fails closed if the environment backend URL is unconfigured or invalid.
  Uri _buildUri(String path, [Map<String, dynamic>? queryParameters]) {
    if (!_config.isConfigured || _baseUrl.isEmpty) {
      throw PosApiException(
        'Environment backend URL is not configured. Please select or configure an environment.',
        statusCode: 0,
      );
    }
    final normPath = path.startsWith('/') ? path : '/$path';
    final fullUrl = '$_baseUrl$normPath';
    final uri = Uri.tryParse(fullUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw PosApiException(
        'Invalid backend URL configuration: "$fullUrl". Scheme and host are required.',
        statusCode: 0,
      );
    }
    if (queryParameters != null && queryParameters.isNotEmpty) {
      return uri.replace(queryParameters: queryParameters);
    }
    return uri;
  }

  /// Query and verify server-side environment identity against configured expectations.
  Future<Map<String, dynamic>> verifyServerEnvironment() async {
    if (!_config.isConfigured || _baseUrl.isEmpty) {
      throw PosApiException(
        'Environment backend URL is not configured. Please select or configure an environment.',
        statusCode: 0,
      );
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.get_environment_info');
    final http.Response res;
    try {
      res = await _client.get(uri, headers: {'Accept': 'application/json'});
    } catch (e) {
      throw PosApiException('Unable to connect to backend server at $_baseUrl: $e', statusCode: 0);
    }

    if (res.statusCode != 200) {
      throw PosApiException(
        'Server environment handshake failed with HTTP ${res.statusCode}',
        statusCode: res.statusCode,
      );
    }

    final envInfo = _extractData(jsonDecode(res.body));
    final isValidEnv = envInfo['is_valid_environment'] == true;
    final serverEnv = envInfo['environment']?.toString().toUpperCase();
    final expectedEnv = _config.environment == TillpostEnvironment.test
        ? 'TEST'
        : (_config.environment == TillpostEnvironment.production ? 'PRODUCTION' : null);

    if (!isValidEnv || serverEnv == 'UNKNOWN' || serverEnv == 'CONFLICT') {
      _config = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        sourceReason: 'Server reported invalid environment status: $serverEnv',
        isConfigured: false,
      );
      _baseUrl = '';
      throw PosApiException(
        "CRITICAL ENVIRONMENT SECURITY VIOLATION: Server reports invalid environment status '$serverEnv'.",
      );
    }

    if (expectedEnv != null && serverEnv != expectedEnv) {
      _config = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        sourceReason: 'Server environment mismatch: $serverEnv',
        isConfigured: false,
      );
      _baseUrl = '';
      throw PosApiException(
        "CRITICAL ENVIRONMENT MISMATCH: Expected '$expectedEnv', but server reports '$serverEnv'.",
      );
    }

    _config = _config.withVerification(
      serverEnv: serverEnv ?? 'UNKNOWN',
      serverInstanceId: envInfo['server_instance_id']?.toString(),
      siteName: envInfo['site_name']?.toString(),
    );
    return envInfo;
  }

  /// Query server-side environment identity, database markers, and configuration status.
  Future<Map<String, dynamic>> getEnvironmentInfo() async {
    final uri = _buildUri('/api/method/tillpost.api.auth.get_environment_info');
    final res = await _client.get(
      uri,
      headers: {'Accept': 'application/json'},
    );
    if (res.statusCode != 200) {
      throw PosApiException(
        'Failed to query environment info: ${res.statusCode}',
        statusCode: res.statusCode,
      );
    }
    final data = _extractData(jsonDecode(res.body));
    return data;
  }

  /// Dynamically switch runtime backend environment with atomic validation and state purge.
  Future<Map<String, dynamic>> switchEnvironment(
    TillpostEnvironment targetEnv, {
    String? explicitUrl,
    Map<String, String>? environmentVariables,
  }) async {
    // 1. Invalidate previous environment authorization, session, and tokens
    clearMasterSession();
    clearSession();
    shopInfo = null; // another environment's shop must never head these receipts
    link.value = BackendLink.unknown;

    // 2. Resolve candidate configuration WITHOUT committing yet
    final candidateConfig = TillpostEnvironmentConfig.forEnvironment(
      targetEnv,
      explicitUrl: explicitUrl,
      environmentVariables: environmentVariables,
    );
    final candidateUrl = candidateConfig.baseUrl;

    // 3. If candidate is unconfigured (e.g. production selected without URL),
    // mark unconfigured and do not activate candidate as verified server
    if (!candidateConfig.isConfigured || candidateUrl.isEmpty) {
      _config = candidateConfig;
      _baseUrl = '';
      return {
        'success': false,
        'environment': candidateConfig.displayName,
        'is_configured': false,
        'error': 'Environment URL is not configured.',
      };
    }

    // 4. Perform server-side identity handshake against candidate URL
    final Map<String, dynamic> envInfo;
    try {
      final uri = Uri.parse('$candidateUrl/api/method/tillpost.api.auth.get_environment_info');
      final res = await _client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode != 200) {
        throw PosApiException(
          'Target server handshake failed with HTTP ${res.statusCode}',
          statusCode: res.statusCode,
        );
      }
      envInfo = _extractData(jsonDecode(res.body));
    } catch (e) {
      // On failed connection/handshake: invalidate active config and remain unauthenticated.
      // Do NOT silently fall back or activate candidate.
      _config = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        sourceReason: 'Handshake failed with target: $e',
        isConfigured: false,
      );
      _baseUrl = '';
      rethrow;
    }

    // 5. Fail-closed validation of server environment identity
    final isValidEnv = envInfo['is_valid_environment'] == true;
    final serverEnv = envInfo['environment']?.toString().toUpperCase();
    final expectedEnv = targetEnv == TillpostEnvironment.test
        ? 'TEST'
        : (targetEnv == TillpostEnvironment.production ? 'PRODUCTION' : null);

    if (!isValidEnv || serverEnv == 'UNKNOWN' || serverEnv == 'CONFLICT') {
      _config = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        sourceReason: 'Target server has invalid environment status: $serverEnv',
        isConfigured: false,
      );
      _baseUrl = '';
      throw PosApiException(
        "CRITICAL ENVIRONMENT SECURITY VIOLATION: Target server at $candidateUrl has invalid environment status '$serverEnv' (${envInfo['error_reason']}). Connection refused.",
      );
    }

    if (expectedEnv != null && serverEnv != expectedEnv) {
      _config = TillpostEnvironmentConfig(
        environment: TillpostEnvironment.unconfigured,
        baseUrl: '',
        sourceReason: 'Target server environment mismatch: $serverEnv',
        isConfigured: false,
      );
      _baseUrl = '';
      throw PosApiException(
        "CRITICAL ENVIRONMENT MISMATCH: Requested '$expectedEnv', but connected server at $candidateUrl reports '$serverEnv'. Connection refused.",
      );
    }

    // 6. Verification succeeded: atomically commit active config and baseUrl
    _config = candidateConfig.withVerification(
      serverEnv: serverEnv ?? 'UNKNOWN',
      serverInstanceId: envInfo['server_instance_id']?.toString(),
      siteName: envInfo['site_name']?.toString(),
    );
    _baseUrl = candidateUrl;
    _config.logDiagnostic();

    return envInfo;
  }

  /// Restore a previous environment (e.g. leaving the sandbox) and drop all sessions.
  void resetEnvironment(TillpostEnvironmentConfig config) {
    clearMasterSession();
    clearSession();
    shopInfo = null;
    _config = config;
    _baseUrl = config.baseUrl;
    link.value = BackendLink.unknown;
  }

  // ---------------------------------------------------------------------------
  // Backend discovery waterfall: configured URL (local Docker / LAN) → Tailscale MagicDNS → Tailscale IP.
  // Every route must pass the same environment handshake, pinned to the verified server instance,
  // so a different machine's backend (or a TEST server for a PRODUCTION client) is never picked up.
  // ---------------------------------------------------------------------------
  List<String> _tailscaleHosts;

  /// Tailscale MagicDNS names / IPs tried after the configured URL (phones get them from the pairing QR).
  List<String> get tailscaleHosts => List.unmodifiable(_tailscaleHosts);
  set tailscaleHosts(List<String> hosts) => _tailscaleHosts = List.of(hosts);

  final ValueNotifier<BackendLink> link = ValueNotifier(BackendLink.unknown);
  Timer? _healthTimer;
  bool _checkingLink = false;

  /// Build of the shop server's installed part (0 = unknown or a dev server). Set by the check-in.
  int serverBuild = 0;
  DateTime? _lastCheckIn;

  /// Stable id of this counter/phone, kept next to the pairing file.
  static final String deviceId = () {
    final base = Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost';
    final f = File('$base/tillpost_device_id');
    try {
      if (f.existsSync()) return f.readAsStringSync().trim();
      final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36).toUpperCase();
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(id);
      return id;
    } catch (_) {
      return Platform.localHostname;
    }
  }();

  /// Tells the server this device's build (the master's device list) and learns the server's build.
  /// At most once a minute; PCs call it from the connection check, phones from their counter link check.
  Future<void> checkIn() async {
    if (_lastCheckIn != null && DateTime.now().difference(_lastCheckIn!).inSeconds < 60) return;
    _lastCheckIn = DateTime.now();
    try {
      final name = Platform.isAndroid ? 'Phone ${deviceId.substring(deviceId.length - 4)}' : Platform.localHostname;
      final res = await _client.get(_buildUri('/api/method/tillpost.api.settings.ping', {
        'device_id': deviceId,
        'device_name': _operatorName == null ? name : '$name · $_operatorName',
        'platform': Platform.isAndroid ? 'android' : 'linux',
        'build': '$appBuild',
      })).timeout(const Duration(seconds: 6));
      serverBuild = (jsonDecode(res.body)['server_build'] as num?)?.toInt() ?? serverBuild;
    } catch (_) {}
  }

  /// Counters and phones that checked in, newest first: device_id, name, platform, build, last_seen.
  Future<List<Map<String, dynamic>>> getDevices() async {
    final res = await _client.get(_buildUri('/api/method/tillpost.api.settings.get_devices'));
    final data = _extractData(jsonDecode(res.body));
    serverBuild = (data['server_build'] as num?)?.toInt() ?? serverBuild;
    return [for (final d in (data['devices'] as List? ?? [])) Map<String, dynamic>.from(d as Map)];
  }

  /// Ordered candidates. Tailscale entries may be bare hosts/IPs; they reuse the configured URL's port.
  List<String> get discoveryCandidates {
    final primary = _config.baseUrl;
    final port = Uri.tryParse(primary)?.port ?? 8082;
    final urls = <String>[if (primary.isNotEmpty) primary];
    for (final raw in _tailscaleHosts) {
      final h = raw.trim().replaceAll(RegExp(r'/+$'), '');
      if (h.isEmpty) continue;
      final withScheme = h.contains('://') ? h : 'http://$h';
      final u = Uri.tryParse(withScheme);
      if (u == null || u.host.isEmpty) continue;
      final url = u.hasPort ? '${u.scheme}://${u.host}:${u.port}' : '${u.scheme}://${u.host}:$port';
      if (!urls.contains(url)) urls.add(url);
    }
    return urls;
  }

  Future<bool> _probeBackend(String url) async {
    try {
      final res = await _client
          .get(Uri.parse('$url/api/method/tillpost.api.auth.get_environment_info'), headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 4));
      if (res.statusCode != 200) return false;
      final info = _extractData(jsonDecode(res.body));
      if (info['is_valid_environment'] != true) return false;
      final env = info['environment']?.toString().toUpperCase();
      final expected = switch (_config.environment) {
        TillpostEnvironment.test => 'TEST',
        TillpostEnvironment.production => 'PRODUCTION',
        _ => null,
      };
      if (expected != null && env != expected) return false;
      final pinned = _config.serverInstanceId;
      if (pinned != null && pinned.isNotEmpty && info['server_instance_id']?.toString() != pinned) return false;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Walks the waterfall once and switches requests to the first healthy route.
  /// All routes down → [BackendLink.offline]; sales then go straight to the offline queue.
  Future<BackendLink> checkConnection() async {
    if (!_config.isConfigured || _checkingLink) return link.value;
    _checkingLink = true;
    try {
      for (final url in discoveryCandidates) {
        if (await _probeBackend(url)) {
          if (_baseUrl != url) debugPrint('[Discovery] Backend route -> $url');
          _baseUrl = url;
          link.value = url == _config.baseUrl ? BackendLink.lan : BackendLink.tailscale;
          unawaited(checkIn());
          final cfg = AppConfig.instance;
          if (cfg.fetchedAt == null || DateTime.now().difference(cfg.fetchedAt!) > const Duration(minutes: 10)) {
            unawaited(refreshAppConfig().catchError((e) => debugPrint('[AppConfig] refresh failed: $e')));
          }
          final cat = CatalogStore.instance;
          if (cat.isStale(cfg.catalogRefresh)) {
            unawaited(refreshCatalog().catchError((e) => debugPrint('[Catalog] refresh failed: $e')));
          }
          return link.value;
        }
      }
      link.value = BackendLink.offline;
      return link.value;
    } finally {
      _checkingLink = false;
    }
  }

  /// Re-checks every [every] (default 15 s). Idempotent.
  void startHealthMonitor({Duration every = const Duration(seconds: 15)}) {
    _healthTimer?.cancel();
    _healthTimer = Timer.periodic(every, (_) => checkConnection());
    unawaited(checkConnection());
  }

  void stopHealthMonitor() {
    _healthTimer?.cancel();
    _healthTimer = null;
  }

  void dispose() {
    stopHealthMonitor();
    if (!_isCustomClient) {
      _client.close();
    }
  }

  Future<ItemModel> lookupItem(String barcode) async {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) {
      throw PosApiException('Barcode cannot be empty.');
    }

    final uri = _buildUri('/api/method/tillpost.api.pos.lookup_item')
        .replace(queryParameters: {'barcode': trimmed});

    try {
      // v2: no answer in 6 s (or no route at all) -> the phone's own catalog copy answers instead
      final local = CatalogStore.instance;
      if (link.value == BackendLink.offline && !local.isEmpty) {
        final hit = local.lookup(trimmed);
        if (hit != null) return hit;
        _offlinePriceSticker(trimmed);
      }
      final response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      ).timeout(local.isEmpty ? const Duration(seconds: 60) : AppConfig.instance.lookupTimeout);

      if (response.statusCode != 200) {
        throw PosApiException(
          'HTTP Error ${response.statusCode}: ${response.body}',
          statusCode: response.statusCode,
        );
      }

      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw PosApiException('Invalid response format from server.');
      }

      final Map<String, dynamic> body = decoded;
      final bool success = body['success'] == true ||
          (body['message'] is Map<String, dynamic> &&
              body['message']['success'] == true);

      if (!success) {
        final msg = body['message'] is Map<String, dynamic> ? body['message'] as Map<String, dynamic> : body;
        if ((msg['already_sold'] ?? body['already_sold']) == true) {
          throw PieceSold('${msg['error'] ?? body['error']}', Map<String, dynamic>.from((msg['piece'] ?? body['piece']) as Map));
        }
        if (msg['is_packet'] == true || body['is_packet'] == true) {
          final packet = ((msg['packet'] ?? body['packet']) as Map?)?.cast<String, dynamic>() ?? {};
          throw PacketScanned('${packet['item_name'] ?? 'Packet'}',
              [for (final p in (packet['pieces'] as List? ?? [])) Map<String, dynamic>.from(p as Map)]);
        }
        final err = body['error'] ??
            (body['message'] is Map<String, dynamic>
                ? body['message']['error']
                : null) ??
            "Item with barcode '$trimmed' not found.";
        throw PosApiException(err.toString(), statusCode: response.statusCode);
      }

      return ItemModel.fromJson(body);
    } catch (e) {
      if (e is PosApiException) rethrow;
      final hit = CatalogStore.instance.lookup(trimmed); // network failed: sell from the phone's copy
      if (hit != null) return hit;
      _offlinePriceSticker(trimmed);
      throw PosApiException('Network error: $e');
    }
  }

  /// Offline: a price sticker opens the piece picker from the phone's copy (throws), else returns.
  void _offlinePriceSticker(String code) {
    final p = CatalogStore.instance.priceSticker(code);
    if (p == null) return;
    if (p.pieces.isEmpty) throw PosApiException('Nothing on price stickers at ${p.name.split(' ').last} is in stock.');
    throw PacketScanned(p.name, p.pieces);
  }

  /// The whole catalog for offline use (server: get_catalog_snapshot). Refresh daily and on demand.
  Future<void> refreshCatalog() async {
    final r = await _client.get(_buildUri('/api/method/tillpost.api.catalog.get_catalog_snapshot'),
        headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 60));
    if (r.statusCode != 200) throw PosApiException('Catalog HTTP ${r.statusCode}', statusCode: r.statusCode);
    // queued sales read after the download: a sale taken while it downloaded is counted too
    CatalogStore.instance.replace(jsonDecode(r.body) as Map<String, dynamic>,
        unsyncedPieces: OfflineQueueService.instance.unsyncedPieces, soldMemory: AppConfig.instance.soldMemory);
  }

  /// Settings from the shop (schema + values), kept on the device for offline use.
  Future<void> refreshAppConfig() async => AppConfig.instance.apply(await _stickerCall('api.app_config.get_app_config'));

  /// Change some settings; all or nothing, a refusal throws the reasons.
  Future<void> saveAppConfig(Map<String, dynamic> values, {String by = ''}) async {
    AppConfig.instance.apply(await _stickerCall('api.app_config.save_app_config', {'values': values, 'by': by}));
  }

  Future<SaleResponse> submitSale(Map<String, dynamic> payload) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.submit_sale');

    try {
      final headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (masterToken != null) 'X-Master-Token': masterToken!,
        if (_sessionToken != null) 'X-Tillpost-Session': _sessionToken!,
      };
      final bodyMap = Map<String, dynamic>.from(payload);
      if (masterToken != null && !bodyMap.containsKey('master_token')) {
        bodyMap['master_token'] = masterToken!;
      }
      if (_sessionToken != null && !bodyMap.containsKey('session_token')) {
        bodyMap['session_token'] = _sessionToken!;
      }

      // a half-dead link must not freeze the tender screen: after 45 s the sale goes to the offline queue (same id)
      final response = await _client.post(uri, headers: headers, body: jsonEncode(bodyMap)).timeout(const Duration(seconds: 45));

      final dynamic decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return SaleResponse(
          success: false,
          error: 'Unexpected server response format.',
        );
      }

      return SaleResponse.fromJson(decoded);
    } catch (e) {
      return SaleResponse(
        success: false,
        error: 'Network submission error: $e',
      );
    }
  }

  Future<Map<String, dynamic>> syncOfflineSales(List<Map<String, dynamic>> sales) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.sync_offline_sales');
    try {
      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'sales': sales}),
      ).timeout(const Duration(seconds: 90));

      final dynamic decoded = jsonDecode(response.body);
      final data = _extractData(decoded);
      if (data['success'] == true) return data;
      throw PosApiException(data['error']?.toString() ?? 'Failed to sync offline sales.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Sync network error: $e');
    }
  }

  Future<List<CustomerModel>> searchCustomers(String query) async {
    final trimmed = query.trim();
    final uri = _buildUri('/api/method/tillpost.api.pos.search_customers')
        .replace(queryParameters: {'query': trimmed});

    try {
      final response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      );

      if (response.statusCode != 200) {
        return [];
      }

      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic> data = {};
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] is Map<String, dynamic>) {
          data = decoded['message'] as Map<String, dynamic>;
        } else {
          data = decoded;
        }
      }

      final List<dynamic> list = data['customers'] as List<dynamic>? ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map((c) => CustomerModel.fromJson(c))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<CustomerModel?> createCustomer({
    String? phone,
    String? name,
    String? email,
    String? dob,
    String? details,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.create_customer');

    try {
      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
          if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
          if (dob != null && dob.trim().isNotEmpty) 'dob': dob.trim(),
          if (details != null && details.trim().isNotEmpty) 'details': details.trim(),
        }),
      );

      if (response.statusCode != 200) {
        throw PosApiException('Failed to create customer: ${response.body}');
      }

      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic> data = {};
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] is Map<String, dynamic>) {
          data = decoded['message'] as Map<String, dynamic>;
        } else {
          data = decoded;
        }
      }

      if (data['success'] == true && data['customer'] is Map<String, dynamic>) {
        return CustomerModel.fromJson(data['customer'] as Map<String, dynamic>);
      }
      throw PosApiException(data['error']?.toString() ?? 'Failed to create customer.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Network error creating customer: $e');
    }
  }

  Future<List<CashierModel>> getCashiers({bool includeInactive = false}) async {
    final query = includeInactive ? '?include_inactive=1' : '';
    final uri = _buildUri('/api/method/tillpost.api.pos.get_cashiers$query');

    try {
      final response = await _client.get(
        uri,
        headers: {'Accept': 'application/json'},
      );

      if (response.statusCode != 200) {
        return [];
      }

      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic> data = {};
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] is Map<String, dynamic>) {
          data = decoded['message'] as Map<String, dynamic>;
        } else {
          data = decoded;
        }
      }

      final List<dynamic> list = data['cashiers'] as List<dynamic>? ?? [];
      return list
          .whereType<Map<String, dynamic>>()
          .map((c) => CashierModel.fromJson(c))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<CashierModel> createCashier(
    String name, {
    String? designation,
    String? cellNumber,
    String? personalEmail,
    String? status,
    String? pin,
    Map<String, bool>? permissions,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.create_cashier');

    try {
      final payload = <String, dynamic>{
        'name': name.trim(),
        if (designation != null) 'designation': designation.trim(),
        if (cellNumber != null) 'cell_number': cellNumber.trim(),
        if (personalEmail != null) 'personal_email': personalEmail.trim(),
        if (status != null) 'status': status.trim(),
        if (pin != null && pin.isNotEmpty) 'pin': pin.trim(),
        if (permissions != null) 'permissions': permissions,
      };

      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(payload),
      );

      if (response.statusCode != 200) {
        throw PosApiException('Failed to register cashier: ${response.body}');
      }

      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic> data = {};
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] is Map<String, dynamic>) {
          data = decoded['message'] as Map<String, dynamic>;
        } else {
          data = decoded;
        }
      }

      if (data['success'] == true && data['cashier'] is Map<String, dynamic>) {
        return CashierModel.fromJson(data['cashier'] as Map<String, dynamic>);
      }
      throw PosApiException(data['error']?.toString() ?? 'Failed to register cashier.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Network error registering cashier: $e');
    }
  }

  Future<CashierModel> updateCashier(
    String cashierId, {
    String? name,
    String? designation,
    String? cellNumber,
    String? personalEmail,
    String? status,
    String? pin,
    Map<String, bool>? permissions,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.update_cashier');

    try {
      final payload = <String, dynamic>{
        'cashier_id': cashierId,
        if (name != null) 'name': name.trim(),
        if (designation != null) 'designation': designation.trim(),
        if (cellNumber != null) 'cell_number': cellNumber.trim(),
        if (personalEmail != null) 'personal_email': personalEmail.trim(),
        if (status != null) 'status': status.trim(),
        if (pin != null && pin.isNotEmpty) 'pin': pin.trim(),
        if (permissions != null) 'permissions': permissions,
      };

      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(payload),
      );

      if (response.statusCode != 200) {
        throw PosApiException('Failed to update cashier: ${response.body}');
      }

      final dynamic decoded = jsonDecode(response.body);
      Map<String, dynamic> data = {};
      if (decoded is Map<String, dynamic>) {
        if (decoded['message'] is Map<String, dynamic>) {
          data = decoded['message'] as Map<String, dynamic>;
        } else {
          data = decoded;
        }
      }

      if (data['success'] == true && data['cashier'] is Map<String, dynamic>) {
        return CashierModel.fromJson(data['cashier'] as Map<String, dynamic>);
      }
      throw PosApiException(data['error']?.toString() ?? 'Failed to update cashier.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Network error updating cashier: $e');
    }
  }

  Future<bool> setCashierPin(String cashierId, String newPin) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.set_cashier_pin');
    try {
      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({
          'cashier_id': cashierId,
          'new_pin': newPin.trim(),
        }),
      );
      final data = _extractData(jsonDecode(response.body));
      if (data['success'] == true) {
        return true;
      }
      throw PosApiException(data['error']?.toString() ?? 'Failed to update cashier PIN.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Network error updating PIN: $e');
    }
  }

  Future<bool> deleteCashier(String cashierId) async {
    final uri = _buildUri('/api/method/tillpost.api.pos.delete_cashier');

    try {
      final response = await _client.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode({'cashier_id': cashierId}),
      );

      if (response.statusCode != 200) {
        throw PosApiException('Failed to delete cashier: ${response.body}');
      }

      final dynamic decoded = jsonDecode(response.body);
      final data = _extractData(decoded);
      if (data['success'] == true) return true;
      throw PosApiException(data['error']?.toString() ?? 'Could not remove the cashier.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Network error deleting cashier: $e');
    }
  }

  // ==========================================
  // Helpers
  // ==========================================
  Map<String, dynamic> _extractData(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      // The app calls something the shop server doesn't have yet: say so instead of a vague error.
      if ('${decoded['_server_messages'] ?? ''}'.contains('Failed to get method for command')) {
        throw PosApiException(serverBuild > 0
            ? 'The shop server needs updating (server build $serverBuild, this app build $appBuild). Run install_server_update.sh.'
            : 'The shop server needs updating for this feature. Run install_server_update.sh.');
      }
      if (decoded['message'] is Map<String, dynamic>) {
        return decoded['message'] as Map<String, dynamic>;
      }
      return decoded;
    }
    return {};
  }

  // ==========================================
  // Sales Module
  // ==========================================
  Future<Map<String, dynamic>> getSalesInvoices({
    String? search,
    String? status,
    String? customer,
    String? fromDate,
    String? toDate,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (status != null && status.isNotEmpty && status != 'All') query['status'] = status;
    if (customer != null && customer.isNotEmpty) query['customer'] = customer;
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.sales.get_sales_invoices')
        .replace(queryParameters: query);

    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['invoices'] as List<dynamic>?)
              ?.map((i) => SalesInvoiceListItem.fromJson(i as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'invoices': list,
        'totals': (data['totals'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'page': (data['page'] as num?)?.toInt() ?? 1,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load sales invoices.');
  }

  /// Product families to name: current Fabric/Design/Category, supplier, a suggestion from the fabric list.
  Future<Map<String, dynamic>> getTitleReview() => _stickerCall('api.product_titles.get_title_review');

  /// rows: [{item_code, fabric, design, category?}] (a size/colour names its family). All or nothing.
  Future<Map<String, dynamic>> saveProductTitles(List<Map<String, dynamic>> rows) =>
      _stickerCall('api.product_titles.save_product_titles', {'rows': rows});

  Future<SalesInvoiceDetail> getSalesInvoiceDetail(String invoiceId) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.get_sales_invoice_detail')
        .replace(queryParameters: {'invoice_id': invoiceId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['invoice'] != null) {
      return SalesInvoiceDetail.fromJson(data, receipt: data['receipt'] as Map<String, dynamic>?);
    }
    throw PosApiException(data['error']?.toString() ?? 'Invoice not found.');
  }

  Future<bool> cancelSalesInvoice(String invoiceId) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.cancel_sales_invoice');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'invoice_id': invoiceId}),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  /// Fix a finished sale: the money really taken and/or the customer's phone. Answers the new sale's id.
  Future<String> fixSale(String invoiceId, {double? total, String? customerPhone}) async {
    final res = await _client.post(
      _buildUri('/api/method/tillpost.api.sales.fix_sale'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'invoice_id': invoiceId, if (total != null) 'total': total, if (customerPhone != null) 'customer_phone': customerPhone}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return '${data['invoice_id']}';
    throw PosApiException(data['error']?.toString() ?? 'Could not fix the sale.');
  }

  Future<Map<String, dynamic>> emergencySaleCorrection({
    required String invoiceId,
    required String correctionType,
    required String reason,
    String? operator,
    String? approver,
    String? masterToken,
    String? masterPassword,
    List<Map<String, dynamic>>? returnItems,
    String? refundMode,
    double? refundAmount,
    List<Map<String, dynamic>>? refundPayments,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.emergency_sale_correction');
    final payload = <String, dynamic>{
      'invoice_id': invoiceId,
      'correction_type': correctionType,
      'reason': reason,
    };
    if (operator != null && operator.isNotEmpty) payload['operator'] = operator;
    if (approver != null && approver.isNotEmpty) payload['approver'] = approver;
    final effectiveToken = masterToken ?? this.masterToken;
    if (effectiveToken != null && effectiveToken.isNotEmpty) payload['master_token'] = effectiveToken;
    if (masterPassword != null && masterPassword.isNotEmpty) payload['master_password'] = masterPassword;
    if (returnItems != null) payload['return_items'] = returnItems;
    if (refundMode != null && refundMode.isNotEmpty) payload['refund_mode'] = refundMode;
    if (refundAmount != null) payload['refund_amount'] = refundAmount;
    if (refundPayments != null) payload['refund_payments'] = refundPayments;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Emergency sale correction failed.');
  }

  Future<HistoricalValidationResult> parseAndValidateHistoricalSales({
    String? rawCsvText,
    String? fileContentBase64,
    String? filename,
    String? sheetUrl,
    Map<String, dynamic>? columnMapping,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.parse_and_validate_historical_sales');
    final payload = <String, dynamic>{};
    if (rawCsvText != null && rawCsvText.isNotEmpty) payload['raw_csv_text'] = rawCsvText;
    if (fileContentBase64 != null && fileContentBase64.isNotEmpty) payload['file_content'] = fileContentBase64;
    if (filename != null && filename.isNotEmpty) payload['filename'] = filename;
    if (sheetUrl != null && sheetUrl.isNotEmpty) payload['sheet_url'] = sheetUrl;
    if (columnMapping != null && columnMapping.isNotEmpty) payload['column_mapping'] = columnMapping;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    return HistoricalValidationResult.fromJson(data);
  }

  Future<Map<String, dynamic>> importHistoricalSales({
    required List<Map<String, dynamic>> rows,
    String duplicateHandling = 'skip',
    String? importNotes,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.import_historical_sales');
    final payload = <String, dynamic>{
      'rows': rows,
      'duplicate_handling': duplicateHandling,
    };
    if (importNotes != null && importNotes.isNotEmpty) payload['import_notes'] = importNotes;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to import historical sales.');
  }

  Future<Map<String, dynamic>> getHistoricalSales({
    String? fromDate,
    String? toDate,
    String? search,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;
    if (search != null && search.isNotEmpty) query['search'] = search;

    final uri = _buildUri('/api/method/tillpost.api.sales.get_historical_sales')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['records'] as List<dynamic>?)
              ?.map((r) => HistoricalSaleListItem.fromJson(r as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'records': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'page': (data['page'] as num?)?.toInt() ?? 1,
        'summary': data['summary'] as Map<String, dynamic>? ?? {},
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load historical sales.');
  }

  Future<Map<String, dynamic>> deleteHistoricalSales({
    List<String>? names,
    String? importBatch,
    bool deleteAll = false,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.sales.delete_historical_sales');
    final payload = <String, dynamic>{
      'delete_all': deleteAll,
    };
    if (names != null && names.isNotEmpty) payload['names'] = names;
    if (importBatch != null && importBatch.isNotEmpty) payload['import_batch'] = importBatch;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to delete historical sales.');
  }

  Future<SalesCalendarMonth> getSalesCalendar({
    int? year,
    int? month,
  }) async {
    final query = <String, String>{};
    if (year != null) query['year'] = year.toString();
    if (month != null) query['month'] = month.toString();

    final uri = _buildUri('/api/method/tillpost.api.sales.get_sales_calendar')
        .replace(queryParameters: query.isEmpty ? null : query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return SalesCalendarMonth.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load sales calendar.');
  }

  // ==========================================
  // Products Module
  // ==========================================
  Future<Map<String, dynamic>> getProducts({
    String? search,
    String? itemGroup,
    bool? isEnabled,
    bool? hasBarcode,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (itemGroup != null && itemGroup.isNotEmpty && itemGroup != 'All') query['item_group'] = itemGroup;
    if (isEnabled != null) query['is_enabled'] = isEnabled ? '1' : '0';
    if (hasBarcode != null) query['has_barcode'] = hasBarcode ? '1' : '0';

    final uri = _buildUri('/api/method/tillpost.api.products.get_products')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['products'] as List<dynamic>?)
              ?.map((p) => ItemModel.fromJson(p as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'products': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load products.');
  }

  Future<Map<String, dynamic>> getProductDetail(String itemCode) async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_product_detail')
        .replace(queryParameters: {'item_code': itemCode});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data['product'] as Map<String, dynamic>;
    }
    throw PosApiException(data['error']?.toString() ?? 'Product not found.');
  }

  Future<Map<String, dynamic>> createProduct({
    required String itemName,
    String? itemCode,
    String? itemGroup,
    String? barcode,
    double? sellingPrice,
    double? buyingPrice,
    String? uom,
    String? description,
    String? brand,
    double? valuationRate,
    dynamic attributes,
    double? vatRate,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.create_product');
    final Map<String, dynamic> payload = {'item_name': itemName};
    if (itemCode != null) payload['item_code'] = itemCode;
    if (itemGroup != null) payload['item_group'] = itemGroup;
    if (barcode != null) payload['barcode'] = barcode;
    if (sellingPrice != null) payload['selling_price'] = sellingPrice;
    if (buyingPrice != null) payload['buying_price'] = buyingPrice;
    if (uom != null) payload['uom'] = uom;
    if (description != null) payload['description'] = description;
    if (brand != null) payload['brand'] = brand;
    if (valuationRate != null) payload['valuation_rate'] = valuationRate;
    if (vatRate != null) payload['vat_rate'] = vatRate;
    if (attributes != null) payload['attributes'] = attributes;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create product.');
  }

  Future<bool> updateProduct({
    required String itemCode,
    String? itemName,
    String? itemGroup,
    String? barcode,
    double? sellingPrice,
    bool? isDisabled,
    String? description,
    String? brand,
    double? valuationRate,
    double? vatRate,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.update_product');
    final Map<String, dynamic> payload = {'item_code': itemCode};
    if (itemName != null) payload['item_name'] = itemName;
    if (itemGroup != null) payload['item_group'] = itemGroup;
    if (barcode != null) payload['barcode'] = barcode;
    if (sellingPrice != null) payload['selling_price'] = sellingPrice;
    if (isDisabled != null) payload['is_disabled'] = isDisabled ? 1 : 0;
    if (description != null) payload['description'] = description;
    if (brand != null) payload['brand'] = brand;
    if (valuationRate != null) payload['valuation_rate'] = valuationRate;
    if (vatRate != null) payload['vat_rate'] = vatRate;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  /// Fast listing: names already used in [itemGroup], its common selling prices, and the shop's cost share (or null).
  Future<Map<String, dynamic>> getListingHints(String itemGroup) async {
    final uri = _buildUri('/api/method/tillpost.api.listing.get_listing_hints').replace(queryParameters: {'item_group': itemGroup});
    final data = _extractData(jsonDecode((await _client.get(uri, headers: {'Accept': 'application/json'})).body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Could not load suggestions.');
  }

  /// Undergarment packet: one sticker for many pieces. [lines]: {type, size, colour, qty}, each optional but qty.
  Future<Map<String, dynamic>> createPacket({
    required String name,
    required String itemGroup,
    required double sellingPrice,
    double buyingPrice = 0,
    required List<Map<String, dynamic>> lines,
  }) async {
    final res = await _client.post(_buildUri('/api/method/tillpost.api.listing.create_packet'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({'name': name, 'item_group': itemGroup, 'selling_price': sellingPrice, 'buying_price': buyingPrice, 'lines': lines}));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Could not save the packet.');
  }

  /// Share of the selling price used as cost when the buying price is unknown (one setting for every device).
  Future<double> saveCostEstimate(double pct) async {
    final res = await _client.post(_buildUri('/api/method/tillpost.api.listing.save_cost_estimate'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode({'pct': pct}));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return (data['cost_pct'] as num).toDouble();
    throw PosApiException(data['error']?.toString() ?? 'Could not save the cost share.');
  }

  // ---- Website: what a product shows online, and the Online orders inbox (tillpost.api.website) ----
  Future<Map<String, dynamic>> _web(String method, {Map<String, dynamic>? body, Map<String, String>? query, String module = 'website'}) async {
    final uri = _buildUri('/api/method/tillpost.api.$module.$method');
    final res = await (body == null
            ? _client.get(query == null ? uri : uri.replace(queryParameters: query), headers: {'Accept': 'application/json'})
            : _client.post(uri, headers: {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode(body)))
        .timeout(const Duration(seconds: 60));
    final Map<String, dynamic> data;
    try {
      data = _extractData(jsonDecode(res.body));
    } on FormatException {
      throw PosApiException('The shop server answered ${res.statusCode}. Try again in a minute.', statusCode: res.statusCode);
    }
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'The shop server refused that.');
  }

  /// Full address of a photo path like `/files/x.jpg`.
  String fileUrl(String path) => _buildUri(path).toString();

  /// Suppliers for the phone picker, most recent first: name, label, code (the short code printed on tags).
  Future<List<Map<String, dynamic>>> getSupplierChoices() async {
    final data = await _web('get_supplier_choices', module: 'supplier_tag');
    return [for (final s in (data['suppliers'] as List? ?? [])) Map<String, dynamic>.from(s as Map)];
  }

  /// These pieces came from this supplier (a typed new name is created). Returns the supplier's short code.
  Future<String> setItemsSupplier(List<String> itemCodes, String supplier) async {
    final data = await _web('set_items_supplier', module: 'supplier_tag', body: {'item_codes': itemCodes, 'supplier': supplier});
    return '${data['code'] ?? ''}';
  }

  Future<Map<String, dynamic>> getProductWeb(String itemCode) => _web('get_product_web', query: {'item_code': itemCode});
  Future<Map<String, dynamic>> saveProductWeb(String itemCode,
          {bool? show, String? description, String? descriptionBn, String? nameBn,
          String? collection, bool? featured, bool? showPrice, int? sort, String? optionsBn}) =>
      _web('save_product_web', body: {
        'item_code': itemCode,
        'show': ?show,
        'description': ?description,
        'description_bn': ?descriptionBn,
        'name_bn': ?nameBn,
        'collection': ?collection,
        'featured': ?featured,
        'show_price': ?showPrice,
        'sort': ?sort,
        'options_bn': ?optionsBn,
      });

  /// Website collections (slug, kind, sort, visible, name_en/bn, line_en/bn, specs_en/bn, image, alt_en/bn, products).
  Future<List<Map<String, dynamic>>> getWebCollections() async =>
      [for (final c in ((await _web('get_web_collections'))['collections'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];

  // ---- Website admin in the POS (pos/docs/WEBSITE_API.md v2) ----
  Future<Map<String, dynamic>> getWebStatus() => _web('get_web_status', module: 'web_admin');
  Future<void> publishWebsiteNow() => _web('publish_now', module: 'web_admin', body: const {});
  Future<Map<String, dynamic>> getWebContent(String section, {bool refresh = false}) =>
      _web('get_web_content', module: 'web_admin', query: {'section': section, if (refresh) 'refresh': '1'});

  /// [en] and [bn] are the whole section; shared sections (shop details) send [en] only.
  Future<Map<String, dynamic>> saveWebContent(String section, Object en, Object? bn) =>
      _web('save_web_content', module: 'web_admin', body: {'section': section, 'en': en, 'bn': ?bn});

  /// A page picture from new bytes or an existing product photo; returns {ref, preview}.
  Future<Map<String, dynamic>> addWebPicture({List<int>? bytes, String? photoId}) => _web('add_web_picture', module: 'web_admin', body: {
        if (bytes != null) 'image_base64': base64Encode(bytes),
        'photo_id': ?photoId,
      });
  Future<List<Map<String, dynamic>>> getWebMessages() async =>
      [for (final m in ((await _web('get_web_messages', module: 'web_admin'))['messages'] as List? ?? const [])) Map<String, dynamic>.from(m as Map)];
  Future<List<Map<String, dynamic>>> setWebMessage(String msgId, String status) async => [
        for (final m in ((await _web('set_web_message', module: 'web_admin', body: {'msg_id': msgId, 'status': status}))['messages'] as List? ?? const []))
          Map<String, dynamic>.from(m as Map)
      ];

  /// Create or change one collection; `{'slug': …, 'delete': true}` removes an unused one. Returns the new list.
  Future<List<Map<String, dynamic>>> saveWebCollection(Map<String, dynamic> collection) async =>
      [for (final c in ((await _web('save_web_collection', body: collection))['collections'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];
  Future<Map<String, dynamic>> uploadProductPhoto(String itemCode, List<int> bytes) =>
      _web('upload_product_photo', body: {'item_code': itemCode, 'image_base64': base64Encode(bytes)});
  Future<Map<String, dynamic>> deleteProductPhoto(String itemCode, String photoId) =>
      _web('delete_product_photo', body: {'item_code': itemCode, 'photo_id': photoId});
  Future<Map<String, dynamic>> setCoverPhoto(String itemCode, String photoId) =>
      _web('set_cover_photo', body: {'item_code': itemCode, 'photo_id': photoId});

  // ---- Tillpost Studios (contract: pos/docs/STUDIOS_API.md) ----

  /// [filter]: all | no_photo | waiting_review. Products (families) with photo / shot / review counts.
  Future<List<Map<String, dynamic>>> getShootList({String filter = 'all', String search = '', int limit = 50}) async {
    final data = await _web('get_shoot_list', module: 'studio', query: {'filter': filter, 'search': search, 'limit': '$limit'});
    return [for (final p in (data['products'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
  }

  /// One full-size original (JPEG bytes as the body, not base64). Same [shotId] twice is stored once.
  Future<Map<String, dynamic>> uploadShot({
    required String shotId,
    required String itemCode,
    required List<int> jpeg,
    required String sha256,
    String kind = 'whole',
    DateTime? takenAt,
    String look = '',
    String device = '',
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.studio.upload_shot').replace(queryParameters: {
      'shot_id': shotId,
      'item_code': itemCode,
      'kind': kind,
      'sha256': sha256,
      'taken_at': ?takenAt?.toIso8601String(),
      if (look.isNotEmpty) 'look': look,
      if (device.isNotEmpty) 'device': device,
    });
    final res = await _client
        .post(uri, headers: {'Content-Type': 'image/jpeg', 'Accept': 'application/json'}, body: jpeg)
        .timeout(const Duration(minutes: 3));
    final Map<String, dynamic> data;
    try {
      data = _extractData(jsonDecode(res.body));
    } on FormatException {
      throw PosApiException('The shop server answered ${res.statusCode}.', statusCode: res.statusCode);
    }
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'The shop server refused that.', statusCode: res.statusCode);
  }

  Future<Map<String, dynamic>> getProductShots(String itemCode) => _web('get_product_shots', module: 'studio', query: {'item_code': itemCode});
  Future<List<Map<String, dynamic>>> getReviewQueue({String? itemCode}) async {
    final data = await _web('get_review_queue', module: 'studio', query: {'item_code': ?itemCode});
    return [for (final p in (data['items'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
  }

  /// [action]: approve (website picture takes its photo's place) | approve_add (extra photo) | reject | more.
  Future<Map<String, dynamic>> decideOutput(String outputId, String action, {String? look, String? prompt}) =>
      _web('decide_output', module: 'studio', body: {'output_id': outputId, 'action': action, 'look': ?look, 'prompt': ?prompt});
  Future<Map<String, dynamic>> skipShot(String shotId) => _web('skip_shot', module: 'studio', body: {'shot_id': shotId});
  Future<List<Map<String, dynamic>>> getLooks() async {
    final data = await _web('get_looks', module: 'studio');
    return [for (final l in (data['looks'] as List? ?? const [])) Map<String, dynamic>.from(l as Map)];
  }

  Future<List<Map<String, dynamic>>> saveLook(Map<String, dynamic> look) async {
    final data = await _web('save_look', module: 'studio', body: look);
    return [for (final l in (data['looks'] as List? ?? const [])) Map<String, dynamic>.from(l as Map)];
  }

  /// Picture bytes through /api/ (phones reach it via the shop PC; plain /files/ links don't pass the counter).
  /// [kind]: shot | output | photo (a product photo's id); [size]: thumb | view | full.
  Future<Uint8List> getPicture(String kind, String id, {String size = 'thumb'}) async {
    final uri = _buildUri('/api/method/tillpost.api.studio.get_picture').replace(queryParameters: {'kind': kind, 'id': id, 'size': size});
    final res = await _client.get(uri).timeout(const Duration(seconds: 60));
    final type = res.headers['content-type'] ?? '';
    if (res.statusCode != 200 || type.contains('json')) throw PosApiException('Picture not available.', statusCode: res.statusCode);
    return res.bodyBytes;
  }

  /// [status]: open (New, Confirmed, Sent), Done or Cancelled. Returns {orders, new_count}.
  Future<Map<String, dynamic>> getWebOrders({String status = 'open'}) => _web('get_web_orders', query: {'status': status});
  Future<Map<String, dynamic>> updateWebOrder(String order, String status, {String? note}) =>
      _web('update_web_order', body: {'order': order, 'status': status, 'note': ?note});
  Future<Map<String, dynamic>> cancelWebOrder(String order, String reason) =>
      _web('cancel_web_order', body: {'order': order, 'reason': reason});
  Future<Map<String, dynamic>> completeWebOrder(String order, {bool addDelivery = false}) =>
      _web('complete_web_order', body: {'order': order, 'add_delivery': addDelivery ? 1 : 0});

  /// Shop re-entry: one product (a family of colour x size pieces) with its stock. Same [entryId] again = stock added once.
  /// Returns {item_code (family), title, subtitle, pieces, labels: [{item_code, qty}], message}; throws the reason.
  Future<Map<String, dynamic>> addProduct(Map<String, dynamic> product) => _stickerCall('api.entry.add_product', product);

  Future<Map<String, dynamic>> getProductMeta() async {
    try {
      final uri = _buildUri('/api/method/tillpost.api.products.get_product_meta');
      final res = await _client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode != 200) {
        throw PosApiException('Server returned status ${res.statusCode}: ${res.body}');
      }
      final data = _extractData(jsonDecode(res.body));
      if (data['success'] == true) return data;
      throw PosApiException(data['error']?.toString() ?? 'Failed to load product metadata.');
    } catch (e) {
      if (e is PosApiException) rethrow;
      throw PosApiException('Failed to load product metadata: $e');
    }
  }

  Future<Map<String, dynamic>> getSizeProfiles() async {
    final uri = _buildUri('/api/method/tillpost.api.size_profiles.get_size_profiles');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    if (res.statusCode != 200) {
      throw PosApiException('Server returned status ${res.statusCode}: ${res.body}');
    }
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to load size profiles.');
  }

  Future<Map<String, dynamic>> getCategorySizes(String category) async {
    final uri = _buildUri('/api/method/tillpost.api.size_profiles.get_category_sizes')
        .replace(queryParameters: {'category': category});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    if (res.statusCode != 200) {
      throw PosApiException('Server returned status ${res.statusCode}: ${res.body}');
    }
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to load category sizes.');
  }

  Future<Map<String, dynamic>> saveSizeProfile({
    required String profileName,
    required List<String> sizes,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.size_profiles.save_size_profile');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'profile_name': profileName, 'sizes': sizes}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to save size profile.');
  }

  Future<Map<String, dynamic>> assignCategorySizeProfile({
    required String category,
    String? profileName,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.size_profiles.assign_category_size_profile');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'category': category, 'profile_name': profileName}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to assign category size profile.');
  }

  Future<Map<String, dynamic>> addSizeToCategoryProfile({
    required String category,
    required String sizeValue,
    String? abbr,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.size_profiles.add_size_to_category_profile');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'category': category,
        'size_value': sizeValue,
        if (abbr != null && abbr.isNotEmpty) 'abbr': abbr,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to add size to category profile.');
  }

  Future<Map<String, dynamic>> createBrand(String brandName) async {
    final uri = _buildUri('/api/method/tillpost.api.products.create_brand');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'brand_name': brandName}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create brand.');
  }

  Future<Map<String, dynamic>> createAttributeValue({
    required String attribute,
    required String value,
    String? abbr,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.create_attribute_value');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'attribute': attribute,
        'value': value,
        if (abbr != null && abbr.isNotEmpty) 'abbr': abbr,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create attribute value.');
  }

  Future<Map<String, dynamic>> previewTemplateVariants({
    required String templateName,
    String? itemGroup,
    String? brand,
    required Map<String, List<String>> attributes,
    double? buyingPrice,
    double? sellingPrice,
    String? codePrefix,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.preview_template_variants');
    final Map<String, dynamic> payload = {
      'template_name': templateName,
      'attributes': attributes,
    };
    if (itemGroup != null) payload['item_group'] = itemGroup;
    if (brand != null) payload['brand'] = brand;
    if (buyingPrice != null) payload['buying_price'] = buyingPrice;
    if (sellingPrice != null) payload['selling_price'] = sellingPrice;
    if (codePrefix != null) payload['code_prefix'] = codePrefix;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to preview variants.');
  }

  Future<Map<String, dynamic>> createProductTemplateWithVariants({
    required String templateName,
    String? templateCode,
    String? itemGroup,
    String? brand,
    String? description,
    List<String>? attributes,
    required List<Map<String, dynamic>> variants,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.create_product_template_with_variants');
    final Map<String, dynamic> payload = {
      'template_name': templateName,
      'variants': variants,
    };
    if (templateCode != null) payload['template_code'] = templateCode;
    if (itemGroup != null) payload['item_group'] = itemGroup;
    if (brand != null) payload['brand'] = brand;
    if (description != null) payload['description'] = description;
    if (attributes != null) payload['attributes'] = attributes;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create template with variants.');
  }

  Future<Map<String, dynamic>> getProductTemplates({
    String? search,
    int page = 1,
    int pageLength = 20,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_product_templates').replace(
      queryParameters: {
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page.toString(),
        'page_length': pageLength.toString(),
      },
    );
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to load product templates.');
  }

  Future<Map<String, dynamic>> deleteProduct(
    String itemCode, {
    bool permanent = false,
    bool forceDeactivate = false,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.delete_product');
    final effectiveToken = masterToken ?? this.masterToken;
    final payload = <String, dynamic>{
      'item_code': itemCode,
      'permanent': permanent,
      'force_deactivate': forceDeactivate,
    };
    if (effectiveToken != null) payload['master_token'] = effectiveToken;
    if (masterPassword != null) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    if (data['requires_master_control'] == true) {
      throw PosApiException(data['error']?.toString() ?? 'Master Control authorization required.', statusCode: 403);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to delete/deactivate product.');
  }

  Future<Map<String, dynamic>> bulkUpdateProducts({
    required List<String> itemCodes,
    String? itemGroup,
    bool? isDisabled,
    double? sellingPrice,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.bulk_update_products');
    final Map<String, dynamic> payload = {'item_codes': itemCodes};
    if (itemGroup != null && itemGroup.isNotEmpty) payload['item_group'] = itemGroup;
    if (isDisabled != null) payload['is_disabled'] = isDisabled ? 1 : 0;
    if (sellingPrice != null) payload['selling_price'] = sellingPrice;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to bulk update products.');
  }

  Future<Map<String, dynamic>> bulkDeleteProducts({
    required List<String> itemCodes,
    bool permanent = false,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.bulk_delete_products');
    final effectiveToken = masterToken ?? this.masterToken;
    final payload = <String, dynamic>{
      'item_codes': itemCodes,
      'permanent': permanent,
    };
    if (effectiveToken != null) payload['master_token'] = effectiveToken;
    if (masterPassword != null) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    if (data['requires_master_control'] == true) {
      throw PosApiException(data['error']?.toString() ?? 'Master Control authorization required.', statusCode: 403);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to bulk delete products.');
  }

  Future<Map<String, dynamic>> auditProductsForDeletion(List<String> itemCodes) async {
    final uri = _buildUri('/api/method/tillpost.api.products.audit_products_for_deletion');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'item_codes': itemCodes}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to audit products for deletion.');
  }

  Future<bool> restoreProduct(String itemCode) async {
    final uri = _buildUri('/api/method/tillpost.api.products.restore_product');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'item_code': itemCode}),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  /// Rename a product / change its category for the template and all its sizes & colours at once.
  /// With no name or group it returns the family: {item_code, item_name, item_group, items}.
  Future<List<String>> getItemGroups() async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_item_groups');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['item_groups'] is List) {
      return (data['item_groups'] as List).map((e) => e.toString()).toList();
    }
    return ['Saree'];
  }

  Future<List<CategoryModel>> getCategoriesDetail() async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_item_groups');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['categories'] is List) {
      return (data['categories'] as List)
          .map((e) => CategoryModel.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    return [const CategoryModel(name: 'Saree', label: 'Saree', parent: 'All Item Groups')];
  }

  Future<CategoryModel> createItemGroup(String name, {String parent = 'All Item Groups', bool isGroup = false}) async {
    final uri = _buildUri('/api/method/tillpost.api.products.create_item_group');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'item_group_name': name, 'parent_item_group': parent, 'is_group': isGroup ? 1 : 0}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['category'] is Map<String, dynamic>) {
      return CategoryModel.fromJson(data['category'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to create category.');
  }

  Future<Map<String, dynamic>> renameItemGroup(String oldName, String newName) async {
    final uri = _buildUri('/api/method/tillpost.api.products.rename_item_group');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'old_name': oldName, 'new_name': newName}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to rename category.');
  }

  Future<Map<String, dynamic>> moveItemGroup(String itemGroup, String newParent) async {
    final uri = _buildUri('/api/method/tillpost.api.products.move_item_group');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'item_group': itemGroup, 'new_parent': newParent}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to move category.');
  }

  Future<Map<String, dynamic>> deleteItemGroups(
    List<String> names, {
    String? reassignTo,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.delete_item_groups');
    final effectiveToken = masterToken ?? this.masterToken;
    final payload = <String, dynamic>{
      'item_groups': names,
    };
    if (reassignTo != null && reassignTo.isNotEmpty) payload['reassign_to'] = reassignTo;
    if (effectiveToken != null) payload['master_token'] = effectiveToken;
    if (masterPassword != null) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    if (data['requires_master_control'] == true) {
      throw PosApiException(data['error']?.toString() ?? 'Master Control authorization required to delete categories.', statusCode: 403);
    }
    throw PosApiException(data['error']?.toString() ?? (data['errors'] is List ? (data['errors'] as List).join('; ') : 'Failed to delete categories.'));
  }

  Future<bool> assignBarcode(String itemCode, String barcode) async {
    final uri = _buildUri('/api/method/tillpost.api.products.assign_barcode');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'item_code': itemCode, 'barcode': barcode}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return true;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to assign barcode.');
  }

  Future<Map<String, dynamic>> generateMissingBarcodes({
    List<String>? itemCodes,
    String? itemGroup,
    bool allMissing = false,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.generate_missing_barcodes');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        if (itemCodes != null && itemCodes.isNotEmpty) 'item_codes': itemCodes,
        if (itemGroup != null && itemGroup.isNotEmpty) 'item_group': itemGroup,
        'all_missing': allMissing,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to generate missing barcodes.');
  }

  Future<Map<String, dynamic>> getBarcodeLabelsPdf({
    required List<Map<String, dynamic>> labels,
    String format = 'thermal_50x30',
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_barcode_labels_pdf');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'labels': labels,
        'format': format,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to generate barcode labels PDF.');
  }

  /// Ready printer bytes (base64) for the 58 mm thermal printer: method is receipt_bytes, label_bytes or test_bytes.
  Future<String> thermalBytes(String method, [Map<String, dynamic> body = const {}]) async {
    final uri = _buildUri('/api/method/tillpost.thermal.$method');
    final res = await _client
        .post(uri, headers: {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode(body))
        .timeout(const Duration(seconds: 60));
    if (res.statusCode != 200) throw PosApiException('Printer page failed (HTTP ${res.statusCode}).', statusCode: res.statusCode);
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data['data'] as String;
    throw PosApiException(data['error']?.toString() ?? 'Could not make the printer page.');
  }

  // ==========================================
  // Stock Module
  // ==========================================
  Future<Map<String, dynamic>> getStockBalance({
    String? search,
    String? warehouse,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (warehouse != null && warehouse.isNotEmpty && warehouse != 'All') query['warehouse'] = warehouse;

    final uri = _buildUri('/api/method/tillpost.api.stock.get_stock_balance')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['balances'] as List<dynamic>?)
              ?.map((b) => StockBalanceItem.fromJson(b as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'balances': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load stock balance.');
  }

  Future<Map<String, dynamic>> getStockLedger({
    String? itemCode,
    String? warehouse,
    String? fromDate,
    String? toDate,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (itemCode != null && itemCode.isNotEmpty) query['item_code'] = itemCode;
    if (warehouse != null && warehouse.isNotEmpty && warehouse != 'All') query['warehouse'] = warehouse;
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.stock.get_stock_ledger')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['entries'] as List<dynamic>?)
              ?.map((e) => StockLedgerItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'entries': list,
        'ledger': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load stock ledger.');
  }

  Future<Map<String, dynamic>> createStockEntry({
    required String purpose,
    required List<Map<String, dynamic>> items,
    String? warehouse,
    String? remarks,
    bool submit = true,
    String? clientTxId,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.stock.create_stock_entry');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'purpose': purpose,
        'items': items,
        if (warehouse != null && warehouse.isNotEmpty && warehouse != 'All') 'warehouse': warehouse,
        if (remarks != null && remarks.isNotEmpty) 'remarks': remarks,
        'submit': submit ? 1 : 0,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create Stock Entry.');
  }

  Future<List<String>> getWarehouses() async {
    final uri = _buildUri('/api/method/tillpost.api.stock.get_warehouses');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['warehouses'] is List) {
      return (data['warehouses'] as List).map((e) => e.toString()).toList();
    }
    return ['Stores - DS'];
  }

  // ==========================================
  // Purchases Module
  // ==========================================
  Future<Map<String, dynamic>> getPurchaseInvoices({
    String? search,
    String? supplier,
    String? status,
    String? fromDate,
    String? toDate,
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (supplier != null && supplier.isNotEmpty) query['supplier'] = supplier;
    if (status != null && status.isNotEmpty && status != 'All') query['status'] = status;
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.purchases.get_purchase_invoices')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['invoices'] as List<dynamic>?)
              ?.map((i) => PurchaseInvoiceListItem.fromJson(i as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'invoices': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load purchase invoices.');
  }

  Future<PurchaseInvoiceDetail> getPurchaseInvoiceDetail(String invoiceId) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.get_purchase_invoice_detail')
        .replace(queryParameters: {'invoice_id': invoiceId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['invoice'] != null) {
      return PurchaseInvoiceDetail.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Purchase invoice not found.');
  }

  Future<Map<String, dynamic>> createPurchaseInvoice({
    required String supplier,
    required List<Map<String, dynamic>> items,
    String? billNo,
    String? postingDate,
    bool submit = true,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.create_purchase_invoice');
    final Map<String, dynamic> payload = {
      'supplier': supplier,
      'items': items,
      'submit': submit ? 1 : 0,
    };
    if (billNo != null) payload['bill_no'] = billNo;
    if (postingDate != null) payload['posting_date'] = postingDate;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create purchase invoice.');
  }

  /// Supervisor-approved void or amend of a submitted purchase memo. Returns the backend reply as-is
  /// (check `success`, `locked`, `requires_master_control`) so the dialog can offer the override.
  Future<Map<String, dynamic>> correctPurchaseInvoice({
    required String invoiceId,
    required String action, // 'void' | 'amend'
    required String reason,
    List<Map<String, dynamic>>? items,
    bool overrideStockLock = false,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.correct_purchase_invoice');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'invoice_id': invoiceId,
        'action': action,
        'reason': reason,
        'items': ?items,
        'master_token': ?masterToken,
        if (overrideStockLock) 'override_stock_lock': 1,
      }),
    );
    return _extractData(jsonDecode(res.body));
  }

  Future<List<String>> getPurchaseSources() async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.get_purchase_sources');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['sources'] is List) {
      return (data['sources'] as List).map((s) => s.toString()).toList();
    }
    return [];
  }

  Future<List<PendingProduct>> getPendingProducts() async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.get_pending_products');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['pending_products'] is List) {
      return (data['pending_products'] as List)
          .map((p) => PendingProduct.fromJson(p as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> createPurchaseIntake({
    required String supplier,
    String? billNo,
    String? postingDate,
    required List<Map<String, dynamic>> items,
    List<Map<String, dynamic>>? expenses,
    String paymentStatus = 'Paid',
    double amountPaid = 0.0,
    String modeOfPayment = 'Cash',
    String? remarks,
    String? paidFrom,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.create_purchase_intake');
    final Map<String, dynamic> payload = {
      'supplier': supplier,
      'items': items,
      'payment_status': paymentStatus,
      'amount_paid': amountPaid,
      'mode_of_payment': modeOfPayment,
    };
    if (billNo != null && billNo.isNotEmpty) payload['bill_no'] = billNo;
    if (postingDate != null && postingDate.isNotEmpty) payload['posting_date'] = postingDate;
    if (expenses != null && expenses.isNotEmpty) payload['expenses'] = expenses;
    if (remarks != null && remarks.isNotEmpty) payload['remarks'] = remarks;
    if (paidFrom != null) payload['paid_from'] = paidFrom;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record purchase intake.');
  }

  Future<Map<String, dynamic>> allocatePendingProduct({
    required String pendingItemCode,
    required List<Map<String, dynamic>> allocations,
    String? templateName,
    String? itemGroup,
    double? convertQty, // convert: use this many of the product (e.g. 1 saree) for all the new pieces
    String? reason,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.allocate_pending_product');
    final Map<String, dynamic> payload = {
      'pending_item_code': pendingItemCode,
      'allocations': allocations,
      'item_group': ?itemGroup,
      if (convertQty != null) ...{'convert': 1, 'source_qty': convertQty, 'reason': ?reason},
    };
    if (templateName != null && templateName.isNotEmpty) payload['template_name'] = templateName;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to allocate pending product.');
  }

  Future<List<EligiblePurchaseReturnItem>> getEligiblePurchaseReturnItems(String invoiceId) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.get_eligible_purchase_return_items')
        .replace(queryParameters: {'invoice_id': invoiceId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['items'] is List) {
      return (data['items'] as List)
          .map((i) => EligiblePurchaseReturnItem.fromJson(i as Map<String, dynamic>))
          .toList();
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to get returnable items.');
  }

  /// The real sticker (PNG) for the preview: drawn by the shop server exactly like the printed one.
  Future<Uint8List> thermalPreview(String itemCode, String size) async {
    final res = await _client.post(_buildUri('/api/method/tillpost.thermal.label_preview'),
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({'item_code': itemCode, 'size': size})).timeout(const Duration(seconds: 30));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return base64Decode(data['data'] as String);
    throw PosApiException(data['error']?.toString() ?? 'Could not draw the sticker.');
  }

  /// Every product family with its short sticker name (saved, or `guess` to check), unchecked first.
  Future<List<Map<String, dynamic>>> getStickerNames() async {
    final res = await _client.get(_buildUri('/api/method/tillpost.api.pieces.get_sticker_names'), headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return [for (final r in data['names'] as List) Map<String, dynamic>.from(r as Map)];
    throw PosApiException(data['error']?.toString() ?? 'Could not load sticker names.');
  }

  Future<int> saveStickerNames(List<Map<String, String>> names) async {
    final res = await _client.post(_buildUri('/api/method/tillpost.api.pieces.save_sticker_names'),
        headers: {'Content-Type': 'application/json'}, body: jsonEncode({'names': names}));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return (data['saved'] as num?)?.toInt() ?? 0;
    throw PosApiException(data['error']?.toString() ?? 'Could not save sticker names.');
  }

  // ------------------------------------------------------------------ sales to check (v2 offline)

  /// Sales the server could not match to their sticker (two phones sold one piece offline, ...). {checks, open_count}
  Future<Map<String, dynamic>> saleChecks({String status = 'Open'}) => _stickerCall('api.pieces.get_sale_checks', {'status': status});

  /// What was done is required (the server refuses an empty answer).
  Future<void> resolveSaleCheck(String name, String resolution, {String by = ''}) =>
      _stickerCall('api.pieces.resolve_sale_check', {'name': name, 'resolution': resolution, 'by': by});

  // ------------------------------------------------------------------ fix a product (one editor for everything)

  Future<EditorData> productEditor(String itemCode) async =>
      EditorData.fromJson(await _stickerCall('api.product_editor.get_product_editor', {'item_code': itemCode}));

  /// Only what is sent changes; all or nothing. A refused fix throws the reason (two pieces the same, wrong size...).
  Future<FixResult> saveProductEditor(String itemCode, {Map<String, dynamic> family = const {}, List<Map<String, dynamic>> variants = const []}) async =>
      FixResult.fromJson(await _stickerCall('api.product_editor.save_product_editor', {'item_code': itemCode, 'family': family, 'variants': variants}));

  // ------------------------------------------------------------------ sticker studio (MP-58T)

  Future<Map<String, dynamic>> _stickerCall(String method, [Map<String, dynamic> body = const {}, Duration timeout = const Duration(seconds: 60)]) async {
    final http.Response res;
    try {
      res = await _client
          .post(_buildUri('/api/method/tillpost.$method'), headers: {'Content-Type': 'application/json', 'Accept': 'application/json'}, body: jsonEncode(body))
          .timeout(timeout);
    } on TimeoutException {
      throw PosApiException('The shop server did not answer in time. Try again.');
    }
    final Map<String, dynamic> data;
    try {
      data = _extractData(jsonDecode(res.body));
    } on FormatException {
      throw PosApiException('The shop server answered with something unexpected (HTTP ${res.statusCode}). Update the app or the shop server?');
    }
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'The shop server refused the request.');
  }

  /// Products for the sticker list (supplier/memo/SL, stock, stickers made). filter: all | no_barcode | needs | recent.
  Future<({List<StickerProduct> products, int total})> stickerCandidates(
      {String search = '', String itemGroup = '', String filter = 'all', String memo = '', int page = 1, int pageLength = 50}) async {
    final d = await _stickerCall('api.pieces.get_sticker_candidates',
        {'search': search, 'item_group': itemGroup, 'filter': filter, 'memo': memo, 'page': page, 'page_length': pageLength});
    return (
      products: [for (final p in (d['products'] as List)) StickerProduct.fromJson((p as Map).cast<String, dynamic>())],
      total: (d['total_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// One product with everything known about it: memo, supplier, stickers by state, sold so far.
  Future<StickerProduct> productTrace(String itemCode) async =>
      StickerProduct.fromJson(((await _stickerCall('api.pieces.get_product_trace', {'item_code': itemCode}))['trace'] as Map).cast<String, dynamic>());

  /// Make a tracked print job: the server creates the pieces as "Not printed" and returns the printer bytes per product.
  /// [box]: the product's own barcode, no piece numbers: one sticker on a box, scanned once per piece sold.
  Future<StickerBatch> stickerJob(List<Map<String, dynamic>> labels, String size, {bool box = false}) async => StickerBatch.fromJson(
      await _stickerCall('thermal.label_bytes', {'labels': labels, 'size': size, 'track': 1, if (box) 'box': 1}, const Duration(seconds: 180)));

  /// Shelf check: the stickers scanned so far (piece numbers, plus old product stickers per product) against stock.
  /// Returns the products with more stock than stickers seen, in the categories that were scanned.
  Future<({int checked, int skippedBig, List<StickerGap> rows})> stickerCheck(List<String> pieces, Map<String, int> products) async {
    final r = await _stickerCall('api.pieces.sticker_check', {'pieces': pieces, 'products': products});
    return (
      checked: (r['checked'] as num?)?.toInt() ?? 0,
      skippedBig: (r['skipped_big'] as num?)?.toInt() ?? 0,
      rows: [for (final x in (r['rows'] as List? ?? const [])) StickerGap.fromJson((x as Map).cast<String, dynamic>())],
    );
  }

  /// Phone: print stickers on the counter's printer (the counter this phone reaches the shop through).
  /// [pieceNos]: reprint those exact stickers (same numbers) instead of making new ones.
  Future<Map<String, dynamic>> printOnCounter(List<Map<String, dynamic>> labels, {bool box = false, String? size, List<String>? pieceNos, int? price, int? qty}) async {
    if (!baseUrl.endsWith('/backend')) {
      throw PosApiException('Printing needs the phone on the same Wi-Fi as the laptop or shop PC.');
    }
    final res = await _client
        .post(Uri.parse('${baseUrl.substring(0, baseUrl.length - '/backend'.length)}/print'),
            headers: {...requestHeaders, 'Content-Type': 'application/json'},
            body: jsonEncode({'labels': labels, 'box': box, 'size': ?size, 'piece_nos': ?pieceNos, 'price': ?price, 'qty': ?qty}))
        .timeout(const Duration(minutes: 3));
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'The counter could not print.');
  }

  /// Price stickers (one ৳<price> sticker for all of a price, no piece numbers): the printer bytes, untracked.
  Future<StickerBatch> priceStickerJob(int price, int qty, String size) async => StickerBatch.fromJson(
      await _stickerCall('api.price_stickers.price_sticker_bytes', {'price': price, 'qty': qty, 'size': size}, const Duration(seconds: 60)));

  /// Prices used by price-sticker products: [{price, code, products, in_stock}].
  Future<List<Map<String, dynamic>>> priceStickerPrices() async =>
      [for (final p in ((await _stickerCall('api.price_stickers.get_price_sticker_prices'))['prices'] as List)) (p as Map).cast<String, dynamic>()];

  /// Switch a product's family to price stickers (or back to one sticker per piece).
  Future<void> setPriceSticker(String itemCode, bool on) => _stickerCall('api.price_stickers.set_price_sticker', {'item_code': itemCode, 'on': on});

  /// The printer took these stickers (pieces become "In stock"). pieceNos omitted = the whole job.
  Future<void> confirmPrint(String job, [List<String>? pieceNos]) =>
      _stickerCall('api.pieces.confirm_print', {'job': job, if (pieceNos != null) 'piece_nos': pieceNos});

  /// Stickers of a job that never printed (same piece numbers), or chosen pieces (a damaged sticker).
  Future<StickerBatch> reprintJob({String? job, List<String>? pieceNos, String? size}) async => StickerBatch.fromJson(
      await _stickerCall('thermal.reprint_bytes', {if (job != null) 'job': job, if (pieceNos != null) 'piece_nos': pieceNos, if (size != null) 'size': size}, const Duration(seconds: 180)));

  Future<List<UnprintedJob>> unprintedJobs() async =>
      [for (final j in ((await _stickerCall('api.pieces.unprinted_jobs'))['jobs'] as List)) UnprintedJob.fromJson((j as Map).cast<String, dynamic>())];

  Future<int> discardJob(String job) async => ((await _stickerCall('api.pieces.discard_job', {'job': job}))['discarded'] as num?)?.toInt() ?? 0;

  /// Recent jobs and older untracked batches: {jobs: [...], batches: [{first, last, created, total, sold}]}.
  Future<Map<String, dynamic>> printHistory() => _stickerCall('api.pieces.print_history');

  /// A batch made before jobs were tracked: [printed] stickers came out, the rest are flagged "Not printed".
  Future<({String? job, int flagged})> recoverBatch(String first, String last, int printed) async {
    final d = await _stickerCall('api.pieces.recover_batch', {'first': first, 'last': last, 'printed': printed});
    return (job: d['job'] as String?, flagged: (d['flagged'] as num?)?.toInt() ?? 0);
  }

  /// The shop's saved sticker sizes (same on every computer).
  Future<List<StickerSize>> stickerSizes() async => [
        for (final s in ((await _stickerCall('thermal.get_sticker_sizes'))['sizes'] as List))
          if (StickerSize.tryParse('${(s as Map)['size']}', (s['gap'] as num?)?.toInt() ?? 2) case final z?) z
      ];

  Future<List<StickerSize>> saveStickerSizes(List<StickerSize> sizes) async {
    final d = await _stickerCall('thermal.save_sticker_sizes', {
      'sizes': [for (final z in sizes) {'size': z.key, 'gap': z.gap}]
    });
    return [for (final s in (d['sizes'] as List)) ?StickerSize.tryParse('${(s as Map)['size']}', (s['gap'] as num?)?.toInt() ?? 2)];
  }

  /// A scanned sticker: the piece (or, for an older product sticker, the product) with its memo line and sale.
  Future<Map<String, dynamic>> scanPiece(String code) async {
    final uri = _buildUri('/api/method/tillpost.api.pieces.scan_piece').replace(queryParameters: {'code': code.trim()});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 20));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return Map<String, dynamic>.from(data['piece'] as Map);
    throw PosApiException(data['error']?.toString() ?? 'Sticker not found.');
  }

  Future<Map<String, dynamic>> createPurchaseReturn({
    required String invoiceId,
    required List<Map<String, dynamic>> items,
    String? remarks,
    List<String>? pieces,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.create_purchase_return');
    final Map<String, dynamic> payload = {
      'invoice_id': invoiceId,
      'items': items,
      if (pieces != null && pieces.isNotEmpty) 'pieces': pieces,
    };
    if (remarks != null && remarks.isNotEmpty) payload['remarks'] = remarks;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to process purchase return.');
  }

  Future<Map<String, dynamic>> createPurchaseExchange({
    required String returnInvoiceId,
    required List<Map<String, dynamic>> returnedItems,
    required List<Map<String, dynamic>> replacementItems,
    String settlementMode = 'Cash',
    String? remarks,
    List<String>? pieces,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.purchases.create_purchase_exchange');
    final Map<String, dynamic> payload = {
      'return_invoice_id': returnInvoiceId,
      'returned_items': returnedItems,
      'replacement_items': replacementItems,
      'settlement_mode': settlementMode,
      if (pieces != null && pieces.isNotEmpty) 'pieces': pieces,
    };
    if (remarks != null && remarks.isNotEmpty) payload['remarks'] = remarks;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to process purchase exchange.');
  }

  // ==========================================
  // Parties: Customers & Suppliers
  // ==========================================
  Future<Map<String, dynamic>> getCustomersList({
    String? search,
    String status = 'active',
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'status': status,
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;

    final uri = _buildUri('/api/method/tillpost.api.parties.get_customers')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return {
        'customers': data['customers'] ?? [],
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'active_count': (data['active_count'] as num?)?.toInt() ?? 0,
        'archived_count': (data['archived_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load customers.');
  }

  Future<Map<String, dynamic>> getCustomerProfile(String customerId) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.get_customer_detail')
        .replace(queryParameters: {'customer_id': customerId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['customer'] != null) {
      return data['customer'] as Map<String, dynamic>;
    }
    throw PosApiException(data['error']?.toString() ?? 'Customer not found.');
  }

  Future<bool> updateCustomerProfile({
    required String customerId,
    String? name,
    String? mobileNo,
    String? emailId,
    bool? isDisabled,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.update_customer');
    final Map<String, dynamic> payload = {'customer_id': customerId};
    if (name != null) payload['customer_name'] = name;
    if (mobileNo != null) payload['mobile_no'] = mobileNo;
    if (emailId != null) payload['email_id'] = emailId;
    if (isDisabled != null) payload['is_disabled'] = isDisabled ? 1 : 0;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> deleteCustomer({
    required String customerId,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.delete_customer');
    final effectiveToken = masterToken ?? this.masterToken;
    final Map<String, dynamic> payload = {'customer_id': customerId};
    if (effectiveToken != null) payload['master_token'] = effectiveToken;
    if (masterPassword != null) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    if (data['require_elevation'] == true) {
      throw PosApiException(data['error']?.toString() ?? 'Master elevation required.', statusCode: 403);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to delete customer.');
  }

  Future<Map<String, dynamic>> getCustomersDirectory({
    String? search,
    String status = 'active',
    String? classification,
    String sortBy = 'recent',
    int page = 1,
    int pageLength = 15,
  }) async {
    final query = <String, String>{
      'status': status,
      'sort_by': sortBy,
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (classification != null && classification.isNotEmpty && classification != 'All') {
      query['classification'] = classification;
    }

    final uri = _buildUri('/api/method/tillpost.api.customers.get_customers_directory')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return {
        'customers': data['customers'] ?? [],
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'active_count': (data['active_count'] as num?)?.toInt() ?? 0,
        'archived_count': (data['archived_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load customers directory.');
  }

  Future<CustomerProfile> getCustomerDetailedProfile(String customerId) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.get_customer_profile')
        .replace(queryParameters: {'customer_id': customerId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['customer'] != null) {
      return CustomerProfile.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Customer profile not found.');
  }

  Future<CustomerModel> createCustomerDetailed({
    required String name,
    String? phone,
    String? email,
    String? address,
    String? dob,
    String? notes,
    Map<String, dynamic>? preferences,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.create_customer');
    final payload = <String, dynamic>{
      'name': name.trim(),
      if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
      if (email != null && email.trim().isNotEmpty) 'email': email.trim(),
      if (address != null && address.trim().isNotEmpty) 'address': address.trim(),
      if (dob != null && dob.trim().isNotEmpty) 'dob': dob.trim(),
      if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      if (preferences != null) 'preferences': preferences,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['customer'] is Map<String, dynamic>) {
      return CustomerModel.fromJson(data['customer'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to create customer.');
  }

  Future<CustomerModel> updateCustomerDetailed({
    required String customerId,
    String? name,
    String? phone,
    String? email,
    String? address,
    String? dob,
    String? notes,
    Map<String, dynamic>? preferences,
    bool? isDisabled,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.update_customer');
    final payload = <String, dynamic>{
      'customer_id': customerId,
      if (name != null) 'customer_name': name.trim(),
      if (phone != null) 'phone': phone.trim(),
      if (email != null) 'email': email.trim(),
      if (address != null) 'address': address.trim(),
      if (dob != null) 'dob': dob.trim(),
      if (notes != null) 'notes': notes.trim(),
      if (preferences != null) 'preferences': preferences,
      if (isDisabled != null) 'is_disabled': isDisabled ? 1 : 0,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['customer'] is Map<String, dynamic>) {
      return CustomerModel.fromJson(data['customer'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to update customer.');
  }

  Future<Map<String, dynamic>> getCustomerLoyaltySummary({
    required String customerId,
    double invoiceAmount = 0.0,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.get_customer_loyalty_summary')
        .replace(queryParameters: {
      'customer_id': customerId,
      'invoice_amount': invoiceAmount.toString(),
    });
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to get loyalty summary.');
  }

  Future<Map<String, dynamic>> validateLoyaltyRedemption({
    required String customerId,
    required int pointsToRedeem,
    required double invoiceAmount,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.validate_loyalty_redemption');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'customer_id': customerId,
        'points_to_redeem': pointsToRedeem,
        'invoice_amount': invoiceAmount,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    return data;
  }

  Future<Map<String, dynamic>> adjustLoyaltyPoints({
    required String customerId,
    required int points,
    required String reason,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.adjust_loyalty_points_manually');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'customer_id': customerId,
        'points': points,
        'reason': reason,
        if (masterPassword != null) 'master_password': masterPassword,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to adjust loyalty points.');
  }

  Future<CustomerSettings> getCustomerSettings() async {
    final uri = _buildUri('/api/method/tillpost.api.customers.get_customer_settings');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['settings'] is Map<String, dynamic>) {
      return CustomerSettings.fromJson(data['settings'] as Map<String, dynamic>);
    }
    return const CustomerSettings();
  }

  Future<bool> saveCustomerSettings(CustomerSettings settings) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.save_customer_settings');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(settings.toJson()),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> createSalesReturn({
    required String invoiceId,
    List<Map<String, dynamic>>? items,
    String? remarks,
    List<String>? pieces,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.customers.create_sales_return');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'invoice_id': invoiceId,
        if (items != null) 'items': items,
        if (remarks != null) 'remarks': remarks,
        if (pieces != null) 'pieces': pieces,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create sales return.');
  }

  Future<bool> restoreCustomer(String customerId) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.restore_customer');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'customer_id': customerId}),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> getSuppliers({
    String? search,
    String? supplierGroup,
    String status = 'active',
    int page = 1,
    int pageLength = 20,
  }) async {
    final query = <String, String>{
      'status': status,
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (supplierGroup != null && supplierGroup.isNotEmpty && supplierGroup != 'All') {
      query['supplier_group'] = supplierGroup;
    }

    final uri = _buildUri('/api/method/tillpost.api.parties.get_suppliers')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['suppliers'] as List<dynamic>?)
              ?.map((s) => SupplierModel.fromJson(s as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'suppliers': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'active_count': (data['active_count'] as num?)?.toInt() ?? 0,
        'archived_count': (data['archived_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load suppliers.');
  }

  Future<Map<String, dynamic>> getSupplierDetail(String supplierId) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.get_supplier_detail')
        .replace(queryParameters: {'supplier_id': supplierId});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['supplier'] != null) {
      return data['supplier'] as Map<String, dynamic>;
    }
    throw PosApiException(data['error']?.toString() ?? 'Supplier not found.');
  }

  Future<Map<String, dynamic>> createSupplier({
    required String supplierName,
    String? businessName,
    String? supplierGroup,
    String? supplierType,
    String? country,
    String? contactPerson,
    String? mobileNo,
    String? phone,
    String? whatsappNo,
    String? emailId,
    String? address,
    String? area,
    String? city,
    String? district,
    String? postalCode,
    String? paymentTerms,
    String? notes,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.create_supplier');
    final Map<String, dynamic> payload = {'supplier_name': supplierName};
    if (businessName != null && businessName.isNotEmpty) payload['business_name'] = businessName;
    if (supplierGroup != null) payload['supplier_group'] = supplierGroup;
    if (supplierType != null) payload['supplier_type'] = supplierType;
    if (country != null) payload['country'] = country;
    if (contactPerson != null) payload['contact_person'] = contactPerson;
    if (mobileNo != null) payload['mobile_no'] = mobileNo;
    if (phone != null) payload['phone'] = phone;
    if (whatsappNo != null) payload['whatsapp_no'] = whatsappNo;
    if (emailId != null) payload['email_id'] = emailId;
    if (address != null) payload['address'] = address;
    if (area != null) payload['area'] = area;
    if (city != null) payload['city'] = city;
    if (district != null) payload['district'] = district;
    if (postalCode != null) payload['postal_code'] = postalCode;
    if (paymentTerms != null) payload['payment_terms'] = paymentTerms;
    if (notes != null) payload['notes'] = notes;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create supplier.');
  }

  Future<bool> updateSupplier({
    required String supplierId,
    String? supplierName,
    String? businessName,
    String? supplierGroup,
    String? supplierType,
    String? country,
    String? contactPerson,
    String? mobileNo,
    String? phone,
    String? whatsappNo,
    String? emailId,
    String? address,
    String? area,
    String? city,
    String? district,
    String? postalCode,
    String? paymentTerms,
    String? notes,
    bool? isDisabled,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.update_supplier');
    final Map<String, dynamic> payload = {'supplier_id': supplierId};
    if (supplierName != null) payload['supplier_name'] = supplierName;
    if (businessName != null) payload['business_name'] = businessName;
    if (supplierGroup != null) payload['supplier_group'] = supplierGroup;
    if (supplierType != null) payload['supplier_type'] = supplierType;
    if (country != null) payload['country'] = country;
    if (contactPerson != null) payload['contact_person'] = contactPerson;
    if (mobileNo != null) payload['mobile_no'] = mobileNo;
    if (phone != null) payload['phone'] = phone;
    if (whatsappNo != null) payload['whatsapp_no'] = whatsappNo;
    if (emailId != null) payload['email_id'] = emailId;
    if (address != null) payload['address'] = address;
    if (area != null) payload['area'] = area;
    if (city != null) payload['city'] = city;
    if (district != null) payload['district'] = district;
    if (postalCode != null) payload['postal_code'] = postalCode;
    if (paymentTerms != null) payload['payment_terms'] = paymentTerms;
    if (notes != null) payload['notes'] = notes;
    if (isDisabled != null) payload['is_disabled'] = isDisabled ? 1 : 0;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> deleteSupplier({
    required String supplierId,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.delete_supplier');
    final effectiveToken = masterToken ?? this.masterToken;
    final Map<String, dynamic> payload = {'supplier_id': supplierId};
    if (effectiveToken != null) payload['master_token'] = effectiveToken;
    if (masterPassword != null) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    if (data['require_elevation'] == true) {
      throw PosApiException(data['error']?.toString() ?? 'Master elevation required.', statusCode: 403);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to delete supplier.');
  }

  Future<bool> restoreSupplier(String supplierId) async {
    final uri = _buildUri('/api/method/tillpost.api.parties.restore_supplier');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'supplier_id': supplierId}),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<List<String>> getSupplierGroups() async {
    final uri = _buildUri('/api/method/tillpost.api.parties.get_supplier_groups');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['supplier_groups'] is List) {
      return (data['supplier_groups'] as List).map((e) => e.toString()).toList();
    }
    return ['Distributor', 'Local'];
  }

  // ==========================================
  // Reports & Business Intelligence Module
  // ==========================================
  /// Raw data for the Reports screen: tillpost.api.reports.<method> for a date range.
  Future<Map<String, dynamic>> getReportData(String method, {required String fromDate, required String toDate}) async {
    final uri = _buildUri('/api/method/tillpost.api.reports.$method').replace(queryParameters: {'from_date': fromDate, 'to_date': toDate});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Could not load the report.');
  }

  Future<SalesAnalyticsReport> getSalesAnalytics({
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_sales_analytics')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return SalesAnalyticsReport.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load sales analytics.');
  }

  Future<ExecutiveOverviewReport> getExecutiveOverview({
    String preset = '30d',
    String? fromDate,
    String? toDate,
    String? warehouse,
    String compareWith = 'prev_period',
  }) async {
    final query = <String, String>{
      'preset': preset,
      'compare_with': compareWith,
    };
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;
    if (warehouse != null && warehouse.isNotEmpty) query['warehouse'] = warehouse;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_executive_overview')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return ExecutiveOverviewReport.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load executive overview.');
  }

  Future<List<BusinessInsight>> getBusinessInsights({String? warehouse}) async {
    final query = <String, String>{};
    if (warehouse != null && warehouse.isNotEmpty) query['warehouse'] = warehouse;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_business_insights')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = data['insights'] as List<dynamic>? ?? [];
      return list.map((e) => BusinessInsight.fromJson(e as Map<String, dynamic>)).toList();
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load business insights.');
  }

  Future<bool> updateInsightStatus({
    required String insightId,
    required String status,
    String? snoozedUntil,
    String? notes,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.reports.update_insight_status');
    final payload = {
      'insight_id': insightId,
      'status': status,
      'snoozed_until': ?snoozedUntil,
      'notes': ?notes,
    };
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> getDetailedSalesAnalytics({
    String preset = '30d',
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{'preset': preset};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_sales_analytics')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load detailed sales analytics.');
  }

  Future<Map<String, dynamic>> getInventoryIntelligence({String? warehouse}) async {
    final query = <String, String>{};
    if (warehouse != null && warehouse.isNotEmpty) query['warehouse'] = warehouse;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_inventory_intelligence')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load inventory intelligence.');
  }

  Future<Map<String, dynamic>> getPurchasingAnalytics({
    String preset = '30d',
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{'preset': preset};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_purchasing_analytics')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load purchasing analytics.');
  }

  Future<Map<String, dynamic>> getCustomerIntelligence({
    String preset = '30d',
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{'preset': preset};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_customer_intelligence')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load customer intelligence.');
  }

  Future<Map<String, dynamic>> getFinancialHealth({
    String preset = 'this_month',
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{'preset': preset};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.reports.get_financial_health')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load financial health report.');
  }

  Future<List<DataDiagnosticItem>> getDataHealthDiagnostics() async {
    final uri = _buildUri('/api/method/tillpost.api.reports.get_data_health_diagnostics');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = data['diagnostics'] as List<dynamic>? ?? [];
      return list.map((e) => DataDiagnosticItem.fromJson(e as Map<String, dynamic>)).toList();
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load data health diagnostics.');
  }

  Future<Map<String, dynamic>> exportReportCsv({
    required String reportType,
    String preset = '30d',
    String? fromDate,
    String? toDate,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.reports.export_report_csv');
    final payload = {
      'report_type': reportType,
      'preset': preset,
      'from_date': ?fromDate,
      'to_date': ?toDate,
    };
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to export CSV report.');
  }

  // ==========================================
  // AI Assistant Module
  // ==========================================
  Future<AiSettingsModel> getAiStatus() async {
    final uri = _buildUri('/api/method/tillpost.api.ai.get_ai_status');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    return AiSettingsModel.fromJson(data);
  }

  Future<bool> saveAiSettings(Map<String, dynamic> settings) async {
    final uri = _buildUri('/api/method/tillpost.api.ai.save_ai_settings');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(settings),
    );
    final data = _extractData(jsonDecode(res.body));
    return data['success'] == true;
  }

  Future<Map<String, dynamic>> testAiConnection(Map<String, dynamic> params) async {
    final uri = _buildUri('/api/method/tillpost.api.ai.test_ai_connection');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(params),
    );
    return _extractData(jsonDecode(res.body));
  }

  Future<Map<String, dynamic>> askBusinessAssistant(String question) async {
    final uri = _buildUri('/api/method/tillpost.api.ai.ask_business_assistant');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'question': question}),
    );
    final data = _extractData(jsonDecode(res.body));
    return data;
  }

  // ==========================================
  // Money / Finance Module
  // ==========================================
  Future<FinancialOverviewModel> getFinancialOverview({String? period}) async {
    final query = <String, String>{};
    if (period != null && period.isNotEmpty) query['period'] = period;
    final uri = _buildUri('/api/method/tillpost.api.finance.get_financial_overview')
        .replace(queryParameters: query.isNotEmpty ? query : null);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return FinancialOverviewModel.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load financial overview.');
  }

  Future<Map<String, dynamic>> getGlEntries({
    String? account,
    String? fromDate,
    String? toDate,
    int page = 1,
    int pageLength = 25,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (account != null && account.isNotEmpty) query['account'] = account;
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.finance.get_gl_entries')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['entries'] as List<dynamic>?)
              ?.map((e) => GlEntryItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'entries': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load ledger entries.');
  }

  // ==========================================
  // Settings Module
  // ==========================================
  Future<SystemConfigModel> getTerminalConfig() async {
    final uri = _buildUri('/api/method/tillpost.api.settings.get_terminal_config');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return SystemConfigModel.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load terminal configuration.');
  }

  // ==========================================
  // Finance & Expense Endpoints
  // ==========================================
  Future<CashReconciliationModel> getCashReconciliation({
    String? date,
    double openingCash = 0.0,
    double? countedCash,
    double cashOut = 0.0,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_cash_reconciliation');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'date': ?date,
        'opening_cash': openingCash,
        'counted_cash': ?countedCash,
        'cash_out': cashOut,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return CashReconciliationModel.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load cash reconciliation.');
  }

  Future<List<Map<String, String>>> getExpenseAccounts() async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_expense_accounts');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['expense_accounts'] is List) {
      return (data['expense_accounts'] as List)
          .map((e) => {
                'account': e['account']?.toString() ?? '',
                'name': e['name']?.toString() ?? '',
                'type': e['type']?.toString() ?? 'Expense',
              })
          .toList();
    }
    return [];
  }

  Future<Map<String, dynamic>> recordExpense({
    required String expenseAccount,
    required double amount,
    String? paymentAccount,
    String modeOfPayment = 'Cash',
    String? remarks,
    String? date,
    String? clientTxId,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.record_expense');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'expense_account': expenseAccount,
        'amount': amount,
        'payment_account': ?paymentAccount,
        'mode_of_payment': modeOfPayment,
        'remarks': ?remarks,
        'date': ?date,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to record expense.');
  }

  // ==========================================
  // Expanded Money Management Endpoints
  // ==========================================
  Future<FinancialOverviewModel> getMoneyOverview({
    String period = 'today',
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{'period': period};
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.finance.get_money_overview')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return FinancialOverviewModel.fromJson(data);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load money overview.');
  }

  Future<Map<String, dynamic>> getCashbook({
    int page = 1,
    int pageLength = 30,
    String? fromDate,
    String? toDate,
    String? account,
    String? txType,
    String? typeFilter,
    String? search,
  }) async {
    final effectiveType = typeFilter ?? txType;
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;
    if (account != null && account.isNotEmpty) query['account'] = account;
    if (effectiveType != null && effectiveType.isNotEmpty) query['tx_type'] = effectiveType;
    if (search != null && search.isNotEmpty) query['search'] = search;

    final uri = _buildUri('/api/method/tillpost.api.finance.get_cashbook')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      final list = (data['transactions'] as List<dynamic>?)
              ?.map((e) => CashbookTransaction.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
      return {
        'transactions': list,
        'total_count': (data['total_count'] as num?)?.toInt() ?? 0,
        'page': (data['page'] as num?)?.toInt() ?? 1,
      };
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load cashbook.');
  }

  Future<String> exportCashbookCsv({
    String? account,
    String? fromDate,
    String? toDate,
  }) async {
    final query = <String, String>{};
    if (account != null && account.isNotEmpty) query['account'] = account;
    if (fromDate != null && fromDate.isNotEmpty) query['from_date'] = fromDate;
    if (toDate != null && toDate.isNotEmpty) query['to_date'] = toDate;

    final uri = _buildUri('/api/method/tillpost.api.finance.export_cashbook_csv')
        .replace(queryParameters: query.isNotEmpty ? query : null);
    final res = await _client.get(uri, headers: {'Accept': 'text/csv'});
    return res.body;
  }

  Future<Map<String, dynamic>> recordQuickExpense({
    required double amount,
    required String expenseCategory,
    String? paymentAccount,
    String modeOfPayment = 'Cash',
    String? description,
    String? date,
    String? recordedBy,
    String? clientTxId,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.record_quick_expense');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'amount': amount,
        'expense_category': expenseCategory,
        'payment_account': ?paymentAccount,
        'mode_of_payment': modeOfPayment,
        'description': ?description,
        'date': ?date,
        'recorded_by': ?recordedBy,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record quick expense.');
  }

  Future<Map<String, dynamic>> approveExpenseVoucher({
    String? voucherId,
    String? voucherName,
    String? approvedBy,
    String? notes,
  }) async {
    final vId = (voucherId != null && voucherId.isNotEmpty) ? voucherId : (voucherName ?? '');
    final uri = _buildUri('/api/method/tillpost.api.finance.approve_expense_voucher');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'voucher_id': vId,
        'approved_by': ?approvedBy,
        'notes': ?notes,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to approve expense voucher.');
  }

  Future<Map<String, dynamic>> rejectExpenseVoucher({
    String? voucherId,
    String? voucherName,
    String? rejectedBy,
    String reason = 'Rejected by manager',
  }) async {
    final vId = (voucherId != null && voucherId.isNotEmpty) ? voucherId : (voucherName ?? '');
    final uri = _buildUri('/api/method/tillpost.api.finance.reject_expense_voucher');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'voucher_id': vId,
        'rejected_by': ?rejectedBy,
        'reason': reason,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to reject expense voucher.');
  }

  Future<List<ExpenseVoucherModel>> getExpenseVouchers({
    String? status,
    int page = 1,
    int pageLength = 30,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'page_length': pageLength.toString(),
    };
    if (status != null && status.isNotEmpty) query['status'] = status;

    final uri = _buildUri('/api/method/tillpost.api.finance.get_expense_vouchers')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return (data['vouchers'] as List<dynamic>?)
              ?.map((e) => ExpenseVoucherModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load expense vouchers.');
  }

  Future<Map<String, dynamic>> recordOtherIncome({
    required double amount,
    String? incomeCategory,
    String? sourceTitle,
    String? receivingAccount,
    String modeOfPayment = 'Cash',
    String? description,
    String? date,
    String? referenceNo,
    String? clientTxId,
  }) async {
    final cat = incomeCategory ?? sourceTitle ?? 'Other Income';
    final uri = _buildUri('/api/method/tillpost.api.finance.record_other_income');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'amount': amount,
        'income_category': cat,
        'receiving_account': ?receivingAccount,
        'mode_of_payment': modeOfPayment,
        'description': ?description,
        'date': ?date,
        'reference_no': ?referenceNo,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record other income.');
  }

  Future<Map<String, dynamic>> recordCustomerCollection({
    required String customer,
    required double amount,
    String? receivingAccount,
    String modeOfPayment = 'Cash',
    List<Map<String, dynamic>>? invoices,
    String? remarks,
    String? referenceNo,
    String? date,
    String? clientTxId,
  }) async {
    final effectiveRemarks = remarks ?? referenceNo;
    final uri = _buildUri('/api/method/tillpost.api.finance.record_customer_collection');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'customer': customer,
        'amount': amount,
        'receiving_account': ?receivingAccount,
        'mode_of_payment': modeOfPayment,
        'invoices': ?invoices,
        'remarks': ?effectiveRemarks,
        'date': ?date,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record customer collection.');
  }

  Future<Map<String, dynamic>> recordSupplierSettlement({
    required String supplier,
    required double amount,
    String? paymentAccount,
    String modeOfPayment = 'Cash',
    List<Map<String, dynamic>>? invoices,
    String? remarks,
    String? referenceNo,
    String? date,
    String? clientTxId,
  }) async {
    final effectiveRemarks = remarks ?? referenceNo;
    final uri = _buildUri('/api/method/tillpost.api.finance.record_supplier_settlement');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'supplier': supplier,
        'amount': amount,
        'payment_account': ?paymentAccount,
        'mode_of_payment': modeOfPayment,
        'invoices': ?invoices,
        'remarks': ?effectiveRemarks,
        'date': ?date,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record supplier settlement.');
  }

  Future<Map<String, dynamic>> recordAccountTransfer({
    String? sourceAccount,
    String? destinationAccount,
    String? fromAccount,
    String? toAccount,
    required double amount,
    String? date,
    String? description,
    String? clientTxId,
  }) async {
    final src = fromAccount ?? sourceAccount ?? 'Cash - DS';
    final dst = toAccount ?? destinationAccount ?? 'Shop Bank - DS';
    final uri = _buildUri('/api/method/tillpost.api.finance.record_account_transfer');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'source_account': src,
        'destination_account': dst,
        'amount': amount,
        'date': ?date,
        'description': ?description,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record account transfer.');
  }

  Future<Map<String, dynamic>> settleCardBatch({
    double? grossAmount,
    double? batchAmount,
    double feeAmount = 0.0,
    double? processingFee,
    String? destinationBankAccount,
    String? referenceNo,
    String? remarks,
    String? clientTxId,
  }) async {
    final gross = batchAmount ?? grossAmount ?? 0.0;
    final fee = processingFee ?? feeAmount;
    final uri = _buildUri('/api/method/tillpost.api.finance.settle_card_batch');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'gross_amount': gross,
        'fee_amount': fee,
        'destination_bank_account': ?destinationBankAccount,
        'reference_no': ?referenceNo,
        'remarks': ?remarks,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to settle card batch.');
  }

  Future<Map<String, dynamic>> openCashSession({
    String registerName = 'Main Counter',
    String? register,
    String operator = 'Administrator',
    double openingBalance = 0.0,
    String? notes,
    Map<String, dynamic>? denominations,
  }) async {
    final reg = register ?? registerName;
    final uri = _buildUri('/api/method/tillpost.api.finance.open_cash_session');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'register_name': reg,
        'operator': operator,
        'opening_balance': openingBalance,
        'notes': ?notes,
        'denominations': ?denominations,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to open cash session.');
  }

  Future<Map<String, dynamic>> closeCashSession({
    String? sessionId,
    double? countedCash,
    double? countedClosing,
    String? discrepancyReason,
    String? notes,
    String? closedBy,
    Map<String, dynamic>? denominations,
  }) async {
    final actualCount = countedClosing ?? countedCash ?? 0.0;
    final uri = _buildUri('/api/method/tillpost.api.finance.close_cash_session');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'session_id': ?sessionId,
        'counted_cash': actualCount,
        'discrepancy_reason': ?discrepancyReason,
        'notes': ?notes,
        'closed_by': ?closedBy,
        'denominations': ?denominations,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to close cash session.');
  }

  Future<Map<String, dynamic>> getActiveCashSession({String? registerName}) async {
    final query = registerName != null && registerName.isNotEmpty ? '?register_name=${Uri.encodeComponent(registerName)}' : '';
    final uri = _buildUri('/api/method/tillpost.api.finance.get_active_cash_session$query');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to check active cash session.');
  }

  Future<List<CashSessionModel>> getCashSessions({String? status, int limit = 20}) async {
    final query = <String, String>{'limit': limit.toString()};
    if (status != null && status.isNotEmpty) query['status'] = status;

    final uri = _buildUri('/api/method/tillpost.api.finance.get_cash_sessions')
        .replace(queryParameters: query);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return (data['sessions'] as List<dynamic>?)
              ?.map((e) => CashSessionModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load cash sessions.');
  }

  Future<Map<String, dynamic>> recordOwnerMoney({
    required String transactionType,
    required double amount,
    String? account,
    String? description,
    String? date,
    String? clientTxId,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.record_owner_money');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'transaction_type': transactionType,
        'amount': amount,
        'account': ?account,
        'description': ?description,
        'date': ?date,
        'client_tx_id': ?clientTxId,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record owner money.');
  }

  Future<Map<String, dynamic>> recordLoanEmi({
    String? loanRecordId,
    String? loanRecord,
    String? loanAccount,
    required double principalAmount,
    double interestAmount = 0.0,
    String? paymentAccount,
    String? paidFromAccount,
    String? remarks,
  }) async {
    final lRec = loanRecord ?? loanRecordId;
    final pAcc = paidFromAccount ?? paymentAccount;
    final uri = _buildUri('/api/method/tillpost.api.finance.record_loan_emi');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'loan_record_id': ?lRec,
        'loan_account': ?loanAccount,
        'principal_amount': principalAmount,
        'interest_amount': interestAmount,
        'payment_account': ?pAcc,
        'remarks': ?remarks,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record loan EMI.');
  }

  Future<List<LoanRecordModel>> getLoanRecords() async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_loan_records');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return (data['loans'] as List<dynamic>?)
              ?.map((e) => LoanRecordModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load loan records.');
  }

  Future<Map<String, dynamic>> reconcileAccount({
    required String account,
    String reconciliationType = 'Bank',
    required double statementBalance,
    String? statementDate,
    String? notes,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.reconcile_account');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'account': account,
        'reconciliation_type': reconciliationType,
        'statement_balance': statementBalance,
        'statement_date': ?statementDate,
        'notes': ?notes,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to record reconciliation.');
  }

  Future<List<RecurringObligationModel>> getRecurringObligations() async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_recurring_obligations');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return (data['obligations'] as List<dynamic>?)
              ?.map((e) => RecurringObligationModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load recurring obligations.');
  }

  Future<Map<String, dynamic>> createRecurringObligation({
    required String title,
    required double amount,
    int dayOfMonth = 1,
    String obligationType = 'Shop Expense',
    String? expenseAccount,
    String? paymentAccount,
    String? responsiblePerson,
    String frequency = 'Monthly',
    String? nextDueDate,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.create_recurring_obligation');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'title': title,
        'amount': amount,
        'day_of_month': dayOfMonth,
        'obligation_type': obligationType,
        'expense_account': ?expenseAccount,
        'payment_account': ?paymentAccount,
        'responsible_person': ?responsiblePerson,
        'frequency': frequency,
        'next_due_date': ?nextDueDate,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to create recurring obligation.');
  }

  Future<List<BudgetModel>> getBudgets({String? month}) async {
    final query = <String, String>{};
    if (month != null && month.isNotEmpty) query['month'] = month;
    final uri = _buildUri('/api/method/tillpost.api.finance.get_budgets')
        .replace(queryParameters: query.isNotEmpty ? query : null);
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return (data['budgets'] as List<dynamic>?)
              ?.map((e) => BudgetModel.fromJson(e as Map<String, dynamic>))
              .toList() ??
          [];
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to load budgets.');
  }

  Future<Map<String, dynamic>> setBudget({
    required String category,
    required double monthlyBudget,
    String? month,
    double alertThresholdPct = 80.0,
    String? expenseAccount,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.set_budget');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'category': category,
        'monthly_budget': monthlyBudget,
        'month': ?month,
        'alert_threshold_pct': alertThresholdPct,
        'expense_account': ?expenseAccount,
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to set budget.');
  }

  // ---- Simple Money screen (desktop + phone) ----
  Future<Map<String, dynamic>> _moneyPost(String method, Map<String, dynamic> body, String fallback) async {
    final res = await _client.post(
      _buildUri('/api/method/tillpost.api.finance.$method'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(body),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? fallback);
  }

  /// Day-by-day money in / out / costs and spending by category (Money charts).
  Future<Map<String, dynamic>> getMoneyTrends({String period = '30d'}) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_money_trends').replace(queryParameters: {'period': period});
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to load money trends.');
  }

  /// kind: bank | wallet | cash.
  Future<Map<String, dynamic>> createMoneyAccount({required String name, required String kind, double openingBalance = 0}) =>
      _moneyPost('create_money_account', {'account_name': name, 'kind': kind, 'opening_balance': openingBalance},
          'Could not add the account.');

  /// Account details, active loans and dues by party (Money → Accounts).
  Future<Map<String, dynamic>> getAccountsBook() async {
    final res = await _client.get(_buildUri('/api/method/tillpost.api.finance.get_accounts_book'), headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Could not load accounts.');
  }

  Future<Map<String, dynamic>> saveAccountDetails(String account, Map<String, String> details) =>
      _moneyPost('save_account_details', {'account': account, ...details}, 'Could not save the details.');

  /// Undo a money entry typed by mistake (cancels it; sales, loans and bill payments are refused by the server).
  Future<Map<String, dynamic>> deleteMoneyEntry(String voucherType, String voucherNo) =>
      _moneyPost('delete_money_entry', {'voucher_type': voucherType, 'voucher_no': voucherNo}, 'Could not remove it.');

  /// Hide (or show again) an account whose money isn't the shop's to spend; it leaves Money's totals.
  Future<Map<String, dynamic>> setAccountHidden(String account, bool hidden) =>
      _moneyPost('set_account_hidden', {'account': account, 'hidden': hidden ? 1 : 0}, 'Could not change the account.');

  /// Closes an unused bank / wallet / cash box (server refuses unless it is at ৳0).
  /// Halkhata (paper book) daily totals: opening cash, sold, expenses per day, oldest first, plus totals.
  Future<Map<String, dynamic>> getHalkhataDays() async {
    final res = await _client.get(_buildUri('/api/method/tillpost.api.finance.get_halkhata_days'), headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Could not load the halkhata days.');
  }

  Future<Map<String, dynamic>> saveHalkhataDay({required String date, required double opening, required double sold, required double expenses}) =>
      _moneyPost('save_halkhata_day', {'date': date, 'opening': opening, 'sold': sold, 'expenses': expenses}, 'Could not save the day.');

  Future<Map<String, dynamic>> deleteHalkhataDay(String date) =>
      _moneyPost('delete_halkhata_day', {'date': date}, 'Could not remove the day.');

  Future<Map<String, dynamic>> closeMoneyAccount(String account) => _moneyPost('close_money_account', {'account': account}, 'Could not close the account.');

  /// action: edit (with fields), skip (next date, no payment), pause, resume, delete.
  Future<Map<String, dynamic>> updateRecurringObligation(String obligation, String action, [Map<String, dynamic> fields = const {}]) =>
      _moneyPost('update_recurring_obligation', {'obligation': obligation, 'action': action, ...fields}, 'Could not change the bill.');

  /// One-tap entries shared by everyone who uses Money. Older shop servers have none.
  Future<List<Map<String, dynamic>>> getMoneyShortcuts() async {
    final res = await _client.get(_buildUri('/api/method/tillpost.api.finance.get_money_shortcuts'), headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] != true) return const [];
    return ((data['shortcuts'] as List?) ?? const []).whereType<Map>().map((m) => m.cast<String, dynamic>()).toList();
  }

  Future<Map<String, dynamic>> saveMoneyShortcuts(List<Map<String, dynamic>> shortcuts) =>
      _moneyPost('save_money_shortcuts', {'shortcuts': shortcuts}, 'Could not save the shortcut.');

  /// New loan when `loan['name']` is absent; otherwise edits that loan's details.
  Future<Map<String, dynamic>> saveLoan(Map<String, dynamic> loan) => _moneyPost('save_loan', loan, 'Could not save the loan.');

  Future<Map<String, dynamic>> payRecurringObligation({required String obligation, String? dueDate, String? paymentAccount, double? amount}) =>
      _moneyPost('pay_recurring_obligation', {
        'obligation': obligation,
        'due_date': ?dueDate,
        'payment_account': ?paymentAccount,
        'amount': ?amount,
      }, 'Could not pay the bill.');

  Future<Map<String, dynamic>> getExpensePolicy() async {
    final uri = _buildUri('/api/method/tillpost.api.finance.get_expense_policy');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to load expense policy.');
  }

  Future<Map<String, dynamic>> saveExpensePolicy(Map<String, dynamic> policy) async {
    final uri = _buildUri('/api/method/tillpost.api.finance.save_expense_policy');
    final res = await _client.post(
      uri,
      headers: {'Accept': 'application/json', 'Content-Type': 'application/json'},
      body: jsonEncode(policy),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to save expense policy.');
  }

  // ==========================================
  // Settings Endpoints
  // ==========================================
  /// Last shop profile loaded or saved this session, for receipts built client-side
  /// (offline sales, n8n webhook). Null until the backend has answered once.
  ShopInfoModel? shopInfo;

  Future<ShopInfoModel> getShopInfo() async {
    final uri = _buildUri('/api/method/tillpost.api.settings.get_shop_info');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['shop_info'] is Map<String, dynamic>) {
      return shopInfo = ShopInfoModel.fromJson(data['shop_info'] as Map<String, dynamic>);
    }
    return const ShopInfoModel(shopName: 'My Shop');
  }

  Future<ShopInfoModel> updateShopInfo(Map<String, dynamic> updateData) async {
    final uri = _buildUri('/api/method/tillpost.api.settings.update_shop_info');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(updateData),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['shop_info'] is Map<String, dynamic>) {
      return shopInfo = ShopInfoModel.fromJson(data['shop_info'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to update shop info.');
  }

  Future<SidebarSettingsModel> getSidebarSettings() async {
    try {
      final uri = _buildUri('/api/method/tillpost.api.settings.get_sidebar_settings');
      final res = await _client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode == 200) {
        final data = _extractData(jsonDecode(res.body));
        if (data['success'] == true && data['sidebar_modules'] is Map<String, dynamic>) {
          return SidebarSettingsModel.fromJson(data['sidebar_modules'] as Map<String, dynamic>);
        }
      }
    } catch (_) {}
    return const SidebarSettingsModel();
  }

  Future<SidebarSettingsModel> updateSidebarSettings(Map<String, dynamic> modules) async {
    final uri = _buildUri('/api/method/tillpost.api.settings.update_sidebar_settings');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'modules': modules}),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['sidebar_modules'] is Map<String, dynamic>) {
      return SidebarSettingsModel.fromJson(data['sidebar_modules'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to update sidebar settings.');
  }

  Future<SidebarSettingsModel> resetSidebarSettings() async {
    final uri = _buildUri('/api/method/tillpost.api.settings.reset_sidebar_settings');
    final res = await _client.post(
      uri,
      headers: {'Accept': 'application/json'},
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['sidebar_modules'] is Map<String, dynamic>) {
      return SidebarSettingsModel.fromJson(data['sidebar_modules'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to reset sidebar settings.');
  }

  Future<Map<String, dynamic>> saveTerminalConfig({
    required String terminalId,
    required String counterName,
    required String warehouse,
    required String receiptWidth,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.settings.save_terminal_config');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        'terminal_id': terminalId.trim(),
        'counter_name': counterName.trim(),
        'warehouse': warehouse.trim(),
        'receipt_width': receiptWidth.trim(),
      }),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to save terminal settings.');
  }

  Future<List<WarehouseOptionModel>> getAvailableWarehouses() async {
    try {
      final uri = _buildUri('/api/method/tillpost.api.settings.get_available_warehouses');
      final res = await _client.get(uri, headers: {'Accept': 'application/json'});
      final data = _extractData(jsonDecode(res.body));
      if (data['success'] == true && data['warehouses'] is List) {
        return (data['warehouses'] as List)
            .map((w) => WarehouseOptionModel.fromJson(w as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<DiscountSettingsModel> getDiscountSettings() async {
    try {
      final uri = _buildUri('/api/method/tillpost.api.settings.get_discount_settings');
      final res = await _client.get(uri, headers: {'Accept': 'application/json'});
      if (res.statusCode == 200) {
        final data = _extractData(jsonDecode(res.body));
        if (data['success'] == true && data['discount_settings'] is Map<String, dynamic>) {
          return DiscountSettingsModel.fromJson(data['discount_settings'] as Map<String, dynamic>);
        }
      }
    } catch (_) {}
    return const DiscountSettingsModel();
  }

  Future<DiscountSettingsModel> updateDiscountSettings(Map<String, dynamic> settings) async {
    final uri = _buildUri('/api/method/tillpost.api.settings.update_discount_settings');
    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(settings),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['discount_settings'] is Map<String, dynamic>) {
      return DiscountSettingsModel.fromJson(data['discount_settings'] as Map<String, dynamic>);
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to update discount settings.');
  }

  // ==========================================
  // Authentication & Master Control Security
  // ==========================================
  Future<Map<String, dynamic>> getSecurityStatus() async {
    final uri = _buildUri('/api/method/tillpost.api.auth.get_security_status');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to get security status.');
  }

  Future<Map<String, dynamic>> setupInitialSecurity({
    required String normalPassword,
    required String masterPassword,
    String? currentMasterPassword,
    String? expectedEnvironment,
  }) async {
    if (!_config.isConfigured || _baseUrl.isEmpty) {
      throw PosApiException(
        'Environment backend URL is not configured. Please select or configure an environment.',
        statusCode: 0,
      );
    }
    if (!_config.isVerified && _config.environment != TillpostEnvironment.custom) {
      await verifyServerEnvironment();
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.setup_initial_security');
    final payload = <String, dynamic>{
      'normal_password': normalPassword,
      'master_password': masterPassword,
    };
    if (currentMasterPassword != null) payload['current_master_password'] = currentMasterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to setup security credentials.');
  }

  Future<Map<String, dynamic>> verifyNormalAccess({
    required String password,
    String? cashierId,
    String? expectedEnvironment,
  }) async {
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot authenticate: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.verify_normal_access');
    final payload = <String, dynamic>{
      'password': password,
      'expected_environment': targetEnv,
    };
    if (cashierId != null) payload['cashier_id'] = cashierId;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['authenticated'] == true) {
      if (data['session_token'] != null) {
        setSession(
          token: data['session_token']?.toString() ?? '',
          role: data['role']?.toString() ?? 'Cashier',
          operatorName: data['operator']?.toString(),
          cashierId: data['cashier_id']?.toString(),
        );
      }
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Invalid operator password or PIN.');
  }

  Future<Map<String, dynamic>> setupFirstTime({
    required String bootstrapSecret,
    required String ownerName,
    required String ownerUsername,
    required String ownerPassword,
    required String masterPassword,
    required List<Map<String, dynamic>> cashiers,
    String? expectedEnvironment,
  }) async {
    if (!_config.isConfigured || _baseUrl.isEmpty) {
      throw PosApiException(
        'Environment backend URL is not configured. Please select or configure an environment.',
        statusCode: 0,
      );
    }
    if (!_config.isVerified && _config.environment != TillpostEnvironment.custom) {
      await verifyServerEnvironment();
    }
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot execute setup: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.setup_first_time');
    final payload = <String, dynamic>{
      'bootstrap_secret': bootstrapSecret,
      'owner_name': ownerName,
      'owner_username': ownerUsername,
      'owner_password': ownerPassword,
      'master_password': masterPassword,
      'cashiers': cashiers,
      'expected_environment': targetEnv,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to complete first-time setup.');
  }

  /// The environment a login must name (fail closed: null = not known yet).
  String? get _loginEnv =>
      config.verifiedEnvironment ??
      (config.environment == TillpostEnvironment.test
          ? 'TEST'
          : (config.environment == TillpostEnvironment.production
              ? 'PRODUCTION'
              : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));

  /// Phone sign-in: log in with the PIN (staff) or password (owner: [username]) and register this phone.
  /// Returns the login answer + device_id/device_key; opens the session like a PC login.
  Future<Map<String, dynamic>> registerPhone({String? cashierId, String? username, required String secret, String deviceName = 'Phone'}) async {
    final env = _loginEnv;
    if (env == null) throw PosApiException('Cannot sign in: the shop server is not known yet.');
    final res = await _client.post(
      _buildUri('/api/method/tillpost.api.phone_devices.register_phone'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({
        if (username != null) ...{'username': username, 'password': secret} else ...{'cashier_id': cashierId, 'pin': secret},
        'expected_environment': env,
        'device_name': deviceName,
      }),
    ).timeout(const Duration(seconds: 20));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] != true) throw PosApiException(data['error']?.toString() ?? 'Sign-in failed.');
    setSession(token: '${data['session_token']}', role: '${data['role'] ?? 'Cashier'}', operatorName: data['operator']?.toString(), cashierId: data['cashier_id']?.toString());
    return data;
  }

  /// A registered phone gets a fresh session with its device key. Throws [PhoneSignedOut] when the PC removed it.
  Future<void> resumePhone(String deviceId, String deviceKey) async {
    final res = await _client.post(
      _buildUri('/api/method/tillpost.api.phone_devices.resume_phone'),
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode({'device_id': deviceId, 'device_key': deviceKey}),
    ).timeout(const Duration(seconds: 12));
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] != true) {
      if (data['signed_out'] == true) throw PhoneSignedOut('${data['error']}');
      throw PosApiException(data['error']?.toString() ?? 'Could not refresh the session.');
    }
    setSession(token: '${data['session_token']}', role: '${data['role'] ?? 'Cashier'}', operatorName: data['operator']?.toString(), cashierId: data['cashier_id']?.toString());
  }

  Future<List<Map<String, dynamic>>> listPhones() async =>
      [for (final p in ((await _stickerCall('api.phone_devices.list_phones'))['phones'] as List)) (p as Map).cast<String, dynamic>()];

  Future<void> revokePhone(String deviceId) => _stickerCall('api.phone_devices.revoke_phone', {'device_id': deviceId});

  Future<Map<String, dynamic>> loginCashierPin({
    required String cashierId,
    required String pin,
    String? expectedEnvironment,
  }) async {
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot authenticate: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.login_cashier_pin');
    final payload = <String, dynamic>{
      'cashier_id': cashierId,
      'pin': pin,
      'expected_environment': targetEnv,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['authenticated'] == true) {
      setSession(
        token: data['session_token']?.toString() ?? '',
        role: data['role']?.toString() ?? 'Cashier',
        operatorName: data['operator']?.toString(),
        cashierId: data['cashier_id']?.toString(),
      );
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Invalid cashier PIN.');
  }

  Future<Map<String, dynamic>> loginOwnerOrAdmin({
    required String username,
    required String password,
    String? expectedEnvironment,
  }) async {
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot authenticate: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.login_owner_or_admin');
    final payload = <String, dynamic>{
      'username': username,
      'password': password,
      'expected_environment': targetEnv,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['authenticated'] == true) {
      setSession(
        token: data['session_token']?.toString() ?? '',
        role: data['role']?.toString() ?? 'Owner',
        operatorName: data['operator']?.toString(),
        cashierId: data['cashier_id']?.toString(),
      );
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Invalid username or password.');
  }

  Future<Map<String, dynamic>> recoverWithCode({
    required String recoveryCode,
    String? newOwnerPassword,
    String? newMasterPassword,
    String? expectedEnvironment,
  }) async {
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot recover: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.recover_with_code');
    final payload = <String, dynamic>{
      'recovery_code': recoveryCode,
      if (newOwnerPassword != null) 'new_owner_password': newOwnerPassword,
      if (newMasterPassword != null) 'new_master_password': newMasterPassword,
      'expected_environment': targetEnv,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to redeem recovery code.');
  }

  Future<Map<String, dynamic>> logoutSession() async {
    if (_sessionToken == null) return {'success': true};
    final uri = _buildUri('/api/method/tillpost.api.auth.logout_session');
    try {
      final res = await _client.post(
        uri,
        headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
        body: jsonEncode({'session_token': _sessionToken}),
      );
      clearSession();
      clearMasterSession();
      return _extractData(jsonDecode(res.body));
    } catch (_) {
      clearSession();
      clearMasterSession();
      return {'success': true};
    }
  }

  Future<Map<String, dynamic>> verifyMasterControl({
    required String masterPassword,
    String? expectedEnvironment,
    String? expectedInstanceId,
  }) async {
    final targetEnv = expectedEnvironment ??
        config.verifiedEnvironment ??
        (config.environment == TillpostEnvironment.test
            ? 'TEST'
            : (config.environment == TillpostEnvironment.production
                ? 'PRODUCTION'
                : (config.environment == TillpostEnvironment.custom ? 'TEST' : null)));
    if (targetEnv == null) {
      throw PosApiException('Cannot elevate Master Control: environment identity is not configured or verified.');
    }

    final uri = _buildUri('/api/method/tillpost.api.auth.verify_master_control');
    final payload = <String, dynamic>{
      'master_password': masterPassword,
      'expected_environment': targetEnv,
    };
    final instId = expectedInstanceId ?? config.serverInstanceId;
    if (instId != null) payload['expected_instance_id'] = instId;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true && data['master_unlocked'] == true) {
      final token = data['master_token']?.toString() ?? '';
      final ttl = (data['expires_in_seconds'] as num?)?.toInt() ?? 900;
      setMasterSession(token, ttl);
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Invalid Master Password.');
  }

  Future<Map<String, dynamic>> revokeMasterControl() async {
    final token = _masterToken;
    clearMasterSession();
    if (token != null) {
      try {
        final uri = _buildUri('/api/method/tillpost.api.auth.revoke_master_control');
        await _client.post(
          uri,
          headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
          body: jsonEncode({'master_token': token}),
        );
      } catch (_) {}
    }
    return {'success': true, 'message': 'Master Control locked.'};
  }

  Future<Map<String, dynamic>> changeNormalPassword({
    required String newNormalPassword,
    String? currentNormalPassword,
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.auth.change_normal_password');
    final payload = <String, dynamic>{
      'new_normal_password': newNormalPassword,
    };
    if (currentNormalPassword != null && currentNormalPassword.isNotEmpty) {
      payload['current_normal_password'] = currentNormalPassword;
    }
    final effectiveToken = masterToken ?? this.masterToken;
    if (effectiveToken != null && effectiveToken.isNotEmpty) {
      payload['master_token'] = effectiveToken;
    }
    if (masterPassword != null && masterPassword.isNotEmpty) {
      payload['master_password'] = masterPassword;
    }

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to update Normal Access password.');
  }

  Future<Map<String, dynamic>> changeMasterPassword({
    required String currentMasterPassword,
    required String newMasterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.auth.change_master_password');
    final payload = <String, dynamic>{
      'current_master_password': currentMasterPassword,
      'new_master_password': newMasterPassword,
    };

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      clearMasterSession();
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to update Master Control password.');
  }

  Future<Map<String, dynamic>> recoverCredentials({
    required String recoveryType, // 'normal' | 'master'
    String? masterPassword,
    String? adminPassword,
    String? newNormalPassword,
    String? newMasterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.auth.recover_credentials');
    final payload = <String, dynamic>{
      'recovery_type': recoveryType,
    };
    if (masterPassword != null && masterPassword.isNotEmpty) payload['master_password'] = masterPassword;
    if (adminPassword != null && adminPassword.isNotEmpty) payload['admin_password'] = adminPassword;
    if (newNormalPassword != null && newNormalPassword.isNotEmpty) payload['new_normal_password'] = newNormalPassword;
    if (newMasterPassword != null && newMasterPassword.isNotEmpty) payload['new_master_password'] = newMasterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) {
      if (recoveryType == 'master') {
        clearMasterSession();
      }
      return data;
    }
    throw PosApiException(data['error']?.toString() ?? 'Failed to recover credentials.');
  }

  Future<Map<String, dynamic>> getDemoDataSummary() async {
    final uri = _buildUri('/api/method/tillpost.api.products.get_demo_data_summary');
    final res = await _client.get(uri, headers: {'Accept': 'application/json'});
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to get demo data summary.');
  }

  Future<Map<String, dynamic>> purgeVerifiedDemoData({
    String? masterToken,
    String? masterPassword,
  }) async {
    final uri = _buildUri('/api/method/tillpost.api.products.purge_verified_demo_data');
    final payload = <String, dynamic>{};
    final effectiveToken = masterToken ?? this.masterToken;
    if (effectiveToken != null && effectiveToken.isNotEmpty) payload['master_token'] = effectiveToken;
    if (masterPassword != null && masterPassword.isNotEmpty) payload['master_password'] = masterPassword;

    final res = await _client.post(
      uri,
      headers: {'Content-Type': 'application/json', 'Accept': 'application/json'},
      body: jsonEncode(payload),
    );
    final data = _extractData(jsonDecode(res.body));
    if (data['success'] == true) return data;
    throw PosApiException(data['error']?.toString() ?? 'Failed to purge demo data.');
  }
}




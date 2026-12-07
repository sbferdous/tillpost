import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, Process;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../services/lan_scanner_server.dart';
import '../services/pos_api_service.dart';
import '../services/update_service.dart';

enum _Health { checking, up, warn, down }

class _Status {
  final _Health health;
  final String label;
  const _Status(this.health, this.label);
  static const checking = _Status(_Health.checking, 'Checking…');
}

/// Settings → System Diagnostics: live status of the shop's services, polled every [interval].
///
/// Services: ERPNext backend, n8n, WAHA (WhatsApp), the SMS gateway phone ("SMS Gateway for Android",
/// Local Server mode) and the Tailscale node. URLs and secrets come from the environment the launcher
/// loads from /etc/tillpost/env.
class GatewayControlHub extends StatefulWidget {
  final PosApiService apiService;

  /// Extra read-only facts under the backend card (versions, record counts).
  final Widget? backendDetails;
  final Map<String, String>? environment;
  final http.Client? client;
  final Future<void> Function(String url)? openUrl;
  final Duration interval;

  const GatewayControlHub({
    super.key,
    required this.apiService,
    this.backendDetails,
    this.environment,
    this.client,
    this.openUrl,
    this.interval = const Duration(seconds: 10),
  });

  @override
  State<GatewayControlHub> createState() => _GatewayControlHubState();
}

class _GatewayControlHubState extends State<GatewayControlHub> {
  static const _card = Color(0xFF141417);
  static const _border = Color(0xFF27272A);
  static const _raised = Color(0xFF1F1F23);
  static const _muted = Color(0xFFA1A1AA);

  late final Map<String, String> _env = widget.environment ?? Platform.environment;
  late final http.Client _client = widget.client ?? http.Client();
  Timer? _timer;
  bool _showKey = false;

  _Status _backend = _Status.checking, _n8n = _Status.checking, _waha = _Status.checking, _sms = _Status.checking;

  String _cfg(String k, [String fallback = '']) {
    final v = _env[k]?.trim() ?? '';
    return v.isEmpty ? fallback : v;
  }

  String get _n8nUrl => _cfg('TILLPOST_N8N_URL', 'http://127.0.0.1:5678');
  String get _wahaUrl => _cfg('TILLPOST_WAHA_URL', 'http://127.0.0.1:3000');
  String get _smsUrl => _cfg('SMS_GATEWAY_URL').replaceAll(RegExp(r'/+$'), '');

  /// JSON body the listener app must send (see deploy/integrations/n8n/code/parse_payment.js).
  static const listenerTemplate = '{"from":"%from%","text":"%text%","sim":"%sim%","receivedStamp":%receivedStamp%}';

  /// Configured from settings alone: the listener phone pushes to us, there is nothing to poll.
  _Status get _listenerStatus {
    if (_cfg('TILLPOST_SMS_WEBHOOK_URL').isEmpty || _cfg('SMS_WEBHOOK_SIGNING_KEY').isEmpty) {
      return const _Status(_Health.down, 'Not set up');
    }
    return _cfg('SMS_PAYMENT_SIM').isEmpty ? const _Status(_Health.warn, 'Set shop SIM') : const _Status(_Health.up, 'Ready');
  }

  @override
  void initState() {
    super.initState();
    _poll();
    _timer = Timer.periodic(widget.interval, (_) => _poll());
  }

  @override
  void dispose() {
    _timer?.cancel();
    if (widget.client == null) _client.close();
    super.dispose();
  }

  Future<http.Response?> _get(String url, {Map<String, String>? headers, Duration timeout = const Duration(seconds: 4)}) async {
    try {
      return await _client.get(Uri.parse(url), headers: headers).timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  Future<void> _poll() async {
    var latency = 0;
    Future<http.Response?> timedPing() async {
      final sw = Stopwatch()..start();
      final r = await _get('${widget.apiService.baseUrl}/api/method/ping');
      latency = sw.elapsedMilliseconds;
      return r;
    }

    final results = await Future.wait([
      timedPing(),
      _get('$_n8nUrl/healthz'),
      _get('$_wahaUrl/api/sessions'),
      // Budget phones answer slowly; give the sender phone longer.
      if (_smsUrl.isNotEmpty) _get('$_smsUrl/health', timeout: const Duration(seconds: 8)),
    ]);
    if (!mounted) return;
    setState(() {
      final b = results[0];
      _backend = b?.statusCode == 200 ? _Status(_Health.up, '$latency ms') : const _Status(_Health.down, 'Offline');
      _n8n = results[1]?.statusCode == 200 ? const _Status(_Health.up, 'Operational') : const _Status(_Health.down, 'Offline');
      _waha = _wahaStatus(results[2]);
      _sms = _smsUrl.isEmpty
          ? const _Status(_Health.warn, 'Not set up')
          : _smsStatus(results[3]);
    });
  }

  /// SMS Gateway for Android: /health is 200 when healthy, 503 with failing checks (battery, failed sends...).
  _Status _smsStatus(http.Response? r) {
    if (r == null) return const _Status(_Health.down, 'Offline');
    if (r.statusCode == 200) return const _Status(_Health.up, 'Online');
    try {
      final checks = (jsonDecode(r.body)['checks'] as Map<String, dynamic>? ?? {})
          .entries
          .where((e) => (e.value as Map)['status'] != 'pass')
          .map((e) => e.key)
          .join(', ');
      return _Status(_Health.warn, checks.isEmpty ? 'Unhealthy' : 'Unhealthy: $checks');
    } catch (_) {
      return _Status(_Health.warn, 'HTTP ${r.statusCode}');
    }
  }

  _Status _wahaStatus(http.Response? r) {
    if (r == null || r.statusCode != 200) return const _Status(_Health.down, 'OFFLINE');
    try {
      final sessions = jsonDecode(r.body) as List<dynamic>;
      final s = sessions.cast<Map<String, dynamic>>().firstWhere((s) => s['name'] == 'default', orElse: () => sessions.first);
      final status = s['status']?.toString() ?? 'UNKNOWN';
      final health = switch (status) { 'WORKING' => _Health.up, 'SCAN_QR_CODE' || 'STARTING' => _Health.warn, _ => _Health.down };
      return _Status(health, status == 'SCAN_QR_CODE' ? 'SCAN_QR' : status);
    } catch (_) {
      return const _Status(_Health.warn, 'NO SESSION');
    }
  }

  Future<void> _open(String url) async {
    if (widget.openUrl != null) return widget.openUrl!(url);
    // xdg-open is the desktop's own "open link" (no url_launcher dependency on this Linux-only screen).
    try {
      await Process.run('xdg-open', [url]);
    } catch (_) {
      _snack('Could not open $url');
    }
  }

  void _copy(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    _snack('$label copied');
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
  }

  // ------------------------------------------------------------------ UI
  Widget _dot(_Health h) {
    final c = switch (h) {
      _Health.up => const Color(0xFF22C55E),
      _Health.warn || _Health.checking => const Color(0xFFF59E0B),
      _Health.down => const Color(0xFFF43F5E),
    };
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle, boxShadow: [BoxShadow(color: c.withValues(alpha: 0.7), blurRadius: 8, spreadRadius: 1)]),
    );
  }

  Widget _pill(_Status s, Key key) => Container(
        key: key,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: _raised, borderRadius: BorderRadius.circular(20), border: Border.all(color: _border)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          _dot(s.health),
          const SizedBox(width: 8),
          Text(s.label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600, fontFeatures: [FontFeature.tabularFigures()])),
        ]),
      );

  Widget _copyRow(String label, String value, {bool secret = false, Key? key}) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Row(children: [
          SizedBox(width: 92, child: Text(label, style: const TextStyle(color: _muted, fontSize: 12))),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '—' : (secret && !_showKey ? '•' * 16 : value),
              key: key,
              maxLines: 1,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontFamily: 'monospace'),
            ),
          ),
          if (secret)
            IconButton(
              tooltip: _showKey ? 'Hide' : 'Show',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility, color: _muted),
              onPressed: () => setState(() => _showKey = !_showKey),
            ),
          if (value.isNotEmpty)
            IconButton(
              tooltip: 'Copy $label',
              iconSize: 16,
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy, color: _muted),
              onPressed: () => _copy(label, value),
            ),
        ]),
      );

  Widget _action(String label, VoidCallback? onPressed, Key key) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: OutlinedButton.icon(
          key: key,
          onPressed: onPressed,
          icon: const Icon(Icons.open_in_new, size: 14),
          label: Text(label),
          style: OutlinedButton.styleFrom(foregroundColor: Colors.white, side: const BorderSide(color: _border)),
        ),
      );

  Widget _serviceCard(String title, IconData icon, _Status status, String key, List<Widget> body) => Container(
        key: ValueKey('hub_card_$key'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: _card, borderRadius: BorderRadius.circular(10), border: Border.all(color: _border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, color: _muted, size: 18),
            const SizedBox(width: 8),
            Expanded(child: Text(title, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14))),
            _pill(status, ValueKey('hub_status_$key')),
          ]),
          ...body,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final base = widget.apiService.baseUrl;
    final tsHost = _cfg('TILLPOST_TAILSCALE_HOST');
    final tsIp = _cfg('TILLPOST_TAILSCALE_IP');
    final companion = _cfg('TILLPOST_ROLE') == 'companion';
    final cards = [
      _serviceCard('Core Backend (ERPNext)', Icons.dns, _backend, 'backend', [
        _copyRow('Server', base),
        _copyRow('POS app', appBuild > 0 ? '$appVersion (build $appBuild)' : 'developer build'),
        _copyRow('Username', 'Administrator'),
        if (widget.backendDetails != null) Padding(padding: const EdgeInsets.only(top: 12), child: widget.backendDetails!),
        _action('Open Desk', () => _open('$base/app'), const ValueKey('hub_open_backend')),
      ]),
      if (!companion) _serviceCard('n8n Automation Engine', Icons.account_tree_outlined, _n8n, 'n8n', [
        _copyRow('URL', _n8nUrl),
        _action('Open Workflows', () => _open(_n8nUrl), const ValueKey('hub_open_n8n')),
      ]),
      if (!companion) _serviceCard('WAHA WhatsApp Gateway', Icons.chat_outlined, _waha, 'waha', [
        _copyRow('URL', _wahaUrl),
        if (_waha.label == 'SCAN_QR')
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('Open the dashboard and scan the QR with the shop WhatsApp.', style: TextStyle(color: Color(0xFFF59E0B), fontSize: 12)),
          ),
        _action('Open Dashboard', () => _open('$_wahaUrl/dashboard'), const ValueKey('hub_open_waha')),
      ]),
      if (!companion) _serviceCard('SMS Sender Phone (receipts)', Icons.sms_outlined, _sms, 'sms', [
        _copyRow('Phone API', _smsUrl),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'GP 108 phone running "SMS Gateway for Android" (Local Server). Customers without WhatsApp get receipts from it.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ),
      ]),
      _serviceCard('Payment Listener (shop SIM)', Icons.mark_email_unread_outlined, _listenerStatus, 'listener', [
        _copyRow('Webhook URL', _cfg('TILLPOST_SMS_WEBHOOK_URL')),
        _copyRow('Signing key', _cfg('SMS_WEBHOOK_SIGNING_KEY'), secret: true, key: const ValueKey('hub_sms_key')),
        _copyRow('Shop SIM', _cfg('SMS_PAYMENT_SIM')),
        _copyRow('Template', listenerTemplate),
        ValueListenableBuilder<String?>(
          valueListenable: LanScannerServer.instance.lastSmsResult,
          builder: (context, last, _) => _copyRow('Last SMS', last ?? 'none since the POS started'),
        ),
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'On the payment-SIM phone: "Incoming SMS Gateway Webhook" → one rule PER COUNTER (shop PC and fair laptop), '
            'each with sender regex (?i)^(bkash|nagad|pubali), that counter\'s Webhook URL, this template, '
            'and "Sign with HMAC-SHA-256" using the key.',
            style: TextStyle(color: _muted, fontSize: 12),
          ),
        ),
      ]),
      _serviceCard(
        'Tailscale Node',
        Icons.vpn_lock,
        tsHost.isNotEmpty || tsIp.isNotEmpty ? const _Status(_Health.up, 'Configured') : const _Status(_Health.warn, 'Not set up'),
        'tailscale',
        [
          _copyRow('MagicDNS', tsHost),
          _copyRow('IP', tsIp),
        ],
      ),
    ];
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth < 900) {
        return Column(children: [for (final c in cards) Padding(padding: const EdgeInsets.only(bottom: 12), child: c)]);
      }
      // Pairs share one height per row; an odd last card keeps half width.
      return Column(children: [
        for (var i = 0; i < cards.length; i += 2)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Expanded(child: cards[i]),
                const SizedBox(width: 12),
                Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox.shrink()),
              ]),
            ),
          ),
      ]);
    });
  }
}

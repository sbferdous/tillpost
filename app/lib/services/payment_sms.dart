import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'payment_alert_notifier.dart';

/// Settings for payment SMS forwarded by the listener phone ("Incoming SMS Gateway Webhook" app).
/// Every counter (shop PC and companion laptops) gets the same values from /etc/tillpost/env.
class PaymentSmsConfig {
  final String signingKey;

  /// The shop SIM's label as the app reports it (`%sim%`). The owner's personal SIM also gets "bKash" SMS.
  final String shopSim;
  final List<String> trustedSenders;

  const PaymentSmsConfig({required this.signingKey, required this.shopSim, required this.trustedSenders});

  factory PaymentSmsConfig.fromEnv(Map<String, String> env) => PaymentSmsConfig(
        signingKey: env['SMS_WEBHOOK_SIGNING_KEY']?.trim() ?? '',
        shopSim: env['SMS_PAYMENT_SIM']?.trim() ?? '',
        // shortcut: sender IDs not yet confirmed against real SMS from each bank; override via SMS_TRUSTED_SENDERS.
        trustedSenders: (env['SMS_TRUSTED_SENDERS']?.trim().isNotEmpty == true ? env['SMS_TRUSTED_SENDERS']! : 'bKash,NAGAD,PubaliBank,PUBALI')
            .split(',')
            .map((s) => s.trim().toLowerCase())
            .where((s) => s.isNotEmpty)
            .toList(),
      );
}

/// Outcome of one forwarded SMS: [status] is the HTTP status to answer with.
class PaymentSmsResult {
  final int status;
  final PaymentAlert? alert;
  final String reason;
  const PaymentSmsResult(this.status, this.reason, [this.alert]);
}

/// Template the listener app must send (shown in Settings → System Diagnostics):
///   {"from":"%from%","text":"%text%","sim":"%sim%","receivedStamp":%receivedStamp%}
/// with "Sign with HMAC-SHA-256" on (X-Signature = hex HMAC-SHA256 of the raw body).
PaymentSmsResult handleSignedSms(String raw, String? signature, PaymentSmsConfig cfg, {DateTime? now}) {
  if (cfg.signingKey.isEmpty) return const PaymentSmsResult(503, 'SMS_WEBHOOK_SIGNING_KEY is not set on this counter');
  final expected = Hmac(sha256, utf8.encode(cfg.signingKey)).convert(utf8.encode(raw)).toString();
  if (!_constantTimeEquals(expected, (signature ?? '').trim().toLowerCase())) {
    return const PaymentSmsResult(401, 'bad signature');
  }

  final Map<String, dynamic> body;
  try {
    body = jsonDecode(raw) as Map<String, dynamic>;
  } catch (_) {
    return const PaymentSmsResult(400, 'body is not the JSON template');
  }
  final t = now ?? DateTime.now();
  final stamp = body['receivedStamp'] is num ? (body['receivedStamp'] as num).toInt() : int.tryParse('${body['receivedStamp']}');
  // The app retries failed deliveries, so allow some delay; a replayed old SMS must not match a new sale.
  if (stamp == null || (t.millisecondsSinceEpoch - stamp).abs() > 15 * 60 * 1000) {
    return const PaymentSmsResult(200, 'dropped: older than 15 minutes');
  }
  final sim = '${body['sim'] ?? ''}';
  if (cfg.shopSim.isEmpty) return PaymentSmsResult(200, 'dropped: shop SIM not set (this SMS arrived on sim "$sim")');
  if (_simKey(sim) != _simKey(cfg.shopSim)) return PaymentSmsResult(200, 'dropped: personal SIM ("$sim")');

  final alert = parsePaymentSms('${body['text'] ?? ''}', '${body['from'] ?? ''}',
      trusted: cfg.trustedSenders, messageId: stamp.toString(), now: t);
  return alert == null
      ? const PaymentSmsResult(200, 'dropped: not an incoming payment from a trusted sender')
      : PaymentSmsResult(200, 'accepted ${alert.channel} Tk ${alert.amount.toStringAsFixed(0)} ${alert.trxId}', alert);
}

/// Parses incoming-money SMS (received / cash in / credited); outgoing ones return null.
PaymentAlert? parsePaymentSms(String text, String senderId,
    {required List<String> trusted, String? messageId, DateTime? now}) {
  final s = senderId.trim().toLowerCase();
  if (!trusted.contains(s)) return null; // anyone can text the phone a fake "received Tk" message
  String? pick(RegExp re) => re.firstMatch(text)?.group(1);
  double num(String v) => double.parse(v.replaceAll(',', ''));
  PaymentAlert? alert(String? amount, String? trx, String channel, String? sender) =>
      amount != null && trx != null && num(amount) > 0
          ? PaymentAlert(amount: num(amount), trxId: trx.toUpperCase(), channel: channel, sender: sender, receivedAt: now)
          : null;
  RegExp re(String p) => RegExp(p, caseSensitive: false);
  const amt = r'([\d,]+(?:\.\d{1,2})?)';
  const phone = r'(\+?(?:88)?01\d{9})';

  if (s.contains('bkash')) {
    if (!re(r'received|cash\s*in').hasMatch(text)) return null;
    return alert(pick(re('(?:received|cash\\s*in|payment)[^0-9]*?Tk\\.?\\s*$amt')), pick(re(r'TrxID\s*:?\s*([A-Z0-9]{6,20})')),
        'bKash', pick(re('from\\s*:?\\s*$phone')));
  }
  if (s.contains('nagad')) {
    if (!re(r'received|cash\s*in').hasMatch(text)) return null;
    return alert(pick(re('Amount\\s*:?\\s*Tk\\.?\\s*$amt')) ?? pick(re('received[^0-9]*?Tk\\.?\\s*$amt')),
        pick(re(r'(?:TxnID|TrxID|Txn\.?\s*ID)\s*:?\s*([A-Z0-9]{6,20})')), 'Nagad', pick(re('(?:Sender|from)\\s*:?\\s*$phone')));
  }
  if (s.contains('pubali')) {
    if (!re('credited').hasMatch(text)) return null;
    final amount = pick(re('credited\\s*(?:by|with|for)?\\s*(?:BDT|Tk)\\.?\\s*$amt')) ??
        pick(re('(?:BDT|Tk)\\.?\\s*$amt\\s*(?:has been\\s*)?credited'));
    final ref = pick(re(r'(?:Ref(?:erence)?|TrxID|Txn\s*ID)\s*(?:No\.?)?\s*:?\s*([A-Z0-9][A-Z0-9-]{3,30})'));
    return alert(amount, ref ?? (messageId == null ? null : 'PBL-$messageId'), 'Pubali Bank', null);
  }
  return null;
}

String _simKey(String v) => v.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

bool _constantTimeEquals(String a, String b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
  }
  return diff == 0;
}

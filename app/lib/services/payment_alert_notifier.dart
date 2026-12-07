import 'package:flutter/foundation.dart';

/// One incoming MFS / card payment notification (e.g. forwarded bKash merchant SMS).
class PaymentAlert {
  final double amount;
  final String trxId;
  final String channel;
  final String? sender;
  final DateTime receivedAt;

  PaymentAlert({required this.amount, required this.trxId, required this.channel, this.sender, DateTime? receivedAt})
      : receivedAt = receivedAt ?? DateTime.now();

  /// Validates an untrusted `/api/payment-notify` body; returns null when unusable.
  static PaymentAlert? tryParse(Map<String, dynamic> json, {DateTime? now}) {
    final amount = (json['amount'] is num) ? (json['amount'] as num).toDouble() : double.tryParse('${json['amount']}');
    final trx = json['trx_id']?.toString().trim() ?? '';
    final channel = json['channel']?.toString().trim() ?? '';
    if (amount == null || !amount.isFinite || amount <= 0 || trx.isEmpty || trx.length > 64 || channel.length > 32) {
      return null;
    }
    final sender = json['sender']?.toString().trim();
    return PaymentAlert(
      amount: amount,
      trxId: trx,
      channel: channel,
      sender: (sender == null || sender.isEmpty) ? null : sender,
      receivedAt: now,
    );
  }
}

/// Global inbox of recent payment alerts. Each alert can complete at most one sale.
class PaymentAlertNotifier extends ChangeNotifier {
  static final PaymentAlertNotifier instance = PaymentAlertNotifier();

  static const Duration matchWindow = Duration(seconds: 300);

  final List<PaymentAlert> _alerts = [];
  final Set<String> _claimed = {};

  List<PaymentAlert> get alerts => List.unmodifiable(_alerts);

  /// Adds [alert]; returns false for a repeated TrxID (forwarders retry).
  bool add(PaymentAlert alert) {
    _prune(alert.receivedAt);
    if (_alerts.any((a) => a.trxId == alert.trxId)) return false;
    _alerts.add(alert);
    notifyListeners();
    return true;
  }

  /// Claims the oldest unclaimed alert for exactly [amount] received within ±[matchWindow] of [now].
  /// A non-empty alert channel must match [channel] (bKash alert never completes a Nagad sale).
  PaymentAlert? claimMatch(double amount, {required String channel, DateTime? now}) {
    final t = now ?? DateTime.now();
    for (final a in _alerts) {
      if (_claimed.contains(a.trxId)) continue;
      if ((a.amount - amount).abs() >= 0.01) continue;
      if (a.receivedAt.difference(t).abs() > matchWindow) continue;
      if (a.channel.isNotEmpty && _norm(a.channel) != _norm(channel)) continue;
      _claimed.add(a.trxId);
      return a;
    }
    return null;
  }

  /// Puts a claimed alert back, e.g. the cashier closed the tender before it auto-submitted.
  void release(PaymentAlert alert) => _claimed.remove(alert.trxId);

  @visibleForTesting
  void clear() {
    _alerts.clear();
    _claimed.clear();
  }

  void _prune(DateTime now) {
    _alerts.removeWhere((a) {
      final stale = now.difference(a.receivedAt) > const Duration(hours: 1);
      if (stale) _claimed.remove(a.trxId);
      return stale;
    });
  }

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../models/offline_sale_item.dart';
import 'offline_queue_service.dart';
import 'pos_api_service.dart';
import 'receipt_webhook.dart';
import 'app_home.dart';
import 'stock_outbox.dart';

/// Receipts waiting to reach n8n. Saved to disk so a dropped hotspot, a restart or a power cut
/// doesn't lose them; an item leaves only when n8n confirms WhatsApp/SMS went out.
/// A receipt for an offline sale waits until that sale reaches the server, then goes out with
/// the real invoice number.
class ReceiptOutbox extends ChangeNotifier {
  static ReceiptOutbox? _instance;
  static ReceiptOutbox get instance => _instance ??= ReceiptOutbox();
  static void setInstance(ReceiptOutbox o) => _instance = o;

  ReceiptOutbox({File? storageFile, Future<bool> Function(Map<String, dynamic>)? send, OfflineQueueService? sales})
      : _file = storageFile,
        _send = send ?? dispatchReceiptWebhook,
        _salesQueue = sales;

  final File? _file;
  final Future<bool> Function(Map<String, dynamic>) _send;
  final OfflineQueueService? _salesQueue;
  final List<Map<String, dynamic>> _items = [];
  bool _loaded = false;
  bool _busy = false;

  // shortcut: undeliverable receipts are dropped after a week; add a "failed receipts" list if that ever matters.
  static const maxAge = Duration(days: 7);

  OfflineQueueService get _queue => _salesQueue ?? OfflineQueueService.instance;

  int get waitingCount {
    _load();
    return _items.length;
  }

  File get _path {
    if (_file != null) return _file;
    final dir = Platform.isAndroid ? Directory.systemTemp.parent : Directory('$tillpostHome/.tillpost');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}/receipt_outbox.json');
  }

  void _load() {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = _path;
      if (!f.existsSync()) return;
      final data = jsonDecode(f.readAsStringSync());
      if (data is List) _items.addAll(data.whereType<Map>().map((m) => Map<String, dynamic>.from(m)));
    } catch (e) {
      debugPrint('[ReceiptOutbox] load failed: $e');
    }
  }

  void _save() {
    try {
      File('${_path.path}.tmp')
        ..writeAsStringSync(jsonEncode(_items), flush: true)
        ..renameSync(_path.path);
    } catch (e) {
      debugPrint('[ReceiptOutbox] save failed: $e');
    }
    notifyListeners();
  }

  /// [waitForSale]: the offline sale's client_tx_id; the receipt is held until that sale is synced.
  void add(Map<String, dynamic> payload, {String? waitForSale}) {
    _load();
    _items.add({
      'payload': payload,
      'wait_for_sale': ?waitForSale,
      'added': DateTime.now().toIso8601String(),
    });
    _save();
  }

  /// Sends what can go now. Stops at the first failure (n8n or the route to it is likely down) and moves
  /// that receipt to the back, so one bad receipt can't hold up the rest.
  Future<void> flush() async {
    _load();
    if (_busy || _items.isEmpty) return;
    _busy = true;
    var changed = false;
    try {
      final now = DateTime.now();
      _items.removeWhere((i) {
        final old = now.difference(DateTime.tryParse('${i['added']}') ?? now) > maxAge;
        if (old) changed = true;
        return old;
      });
      for (final item in List.of(_items)) {
        final payload = Map<String, dynamic>.from(item['payload'] as Map);
        final txId = item['wait_for_sale']?.toString();
        if (txId != null) {
          final sale = _queue.allItems.where((s) => s.clientTxId == txId).firstOrNull;
          if (sale != null && sale.status != SyncStatus.synced) continue; // not on the server yet
          if (sale?.serverInvoiceId case final inv?) payload['invoice_id'] = inv;
        }
        if (!await _send(payload)) {
          _items
            ..remove(item)
            ..add(item);
          changed = true;
          break;
        }
        _items.remove(item);
        changed = true;
      }
    } finally {
      _busy = false;
      if (changed) _save();
    }
  }
}

/// Counters: every minute and whenever the server comes back, push offline sales up, then send waiting receipts.
Timer startBackgroundSending(PosApiService api, {Duration every = const Duration(minutes: 1)}) {
  var running = false;
  Future<void> tick() async {
    if (running) return;
    running = true;
    try {
      final queue = OfflineQueueService.instance..initializeSync();
      if (api.link.value != BackendLink.offline && queue.pendingCount > 0 && !queue.isSyncing) {
        await queue.syncPendingSales(api);
      }
      await ReceiptOutbox.instance.flush();
      if (api.link.value != BackendLink.offline) await StockOutbox.instance.flush(api);
    } catch (e) {
      debugPrint('[BackgroundSending] $e');
    } finally {
      running = false;
    }
  }

  var last = api.link.value;
  api.link.addListener(() {
    final now = api.link.value;
    if (last == BackendLink.offline && now != BackendLink.offline) unawaited(tick());
    last = now;
  });
  unawaited(tick());
  return Timer.periodic(every, (_) => tick());
}

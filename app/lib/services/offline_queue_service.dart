// Copyright (c) 2026, Tillpost and contributors
// For license information, please see license.txt

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import '../models/offline_sale_item.dart';
import 'catalog_store.dart';
import 'pos_api_service.dart';
import 'app_home.dart';

class SyncBatchResult {
  final int totalSent;
  final int newlySynced;
  final int duplicateCount;
  final int failedCount;
  final String message;
  final List<Map<String, dynamic>> results;

  const SyncBatchResult({
    required this.totalSent,
    required this.newlySynced,
    required this.duplicateCount,
    required this.failedCount,
    required this.message,
    required this.results,
  });

  factory SyncBatchResult.empty() => const SyncBatchResult(
        totalSent: 0,
        newlySynced: 0,
        duplicateCount: 0,
        failedCount: 0,
        message: 'No pending sales to sync.',
        results: [],
      );
}

class OfflineQueueService extends ChangeNotifier {
  static OfflineQueueService? _instance;
  static OfflineQueueService get instance => _instance ??= OfflineQueueService();
  static void setInstance(OfflineQueueService svc) => _instance = svc;
  static void resetInstance() => _instance = null;

  final File? _customFile;
  final List<OfflineSaleItem> _queue = [];
  bool _isInitialized = false;
  bool _isSyncing = false;

  OfflineQueueService({File? storageFile}) : _customFile = storageFile;

  List<OfflineSaleItem> get allItems => List.unmodifiable(_queue);

  List<OfflineSaleItem> get pendingItems => _queue
      .where((s) =>
          s.status == SyncStatus.pendingSync ||
          s.status == SyncStatus.failedRetryable ||
          s.status == SyncStatus.syncing)
      .toList();

  int get pendingCount => _queue
      .where((s) =>
          s.status == SyncStatus.pendingSync ||
          s.status == SyncStatus.failedRetryable)
      .length;

  int get attentionCount =>
      _queue.where((s) => s.status == SyncStatus.failedRequiresAttention).length;

  bool get isSyncing => _isSyncing;
  bool get isInitialized => _isInitialized;

  static String generateTxId() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final ss = now.second.toString().padLeft(2, '0');
    final rnd = (Random().nextInt(9000) + 1000).toString();
    return 'FERI-OFF-$y$m$d-$hh$mm$ss-$rnd';
  }

  File _resolveStorageFile() {
    if (_customFile != null) return _customFile;
    // phones: the app's own data folder (HOME is not set on Android, so sales would never be written)
    final tillpostDir =
        Platform.isAndroid ? Directory.systemTemp.parent : Directory('$tillpostHome/.tillpost');
    if (!tillpostDir.existsSync()) {
      try {
        tillpostDir.createSync(recursive: true);
      } catch (_) {}
    }
    return File('${tillpostDir.path}/offline_sales_queue.json');
  }

  void initializeSync() {
    if (_isInitialized) return;
    _isInitialized = true;
    try {
      final file = _resolveStorageFile();
      if (file.existsSync()) {
        final content = file.readAsStringSync();
        if (content.trim().isNotEmpty) {
          final dynamic decoded = jsonDecode(content);
          if (decoded is List) {
            _queue.clear();
            for (final item in decoded) {
              if (item is Map<String, dynamic>) {
                final sale = OfflineSaleItem.fromJson(item);
                // the app stopped mid-send: the server's dedupe makes sending it again safe
                if (sale.status == SyncStatus.syncing) sale.status = SyncStatus.failedRetryable;
                _queue.add(sale);
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[OfflineQueueService] Warning during load: $e');
    }
  }

  Future<void> initialize() async {
    initializeSync();
  }

  void _persistToDisk() {
    try {
      final file = _resolveStorageFile();
      final data = _queue.map((s) => s.toJson()).toList();
      final tmp = File('${file.path}.tmp')..writeAsStringSync(jsonEncode(data), flush: true);
      tmp.renameSync(file.path); // a crash mid-write never leaves a half file (that would lose every queued sale)
    } catch (e) {
      debugPrint('[OfflineQueueService] Failed to persist offline queue: $e');
    }
  }

  /// Record an offline sale into the local write-ahead queue
  Future<OfflineSaleItem> enqueueOfflineSale({
    required Map<String, dynamic> payload,
    required double totalAmount,
    required double paidAmount,
    required double changeAmount,
    String? cashierName,
    String? customerName,
    int itemCount = 1,
  }) async {
    await initialize();

    final txId = (payload['client_tx_id']?.toString().isNotEmpty ?? false)
        ? payload['client_tx_id'].toString()
        : generateTxId();

    final enrichedPayload = Map<String, dynamic>.from(payload);
    enrichedPayload['client_tx_id'] = txId;
    enrichedPayload['posting_date'] ??= DateTime.now().toIso8601String().substring(0, 10);
    enrichedPayload['posting_time'] ??= DateTime.now().toIso8601String().substring(11, 19);

    final item = OfflineSaleItem(
      clientTxId: txId,
      createdAt: DateTime.now(),
      payload: enrichedPayload,
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      cashierName: cashierName,
      customerName: customerName,
      itemCount: itemCount,
      status: SyncStatus.pendingSync,
    );

    _queue.insert(0, item);
    _persistToDisk();
    CatalogStore.instance.applySale(enrichedPayload);
    notifyListeners();
    return item;
  }

  /// Pieces inside sales the server has not taken yet: the catalog refresh must keep them out of stock.
  Set<String> get unsyncedPieces => {
        for (final s in _queue.where((s) => s.status != SyncStatus.synced)) ...((s.payload['pieces'] as List? ?? []).map((p) => p.toString())),
      };

  /// Record a successfully completed online sale directly as Synced
  Future<OfflineSaleItem> recordOnlineSale({
    required String serverInvoiceId,
    required Map<String, dynamic> payload,
    required double totalAmount,
    required double paidAmount,
    required double changeAmount,
    String? clientTxId,
    String? cashierName,
    String? customerName,
    int itemCount = 1,
  }) async {
    await initialize();

    final txId = clientTxId ?? generateTxId();
    final item = OfflineSaleItem(
      clientTxId: txId,
      createdAt: DateTime.now(),
      payload: payload,
      totalAmount: totalAmount,
      paidAmount: paidAmount,
      changeAmount: changeAmount,
      cashierName: cashierName,
      customerName: customerName,
      itemCount: itemCount,
      status: SyncStatus.synced,
      serverInvoiceId: serverInvoiceId,
      syncedAt: DateTime.now(),
    );

    _queue.insert(0, item);
    _persistToDisk();
    notifyListeners();
    return item;
  }

  /// Dual-Layer Local Stock Formula:
  /// effective_stock = cached_server_stock - pending_offline_qty
  Map<String, double> getPendingOfflineQuantities() {
    final map = <String, double>{};
    for (final sale in _queue) {
      if (sale.status == SyncStatus.pendingSync ||
          sale.status == SyncStatus.syncing ||
          sale.status == SyncStatus.failedRetryable) {
        final items = sale.payload['items'];
        if (items is List) {
          for (final raw in items) {
            if (raw is Map) {
              final code = raw['item_code']?.toString();
              final qty = (raw['qty'] as num?)?.toDouble() ?? 1.0;
              if (code != null && code.isNotEmpty) {
                map[code] = (map[code] ?? 0.0) + qty;
              }
            }
          }
        }
      }
    }
    return map;
  }

  double calculateEffectiveStock(String itemCode, double cachedServerStock) {
    final pending = getPendingOfflineQuantities()[itemCode] ?? 0.0;
    final effective = cachedServerStock - pending;
    return effective < 0.0 ? 0.0 : effective;
  }

  /// Synchronize all pending sales to the server with per-transaction isolation
  Future<SyncBatchResult> syncPendingSales(PosApiService apiService) async {
    await initialize();
    if (_isSyncing) return SyncBatchResult.empty(); // reconnect and the timer can fire together: one send at a time

    final toSync = _queue
        .where((s) =>
            s.status == SyncStatus.pendingSync ||
            s.status == SyncStatus.failedRetryable)
        .toList();

    if (toSync.isEmpty) {
      return SyncBatchResult.empty();
    }

    _isSyncing = true;
    for (final s in toSync) {
      s.status = SyncStatus.syncing;
    }
    notifyListeners();

    try {
      final payloads = toSync.map((s) => s.payload).toList();
      final res = await apiService.syncOfflineSales(payloads);

      final resultsList = (res['results'] as List?)?.cast<Map<String, dynamic>>() ?? [];
      int newlySynced = 0;
      int duplicates = 0;
      int failed = 0;

      for (final result in resultsList) {
        final txId = result['client_tx_id']?.toString();
        final queueItem = _queue.where((s) => s.clientTxId == txId).firstOrNull;
        if (queueItem == null) continue;

        if (result['status'] == 'synced') {
          queueItem.status = SyncStatus.synced;
          queueItem.serverInvoiceId = result['invoice_id']?.toString();
          queueItem.syncedAt = DateTime.now();
          queueItem.lastError = null;
          if (result['is_duplicate'] == true) {
            duplicates++;
          } else {
            newlySynced++;
          }
        } else {
          failed++;
          queueItem.retryCount++;
          queueItem.lastError = result['error']?.toString();
          // Distinguish transient network failure vs unrecoverable data constraint
          final errLower = (queueItem.lastError ?? '').toLowerCase();
          if (errLower.contains('does not exist') || errLower.contains('disabled')) {
            queueItem.status = SyncStatus.failedRequiresAttention;
          } else {
            queueItem.status = SyncStatus.failedRetryable;
          }
        }
      }

      _persistToDisk();

      return SyncBatchResult(
        totalSent: toSync.length,
        newlySynced: newlySynced,
        duplicateCount: duplicates,
        failedCount: failed,
        message: res['message']?.toString() ?? 'Sync completed.',
        results: resultsList,
      );
    } catch (e) {
      // Complete network failure: mark back as failedRetryable
      for (final s in toSync) {
        s.status = SyncStatus.failedRetryable;
        s.lastError = e.toString();
      }
      _persistToDisk();
      return SyncBatchResult(
        totalSent: toSync.length,
        newlySynced: 0,
        duplicateCount: 0,
        failedCount: toSync.length,
        message: 'Network error during sync: $e',
        results: [],
      );
    } finally {
      // anything the server's answer left out goes back to retry instead of staying "syncing" forever
      for (final s in toSync.where((s) => s.status == SyncStatus.syncing)) {
        s.status = SyncStatus.failedRetryable;
      }
      _persistToDisk();
      _isSyncing = false;
      notifyListeners();
    }
  }

  /// Remove old synced entries (e.g. older than 7 days)
  Future<void> pruneOldSyncedSales({Duration age = const Duration(days: 7)}) async {
    final cutoff = DateTime.now().subtract(age);
    _queue.removeWhere((s) =>
        s.status == SyncStatus.synced &&
        s.syncedAt != null &&
        s.syncedAt!.isBefore(cutoff));
    _persistToDisk();
    notifyListeners();
  }

  /// Clear all synced entries from the local queue log
  Future<void> clearSynced() async {
    _queue.removeWhere((s) => s.status == SyncStatus.synced);
    _persistToDisk();
    notifyListeners();
  }

  /// Clear the entire queue (for testing)
  Future<void> clearAll() async {
    _queue.clear();
    _persistToDisk();
    notifyListeners();
  }
}

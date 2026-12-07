import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'app_home.dart';
import 'catalog_store.dart';
import 'pos_api_service.dart';

/// Stock edits made while the shop was out of reach (owner, 3 Dec 2026: "usable offline"). Each keeps one
/// client_tx_id; the background sender (receipt_outbox.dart) sends them in order when the shop answers again,
/// and the server books an id only once (tillpost/api/stock.py).
class StockOutbox extends ChangeNotifier {
  static StockOutbox? _instance;
  static StockOutbox get instance => _instance ??= StockOutbox(File(
      '${Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost'}/stock_outbox.json'));
  @visibleForTesting
  static set instance(StockOutbox o) => _instance = o;

  final File file;
  StockOutbox(this.file);

  List<Map<String, dynamic>>? _items;
  List<Map<String, dynamic>> get items => _items ??= _read();
  int get pending => items.length;
  bool _busy = false;

  List<Map<String, dynamic>> _read() {
    try {
      return [for (final e in jsonDecode(file.readAsStringSync()) as List) Map<String, dynamic>.from(e as Map)];
    } catch (_) {
      return [];
    }
  }

  void _save() {
    file.parent.createSync(recursive: true);
    final tmp = File('${file.path}.tmp')..writeAsStringSync(jsonEncode(items), flush: true);
    tmp.renameSync(file.path);
    notifyListeners();
  }

  static String newTxId() => 'phone-stock-${DateTime.now().microsecondsSinceEpoch}';

  /// Save now or, with the shop out of reach, keep it on the phone. True = saved on the shop server.
  /// A refusal from the server (bad item, …) is thrown as [PosApiException] and nothing is kept.
  Future<bool> send(PosApiService api, {required String purpose, required List<Map<String, dynamic>> lines, String? remarks}) async {
    final entry = {'tx': newTxId(), 'purpose': purpose, 'items': lines, 'remarks': ?remarks, 'at': DateTime.now().toIso8601String()};
    try {
      await _post(api, entry);
      return true;
    } on PosApiException {
      rethrow;
    } catch (_) {
      items.add(entry);
      _save();
      // the phone's own copy shows the new count at once
      CatalogStore.instance.addStock({
        for (final l in lines) '${l['item_code']}': ((l['qty'] as num?) ?? 0).toDouble() * (purpose == 'Material Issue' ? -1 : 1),
      });
      return false;
    }
  }

  Future<void> _post(PosApiService api, Map<String, dynamic> e) => api
      .createStockEntry(purpose: '${e['purpose']}', items: (e['items'] as List).cast<Map<String, dynamic>>(), remarks: e['remarks'] as String?, clientTxId: '${e['tx']}')
      .timeout(const Duration(seconds: 20));

  /// Send what waits, oldest first; stops at the first one the network fails (tries again later).
  Future<void> flush(PosApiService api) async {
    if (_busy || items.isEmpty) return;
    _busy = true;
    try {
      while (items.isNotEmpty) {
        final e = items.first;
        try {
          await _post(api, e);
        } on PosApiException catch (err) {
          // the server refused it (product deleted, …): set aside with the reason, never lost silently
          _failed.add({...e, 'error': err.message});
          debugPrint('[StockOutbox] refused ${e['tx']}: ${err.message}');
        } catch (_) {
          break; // still offline: try again on the next round
        }
        items.removeAt(0);
        _save();
      }
    } finally {
      _busy = false;
    }
  }

  final List<Map<String, dynamic>> _failed = [];

  /// Refused by the server since the app started (with 'error').
  List<Map<String, dynamic>> get failed => List.unmodifiable(_failed);
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'pos_api_service.dart';
import 'app_home.dart';

/// One photo waiting on this phone until the shop server has it.
class QueuedShot {
  final String shotId, itemCode, productName, kind, look;
  final DateTime takenAt;
  final String path; // the JPEG on this phone
  String error;
  QueuedShot({
    required this.shotId,
    required this.itemCode,
    required this.productName,
    required this.kind,
    required this.look,
    required this.takenAt,
    required this.path,
    this.error = '',
  });

  Map<String, dynamic> toJson() =>
      {'shot_id': shotId, 'item_code': itemCode, 'product_name': productName, 'kind': kind, 'look': look, 'taken_at': takenAt.toIso8601String()};

  static QueuedShot fromJson(Map<String, dynamic> j, String path) => QueuedShot(
        shotId: '${j['shot_id']}',
        itemCode: '${j['item_code']}',
        productName: '${j['product_name'] ?? ''}',
        kind: '${j['kind'] ?? 'whole'}',
        look: '${j['look'] ?? ''}',
        takenAt: DateTime.tryParse('${j['taken_at']}') ?? DateTime.now(),
        path: path,
      );
}

/// Tillpost Studios photos are kept on the phone (one .jpg + one .json each) and sent one by one; a photo is
/// removed from the phone only after the shop server accepted it. Works with no signal and survives the app closing.
class StudioQueue {
  StudioQueue(this.dir);

  static final StudioQueue instance = StudioQueue(Directory(
      '${Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost'}/studio_queue'));

  final Directory dir;

  /// Photos still on the phone. Screens listen to show "3 photos waiting to send".
  final ValueNotifier<List<QueuedShot>> waiting = ValueNotifier(const []);
  bool _sending = false;
  Timer? _timer;

  static String newShotId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// Keep the camera's file [from] for [itemCode]: moved when it is the camera's own temporary file, copied when
  /// [keepSource] (a photo picked from the user's gallery stays where it is).
  Future<QueuedShot> add(File from,
      {required String itemCode, required String productName, String kind = 'whole', String look = '', bool keepSource = false}) async {
    await dir.create(recursive: true);
    final id = newShotId();
    final jpg = File('${dir.path}/$id.jpg');
    if (keepSource) {
      await from.copy(jpg.path);
    } else {
      try {
        await from.rename(jpg.path);
      } on FileSystemException {
        await from.copy(jpg.path);
        await from.delete().catchError((_) => from);
      }
    }
    final shot = QueuedShot(shotId: id, itemCode: itemCode, productName: productName, kind: kind, look: look, takenAt: DateTime.now(), path: jpg.path);
    final meta = File('${dir.path}/$id.json');
    await File('${meta.path}.part').writeAsString(jsonEncode(shot.toJson()));
    await File('${meta.path}.part').rename(meta.path); // the .json appears only once the photo is fully there
    await load();
    return shot;
  }

  Future<List<QueuedShot>> load() async {
    final out = <QueuedShot>[];
    if (await dir.exists()) {
      await for (final f in dir.list()) {
        if (f is! File || !f.path.endsWith('.json')) continue;
        final jpg = f.path.replaceAll(RegExp(r'\.json$'), '.jpg');
        try {
          final shot = QueuedShot.fromJson(jsonDecode(await f.readAsString()) as Map<String, dynamic>, jpg);
          final old = waiting.value.where((s) => s.shotId == shot.shotId);
          if (old.isNotEmpty) shot.error = old.first.error;
          if (await File(jpg).exists()) out.add(shot);
        } catch (_) {/* a half-written file: ignored until it is complete */}
      }
    }
    out.sort((a, b) => a.takenAt.compareTo(b.takenAt));
    waiting.value = out;
    return out;
  }

  /// Send everything waiting, oldest first. Returns how many reached the shop server. Never runs twice at once.
  Future<int> sendAll(PosApiService api) async {
    if (_sending) return 0;
    _sending = true;
    var sent = 0;
    try {
      for (final shot in await load()) {
        try {
          final bytes = await File(shot.path).readAsBytes();
          await api.uploadShot(
            shotId: shot.shotId,
            itemCode: shot.itemCode,
            jpeg: bytes,
            sha256: sha256.convert(bytes).toString(),
            kind: shot.kind,
            takenAt: shot.takenAt,
            look: shot.look,
            device: PosApiService.deviceId,
          );
          await File(shot.path).delete().catchError((_) => File(shot.path));
          await File(shot.path.replaceAll(RegExp(r'\.jpg$'), '.json')).delete().catchError((_) => File(shot.path));
          sent++;
        } on PosApiException catch (e) {
          shot.error = e.message;
          // the server refused this photo for a reason that won't change (not a JPEG, product gone): keep it, try the rest
          if ((e.statusCode ?? 0) >= 500 || e.statusCode == 0) break;
        } catch (e) {
          shot.error = 'Not sent yet: no connection to the shop.';
          break; // offline: try again later
        }
      }
    } finally {
      _sending = false;
      await load();
    }
    return sent;
  }

  /// While a Studios screen is open: retry every 30 s.
  void keepSending(PosApiService api) {
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => sendAll(api));
    unawaited(sendAll(api));
  }

  void stopSending() {
    _timer?.cancel();
    _timer = null;
  }

  /// Throw away a photo that will never be sent (the owner's choice).
  Future<void> discard(QueuedShot shot) async {
    for (final p in [shot.path, shot.path.replaceAll(RegExp(r'\.jpg$'), '.json')]) {
      final f = File(p);
      if (await f.exists()) await f.delete();
    }
    await load();
  }
}

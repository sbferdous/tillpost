import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'app_home.dart';

/// What a sticker check has scanned so far. Kept in memory and in a small file next to the pairing file, so leaving
/// the screen (or closing the app) never loses the list: it only goes when the person taps "Start over".
class StickerCheckSession extends ChangeNotifier {
  final File? file;
  StickerCheckSession([this.file]) {
    _load();
  }

  /// The phone's own session (the file sits in the same app data dir as the pairing file).
  static final StickerCheckSession instance = StickerCheckSession(_deviceFile());
  static File _deviceFile() {
    final base = Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost';
    return File('$base/tillpost_sticker_check.json');
  }

  /// Piece number -> product name, in scan order (counted once).
  final Map<String, String> pieces = {};

  /// Old product stickers: item code -> times scanned, and the names to show.
  final Map<String, int> products = {};
  final Map<String, String> productNames = {};

  /// Dead stickers (sold, converted, sent back): "name (number) ...: peel it off".
  final List<String> bad = [];

  /// Code (piece number or item code) -> when it was last scanned: the list shows the latest scan on top.
  final Map<String, int> seen = {};

  /// Codes whose sticker was printed again from this list.
  final Set<String> printed = {};

  /// Every scanned code, latest scan first.
  List<String> get order => [...pieces.keys, ...products.keys]..sort((a, b) => (seen[b] ?? 0).compareTo(seen[a] ?? 0));

  int _tick = 0;
  void _see(String code) => seen[code] = DateTime.now().microsecondsSinceEpoch + (_tick++ % 1000); // same-moment scans keep their order

  /// Scanned again: move it to the top.
  void touch(String code) {
    _see(code);
    _changed();
  }

  void markPrinted(String code) {
    printed.add(code);
    _changed();
  }

  /// Scanned by mistake: off the list.
  void remove(String code) {
    pieces.remove(code);
    products.remove(code);
    productNames.remove(code);
    seen.remove(code);
    printed.remove(code);
    _changed();
  }

  int get checked => pieces.length + products.values.fold(0, (a, b) => a + b);
  bool get isEmpty => checked == 0 && bad.isEmpty;

  void addPiece(String no, String name) {
    pieces[no] = name;
    _see(no);
    _changed();
  }

  void addProduct(String code, String name) {
    products.update(code, (n) => n + 1, ifAbsent: () => 1);
    productNames[code] = name;
    _see(code);
    _changed();
  }

  void addBad(String line) {
    bad.insert(0, line);
    _changed();
  }

  void removeBad(int i) {
    bad.removeAt(i);
    _changed();
  }

  void clear() {
    pieces.clear();
    products.clear();
    productNames.clear();
    bad.clear();
    seen.clear();
    printed.clear();
    _changed();
  }

  void _changed() {
    notifyListeners();
    try {
      file
        ?..parent.createSync(recursive: true)
        ..writeAsStringSync(jsonEncode({'pieces': pieces, 'products': products, 'productNames': productNames, 'bad': bad, 'seen': seen, 'printed': printed.toList()}));
    } catch (_) {} // the list still works in memory
  }

  void _load() {
    try {
      if (file == null || !file!.existsSync()) return;
      final j = jsonDecode(file!.readAsStringSync()) as Map<String, dynamic>;
      pieces.addAll((j['pieces'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v')));
      products.addAll((j['products'] as Map? ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt())));
      productNames.addAll((j['productNames'] as Map? ?? const {}).map((k, v) => MapEntry('$k', '$v')));
      bad.addAll((j['bad'] as List? ?? const []).map((e) => '$e'));
      seen.addAll((j['seen'] as Map? ?? const {}).map((k, v) => MapEntry('$k', (v as num).toInt())));
      printed.addAll((j['printed'] as List? ?? const []).map((e) => '$e'));
      var i = 0; // lists saved before 'seen' existed: keep their scan order
      for (final c in [...pieces.keys, ...products.keys]) {
        seen.putIfAbsent(c, () => ++i);
      }
    } catch (_) {} // a damaged file starts a fresh list
  }
}

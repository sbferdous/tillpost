import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android home-screen Money widget (MoneyWidget.kt). The app hands it ready-made text whenever Money loads;
/// a tap on the widget is picked up with [takeAction] when the app starts or comes back to the front.
class MoneyWidget {
  static const _ch = MethodChannel('tillpost/widget');
  static bool get _on => !kIsWeb && Platform.isAndroid && !Platform.environment.containsKey('FLUTTER_TEST');

  static Future<void> update(Map<String, String> text) async {
    if (!_on) return;
    try {
      await _ch.invokeMethod('update', text);
    } catch (_) {} // a phone without widget support must never break Money
  }

  static Future<bool> masked() async => _on && (await _ch.invokeMethod<bool>('masked').catchError((_) => false) ?? false);

  static Future<void> setMasked(bool v) async {
    if (_on) await _ch.invokeMethod('setMasked', {'masked': v}).catchError((_) => null);
  }

  /// "spent", "received" or "open" once after a widget tap, else null.
  static Future<String?> takeAction() async => _on ? await _ch.invokeMethod<String>('takeAction').catchError((_) => null) : null;

  static bool get supported => _on;
}

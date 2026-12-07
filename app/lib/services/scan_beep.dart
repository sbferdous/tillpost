import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Scanner feedback: a short high beep when the item is found, a low double buzz when it isn't.
/// Android uses its own tone generator; the PC plays a bundled WAV with the system player. No extra packages.
class ScanBeep {
  static const _android = MethodChannel('tillpost/beep');

  /// Tests (and anything without sound) can switch it off.
  static bool enabled = !kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST');

  static Future<void> ok() => _play(true);
  static Future<void> error() => _play(false);

  static Future<void> _play(bool ok) async {
    if (!enabled) return;
    if (Platform.isAndroid) unawaited(ok ? HapticFeedback.lightImpact() : HapticFeedback.heavyImpact()); // felt in a noisy shop
    try {
      if (Platform.isAndroid) {
        await _android.invokeMethod('beep', {'ok': ok});
      } else if (Platform.isLinux) {
        final wav = '${File(Platform.resolvedExecutable).parent.path}/data/flutter_assets/assets/sounds/${ok ? 'scan_ok' : 'scan_error'}.wav';
        // Whichever player this PC has: PipeWire, PulseAudio, then plain ALSA. Fire and forget: never block a scan.
        for (final (cmd, args) in [('pw-play', [wav]), ('paplay', [wav]), ('aplay', ['-q', wav])]) {
          try {
            await Process.start(cmd, args);
            return;
          } on ProcessException {
            continue; // not installed here: try the next player
          }
        }
      } else {
        await SystemSound.play(SystemSoundType.alert);
      }
    } catch (_) {
      // A missing speaker must never stop a sale.
    }
  }
}

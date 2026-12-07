import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'app_home.dart';

/// What happened to a job sent to the printer: how many parts (one per product) the printer accepted, in order, and
/// the reason it stopped, if it did. A part is "accepted" when its last byte went to the printer; the printer may still
/// be printing it, so the caller treats the last accepted part as uncertain after a failure.
class SendResult {
  final int accepted;
  final String? error;
  const SendResult(this.accepted, [this.error]);
  bool get ok => error == null;
}

/// The 58 mm sticker printer (BS Tech MP-58T, in Label mode): USB (/dev/usb/lp0) or Bluetooth (its address, paired once
/// in the system Bluetooth settings; it shows "disconnected" there between prints, which is normal). The shop server
/// makes the printer bytes; this only passes them on. Linux (USB or python3 RFCOMM) and Android (Bluetooth, native
/// channel tillpost/bt_print in BtPrinter.kt: the printer paired once in the phone's Bluetooth settings).
class ThermalPrinter {
  static bool get supported => Platform.isLinux || Platform.isAndroid;
  static const _bt = MethodChannel('tillpost/bt_print');

  /// Where this device keeps its printer choice (Android has no HOME: the app's own folder).
  static String get _dir => Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost';

  /// Tests replace the whole send (no real printer is ever touched by a test).
  @visibleForTesting
  static Future<SendResult> Function(List<Uint8List> parts, void Function(int accepted)? onAccepted)? sendOverride;

  static File get _store => File('$_dir/printer.txt');

  /// This computer's printer: a device path or a Bluetooth address. Empty = none chosen.
  static String get target {
    try {
      return _store.readAsStringSync().trim();
    } catch (_) {
      return '';
    }
  }

  static set target(String t) {
    _store.parent.createSync(recursive: true);
    _store.writeAsStringSync(t);
  }

  static File get _sizeStore => File('$_dir/sticker_size.txt');

  /// The roll last used on this computer ("38x25"), so the chip is right the next time.
  static String get lastSize {
    try {
      return _sizeStore.readAsStringSync().trim();
    } catch (_) {
      return '';
    }
  }

  static set lastSize(String s) {
    try {
      _sizeStore.parent.createSync(recursive: true);
      _sizeStore.writeAsStringSync(s);
    } catch (_) {}
  }

  static final _mac = RegExp(r'^([0-9A-F]{2}:){5}[0-9A-F]{2}$', caseSensitive: false);

  /// Printers this computer can reach: USB printer ports, then paired Bluetooth devices. (value, label)
  static Future<List<(String, String)>> find() async {
    final found = <(String, String)>[];
    if (Platform.isAndroid) {
      // paired devices only (pairing happens in the phone's Bluetooth settings); errors say what to do
      final list = await _bt.invokeListMethod<Map>('paired') ?? const [];
      return [for (final d in list) ('${d['address']}', '${d['name']} (${d['address']})')];
    }
    try {
      for (final f in Directory('/dev/usb').listSync().where((f) => f.path.contains('/lp'))) {
        found.add((f.path, 'USB printer (${f.path})'));
      }
    } catch (_) {}
    try {
      final r = await Process.run('bluetoothctl', ['devices', 'Paired']);
      for (final m in RegExp(r'^Device (\S+) (.+)$', multiLine: true).allMatches('${r.stdout}')) {
        found.add((m[1]!, 'Bluetooth: ${m[2]} (${m[1]})'));
      }
    } catch (_) {}
    return found;
  }

  // RFCOMM channel 1 is where these printers listen. Input is framed: 4 bytes (big-endian length) + that many bytes, one
  // frame per product; after each frame has gone to the printer the script prints "OK <n>" so the app can show live
  // progress and knows exactly where a failure happened. The printer takes about one sticker a second and holds the
  // rest back (flow control), so there is no time limit on the whole job: only 60 s without progress on one chunk
  // (paper out / cover open / printer off). A small send buffer keeps "accepted" close to "printed"; a short wait at the
  // end lets the last bytes leave the radio before the link closes.
  @visibleForTesting
  static const btScript = r'''import socket, struct, sys, time
s = socket.socket(socket.AF_BLUETOOTH, socket.SOCK_STREAM, socket.BTPROTO_RFCOMM)
s.settimeout(20)
try:
    s.connect((sys.argv[1], 1))
except OSError as e:
    print('ERR could not connect: %s' % e, flush=True)
    sys.exit(1)
try:
    s.setsockopt(socket.SOL_SOCKET, socket.SO_SNDBUF, 4096)
except OSError:
    pass
s.settimeout(60)
inp = sys.stdin.buffer
n = 0
while True:
    head = inp.read(4)
    if len(head) < 4:
        break
    data = inp.read(struct.unpack('>I', head)[0])
    sent = 0
    try:
        while sent < len(data):
            s.sendall(data[sent:sent + 4096])
            sent += 4096
    except OSError as e:
        print('ERR the printer stopped taking data (paper out, cover open or printer off?): %s' % e, flush=True)
        sys.exit(2)
    n += 1
    print('OK %d' % n, flush=True)
time.sleep(3)
s.close()
''';

  /// Send the parts (one per product) to this computer's printer, reporting each part the printer accepted.
  static Future<SendResult> sendParts(List<Uint8List> parts, {void Function(int accepted)? onAccepted}) async {
    if (sendOverride != null) return sendOverride!(parts, onAccepted);
    final t = target;
    if (t.isEmpty) {
      return SendResult(0, Platform.isAndroid
          ? 'No printer chosen on this phone: Settings → This phone → Sticker printer.'
          : 'No printer chosen on this computer: Settings → Terminal → Sticker printer.');
    }
    if (Platform.isAndroid) return sendAndroid(t, parts, onAccepted: onAccepted);
    return _mac.hasMatch(t) ? sendBluetooth(t, parts, onAccepted: onAccepted) : _sendUsb(t, parts, onAccepted);
  }

  /// Open the phone's Bluetooth settings (to pair the printer once).
  static Future<void> openBluetoothSettings() => _bt.invokeMethod('settings');

  /// Same contract as the PC's script: one write per product, "accepted" after each, 60 s without progress = stopped.
  @visibleForTesting
  static Future<SendResult> sendAndroid(String mac, List<Uint8List> parts,
      {void Function(int accepted)? onAccepted, MethodChannel? channel}) async {
    final bt = channel ?? _bt;
    var accepted = 0;
    try {
      await bt.invokeMethod('open', {'mac': mac}).timeout(const Duration(seconds: 25));
    } on PlatformException catch (e) {
      return SendResult(0, e.code == 'bt' ? 'Could not reach the printer: is it on, in range and paired? (${e.message})' : '${e.message}');
    } on TimeoutException {
      await bt.invokeMethod('abort').catchError((_) {});
      return const SendResult(0, 'The printer did not answer: is it on and in range?');
    }
    try {
      for (final part in parts) {
        await bt.invokeMethod('write', {'bytes': part}).timeout(const Duration(seconds: 60));
        accepted++; // not inside ?.call(): that skips the ++ when no one listens
        onAccepted?.call(accepted);
      }
      await bt.invokeMethod('close', {'drain': true});
      return SendResult(accepted);
    } on TimeoutException {
      await bt.invokeMethod('abort').catchError((_) {}); // unblocks the stuck write
      return SendResult(accepted, 'The printer stopped taking data (paper out, cover open or printer off?).');
    } on PlatformException catch (e) {
      await bt.invokeMethod('close', {'drain': false}).catchError((_) {});
      return SendResult(accepted, 'The printer stopped taking data (paper out, cover open or printer off?): ${e.message}');
    }
  }

  @visibleForTesting
  static Future<SendResult> sendBluetooth(String mac, List<Uint8List> parts,
      {void Function(int accepted)? onAccepted, Map<String, String>? environment}) async {
    final Process p;
    try {
      p = await Process.start('python3', ['-c', btScript, mac], environment: environment);
    } catch (e) {
      return SendResult(0, 'Bluetooth printing needs python3 on this computer: $e');
    }
    var accepted = 0;
    String? error;
    final outDone = Completer<void>();
    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (line.startsWith('OK ')) {
        accepted = int.tryParse(line.substring(3)) ?? accepted;
        onAccepted?.call(accepted);
      } else if (line.startsWith('ERR ')) {
        error = line.substring(4);
      }
    }, onDone: outDone.complete, onError: (_) => outDone.complete());
    final err = p.stderr.transform(utf8.decoder).join();
    try {
      for (final part in parts) {
        p.stdin.add((ByteData(4)..setUint32(0, part.length)).buffer.asUint8List());
        p.stdin.add(part);
      }
      await p.stdin.close();
    } catch (_) {
      // the script already exited (could not connect / stalled): its message explains it
    }
    final code = await p.exitCode;
    await outDone.future; // every "OK n" line has been read
    final stderrText = (await err).trim();
    if (code != 0 || accepted < parts.length) {
      return SendResult(accepted, error ?? (stderrText.isEmpty ? 'Bluetooth print failed (is the printer on, in range and paired?).' : stderrText.split('\n').last));
    }
    return SendResult(accepted);
  }

  static Future<SendResult> _sendUsb(String path, List<Uint8List> parts, void Function(int accepted)? onAccepted) async {
    RandomAccessFile? raf;
    var accepted = 0;
    try {
      raf = await File(path).open(mode: FileMode.writeOnlyAppend);
      for (final part in parts) {
        await raf.writeFrom(part);
        await raf.flush();
        accepted++;
        onAccepted?.call(accepted);
      }
      return SendResult(accepted);
    } on FileSystemException catch (e) {
      final denied = e.osError?.errorCode == 13;
      return SendResult(
          accepted,
          denied
              ? 'No permission for $path: update the Tillpost app on this computer (it adds the printer rule), then unplug and replug the printer.'
              : 'The USB printer stopped answering at $path: is it plugged in and on?');
    } finally {
      await raf?.close().catchError((_) {});
    }
  }

  /// Make the page on the server and print it (test page). Returns null when printed, else what went wrong.
  static Future<String?> print(Future<String> page) async {
    try {
      final r = await sendParts([base64Decode(await page)]);
      return r.error;
    } catch (e) {
      return '$e'.replaceAll('PosApiException: ', '');
    }
  }
}

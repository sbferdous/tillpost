import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app/models/sticker_model.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/sticker_print.dart';
import 'package:app/services/thermal_printer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List _bytes(int n, int fill) => Uint8List.fromList(List.filled(n, fill));

StickerPart _part(String code, List<String> nos, {int fill = 1}) => StickerPart(
    itemCode: code, name: code, short: code, details: '', qty: nos.length, pieceNos: nos, bytes: _bytes(300, fill));

void main() {
  group('Bluetooth sender (fake printer: no real socket, no real printer)', () {
    late Directory dir;
    late String out;
    Map<String, String> env([Map<String, String> extra = const {}]) =>
        {'PYTHONPATH': '${Directory.current.path}/test/fixtures/fake_bt', 'FAKE_OUT': out, ...extra};

    setUp(() {
      dir = Directory.systemTemp.createTempSync('bt_test');
      out = '${dir.path}/received.bin';
    });
    tearDown(() => dir.deleteSync(recursive: true));

    test('every product goes through in order, with live progress', () async {
      final parts = [_bytes(10000, 1), _bytes(5000, 2), _bytes(8000, 3)];
      final events = <int>[];
      final r = await ThermalPrinter.sendBluetooth('AA:BB:CC:DD:EE:FF', parts, onAccepted: events.add, environment: env());
      expect(r.ok, isTrue, reason: '${r.error}');
      expect(r.accepted, 3);
      expect(events, [1, 2, 3]);
      expect(File(out).readAsBytesSync(), [for (final p in parts) ...p], reason: 'framing keeps the bytes whole and in order');
    });

    test('a printer that stops taking data: exactly how many products it accepted, and why', () async {
      final r = await ThermalPrinter.sendBluetooth('AA:BB:CC:DD:EE:FF', [_bytes(10000, 1), _bytes(10000, 2), _bytes(10000, 3)],
          environment: env({'FAKE_STALL_AT': '12000'}));
      expect(r.ok, isFalse);
      expect(r.accepted, 1, reason: 'part 1 went through; part 2 stalled');
      expect(r.error, contains('stopped taking data'));
    });

    test('a printer that cannot be reached', () async {
      final r = await ThermalPrinter.sendBluetooth('AA:BB:CC:DD:EE:FF', [_bytes(100, 1)], environment: env({'FAKE_NO_CONNECT': '1'}));
      expect((r.accepted, r.ok), (0, false));
      expect(r.error, contains('could not connect'));
    });
  });

  group('print run (printer replaced, server faked)', () {
    final confirmed = <List<String>>[];
    late PosApiService api;

    setUp(() {
      confirmed.clear();
      api = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (req.url.path.endsWith('confirm_print')) {
            confirmed.add([for (final n in (body['piece_nos'] as List)) '$n']);
            return http.Response(jsonEncode({'message': {'success': true}}), 200, headers: {'content-type': 'application/json'});
          }
          return http.Response(jsonEncode({'message': {'success': false, 'error': 'unexpected ${req.url.path}'}}), 200,
              headers: {'content-type': 'application/json'});
        }),
      );
    });
    tearDown(() => ThermalPrinter.sendOverride = null);

    final batch = StickerBatch(job: 'J1', size: '38x25', parts: [
      _part('A', ['2000000001', '2000000002']),
      _part('B', ['2000000003']),
      _part('C', ['2000000004', '2000000005', '2000000006']),
    ]);

    test('a clean job confirms every product (the last one after the job ends)', () async {
      ThermalPrinter.sendOverride = (parts, onAccepted) async {
        for (var i = 1; i <= parts.length; i++) {
          onAccepted?.call(i);
        }
        return SendResult(parts.length);
      };
      final run = PrintRun(api, batch);
      await run.start();
      expect(run.phase, PrintPhase.done);
      expect(confirmed.expand((x) => x).toList(), ['2000000001', '2000000002', '2000000003', '2000000004', '2000000005', '2000000006']);
      expect((run.printedStickers, run.totalStickers), (6, 6));
    });

    test('a stall: earlier products are confirmed, the last accepted one is uncertain, the rest never sent', () async {
      ThermalPrinter.sendOverride = (parts, onAccepted) async {
        onAccepted?.call(1);
        onAccepted?.call(2);
        return const SendResult(2, 'the printer stopped taking data (paper out, cover open or printer off?)');
      };
      final run = PrintRun(api, batch);
      await run.start();
      expect(run.phase, PrintPhase.failed);
      expect(confirmed.expand((x) => x).toList(), ['2000000001', '2000000002'], reason: 'only product A is certain');
      expect(run.printed.map((p) => p.itemCode), ['A']);
      expect(run.uncertain?.itemCode, 'B', reason: 'B was accepted last: check the roll');
      expect(run.notSent.map((p) => p.itemCode), ['C']);
      expect(run.error, contains('stopped taking data'));

      await run.markUncertainPrinted();
      expect(run.uncertain, isNull);
      expect(confirmed.last, ['2000000003']);
    });

    test('a printer that never answers confirms nothing', () async {
      ThermalPrinter.sendOverride = (parts, onAccepted) async => const SendResult(0, 'could not connect');
      final run = PrintRun(api, batch);
      await run.start();
      expect(run.phase, PrintPhase.failed);
      expect(confirmed, isEmpty);
      expect(run.uncertain, isNull);
      expect(run.notSent.length, 3);
    });
  });
}

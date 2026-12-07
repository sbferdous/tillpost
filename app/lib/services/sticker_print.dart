import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/sticker_model.dart';
import 'offline_sticker.dart';
import 'pos_api_service.dart';
import 'thermal_printer.dart';

enum PrintPhase { printing, done, failed }

/// One print job on its way to the printer. The server made the pieces as "Not printed"; this sends the products in
/// order, tells the server which ones the printer took (so their pieces become real stock), and after a failure says
/// exactly which products printed, which didn't, and which one is uncertain (the last the printer accepted may still
/// have been printing when the link dropped).
///
/// A product is confirmed when the NEXT one has been accepted (or the job ended cleanly): the printer holds a little
/// data, so "accepted" runs slightly ahead of "on paper".
/// Counter side of a phone's "print on the counter", and a phone with its own printer: the same tracked job.
/// r: {labels | piece_nos | price+qty, size?, box?}
Future<Map<String, dynamic>> printForPhone(PosApiService api, Map<String, dynamic> r) async {
  if (!ThermalPrinter.supported) return {'success': false, 'error': 'This counter has no sticker printer.'};
  final labels = [
    for (final l in (r['labels'] as List? ?? const []).whereType<Map>())
      {'item_code': '${l['item_code'] ?? ''}', 'qty': ((l['qty'] as num?) ?? 1).toInt().clamp(1, 50)}
  ].where((l) => (l['item_code'] as String).isNotEmpty).toList();
  final nos = [for (final n in (r['piece_nos'] as List? ?? const [])) '$n'].where((n) => n.isNotEmpty).take(50).toList();
  final price = (r['price'] as num?)?.toInt() ?? 0;
  if (labels.isEmpty && nos.isEmpty && price <= 0) return {'success': false, 'error': 'Nothing to print.'};
  try {
    final size = '${r['size'] ?? (ThermalPrinter.lastSize.isEmpty ? '38x25' : ThermalPrinter.lastSize)}';
    if (price > 0) {
      // price stickers: no pieces, nothing to confirm
      final qty = ((r['qty'] as num?) ?? 1).toInt().clamp(1, 200);
      StickerBatch batch;
      try {
        batch = await api.priceStickerJob(price, qty, size).timeout(const Duration(seconds: 15));
      } on PosApiException {
        rethrow;
      } catch (_) {
        batch = await offlinePriceBatch(price, qty, size); // shop out of reach: the phone draws it
      }
      final run = PrintRun(api, batch);
      await run.start();
      return {'success': run.phase == PrintPhase.done, 'printed': run.printedStickers, 'total': run.totalStickers, 'error': ?run.error};
    }
    // Exact reprints (same sticker numbers) first, then new stickers.
    if (nos.isNotEmpty) {
      final reprint = PrintRun(api, await api.reprintJob(pieceNos: nos, size: size));
      await reprint.start();
      if (reprint.phase != PrintPhase.done || labels.isEmpty) {
        return {'success': reprint.phase == PrintPhase.done, 'printed': reprint.printedStickers, 'total': reprint.totalStickers, 'error': ?reprint.error};
      }
    }
    final batch = await api.stickerJob(labels, size, box: r['box'] == true);
    final run = PrintRun(api, batch);
    await run.start();
    return {'success': run.phase == PrintPhase.done, 'printed': run.printedStickers, 'total': run.totalStickers, 'error': ?run.error};
  } catch (e) {
    return {'success': false, 'error': '$e'.replaceAll('PosApiException: ', '')};
  }
}

/// The phone prints: on its own Bluetooth printer when one is chosen (Settings → This phone), else on the counter's.
/// Returns the place it printed ("this phone's printer" / "the counter printer") and the result.
Future<(String, Map<String, dynamic>)> printFromPhone(PosApiService api, Map<String, dynamic> r) async {
  if (ThermalPrinter.supported && ThermalPrinter.target.isNotEmpty) {
    final res = await printForPhone(api, r);
    if (res['success'] != true) throw PosApiException('${res['error'] ?? 'The printer did not print.'}');
    return ("this phone's printer", res);
  }
  final price = (r['price'] as num?)?.toInt();
  return ('the counter printer', await api.printOnCounter(
      [for (final l in (r['labels'] as List? ?? const [])) (l as Map).cast<String, dynamic>()],
      box: r['box'] == true, size: r['size'] as String?, pieceNos: (r['piece_nos'] as List?)?.cast<String>(), price: price, qty: (r['qty'] as num?)?.toInt()));
}

/// The price sticker drawn on this phone (offline_sticker.dart), in the job shape PrintRun sends.
Future<StickerBatch> offlinePriceBatch(int price, int qty, String size) async {
  final s = StickerSize.tryParse(size) ?? const StickerSize(38, 25);
  final grouped = price.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return StickerBatch(job: null, size: size, parts: [
    StickerPart(itemCode: 'P$price', name: 'Price sticker ৳$grouped', short: '৳$grouped', details: 'price sticker', qty: qty, pieceNos: const [],
        bytes: await priceStickerTspl(price, qty, s.w, s.h, gap: s.gap)),
  ]);
}

class PrintRun extends ChangeNotifier {
  final PosApiService api;
  final StickerBatch batch;
  PrintRun(this.api, this.batch);

  PrintPhase phase = PrintPhase.printing;
  int accepted = 0; // parts the printer accepted
  int confirmed = 0; // parts the server knows are printed
  String? error;
  Future<void> _confirming = Future.value();

  List<StickerPart> get parts => batch.parts;
  int get totalStickers => batch.count;
  int get printedStickers => parts.take(confirmed).fold(0, (s, p) => s + p.qty);
  bool get isUncertain => phase == PrintPhase.failed && accepted > confirmed;

  /// The last product the printer accepted before the failure: it may or may not be on paper.
  StickerPart? get uncertain => isUncertain ? parts[accepted - 1] : null;

  /// Products that certainly never reached the printer.
  List<StickerPart> get notSent => parts.skip(accepted).toList();
  List<StickerPart> get printed => parts.take(confirmed).toList();

  Future<void> start() async {
    final job = batch.job;
    final r = await ThermalPrinter.sendParts([for (final p in parts) p.bytes], onAccepted: (n) {
      accepted = n;
      if (job != null) _confirmUpTo(n - 1);
      notifyListeners();
    });
    accepted = r.accepted;
    error = r.error;
    if (job != null) await _confirmUpTo(r.ok ? parts.length : (accepted - 1).clamp(0, parts.length));
    await _confirming;
    phase = r.ok ? PrintPhase.done : PrintPhase.failed;
    notifyListeners();
  }

  Future<void> _confirmUpTo(int k) {
    final from = confirmed, to = k.clamp(0, parts.length);
    if (to <= from) return _confirming;
    confirmed = to; // claimed now, so overlapping calls never confirm a product twice
    final nos = [for (final p in parts.sublist(from, to)) ...p.pieceNos];
    _confirming = _confirming.then((_) => api.confirmPrint(batch.job!, nos)).catchError((Object e) {
      confirmed = from; // not confirmed after all: the server keeps them "Not printed" and the history shows it
      error ??= 'Printed, but the shop server could not be told: $e';
    });
    return _confirming;
  }

  /// "It did print": the uncertain last product is on paper.
  Future<void> markUncertainPrinted() async {
    if (!isUncertain) return;
    await _confirmUpTo(accepted);
    notifyListeners();
  }

  /// The stickers that did not print, same piece numbers (the uncertain one is included unless marked printed).
  Future<PrintRun> printTheRest() async => PrintRun(api, await api.reprintJob(job: batch.job, size: batch.size));

  Future<int> discardTheRest() async => api.discardJob(batch.job!);
}

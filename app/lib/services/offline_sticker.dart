import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Price stickers drawn on the phone when the shop is out of reach (owner, 3 Dec 2026: "usable offline").
/// A copy of tillpost/thermal.py `price_sticker_image` + `tspl_sticker` (same layout, same Code 128, same TSPL), so an
/// offline sticker scans the same as one the shop drew. Piece stickers still need the shop: it gives out piece numbers.
/// shortcut: fonts are the app's (Jost / Anek Bangla), not the server's Hind Siliguri; sizes match, shapes differ slightly.

const _c128 = [
  '212222', '222122', '222221', '121223', '121322', '131222', '122213', '122312', '132212', '221213',
  '221312', '231212', '112232', '122132', '122231', '113222', '123122', '123221', '223211', '221132',
  '221231', '213212', '223112', '312131', '311222', '321122', '321221', '312212', '322112', '322211',
  '212123', '212321', '232121', '111323', '131123', '131321', '112313', '132113', '132311', '211313',
  '231113', '231311', '112133', '112331', '132131', '113123', '113321', '133121', '313121', '211331',
  '231131', '213113', '213311', '213131', '311123', '311321', '331121', '312113', '312311', '332111',
  '314111', '221411', '431111', '111224', '111422', '121124', '121421', '141122', '141221', '112214',
  '112412', '122114', '122411', '142112', '142211', '241211', '221114', '413111', '241112', '134111',
  '111242', '121142', '121241', '114212', '124112', '124211', '411212', '421112', '421211', '212141',
  '214121', '412121', '111143', '111341', '131141', '114113', '114311', '411113', '411311', '113141',
  '114131', '311141', '411131', '211412', '211214', '211232', '2331112',
];

/// Code 128 as bar/space widths (tillpost/api/products.py `code128_pattern`): even-length digits use Code C.
String code128Pattern(String text) {
  var clean = String.fromCharCodes(text.codeUnits.where((c) => c >= 32 && c <= 126));
  if (clean.isEmpty) clean = 'FER00000';
  final digits = RegExp(r'^\d+$').hasMatch(clean) && clean.length.isEven;
  final vals = digits
      ? [for (var i = 0; i < clean.length; i += 2) int.parse(clean.substring(i, i + 2))]
      : [for (final c in clean.codeUnits) c - 32];
  final start = digits ? 105 : 104;
  var sum = start;
  for (var i = 0; i < vals.length; i++) {
    sum += (i + 1) * vals[i];
  }
  return [start, ...vals, sum % 103, 106].map((c) => _c128[c]).join();
}

String _grouped(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

int _lerp(int small, int big, double t) => (small + (big - small) * t).round();

/// TSPL bytes for [qty] price stickers of [price] on a [wMm]×[hMm] label (8 dots per mm, like the server).
Future<Uint8List> priceStickerTspl(int price, int qty, int wMm, int hMm, {int gap = 2, ui.Image? mark}) async {
  const left = 8, top = 12, right = 32, bottom = 24; // thermal.py LABEL_SAFE
  final width = wMm * 8, height = hMm * 8;
  final w = width - left - right, h = height - top - bottom;
  final t = ((h - 164) / 80).clamp(-0.5, 1.6);
  final brandSize = _lerp(15, 20, t), priceSize = _lerp(36, 48, t), smallSize = _lerp(11, 14, t), mh = _lerp(22, 30, t);

  final rec = ui.PictureRecorder();
  final c = Canvas(rec)..drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
  c.translate(left.toDouble(), top.toDouble());
  final black = Paint()..color = const Color(0xFF000000);

  TextPainter text(String s, double size, {String family = 'Jost', FontWeight weight = FontWeight.w600}) => TextPainter(
        text: TextSpan(text: s, style: TextStyle(color: const Color(0xFF000000), fontSize: size, fontFamily: family, fontWeight: weight,
            fontFamilyFallback: const ['AnekBangla'])),
        textDirection: TextDirection.ltr,
      )..layout();

  // logo + TILLPOST, centred together
  ui.Image? logo = mark;
  if (logo == null) {
    try {
      final data = await rootBundle.load('assets/logo/tillpost-mark.png');
      logo = (await (await ui.instantiateImageCodec(data.buffer.asUint8List(), targetHeight: mh)).getNextFrame()).image;
    } catch (_) {} // no logo: the name alone
  }
  final brand = text('TILLPOST', brandSize.toDouble());
  final markW = logo == null ? 0 : logo.width * mh / logo.height;
  final bx = (w - (markW + (logo == null ? 0 : 4) + brand.width)) / 2;
  if (logo != null) {
    c.drawImageRect(logo, Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()), Rect.fromLTWH(bx, 0, markW.toDouble(), mh.toDouble()),
        // solid black where the logo is: the red, half-see-through edges would print as speckles
        Paint()..colorFilter = const ColorFilter.mode(Color(0xFF000000), BlendMode.srcIn));
  }
  brand.paint(c, Offset(bx + markW + (logo == null ? 0 : 4), (mh - brand.height) / 2));

  // the price, big
  final priceText = text('৳ ${_grouped(price)}', priceSize.toDouble());
  priceText.paint(c, Offset((w - priceText.width) / 2, mh + 2 - 4));
  final y = (mh + 2 - 4 + priceText.height * .92 + 4).round();

  // barcode P<price> and its text
  final code = 'P$price';
  final pattern = code128Pattern(code);
  final modules = pattern.codeUnits.fold<int>(0, (s, d) => s + d - 48);
  final unit = (w ~/ modules).clamp(1, 3);
  final barH = (h - y - smallSize - 4).clamp(12, 1000);
  var x = (w - modules * unit) ~/ 2;
  for (var i = 0; i < pattern.length; i++) {
    final d = pattern.codeUnitAt(i) - 48;
    if (i.isEven) c.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), (d * unit).toDouble(), barH + 1.0), black);
    x += d * unit;
  }
  final under = text(code, smallSize.toDouble() + 1, weight: FontWeight.w700);
  under.paint(c, Offset((w - under.width) / 2, (y + barH + 2).toDouble()));

  final img = await rec.endRecording().toImage(width, height);
  final rgba = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  return tsplBitmap(rgba, width, height, wMm, hMm, qty, gap: gap);
}

/// thermal.py `tspl_sticker`: one design printed [copies] times. TSPL bitmap bits: 0 = black dot, 1 = blank.
Uint8List tsplBitmap(Uint8List rgba, int width, int height, int wMm, int hMm, int copies, {int gap = 2}) {
  final rowBytes = (width + 7) ~/ 8;
  final bits = Uint8List(rowBytes * height);
  for (var yy = 0; yy < height; yy++) {
    for (var xx = 0; xx < rowBytes * 8; xx++) {
      var light = true;
      if (xx < width) {
        final p = (yy * width + xx) * 4;
        light = (rgba[p] * 299 + rgba[p + 1] * 587 + rgba[p + 2] * 114) ~/ 1000 >= 128;
      }
      if (light) bits[yy * rowBytes + (xx >> 3)] |= 0x80 >> (xx & 7);
    }
  }
  final head = 'SIZE $wMm mm,$hMm mm\r\nGAP $gap mm,0 mm\r\nDIRECTION 1,0\r\nREFERENCE 0,0\r\nCLS\r\nBITMAP 0,0,$rowBytes,$height,0,';
  return Uint8List.fromList([...head.codeUnits, ...bits, ...'\r\nPRINT 1,$copies\r\n'.codeUnits]);
}

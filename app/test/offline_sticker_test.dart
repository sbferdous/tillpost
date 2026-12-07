import 'dart:typed_data';

import 'package:app/services/offline_sticker.dart';
import 'package:app/services/sticker_print.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Code 128 matches the shop server exactly (tillpost/api/products.py)', () {
    // expected strings printed by the server's own code128_pattern
    expect(code128Pattern('P900'), '2112143131213211221231221231221312222331112');
    expect(code128Pattern('P1200'), '2112143131211232212232111231221231222412112331112');
    expect(code128Pattern('1234'), '2112321122321311231212412331112');
    expect(code128Pattern('FER-A1'), '2112141323111321132311311221321113231232211411222331112');
  });

  test('TSPL bitmap: header, 0 = black dot, copies at the end', () {
    // 16×2 dots: left half black, right half white
    final rgba = Uint8List(16 * 2 * 4);
    for (var y = 0; y < 2; y++) {
      for (var x = 0; x < 16; x++) {
        final v = x < 8 ? 0 : 255;
        rgba.setAll((y * 16 + x) * 4, [v, v, v, 255]);
      }
    }
    final out = tsplBitmap(rgba, 16, 2, 2, 1, 3);
    final s = String.fromCharCodes(out);
    expect(s, startsWith('SIZE 2 mm,1 mm\r\nGAP 2 mm,0 mm\r\n'));
    expect(s, contains('BITMAP 0,0,2,2,0,'));
    final bits = out.sublist(s.indexOf('BITMAP 0,0,2,2,0,') + 'BITMAP 0,0,2,2,0,'.length, s.indexOf('\r\nPRINT'));
    expect(bits, [0x00, 0xFF, 0x00, 0xFF]);
    expect(s, endsWith('\r\nPRINT 1,3\r\n'));
  });

  testWidgets('a price sticker is drawn on the phone when the shop is out of reach', (tester) async {
    final batch = (await tester.runAsync(() => offlinePriceBatch(900, 4, '38x25')))!;
    expect(batch.job, isNull);
    expect(batch.parts.single.short, '৳900');
    final s = String.fromCharCodes(batch.parts.single.bytes);
    expect(s, startsWith('SIZE 38 mm,25 mm'));
    expect(s, contains('BITMAP 0,0,38,200,0,'), reason: '38 mm × 8 dots = 304 dots = 38 bytes a row, 25 mm = 200 rows');
    expect(s, endsWith('PRINT 1,4\r\n'));
    final bits = batch.parts.single.bytes.sublist(s.indexOf('BITMAP 0,0,38,200,0,') + 'BITMAP 0,0,38,200,0,'.length);
    expect(bits.where((b) => b != 0xFF).length, greaterThan(200), reason: 'something black was drawn (barcode, price)');
  });
}

import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/services/catalog_store.dart';

Map<String, dynamic> snap() => {
      'success': true,
      'generated_at': DateTime.now().toIso8601String(),
      'currency': 'BDT',
      'items': [
        {'item_code': 'A-1', 'item_name': 'Saree', 'item_group': 'Saree', 'selling_price': 1500, 'stock_available': 2, 'barcodes': ['FER001'], 'uom': 'Nos'},
      ],
      'pieces': [
        {'code': '2000000001', 'item_code': 'A-1', 'piece_no': '2000000001'},
        {'code': '2000000002', 'item_code': 'A-1', 'piece_no': '2000000002'},
      ],
    };

void main() {
  late File f;
  setUp(() => f = File('${Directory.systemTemp.createTempSync().path}/c.json'));

  test('looks up by product barcode, piece sticker and item code; unknown is null', () {
    final s = CatalogStore(file: f)..replace({'message': snap()}); // the raw Frappe answer shape
    expect(s.lookup('FER001')!.itemCode, 'A-1');
    expect(s.lookup(' 2000000001 ')!.pieceNo, '2000000001');
    expect(s.lookup('A-1')!.sellingPrice, 1500);
    expect(s.lookup('nope'), isNull);
    expect(s.isStale(const Duration(hours: 12)), isFalse);
  });

  test('a piece sold here stays gone: after restart, and after a refresh taken before the sale', () {
    final s = CatalogStore(file: f)..replace(snap());
    s.applySale({'pieces': ['2000000001'], 'items': [{'item_code': 'A-1', 'qty': 1}]});
    expect(s.lookup('2000000001'), isNull);
    expect(s.lookup('FER001')!.stockAvailable, 1);

    final restarted = CatalogStore(file: f)..load();
    expect(restarted.lookup('2000000001'), isNull);

    restarted.replace(snap()); // server snapshot still lists it (synced online, or snapshot older than the sale)
    expect(restarted.lookup('2000000001'), isNull);
    expect(restarted.lookup('2000000002'), isNotNull);

    restarted.replace(snap(), unsyncedPieces: {'2000000002'}); // still queued on this phone
    expect(restarted.lookup('2000000002'), isNull);
  });

  test('a refused or empty snapshot keeps the old copy; a broken file is ignored', () {
    final s = CatalogStore(file: f)..replace(snap());
    expect(() => s.replace({'success': false, 'error': 'x'}), throwsStateError);
    expect(() => s.replace({'success': true, 'items': []}), throwsStateError);
    expect((CatalogStore(file: f)..load()).itemCount, 1);

    f.writeAsStringSync('{half');
    expect((CatalogStore(file: f)..load()).isEmpty, isTrue);
  });

  test('the shop really empty (archived) clears the copy, also after a restart', () {
    final s = CatalogStore(file: f)..replace(snap());
    s.replace({'success': true, 'items': [], 'shop_empty': true});
    expect(s.isEmpty, isTrue);
    expect((CatalogStore(file: f)..load()).isEmpty, isTrue);
  });
}

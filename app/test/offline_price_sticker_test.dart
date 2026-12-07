import 'dart:io';

import 'package:app/services/catalog_store.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('offline_price');
    CatalogStore.setInstance(CatalogStore(file: File('${dir.path}/catalog.json'))
      ..replace({
        'success': true,
        'items': [
          {'item_code': 'BRA-1', 'item_name': 'Cotton Bra - Black', 'title': 'Cotton Bra', 'subtitle': 'Daily', 'variant': 'Size: 34 · Colour: Black',
              'selling_price': 900.0, 'stock_available': 3.0, 'price_sticker': true},
          {'item_code': 'PANTY-1', 'item_name': 'Panty', 'variant': 'Size: Free Size · Colour: Standard', 'selling_price': 900.0, 'stock_available': 1.0, 'price_sticker': true},
          {'item_code': 'SOLD-1', 'item_name': 'Sold out', 'selling_price': 900.0, 'stock_available': 0.0, 'price_sticker': true},
          {'item_code': 'SAREE-1', 'item_name': 'Saree', 'selling_price': 900.0, 'stock_available': 5.0, 'price_sticker': false},
        ],
        'pieces': [],
      }));
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('offline: a price sticker opens the pick list from the phone copy', () async {
    final api = PosApiService(baseUrl: 'http://127.0.0.1:8082', client: MockClient((_) async => throw const SocketException('no shop')));
    try {
      await api.lookupItem('P900');
      fail('a price sticker opens the picker');
    } on PacketScanned catch (p) {
      expect(p.name, 'Price sticker ৳900');
      expect(p.pieces.map((x) => x['item_code']), ['BRA-1', 'PANTY-1'], reason: 'only price-sticker products in stock');
      expect((p.pieces.first['type'], p.pieces.first['size'], p.pieces.first['colour']), ('Cotton Bra · Daily', '34', 'Black'));
      expect((p.pieces.last['size'], p.pieces.last['colour']), ('', ''), reason: 'Free Size / Standard are not shown');
    }
    expect(() => api.lookupItem('P123'), throwsA(isA<PosApiException>().having((e) => e.message, 'message', contains('Nothing on price stickers'))));
    expect(CatalogStore.instance.priceSticker('FER-1'), isNull);
  });
}


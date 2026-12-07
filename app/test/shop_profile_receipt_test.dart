import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/item_model.dart';
import 'package:app/models/sale_response.dart';
import 'package:app/models/settings_models.dart';
import 'package:app/services/environment_config.dart';
import 'package:app/services/offline_queue_service.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';

final _shopJson = {
  'shop_name': 'QA Boutique Demo Town',
  'full_address': '12 College Road, Demo Town',
  'phone': '01711111111',
  'tax_id': 'BIN-QA-0001',
};

PosApiService _api({bool saleFails = false}) => PosApiService(
  baseUrl: 'http://127.0.0.1:8082',
  client: MockClient((req) async {
    if (req.url.path.contains('get_shop_info')) {
      return http.Response(
        jsonEncode({
          'message': {'success': true, 'shop_info': _shopJson},
        }),
        200,
      );
    }
    if (saleFails) throw const SocketException('Connection refused');
    return http.Response('{}', 200);
  }),
);

void main() {
  test('missing address/phone stay empty instead of fake fallbacks', () {
    final info = ShopInfoModel.fromJson({'shop_name': 'X'});
    expect(info.fullAddress, isEmpty);
    expect(info.phone, isEmpty);
  });

  test(
    'shop profile is cached after load and dropped on environment change',
    () async {
      final api = _api();
      expect(api.shopInfo, isNull);
      await api.getShopInfo();
      expect(api.shopInfo?.shopName, 'QA Boutique Demo Town');
      api.resetEnvironment(
        TillpostEnvironmentConfig.forEnvironment(TillpostEnvironment.test),
      );
      expect(api.shopInfo, isNull);
    },
  );

  testWidgets(
    'offline (load-shedding) receipt is headed by the saved shop profile',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final dir = Directory.systemTemp.createTempSync('tillpost_shop_receipt_');
      OfflineQueueService.setInstance(
        OfflineQueueService(storageFile: File('${dir.path}/q.json')),
      );
      addTearDown(() {
        OfflineQueueService.resetInstance();
        dir.deleteSync(recursive: true);
      });

      final api = _api(saleFails: true);
      await tester.runAsync(api.getShopInfo);
      final cart = CartController()
        ..addItem(
          const ItemModel(
            itemCode: 'H1',
            itemName: 'Hijab',
            itemGroup: 'Hijab',
            sellingPrice: 300,
            currency: 'BDT',
            stockAvailable: 9,
            uom: 'Nos',
          ),
        );

      SaleResponse? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async => result = await showDialog<SaleResponse>(
                  context: ctx,
                  builder: (_) =>
                      CashTenderModal(cartController: cart, apiService: api),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('৳ 5,000'));
      await tester.pumpAndSettle();
      final confirm = find.widgetWithText(FilledButton, 'CONFIRM SALE');
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      for (var i = 0; i < 20 && result == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }

      final receipt = result!.receipt!;
      expect(result!.isOffline, isTrue);
      expect(receipt.shopName, 'QA Boutique Demo Town');
      expect(receipt.formattedText, contains('12 College Road, Demo Town'));
      expect(receipt.formattedText, contains('01711111111'));
      expect(receipt.formattedText, contains('BIN-QA-0001'));
      expect(
        receipt.formattedText,
        isNot(contains("My Shop")),
      );
    },
  );
}

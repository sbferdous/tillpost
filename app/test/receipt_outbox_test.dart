import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:app/models/offline_sale_item.dart';
import 'package:app/services/offline_queue_service.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/services/receipt_outbox.dart';

void main() {
  late Directory dir;
  late File file;
  late OfflineQueueService sales;
  late List<Map<String, dynamic>> sent;
  var n8nUp = true;

  ReceiptOutbox outbox() => ReceiptOutbox(
        storageFile: file,
        sales: sales,
        send: (p) async {
          if (!n8nUp) return false;
          sent.add(p);
          return true;
        },
      );

  setUp(() {
    dir = Directory.systemTemp.createTempSync('outbox');
    file = File('${dir.path}/receipt_outbox.json');
    sales = OfflineQueueService(storageFile: File('${dir.path}/sales.json'));
    sent = [];
    n8nUp = true;
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a receipt that fails to send is kept on disk and goes out on the next try', () async {
    n8nUp = false;
    final box = outbox()..add({'invoice_id': 'INV-1'});
    await box.flush();
    expect(box.waitingCount, 1);

    // Counter restarted (power cut), then the connection came back.
    n8nUp = true;
    final again = outbox();
    expect(again.waitingCount, 1);
    await again.flush();
    expect(sent.single['invoice_id'], 'INV-1');
    expect(again.waitingCount, 0);
    expect(jsonDecode(file.readAsStringSync()), isEmpty);
  });

  test('an offline sale\'s receipt waits for the sale and goes out with the real invoice number', () async {
    final sale = await sales.enqueueOfflineSale(payload: {'client_tx_id': 'FERI-OFF-1'}, totalAmount: 500, paidAmount: 500, changeAmount: 0);
    final box = outbox()..add({'invoice_id': 'FERI-OFF-1', 'customer_phone': '8801712345678'}, waitForSale: 'FERI-OFF-1');

    await box.flush();
    expect(sent, isEmpty, reason: 'sale not on the server yet');
    expect(box.waitingCount, 1);

    sale
      ..status = SyncStatus.synced
      ..serverInvoiceId = 'ACC-SINV-2026-00042';
    await box.flush();
    expect(sent.single['invoice_id'], 'ACC-SINV-2026-00042');
    expect(box.waitingCount, 0);
  });

  test('one undeliverable receipt does not block the others', () async {
    final box = ReceiptOutbox(
      storageFile: file,
      sales: sales,
      send: (p) async {
        if (p['invoice_id'] == 'BAD') return false;
        sent.add(p);
        return true;
      },
    )
      ..add({'invoice_id': 'BAD'})
      ..add({'invoice_id': 'INV-2'});
    await box.flush(); // BAD fails and moves to the back
    await box.flush();
    expect(sent.map((p) => p['invoice_id']), ['INV-2']);
    expect(box.waitingCount, 1);
  });

  test('receipts older than a week are dropped', () async {
    file.writeAsStringSync(jsonEncode([
      {'payload': {'invoice_id': 'OLD'}, 'added': DateTime.now().subtract(const Duration(days: 8)).toIso8601String()},
    ]));
    final box = outbox();
    await box.flush();
    expect(sent, isEmpty);
    expect(box.waitingCount, 0);
  });

  test('when the server comes back, the offline sale goes up by itself and then its receipt goes out', () async {
    await sales.enqueueOfflineSale(payload: {'client_tx_id': 'FERI-OFF-9'}, totalAmount: 900, paidAmount: 900, changeAmount: 0);
    OfflineQueueService.setInstance(sales);
    ReceiptOutbox.setInstance(outbox()..add({'invoice_id': 'FERI-OFF-9'}, waitForSale: 'FERI-OFF-9'));
    addTearDown(OfflineQueueService.resetInstance);

    final api = PosApiService(
      baseUrl: 'http://mock',
      client: MockClient((req) async => http.Response(
          jsonEncode({
            'message': {
              'success': true,
              'results': [
                {'client_tx_id': 'FERI-OFF-9', 'status': 'synced', 'invoice_id': 'ACC-SINV-2026-00100'}
              ]
            }
          }),
          200,
          headers: {'content-type': 'application/json'})),
    );
    api.link.value = BackendLink.offline;
    final timer = startBackgroundSending(api, every: const Duration(hours: 1));
    addTearDown(timer.cancel);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(sales.pendingCount, 1, reason: 'offline: nothing is sent');
    expect(sent, isEmpty);

    api.link.value = BackendLink.lan; // connection back
    for (var i = 0; i < 50 && sent.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(sales.allItems.first.lastError, isNull);
    expect(sales.pendingCount, 0);
    expect(sent.single['invoice_id'], 'ACC-SINV-2026-00100');
  });
}

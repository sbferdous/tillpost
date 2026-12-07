import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/models/offline_sale_item.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/services/offline_queue_service.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';

void main() {
  group('OfflineQueueService Unit Tests', () {
    late Directory tempDir;
    late File queueFile;
    late OfflineQueueService queueService;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('tillpost_offline_test_');
      queueFile = File('${tempDir.path}/test_queue.json');
      queueService = OfflineQueueService(storageFile: queueFile);
      await queueService.initialize();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('1. OfflineSaleItem serialization and deserialization', () {
      final now = DateTime.now();
      final item = OfflineSaleItem(
        clientTxId: 'FERI-OFF-20261008-120000-1111',
        createdAt: now,
        payload: {
          'client_tx_id': 'FERI-OFF-20261008-120000-1111',
          'items': [
            {'item_code': 'ITEM-01', 'qty': 2.0, 'rate': 1500.0}
          ]
        },
        totalAmount: 3000.0,
        paidAmount: 3000.0,
        changeAmount: 0.0,
        cashierName: 'Nusrat',
        customerName: 'Fatema Begum',
        itemCount: 2,
        status: SyncStatus.pendingSync,
      );

      final json = item.toJson();
      expect(json['client_tx_id'], 'FERI-OFF-20261008-120000-1111');
      expect(json['status'], 'pendingSync');
      expect(json['total_amount'], 3000.0);

      final restored = OfflineSaleItem.fromJson(json);
      expect(restored.clientTxId, item.clientTxId);
      expect(restored.status, SyncStatus.pendingSync);
      expect(restored.totalAmount, 3000.0);
      expect(restored.cashierName, 'Nusrat');
      expect(restored.customerName, 'Fatema Begum');
    });

    test('2. Enqueue offline sale and verify dual-layer effective stock formula', () async {
      expect(queueService.pendingCount, 0);

      // Enqueue offline sale with 2 Nos of ITEM-01
      await queueService.enqueueOfflineSale(
        payload: {
          'client_tx_id': 'TX-001',
          'items': [
            {'item_code': 'ITEM-01', 'qty': 2.0, 'rate': 500.0},
            {'item_code': 'ITEM-02', 'qty': 1.0, 'rate': 1200.0},
          ]
        },
        totalAmount: 2200.0,
        paidAmount: 2500.0,
        changeAmount: 300.0,
        cashierName: 'Cashier 01',
        customerName: 'Walk-in Customer',
        itemCount: 2,
      );

      expect(queueService.pendingCount, 1);
      expect(queueService.allItems.length, 1);
      expect(queueService.allItems.first.clientTxId, 'TX-001');
      expect(queueService.allItems.first.status, SyncStatus.pendingSync);

      // Verify file persistence on disk
      expect(await queueFile.exists(), isTrue);
      final rawDisk = await queueFile.readAsString();
      expect(rawDisk.contains('TX-001'), isTrue);

      // Dual-Layer Local Stock Formula:
      // ITEM-01: Cached server stock = 10.0, Pending offline = 2.0 -> Effective = 8.0
      final effectiveStock01 = queueService.calculateEffectiveStock('ITEM-01', 10.0);
      expect(effectiveStock01, 8.0);

      // ITEM-02: Cached server stock = 3.0, Pending offline = 1.0 -> Effective = 2.0
      final effectiveStock02 = queueService.calculateEffectiveStock('ITEM-02', 3.0);
      expect(effectiveStock02, 2.0);

      // ITEM-03: No offline pending -> Effective equals server stock
      final effectiveStock03 = queueService.calculateEffectiveStock('ITEM-03', 5.0);
      expect(effectiveStock03, 5.0);
    });

    test('3. Synchronize pending sales with server and handle status transitions', () async {
      await queueService.enqueueOfflineSale(
        payload: {
          'client_tx_id': 'TX-SYNC-1',
          'items': [
            {'item_code': 'ITEM-01', 'qty': 1.0, 'rate': 1000.0}
          ]
        },
        totalAmount: 1000.0,
        paidAmount: 1000.0,
        changeAmount: 0.0,
      );

      await queueService.enqueueOfflineSale(
        payload: {
          'client_tx_id': 'TX-SYNC-2',
          'items': [
            {'item_code': 'ITEM-02', 'qty': 1.0, 'rate': 2000.0}
          ]
        },
        totalAmount: 2000.0,
        paidAmount: 2000.0,
        changeAmount: 0.0,
      );

      expect(queueService.pendingCount, 2);

      // Mock server sync response: TX-SYNC-1 succeeds, TX-SYNC-2 has unrecoverable error
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('sync_offline_sales')) {
          return http.Response(
            jsonEncode({
              'message': {
                'success': true,
                'results': [
                  {
                    'client_tx_id': 'TX-SYNC-1',
                    'status': 'synced',
                    'invoice_id': 'ACC-SINV-2026-00099',
                    'is_duplicate': false,
                  },
                  {
                    'client_tx_id': 'TX-SYNC-2',
                    'status': 'failed',
                    'error': 'Item ITEM-02 disabled in warehouse.',
                  }
                ],
                'summary': {'total': 2, 'synced': 1, 'duplicates': 0, 'failed': 1}
              }
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);
      final batchResult = await queueService.syncPendingSales(apiService);

      expect(batchResult.totalSent, 2);
      expect(batchResult.newlySynced, 1);
      expect(batchResult.failedCount, 1);

      // TX-SYNC-1 must now be SYNCED
      final item1 = queueService.allItems.firstWhere((s) => s.clientTxId == 'TX-SYNC-1');
      expect(item1.status, SyncStatus.synced);
      expect(item1.serverInvoiceId, 'ACC-SINV-2026-00099');

      // TX-SYNC-2 contains 'disabled' error -> marked as failedRequiresAttention
      final item2 = queueService.allItems.firstWhere((s) => s.clientTxId == 'TX-SYNC-2');
      expect(item2.status, SyncStatus.failedRequiresAttention);
      expect(queueService.attentionCount, 1);

      // Clear synced sales
      await queueService.clearSynced();
      expect(queueService.allItems.length, 1);
      expect(queueService.allItems.first.clientTxId, 'TX-SYNC-2');
    });
  });

  group('POS Cashier Screen Sync Pill & Review Dialog Widget Tests', () {
    testWidgets('POS Cashier Screen displays Sync Status Pill and opens Review Dialog',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = CartController();
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('get_cashiers')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'cashiers': [
                {
                  'id': 'HR-EMP-00001',
                  'employee_name': 'Zahra',
                  'status': 'Active',
                  'designation': 'Cashier',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not Found', 404);
      });

      final apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);

      await OfflineQueueService.instance.clearAll();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: PosCashierScreen(
              cartController: controller,
              apiService: apiService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('All sales synced'), findsOneWidget);

      // Enqueue an offline sale manually to test reactive status pill update
      await OfflineQueueService.instance.enqueueOfflineSale(
        payload: {
          'client_tx_id': 'TEST-PILL-01',
          'items': [
            {'item_code': 'ITEM-01', 'qty': 1.0, 'rate': 500.0}
          ]
        },
        totalAmount: 500.0,
        paidAmount: 500.0,
        changeAmount: 0.0,
      );
      await tester.pumpAndSettle();

      expect(find.text('1 sale waiting to sync'), findsOneWidget);
      expect(find.text('SYNC NOW'), findsOneWidget);

      // Tap on the pill to open the Offline Sales Queue & Sync Log dialog
      await tester.tap(find.text('1 sale waiting to sync'));
      await tester.pumpAndSettle();

      // Review dialog elements
      expect(find.text('Offline Sales Queue & Sync Log'), findsOneWidget);
      expect(find.text('TEST-PILL-01'), findsOneWidget);
      expect(find.text('PENDING'), findsOneWidget);
      expect(find.text('৳ 500'), findsWidgets);
      expect(find.text('Prune Synced'), findsOneWidget);

      // Close dialog
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      expect(find.text('Offline Sales Queue & Sync Log'), findsNothing);

      // Clean up queue
      await OfflineQueueService.instance.clearAll();
    });
  });

  test('a sale left "syncing" when the app stopped is sent again, and the file is never half-written', () async {
    final dir = Directory.systemTemp.createTempSync('queue_resume');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/q.json')
      ..writeAsStringSync(jsonEncode([
        {'client_tx_id': 'FERI-OFF-1', 'created_at': DateTime.now().toIso8601String(), 'payload': {'client_tx_id': 'FERI-OFF-1'},
          'total_amount': 500, 'status': 'syncing'},
      ]));
    final q = OfflineQueueService(storageFile: file);
    await q.initialize();
    expect(q.pendingCount, 1, reason: 'counted and retried, not stuck as syncing');

    final api = PosApiService(
      baseUrl: 'http://127.0.0.1:8082',
      client: MockClient((_) async => http.Response(jsonEncode({'message': {'success': true, 'results': []}}), 200)),
    );
    await q.syncPendingSales(api);
    expect(q.pendingCount, 1, reason: 'the server left it out of its answer: back to retry, not stuck');
    expect(File('${file.path}.tmp').existsSync(), isFalse, reason: 'written through a temp file and swapped in');
    expect(jsonDecode(file.readAsStringSync()), isA<List>());
  });
}

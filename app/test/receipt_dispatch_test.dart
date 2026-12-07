import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app/models/receipt_model.dart';
import 'package:app/services/receipt_webhook.dart';
import 'package:app/widgets/receipt_dialog.dart';

void main() {
  test('normalizeBdPhone produces 8801XXXXXXXXX or null', () {
    expect(normalizeBdPhone('01712345678'), '8801712345678');
    expect(normalizeBdPhone('017-1234 5678'), '8801712345678');
    expect(normalizeBdPhone('+8801712345678'), '8801712345678');
    expect(normalizeBdPhone('8801712345678'), '8801712345678');
    expect(normalizeBdPhone(''), isNull);
    expect(normalizeBdPhone('12345'), isNull);
    expect(normalizeBdPhone('01212345678'), isNull); // no BD operator prefix 012
    expect(normalizeBdPhone('017123456789'), isNull); // too long
  });

  test('normalizeEmail accepts plausible addresses only', () {
    expect(normalizeEmail('  rina@example.com '), 'rina@example.com');
    expect(normalizeEmail('rina@example'), isNull);
    expect(normalizeEmail('not an email'), isNull);
    expect(normalizeEmail(''), isNull);
  });

  Widget dialog({required bool hasContact}) => MaterialApp(
        home: Scaffold(
          body: ReceiptDialog(
            receipt: const ReceiptModel(
              shopName: 'Test Shop',
              invoiceId: 'INV-1',
              date: '06 Nov 2026',
              cashier: 'Arif',
              grandTotal: 100,
              paidAmount: 100,
              changeAmount: 0,
              returnPolicy: '',
              formattedText: 'RECEIPT BODY',
            ),
            hasContact: hasContact,
          ),
        ),
      );

  testWidgets('Receipt dialog shows preview, queued badge, and only Close + Print', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(dialog(hasContact: true));
    await tester.pumpAndSettle();

    expect(find.text('RECEIPT BODY'), findsOneWidget);
    expect(find.text('Receipt queued for delivery'), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_receipt_close')), findsOneWidget);
    expect(find.byKey(const ValueKey('btn_receipt_print')), findsOneWidget);
    for (final key in ['whatsapp', 'telegram', 'sms', 'email', 'copy']) {
      expect(find.byKey(ValueKey('btn_receipt_$key')), findsNothing, reason: key);
    }

    await tester.pumpWidget(dialog(hasContact: false));
    await tester.pumpAndSettle();
    expect(find.text('Guest Checkout (No details)'), findsOneWidget);
  });

  test('companion counter posts to the shop PC\'s n8n with the shared secret', () async {
    late http.Request sent;
    await dispatchReceiptWebhook({'invoice_id': 'INV-2'},
        env: const {
          'TILLPOST_RECEIPT_WEBHOOK_URL': 'https://shop-laptop.tail1234.ts.net/webhook/tillpost-receipt',
          'TILLPOST_PAYMENT_TOKEN': 'counter-secret',
        },
        client: MockClient((req) async {
          sent = req;
          return http.Response('ok', 200);
        }));
    expect(sent.url.toString(), 'https://shop-laptop.tail1234.ts.net/webhook/tillpost-receipt');
    expect(sent.headers['X-Tillpost-Token'], 'counter-secret');
  });

  test('dispatchReceiptWebhook posts JSON to n8n', () async {
    late http.Request sent;
    await dispatchReceiptWebhook({'invoice_id': 'INV-1', 'customer_phone': '8801712345678'},
        env: const {},
        client: MockClient((req) async {
      sent = req;
      return http.Response('ok', 200);
    }));
    expect(sent.url.toString(), localReceiptWebhookUrl);
    expect(sent.headers.containsKey('X-Tillpost-Token'), isFalse);
    expect(sent.method, 'POST');
    expect(jsonDecode(sent.body), {'invoice_id': 'INV-1', 'customer_phone': '8801712345678'});
  });

  test('dispatchReceiptWebhook reports delivery and swallows n8n being offline', () async {
    expect(
        await dispatchReceiptWebhook({'invoice_id': 'INV-1'},
            env: const {}, client: MockClient((_) async => throw const SocketException('Connection refused'))),
        isFalse);
    // n8n answers 500 when both WhatsApp and the SMS phone failed.
    expect(await dispatchReceiptWebhook({}, env: const {}, client: MockClient((_) async => http.Response('', 500))), isFalse);
    expect(await dispatchReceiptWebhook({}, env: const {}, client: MockClient((_) async => http.Response('', 200))), isTrue);
  });
}

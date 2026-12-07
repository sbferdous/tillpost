import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:http/http.dart' as http;

/// The shop PC runs n8n locally; a companion counter (fair laptop) posts to the shop PC's n8n over
/// Tailscale (TILLPOST_RECEIPT_WEBHOOK_URL, written by the installer).
const localReceiptWebhookUrl = 'http://127.0.0.1:5678/webhook/tillpost-receipt';

String receiptWebhookUrl([Map<String, String>? env]) {
  final v = (env ?? Platform.environment)['TILLPOST_RECEIPT_WEBHOOK_URL']?.trim() ?? '';
  return v.isEmpty ? localReceiptWebhookUrl : v;
}

/// Posts a completed sale to n8n for receipt delivery. Returns true once n8n confirms the WhatsApp/SMS
/// went out (or there was nothing to send); never throws, so an offline n8n can't block the cashier.
Future<bool> dispatchReceiptWebhook(Map<String, dynamic> payload, {http.Client? client, Map<String, String>? env}) async {
  final c = client ?? http.Client();
  final e = env ?? Platform.environment;
  // n8n only sends receipts for requests carrying the counters' shared secret (it can text any number).
  final token = e['TILLPOST_PAYMENT_TOKEN']?.trim() ?? '';
  try {
    final res = await c
        .post(Uri.parse(receiptWebhookUrl(e)),
            headers: {'Content-Type': 'application/json', if (token.isNotEmpty) 'X-Tillpost-Token': token},
            body: jsonEncode(payload))
        // n8n answers after trying WhatsApp, then SMS (8 s each).
        .timeout(const Duration(seconds: 40));
    if (res.statusCode >= 300) debugPrint('[ReceiptWebhook] n8n returned ${res.statusCode}');
    return res.statusCode < 300;
  } catch (e) {
    debugPrint('[ReceiptWebhook] dispatch failed: $e');
    return false;
  } finally {
    if (client == null) c.close();
  }
}

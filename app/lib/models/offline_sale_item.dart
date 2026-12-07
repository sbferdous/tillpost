// Copyright (c) 2026, Tillpost and contributors
// For license information, please see license.txt

enum SyncStatus {
  pendingSync,
  syncing,
  synced,
  failedRetryable,
  failedRequiresAttention,
}

extension SyncStatusDisplay on SyncStatus {
  String get label {
    switch (this) {
      case SyncStatus.pendingSync:
        return 'Pending Sync';
      case SyncStatus.syncing:
        return 'Syncing...';
      case SyncStatus.synced:
        return 'Synced';
      case SyncStatus.failedRetryable:
        return 'Retryable Error';
      case SyncStatus.failedRequiresAttention:
        return 'Requires Attention';
    }
  }
}

class OfflineSaleItem {
  final String clientTxId;
  final DateTime createdAt;
  final Map<String, dynamic> payload;
  final double totalAmount;
  final double paidAmount;
  final double changeAmount;
  final String? cashierName;
  final String? customerName;
  final int itemCount;
  SyncStatus status;
  String? serverInvoiceId;
  String? lastError;
  int retryCount;
  DateTime? syncedAt;

  OfflineSaleItem({
    required this.clientTxId,
    required this.createdAt,
    required this.payload,
    required this.totalAmount,
    required this.paidAmount,
    required this.changeAmount,
    this.cashierName,
    this.customerName,
    this.itemCount = 1,
    this.status = SyncStatus.pendingSync,
    this.serverInvoiceId,
    this.lastError,
    this.retryCount = 0,
    this.syncedAt,
  });

  Map<String, dynamic> toJson() => {
        'client_tx_id': clientTxId,
        'created_at': createdAt.toIso8601String(),
        'payload': payload,
        'total_amount': totalAmount,
        'paid_amount': paidAmount,
        'change_amount': changeAmount,
        'cashier_name': cashierName,
        'customer_name': customerName,
        'item_count': itemCount,
        'status': status.name,
        'server_invoice_id': serverInvoiceId,
        'last_error': lastError,
        'retry_count': retryCount,
        'synced_at': syncedAt?.toIso8601String(),
      };

  factory OfflineSaleItem.fromJson(Map<String, dynamic> json) {
    SyncStatus parsedStatus = SyncStatus.pendingSync;
    final statusStr = json['status']?.toString();
    for (final s in SyncStatus.values) {
      if (s.name == statusStr) {
        parsedStatus = s;
        break;
      }
    }

    return OfflineSaleItem(
      clientTxId: json['client_tx_id']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ?? DateTime.now(),
      payload: (json['payload'] is Map<String, dynamic>)
          ? json['payload'] as Map<String, dynamic>
          : {},
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0.0,
      paidAmount: (json['paid_amount'] as num?)?.toDouble() ?? 0.0,
      changeAmount: (json['change_amount'] as num?)?.toDouble() ?? 0.0,
      cashierName: json['cashier_name']?.toString(),
      customerName: json['customer_name']?.toString(),
      itemCount: (json['item_count'] as num?)?.toInt() ?? 1,
      status: parsedStatus,
      serverInvoiceId: json['server_invoice_id']?.toString(),
      lastError: json['last_error']?.toString(),
      retryCount: (json['retry_count'] as num?)?.toInt() ?? 0,
      syncedAt: json['synced_at'] != null ? DateTime.tryParse(json['synced_at'].toString()) : null,
    );
  }
}

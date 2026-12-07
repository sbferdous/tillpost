import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../screens/mobile/mobile_theme.dart';

import 'package:flutter/services.dart';

import '../models/receipt_model.dart';
import '../models/sale_response.dart';
import '../services/app_config.dart';
import '../services/catalog_store.dart';
import '../services/offline_queue_service.dart';
import 'receipt_dialog.dart' show normalizeBdPhone;
import '../services/payment_alert_notifier.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';
import '../state/cart_controller.dart';
import '../utils/tender_calculator.dart';
import '../utils/bd_amount_format.dart';

class SplitPaymentRow {
  String mode;
  final TextEditingController amountController;
  final TextEditingController txnIdController;

  SplitPaymentRow({this.mode = 'Cash', required double amount, String txnId = ''})
    : amountController = TextEditingController(text: amount > 0 ? amount.toStringAsFixed(0) : ''),
      txnIdController = TextEditingController(text: txnId);

  double get amount => double.tryParse(amountController.text.trim()) ?? 0.0;
  String get txnId => txnIdController.text.trim();

  void dispose() {
    amountController.dispose();
    txnIdController.dispose();
  }
}

class CashTenderModal extends StatefulWidget {
  final CartController cartController;
  final PosApiService apiService;

  const CashTenderModal({super.key, required this.cartController, required this.apiService});

  @override
  State<CashTenderModal> createState() => _CashTenderModalState();
}

class _CashTenderModalState extends State<CashTenderModal> {
  final TextEditingController _tenderController = TextEditingController();
  final TextEditingController _transactionIdController = TextEditingController();
  final FocusNode _tenderFocusNode = FocusNode();

  // Payment buttons = setting sales.payment_modes (ERPNext Modes of Payment, in the shop's order).
  static List<String> get _modes => AppConfig.instance.paymentModes.isEmpty ? const ['Cash'] : AppConfig.instance.paymentModes;
  static bool _isCashMode(String m) => AppConfig.instance.isCashMode(m);
  static String get _firstCash => _modes.firstWhere(_isCashMode, orElse: () => _modes.first);
  static String get _firstOther => _modes.firstWhere((m) => !_isCashMode(m), orElse: () => _modes.first);
  static IconData _modeIcon(String m) => switch (m) {
    'Card' || 'Credit Card' => Icons.credit_card,
    'bKash' || 'Nagad' || 'Rocket' || 'Upay' => Icons.phone_android,
    _ => _isCashMode(m) ? Icons.payments_outlined : Icons.account_balance_wallet_outlined,
  };
  String _modeLabel(String m) => switch (m) {
    'Cash' => context.loc.cash,
    'Card' => context.loc.card,
    'bKash' => context.loc.bKash,
    'Nagad' => context.loc.nagad,
    _ => m, // any other ERPNext mode shows its own name
  };

  String _selectedPaymentMode = _firstCash;
  double _tenderedAmount = 0.0;
  bool _isSubmitting = false;

  /// One id for this checkout: a second submit (retry, double key press) is recognised by the server as the same sale.
  final String _clientTxId = OfflineQueueService.generateTxId();
  String? _errorMessage;

  // Automatic payment alerts (forwarded MFS SMS / card) with manual fallback
  PaymentAlert? _autoAlert;
  Timer? _autoSubmitTimer;
  bool _auditPending = false;
  bool _completed = false;
  bool get _awaitsAlert => !_isSplitMode && !_isCashMode(_selectedPaymentMode);

  // Split Payment (Multi-Tender) state
  bool _isSplitMode = false;
  final List<SplitPaymentRow> _splitRows = [];

  double get _totalSplitTendered {
    return _splitRows.fold(0.0, (sum, row) => sum + row.amount);
  }

  double get _splitShortfall {
    final diff = _effectivePayable - _totalSplitTendered;
    return diff > 0 ? diff : 0.0;
  }

  double get _splitChange {
    final diff = _totalSplitTendered - _effectivePayable;
    return diff > 0 ? diff : 0.0;
  }

  // Loyalty Points Redemption
  bool _redeemLoyalty = false;
  bool _loyaltyEligible = false;
  int _availablePoints = 0;
  int _eligiblePoints = 0;
  double _loyaltyDiscount = 0.0;

  double get _effectivePayable {
    final base = widget.cartController.totalPayable;
    if (_redeemLoyalty && _loyaltyDiscount > 0) {
      return (base - _loyaltyDiscount).clamp(0.0, double.infinity);
    }
    return base;
  }

  @override
  void initState() {
    super.initState();
    _checkLoyaltyEligibility();
    PaymentAlertNotifier.instance.addListener(_tryMatchAlert);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        // Resume the mode a held tab was using (e.g. waiting on a bKash OTP).
        // only a mode the shop still offers (setting sales.payment_modes): a renamed/switched-off one is not resumed
        if (widget.cartController.paymentMode != _selectedPaymentMode && _modes.contains(widget.cartController.paymentMode)) {
          _onPaymentModeChanged(widget.cartController.paymentMode);
        }
        _tenderFocusNode.requestFocus();
        _tryMatchAlert();
      }
    });
  }

  /// Claims an alert for exactly this bill (same channel, ±300 s), fills the TrxID and
  /// auto-submits after 1.5 s so the cashier can still see what is being completed.
  void _tryMatchAlert() {
    if (!mounted || !_awaitsAlert || _autoAlert != null || _isSubmitting) return;
    final alert = PaymentAlertNotifier.instance.claimMatch(_effectivePayable, channel: _selectedPaymentMode);
    if (alert == null) return;
    setState(() {
      _autoAlert = alert;
      _transactionIdController.text = alert.trxId;
    });
    _autoSubmitTimer = Timer(const Duration(milliseconds: 1500), () async {
      if (!mounted || _autoAlert != alert || _isSubmitting) return;
      // The same SMS reaches every counter (shop PC + fair laptop): only the counter that claims it may use it.
      final claim = await widget.apiService.claimPaymentReference(alert.trxId, Platform.localHostname);
      if (!mounted || _autoAlert != alert) return;
      if (claim != null && !claim.claimed) {
        setState(() {
          _autoAlert = null;
          if (_transactionIdController.text == alert.trxId) _transactionIdController.clear();
          _errorMessage = 'Payment ${alert.trxId} was already used at ${claim.by ?? 'another counter'}.';
        });
        return;
      }
      _confirmSale();
    });
  }

  /// Mode or amount changed: the claimed alert no longer applies, hand it back.
  void _dropAutoAlert() {
    _autoSubmitTimer?.cancel();
    final alert = _autoAlert;
    if (alert == null) return;
    PaymentAlertNotifier.instance.release(alert);
    if (_transactionIdController.text == alert.trxId) _transactionIdController.clear();
    _autoAlert = null;
  }

  /// What lands in the payment's reference_no. Without an auto-matched alert, non-cash sales are tagged
  /// so the owner can audit how each payment was verified.
  // shortcut: the verification method rides in reference_no; move it to its own Sales Invoice field once the backend has one.
  String _paymentReference() {
    final typed = _transactionIdController.text.trim();
    if (!_awaitsAlert || _autoAlert != null) return typed;
    final tag = _auditPending ? 'AUDIT-PENDING' : 'MANUAL';
    return typed.isEmpty ? tag : '$tag:$typed';
  }

  Future<void> _checkLoyaltyEligibility() async {
    final cust = widget.cartController.customer;
    if (cust == null || !cust.isMember || cust.name.isEmpty) return;

    try {
      final summary = await widget.apiService.getCustomerLoyaltySummary(customerId: cust.name, invoiceAmount: widget.cartController.totalPayable);
      if (mounted && summary['success'] == true) {
        setState(() {
          _loyaltyEligible = summary['eligible'] == true;
          _availablePoints = (summary['available_points'] as num?)?.toInt() ?? 0;
          _eligiblePoints = (summary['eligible_redemption_points'] as num?)?.toInt() ?? 0;
          _loyaltyDiscount = (summary['eligible_discount_amount'] as num?)?.toDouble() ?? 0.0;
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    PaymentAlertNotifier.instance.removeListener(_tryMatchAlert);
    _autoSubmitTimer?.cancel();
    if (!_completed && _autoAlert != null) PaymentAlertNotifier.instance.release(_autoAlert!);
    _tenderController.dispose();
    _transactionIdController.dispose();
    _tenderFocusNode.dispose();
    for (final r in _splitRows) {
      r.dispose();
    }
    super.dispose();
  }

  void _onPaymentModeChanged(String mode) {
    widget.cartController.paymentMode = mode;
    _dropAutoAlert();
    setState(() {
      _selectedPaymentMode = mode;
      _errorMessage = null;
      if (!_isCashMode(mode)) {
        // Non-cash is exact amount
        _tenderedAmount = _effectivePayable;
        _tenderController.text = _effectivePayable.toStringAsFixed(0);
      } else {
        _tenderedAmount = double.tryParse(_tenderController.text.trim()) ?? 0.0;
      }
    });
    _tryMatchAlert();
  }

  void _onTenderChanged(String value) {
    setState(() {
      _errorMessage = null;
      _tenderedAmount = double.tryParse(value.trim()) ?? 0.0;
    });
  }

  void _setPresetTender(double amount) {
    setState(() {
      _errorMessage = null;
      _tenderedAmount = amount;
      _tenderController.text = amount.toStringAsFixed(0);
      _tenderController.selection = TextSelection.fromPosition(TextPosition(offset: _tenderController.text.length));
    });
  }

  Future<void> _confirmSale() async {
    if (_isSubmitting || _completed) return; // auto-pay and Enter can both arrive: one sale only
    final totalPayable = _effectivePayable;
    final isCash = _isCashMode(_selectedPaymentMode);

    if (_isSplitMode) {
      if (_totalSplitTendered < totalPayable) {
        setState(() {
          _errorMessage = context.loc.splitTenderShortfallError(_totalSplitTendered.toStringAsFixed(0), totalPayable.toStringAsFixed(0));
        });
        return;
      }
    } else {
      if (isCash && !TenderCalculator.isSufficient(totalPayable: totalPayable, cashTendered: _tenderedAmount)) {
        return;
      }
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final customerName = widget.cartController.customer?.name ?? 'Walk-in Customer';
      final cashierName = widget.cartController.selectedCashier?.name ?? 'Cashier';
      final txnId = _paymentReference();

      final List<Map<String, dynamic>> paymentList;
      final double paymentAmount;
      final double changeAmount;

      if (_isSplitMode) {
        paymentList = _splitRows
            .map(
              (r) => {
                'mode_of_payment': r.mode,
                'amount': r.amount,
                if (r.txnId.isNotEmpty) 'transaction_id': r.txnId,
                if (r.txnId.isNotEmpty) 'reference_no': r.txnId,
              },
            )
            .toList();
        paymentAmount = _totalSplitTendered;
        changeAmount = _splitChange;
      } else {
        paymentAmount = isCash ? _tenderedAmount : totalPayable;
        changeAmount = isCash ? TenderCalculator.calculateChange(totalPayable: totalPayable, cashTendered: _tenderedAmount) : 0.0;
        paymentList = [
          {
            'mode_of_payment': _selectedPaymentMode,
            'amount': paymentAmount,
            if (txnId.isNotEmpty) 'transaction_id': txnId,
            if (txnId.isNotEmpty) 'reference_no': txnId,
          },
        ];
      }

      final clientTxId = _clientTxId;
      final now = DateTime.now();
      final postingDate = '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final postingTime = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}:${now.second.toString().padLeft(2, '0')}';

      final payload = <String, dynamic>{
        'client_tx_id': clientTxId,
        'posting_date': postingDate,
        'posting_time': postingTime,
        'customer': customerName,
        if (normalizeBdPhone(widget.cartController.lookupText) case final phone?) 'customer_phone': phone, // the sale is saved to this customer
        // The staff code, never the name: the shop server refuses a sale whose cashier_id isn't the logged-in
        // person's code ("'Karima Akter' does not match … 'HR-EMP-00002'"), and records that person anyway.
        'cashier_id': widget.apiService.cashierId ?? widget.cartController.selectedCashier?.id ?? cashierName,
        'items': widget.cartController.items.map((ci) => ci.toSaleItemPayload()).toList(),
        if (widget.cartController.pieces.isNotEmpty) 'pieces': widget.cartController.pieces, // stickers that leave
        'payments': paymentList,
      };

      if (txnId.isNotEmpty) {
        payload['transaction_id'] = txnId;
      }

      if (_redeemLoyalty && _eligiblePoints > 0) {
        payload['redeem_loyalty_points'] = _eligiblePoints;
      }

      if (widget.cartController.isPercentageDiscount && widget.cartController.discountPercentage > 0) {
        payload['discount_percentage'] = widget.cartController.discountPercentage;
      } else if (widget.cartController.discountAmount > 0) {
        payload['discount_amount'] = widget.cartController.discountAmount;
      }

      SaleResponse response;
      try {
        // Health monitor says every backend route is down: queue now instead of waiting on a timeout.
        response = widget.apiService.link.value == BackendLink.offline
            ? SaleResponse(success: false, error: 'Network offline: no backend route reachable')
            : await widget.apiService.submitSale(payload);
      } catch (networkErr) {
        response = SaleResponse(success: false, error: 'Network submission error: $networkErr');
      }

      if (response.success) {
        CatalogStore.instance.applySale(payload); // the phone's offline copy must not sell these pieces again
        // Record online transaction into local archive
        // try {
        //   await OfflineQueueService.instance.recordOnlineSale(
        //     serverInvoiceId: response.invoiceId ?? clientTxId,
        //     clientTxId: clientTxId,
        //     payload: payload,
        //     totalAmount: totalPayable,
        //     paidAmount: paymentAmount,
        //     changeAmount: changeAmount,
        //     cashierName: cashierName,
        //     customerName: customerName,
        //     itemCount: widget.cartController.items.length,
        //   );
        // } catch (_) {}

        _completed = true;
        widget.cartController.resetSale();
        if (mounted) {
          Navigator.of(context).pop(response);
        }
      } else {
        final errText = (response.error ?? '').toLowerCase();
        final isNetworkFailure =
            errText.contains('network') ||
            errText.contains('socket') ||
            errText.contains('connection refused') ||
            errText.contains('failed host lookup') ||
            errText.contains('timed out') ||
            errText.contains('clientexception');

        if (isNetworkFailure) {
          // Load shedding fallback: Store offline locally
          await OfflineQueueService.instance.enqueueOfflineSale(
            // The password was given on this till: a below-cost discount must still be accepted when the sale syncs
            // later, after the approval has run out on the server.
            payload: {...payload, if (widget.apiService.isMasterUnlocked) 'discount_approved': true},
            totalAmount: totalPayable,
            paidAmount: paymentAmount,
            changeAmount: changeAmount,
            cashierName: cashierName,
            customerName: customerName,
            itemCount: widget.cartController.items.length,
          );

          final shop = widget.apiService.shopInfo;
          final shopName = (shop?.shopName.isNotEmpty ?? false) ? shop!.shopName : "My Shop";
          final shopLines = [
            if (shop?.fullAddress.isNotEmpty ?? false) shop!.fullAddress,
            if (shop?.phone.isNotEmpty ?? false) 'Phone: ${shop!.phone}',
            if (shop?.taxId.isNotEmpty ?? false) 'BIN: ${shop!.taxId}',
          ].map((l) => '$l\n').join();
          final returnPolicy = (shop?.returnPolicy.isNotEmpty ?? false)
              ? shop!.returnPolicy
              : 'Exchange allowed within 3 days with digital receipt intact.';
          final offlineReceipt = ReceiptModel(
            shopName: shopName,
            invoiceId: clientTxId,
            date: '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
            time: '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
            cashier: cashierName,
            customer: customerName,
            grandTotal: totalPayable,
            paidAmount: paymentAmount,
            changeAmount: changeAmount,
            paymentMode: _selectedPaymentMode,
            returnPolicy: returnPolicy,
            formattedText:
                '''
🏪 $shopName
$shopLines*** OFFLINE SALE (LOAD SHEDDING MODE) ***
Ref: #$clientTxId
Date: ${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year} ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}
Cashier: $cashierName
Customer: $customerName
────────────────────────────────────────
Total Payable:      ${taka(totalPayable)}
Amount Tendered:    ${taka(paymentAmount)}
Change:             ${taka(changeAmount)}
Payment Mode:       $_selectedPaymentMode
────────────────────────────────────────
Status: Recorded offline.
Will sync automatically when power/network restores.
Thank you for shopping with Tillpost! 🌸
''',
          );

          final offlineResponse = SaleResponse(
            success: true,
            invoiceId: clientTxId,
            grandTotal: totalPayable,
            paidAmount: paymentAmount,
            changeAmount: changeAmount,
            receipt: offlineReceipt,
            isOffline: true,
            clientTxId: clientTxId,
          );

          widget.cartController.resetSale();
          if (mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(backgroundColor: Zinc.warn, content: Text(context.loc.saleRecordedOffline(clientTxId))));
            _completed = true;
            Navigator.of(context).pop(offlineResponse);
          }
        } else {
          if (mounted) {
            setState(() {
              _errorMessage = response.error ?? 'Transaction rejected by server.';
            });
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalPayable = _effectivePayable;
    final isCash = _isCashMode(_selectedPaymentMode);
    final effectiveTendered = isCash ? _tenderedAmount : totalPayable;

    final isSufficient = _isSplitMode
        ? _totalSplitTendered >= totalPayable
        : TenderCalculator.isSufficient(totalPayable: totalPayable, cashTendered: effectiveTendered);
    final change = _isSplitMode ? _splitChange : TenderCalculator.calculateChange(totalPayable: totalPayable, cashTendered: effectiveTendered);
    final shortfall = _isSplitMode
        ? _splitShortfall
        : TenderCalculator.calculateShortfall(totalPayable: totalPayable, cashTendered: effectiveTendered);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (!_isSubmitting) {
            Navigator.of(context).pop(null);
          }
        },
        const SingleActivator(LogicalKeyboardKey.enter): () {
          if (isSufficient && !_isSubmitting) {
            _confirmSale();
          }
        },
        // Manual verify: cashier checked the customer's payment screen; don't wait for the alert.
        const SingleActivator(LogicalKeyboardKey.f9): () {
          if (_awaitsAlert && !_isSubmitting) _confirmSale();
        },
      },
      child: Dialog(
        backgroundColor: Zinc.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Zinc.border),
        ),
        child: Container(
          width: 540,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.point_of_sale, color: Zinc.accent, size: 22),
                        const SizedBox(width: 8),
                        Text(
                          isCash ? context.loc.cashTender : context.loc.checkoutPayment,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, letterSpacing: 1.0, color: Zinc.text),
                        ),
                      ],
                    ),
                    IconButton(
                      icon: Icon(Icons.close, color: Zinc.muted, size: 20),
                      onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(null),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                // Customer & Discount Summary Badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Zinc.card,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Zinc.border),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            widget.cartController.customer?.isMember == true ? Icons.verified_user : Icons.person,
                            size: 16,
                            color: widget.cartController.customer?.isMember == true ? Zinc.ok : Zinc.muted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            widget.cartController.customer?.displayName ?? context.loc.walkInCustomer,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Zinc.text),
                          ),
                          if (widget.cartController.customer?.isMember == true)
                            Container(
                              margin: const EdgeInsets.only(left: 6),
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: const Color(0xFF064E3B), borderRadius: BorderRadius.circular(4)),
                              child: Text(
                                context.loc.memberBadge,
                                style: const TextStyle(fontSize: 10, color: Color(0xFFD1FAE5), fontWeight: FontWeight.bold),
                              ),
                            ),
                        ],
                      ),
                      if (widget.cartController.discountAmount > 0)
                        Text(
                          widget.cartController.isPercentageDiscount
                              ? '${context.loc.discount} (${LocalizationService().formatNumber(widget.cartController.discountPercentage.toInt())}%): -${LocalizationService().formatCurrency(widget.cartController.discountAmount, decimal: false)}'
                              : '${context.loc.discount}: -${LocalizationService().formatCurrency(widget.cartController.discountAmount, decimal: false)}',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Zinc.accent),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Loyalty Points Redemption Card
                if (_loyaltyEligible && _eligiblePoints >= 100) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: _redeemLoyalty ? const Color(0xFF064E3B).withOpacity(0.3) : Zinc.card,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _redeemLoyalty ? const Color(0xFF059669) : Zinc.border),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Icon(Icons.stars, color: Zinc.warn, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      crossAxisAlignment: WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 4,
                                      children: [
                                        Text(
                                          context.loc.redeemLoyaltyPoints,
                                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Zinc.text),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(color: const Color(0xFF1E3A8A), borderRadius: BorderRadius.circular(4)),
                                          child: Text(
                                            context.loc.loyaltyPointsAvailable(_availablePoints.toString()),
                                            style: TextStyle(fontSize: 10, color: Zinc.info, fontWeight: FontWeight.bold),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      context.loc.applyLoyaltyDiscount(_eligiblePoints.toString(), _loyaltyDiscount.toStringAsFixed(0)),
                                      style: TextStyle(fontSize: 11, color: Zinc.muted),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch(
                          value: _redeemLoyalty,
                          activeColor: Zinc.ok,
                          onChanged: (val) {
                            _dropAutoAlert();
                            setState(() {
                              _redeemLoyalty = val;
                              if (!_isCashMode(_selectedPaymentMode)) {
                                _tenderedAmount = _effectivePayable;
                                _tenderController.text = _effectivePayable.toStringAsFixed(0);
                              }
                            });
                            _tryMatchAlert();
                          },
                        ),
                      ],
                    ),
                  ),
                ],

                // Total Payable Card
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Zinc.card,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Zinc.border),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            context.loc.totalPayableLabel,
                            style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Zinc.muted, letterSpacing: 1.0),
                          ),
                          const SizedBox(height: 2),
                          Text(context.loc.netAmountDue, style: TextStyle(fontSize: 11, color: Zinc.muted)),
                        ],
                      ),
                      Text(
                        taka(totalPayable),
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold, color: Zinc.text),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),

                // Payment Method Selector
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      context.loc.paymentMethodUpper,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Zinc.muted, letterSpacing: 0.8),
                    ),
                    InkWell(
                      onTap: () {
                        _dropAutoAlert();
                        setState(() {
                          _isSplitMode = !_isSplitMode;
                          if (_isSplitMode && _splitRows.isEmpty) {
                            final half = (_effectivePayable / 2).floorToDouble();
                            _splitRows.add(SplitPaymentRow(mode: _firstCash, amount: half));
                            _splitRows.add(SplitPaymentRow(mode: _firstOther, amount: _effectivePayable - half));
                          }
                        });
                        _tryMatchAlert();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: _isSplitMode ? const Color(0xFF1E3A8A) : Zinc.raised,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(color: _isSplitMode ? Zinc.info : Zinc.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.call_split, size: 12, color: _isSplitMode ? Zinc.info : Zinc.muted),
                            const SizedBox(width: 4),
                            Text(
                              _isSplitMode ? context.loc.splitModeActive : context.loc.splitPaymentToggle,
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: _isSplitMode ? Zinc.info : Zinc.muted),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                if (_isSplitMode) ...[
                  _buildSplitPaymentSection(totalPayable),
                ] else ...[
                  // rows of 4: any number of payment modes stays tappable
                  for (var i = 0; i < _modes.length; i += 4)
                    Padding(
                      padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
                      child: Row(
                        children: [
                          for (final (j, m) in _modes.skip(i).take(4).indexed) ...[
                            if (j > 0) const SizedBox(width: 8),
                            _buildPaymentModeBtn(m, _modeIcon(m)),
                          ],
                          for (var k = _modes.skip(i).take(4).length; k < 4 && _modes.length > 4; k++) ...[
                            const SizedBox(width: 8),
                            const Expanded(child: SizedBox()),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 14),

                  // Cash Tendered Section OR Digital Tender Details
                  if (isCash) ...[
                    Text(
                      context.loc.cashReceivedFromCustomer,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Zinc.muted, letterSpacing: 0.8),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _tenderController,
                      focusNode: _tenderFocusNode,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*'))],
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Zinc.text),
                      decoration: InputDecoration(
                        prefixText: '৳ ',
                        prefixStyle: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: Zinc.accent),
                        hintText: '0',
                        hintStyle: TextStyle(color: Zinc.muted),
                        filled: true,
                        fillColor: Zinc.card,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Zinc.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Zinc.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: Zinc.accent, width: 1.5),
                        ),
                      ),
                      onChanged: _onTenderChanged,
                      onSubmitted: (_) {
                        if (isSufficient && !_isSubmitting) {
                          _confirmSale();
                        }
                      },
                    ),
                    const SizedBox(height: 10),
                    // Quick Cash Preset Chips
                    Wrap(
                      spacing: 8,
                      children: [
                        ActionChip(
                          backgroundColor: Zinc.card,
                          side: BorderSide(color: Zinc.border),
                          label: Text(
                            LocalizationService().isBangla
                                ? '${context.loc.quickCashExact} (৳ ${LocalizationService().toBengaliDigits(totalPayable.toStringAsFixed(0))})'
                                : 'Exact (${taka(totalPayable)})',
                            style: TextStyle(color: Zinc.text, fontSize: 12),
                          ),
                          onPressed: () => _setPresetTender(totalPayable),
                        ),
                        ActionChip(
                          backgroundColor: Zinc.card,
                          side: BorderSide(color: Zinc.border),
                          label: Text(LocalizationService().formatCurrency(5000, decimal: false), style: TextStyle(color: Zinc.text, fontSize: 12)),
                          onPressed: () => _setPresetTender(5000),
                        ),
                        ActionChip(
                          backgroundColor: Zinc.card,
                          side: BorderSide(color: Zinc.border),
                          label: Text(LocalizationService().formatCurrency(10000, decimal: false), style: TextStyle(color: Zinc.text, fontSize: 12)),
                          onPressed: () => _setPresetTender(10000),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Real-Time Change / Shortfall Indicator for Cash
                    if (_tenderedAmount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          color: isSufficient ? const Color(0xFF064E3B) : const Color(0xFF451A03),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: isSufficient ? Zinc.ok : Zinc.warn),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: [
                                Icon(isSufficient ? Icons.check_circle : Icons.warning_amber, color: isSufficient ? Zinc.ok : Zinc.warn, size: 20),
                                const SizedBox(width: 8),
                                Text(
                                  isSufficient ? context.loc.changeDue.toUpperCase() : context.loc.shortfall,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    letterSpacing: 0.8,
                                    color: isSufficient ? const Color(0xFFD1FAE5) : const Color(0xFFFEF3C7),
                                  ),
                                ),
                              ],
                            ),
                            Text(
                              isSufficient ? LocalizationService().formatCurrency(change) : '- ${LocalizationService().formatCurrency(shortfall)}',
                              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: isSufficient ? Zinc.text : const Color(0xFFFCA5A5)),
                            ),
                          ],
                        ),
                      ),
                  ] else ...[
                    // Non-cash info banner
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Zinc.card,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Zinc.border),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(context.loc.paymentAmountMode(_selectedPaymentMode), style: TextStyle(fontSize: 13, color: Zinc.muted)),
                          Text(
                            '৳ ${totalPayable.toStringAsFixed(2)}',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Zinc.ok),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),

                    // Transaction ID Field
                    TextField(
                      controller: _transactionIdController,
                      style: TextStyle(color: Zinc.text, fontSize: 14),
                      decoration: InputDecoration(
                        labelText: context.loc.customerTrxIdOrLast4,
                        labelStyle: TextStyle(color: Zinc.muted, fontSize: 13),
                        hintText: context.loc.transactionIdHint,
                        hintStyle: TextStyle(color: Zinc.muted, fontSize: 13),
                        filled: true,
                        fillColor: Zinc.card,
                        prefixIcon: Icon(Icons.tag, size: 18, color: Zinc.muted),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: Zinc.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: Zinc.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: Zinc.accent, width: 1.5),
                        ),
                      ),
                      onSubmitted: (_) {
                        if (!_isSubmitting) _confirmSale();
                      },
                    ),
                    const SizedBox(height: 10),
                    _buildPaymentAlertSection(),
                  ],
                ],

                // Error Alert
                if (_errorMessage != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4C0519),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Zinc.error),
                    ),
                    child: Text(_errorMessage!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13)),
                  ),
                ],

                const SizedBox(height: 20),

                // Action Buttons
                Row(
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Zinc.muted,
                        side: BorderSide(color: Zinc.border),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(null),
                      child: Text(context.loc.cancelWithEsc),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Zinc.accent,
                          disabledBackgroundColor: Zinc.border,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        onPressed: (isSufficient && !_isSubmitting) ? _confirmSale : null,
                        child: _isSubmitting
                            ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Zinc.text))
                            : FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    const Icon(Icons.check, size: 20),
                                    const SizedBox(width: 8),
                                    Text(
                                      context.loc.confirmSale,
                                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, letterSpacing: 0.8),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(context.loc.enterShortcut, style: const TextStyle(fontSize: 12, color: Color(0xFFD1FAE5))),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Auto-match status plus the manual fallback (never blocks the counter).
  Widget _buildPaymentAlertSection() {
    final alert = _autoAlert;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey('payment_alert_status'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: alert != null ? const Color(0xFF064E3B) : Zinc.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: alert != null ? Zinc.ok : Zinc.border),
          ),
          child: Row(
            children: [
              if (alert != null) Icon(Icons.check_circle, size: 16, color: Zinc.ok) else Icon(Icons.hourglass_empty, size: 16, color: Zinc.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  alert != null ? context.loc.paymentAlertMatched(alert.trxId) : context.loc.paymentWaitingAlert(_selectedPaymentMode),
                  style: TextStyle(color: alert != null ? const Color(0xFF6EE7B7) : Zinc.muted, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        if (alert == null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('btn_manual_verify'),
            onPressed: _isSubmitting ? null : _confirmSale,
            icon: Icon(Icons.verified_user_outlined, size: 16, color: Zinc.text),
            label: Text(context.loc.manualVerifyCustomerScreen, style: TextStyle(color: Zinc.text, fontSize: 12)),
            style: OutlinedButton.styleFrom(side: BorderSide(color: Zinc.border)),
          ),
          SwitchListTile(
            key: const ValueKey('switch_audit_pending'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _auditPending,
            activeTrackColor: Zinc.warn,
            title: Text(context.loc.auditPendingDelayedSlip, style: TextStyle(color: Zinc.text, fontSize: 12)),
            subtitle: Text(context.loc.auditPendingHint, style: TextStyle(color: Zinc.muted, fontSize: 11)),
            onChanged: (v) => setState(() => _auditPending = v),
          ),
        ],
      ],
    );
  }

  Widget _buildPaymentModeBtn(String mode, IconData icon) {
    final isSelected = _selectedPaymentMode == mode;
    return Expanded(
      child: InkWell(
        onTap: () => _onPaymentModeChanged(mode),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? Zinc.accent.withValues(alpha: 0.15) : Zinc.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: isSelected ? Zinc.accent : Zinc.border, width: isSelected ? 1.5 : 1.0),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: isSelected ? Zinc.accent : Zinc.muted),
              const SizedBox(height: 4),
              Text(
                _modeLabel(mode),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? Zinc.text : Zinc.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSplitPaymentSection(double totalPayable) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Zinc.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Zinc.info.withOpacity(0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.call_split, color: Zinc.info, size: 16),
                  const SizedBox(width: 6),
                  Text(
                    context.loc.splitPaymentTenders,
                    style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ],
              ),
              TextButton.icon(
                onPressed: () {
                  setState(() {
                    final remaining = (_effectivePayable - _totalSplitTendered).clamp(0.0, double.infinity);
                    _splitRows.add(SplitPaymentRow(mode: _firstOther, amount: remaining));
                  });
                },
                icon: Icon(Icons.add, size: 14, color: Zinc.info),
                label: Text(context.loc.addTenderRow, style: TextStyle(color: Zinc.info, fontSize: 11)),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ..._splitRows.asMap().entries.map((entry) {
            final idx = entry.key;
            final row = entry.value;
            final isRowCash = _isCashMode(row.mode);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Zinc.raised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Zinc.border),
              ),
              child: Row(
                children: [
                  DropdownButton<String>(
                    value: row.mode,
                    dropdownColor: Zinc.raised,
                    underline: const SizedBox(),
                    items: [
                      for (final m in {..._modes, row.mode}) // row.mode too: a mode switched off meanwhile must not crash the list
                        DropdownMenuItem(
                          value: m,
                          child: Text(_modeLabel(m), style: TextStyle(color: Zinc.text, fontSize: 12)),
                        ),
                    ],
                    onChanged: (val) {
                      if (val != null) setState(() => row.mode = val);
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: row.amountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 13),
                      decoration: InputDecoration(
                        prefixText: '৳ ',
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                  if (!isRowCash) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: row.txnIdController,
                        style: TextStyle(color: Zinc.text, fontSize: 12),
                        decoration: InputDecoration(
                          hintText: context.loc.txnIdRefHint,
                          hintStyle: TextStyle(color: Zinc.muted, fontSize: 11),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
                        ),
                      ),
                    ),
                  ],
                  if (_splitRows.length > 1)
                    IconButton(
                      icon: Icon(Icons.delete_outline, size: 16, color: Zinc.error),
                      onPressed: () {
                        setState(() {
                          _splitRows.removeAt(idx);
                        });
                      },
                    ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _totalSplitTendered >= totalPayable ? const Color(0xFF064E3B) : const Color(0xFF451A03),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  context.loc.splitTenderSummary(_totalSplitTendered.toStringAsFixed(0), totalPayable.toStringAsFixed(0)),
                  style: TextStyle(color: Zinc.text, fontSize: 12, fontWeight: FontWeight.bold),
                ),
                Text(
                  _totalSplitTendered >= totalPayable
                      ? context.loc.splitChangeAmount(_splitChange.toStringAsFixed(0))
                      : context.loc.splitShortfallAmount(_splitShortfall.toStringAsFixed(0)),
                  style: TextStyle(
                    color: _totalSplitTendered >= totalPayable ? const Color(0xFF34D399) : const Color(0xFFFCA5A5),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

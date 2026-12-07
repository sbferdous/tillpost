import '../services/scan_beep.dart';
import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/cart_item.dart';
import '../models/cashier_model.dart';
import '../models/customer_model.dart';
import '../models/item_model.dart';
import '../models/offline_sale_item.dart';
import '../models/sale_response.dart';
import '../models/settings_models.dart';
import '../services/lan_scanner_server.dart';
import '../services/offline_queue_service.dart';
import '../services/pos_api_service.dart';
import '../services/receipt_outbox.dart';
import '../services/receipt_payload.dart';
import '../widgets/packet_picker.dart';
import '../widgets/piece_return.dart';
import '../services/localization_service.dart';
import '../state/cart_controller.dart';
import '../widgets/cash_tender_modal.dart';
import '../widgets/product_confirmation_dialog.dart';
import '../widgets/receipt_dialog.dart';
import '../utils/bd_amount_format.dart';
import '../widgets/error_bubble.dart';

class PosCashierScreen extends StatefulWidget {
  final CartController cartController;
  final PosApiService apiService;
  final VoidCallback? onNavigateToSettings;
  /// False while another screen is shown (the app keeps this one alive): phone scans are ignored then.
  final bool isActive;

  const PosCashierScreen({
    super.key,
    required this.cartController,
    required this.apiService,
    this.onNavigateToSettings,
    this.isActive = true,
  });

  @override
  State<PosCashierScreen> createState() => _PosCashierScreenState();
}

class _PosCashierScreenState extends State<PosCashierScreen> {
  // Scanner state
  final TextEditingController _barcodeController = TextEditingController();
  final FocusNode _barcodeFocusNode = FocusNode();
  int _matchHighlight = -1; // -1 = none, so a scanner's Enter still does a barcode lookup
  List<GlobalKey> _matchKeys = [];
  bool _isLoadingBarcode = false;
  String? _barcodeError;
  String? _statusBanner;

  // Customer search & quick-create state
  final TextEditingController _phoneSearchController = TextEditingController();
  final FocusNode _phoneFocusNode = FocusNode();
  final TextEditingController _quickNameController = TextEditingController();
  final TextEditingController _quickEmailController = TextEditingController();
  final TextEditingController _quickDobController = TextEditingController();
  final TextEditingController _quickDetailsController = TextEditingController();
  List<CustomerModel> _customerSuggestions = [];
  bool _isSearchingCustomer = false;
  bool _isCreatingCustomer = false;
  bool _showQuickCreate = false;
  Timer? _searchDebounce;

  // Live product search under the scanner (fallback for missing/unscannable tags)
  Timer? _productSearchDebounce;
  List<ItemModel> _productMatches = [];

  // Discount controller & mode
  final TextEditingController _discountController = TextEditingController();
  bool _isPercentageDiscount = false;
  DiscountSettingsModel _discountSettings = const DiscountSettingsModel();

  // Cashier session state
  List<CashierModel> _cashiers = [];
  bool _isLoadingCashiers = false;
  Map<String, dynamic>? _activeCashSession;

  @override
  void initState() {
    super.initState();
    _isPercentageDiscount = widget.cartController.isPercentageDiscount;
    final currentVal = _isPercentageDiscount
        ? widget.cartController.discountPercentage
        : widget.cartController.discountAmount;
    _discountController.text =
        currentVal > 0 ? currentVal.toStringAsFixed(0) : '';

    _barcodeFocusNode.onKeyEvent = _onScannerKey;
    widget.cartController.addListener(_onCartStateChanged);
    OfflineQueueService.instance.initialize();
    OfflineQueueService.instance.addListener(_onQueueChanged);
    ReceiptOutbox.instance.addListener(_onQueueChanged);
    widget.apiService.link.addListener(_onLinkChanged);
    if (!Platform.environment.containsKey('FLUTTER_TEST')) widget.apiService.startHealthMonitor();

    LanScannerServer.instance.start(
      onBarcodeScanned: (barcode) {
        if (mounted && widget.isActive) {
          _barcodeController.text = barcode;
          _handleBarcodeSubmitted(barcode);
          _refocusBarcode();
        }
      },
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refocusBarcode();
      _loadCashiers();
      _loadDiscountSettings();
      _checkActiveCashSession();
      // Warm the shop profile cache for offline receipts and the n8n payload.
      widget.apiService.getShopInfo().then((_) {}, onError: (Object e) => debugPrint('[POS] Shop profile load failed: $e'));
    });
  }

  Future<void> _loadDiscountSettings() async {
    try {
      final ds = await widget.apiService.getDiscountSettings();
      if (mounted) {
        setState(() {
          _discountSettings = ds;
          if (!ds.allowPercentageDiscount && _isPercentageDiscount) {
            _isPercentageDiscount = false;
          } else if (!ds.allowFixedDiscount && !_isPercentageDiscount) {
            _isPercentageDiscount = true;
          }
        });
      }
    } catch (_) {}
  }

  BackendLink _lastLink = BackendLink.unknown;

  /// Repaints the status pill; pushes queued sales as soon as a route comes back.
  void _onLinkChanged() {
    final now = widget.apiService.link.value;
    final reconnected = _lastLink == BackendLink.offline && now != BackendLink.offline;
    _lastLink = now;
    if (!mounted) return;
    setState(() {});
    if (reconnected && OfflineQueueService.instance.pendingCount > 0) _syncOfflineQueueNow();
  }

  void _onQueueChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadCashiers() async {
    setState(() {
      _isLoadingCashiers = true;
    });

    try {
      final list = await widget.apiService.getCashiers();
      if (mounted) {
        final activeList = list.where((c) => c.isActive && c.hasPermission('pos_access')).toList();
        setState(() {
          _cashiers = activeList;
          _isLoadingCashiers = false;

          // Sensible default behavior:
          // 1. If exactly one cashier registered -> auto-select.
          // 2. If multiple cashiers and none selected -> leave null or match existing.
          if (widget.cartController.selectedCashier == null) {
            if (_cashiers.length == 1) {
              widget.cartController.setSelectedCashier(_cashiers.first);
            }
          } else {
            final match = _cashiers.cast<CashierModel?>().firstWhere(
                  (c) => c?.id == widget.cartController.selectedCashier?.id,
                  orElse: () => null,
                );
            if (match != null) {
              widget.cartController.setSelectedCashier(match);
            } else if (_cashiers.length == 1) {
              widget.cartController.setSelectedCashier(_cashiers.first);
            }
          }
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingCashiers = false;
        });
      }
    }
  }

  Future<void> _checkActiveCashSession() async {
    try {
      final res = await widget.apiService.getActiveCashSession(registerName: 'Main Counter');
      if (mounted) {
        setState(() {
          if (res['has_active_session'] == true && res['session'] != null) {
            _activeCashSession = res['session'] as Map<String, dynamic>;
          } else {
            _activeCashSession = null;
          }
        });
      }
    } catch (e) {
      // Non-blocking: POS keeps working offline, but the failure must be visible in logs.
      debugPrint('[POS] Cash drawer shift load failed: $e');
    }
  }

  Future<void> _showCashDrawerSessionDialog() async {
    if (_activeCashSession == null) {
      // Open new session
      final openingController = TextEditingController(text: '0');
      final notesController = TextEditingController();
      bool isSubmitting = false;

      await showDialog(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: const Color(0xFF1F1F23),
            title: Row(
              children: [
                const Icon(Icons.point_of_sale, color: Color(0xFF10B981)),
                const SizedBox(width: 8),
                Text(context.loc.openCashDrawerShift, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.loc.openDrawerShiftDesc,
                    style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: openingController,
                    keyboardType: TextInputType.number,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      labelText: context.loc.openingCashBalanceLabel,
                      prefixText: '৳ ',
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: notesController,
                    style: const TextStyle(color: Colors.white, fontSize: 14),
                    decoration: InputDecoration(
                      labelText: context.loc.openingNotesLabel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: Text(context.loc.cancelUpper, style: const TextStyle(color: Colors.grey)),
              ),
              ElevatedButton.icon(
                icon: isSubmitting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.lock_open, size: 16, color: Colors.white),
                label: Text(context.loc.startShift, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                onPressed: isSubmitting
                    ? null
                    : () async {
                        final opening = double.tryParse(openingController.text.trim()) ?? 0.0;
                        setDialogState(() => isSubmitting = true);
                        try {
                          final cashier = widget.cartController.selectedCashier?.name ?? 'Operator';
                          await widget.apiService.openCashSession(
                            registerName: 'Main Counter',
                            operator: cashier,
                            openingBalance: opening,
                            notes: notesController.text.trim().isEmpty ? null : notesController.text.trim(),
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _checkActiveCashSession();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: const Color(0xFF10B981),
                                content: Text(context.loc.drawerShiftOpenedSuccess),
                              ),
                            );
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (mounted) {
                            showErrorBubble(context, context.loc.failedWithError(e.toString()));
                          }
                        }
                      },
              ),
            ],
          ),
        ),
      );
    } else {
      // Active session management & closing
      final s = _activeCashSession!;
      final opening = (s['opening_balance'] as num?)?.toDouble() ?? 0.0;
      final cashIn = (s['cash_in'] as num?)?.toDouble() ?? 0.0;
      final payouts = (s['payouts'] as num?)?.toDouble() ?? 0.0;
      final expectedCash = (s['expected_cash'] as num?)?.toDouble() ?? (opening + cashIn - payouts);

      final countedController = TextEditingController(text: expectedCash.toStringAsFixed(0));
      final notesController = TextEditingController();
      String discrepancyReason = 'Normal balancing';
      bool isSubmitting = false;

      await showDialog(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final counted = double.tryParse(countedController.text.trim()) ?? 0.0;
            final variance = counted - expectedCash;
            final hasDiscrepancy = variance.abs() > 0.01;

            return AlertDialog(
              backgroundColor: const Color(0xFF1F1F23),
              title: Row(
                children: [
                  const Icon(Icons.point_of_sale, color: Color(0xFFFBBF24)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(context.loc.drawerReconciliationTitle, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                        Text(context.loc.sessionOpenedBy(s['name']?.toString() ?? '', s['operator']?.toString() ?? 'Cashier'), style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                      ],
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141417),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: Column(
                          children: [
                            _buildShiftRow(context.loc.openingCashBalanceColon, taka(opening), Colors.white),
                            const SizedBox(height: 6),
                            _buildShiftRow(context.loc.posSalesCashIn, '+ ${taka(cashIn)}', const Color(0xFF10B981)),
                            const SizedBox(height: 6),
                            _buildShiftRow(context.loc.expensesPayouts, '- ${taka(payouts)}', const Color(0xFFF43F5E)),
                            const Divider(color: Color(0xFF27272A), height: 16),
                            _buildShiftRow(context.loc.expectedCashInDrawer, taka(expectedCash), const Color(0xFF38BDF8), isBold: true),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: countedController,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          labelText: context.loc.actualCountedCashLabel,
                          prefixText: '৳ ',
                          border: const OutlineInputBorder(),
                        ),
                        onChanged: (_) => setDialogState(() {}),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: variance == 0 ? const Color(0xFF064E3B) : (variance < 0 ? const Color(0xFF450A0A) : const Color(0xFF422006)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(context.loc.drawerVarianceColon, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                            Text(
                              variance == 0
                                  ? context.loc.varianceBalanced
                                  : (variance > 0 ? context.loc.varianceExcess(variance.toStringAsFixed(0)) : context.loc.varianceShortage(variance.abs().toStringAsFixed(0))),
                              style: TextStyle(
                                color: variance == 0 ? const Color(0xFF34D399) : (variance < 0 ? const Color(0xFFF87171) : const Color(0xFFFBBF24)),
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (hasDiscrepancy) ...[
                        const SizedBox(height: 12),
                        DropdownButtonFormField<String>(
                          value: discrepancyReason,
                          dropdownColor: const Color(0xFF27272A),
                          decoration: InputDecoration(
                            labelText: context.loc.discrepancyReasonLabel,
                            border: const OutlineInputBorder(),
                          ),
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          items: [
                            DropdownMenuItem(value: 'Normal balancing', child: Text(context.loc.reasonNormalBalancing)),
                            DropdownMenuItem(value: 'Cash shortage', child: Text(context.loc.reasonCashShortage)),
                            DropdownMenuItem(value: 'Incorrect change given', child: Text(context.loc.reasonIncorrectChange)),
                            DropdownMenuItem(value: 'Cash surplus', child: Text(context.loc.reasonCashSurplus)),
                            DropdownMenuItem(value: 'Customer tip / round-off', child: Text(context.loc.reasonCustomerTip)),
                            DropdownMenuItem(value: 'Other reason', child: Text(context.loc.reasonOther)),
                          ],
                          onChanged: (val) {
                            if (val != null) setDialogState(() => discrepancyReason = val);
                          },
                        ),
                      ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: notesController,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          labelText: context.loc.closingNotesLabel,
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                  child: Text(context.loc.keepOpen, style: const TextStyle(color: Colors.grey)),
                ),
                ElevatedButton.icon(
                  icon: isSubmitting
                      ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.lock, size: 16, color: Colors.white),
                  label: Text(context.loc.closeDrawerEndShift, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF43F5E)),
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() => isSubmitting = true);
                          try {
                            final cashier = widget.cartController.selectedCashier?.name ?? 'Operator';
                            await widget.apiService.closeCashSession(
                              sessionId: s['name']?.toString(),
                              countedCash: counted,
                              discrepancyReason: hasDiscrepancy ? discrepancyReason : null,
                              notes: notesController.text.trim().isEmpty ? null : notesController.text.trim(),
                              closedBy: cashier,
                            );
                            if (ctx.mounted) Navigator.pop(ctx);
                            await _checkActiveCashSession();
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  backgroundColor: const Color(0xFF10B981),
                                  content: Text(context.loc.drawerShiftClosedSuccess),
                                ),
                              );
                            }
                          } catch (e) {
                            setDialogState(() => isSubmitting = false);
                            if (mounted) {
                              showErrorBubble(context, context.loc.failedWithError(e.toString()));
                            }
                          }
                        },
                ),
              ],
            );
          },
        ),
      );
    }
  }

  Widget _buildShiftRow(String label, String value, Color valColor, {bool isBold = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: TextStyle(color: const Color(0xFFA1A1AA), fontSize: 12, fontWeight: isBold ? FontWeight.bold : FontWeight.normal)),
        Text(value, style: TextStyle(color: valColor, fontSize: 13, fontWeight: isBold ? FontWeight.bold : FontWeight.w600)),
      ],
    );
  }

  @override
  void dispose() {
    // Keep the listener running (payment SMS, paired phones) when the cashier opens another module.
    LanScannerServer.instance.onBarcodeScanned = null;
    widget.cartController.removeListener(_onCartStateChanged);
    OfflineQueueService.instance.removeListener(_onQueueChanged);
    ReceiptOutbox.instance.removeListener(_onQueueChanged);
    widget.apiService.link.removeListener(_onLinkChanged);
    widget.apiService.stopHealthMonitor();
    _searchDebounce?.cancel();
    _productSearchDebounce?.cancel();
    _barcodeController.dispose();
    _barcodeFocusNode.dispose();
    _phoneSearchController.dispose();
    _phoneFocusNode.dispose();
    _quickNameController.dispose();
    _quickEmailController.dispose();
    _quickDobController.dispose();
    _quickDetailsController.dispose();
    _discountController.dispose();
    super.dispose();
  }

  void _onCartStateChanged() {
    if (mounted) {
      _isPercentageDiscount = widget.cartController.isPercentageDiscount;
      final currentDiscount = _isPercentageDiscount
          ? widget.cartController.discountPercentage
          : widget.cartController.discountAmount;
      final discountText = currentDiscount > 0
          ? currentDiscount.toStringAsFixed(0)
          : '';
      if (!_isSubmittingDiscount) _setDiscountText(discountText);
      setState(() {});
    }
  }

  bool _isSubmittingDiscount = false;

  @override
  void didUpdateWidget(PosCashierScreen old) {
    super.didUpdateWidget(old);
    if (widget.isActive && !old.isActive) {
      // Back at the counter: the scanner types into the barcode box again; the till may have changed meanwhile.
      WidgetsBinding.instance.addPostFrameCallback((_) => _refocusBarcode());
      _checkActiveCashSession();
    }
  }

  void _refocusBarcode() {
    if (mounted) {
      _barcodeFocusNode.requestFocus();
    }
  }

  // ==========================================
  // Scanner-First Cashier Flow
  // ==========================================
  Future<void> _handleBarcodeSubmitted(String barcode) async {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) return;

    _barcodeController.clear();
    _productSearchDebounce?.cancel();

    setState(() {
      _productMatches = [];
      _isLoadingBarcode = true;
      _barcodeError = null;
      _statusBanner = null;
    });

    try {
      final item = await widget.apiService.lookupItem(trimmed);
      ScanBeep.ok();

      if (!mounted) return;

      // Dual-Layer Local Stock Formula: deduct pending offline quantities
      final effectiveStock = OfflineQueueService.instance.calculateEffectiveStock(
        item.itemCode,
        item.stockAvailable,
      );
      final itemWithEffectiveStock = item.copyWith(stockAvailable: effectiveStock);

      setState(() {
        _isLoadingBarcode = false;
      });

      // A piece sticker is exactly one piece: straight into the cart, once.
      if (item.pieceNo case final piece?) {
        if (widget.cartController.hasPiece(piece)) {
          ScanBeep.error();
          setState(() => _barcodeError = 'This sticker ($piece) is already in the cart.');
          return;
        }
        widget.cartController.addItemWithQty(itemWithEffectiveStock, 1);
        setState(() => _statusBanner = context.loc.itemAddedStatus(item.itemName, '1', item.sellingPrice.toStringAsFixed(0)));
        return;
      }

      // Show Product Confirmation Dialog (strict: NO silent auto-increment)
      final confirmedQty = await showDialog<int>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => ProductConfirmationDialog(item: itemWithEffectiveStock),
      );

      if (confirmedQty != null && confirmedQty > 0 && mounted) {
        widget.cartController.addItemWithQty(itemWithEffectiveStock, confirmedQty);
        setState(() {
          _statusBanner = context.loc.itemAddedStatus(
            item.itemName,
            confirmedQty.toString(),
            (item.sellingPrice * confirmedQty).toStringAsFixed(0),
          );
        });
      }
    } catch (e) {
      if (e is PieceSold && mounted) {
        // A sold piece's sticker: the customer brought it back (return, or exchange = return + scan the new one).
        ScanBeep.ok();
        setState(() => _isLoadingBarcode = false);
        try {
          final msg = await takeBackSoldPiece(context, widget.apiService, e);
          if (msg != null && mounted) setState(() => _statusBanner = msg);
        } catch (err) {
          if (mounted) setState(() => _barcodeError = '$err'.replaceAll('PosApiException: ', ''));
        }
        return;
      }
      if (e is PacketScanned && mounted) {
        // Packet sticker: pick the piece, then it goes through the normal confirm-and-add.
        ScanBeep.ok();
        setState(() => _isLoadingBarcode = false);
        final code = await pickFromPacket(context, e);
        if (code != null && mounted) await _handleBarcodeSubmitted(code);
        return;
      }
      ScanBeep.error();
      if (mounted) {
        setState(() {
          _barcodeError = e.toString().replaceAll('Exception: ', '');
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingBarcode = false;
        });
        _refocusBarcode();
      }
    }
  }

  void _onScannerTextChanged(String text) {
    _productSearchDebounce?.cancel();
    final query = text.trim();
    if (query.length < 2) {
      if (_productMatches.isNotEmpty) setState(() => _productMatches = []);
      return;
    }
    _productSearchDebounce = Timer(const Duration(milliseconds: 250), () async {
      try {
        final res = await widget.apiService.getProducts(search: query, pageLength: 12);
        // Ignore stale responses (the cashier kept typing or already submitted a barcode).
        if (!mounted || _barcodeController.text.trim() != query) return;
        setState(() {
          _productMatches = (res['products'] as List<dynamic>?)?.cast<ItemModel>() ?? [];
          _matchHighlight = -1;
          _matchKeys = List.generate(_productMatches.length, (_) => GlobalKey());
        });
      } catch (e) {
        debugPrint('[POS] Product search failed: $e');
      }
    });
  }

  KeyEventResult _onScannerKey(FocusNode node, KeyEvent event) {
    if (_productMatches.isEmpty || event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      final step = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
      setState(() => _matchHighlight = (_matchHighlight + step).clamp(0, _productMatches.length - 1));
      final ctx = _matchKeys[_matchHighlight].currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx,
            alignmentPolicy: step > 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
      }
      return KeyEventResult.handled;
    }
    if (_matchHighlight >= 0 && (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
      _addFromSearch(_productMatches[_matchHighlight]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Adds a picked search result straight to the active tab. Items already in the cart or out of
  /// stock still go through the confirmation dialog (AI_CONTEXT: no silent increments).
  void _addFromSearch(ItemModel p) {
    final stock = OfflineQueueService.instance.calculateEffectiveStock(p.itemCode, p.stockAvailable);
    final inCart = widget.cartController.items.any((ci) => ci.item.itemCode == p.itemCode);
    if (inCart || stock <= 0) {
      _handleBarcodeSubmitted(p.itemCode);
      return;
    }
    SystemSound.play(SystemSoundType.alert);
    _productSearchDebounce?.cancel();
    _barcodeController.clear();
    widget.cartController.addItemWithQty(p.copyWith(stockAvailable: stock), 1);
    setState(() {
      _productMatches = [];
      _matchHighlight = -1;
      _barcodeError = null;
      _statusBanner = context.loc.itemAddedStatus(p.itemName, '1', p.sellingPrice.toStringAsFixed(0));
    });
    _refocusBarcode();
  }

  Widget _buildProductMatches() {
    return Material(
      key: const ValueKey('scanner_product_matches'),
      color: const Color(0xFF1F1F23),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 280),
        // Eager (non-builder) list: at most 12 rows, and every row needs a context for ensureVisible.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < _productMatches.length; i++) _buildMatchTile(i),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMatchTile(int i) {
    final p = _productMatches[i];
    final stock = OfflineQueueService.instance.calculateEffectiveStock(p.itemCode, p.stockAvailable);
    return ListTile(
      key: _matchKeys.length > i ? _matchKeys[i] : null,
      dense: true,
      selected: i == _matchHighlight,
      selectedTileColor: const Color(0xFF2A080A),
      shape: const Border(bottom: BorderSide(color: Color(0xFF27272A))),
      title: Text(p.itemName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
      subtitle: Text(
          '${p.variant.isNotEmpty ? p.variant : p.itemCode}  •  ${context.loc.inStock}: ${stock.toStringAsFixed(0)} ${p.uom}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: stock > 0 ? const Color(0xFFA1A1AA) : const Color(0xFFE11D48))),
      trailing: Text(taka(p.sellingPrice),
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
      onTap: () => _addFromSearch(p),
    );
  }

  // ==========================================
  // Customer Search & Creation Flow
  // ==========================================
  void _onCustomerSearchChanged(String query) {
    _searchDebounce?.cancel();
    final trimmed = query.trim();

    if (trimmed.isEmpty) {
      setState(() {
        _customerSuggestions = [];
        _showQuickCreate = false;
        _isSearchingCustomer = false;
      });
      return;
    }

    _searchDebounce = Timer(const Duration(milliseconds: 300), () async {
      setState(() {
        _isSearchingCustomer = true;
      });

      try {
        final results = await widget.apiService.searchCustomers(trimmed);
        if (mounted) {
          setState(() {
            _customerSuggestions = results;
            // If phone/query entered but no match found, reveal quick create form
            _showQuickCreate = results.isEmpty;
            _isSearchingCustomer = false;
          });
        }
      } catch (_) {
        if (mounted) {
          setState(() {
            _customerSuggestions = [];
            _showQuickCreate = true;
            _isSearchingCustomer = false;
          });
        }
      }
    });
  }

  void _selectCustomer(CustomerModel customer) {
    widget.cartController.setCustomer(customer);
    _phoneSearchController.clear();
    setState(() {
      _customerSuggestions = [];
      _showQuickCreate = false;
      _statusBanner = context.loc.customerSelectedStatus(customer.displayName);
    });
    _refocusBarcode();
  }

  void _skipCustomer() {
    widget.cartController.setCustomer(null);
    _phoneSearchController.clear();
    setState(() {
      _customerSuggestions = [];
      _showQuickCreate = false;
      _statusBanner = context.loc.continuingWalkInStatus;
    });
    _refocusBarcode();
  }

  Future<void> _createAndSelectCustomer() async {
    final phone = _phoneSearchController.text.trim();
    final name = _quickNameController.text.trim();
    final email = _quickEmailController.text.trim();
    final dob = _quickDobController.text.trim();
    final details = _quickDetailsController.text.trim();

    if (phone.isEmpty && name.isEmpty && email.isEmpty) return;

    setState(() {
      _isCreatingCustomer = true;
    });

    try {
      final customer = await widget.apiService.createCustomer(
        phone: phone,
        name: name.isNotEmpty ? name : (phone.isNotEmpty ? phone : email),
        email: email.isNotEmpty ? email : null,
        dob: dob.isNotEmpty ? dob : null,
        details: details,
      );

      if (customer != null) {
        widget.cartController.setCustomer(customer);
        _phoneSearchController.clear();
        _quickNameController.clear();
        _quickEmailController.clear();
        _quickDobController.clear();
        _quickDetailsController.clear();

        if (mounted) {
          setState(() {
            _customerSuggestions = [];
            _showQuickCreate = false;
            _statusBanner = context.loc.customerCreatedStatus(
              customer.displayName,
              customer.isMember ? ' (★ Member)' : '',
            );
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _barcodeError = context.loc.failedCreateCustomer;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _barcodeError = context.loc.failedCreateCustomerError(e.toString());
        });
      }
    } finally {

      if (mounted) {
        setState(() {
          _isCreatingCustomer = false;
        });
        _refocusBarcode();
      }
    }
  }

  // ==========================================
  // Cash Tender & Checkout
  // ==========================================
  Future<void> _openCashTenderModal() async {
    if (widget.cartController.isEmpty) return;

    if (widget.cartController.selectedCashier == null) {
      if (_cashiers.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF450A0A),
              content: Text(
                context.loc.noCashierRegistered,
                style: const TextStyle(color: Color(0xFFFCA5A5)),
              ),
              action: widget.onNavigateToSettings != null
                  ? SnackBarAction(
                      label: context.loc.settings.toUpperCase(),
                      textColor: const Color(0xFFE11D48),
                      onPressed: widget.onNavigateToSettings!,
                    )
                  : null,
            ),
          );
        }
        return;
      }

      final CashierModel? picked = await showDialog<CashierModel>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true, // many cashiers overflow a fixed-height dialog
          backgroundColor: const Color(0xFF1F1F23),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF27272A)),
          ),
          title: Row(
            children: [
              const Icon(Icons.person_pin, color: Color(0xFFE11D48)),
              const SizedBox(width: 8),
              Text(
                context.loc.selectActiveCashier,
                style: const TextStyle(color: Colors.white, fontSize: 18),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.loc.selectCashierPrompt,
                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
              ),
              const SizedBox(height: 12),
              ..._cashiers.map(
                (c) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 14,
                    backgroundColor: const Color(0xFF2A080A),
                    child: Text(
                      c.name.isNotEmpty ? c.name[0].toUpperCase() : 'C',
                      style: const TextStyle(
                        color: Color(0xFFE11D48),
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  title: Text(c.name, style: const TextStyle(color: Colors.white)),
                  subtitle: Text(c.designation,
                      style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                  onTap: () => Navigator.of(ctx).pop(c),
                ),
              ),
            ],
          ),
        ),
      );

      if (picked != null) {
        setState(() {
          widget.cartController.setSelectedCashier(picked);
        });
      } else {
        return;
      }
    }

    if (!mounted) return;

    // Read before checkout: a successful sale resets the cart and clears the customer.
    final customer = widget.cartController.customer;
    // Selected customer first, else a valid BD number typed into the lookup box without picking a card.
    final customerPhone = normalizeBdPhone(customer?.mobileNo ?? '') ?? normalizeBdPhone(_phoneSearchController.text);
    final customerEmail = (customer?.emailId.contains('@') ?? false) ? customer!.emailId : null;
    final cart = widget.cartController;
    final payload = receiptPayload(widget.apiService, cart, phone: customerPhone, email: customerEmail);
    final SaleResponse? saleResult = await showDialog<SaleResponse?>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CashTenderModal(
        cartController: widget.cartController,
        apiService: widget.apiService,
      ),
    );

    _refocusBarcode();

    if (saleResult != null && saleResult.success) {
      _syncTabUi(); // the sale closed this tab; show the resumed held customer, if any
      // Only customers with a phone get a receipt (WhatsApp, else SMS); the outbox retries until it's delivered.
      if (customerPhone != null) {
        queueReceipt(payload, saleResult);
      }
    }

    if (saleResult != null &&
        saleResult.success &&
        saleResult.receipt != null &&
        mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => ReceiptDialog(
            receipt: saleResult.receipt!,
            hasContact: customerPhone != null || customerEmail != null),
      );
      _refocusBarcode();
    }
  }

  Future<bool> _promptManagerApproval({required String title, required String reason}) async {
    final pinController = TextEditingController();
    String? errorText;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Color(0xFF27272A)),
          ),
          title: Row(
            children: [
              const Icon(Icons.security, color: Color(0xFFF43F5E), size: 22),
              const SizedBox(width: 10),
              Text(
                title,
                style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ],
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  reason,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: pinController,
                  autofocus: true,
                  obscureText: true,
                  style: const TextStyle(color: Colors.white, fontSize: 16),
                  decoration: InputDecoration(
                    labelText: context.loc.managerMasterPasswordLabel,
                    labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
                    errorText: errorText,
                    filled: true,
                    fillColor: const Color(0xFF141417),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(context.loc.cancelUpper, style: const TextStyle(color: Color(0xFFA1A1AA))),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: () async {
                final pin = pinController.text.trim();
                if (pin.isEmpty) {
                  setDialogState(() => errorText = context.loc.passwordRequired);
                  return;
                }
                try {
                  await widget.apiService.verifyMasterControl(masterPassword: pin);
                  if (ctx.mounted) Navigator.of(ctx).pop(true);
                } catch (e) {
                  setDialogState(() => errorText = context.loc.invalidManagerPassword);
                }
              },
              child: Text(context.loc.authorizeUpper),
            ),
          ],
        ),
      ),
    );
    return result == true;
  }

  void _onDiscountChanged(String value) {
    final val = double.tryParse(value.trim()) ?? 0.0;
    _applyDiscountValidated(val, isPct: _isPercentageDiscount);
  }

  void _setPresetDiscount(double val, {bool isPct = false}) {
    _applyDiscountValidated(val, isPct: isPct);
  }

  Future<void> _applyDiscountValidated(double val, {required bool isPct}) async {
    if (val <= 0) {
      _isSubmittingDiscount = true;
      if (isPct) {
        widget.cartController.setPercentageDiscount(0);
      } else {
        widget.cartController.setDiscount(0);
      }
      _discountController.text = '';
      _isSubmittingDiscount = false;
      return;
    }

    // 1-2. Policy and store cap: a refused discount also comes off the cart (each keystroke applied one; "1000" against
    // a 500 cap would otherwise leave "100" applied while the box shows empty)
    final refusal = isPct && !_discountSettings.allowPercentageDiscount
        ? context.loc.percentageDiscountsDisabled
        : !isPct && !_discountSettings.allowFixedDiscount
            ? context.loc.flatDiscountsDisabled
            : null;
    if (refusal != null) {
      _isSubmittingDiscount = true;
      widget.cartController.setPercentageDiscount(0);
      widget.cartController.setDiscount(0);
      _isSubmittingDiscount = false;
      _discountController.text = '';
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(refusal)));
      return;
    }

    // 3. Any discount down to the buying price is fine; below it the master password is needed (server checks too).
    final cart = widget.cartController;
    final net = cart.subtotal - (isPct ? cart.subtotal * val / 100 : val);

    if (net < cart.costTotal && !widget.apiService.isMasterUnlocked) {
      final approved = await _promptManagerApproval(
        title: context.loc.belowBuyingPriceTitle,
        reason: context.loc.belowBuyingPriceReason(cart.costTotal.toStringAsFixed(0)),
      );
      if (!approved) {
        if (mounted) {
          _setDiscountText('');
          widget.cartController.setDiscount(0);
          widget.cartController.setPercentageDiscount(0);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.loc.managerAuthDeclined)),
          );
        }
        return;
      }
    }

    _isSubmittingDiscount = true;
    if (isPct) {
      widget.cartController.setPercentageDiscount(val);
    } else {
      widget.cartController.setDiscount(val);
    }
    _setDiscountText(val > 0 ? val.toStringAsFixed(0) : '');
    _isSubmittingDiscount = false;
  }

  /// Rewrite the box only when the number changed, cursor at the end: setting .text on every keystroke dropped the
  /// cursor, so the next key replaced the whole number.
  void _setDiscountText(String t) {
    if ((double.tryParse(_discountController.text) ?? 0) == (double.tryParse(t) ?? 0)) return;
    _discountController.value = TextEditingValue(text: t, selection: TextSelection.collapsed(offset: t.length));
  }

  void _clearCart() {
    widget.cartController.clear();
    setState(() {
      _barcodeError = null;
      _statusBanner = 'Cart cleared';
    });
    _refocusBarcode();
  }

  // =========================================================================
  // HOLD TABS (serve the next customer while one waits for cash / bKash OTP)
  // =========================================================================
  void _syncTabUi() {
    _phoneSearchController.text = widget.cartController.lookupText;
    setState(() {
      _customerSuggestions = [];
      _showQuickCreate = false;
      _productMatches = [];
      _barcodeError = null;
    });
    _refocusBarcode();
  }

  void _switchTab(int i) {
    if (i >= widget.cartController.tabCount) return;
    widget.cartController.lookupText = _phoneSearchController.text;
    widget.cartController.switchTab(i);
    _syncTabUi();
  }

  void _holdAndNewTab() {
    widget.cartController.lookupText = _phoneSearchController.text;
    if (widget.cartController.holdAndNewTab()) _syncTabUi();
  }

  String _tabLabel(int i) {
    final cart = widget.cartController;
    final label = 'Tab ${i + 1}';
    if (i == cart.activeTab) return label;
    final t = cart.tabAt(i);
    final phone = t.customer?.mobileNo ?? t.lookupText;
    final who = t.customer != null && phone.length < 4
        ? t.customer!.displayName
        : (phone.length >= 4 ? '…${phone.substring(phone.length - 4)}' : null);
    final units = t.items.fold<int>(0, (sum, ci) => sum + ci.qty);
    return [label, if (units > 0) '($units items)', ?who].join(' ');
  }

  /// Muted keyboard-shortcut badge, e.g. [Alt+1] or [/].
  Widget _kbdPill(String keys) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: const Color(0xFF1F1F23),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: const Color(0xFF3F3F46)),
        ),
        child: Text(keys, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 10, fontWeight: FontWeight.w600)),
      );

  /// "/" jumps to the scanner search unless the cashier is typing in a text field.
  KeyEventResult _onSlashKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.character != '/') return KeyEventResult.ignored;
    final typing = FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;
    if (typing) return KeyEventResult.ignored;
    _refocusBarcode();
    return KeyEventResult.handled;
  }

  Widget _buildTabStrip() {
    final cart = widget.cartController;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          for (var i = 0; i < cart.tabCount; i++) ...[
            Flexible(
              child: Tooltip(
                message: 'Alt+${i + 1}',
                child: ChoiceChip(
                  key: ValueKey('cart_tab_$i'),
                  label: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(_tabLabel(i), overflow: TextOverflow.ellipsis)),
                    const SizedBox(width: 6),
                    _kbdPill('Alt+${i + 1}'),
                  ]),
                  selected: i == cart.activeTab,
                  showCheckmark: false,
                  selectedColor: const Color(0xFFE11D48),
                  backgroundColor: const Color(0xFF1F1F23),
                  side: const BorderSide(color: Color(0xFF27272A)),
                  labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                  onSelected: (_) => _switchTab(i),
                ),
              ),
            ),
            const SizedBox(width: 6),
          ],
          if (cart.tabCount < CartController.maxTabs)
            IconButton(
              key: const ValueKey('btn_hold_new_tab'),
              tooltip: 'Hold / New Tab',
              icon: const Icon(Icons.add, color: Color(0xFFA1A1AA), size: 18),
              onPressed: _holdAndNewTab,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () => _switchTab(0),
        const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () => _switchTab(1),
        const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () => _switchTab(2),
        const SingleActivator(LogicalKeyboardKey.f2): _refocusBarcode,
        const SingleActivator(LogicalKeyboardKey.f12): () {
          if (widget.cartController.isNotEmpty) {
            _openCashTenderModal();
          }
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          setState(() {
            _barcodeError = null;
            _statusBanner = null;
            _customerSuggestions = [];
            _showQuickCreate = false;
            _productMatches = [];
          });
          _barcodeController.clear();
          _refocusBarcode();
        },
      },
      child: FocusScope(
        autofocus: true,
        onKeyEvent: _onSlashKey,
        child: Scaffold(
          backgroundColor: const Color(0xFF09090B),
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Column 1: Left - POS Controls, Options, Scanner Input
              SizedBox(
                width: 320,
                child: _buildLeftControlsColumn(),
              ),
              const VerticalDivider(width: 1, color: Color(0xFF27272A)),

              // Column 2: Middle - Customer Details & Sale Information
              SizedBox(
                width: 340,
                child: _buildMiddleCustomerColumn(),
              ),
              const VerticalDivider(width: 1, color: Color(0xFF27272A)),

              // Column 3: Right - Cart + Totals + Checkout
              Expanded(
                child: _buildRightCartColumn(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // OFFLINE QUEUE & SYNC STATUS UI
  // =========================================================================
  Widget _buildSyncStatusPill() {
    final queue = OfflineQueueService.instance;
    final pending = queue.pendingCount;
    final attention = queue.attentionCount;
    final syncing = queue.isSyncing;
    final link = widget.apiService.link.value;
    final receipts = ReceiptOutbox.instance.waitingCount;

    Color bgColor;
    Color borderColor;
    Color textColor;
    IconData icon;
    String text;

    if (syncing) {
      bgColor = const Color(0xFF1E3A8A).withValues(alpha: 0.3);
      borderColor = const Color(0xFF3B82F6);
      textColor = const Color(0xFF60A5FA);
      icon = Icons.sync;
      text = context.loc.syncing;
    } else if (link == BackendLink.offline) {
      bgColor = const Color(0xFF451A03);
      borderColor = const Color(0xFFF59E0B);
      textColor = const Color(0xFFFCD34D);
      icon = Icons.cloud_off;
      text = context.loc.offlineQueueActive(pending.toString());
    } else if (attention > 0) {
      bgColor = const Color(0xFF450A0A);
      borderColor = const Color(0xFFF43F5E);
      textColor = const Color(0xFFFCA5A5);
      icon = Icons.warning_amber_rounded;
      text = context.loc.syncAlertCount(attention.toString());
    } else if (pending > 0) {
      bgColor = const Color(0xFF451A03);
      borderColor = const Color(0xFFF59E0B);
      textColor = const Color(0xFFFCD34D);
      icon = Icons.cloud_upload_outlined;
      text = pending == 1
          ? context.loc.saleWaitingToSync
          : context.loc.salesWaitingToSync(pending.toString());
    } else if (receipts > 0) {
      bgColor = const Color(0xFF451A03);
      borderColor = const Color(0xFFF59E0B);
      textColor = const Color(0xFFFCD34D);
      icon = Icons.mark_email_unread_outlined;
      text = context.loc.receiptsWaiting(receipts.toString());
    } else {
      bgColor = const Color(0xFF064E3B).withValues(alpha: 0.3);
      borderColor = const Color(0xFF10B981);
      textColor = const Color(0xFF6EE7B7);
      icon = link == BackendLink.tailscale ? Icons.vpn_lock : Icons.check_circle_outline;
      text = switch (link) {
        BackendLink.lan => context.loc.lanConnected,
        BackendLink.tailscale => context.loc.tailscaleSynced,
        _ => context.loc.allSalesSynced,
      };
    }

    return InkWell(
      onTap: _showOfflineQueueDialog,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor, width: 1.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (syncing)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Color(0xFF60A5FA),
                ),
              )
            else
              Icon(icon, size: 18, color: textColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: textColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!syncing && pending > 0 && link != BackendLink.offline) ...[
              const SizedBox(width: 6),
              InkWell(
                onTap: _syncOfflineQueueNow,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF59E0B),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    context.loc.syncNow,
                    style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ] else ...[
              Icon(Icons.chevron_right, size: 14, color: textColor.withValues(alpha: 0.6)),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _syncOfflineQueueNow() async {
    final result = await OfflineQueueService.instance.syncPendingSales(widget.apiService);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.failedCount > 0
              ? context.loc.syncResultFailed(result.newlySynced.toString(), result.failedCount.toString(), result.message)
              : context.loc.syncResultSuccess(result.newlySynced.toString(), result.duplicateCount.toString()),
        ),
        backgroundColor: result.failedCount > 0
            ? const Color(0xFFF43F5E)
            : const Color(0xFF10B981),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  Widget _buildLanScannerStatusPill() {
    return ValueListenableBuilder<String?>(
      valueListenable: LanScannerServer.instance.serverAddress,
      builder: (context, address, _) {
        final isRunning = LanScannerServer.instance.isRunning.value;
        return Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: const Color(0xFF111827),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isRunning ? const Color(0xFF3B82F6) : const Color(0xFF374151),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.phone_android,
                size: 14,
                color: isRunning ? const Color(0xFF60A5FA) : const Color(0xFF9CA3AF),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  address != null ? context.loc.mobileScannerAddress(address) : context.loc.mobileScannerStandby,
                  style: const TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF93C5FD),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ValueListenableBuilder<int>(
                valueListenable: LanScannerServer.instance.totalScansReceived,
                builder: (context, scans, _) {
                  if (scans == 0) return const SizedBox.shrink();
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E3A8A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      context.loc.scansCount(scans.toString()),
                      style: const TextStyle(
                        fontSize: 9,
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _showOfflineQueueDialog() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final queue = OfflineQueueService.instance;
            final all = queue.allItems;
            final pendingCount = queue.pendingCount;
            final attentionCount = queue.attentionCount;
            final isSyncing = queue.isSyncing;

            return Dialog(
              backgroundColor: const Color(0xFF1F1F23),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: Color(0xFF27272A)),
              ),
              child: Container(
                width: 720,
                constraints: const BoxConstraints(maxHeight: 640),
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Header
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2A080A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFE11D48)),
                          ),
                          child: const Icon(
                            Icons.cloud_sync_outlined,
                            color: Color(0xFFE11D48),
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.loc.offlineQueueTitle,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                context.loc.offlineQueueSubtitle,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFFA1A1AA),
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: Color(0xFFA1A1AA), size: 20),
                          onPressed: () => Navigator.of(dialogContext).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Metrics Strip
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141417),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              _buildQueueMetric(context.loc.totalLogged, '${all.length}', const Color(0xFFE5E7EB)),
                              const SizedBox(width: 20),
                              _buildQueueMetric(
                                context.loc.pendingSync,
                                '$pendingCount',
                                pendingCount > 0 ? const Color(0xFFF59E0B) : const Color(0xFFA1A1AA),
                              ),
                              const SizedBox(width: 20),
                              _buildQueueMetric(
                                context.loc.synced,
                                '${all.where((s) => s.status == SyncStatus.synced).length}',
                                const Color(0xFF10B981),
                              ),
                              if (attentionCount > 0) ...[
                                const SizedBox(width: 20),
                                _buildQueueMetric(context.loc.requiresAttention, '$attentionCount', const Color(0xFFF43F5E)),
                              ],
                              if (ReceiptOutbox.instance.waitingCount > 0) ...[
                                const SizedBox(width: 20),
                                _buildQueueMetric(context.loc.receiptsWaitingLabel, '${ReceiptOutbox.instance.waitingCount}',
                                    const Color(0xFFF59E0B)),
                              ],
                            ],
                          ),
                          const SizedBox(height: 10),
                          const Divider(height: 1, color: Color(0xFF27272A)),
                          const SizedBox(height: 10),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (pendingCount > 0) ...[
                                FilledButton.icon(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFD97706),
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                  ),
                                  icon: isSyncing
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black),
                                        )
                                      : const Icon(Icons.sync, size: 14),
                                  label: Text(
                                    isSyncing ? context.loc.syncing : context.loc.syncPendingCount(pendingCount.toString()),
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                                  ),
                                  onPressed: isSyncing
                                      ? null
                                      : () async {
                                          setDialogState(() {});
                                          final res = await queue.syncPendingSales(widget.apiService);
                                          if (mounted) {
                                            setDialogState(() {});
                                            setState(() {});
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(
                                                content: Text(res.message),
                                                backgroundColor: res.failedCount > 0
                                                    ? const Color(0xFFF43F5E)
                                                    : const Color(0xFF10B981),
                                              ),
                                            );
                                          }
                                        },
                                ),
                                const SizedBox(width: 8),
                              ],
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFA1A1AA),
                                  side: const BorderSide(color: Color(0xFF3F3F46)),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                                ),
                                icon: const Icon(Icons.cleaning_services, size: 14),
                                label: Text(context.loc.pruneSynced, style: const TextStyle(fontSize: 11)),
                                onPressed: () async {
                                  await queue.clearSynced();
                                  setDialogState(() {});
                                  setState(() {});
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Sales List
                    Expanded(
                      child: all.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.inbox_outlined, size: 40, color: Color(0xFF555555)),
                                  const SizedBox(height: 8),
                                  Text(
                                    context.loc.noOfflineTxns,
                                    style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
                                  ),
                                ],
                              ),
                            )
                          : ListView.separated(
                              itemCount: all.length,
                              separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFF27272A)),
                              itemBuilder: (context, index) {
                                final item = all[index];
                                return _buildQueueItemTile(item);
                              },
                            ),
                    ),

                    const SizedBox(height: 12),
                    const Divider(height: 1, color: Color(0xFF27272A)),
                    const SizedBox(height: 12),

                    // Footer
                    Row(
                      children: [
                        const Icon(Icons.info_outline, size: 14, color: Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            context.loc.offlineQueueFooterNotice,
                            style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          child: Text(context.loc.close, style: const TextStyle(color: Colors.white)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildQueueMetric(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
        const SizedBox(height: 2),
        Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ],
    );
  }

  Widget _buildQueueItemTile(OfflineSaleItem item) {
    Color badgeBg;
    Color badgeBorder;
    Color badgeText;
    String badgeLabel;

    switch (item.status) {
      case SyncStatus.synced:
        badgeBg = const Color(0xFF064E3B);
        badgeBorder = const Color(0xFF10B981);
        badgeText = const Color(0xFF6EE7B7);
        badgeLabel = 'SYNCED';
        break;
      case SyncStatus.pendingSync:
        badgeBg = const Color(0xFF451A03);
        badgeBorder = const Color(0xFFF59E0B);
        badgeText = const Color(0xFFFCD34D);
        badgeLabel = 'PENDING';
        break;
      case SyncStatus.syncing:
        badgeBg = const Color(0xFF1E3A8A);
        badgeBorder = const Color(0xFF3B82F6);
        badgeText = const Color(0xFF93C5FD);
        badgeLabel = 'SYNCING';
        break;
      case SyncStatus.failedRetryable:
        badgeBg = const Color(0xFF451A03);
        badgeBorder = const Color(0xFFD97706);
        badgeText = const Color(0xFFFDE68A);
        badgeLabel = 'RETRY';
        break;
      case SyncStatus.failedRequiresAttention:
        badgeBg = const Color(0xFF450A0A);
        badgeBorder = const Color(0xFFF43F5E);
        badgeText = const Color(0xFFFCA5A5);
        badgeLabel = 'ALERT';
        break;
    }

    final dateStr =
        '${item.createdAt.year}-${item.createdAt.month.toString().padLeft(2, '0')}-${item.createdAt.day.toString().padLeft(2, '0')} ${item.createdAt.hour.toString().padLeft(2, '0')}:${item.createdAt.minute.toString().padLeft(2, '0')}';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: badgeBorder),
            ),
            child: Text(
              badgeLabel,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: badgeText),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      item.clientTxId,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      dateStr,
                      style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  context.loc.offlineTxnItemDesc(
                    item.customerName ?? context.loc.walkInCustomer,
                    item.cashierName ?? 'Counter',
                    item.itemCount.toString(),
                  ),
                  style: const TextStyle(fontSize: 11, color: Color(0xFF71717A)),
                ),
                if (item.serverInvoiceId != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    context.loc.erpnextInvoiceIdDesc(item.serverInvoiceId!),
                    style: const TextStyle(fontSize: 11, color: Color(0xFF10B981), fontWeight: FontWeight.w500),
                  ),
                ],
                if (item.lastError != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    context.loc.offlineTxnErrorDesc(item.lastError!),
                    style: const TextStyle(fontSize: 11, color: Color(0xFFF43F5E)),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            taka(item.totalAmount),
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // LEFT COLUMN: POS Controls & Scanner Input
  // =========================================================================
  Widget _buildLeftControlsColumn() {
    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Counter & Cashier Session Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: const BoxDecoration(
                            color: Color(0xFF10B981),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          context.loc.shiftActive,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141417),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: const Text(
                        'Counter 01',
                        style: TextStyle(fontSize: 10, color: Color(0xFFA1A1AA)),
                      ),
                    ),
                    InkWell(
                      onTap: _showCashDrawerSessionDialog,
                      borderRadius: BorderRadius.circular(4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                        decoration: BoxDecoration(
                          color: _activeCashSession != null ? const Color(0xFF064E3B) : const Color(0xFF1F1F23),
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: _activeCashSession != null ? const Color(0xFF10B981) : const Color(0xFF555555),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.point_of_sale, size: 10, color: _activeCashSession != null ? const Color(0xFF10B981) : const Color(0xFFA1A1AA)),
                            const SizedBox(width: 3),
                            Text(
                              _activeCashSession != null ? context.loc.drawerCash : context.loc.openDrawerShift,
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: _activeCashSession != null ? const Color(0xFF10B981) : const Color(0xFFA1A1AA),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text(
                      context.loc.cashierLabel,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFA1A1AA),
                      ),
                    ),
                    Expanded(
                      child: _isLoadingCashiers
                          ? const SizedBox(
                              height: 16,
                              width: 16,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Color(0xFFE11D48),
                                  ),
                                ),
                              ),
                            )
                          : _cashiers.isEmpty
                              ? Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        context.loc.unassigned,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFFF43F5E),
                                        ),
                                      ),
                                    ),
                                    if (widget.onNavigateToSettings != null)
                                      InkWell(
                                        onTap: widget.onNavigateToSettings,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                          child: Text(
                                            context.loc.addPlus,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Color(0xFFE11D48),
                                              fontWeight: FontWeight.bold,
                                              decoration: TextDecoration.underline,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                )
                              : DropdownButtonHideUnderline(
                                  child: DropdownButton<CashierModel>(
                                    isExpanded: true,
                                    isDense: true,
                                    dropdownColor: const Color(0xFF1F1F23),
                                    value: widget.cartController.selectedCashier != null &&
                                            _cashiers.any((c) => c.id == widget.cartController.selectedCashier!.id)
                                        ? _cashiers.firstWhere(
                                            (c) => c.id == widget.cartController.selectedCashier!.id)
                                        : null,
                                    hint: Text(
                                      context.loc.selectCashierDropdown,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        color: Color(0xFFE11D48),
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.arrow_drop_down,
                                      color: Color(0xFFE11D48),
                                      size: 20,
                                    ),
                                    items: _cashiers.map((c) {
                                      return DropdownMenuItem<CashierModel>(
                                        value: c,
                                        child: Text(
                                          c.name,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white,
                                          ),
                                        ),
                                      );
                                    }).toList(),
                                    onChanged: (selected) {
                                      setState(() {
                                        widget.cartController.setSelectedCashier(selected);
                                      });
                                    },
                                  ),
                                ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFF27272A)),
                const SizedBox(height: 10),
                _buildSyncStatusPill(),
                _buildLanScannerStatusPill(),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Scanner Input Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.qr_code_scanner,
                            color: Color(0xFFE11D48), size: 18),
                        const SizedBox(width: 6),
                        Text(
                          context.loc.scannerTitle,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.8,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141417),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Text(
                        context.loc.f2Shortcut,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFE11D48),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _barcodeController,
                  focusNode: _barcodeFocusNode,
                  autofocus: true,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                  decoration: InputDecoration(
                    hintText: context.loc.scanBarcodeHint,
                    hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                    filled: true,
                    fillColor: const Color(0xFF141417),
                    prefixIcon: const Icon(Icons.barcode_reader,
                        color: Color(0xFFA1A1AA), size: 20),
                    suffixIcon: _isLoadingBarcode
                        ? const Padding(
                            padding: EdgeInsets.all(12),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFFE11D48),
                              ),
                            ),
                          )
                        : Row(mainAxisSize: MainAxisSize.min, children: [
                            _kbdPill('/'),
                            IconButton(
                              icon: const Icon(Icons.clear,
                                  size: 16, color: Color(0xFF71717A)),
                              onPressed: () => _barcodeController.clear(),
                            ),
                          ]),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFF27272A)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide: const BorderSide(color: Color(0xFF27272A)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                      borderSide:
                          const BorderSide(color: Color(0xFFE11D48), width: 1.5),
                    ),
                  ),
                  onChanged: _onScannerTextChanged,
                  onSubmitted: (text) => _matchHighlight >= 0 && _matchHighlight < _productMatches.length
                      ? _addFromSearch(_productMatches[_matchHighlight])
                      : _handleBarcodeSubmitted(text),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_productMatches.isNotEmpty) ...[
            _buildProductMatches(),
            const SizedBox(height: 12),
          ],

          // Status & Error Banners
          if (_barcodeError != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF2A080A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE11D48)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.error_outline,
                      color: Color(0xFFE11D48), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _barcodeError!,
                      style: const TextStyle(
                          color: Color(0xFFFFA8A8), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),

          if (_statusBanner != null)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF0A2E1E),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF10B981)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      color: Color(0xFF10B981), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _statusBanner!,
                      style: const TextStyle(
                          color: Color(0xFFD1FAE5), fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),

          const Spacer(),

          // Bottom Shortcuts Info & Policy
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.keyboard, size: 14, color: Color(0xFFA1A1AA)),
                    const SizedBox(width: 6),
                    Text(
                      context.loc.keyboardShortcutsTitle,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6,
                        color: Color(0xFFA1A1AA),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  context.loc.keyboardShortcutsHelp,
                  style: const TextStyle(fontSize: 11, color: Color(0xFFD4D4D8)),
                ),
                const SizedBox(height: 8),
                const Divider(height: 1, color: Color(0xFF27272A)),
                const SizedBox(height: 8),
                Text(
                  context.loc.exchangePolicyNotice,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF71717A)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // MIDDLE COLUMN: Customer Details & Sale Information
  // =========================================================================
  Widget _buildMiddleCustomerColumn() {
    final activeCustomer = widget.cartController.customer;

    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTabStrip(),
          // Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.person, color: Color(0xFFE11D48), size: 18),
                  const SizedBox(width: 6),
                  Text(
                    context.loc.customerTitle,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.8,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFA1A1AA),
                  side: const BorderSide(color: Color(0xFF27272A)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6)),
                ),
                icon: const Icon(Icons.person_off, size: 13),
                label: Text(context.loc.skip,
                    style: const TextStyle(fontSize: 11)),
                onPressed: _skipCustomer,
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Active Customer Badge or Walk-in State
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: activeCustomer != null
                    ? const Color(0xFFE11D48)
                    : const Color(0xFF27272A),
              ),
            ),
            child: activeCustomer != null
                ? Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                          color: Color(0xFF2A080A),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(Icons.verified,
                            color: Color(0xFFE11D48), size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    activeCustomer.displayName,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (activeCustomer.isMember) ...[
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF064E3B),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                          color: const Color(0xFF10B981)),
                                    ),
                                    child: Text(
                                      context.loc.memberStarBadge,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFFD1FAE5),
                                      ),
                                    ),
                                  ),
                                  if (activeCustomer.classification.isNotEmpty && activeCustomer.classification != 'New') ...[
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: activeCustomer.classification == 'VIP'
                                            ? const Color(0xFF78350F)
                                            : (activeCustomer.classification == 'Regular'
                                                ? const Color(0xFF1E3A8A)
                                                : const Color(0xFF374151)),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        activeCustomer.classification,
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                          color: activeCustomer.classification == 'VIP'
                                              ? const Color(0xFFFDE68A)
                                              : (activeCustomer.classification == 'Regular'
                                                  ? const Color(0xFFBFDBFE)
                                                  : const Color(0xFFD1D5DB)),
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ],
                            ),
                            if (activeCustomer.availablePoints > 0 || activeCustomer.outstandingBalance > 0)
                              Padding(
                                padding: const EdgeInsets.only(top: 2, bottom: 2),
                                child: Row(
                                  children: [
                                    if (activeCustomer.availablePoints > 0)
                                      Text(
                                        context.loc.customerPointsBadge(activeCustomer.availablePoints.toString(), activeCustomer.pointsValue.toStringAsFixed(0)),
                                        style: const TextStyle(fontSize: 11, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold),
                                      ),
                                    if (activeCustomer.availablePoints > 0 && activeCustomer.outstandingBalance > 0)
                                      const Text(' • ', style: TextStyle(color: Color(0xFF71717A))),
                                    if (activeCustomer.outstandingBalance > 0)
                                      Text(
                                        context.loc.customerDueBadge(activeCustomer.outstandingBalance.toStringAsFixed(0)),
                                        style: const TextStyle(fontSize: 11, color: Color(0xFFF87171), fontWeight: FontWeight.bold),
                                      ),
                                  ],
                                ),
                              ),
                            if (activeCustomer.mobileNo.isNotEmpty)
                              Text(
                                context.loc.customerMobileBadge(activeCustomer.mobileNo),
                                style: const TextStyle(
                                    fontSize: 12, color: Color(0xFFA1A1AA)),
                              ),
                            if (activeCustomer.emailId.isNotEmpty)
                              Text(
                                context.loc.customerEmailBadge(activeCustomer.emailId),
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFFA1A1AA)),
                              ),
                            if (activeCustomer.dob.isNotEmpty)
                              Text(
                                context.loc.customerDobBadge(activeCustomer.dob),
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFFA1A1AA)),
                              ),
                            if (activeCustomer.details.isNotEmpty)
                              Text(
                                activeCustomer.details,
                                style: const TextStyle(
                                    fontSize: 11, color: Color(0xFF71717A)),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close,
                            size: 18, color: Color(0xFFA1A1AA)),
                        tooltip: context.loc.clearCustomerTooltip,
                        onPressed: _skipCustomer,
                      ),
                    ],
                  )
                : Row(
                    children: [
                      const Icon(Icons.account_circle,
                          color: Color(0xFFA1A1AA), size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.loc.walkInCustomer,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              context.loc.guestNoPhone,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF71717A)),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),

          // Customer Phone Search Input
          Text(
            context.loc.lookupMobileNumberTitle,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              letterSpacing: 0.8,
              color: Color(0xFFA1A1AA),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('customer_lookup_field'),
            controller: _phoneSearchController,
            focusNode: _phoneFocusNode,
            keyboardType: TextInputType.phone,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
            decoration: InputDecoration(
              hintText: context.loc.customerSearchHint,
              hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
              filled: true,
              fillColor: const Color(0xFF1F1F23),
              prefixIcon:
                  const Icon(Icons.search, color: Color(0xFFA1A1AA), size: 18),
              suffixIcon: _isSearchingCustomer
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFE11D48),
                        ),
                      ),
                    )
                  : (_phoneSearchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear,
                              size: 16, color: Color(0xFF71717A)),
                          onPressed: () {
                            _phoneSearchController.clear();
                            _onCustomerSearchChanged('');
                          },
                        )
                      : null),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFF27272A)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFF27272A)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide:
                    const BorderSide(color: Color(0xFFE11D48), width: 1.5),
              ),
            ),
            onChanged: _onCustomerSearchChanged,
          ),
          const SizedBox(height: 12),

          // Suggestions List or Quick Create Form
          Expanded(
            child: _customerSuggestions.isNotEmpty
                ? Material(
                    color: const Color(0xFF1F1F23),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                      side: const BorderSide(color: Color(0xFF27272A)),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListView.separated(
                      itemCount: _customerSuggestions.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: Color(0xFF27272A)),
                      itemBuilder: (context, index) {
                        final c = _customerSuggestions[index];
                        return ListTile(
                          dense: true,
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  c.displayName,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (c.isMember) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 5, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF064E3B),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    context.loc.memberStarBadge,
                                    style: const TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFFD1FAE5),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            c.mobileNo.isNotEmpty
                                ? '${context.loc.customerMobileBadge(c.mobileNo)}${c.emailId.isNotEmpty ? ' | ${c.emailId}' : ''}'
                                : (c.emailId.isNotEmpty
                                    ? context.loc.customerEmailBadge(c.emailId)
                                    : c.name),
                            style: const TextStyle(
                                fontSize: 11, color: Color(0xFFA1A1AA)),
                          ),
                          trailing: const Icon(Icons.arrow_forward_ios,
                              size: 12, color: Color(0xFFA1A1AA)),
                          onTap: () => _selectCustomer(c),
                        );
                      },
                    ),
                  )
                : (_showQuickCreate
                    ? Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1F1F23),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.person_add,
                                      color: Color(0xFFE11D48), size: 18),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      context.loc.quickCreateCustomerTitle,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 0.8,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _quickNameController,
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.white),
                                decoration: InputDecoration(
                                  labelText: context.loc.customerNameLabel,
                                  labelStyle: const TextStyle(
                                      color: Color(0xFFA1A1AA), fontSize: 12),
                                  filled: true,
                                  fillColor: const Color(0xFF141417),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                        color: Color(0xFF27272A)),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _quickEmailController,
                                keyboardType: TextInputType.emailAddress,
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.white),
                                decoration: InputDecoration(
                                  labelText: context.loc.emailOptionalLabel,
                                  labelStyle: const TextStyle(
                                      color: Color(0xFFA1A1AA), fontSize: 12),
                                  filled: true,
                                  fillColor: const Color(0xFF141417),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                        color: Color(0xFF27272A)),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _quickDobController,
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.white),
                                decoration: InputDecoration(
                                  labelText: context.loc.dobOptionalLabel,
                                  labelStyle: const TextStyle(
                                      color: Color(0xFFA1A1AA), fontSize: 12),
                                  filled: true,
                                  fillColor: const Color(0xFF141417),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                        color: Color(0xFF27272A)),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _quickDetailsController,
                                style: const TextStyle(
                                    fontSize: 13, color: Colors.white),
                                decoration: InputDecoration(
                                  labelText: context.loc.notesOptionalLabel,
                                  labelStyle: const TextStyle(
                                      color: Color(0xFFA1A1AA), fontSize: 12),
                                  filled: true,
                                  fillColor: const Color(0xFF141417),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(6),
                                    borderSide: const BorderSide(
                                        color: Color(0xFF27272A)),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFE11D48),
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 12),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6)),
                                ),
                                icon: _isCreatingCustomer
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white),
                                      )
                                    : const Icon(Icons.save, size: 16),
                                label: Text(context.loc.saveSelectCustomer,
                                    style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold)),
                                onPressed: _isCreatingCustomer
                                    ? null
                                    : _createAndSelectCustomer,
                              ),
                            ],
                          ),
                        ),
                      )
                    : Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1F1F23),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF27272A)),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.phone_iphone,
                                size: 36, color: Color(0xFF3F3F46)),
                            const SizedBox(height: 12),
                            Text(
                              context.loc.searchCustomerHelp1,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFFA1A1AA)),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              context.loc.searchCustomerHelp2,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 11, color: Color(0xFF71717A)),
                            ),
                          ],
                        ),
                      )),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // RIGHT COLUMN: Current Cart + Totals + Checkout
  // =========================================================================
  Widget _buildRightCartColumn() {
    final items = widget.cartController.items;
    final totalPayable = widget.cartController.totalPayable;
    final subtotal = widget.cartController.subtotal;
    final discount = widget.cartController.discountAmount;

    return Container(
      color: const Color(0xFF09090B),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Cart Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.shopping_bag_outlined,
                        color: Color(0xFFE11D48), size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        context.loc.currentCartTitle,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: Colors.white,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2A080A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFE11D48)),
                      ),
                      child: Text(
                        '${items.length}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFFE11D48),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (items.isNotEmpty)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF43F5E),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                  ),
                  icon: const Icon(Icons.delete_sweep, size: 16),
                  label: Text(context.loc.clear,
                      style: const TextStyle(fontSize: 12)),
                  onPressed: _clearCart,
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Line Items List
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.remove_shopping_cart_outlined,
                            size: 48, color: Colors.grey[800]),
                        const SizedBox(height: 16),
                        Text(
                          context.loc.cartEmpty,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFFA1A1AA),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          context.loc.scanBarcodeOrSelect,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF71717A),
                          ),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: Color(0xFF27272A)),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _buildCartItemRow(item);
                    },
                  ),
          ),
          const SizedBox(height: 16),

          // Discount Selector (Supports % and ৳)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.discount_outlined,
                            size: 16, color: Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Text(
                          _isPercentageDiscount
                              ? '${context.loc.discount} (%):'
                              : '${context.loc.discount} (৳):',
                          style: const TextStyle(
                              fontSize: 12, color: Color(0xFFA1A1AA)),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_discountSettings.allowFixedDiscount)
                          InkWell(
                            onTap: () {
                              if (_isPercentageDiscount) {
                                setState(() {
                                  _isPercentageDiscount = false;
                                });
                                widget.cartController.setDiscount(0);
                                _discountController.text = '';
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: !_isPercentageDiscount
                                    ? const Color(0xFFE11D48)
                                    : const Color(0xFF1F1F23),
                                borderRadius: BorderRadius.horizontal(
                                    left: const Radius.circular(4),
                                    right: _discountSettings.allowPercentageDiscount ? Radius.zero : const Radius.circular(4)),
                                border: Border.all(
                                  color: !_isPercentageDiscount
                                      ? const Color(0xFFE11D48)
                                      : const Color(0xFF27272A),
                                ),
                              ),
                              child: Text(
                                context.loc.flatDiscountToggle,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: !_isPercentageDiscount
                                      ? Colors.white
                                      : const Color(0xFFA1A1AA),
                                ),
                              ),
                            ),
                          ),
                        if (_discountSettings.allowPercentageDiscount)
                          InkWell(
                            onTap: () {
                              if (!_isPercentageDiscount) {
                                setState(() {
                                  _isPercentageDiscount = true;
                                });
                                widget.cartController.setPercentageDiscount(0);
                                _discountController.text = '';
                              }
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: _isPercentageDiscount
                                    ? const Color(0xFFE11D48)
                                    : const Color(0xFF1F1F23),
                                borderRadius: BorderRadius.horizontal(
                                    left: _discountSettings.allowFixedDiscount ? Radius.zero : const Radius.circular(4),
                                    right: const Radius.circular(4)),
                                border: Border.all(
                                  color: _isPercentageDiscount
                                      ? const Color(0xFFE11D48)
                                      : const Color(0xFF27272A),
                                ),
                              ),
                              child: Text(
                                context.loc.percentDiscountToggle,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: _isPercentageDiscount
                                      ? Colors.white
                                      : const Color(0xFFA1A1AA),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(
                      width: 80,
                      height: 32,
                      child: TextField(
                        controller: _discountController,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                        decoration: InputDecoration(
                          prefixText: _isPercentageDiscount ? '% ' : '৳ ',
                          prefixStyle: const TextStyle(
                              fontSize: 12, color: Color(0xFFE11D48)),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          filled: true,
                          fillColor: const Color(0xFF1F1F23),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(6),
                            borderSide:
                                const BorderSide(color: Color(0xFF27272A)),
                          ),
                        ),
                        onChanged: _onDiscountChanged,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Wrap(
                          spacing: 6,
                          children: _isPercentageDiscount
                              ? [
                                  _buildDiscountChip(0, isPct: true),
                                  ..._discountSettings.presetPercentages
                                      .map((p) => _buildDiscountChip(p, isPct: true)),
                                ]
                              : [
                                  _buildDiscountChip(0),
                                  _buildDiscountChip(100),
                                  _buildDiscountChip(200),
                                  _buildDiscountChip(500),
                                ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Totals Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(context.loc.subtotal,
                        style:
                            const TextStyle(fontSize: 13, color: Color(0xFFA1A1AA))),
                    Text(taka(subtotal),
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: Colors.white)),
                  ],
                ),
                if (discount > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        _isPercentageDiscount
                            ? '${context.loc.discount} (${widget.cartController.discountPercentage.toStringAsFixed(0)}%)'
                            : context.loc.discount,
                        style: const TextStyle(
                            fontSize: 13, color: Color(0xFFE11D48)),
                      ),
                      Text('- ${taka(discount)}',
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFE11D48))),
                    ],
                  ),
                ],
                if (widget.cartController.vatAmount > 0) ...[
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('VAT', style: TextStyle(fontSize: 13, color: Color(0xFFA1A1AA))),
                      Text('+ ${taka(widget.cartController.vatAmount)}',
                          key: const ValueKey('cart_vat'),
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()])),
                    ],
                  ),
                ],
                const SizedBox(height: 10),
                const Divider(height: 1, color: Color(0xFF27272A)),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        context.loc.netPayable.toUpperCase(),
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.8,
                          color: Colors.white,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        taka(totalPayable),
                        style: const TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Checkout Button
          SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFE11D48),
                disabledBackgroundColor: const Color(0xFF27272A),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              onPressed: items.isNotEmpty ? _openCashTenderModal : null,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.point_of_sale, size: 22),
                    const SizedBox(width: 10),
                    Text(
                      items.isNotEmpty
                          ? context.loc.payCheckoutWithTotal(totalPayable.toStringAsFixed(0))
                          : context.loc.cartEmptyUpper,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDiscountChip(double val, {bool isPct = false}) {
    final isSelected = isPct
        ? (widget.cartController.isPercentageDiscount &&
            widget.cartController.discountPercentage == val)
        : (!widget.cartController.isPercentageDiscount &&
            widget.cartController.discountAmount == val);
    return InkWell(
      onTap: () => _setPresetDiscount(val, isPct: isPct),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE11D48) : const Color(0xFF1F1F23),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: isSelected
                ? const Color(0xFFE11D48)
                : const Color(0xFF27272A),
          ),
        ),
        child: Text(
          val == 0
              ? context.loc.none
              : (isPct
                  ? '${val.toStringAsFixed(0)}%'
                  : taka(val)),
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.bold,
            color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
          ),
        ),
      ),
    );
  }

  Widget _buildCartItemRow(CartItem item) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Row(
        children: [
          // Item Info
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.itemName,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.itemCode} • ${taka(item.unitPrice)} / ${item.uom}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFFA1A1AA),
                  ),
                ),
              ],
            ),
          ),

          // Quantity Controls
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.remove_circle_outline,
                    size: 20, color: Color(0xFFA1A1AA)),
                onPressed: () {
                  widget.cartController.updateQuantity(
                    item.itemCode,
                    item.quantity - 1,
                  );
                },
              ),
              Container(
                constraints: const BoxConstraints(minWidth: 32),
                alignment: Alignment.center,
                child: Text(
                  item.quantity.toString(),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.add_circle_outline,
                    size: 20, color: Color(0xFFA1A1AA)),
                onPressed: () {
                  widget.cartController.updateQuantity(
                    item.itemCode,
                    item.quantity + 1,
                  );
                },
              ),
            ],
          ),
          const SizedBox(width: 14),

          // Line Total
          SizedBox(
            width: 85,
            child: Text(
              taka(item.lineTotal),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Delete Button
          IconButton(
            icon: const Icon(Icons.delete_outline,
                size: 18, color: Color(0xFFF43F5E)),
            tooltip: context.loc.removeTooltip,
            onPressed: () {
              widget.cartController.removeItem(item.itemCode);
            },
          ),
        ],
      ),
    );
  }
}

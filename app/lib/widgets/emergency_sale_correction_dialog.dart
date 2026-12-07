import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/sales_invoice_model.dart';
import '../services/localization_service.dart';
import '../services/pos_api_service.dart';
import '../screens/login_screen.dart';
import 'error_bubble.dart';

class EmergencySaleCorrectionDialog extends StatefulWidget {
  final PosApiService apiService;
  final String? initialInvoiceId;
  final SalesInvoiceDetail? initialInvoice;
  final VoidCallback? onCorrectionSuccess;

  const EmergencySaleCorrectionDialog({
    super.key,
    required this.apiService,
    this.initialInvoiceId,
    this.initialInvoice,
    this.onCorrectionSuccess,
  });

  @override
  State<EmergencySaleCorrectionDialog> createState() => _EmergencySaleCorrectionDialogState();
}

class _EmergencySaleCorrectionDialogState extends State<EmergencySaleCorrectionDialog> {
  late final TextEditingController _invoiceIdCtrl;
  final TextEditingController _reasonCtrl = TextEditingController();
  final TextEditingController _operatorCtrl = TextEditingController(text: 'Cashier');

  bool _isLoadingInvoice = false;
  SalesInvoiceDetail? _invoice;
  String? _fetchError;

  String _correctionType = 'cancel'; // 'cancel' or 'return'
  String _refundMode = 'Cash';
  bool _isSubmitting = false;

  Map<String, double> _returnQuantities = {};

  final List<String> _refundModes = ['Cash', 'bKash', 'Nagad', 'Card'];

  @override
  void initState() {
    super.initState();
    _invoiceIdCtrl = TextEditingController(text: widget.initialInvoiceId ?? widget.initialInvoice?.id ?? '');
    if (widget.initialInvoice != null) {
      _invoice = widget.initialInvoice;
      _initReturnQuantities(widget.initialInvoice!);
    } else if (_invoiceIdCtrl.text.isNotEmpty) {
      _fetchInvoice(_invoiceIdCtrl.text.trim());
    }
  }

  void _initReturnQuantities(SalesInvoiceDetail inv) {
    _returnQuantities = {
      for (final it in inv.items) it.itemCode: it.returnableQty,
    };
  }

  double get _totalReturnAmount {
    if (_invoice == null) return 0.0;
    double sum = 0.0;
    for (final it in _invoice!.items) {
      final q = _returnQuantities[it.itemCode] ?? 0.0;
      sum += q * it.rate;
    }
    return sum;
  }

  double get _maxCashRefund {
    if (_invoice == null) return 0.0;
    final origPaid = _invoice!.paidAmount;
    final retAmt = _totalReturnAmount;
    return (retAmt < origPaid ? retAmt : origPaid).clamp(0.0, double.infinity);
  }

  double get _creditToDues {
    return (_totalReturnAmount - _maxCashRefund).clamp(0.0, double.infinity);
  }

  @override
  void dispose() {
    _invoiceIdCtrl.dispose();
    _reasonCtrl.dispose();
    _operatorCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchInvoice(String invoiceId) async {
    final invId = invoiceId.trim();
    if (invId.isEmpty) return;

    setState(() {
      _isLoadingInvoice = true;
      _fetchError = null;
    });

    try {
      final detail = await widget.apiService.getSalesInvoiceDetail(invId);
      if (mounted) {
        setState(() {
          _invoice = detail;
          _isLoadingInvoice = false;
          _initReturnQuantities(detail);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _invoice = null;
          _fetchError = e.toString().replaceFirst('PosApiException: ', '');
          _isLoadingInvoice = false;
        });
      }
    }
  }

  Future<void> _handleExecuteCorrection() async {
    final inv = _invoice;
    if (inv == null) {
      showErrorBubble(context, 'Please search and select a sales invoice first.');
      return;
    }

    if (inv.docstatus == 2) {
      showErrorBubble(context, 'Invoice is already cancelled. Cannot correct.');
      return;
    }

    if (inv.isReturn) {
      showErrorBubble(context, 'This is a Credit Note / Return voucher and cannot be corrected.');
      return;
    }

    final reason = _reasonCtrl.text.trim();
    if (reason.length < 5) {
      showErrorBubble(context, 'A mandatory correction reason of at least 5 characters is required.');
      return;
    }

    if (_correctionType == 'return') {
      final hasReturnQty = _returnQuantities.values.any((q) => q > 0);
      if (!hasReturnQty) {
        showErrorBubble(context, 'Please select at least one item quantity to return.');
        return;
      }
    }

    // Step 1: Elevate to Master Control / Supervisor
    final unlocked = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
    if (!unlocked || !mounted) return;

    // Step 2: Second Confirmation Modal before execution (Requirement 6)
    final isCancel = _correctionType == 'cancel';
    final isBn = LocalizationService().isBangla;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFFE11D48), width: 1.5),
        ),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFF43F5E), size: 28),
            const SizedBox(width: 10),
            Text(
              isBn ? 'জরুরি সংশোধন নিশ্চিতকরণ' : 'CONFIRM EMERGENCY CORRECTION',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isBn
                    ? 'আপনি কি নিশ্চিত যে এই বিক্রয় চালান সংশোধন করতে চান?'
                    : 'Are you sure you want to execute this emergency correction?',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF141417),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: Column(
                  children: [
                    _buildConfirmRow(isBn ? 'চালান নম্বর' : 'Invoice ID', inv.id),
                    _buildConfirmRow(isBn ? 'গ্রাহক' : 'Customer', inv.customerName),
                    _buildConfirmRow(
                      isBn ? 'সংশোধনের ধরন' : 'Action Type',
                      isCancel ? (isBn ? 'সম্পূর্ণ বাতিল (ভয়েড)' : 'VOID / CANCEL SALE') : (isBn ? 'বিক্রয় ফেরত ও রিফান্ড' : 'SALES RETURN & REFUND'),
                      color: isCancel ? const Color(0xFFF43F5E) : const Color(0xFF3B82F6),
                    ),
                    _buildConfirmRow(isBn ? 'চালানের মোট মূল্য' : 'Invoice Total', '${inv.currency} ${inv.grandTotal.toStringAsFixed(2)}'),
                    if (!isCancel) ...[
                      _buildConfirmRow(isBn ? 'মোট ফেরত মূল্য' : 'Return Value', '${inv.currency} ${_totalReturnAmount.toStringAsFixed(2)}'),
                      _buildConfirmRow(isBn ? 'নগদ রিফান্ড' : 'Cash Refund', '${inv.currency} ${_maxCashRefund.toStringAsFixed(2)} ($_refundMode)'),
                      if (_creditToDues > 0)
                        _buildConfirmRow(isBn ? 'বকেয়া সমন্বয়' : 'Credit to Dues', '${inv.currency} ${_creditToDues.toStringAsFixed(2)}'),
                    ],
                    _buildConfirmRow(isBn ? 'কারণ' : 'Reason', reason),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isBn
                    ? 'সতর্কতা: এটি তাৎক্ষণিকভাবে ইনভেন্টরি স্টক ও জেনারেল লেজার অ্যাকাউন্ট রিভার্স করবে। এই প্রক্রিয়াটি অপরিবর্তনীয়।'
                    : 'Warning: This will immediately reverse warehouse stock in Stores - DS and reverse General Ledger accounting entries. This action cannot be undone.',
                style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 11, height: 1.3),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(isBn ? 'বাতিল' : 'GO BACK', style: const TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              isBn ? 'নিশ্চিত ও কার্যকর করুন' : 'CONFIRM & EXECUTE',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _isSubmitting = true);

    try {
      List<Map<String, dynamic>>? returnItemsList;
      if (_correctionType == 'return') {
        returnItemsList = [
          for (final it in inv.items)
            if ((_returnQuantities[it.itemCode] ?? 0.0) > 0)
              {'item_code': it.itemCode, 'qty': _returnQuantities[it.itemCode]!},
        ];
      }

      final res = await widget.apiService.emergencySaleCorrection(
        invoiceId: inv.id,
        correctionType: _correctionType,
        reason: reason,
        operator: _operatorCtrl.text.trim(),
        masterToken: widget.apiService.masterToken,
        returnItems: returnItemsList,
        refundMode: _refundMode,
        refundAmount: _maxCashRefund,
      );

      if (mounted) {
        setState(() => _isSubmitting = false);
        Navigator.of(context).pop(); // Close editor dialog
        widget.onCorrectionSuccess?.call();

        // Show confirmation & printable voucher modal
        final record = res['correction_record']?.toString() ?? '';
        final msg = res['message']?.toString() ?? 'Correction executed.';
        _showCorrectionRecordDialog(msg, record);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  void _showCorrectionRecordDialog(String message, String record) {
    final isBn = LocalizationService().isBangla;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF10B981), width: 1.5),
        ),
        title: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 28),
            const SizedBox(width: 10),
            Text(
              isBn ? 'সংশোধন সফল হয়েছে' : 'CORRECTION SUCCESSFUL',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ],
        ),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(message, style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.w600, fontSize: 13)),
              const SizedBox(height: 12),
              Text(
                isBn ? 'মুদ্রণযোগ্য সংশোধন ভাউচার:' : 'Printable Correction Voucher:',
                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
              ),
              const SizedBox(height: 6),
              Container(
                height: 240,
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF111111),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(
                    record,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 11,
                      color: Color(0xFFE5E7EB),
                      height: 1.35,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.copy, size: 16, color: Colors.grey),
            label: Text(isBn ? 'কপি করুন' : 'COPY VOUCHER', style: const TextStyle(color: Colors.grey)),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: record));
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(content: Text(isBn ? 'ভাউচার কপি করা হয়েছে' : 'Voucher copied to clipboard')),
              );
            },
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            icon: const Icon(Icons.check, size: 16, color: Colors.white),
            label: Text(isBn ? 'সম্পন্ন' : 'DONE', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            onPressed: () => Navigator.pop(ctx),
          ),
        ],
      ),
    );
  }

  Widget _buildConfirmRow(String label, String value, {Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color ?? Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isBn = LocalizationService().isBangla;

    return Dialog(
      backgroundColor: const Color(0xFF1A1A1A),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      child: Container(
        width: 600,
        constraints: const BoxConstraints(maxHeight: 700),
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE11D48).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.build_circle_outlined, color: Color(0xFFF43F5E), size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isBn ? 'জরুরি বিক্রয় সংশোধন' : 'EMERGENCY SALE CORRECTION',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                      Text(
                        isBn ? 'মাস্টার কন্ট্রোল অনুমোদিত সেলস রিভার্সাল ও রিটার্ন' : 'Privileged Master Control Sale Reversal & Return Workflow',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.grey, size: 20),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(color: Color(0xFF27272A), height: 24),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Search Row
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _invoiceIdCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: isBn ? 'চালান নম্বর লিখুন (যেমন: ACC-SINV-2026-00001)' : 'Invoice Number (e.g. ACC-SINV-2026-00001)',
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              prefixIcon: const Icon(Icons.receipt_outlined, color: Color(0xFFA1A1AA), size: 18),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
                              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
                            ),
                            onSubmitted: _fetchInvoice,
                          ),
                        ),
                        const SizedBox(width: 10),
                        ElevatedButton.icon(
                          onPressed: _isLoadingInvoice ? null : () => _fetchInvoice(_invoiceIdCtrl.text.trim()),
                          icon: _isLoadingInvoice
                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.search, size: 16),
                          label: Text(isBn ? 'খুঁজুন' : 'Search'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF2C2C2C),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                          ),
                        ),
                      ],
                    ),

                    if (_fetchError != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF43F5E).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFF43F5E).withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_fetchError!, style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 12))),
                          ],
                        ),
                      ),
                    ],

                    if (_invoice != null) ...[
                      const SizedBox(height: 16),
                      _buildInvoiceSummaryCard(_invoice!),
                      const SizedBox(height: 16),

                      // Status check warning
                      if (_invoice!.docstatus == 2)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF43F5E).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFF43F5E)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.block, color: Color(0xFFF43F5E), size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  isBn
                                      ? 'এই চালানটি ইতোমধ্যেই বাতিল করা হয়েছে। দ্বিতীয়বার বাতিলকরণ সম্ভব নয়।'
                                      : 'This sales invoice is already cancelled. Accidental re-cancellation prevented.',
                                  style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (_invoice!.isReturn)
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFF59E0B)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.info_outline, color: Color(0xFFF59E0B), size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  isBn
                                      ? 'এটি একটি ক্রেডিট নোট/রিটার্ন চালান। এটি পুনরায় সংশোধন করা যাবে না।'
                                      : 'This invoice is already a Credit Note / Return document and cannot be corrected.',
                                  style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 12, fontWeight: FontWeight.bold),
                                ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        // Action Type Selector
                        Text(
                          isBn ? 'সংশোধন পদ্ধতি নির্বাচন করুন *' : 'SELECT CORRECTION ACTION *',
                          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: _buildActionCard(
                                title: isBn ? 'ভয়েড / সম্পূর্ণ বাতিল' : 'Void / Cancel Sale',
                                subtitle: isBn
                                    ? 'ভুল বা ডুপ্লিকেট সেল বাতিল করে স্টক ও জিএল রিভার্স করে।'
                                    : 'Cancels mistaken or duplicate sale; reverses stock & GL.',
                                isSelected: _correctionType == 'cancel',
                                activeColor: const Color(0xFFF43F5E),
                                icon: Icons.cancel_outlined,
                                onTap: () => setState(() => _correctionType = 'cancel'),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _buildActionCard(
                                title: isBn ? 'বিক্রয় ফেরত (ক্রেডিট নোট)' : 'Sales Return / Refund',
                                subtitle: isBn
                                    ? 'পণ্য ফেরত নেয়, স্টক রিস্টোর করে এবং রিফান্ড রেকর্ড করে।'
                                    : 'Issues Credit Note, restores stock, records refund.',
                                isSelected: _correctionType == 'return',
                                activeColor: const Color(0xFF3B82F6),
                                icon: Icons.assignment_return_outlined,
                                onTap: () => setState(() => _correctionType = 'return'),
                              ),
                            ),
                          ],
                        ),

                        if (_correctionType == 'return') ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF141417),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: const Color(0xFF27272A)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      isBn ? 'ফেরতযোগ্য আইটেম ও পরিমাণ:' : 'Return Items & Quantities:',
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                    ),
                                    Text(
                                      isBn ? '(পরিমাণ সমন্বয় করুন)' : '(Adjust Qty)',
                                      style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 10),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                ..._invoice!.items.map((it) {
                                  final currentQ = _returnQuantities[it.itemCode] ?? 0.0;
                                  final maxQ = it.returnableQty;
                                  final isAvailable = maxQ > 0;
                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 4),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          flex: 3,
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                it.itemName,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: isAvailable ? Colors.white : Colors.grey,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              Text(
                                                '${it.itemCode} | ${isBn ? "বিক্রিত" : "Sold"}: ${it.qty.toStringAsFixed(0)} | ${isBn ? "ফেরতযোগ্য" : "Max"}: ${maxQ.toStringAsFixed(0)}',
                                                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 10),
                                              ),
                                            ],
                                          ),
                                        ),
                                        if (!isAvailable)
                                          Text(
                                            isBn ? 'সম্পূর্ণ ফেরতকৃত' : 'Already Returned',
                                            style: const TextStyle(color: Color(0xFFF59E0B), fontSize: 11, fontStyle: FontStyle.italic),
                                          )
                                        else
                                          Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              IconButton(
                                                icon: const Icon(Icons.remove_circle_outline, size: 18, color: Color(0xFFF43F5E)),
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(),
                                                onPressed: currentQ > 0 ? () => setState(() => _returnQuantities[it.itemCode] = currentQ - 1) : null,
                                              ),
                                              Container(
                                                width: 30,
                                                alignment: Alignment.center,
                                                child: Text(
                                                  currentQ.toStringAsFixed(0),
                                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                                ),
                                              ),
                                              IconButton(
                                                icon: const Icon(Icons.add_circle_outline, size: 18, color: Color(0xFF10B981)),
                                                padding: EdgeInsets.zero,
                                                constraints: const BoxConstraints(),
                                                onPressed: currentQ < maxQ ? () => setState(() => _returnQuantities[it.itemCode] = currentQ + 1) : null,
                                              ),
                                            ],
                                          ),
                                        const SizedBox(width: 8),
                                        SizedBox(
                                          width: 65,
                                          child: Text(
                                            '${_invoice!.currency} ${(currentQ * it.rate).toStringAsFixed(2)}',
                                            textAlign: TextAlign.end,
                                            style: const TextStyle(color: Color(0xFF3B82F6), fontWeight: FontWeight.w600, fontSize: 11),
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                                const Divider(color: Color(0xFF282828), height: 16),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(isBn ? 'মোট রিটার্ন মূল্য:' : 'Total Return Value:', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                                    Text('${_invoice!.currency} ${_totalReturnAmount.toStringAsFixed(2)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(isBn ? 'নগদ রিফান্ড:' : 'Cash Refund:', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                                    Text('${_invoice!.currency} ${_maxCashRefund.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 12)),
                                  ],
                                ),
                                if (_creditToDues > 0) ...[
                                  const SizedBox(height: 3),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(isBn ? 'বকেয়া সমন্বয়:' : 'Credit to Dues:', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                                      Text('${_invoice!.currency} ${_creditToDues.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.bold, fontSize: 12)),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Text(
                                isBn ? 'রিফান্ড মাধ্যম:' : 'Refund Payment Method:',
                                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: DropdownButtonFormField<String>(
                                  initialValue: _refundMode,
                                  dropdownColor: const Color(0xFF27272A),
                                  style: const TextStyle(color: Colors.white, fontSize: 12),
                                  decoration: InputDecoration(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                    filled: true,
                                    fillColor: const Color(0xFF141417),
                                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                  ),
                                  items: _refundModes.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                                  onChanged: (val) {
                                    if (val != null) setState(() => _refundMode = val);
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],

                        const SizedBox(height: 16),
                        // Mandatory Reason
                        TextField(
                          controller: _reasonCtrl,
                          maxLines: 2,
                          style: const TextStyle(color: Colors.white, fontSize: 13),
                          decoration: InputDecoration(
                            labelText: isBn ? 'বাধ্যতামূলক সংশোধনের কারণ (নূন্যতম ৫ অক্ষর) *' : 'Mandatory Correction Reason (Min 5 chars) *',
                            labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                            hintText: isBn ? 'যেমন: কাউন্টার ০১ এ ডুপ্লিকেট এন্ট্রি হয়েছে...' : 'e.g., Cashier accidentally entered twice at register...',
                            hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                            filled: true,
                            fillColor: const Color(0xFF141417),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFFE11D48))),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),

            // Footer Actions
            const Divider(color: Color(0xFF27272A), height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(isBn ? 'বাতিল' : 'CANCEL', style: const TextStyle(color: Colors.grey)),
                ),
                if (_invoice != null && _invoice!.docstatus == 1 && !_invoice!.isReturn)
                  Flexible(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _correctionType == 'cancel' ? const Color(0xFFE11D48) : const Color(0xFF2563EB),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                      onPressed: _isSubmitting ? null : _handleExecuteCorrection,
                      icon: _isSubmitting
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.verified_user_outlined, size: 16, color: Colors.white),
                      label: Text(
                        isBn ? 'অনুমোদন ও সংশোধন কার্যকর করুন' : 'AUTHORIZE & EXECUTE',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionCard({
    required String title,
    required String subtitle,
    required bool isSelected,
    required Color activeColor,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withValues(alpha: 0.12) : const Color(0xFF141417),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? activeColor : const Color(0xFF27272A),
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: isSelected ? activeColor : const Color(0xFFA1A1AA), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: isSelected ? Colors.white : const Color(0xFFD1D5DB),
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Color(0xFF71717A), fontSize: 10, height: 1.25),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInvoiceSummaryCard(SalesInvoiceDetail inv) {
    final isBn = LocalizationService().isBangla;

    Color badgeColor;
    String badgeText;
    if (inv.docstatus == 2) {
      badgeColor = const Color(0xFFF43F5E);
      badgeText = isBn ? 'বাতিলকৃত' : 'CANCELLED';
    } else if (inv.isReturn) {
      badgeColor = const Color(0xFFF59E0B);
      badgeText = isBn ? 'ক্রেডিট নোট' : 'RETURN / CREDIT NOTE';
    } else {
      badgeColor = const Color(0xFF10B981);
      badgeText = isBn ? 'সাবমিটকৃত' : 'SUBMITTED';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141417),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF2C2C2C)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(inv.id, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: badgeColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(color: badgeColor, fontWeight: FontWeight.bold, fontSize: 10),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('${inv.postingDate} ${inv.postingTime}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
              const Spacer(),
              Text('${isBn ? 'গ্রাহক' : 'Customer'}: ${inv.customerName}', style: const TextStyle(color: Colors.white, fontSize: 11)),
            ],
          ),
          const Divider(color: Color(0xFF282828), height: 16),
          // Items Summary Table
          ...inv.items.map((it) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: Text(
                        '${it.itemName} (${it.itemCode})',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFD1D5DB), fontSize: 11),
                      ),
                    ),
                    Expanded(
                      flex: 1,
                      child: Text(
                        '${it.qty.toStringAsFixed(0)} ${it.uom}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        '${inv.currency} ${it.amount.toStringAsFixed(2)}',
                        textAlign: TextAlign.end,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 11),
                      ),
                    ),
                  ],
                ),
              )),
          const Divider(color: Color(0xFF282828), height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${isBn ? 'পেমেন্ট' : 'Payment'}: ${inv.payments.isNotEmpty ? inv.payments.map((p) => p.modeOfPayment).join(", ") : "Cash"}',
                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
              ),
              Text(
                '${isBn ? 'মোট' : 'Total'}: ${inv.currency} ${inv.grandTotal.toStringAsFixed(2)}',
                style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

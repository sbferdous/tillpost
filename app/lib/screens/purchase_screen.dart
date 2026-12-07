import '../widgets/piece_return.dart';
import 'package:flutter/material.dart';
import '../models/finance_model.dart';
import '../models/purchase_model.dart';
import '../models/item_model.dart';
import '../models/supplier_model.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';
import '../utils/bd_amount_format.dart';
import 'login_screen.dart';
import '../widgets/error_bubble.dart';

class PurchaseScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  /// A memo to open straight away (from a product's details: "Open memo").
  final String? initialInvoiceId;

  const PurchaseScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.initialInvoiceId,
  });

  @override
  State<PurchaseScreen> createState() => _PurchaseScreenState();
}

class _PurchaseScreenState extends State<PurchaseScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  // -------------------------------------------------------------
  // TAB 1: PURCHASES STATE
  // -------------------------------------------------------------
  final TextEditingController _invoiceSearchCtrl = TextEditingController();
  String _selectedStatus = 'All';
  int _invoicePage = 1;
  int _invoiceTotalCount = 0;
  bool _isLoadingInvoices = false;
  String? _invoiceError;
  List<PurchaseInvoiceListItem> _invoices = [];
  PurchaseInvoiceDetail? _selectedInvoiceDetail;
  bool _isLoadingInvoiceDetail = false;

  // -------------------------------------------------------------
  // TAB 2: SUPPLIERS STATE (DIGITAL NOTEBOOK)
  // -------------------------------------------------------------
  final TextEditingController _supplierSearchCtrl = TextEditingController();
  String _supplierStatusFilter = 'active'; // 'active' | 'archived'
  int _supplierPage = 1;
  int _supplierTotalCount = 0;
  int _supplierActiveCount = 0;
  int _supplierArchivedCount = 0;
  bool _isLoadingSuppliers = false;
  String? _supplierError;
  List<SupplierModel> _suppliers = [];
  Map<String, dynamic>? _selectedSupplierDetail;
  bool _isLoadingSupplierDetail = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) setState(() {});
    });

    _loadInvoices();
    _loadSuppliers();
    if (widget.initialInvoiceId != null) _loadInvoiceDetail(widget.initialInvoiceId!);
  }

  @override
  void didUpdateWidget(PurchaseScreen old) {
    super.didUpdateWidget(old);
    final id = widget.initialInvoiceId;
    if (id != null && id != old.initialInvoiceId) {
      _tabController.index = 0;
      _loadInvoiceDetail(id);
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _invoiceSearchCtrl.dispose();
    _supplierSearchCtrl.dispose();
    super.dispose();
  }

  // =============================================================
  // TAB 1: PURCHASES ACTIONS
  // =============================================================
  Future<void> _loadInvoices({int page = 1}) async {
    setState(() {
      _isLoadingInvoices = true;
      _invoiceError = null;
      _invoicePage = page;
    });

    try {
      final res = await widget.apiService.getPurchaseInvoices(
        search: _invoiceSearchCtrl.text.trim(),
        status: _selectedStatus,
        page: _invoicePage,
        pageLength: 15,
      );
      if (mounted) {
        setState(() {
          _invoices = res['invoices'] as List<PurchaseInvoiceListItem>;
          _invoiceTotalCount = res['total_count'] as int;
          _isLoadingInvoices = false;
          if (_invoices.isNotEmpty && _selectedInvoiceDetail == null) {
            _loadInvoiceDetail(_invoices.first.id);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _invoiceError = e.toString().replaceAll('Exception: ', '');
          _isLoadingInvoices = false;
        });
      }
    }
  }

  Future<void> _loadInvoiceDetail(String invoiceId) async {
    setState(() => _isLoadingInvoiceDetail = true);
    try {
      final detail = await widget.apiService.getPurchaseInvoiceDetail(invoiceId);
      if (mounted) {
        setState(() {
          _selectedInvoiceDetail = detail;
          _isLoadingInvoiceDetail = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingInvoiceDetail = false);
    }
  }

  void _openRecordPurchaseDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _RecordPurchaseIntakeDialog(
        apiService: widget.apiService,
        onSuccess: () {
          _loadInvoices(page: 1);
          _loadSuppliers();
        },
      ),
    );
  }

  final _stickerCtrl = TextEditingController();

  /// A scanned sticker: where that piece came from (supplier, memo, place on it, cost) and where it went, with
  /// the way into returning or exchanging it on its memo. An older product sticker shows the product's memo line.
  Future<void> _scanSticker(String code) async {
    if (code.trim().isEmpty) return;
    Map<String, dynamic> p;
    try {
      p = await widget.apiService.scanPiece(code);
    } catch (e) {
      if (mounted) showErrorBubble(context, '$e');
      return;
    }
    _stickerCtrl.clear();
    if (!mounted) return;
    final memo = p['purchase_invoice'] as String?;
    final piece = p['piece_no'] as String?;
    final lines = pieceLines(p);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('${p['item_name'] ?? p['item_code']}', style: const TextStyle(color: Colors.white, fontSize: 16)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final l in lines)
            Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(l, style: const TextStyle(color: Color(0xFFE4E4E7), fontSize: 13))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          if (memo != null) ...[
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                _tabController.index = 0;
                _loadInvoiceDetail(memo);
              },
              child: const Text('Open memo'),
            ),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _openExchangePurchaseDialog(memo);
              },
              child: const Text('Exchange'),
            ),
            if (p['status'] != 'Back to supplier' && p['status'] != 'Sold')
              FilledButton(
                key: const ValueKey('btn_sticker_return'),
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                onPressed: () {
                  Navigator.pop(ctx);
                  _openReturnPurchaseDialog(memo, presetItemCode: '${p['item_code']}', pieceNo: piece);
                },
                child: const Text('Return to supplier'),
              ),
          ],
        ],
      ),
    );
  }

  void _openReturnPurchaseDialog(String invoiceId, {String? presetItemCode, String? pieceNo}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ReturnPurchaseDialog(
        apiService: widget.apiService,
        invoiceId: invoiceId,
        presetItemCode: presetItemCode,
        pieceNo: pieceNo,
        onSuccess: () {
          _loadInvoices(page: _invoicePage);
          _loadInvoiceDetail(invoiceId);
        },
      ),
    );
  }

  /// Money paid to the supplier for this memo (a Payment Entry against it, from a cash/bank/wallet account).
  Future<void> _openPaySupplierDialog(PurchaseInvoiceDetail d) async {
    List<FinancialAccountItem> accounts = const [];
    try {
      final ov = await widget.apiService.getFinancialOverview();
      accounts = [...ov.cashAccounts, ...ov.bankAccounts, ...ov.walletAccounts];
    } catch (_) {}
    if (!mounted) return;
    final amount = TextEditingController(text: formatBdAmountText(d.outstandingAmount.toStringAsFixed(0)));
    String? acc = accounts.isEmpty ? null : accounts.first.account;
    String? err;
    var busy = false;
    final paid = await showDialog<bool>(
      context: context,
      barrierDismissible: false, // the payment may still be saving
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          title: Text('Pay ${d.supplierName}', style: const TextStyle(color: Colors.white)),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Still due on this memo: ${taka(d.outstandingAmount)}',
                  style: const TextStyle(color: Color(0xFFA1A1AA), fontFeatures: [FontFeature.tabularFigures()])),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('pay_supplier_amount'),
                controller: amount,
                autofocus: true,
                keyboardType: TextInputType.number,
                style: const TextStyle(color: Colors.white, fontFeatures: [FontFeature.tabularFigures()]),
                decoration: const InputDecoration(labelText: 'Amount paid today', prefixText: '৳ '),
              ),
              const SizedBox(height: 12),
              const Text('Paid from', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final a in accounts)
                  ChoiceChip(label: Text('${a.name}  ${taka(a.balance)}'), selected: acc == a.account, onSelected: (_) => set(() => acc = a.account)),
              ]),
              if (err != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(err!, style: const TextStyle(color: Color(0xFFF43F5E)))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const ValueKey('pay_supplier_save'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: busy
                  ? null
                  : () async {
                      final amt = parseBdAmount(amount.text);
                      if (amt <= 0 || acc == null) return set(() => err = 'Enter the amount and pick where the money came from.');
                      if (amt > d.outstandingAmount + 0.5) return set(() => err = 'That is more than this memo still owes (${taka(d.outstandingAmount)}).');
                      set(() => busy = true);
                      try {
                        await widget.apiService.recordSupplierSettlement(
                          supplier: d.supplier,
                          amount: amt,
                          paymentAccount: acc,
                          invoices: [{'invoice': d.id, 'amount': amt}],
                          remarks: 'Paid for memo ${d.billNo.isNotEmpty ? d.billNo : d.id}',
                        );
                        if (ctx.mounted) Navigator.pop(ctx, true);
                      } catch (e) {
                        set(() => (busy = false, err = e.toString().replaceAll('Exception: ', '')));
                      }
                    },
              child: const Text('Save payment'),
            ),
          ],
        ),
      ),
    );
    amount.dispose();
    if (paid == true && mounted) {
      _loadInvoices(page: _invoicePage);
      _loadInvoiceDetail(d.id);
      _loadSuppliers();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment saved against this memo.'), backgroundColor: Colors.green));
    }
  }

  void _openCorrectionDialog(PurchaseInvoiceDetail d, {required bool voidMemo}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => CorrectPurchaseDialog(
        apiService: widget.apiService,
        invoice: d,
        voidMemo: voidMemo,
        onSuccess: (amended) {
          _loadInvoices(page: _invoicePage);
          _loadInvoiceDetail(amended ?? d.id);
        },
      ),
    );
  }

  void _openExchangePurchaseDialog(String invoiceId) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ExchangePurchaseDialog(
        apiService: widget.apiService,
        invoiceId: invoiceId,
        onSuccess: () {
          _loadInvoices(page: 1);
          _loadInvoiceDetail(invoiceId);
        },
      ),
    );
  }

  // =============================================================
  // TAB 2: SUPPLIERS ACTIONS
  // =============================================================
  Future<void> _loadSuppliers({int page = 1}) async {
    setState(() {
      _isLoadingSuppliers = true;
      _supplierError = null;
      _supplierPage = page;
    });

    try {
      final res = await widget.apiService.getSuppliers(
        search: _supplierSearchCtrl.text.trim(),
        status: _supplierStatusFilter,
        page: _supplierPage,
        pageLength: 20,
      );
      if (mounted) {
        final list = res['suppliers'] as List<SupplierModel>;
        setState(() {
          _suppliers = list;
          _supplierTotalCount = res['total_count'] as int;
          _supplierActiveCount = res['active_count'] as int;
          _supplierArchivedCount = res['archived_count'] as int;
          _isLoadingSuppliers = false;
          if (_suppliers.isNotEmpty &&
              (_selectedSupplierDetail == null ||
                  !_suppliers.any((s) => s.id == _selectedSupplierDetail!['id']))) {
            _loadSupplierDetail(_suppliers.first.id);
          } else if (_suppliers.isEmpty) {
            _selectedSupplierDetail = null;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _supplierError = e.toString().replaceAll('Exception: ', '');
          _isLoadingSuppliers = false;
        });
      }
    }
  }

  Future<void> _loadSupplierDetail(String supplierId) async {
    if (supplierId.isEmpty) return;
    setState(() => _isLoadingSupplierDetail = true);
    try {
      final detail = await widget.apiService.getSupplierDetail(supplierId);
      if (mounted) {
        setState(() {
          _selectedSupplierDetail = detail;
          _isLoadingSupplierDetail = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingSupplierDetail = false);
    }
  }

  void _openAddEditSupplierDialog([Map<String, dynamic>? initialData]) {
    showDialog(
      context: context,
      builder: (ctx) => _AddEditSupplierDialog(
        apiService: widget.apiService,
        initialData: initialData,
        onSuccess: () {
          _loadSuppliers(page: _supplierPage);
          if (initialData != null && initialData['id'] != null) {
            _loadSupplierDetail(initialData['id'].toString());
          }
        },
      ),
    );
  }

  Future<void> _toggleArchiveSupplier(String supplierId, bool currentlyDisabled) async {
    try {
      if (currentlyDisabled) {
        await widget.apiService.restoreSupplier(supplierId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF064E3B),
              content: Text('Supplier "$supplierId" restored to active notebook.'),
            ),
          );
        }
      } else {
        await widget.apiService.updateSupplier(supplierId: supplierId, isDisabled: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFFB45309),
              content: Text('Supplier "$supplierId" safely archived. Hidden from active views.'),
            ),
          );
        }
      }
      _loadSuppliers(page: _supplierPage);
      _loadSupplierDetail(supplierId);
    } catch (e) {
      if (mounted) {
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  Future<void> _deleteSupplier(String supplierId, String supplierName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text(context.loc.deleteSupplier, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Attempt to delete supplier "$supplierName" ($supplierId)?\n\n'
          '• If this supplier has linked purchase invoices, ERPNext will safely archive it instead.\n'
          '• If this is a verified demo supplier, Master Control elevation is required to permanently purge.',
          style: const TextStyle(color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            child: Text(context.loc.deleteArchive, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    try {
      final res = await widget.apiService.deleteSupplier(supplierId: supplierId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: res['action'] == 'purged'
                ? const Color(0xFF991B1B)
                : (res['action'] == 'archived' ? const Color(0xFFB45309) : const Color(0xFF064E3B)),
            content: Text(res['message']?.toString() ?? 'Operation completed.'),
          ),
        );
        _loadSuppliers(page: 1);
      }
    } catch (e) {
      if (e is PosApiException && e.statusCode == 403) {
        if (!mounted) return;
        final elevated = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
        if (elevated && mounted) {
          try {
            final res = await widget.apiService.deleteSupplier(supplierId: supplierId);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFF991B1B),
                  content: Text(res['message']?.toString() ?? 'Supplier permanently purged.'),
                ),
              );
              _loadSuppliers(page: 1);
            }
          } catch (retryError) {
            if (mounted) {
              showErrorBubble(context, 'Error: $retryError');
            }
          }
        }
      } else {
        if (mounted) {
          showErrorBubble(context, 'Error: $e');
        }
      }
    }
  }

  // =============================================================
  // BUILD
  // =============================================================
  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          _buildTabBar(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildPurchasesTab(),
                _buildSuppliersTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final isBn = LocalizationService().isBangla;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF141417),
        border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 16,
        runSpacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.shopping_bag, color: Color(0xFFE11D48), size: 24),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.loc.purchasingTitle,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  Text(
                    isBn
                        ? 'পাইকারি চালান, ভেন্ডর খাতা এবং প্রদেয় দেনা-পাওনা'
                        : 'Procurement, Invoices, Vendor Accounts & Payable Balances',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                  ),
                ],
              ),
            ],
          ),
          SizedBox(
            width: 280,
            child: TextField(
              key: const ValueKey('purchase_sticker_scan'),
              controller: _stickerCtrl,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                isDense: true,
                hintText: isBn ? 'স্টিকার স্ক্যান করুন → মেমো' : 'Scan a sticker → its memo',
                hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                prefixIcon: const Icon(Icons.qr_code_scanner, size: 18, color: Color(0xFFA1A1AA)),
                filled: true,
                fillColor: const Color(0xFF09090B),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onSubmitted: _scanSticker,
            ),
          ),
          if (widget.onReturnHome != null)
            ElevatedButton.icon(
              onPressed: widget.onReturnHome,
              icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
              label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1F1F23),
                side: const BorderSide(color: Color(0xFF27272A)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    final isBn = LocalizationService().isBangla;
    return Container(
      color: const Color(0xFF141417),
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        labelColor: const Color(0xFFE11D48),
        unselectedLabelColor: const Color(0xFFA1A1AA),
        indicatorColor: const Color(0xFFE11D48),
        tabs: [
          Tab(
            icon: const Icon(Icons.receipt_long, size: 16),
            text: isBn
                ? '${context.loc.tabPurchases} (${LocalizationService().formatNumber(_invoiceTotalCount)})'
                : 'Purchase Invoices ($_invoiceTotalCount)',
          ),
          Tab(
            icon: const Icon(Icons.menu_book, size: 16),
            text: isBn
                ? '${context.loc.tabSuppliersNotebook} (${LocalizationService().formatNumber(_supplierTotalCount)})'
                : 'Suppliers & Vendors (Notebook) ($_supplierTotalCount)',
          ),
        ],
      ),
    );
  }

  // =============================================================
  // TAB 1: PURCHASES UI
  // =============================================================
  Widget _buildPurchasesTab() {
    return Column(
      children: [
        _buildPurchaseFilterBar(),
        Expanded(
          child: _isLoadingInvoices
              ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              : _invoiceError != null
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 36),
                          const SizedBox(height: 12),
                          Text(_invoiceError!, style: const TextStyle(color: Color(0xFFF43F5E))),
                          const SizedBox(height: 12),
                          ElevatedButton(onPressed: () => _loadInvoices(page: _invoicePage), child: Text(context.loc.retry)),
                        ],
                      ),
                    )
                  : _invoices.isEmpty
                      ? Center(
                          child: Text(
                            LocalizationService().isBangla ? 'কোনো ক্রয় চালান পাওয়া যায়নি।' : 'No purchase invoices found.',
                            style: const TextStyle(color: Color(0xFFA1A1AA)),
                          ),
                        )
                      : Row(
                          children: [
                            Expanded(flex: 3, child: _buildInvoiceList()),
                            const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                            Expanded(flex: 2, child: _buildInvoiceDetailPanel()),
                          ],
                        ),
        ),
      ],
    );
  }

  Widget _buildPurchaseFilterBar() {
    final isBn = LocalizationService().isBangla;
    final statusMap = {
      'All': isBn ? 'সকল' : 'All',
      'Paid': isBn ? 'পরিশোধিত' : 'Paid',
      'Unpaid': isBn ? 'বকেয়া' : 'Unpaid',
      'Overdue': isBn ? 'মেয়াদোত্তীর্ণ' : 'Overdue',
    };

    return Container(
      color: const Color(0xFF161616),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        children: [
          SizedBox(
            width: 240,
            height: 38,
            child: TextField(
              controller: _invoiceSearchCtrl,
              style: const TextStyle(fontSize: 13, color: Colors.white),
              decoration: InputDecoration(
                hintText: isBn ? 'বিল বা মহাজন খুঁজুন...' : 'Search bill # or supplier...',
                hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
                filled: true,
                fillColor: const Color(0xFF1F1F23),
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
              ),
              onSubmitted: (_) => _loadInvoices(page: 1),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _selectedStatus,
                dropdownColor: const Color(0xFF1F1F23),
                style: const TextStyle(fontSize: 12, color: Colors.white),
                items: ['All', 'Paid', 'Unpaid', 'Overdue']
                    .map((s) => DropdownMenuItem(value: s, child: Text(statusMap[s] ?? s)))
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedStatus = val);
                    _loadInvoices(page: 1);
                  }
                },
              ),
            ),
          ),
          const Spacer(),
          ElevatedButton.icon(
            onPressed: _openRecordPurchaseDialog,
            icon: const Icon(Icons.add_shopping_cart, size: 16, color: Colors.white),
            label: Text(context.loc.newPurchaseMemo, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          ),
        ],
      ),
    );
  }

  Widget _buildInvoiceList() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _invoices.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final inv = _invoices[index];
        final isSelected = _selectedInvoiceDetail?.id == inv.id;
        final isPaid = inv.status.toLowerCase() == 'paid';

        return InkWell(
          onTap: () => _loadInvoiceDetail(inv.id),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFF1F1F23) : const Color(0xFF141417),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected ? const Color(0x73E11D48) : const Color(0xFF27272A),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: const Icon(Icons.receipt, color: Color(0xFFE11D48), size: 20),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(inv.isReturn ? 'Return to ${inv.supplierName}' : inv.supplierName,
                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                      const SizedBox(height: 4),
                      Text(
                        inv.isReturn
                            ? '${inv.id} • goods sent back against ${inv.returnAgainst} • ${inv.postingDate}'
                            : '${inv.id} • Bill: ${inv.billNo.isNotEmpty ? inv.billNo : 'N/A'} • ${inv.postingDate}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(taka(inv.grandTotal),
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white)),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isPaid ? const Color(0xFF064E3B) : const Color(0xFF7F1D1D),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        inv.status,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                          color: isPaid ? const Color(0xFFD1FAE5) : const Color(0xFFFCA5A5),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildInvoiceDetailPanel() {
    if (_isLoadingInvoiceDetail) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_selectedInvoiceDetail == null) {
      return Center(child: Text(context.loc.selectInvoicePrompt, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    final d = _selectedInvoiceDetail!;

    return Container(
      color: const Color(0xFF101010),
      padding: const EdgeInsets.all(20),
      child: ListView(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(d.id, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                    Text('Supplier: ${d.supplierName}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: d.status.toLowerCase() == 'paid' ? const Color(0xFF064E3B) : const Color(0xFF7F1D1D),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(d.status, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF27272A)),
          const SizedBox(height: 12),
          _buildInfoRow('Posting Date', d.postingDate),
          _buildInfoRow('Supplier Bill No', d.billNo.isNotEmpty ? d.billNo : 'None'),
          _buildInfoRow('Grand Total', '৳ ${formatBdAmountText(d.grandTotal.toStringAsFixed(2))}', highlight: true),
          if (!d.isReturn) _buildInfoRow('Paid so far', '৳ ${formatBdAmountText(d.paidAmount.toStringAsFixed(2))}'),
          if (d.returnedAmount > 0) _buildInfoRow('Returned to supplier', '৳ ${formatBdAmountText(d.returnedAmount.toStringAsFixed(2))}'),
          _buildInfoRow('Outstanding Payable', '৳ ${formatBdAmountText(d.outstandingAmount.toStringAsFixed(2))}'),
          if (d.isReturn) _buildInfoRow('Return Against', d.returnAgainst),
          if (d.remarks.isNotEmpty) _buildInfoRow('Remarks & Expenses', d.remarks),
          const SizedBox(height: 20),
          Text(context.loc.procuredLineItems, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 8),
          ...d.items.map((it) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF181818),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(it.itemName, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                          Text('Code: ${it.itemCode} | ${it.qty} ${it.uom} @ ৳ ${formatBdAmountText(it.rate.toStringAsFixed(0))}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                        ],
                      ),
                    ),
                    Text('৳ ${formatBdAmountText(it.amount.toStringAsFixed(2))}',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                  ],
                ),
              )),
          if (!d.isReturn && d.docstatus == 1) ...[
            const SizedBox(height: 24),
            // Typing-mistake fixes (e.g. 1,00,000 for 10,000); supervisor approval happens in the dialog.
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_memo_edit'),
                    onPressed: () => _openCorrectionDialog(d, voidMemo: false),
                    icon: const Icon(Icons.edit_note, size: 16, color: Colors.white),
                    label: const Text('Edit / Adjust',
                        style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF27272A)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    key: const ValueKey('btn_memo_void'),
                    onPressed: () => _openCorrectionDialog(d, voidMemo: true),
                    icon: const Icon(Icons.block, size: 16, color: Color(0xFFA1A1AA)),
                    label: const Text('Void Memo',
                        style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13, fontWeight: FontWeight.bold)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFF3F3F46)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
            if (d.outstandingAmount > 0) ...[
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  key: const ValueKey('btn_memo_pay'),
                  onPressed: () => _openPaySupplierDialog(d),
                  icon: const Icon(Icons.payments_outlined, size: 16),
                  label: Text('Pay supplier · ${taka(d.outstandingAmount)} due',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, fontFeatures: [FontFeature.tabularFigures()])),
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48), padding: const EdgeInsets.symmetric(vertical: 12)),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _openReturnPurchaseDialog(d.id),
                    icon: const Icon(Icons.assignment_return_outlined, size: 16, color: Color(0xFFF43F5E)),
                    label: Text(context.loc.returnItems, style: TextStyle(color: Color(0xFFF43F5E), fontSize: 13, fontWeight: FontWeight.bold)),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Color(0xFFF43F5E)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _openExchangePurchaseDialog(d.id),
                    icon: const Icon(Icons.swap_horiz, size: 16, color: Colors.white),
                    label: Text(context.loc.exchangeItems, style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF1F1F23),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // =============================================================
  // TAB 2: SUPPLIERS UI
  // =============================================================
  Widget _buildSuppliersTab() {
    return Column(
      children: [
        _buildSupplierFilterBar(),
        Expanded(
          child: _isLoadingSuppliers
              ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              : _supplierError != null
                  ? Center(child: Text(_supplierError!, style: const TextStyle(color: Colors.red)))
                  : _suppliers.isEmpty
                      ? Center(
                          child: Text(
                            _supplierStatusFilter == 'archived'
                                ? 'No archived suppliers.'
                                : 'No active suppliers found in notebook.',
                            style: const TextStyle(color: Color(0xFFA1A1AA)),
                          ),
                        )
                      : Row(
                          children: [
                            Expanded(flex: 3, child: _buildSupplierList()),
                            const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                            Expanded(flex: 2, child: _buildSupplierDetailPanel()),
                          ],
                        ),
        ),
      ],
    );
  }

  Widget _buildSupplierFilterBar() {
    return Container(
      color: const Color(0xFF161616),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
      child: Row(
        children: [
          // Segmented filter chips: Active vs Archived
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            padding: const EdgeInsets.all(3),
            child: Row(
              children: [
                InkWell(
                  onTap: () {
                    if (_supplierStatusFilter != 'active') {
                      setState(() => _supplierStatusFilter = 'active');
                      _loadSuppliers(page: 1);
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: _supplierStatusFilter == 'active' ? const Color(0xFF064E3B) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_outline, size: 14, color: _supplierStatusFilter == 'active' ? const Color(0xFF34D399) : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Text(
                          'Active ($_supplierActiveCount)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _supplierStatusFilter == 'active' ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () {
                    if (_supplierStatusFilter != 'archived') {
                      setState(() => _supplierStatusFilter = 'archived');
                      _loadSuppliers(page: 1);
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: _supplierStatusFilter == 'archived' ? const Color(0xFF78350F) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.archive_outlined, size: 14, color: _supplierStatusFilter == 'archived' ? const Color(0xFFFBBF24) : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Text(
                          'Archived ($_supplierArchivedCount)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _supplierStatusFilter == 'archived' ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          // Search box
          Expanded(
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _supplierSearchCtrl,
                style: const TextStyle(fontSize: 13, color: Colors.white),
                decoration: InputDecoration(
                  hintText: context.loc.notebookSearchHint,
                  hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                  prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
                  suffixIcon: _supplierSearchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16, color: Color(0xFFA1A1AA)),
                          onPressed: () {
                            _supplierSearchCtrl.clear();
                            _loadSuppliers(page: 1);
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: const Color(0xFF1F1F23),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _loadSuppliers(page: 1),
              ),
            ),
          ),
          const SizedBox(width: 16),
          ElevatedButton.icon(
            onPressed: () => _openAddEditSupplierDialog(),
            icon: const Icon(Icons.person_add, size: 16, color: Colors.white),
            label: Text(context.loc.addSupplier, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          ),
        ],
      ),
    );
  }

  Widget _buildSupplierList() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _suppliers.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final s = _suppliers[index];
        final isSelected = _selectedSupplierDetail?['id'] == s.id;

        return InkWell(
          onTap: () => _loadSupplierDetail(s.id),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFF1F1F23) : const Color(0xFF141417),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isSelected ? const Color(0x73E11D48) : const Color(0xFF27272A),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: const Icon(Icons.menu_book, color: Color(0xFFE11D48), size: 22),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              s.businessName.isNotEmpty ? s.businessName : s.name,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (s.isDisabled) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF78350F),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('Archived', style: TextStyle(fontSize: 10, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${s.name} • ${s.group}${s.contactPerson.isNotEmpty ? ' • ${s.contactPerson}' : ''}',
                        style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (s.mobileNo.isNotEmpty || s.whatsappNo.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          '📞 ${s.mobileNo.isNotEmpty ? s.mobileNo : s.whatsappNo}',
                          style: const TextStyle(fontSize: 11, color: Color(0xFF34D399)),
                        ),
                      ],
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Spent: ${taka(s.totalPurchased)}',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                    const SizedBox(height: 4),
                    if (s.outstandingAmount > 0)
                      Text('Payable: ${taka(s.outstandingAmount)}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFF43F5E)))
                    else
                      Text(context.loc.settled, style: TextStyle(fontSize: 11, color: Color(0xFF10B981))),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildSupplierDetailPanel() {
    if (_isLoadingSupplierDetail) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_selectedSupplierDetail == null) {
      return Center(child: Text(context.loc.selectSupplierPrompt, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    final d = _selectedSupplierDetail!;
    final recentInvoices = (d['recent_invoices'] as List<dynamic>?) ?? [];
    final bool isDisabled = d['is_disabled'] == true;
    final sid = d['id']?.toString() ?? '';
    final sname = d['name']?.toString() ?? sid;
    final bname = d['business_name']?.toString() ?? sname;

    return Container(
      color: const Color(0xFF101010),
      padding: const EdgeInsets.all(20),
      child: ListView(
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: const Icon(Icons.menu_book, color: Color(0xFFE11D48), size: 28),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            bname,
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: isDisabled ? const Color(0xFF78350F) : const Color(0xFF064E3B),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isDisabled ? 'Archived' : 'Active',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: isDisabled ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'ID: $sid • Group: ${d['group'] ?? 'Local'} • Type: ${d['supplier_type'] ?? 'Company'}',
                      style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Action toolbar
          Row(
            children: [
              ElevatedButton.icon(
                onPressed: () => _openAddEditSupplierDialog(d),
                icon: const Icon(Icons.edit, size: 14, color: Colors.white),
                label: Text(context.loc.editNotebook, style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _toggleArchiveSupplier(sid, isDisabled),
                icon: Icon(isDisabled ? Icons.unarchive : Icons.archive, size: 14, color: isDisabled ? const Color(0xFF34D399) : const Color(0xFFFBBF24)),
                label: Text(isDisabled ? 'Restore' : 'Archive', style: TextStyle(color: isDisabled ? const Color(0xFF34D399) : const Color(0xFFFBBF24), fontSize: 12)),
                style: OutlinedButton.styleFrom(side: BorderSide(color: isDisabled ? const Color(0xFF34D399) : const Color(0xFFFBBF24))),
              ),
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                tooltip: context.loc.deleteArchiveSupplier,
                onPressed: () => _deleteSupplier(sid, bname),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Divider(color: Color(0xFF27272A)),
          const SizedBox(height: 10),

          // Notebook Card: Contact Details
          _buildNotebookSection(
            title: 'Contact Details',
            icon: Icons.contacts,
            children: [
              if (d['contact_person']?.toString().isNotEmpty == true)
                _buildInfoRow('Contact Person', d['contact_person'].toString()),
              if (d['mobile_no']?.toString().isNotEmpty == true)
                _buildInfoRow('Primary Mobile', d['mobile_no'].toString()),
              if (d['whatsapp_no']?.toString().isNotEmpty == true)
                _buildInfoRow('WhatsApp', d['whatsapp_no'].toString()),
              if (d['phone']?.toString().isNotEmpty == true)
                _buildInfoRow('Alternative Phone', d['phone'].toString()),
              if (d['email_id']?.toString().isNotEmpty == true)
                _buildInfoRow('Email', d['email_id'].toString()),
            ],
          ),
          const SizedBox(height: 12),

          // Notebook Card: Address & Terms
          _buildNotebookSection(
            title: 'Location & Terms',
            icon: Icons.location_on,
            children: [
              if (d['address']?.toString().isNotEmpty == true)
                _buildInfoRow('Address', d['address'].toString()),
              if (d['area']?.toString().isNotEmpty == true)
                _buildInfoRow('Area / Market', d['area'].toString()),
              if (d['city']?.toString().isNotEmpty == true)
                _buildInfoRow('City / Thana', d['city'].toString()),
              if (d['district']?.toString().isNotEmpty == true)
                _buildInfoRow('District', d['district'].toString()),
              if (d['postal_code']?.toString().isNotEmpty == true)
                _buildInfoRow('Postal Code', d['postal_code'].toString()),
              if (d['payment_terms']?.toString().isNotEmpty == true)
                _buildInfoRow('Payment Terms', d['payment_terms'].toString()),
            ],
          ),
          const SizedBox(height: 12),

          // Notebook Card: Notes
          if (d['notes']?.toString().isNotEmpty == true) ...[
            _buildNotebookSection(
              title: 'Diary & Notes',
              icon: Icons.note_alt,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF161616),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Text(
                    d['notes'].toString(),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFE0E0E0), height: 1.4),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // Financial Summary
          _buildNotebookSection(
            title: 'Financial Summary',
            icon: Icons.account_balance_wallet,
            children: [
              _buildInfoRow('Total Purchased', '৳ ${(d['total_purchased'] as num?)?.toStringAsFixed(2) ?? '0.00'}', highlight: true),
              _buildInfoRow('Outstanding Balance', '৳ ${(d['outstanding_amount'] as num?)?.toStringAsFixed(2) ?? '0.00'}'),
              _buildInfoRow('Total Invoices', '${d['invoice_count'] ?? 0}'),
            ],
          ),
          const SizedBox(height: 16),

          // Recent Purchase Invoices
          Text(context.loc.recentPurchaseInvoices, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 8),
          if (recentInvoices.isEmpty)
            Text(context.loc.noRecentInvoices, style: TextStyle(fontSize: 11, color: Color(0xFF71717A)))
          else
            ...recentInvoices.map((inv) => Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF181818),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(inv['name']?.toString() ?? '', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                          Text(inv['posting_date']?.toString() ?? '', style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
                        ],
                      ),
                      Text('৳ ${(inv['grand_total'] as num?)?.toStringAsFixed(0) ?? '0'}',
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                    ],
                  ),
                )),
        ],
      ),
    );
  }

  Widget _buildNotebookSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Container(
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
            children: [
              Icon(icon, size: 14, color: const Color(0xFFE11D48)),
              const SizedBox(width: 8),
              Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
            ],
          ),
          const SizedBox(height: 8),
          ...children,
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
          Text(value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: highlight ? const Color(0xFFE11D48) : Colors.white,
              )),
        ],
      ),
    );
  }
}

// =========================================================================
// RECORD PURCHASE DIALOG
// =========================================================================
// =========================================================================
// RECORD PURCHASE INTAKE DIALOG (MULTI-LINE MEMO + EXPENSES + PENDING)
// =========================================================================
class _RecordPurchaseIntakeDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onSuccess;

  const _RecordPurchaseIntakeDialog({
    required this.apiService,
    required this.onSuccess,
  });

  @override
  State<_RecordPurchaseIntakeDialog> createState() => _RecordPurchaseIntakeDialogState();
}

class _IntakeLineItem {
  bool isPending;
  String pickedName = ''; // name of the product chosen from the search, shown under the field
  final TextEditingController nameCtrl;
  final TextEditingController codeCtrl;
  String category;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;

  _IntakeLineItem({
    bool pending = false,
    String initialName = '',
    String initialCode = '',
    String initialQty = '1',
    String initialRate = '',
  })  : isPending = pending,
        category = 'Kameez',
        nameCtrl = TextEditingController(text: initialName),
        codeCtrl = TextEditingController(text: initialCode),
        qtyCtrl = TextEditingController(text: initialQty),
        rateCtrl = TextEditingController(text: initialRate);

  double get qty => double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
  double get rate => parseBdAmount(rateCtrl.text);
  double get total => qty * rate;

  void dispose() {
    nameCtrl.dispose();
    codeCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
  }
}

class _ExpenseLineItem {
  final TextEditingController descCtrl;
  final TextEditingController amountCtrl;

  _ExpenseLineItem({String desc = '', String amount = '0'})
      : descCtrl = TextEditingController(text: desc),
        amountCtrl = TextEditingController(text: amount);

  double get amount => parseBdAmount(amountCtrl.text);

  void dispose() {
    descCtrl.dispose();
    amountCtrl.dispose();
  }
}

class _RecordPurchaseIntakeDialogState extends State<_RecordPurchaseIntakeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _supplierCtrl = TextEditingController();
  final _billNoCtrl = TextEditingController();
  late final TextEditingController _dateCtrl;
  final _remarksCtrl = TextEditingController();
  final _amountPaidCtrl = TextEditingController();

  String _paymentStatus = 'Paid'; // 'Paid', 'Partial', 'Unpaid'
  bool _isSubmitting = false;
  List<String> _knownSources = [];

  final List<_IntakeLineItem> _items = [
    _IntakeLineItem(pending: false, initialCode: '', initialQty: '1')
  ];
  final List<_ExpenseLineItem> _expenses = [];

  final List<String> _standardCategories = [
    'Kameez',
    'Pant',
    'Saree',
    'Kurti',
    '3 Piece',
    '1 Piece',
    '2 Piece',
    'Bra',
    'Panty',
    'Shirt',
    'Western Clothes',
    'All Item Groups',
  ];

  @override
  void initState() {
    super.initState();
    _dateCtrl = TextEditingController(text: DateTime.now().toString().split(' ')[0]);
    _loadSources();
  }

  Future<void> _loadSources() async {
    try {
      final sources = await widget.apiService.getPurchaseSources();
      if (mounted) {
        setState(() {
          _knownSources = sources;
          if (_knownSources.isNotEmpty && _supplierCtrl.text.isEmpty) {
            _supplierCtrl.text = _knownSources.first;
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _supplierCtrl.dispose();
    _billNoCtrl.dispose();
    _dateCtrl.dispose();
    _remarksCtrl.dispose();
    _amountPaidCtrl.dispose();
    for (final it in _items) {
      it.dispose();
    }
    for (final ex in _expenses) {
      ex.dispose();
    }
    super.dispose();
  }

  double get _itemsSubtotal => _items.fold(0.0, (sum, i) => sum + i.total);
  double get _expensesTotal => _expenses.fold(0.0, (sum, e) => sum + e.amount);
  double get _memoGrandTotal => _itemsSubtotal + _expensesTotal;

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final supp = _supplierCtrl.text.trim();
    if (supp.isEmpty) {
      showErrorBubble(context, 'Please enter a shop or vendor name.');
      return;
    }

    if (_items.isEmpty) {
      showErrorBubble(context, 'At least one item line is required.');
      return;
    }

    for (var n = 0; n < _items.length; n++) {
      final i = _items[n];
      final what = i.isPending ? i.nameCtrl.text.trim() : i.codeCtrl.text.trim();
      final problem = (!i.isPending && what.isEmpty)
          ? 'pick the product (type its name, code or scan its barcode).'
          : i.qty <= 0
              ? 'quantity must be more than 0.'
              : i.rate <= 0
                  ? 'enter the buying rate (price per piece).'
                  : null;
      if (problem != null) {
        showErrorBubble(context, 'Line ${n + 1}${what.isEmpty ? '' : ' ($what)'}: $problem');
        return;
      }
    }
    if (_paymentStatus == 'Partial' && parseBdAmount(_amountPaidCtrl.text) > _memoGrandTotal) {
      showErrorBubble(context, 'Amount paid is more than the memo total (৳ ${formatBdAmountText(_memoGrandTotal.toStringAsFixed(0))}). Choose "Paid in full" instead.');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      final itemsPayload = _items.map((i) {
        if (i.isPending) {
          return {
            'item_name': i.nameCtrl.text.trim().isEmpty ? 'Pending ${i.category}' : i.nameCtrl.text.trim(),
            'category': i.category,
            'qty': i.qty,
            'rate': i.rate,
            'is_pending': true,
          };
        } else {
          return {
            'item_code': i.codeCtrl.text.trim(),
            'qty': i.qty,
            'rate': i.rate,
            'is_pending': false,
          };
        }
      }).toList();

      final expensesPayload = _expenses
          .where((e) => e.amount > 0)
          .map((e) => {
                'description': e.descCtrl.text.trim().isEmpty ? 'Market Expense' : e.descCtrl.text.trim(),
                'amount': e.amount,
              })
          .toList();

      double paidAmount = _memoGrandTotal;
      if (_paymentStatus == 'Partial') {
        paidAmount = parseBdAmount(_amountPaidCtrl.text);
      } else if (_paymentStatus == 'Unpaid') {
        paidAmount = 0.0;
      }

      await widget.apiService.createPurchaseIntake(
        supplier: supp,
        billNo: _billNoCtrl.text.trim(),
        postingDate: _dateCtrl.text.trim(),
        items: itemsPayload,
        expenses: expensesPayload.isNotEmpty ? expensesPayload : null,
        paymentStatus: _paymentStatus,
        amountPaid: paidAmount,
        modeOfPayment: 'Cash',
        remarks: _remarksCtrl.text.trim().isNotEmpty ? _remarksCtrl.text.trim() : null,
      );

      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Purchase Memo Intake recorded successfully!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(color: const Color(0xFFE11D48).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.shopping_bag_outlined, color: Color(0xFFE11D48), size: 22),
                        ),
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(context.loc.recordPurchaseInvoice, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                            Text(context.loc.recordPurchasesSubtitle, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                          ],
                        ),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.grey),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: Color(0xFF27272A)),
                const SizedBox(height: 12),

                // Scrollable Content
                Expanded(
                  child: ListView(
                    children: [
                      // Market & Memo Details Row
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Supplier / Market Source with Autocomplete
                          Expanded(
                            flex: 3,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(context.loc.shopVendorSource, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                const SizedBox(height: 6),
                                Autocomplete<String>(
                                  initialValue: TextEditingValue(text: _supplierCtrl.text),
                                  optionsBuilder: (textVal) {
                                    if (textVal.text.isEmpty) return _knownSources;
                                    return _knownSources.where((s) => s.toLowerCase().contains(textVal.text.toLowerCase()));
                                  },
                                  onSelected: (val) => _supplierCtrl.text = val,
                                  fieldViewBuilder: (ctx, textEditingCtrl, focusNode, onFieldSubmitted) {
                                    textEditingCtrl.addListener(() => _supplierCtrl.text = textEditingCtrl.text);
                                    return TextFormField(
                                      controller: textEditingCtrl,
                                      focusNode: focusNode,
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        hintText: 'e.g. Bismillah Fashion (Islampur)',
                                        hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                                        filled: true,
                                        fillColor: const Color(0xFF141417),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          // Memo / Bill No
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(context.loc.memoBillNo, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _billNoCtrl,
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  decoration: InputDecoration(
                                    hintText: 'e.g. MEMO-4012',
                                    hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                                    filled: true,
                                    fillColor: const Color(0xFF141417),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          // Date
                          Expanded(
                            flex: 2,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(context.loc.purchaseDate, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                const SizedBox(height: 6),
                                TextFormField(
                                  controller: _dateCtrl,
                                  readOnly: true,
                                  onTap: () async {
                                    final picked = await showDatePicker(
                                      context: context,
                                      initialDate: DateTime.tryParse(_dateCtrl.text) ?? DateTime.now(),
                                      firstDate: DateTime(2024),
                                      lastDate: DateTime.now(),
                                    );
                                    if (picked != null) setState(() => _dateCtrl.text = picked.toString().split(' ')[0]);
                                  },
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: const Color(0xFF141417),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                    suffixIcon: const Icon(Icons.calendar_today, size: 16, color: Colors.grey),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Procured Products Section
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(context.loc.purchasedProductLines, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _items.add(_IntakeLineItem());
                              });
                            },
                            icon: const Icon(Icons.add, size: 16, color: Color(0xFFE11D48)),
                            label: Text(context.loc.addItem, style: TextStyle(color: Color(0xFFE11D48), fontWeight: FontWeight.bold, fontSize: 12)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),

                      // Table of Line Items
                      ..._items.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final item = entry.value;

                        return Container(
                          key: ObjectKey(item),
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF161616),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: item.isPending ? const Color(0xFFF59E0B).withValues(alpha: 0.5) : const Color(0xFF27272A)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  // Is this line a product we already have, or a new one to set up later?
                                  for (final pending in [false, true])
                                    Padding(
                                      padding: const EdgeInsets.only(right: 6),
                                      child: ChoiceChip(
                                        key: ValueKey('intake_mode_${idx}_${pending ? 'new' : 'existing'}'),
                                        label: Text(pending ? 'New product (set up later)' : 'Product we already have', style: const TextStyle(fontSize: 11)),
                                        selected: item.isPending == pending,
                                        visualDensity: VisualDensity.compact,
                                        selectedColor: pending ? const Color(0xFFF59E0B).withValues(alpha: 0.25) : const Color(0xFFE11D48).withValues(alpha: 0.25),
                                        onSelected: (_) => setState(() => item.isPending = pending),
                                      ),
                                    ),
                                  const Spacer(),
                                  if (_items.length > 1)
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline, size: 16, color: Color(0xFFF43F5E)),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(),
                                      onPressed: () {
                                        setState(() {
                                          _items.removeAt(idx);
                                        });
                                      },
                                    ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Item Name or Code
                                  Expanded(
                                    flex: 3,
                                    child: item.isPending
                                        ? TextFormField(
                                            controller: item.nameCtrl,
                                            style: const TextStyle(color: Colors.white, fontSize: 13),
                                            decoration: InputDecoration(
                                              labelText: context.loc.productNameDescRequired,
                                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                              hintText: 'e.g. Unstitched Lawn Three Piece',
                                              hintStyle: const TextStyle(color: Color(0xFF555555), fontSize: 12),
                                              filled: true,
                                              fillColor: const Color(0xFF1F1F23),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                            ),
                                          )
                                        : _ProductSearchField(
                                            api: widget.apiService,
                                            line: item,
                                            onPicked: () => setState(() {}),
                                          ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Category (only relevant for pending items)
                                  if (item.isPending) ...[
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: _standardCategories.contains(item.category) ? item.category : _standardCategories.first,
                                        dropdownColor: const Color(0xFF27272A),
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                        decoration: InputDecoration(
                                          labelText: 'Category',
                                          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                          filled: true,
                                          fillColor: const Color(0xFF1F1F23),
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                        ),
                                        items: _standardCategories
                                            .map((cat) => DropdownMenuItem(value: cat, child: Text(cat, style: const TextStyle(fontSize: 12))))
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) setState(() => item.category = val);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                  ],
                                  // Qty
                                  SizedBox(
                                    width: 95,
                                    child: TextFormField(
                                      controller: item.qtyCtrl,
                                      keyboardType: TextInputType.number,
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        labelText: 'Quantity *',
                                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                        filled: true,
                                        fillColor: const Color(0xFF1F1F23),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Unit Buying Rate
                                  SizedBox(
                                    width: 110,
                                    child: TextFormField(
                                      controller: item.rateCtrl,
                                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                      inputFormatters: const [BdAmountInputFormatter()],
                                      style: const TextStyle(color: Colors.white, fontSize: 13),
                                      decoration: InputDecoration(
                                        labelText: context.loc.rateBdt,
                                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                        filled: true,
                                        fillColor: const Color(0xFF1F1F23),
                                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                      ),
                                      onChanged: (_) => setState(() {}),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Line Total
                                  SizedBox(
                                    width: 100,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 12),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(context.loc.total, style: TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
                                          Text('৳ ${formatBdAmountText(item.total.toStringAsFixed(0))}',
                                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                      const SizedBox(height: 16),

                      // Market Expenses Section
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(context.loc.additionalMarketExpenses,
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                _expenses.add(_ExpenseLineItem(desc: 'Rickshaw fare', amount: '100'));
                              });
                            },
                            icon: const Icon(Icons.add, size: 14, color: Color(0xFF34D399)),
                            label: Text(context.loc.addExpense, style: TextStyle(color: Color(0xFF34D399), fontSize: 12)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      if (_expenses.isEmpty)
                        Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Text(context.loc.noAdditionalExpenses, style: TextStyle(fontSize: 12, color: Color(0xFF71717A))),
                        )
                      else
                        ..._expenses.asMap().entries.map((entry) {
                          final idx = entry.key;
                          final exp = entry.value;

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  flex: 3,
                                  child: TextFormField(
                                    controller: exp.descCtrl,
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                    decoration: InputDecoration(
                                      hintText: context.loc.expenseDescHint,
                                      hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                                      filled: true,
                                      fillColor: const Color(0xFF141417),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                SizedBox(
                                  width: 110,
                                  child: TextFormField(
                                    controller: exp.amountCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    inputFormatters: const [BdAmountInputFormatter()],
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                    decoration: InputDecoration(
                                      hintText: context.loc.amountBdt,
                                      hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                                      filled: true,
                                      fillColor: const Color(0xFF141417),
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: const Icon(Icons.close, size: 16, color: Colors.grey),
                                  onPressed: () => setState(() => _expenses.removeAt(idx)),
                                ),
                              ],
                            ),
                          );
                        }),
                      const SizedBox(height: 16),

                      // Payment Status Section
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(context.loc.paymentStatus, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                const SizedBox(height: 6),
                                DropdownButtonFormField<String>(
                                  isExpanded: true,
                                  initialValue: _paymentStatus,
                                  dropdownColor: const Color(0xFF27272A),
                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                  decoration: InputDecoration(
                                    filled: true,
                                    fillColor: Color(0xFF141417),
                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: Color(0xFF27272A))),
                                  ),
                                  items: [
                                    DropdownMenuItem(value: 'Paid', child: Text(context.loc.paidInFullCash)),
                                    DropdownMenuItem(value: 'Partial', child: Text(context.loc.partialPayment)),
                                    DropdownMenuItem(value: 'Unpaid', child: Text(context.loc.unpaidPayableLater)),
                                  ],
                                  onChanged: (val) {
                                    if (val != null) {
                                      setState(() {
                                        _paymentStatus = val;
                                        if (val == 'Paid') {
                                          _amountPaidCtrl.text = formatBdAmountText(_memoGrandTotal.toStringAsFixed(0));
                                        } else if (val == 'Unpaid') {
                                          _amountPaidCtrl.text = '0';
                                        }
                                      });
                                    }
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (_paymentStatus == 'Partial') ...[
                            const SizedBox(width: 16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(context.loc.amountPaidBdt, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _amountPaidCtrl,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    inputFormatters: const [BdAmountInputFormatter()],
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: InputDecoration(
                                      hintText: 'e.g. 5000',
                                      filled: true,
                                      fillColor: const Color(0xFF141417),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                    ),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 16),

                      // Remarks
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.loc.memoNotesRemarks, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                          const SizedBox(height: 6),
                          TextFormField(
                            controller: _remarksCtrl,
                            maxLines: 2,
                            style: const TextStyle(color: Colors.white, fontSize: 12),
                            decoration: InputDecoration(
                              hintText: 'Notes on product quality, shop location, etc.',
                              hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),
                const Divider(color: Color(0xFF27272A)),
                const SizedBox(height: 12),

                // Footer Summary Bar
                Row(
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Items: ৳ ${formatBdAmountText(_itemsSubtotal.toStringAsFixed(0))}  |  Expenses: ৳ ${formatBdAmountText(_expensesTotal.toStringAsFixed(0))}',
                            style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                        const SizedBox(height: 2),
                        Text('Grand Total: ৳ ${formatBdAmountText(_memoGrandTotal.toStringAsFixed(0))}',
                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white)),
                      ],
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: _isSubmitting ? null : _submit,
                      icon: _isSubmitting
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.check, size: 16, color: Colors.white),
                      label: Text(context.loc.submitInvoice, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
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
}

// =========================================================================
// RETURN PURCHASE DIALOG
// =========================================================================
class _ReturnPurchaseDialog extends StatefulWidget {
  final PosApiService apiService;
  final String invoiceId;
  final VoidCallback onSuccess;

  /// A scanned sticker: its product starts at 1 to return, and the piece is marked back with the supplier.
  final String? presetItemCode;
  final String? pieceNo;

  const _ReturnPurchaseDialog({
    required this.apiService,
    required this.invoiceId,
    required this.onSuccess,
    this.presetItemCode,
    this.pieceNo,
  });

  @override
  State<_ReturnPurchaseDialog> createState() => _ReturnPurchaseDialogState();
}

class _ReturnPurchaseDialogState extends State<_ReturnPurchaseDialog> {
  bool _isLoading = true;
  String? _error;
  List<EligiblePurchaseReturnItem> _eligibleItems = [];
  final Map<String, TextEditingController> _returnQtyCtrls = {};
  final _remarksCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadEligibleItems();
  }

  Future<void> _loadEligibleItems() async {
    try {
      final items = await widget.apiService.getEligiblePurchaseReturnItems(widget.invoiceId);
      if (mounted) {
        setState(() {
          _eligibleItems = items;
          var preset = widget.presetItemCode;
          for (final it in _eligibleItems) {
            _returnQtyCtrls[it.purchaseInvoiceItem] = TextEditingController(text: '0');
            for (final p in it.pieces) {
              final hit = p.itemCode == preset;
              if (hit) preset = null; // the scanned piece: once, on the first line that has it
              _returnQtyCtrls['${it.purchaseInvoiceItem}|${p.itemCode}'] = TextEditingController(text: hit ? '1' : '0');
            }
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in _returnQtyCtrls.values) {
      ctrl.dispose();
    }
    _remarksCtrl.dispose();
    super.dispose();
  }

  double _n(String key) => double.tryParse(_returnQtyCtrls[key]?.text ?? '0') ?? 0.0;

  /// A line sorted into sizes/colours is returned piece by piece; otherwise one quantity for the line.
  double _lineQty(EligiblePurchaseReturnItem it) =>
      it.pieces.isEmpty ? _n(it.purchaseInvoiceItem) : it.pieces.fold(0.0, (t, p) => t + _n('${it.purchaseInvoiceItem}|${p.itemCode}'));

  double get _totalRefundAmount {
    double total = 0.0;
    for (final it in _eligibleItems) {
      final qty = _lineQty(it);
      total += qty * it.rate;
    }
    return total;
  }

  Future<void> _submitReturn() async {
    if (_returnQtyCtrls.values.any((c) => (double.tryParse(c.text.trim()) ?? 0) < 0)) {
      showErrorBubble(context, 'Quantities can\'t be negative.');
      return;
    }
    final itemsToReturn = <Map<String, dynamic>>[];
    for (final it in _eligibleItems) {
      final qty = _lineQty(it);
      if (qty > 0) {
        for (final p in it.pieces) {
          if (_n('${it.purchaseInvoiceItem}|${p.itemCode}') > p.stock) {
            showErrorBubble(context, 'Only ${p.stock.toStringAsFixed(0)} of ${p.itemName} in stock.');
            return;
          }
        }
        if (qty > it.maxReturnableQty) {
          showErrorBubble(context, 'Cannot return $qty of ${it.itemName}. Max allowed is ${it.maxReturnableQty}.');
          return;
        }
        itemsToReturn.add({
          'purchase_invoice_item': it.purchaseInvoiceItem,
          'item_code': it.itemCode,
          'qty': qty,
          if (it.pieces.isNotEmpty)
            'pieces': [
              for (final p in it.pieces)
                if (_n('${it.purchaseInvoiceItem}|${p.itemCode}') > 0) {'item_code': p.itemCode, 'qty': _n('${it.purchaseInvoiceItem}|${p.itemCode}')},
            ],
        });
      }
    }

    if (itemsToReturn.isEmpty) {
      showErrorBubble(context, 'Please enter return quantity greater than zero for at least one item.');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.createPurchaseReturn(
        invoiceId: widget.invoiceId,
        items: itemsToReturn,
        remarks: _remarksCtrl.text.trim().isNotEmpty ? _remarksCtrl.text.trim() : null,
        pieces: [?widget.pieceNo],
      );

      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Purchase return processed successfully!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        showErrorBubble(context, 'Return Error: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 700, maxHeight: 600),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.loc.purchaseReturn, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                      Text('Original Invoice: ${widget.invoiceId}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, color: Colors.grey), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 8),

              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                    : _error != null
                        ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                        : _eligibleItems.isEmpty
                            ? const Center(child: Text('No items eligible for return from this invoice.', style: TextStyle(color: Colors.grey)))
                            : ListView(
                                children: [
                                  const Text('Select items and enter return quantities:', style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                  const SizedBox(height: 10),
                                  ..._eligibleItems.map((it) {
                                    final ctrl = _returnQtyCtrls[it.purchaseInvoiceItem]!;
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF141417),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFF27272A)),
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              children: [
                                                Text(it.itemName, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                                                const SizedBox(height: 2),
                                                Text('Code: ${it.itemCode} | Rate: ${taka(it.rate)}',
                                                    style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                                                const SizedBox(height: 2),
                                                Text(
                                                  'Purchased: ${it.originalQty} | Already Ret: ${it.alreadyReturnedQty} | In-Stock: ${it.currentStock}',
                                                  style: const TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                                                ),
                                                if (it.pieces.isNotEmpty) ...[
                                                  const SizedBox(height: 6),
                                                  const Text('Sorted into these — how many of each go back?',
                                                      style: TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                                                  for (final p in it.pieces)
                                                    Padding(
                                                      padding: const EdgeInsets.only(top: 4),
                                                      child: Row(children: [
                                                        Expanded(
                                                          child: Text('${p.itemName}  (in stock ${p.stock.toStringAsFixed(0)})',
                                                              style: const TextStyle(fontSize: 12, color: Colors.white)),
                                                        ),
                                                        SizedBox(
                                                          width: 70,
                                                          height: 34,
                                                          child: TextFormField(
                                                            key: ValueKey('return_piece_${p.itemCode}'),
                                                            controller: _returnQtyCtrls['${it.purchaseInvoiceItem}|${p.itemCode}'],
                                                            keyboardType: TextInputType.number,
                                                            style: const TextStyle(color: Colors.white, fontSize: 13),
                                                            decoration: InputDecoration(
                                                              filled: true,
                                                              fillColor: const Color(0xFF1F1F23),
                                                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                                            ),
                                                            onChanged: (_) => setState(() {}),
                                                          ),
                                                        ),
                                                      ]),
                                                    ),
                                                ],
                                              ],
                                            ),
                                          ),
                                          Column(
                                            crossAxisAlignment: CrossAxisAlignment.end,
                                            children: [
                                              Text('Max Return: ${it.maxReturnableQty.toStringAsFixed(0)}',
                                                  style: const TextStyle(fontSize: 11, color: Color(0xFF34D399), fontWeight: FontWeight.bold)),
                                              const SizedBox(height: 4),
                                              if (it.pieces.isEmpty) SizedBox(
                                                width: 80,
                                                height: 36,
                                                child: TextFormField(
                                                  controller: ctrl,
                                                  keyboardType: TextInputType.number,
                                                  style: const TextStyle(color: Colors.white, fontSize: 13),
                                                  decoration: InputDecoration(
                                                    filled: true,
                                                    fillColor: const Color(0xFF1F1F23),
                                                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                                  ),
                                                  onChanged: (_) => setState(() {}),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  }),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: _remarksCtrl,
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                    decoration: InputDecoration(
                                      labelText: 'Reason for return',
                                      labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                      hintText: 'e.g. Defective fabric, color bleeding',
                                      hintStyle: const TextStyle(color: Color(0xFF555555), fontSize: 11),
                                      filled: true,
                                      fillColor: const Color(0xFF141417),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                    ),
                                  ),
                                ],
                              ),
              ),

              const SizedBox(height: 12),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 8),

              Row(
                children: [
                  Text('Total Refund Value: ${taka(_totalRefundAmount)}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                  const Spacer(),
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _isSubmitting ? null : _submitReturn,
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF43F5E)),
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(context.loc.confirmReturn, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =========================================================================
// SUPPLIER EXCHANGE DIALOG
// =========================================================================
class _ExchangePurchaseDialog extends StatefulWidget {
  final PosApiService apiService;
  final String invoiceId;
  final VoidCallback onSuccess;

  const _ExchangePurchaseDialog({
    required this.apiService,
    required this.invoiceId,
    required this.onSuccess,
  });

  @override
  State<_ExchangePurchaseDialog> createState() => _ExchangePurchaseDialogState();
}

class _ReplacementRow {
  final TextEditingController codeCtrl;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;

  _ReplacementRow({String code = '', String qty = '1', String rate = '0'})
      : codeCtrl = TextEditingController(text: code),
        qtyCtrl = TextEditingController(text: qty),
        rateCtrl = TextEditingController(text: rate);

  double get qty => double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
  double get rate => parseBdAmount(rateCtrl.text);
  double get total => qty * rate;

  void dispose() {
    codeCtrl.dispose();
    qtyCtrl.dispose();
    rateCtrl.dispose();
  }
}

class _ExchangePurchaseDialogState extends State<_ExchangePurchaseDialog> {
  bool _isLoading = true;
  String? _error;
  List<EligiblePurchaseReturnItem> _eligibleItems = [];
  final Map<String, TextEditingController> _returnQtyCtrls = {};
  final List<_ReplacementRow> _replacements = [
    _ReplacementRow(code: '', qty: '1', rate: '0')
  ];
  final _remarksCtrl = TextEditingController();

  /// The difference the shop pays: in cash now, or added to what is owed to the supplier.
  bool _payDifferenceInCash = true;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadEligibleItems();
  }

  Future<void> _loadEligibleItems() async {
    try {
      final items = await widget.apiService.getEligiblePurchaseReturnItems(widget.invoiceId);
      if (mounted) {
        setState(() {
          _eligibleItems = items;
          for (final it in _eligibleItems) {
            _returnQtyCtrls[it.purchaseInvoiceItem] = TextEditingController(text: '0');
            for (final p in it.pieces) {
              _returnQtyCtrls['${it.purchaseInvoiceItem}|${p.itemCode}'] = TextEditingController(text: '0');
            }
          }
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    for (final ctrl in _returnQtyCtrls.values) {
      ctrl.dispose();
    }
    for (final r in _replacements) {
      r.dispose();
    }
    _remarksCtrl.dispose();
    super.dispose();
  }

  double _n(String key) => double.tryParse(_returnQtyCtrls[key]?.text ?? '0') ?? 0.0;

  /// A line sorted into sizes/colours goes back piece by piece; otherwise one quantity for the line.
  double _lineQty(EligiblePurchaseReturnItem it) =>
      it.pieces.isEmpty ? _n(it.purchaseInvoiceItem) : it.pieces.fold(0.0, (t, p) => t + _n('${it.purchaseInvoiceItem}|${p.itemCode}'));

  double get _totalReturnedValue {
    double total = 0.0;
    for (final it in _eligibleItems) {
      final qty = _lineQty(it);
      total += qty * it.rate;
    }
    return total;
  }

  double get _totalReplacementValue => _replacements.fold(0.0, (sum, r) => sum + r.total);
  double get _netDifference => _totalReplacementValue - _totalReturnedValue;

  Future<void> _submitExchange() async {
    if (_returnQtyCtrls.values.any((c) => (double.tryParse(c.text.trim()) ?? 0) < 0)) {
      showErrorBubble(context, 'Quantities can\'t be negative.');
      return;
    }
    final returnedItems = <Map<String, dynamic>>[];
    for (final it in _eligibleItems) {
      final qty = _lineQty(it);
      if (qty > 0) {
        for (final p in it.pieces) {
          if (_n('${it.purchaseInvoiceItem}|${p.itemCode}') > p.stock) {
            showErrorBubble(context, 'Only ${p.stock.toStringAsFixed(0)} of ${p.itemName} in stock.');
            return;
          }
        }
        if (qty > it.maxReturnableQty) {
          showErrorBubble(context, 'Cannot return $qty of ${it.itemName}; max is ${it.maxReturnableQty}.');
          return;
        }
        returnedItems.add({
          'purchase_invoice_item': it.purchaseInvoiceItem,
          'item_code': it.itemCode,
          'qty': qty,
          if (it.pieces.isNotEmpty)
            'pieces': [
              for (final p in it.pieces)
                if (_n('${it.purchaseInvoiceItem}|${p.itemCode}') > 0) {'item_code': p.itemCode, 'qty': _n('${it.purchaseInvoiceItem}|${p.itemCode}')},
            ],
        });
      }
    }

    if (returnedItems.isEmpty) {
      showErrorBubble(context, 'Please select at least one item to return for exchange.');
      return;
    }

    final replacementItems = <Map<String, dynamic>>[];
    for (final r in _replacements) {
      final code = r.codeCtrl.text.trim();
      final qty = r.qty;
      final rate = r.rate;
      if (code.isNotEmpty && qty > 0) {
        replacementItems.add({
          'item_code': code,
          'qty': qty,
          'rate': rate,
        });
      }
    }

    if (replacementItems.isEmpty) {
      showErrorBubble(context, 'Please specify at least one replacement item.');
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.createPurchaseExchange(
        returnInvoiceId: widget.invoiceId,
        returnedItems: returnedItems,
        replacementItems: replacementItems,
        settlementMode: _payDifferenceInCash ? 'Cash' : 'Credit',
        remarks: _remarksCtrl.text.trim().isNotEmpty ? _remarksCtrl.text.trim() : null,
      );

      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Supplier exchange recorded successfully!'), backgroundColor: Colors.green),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        showErrorBubble(context, 'Exchange Error: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.loc.supplierExchange, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                      Text('Return items and procure replacements from same supplier (Invoice: ${widget.invoiceId})',
                          style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, color: Colors.grey), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 8),

              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                    : _error != null
                        ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                        : ListView(
                            children: [
                              // Step 1: Returned Items
                              const Text('1. Return Unsold / Defective Items:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                              const SizedBox(height: 8),
                              ..._eligibleItems.map((it) {
                                final ctrl = _returnQtyCtrls[it.purchaseInvoiceItem]!;
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 6),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(color: const Color(0xFF141417), borderRadius: BorderRadius.circular(6)),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(it.itemName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
                                            Text('Code: ${it.itemCode} | Rate: ${taka(it.rate)} | Max Ret: ${it.maxReturnableQty}',
                                                style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
                                            if (it.pieces.isNotEmpty) ...[
                                              const SizedBox(height: 4),
                                              const Text('Sorted into these — how many of each go back?', style: TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                                              for (final p in it.pieces)
                                                Padding(
                                                  padding: const EdgeInsets.only(top: 4),
                                                  child: Row(children: [
                                                    Expanded(
                                                      child: Text('${p.itemName}  (in stock ${p.stock.toStringAsFixed(0)})',
                                                          style: const TextStyle(fontSize: 12, color: Colors.white)),
                                                    ),
                                                    SizedBox(
                                                      width: 70,
                                                      height: 32,
                                                      child: TextFormField(
                                                        key: ValueKey('exchange_piece_${p.itemCode}'),
                                                        controller: _returnQtyCtrls['${it.purchaseInvoiceItem}|${p.itemCode}'],
                                                        keyboardType: TextInputType.number,
                                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                                        decoration: InputDecoration(
                                                          filled: true,
                                                          fillColor: const Color(0xFF1F1F23),
                                                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide.none),
                                                        ),
                                                        onChanged: (_) => setState(() {}),
                                                      ),
                                                    ),
                                                  ]),
                                                ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      if (it.pieces.isEmpty) SizedBox(
                                        width: 70,
                                        height: 32,
                                        child: TextFormField(
                                          controller: ctrl,
                                          keyboardType: TextInputType.number,
                                          style: const TextStyle(color: Colors.white, fontSize: 12),
                                          decoration: InputDecoration(
                                            filled: true,
                                            fillColor: const Color(0xFF1F1F23),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide.none),
                                          ),
                                          onChanged: (_) => setState(() {}),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 16),

                              // Step 2: Replacement Items
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('2. Take Replacement Items:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                                  TextButton.icon(
                                    onPressed: () => setState(() => _replacements.add(_ReplacementRow())),
                                    icon: const Icon(Icons.add, size: 14, color: Color(0xFF2563EB)),
                                    label: Text(context.loc.addItem, style: TextStyle(color: Color(0xFF2563EB), fontSize: 12)),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 6),
                              ..._replacements.asMap().entries.map((entry) {
                                final idx = entry.key;
                                final r = entry.value;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: TextFormField(
                                          controller: r.codeCtrl,
                                          style: const TextStyle(color: Colors.white, fontSize: 12),
                                          decoration: InputDecoration(
                                            hintText: 'Item Code / SKU',
                                            hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                                            filled: true,
                                            fillColor: const Color(0xFF141417),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 70,
                                        child: TextFormField(
                                          controller: r.qtyCtrl,
                                          keyboardType: TextInputType.number,
                                          style: const TextStyle(color: Colors.white, fontSize: 12),
                                          decoration: InputDecoration(
                                            hintText: 'Qty',
                                            hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                                            filled: true,
                                            fillColor: const Color(0xFF141417),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                          ),
                                          onChanged: (_) => setState(() {}),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SizedBox(
                                        width: 90,
                                        child: TextFormField(
                                          controller: r.rateCtrl,
                                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                          inputFormatters: const [BdAmountInputFormatter()],
                                          style: const TextStyle(color: Colors.white, fontSize: 12),
                                          decoration: InputDecoration(
                                            hintText: context.loc.rateBdt,
                                            hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 11),
                                            filled: true,
                                            fillColor: const Color(0xFF141417),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                                          ),
                                          onChanged: (_) => setState(() {}),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(taka(r.total), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                                      if (_replacements.length > 1)
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 14, color: Colors.grey),
                                          onPressed: () => setState(() => _replacements.removeAt(idx)),
                                        ),
                                    ],
                                  ),
                                );
                              }),
                              const SizedBox(height: 12),

                              // Settlement Banner
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF141417),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _netDifference > 0 ? const Color(0xFFF43F5E) : const Color(0xFF10B981)),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text('Returned Value: ${taka(_totalReturnedValue)}',
                                            style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                        Text('Replacement Value: ${taka(_totalReplacementValue)}',
                                            style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _netDifference > 0
                                          ? 'Net Difference: ${taka(_netDifference)} (${_payDifferenceInCash ? 'paid now in cash' : 'added to what we owe'})'
                                          : _netDifference < 0
                                              ? 'Net Difference: ${taka((-_netDifference))} (Receivable / Credit from Supplier)'
                                              : 'Even Exchange: ৳ 0 (No cash settlement needed)',
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: _netDifference > 0 ? const Color(0xFFF43F5E) : const Color(0xFF10B981),
                                      ),
                                    ),
                                    if (_netDifference > 0)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 6),
                                        child: SegmentedButton<bool>(
                                          key: const ValueKey('exchange_pay_mode'),
                                          showSelectedIcon: false,
                                          segments: const [
                                            ButtonSegment(value: true, label: Text('Pay in cash now')),
                                            ButtonSegment(value: false, label: Text('Add to what we owe')),
                                          ],
                                          selected: {_payDifferenceInCash},
                                          onSelectionChanged: (v) => setState(() => _payDifferenceInCash = v.first),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
              ),

              const SizedBox(height: 12),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 8),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: _isSubmitting ? null : _submitExchange,
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(context.loc.executeExchange, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =========================================================================
// ADD / EDIT SUPPLIER NOTEBOOK DIALOG
// =========================================================================
class _AddEditSupplierDialog extends StatefulWidget {
  final PosApiService apiService;
  final Map<String, dynamic>? initialData;
  final VoidCallback onSuccess;

  const _AddEditSupplierDialog({
    required this.apiService,
    this.initialData,
    required this.onSuccess,
  });

  @override
  State<_AddEditSupplierDialog> createState() => _AddEditSupplierDialogState();
}

class _AddEditSupplierDialogState extends State<_AddEditSupplierDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _businessNameCtrl;
  late final TextEditingController _groupCtrl;
  late final TextEditingController _typeCtrl;
  late final TextEditingController _contactPersonCtrl;
  late final TextEditingController _mobileCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _whatsappCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _areaCtrl;
  late final TextEditingController _cityCtrl;
  late final TextEditingController _districtCtrl;
  late final TextEditingController _postalCodeCtrl;
  late final TextEditingController _paymentTermsCtrl;
  late final TextEditingController _notesCtrl;

  bool _isSubmitting = false;
  String? _dialogError;

  bool get isEdit => widget.initialData != null;

  @override
  void initState() {
    super.initState();
    final d = widget.initialData ?? {};
    final id = d['id']?.toString() ?? d['name']?.toString() ?? '';
    _nameCtrl = TextEditingController(text: id);
    _businessNameCtrl = TextEditingController(text: d['business_name']?.toString() ?? id);
    _groupCtrl = TextEditingController(text: d['group']?.toString() ?? 'Local');
    _typeCtrl = TextEditingController(text: d['supplier_type']?.toString() ?? 'Company');
    _contactPersonCtrl = TextEditingController(text: d['contact_person']?.toString() ?? '');
    _mobileCtrl = TextEditingController(text: d['mobile_no']?.toString() ?? '');
    _phoneCtrl = TextEditingController(text: d['phone']?.toString() ?? '');
    _whatsappCtrl = TextEditingController(text: d['whatsapp_no']?.toString() ?? d['mobile_no']?.toString() ?? '');
    _emailCtrl = TextEditingController(text: d['email_id']?.toString() ?? '');
    _addressCtrl = TextEditingController(text: d['address']?.toString() ?? '');
    _areaCtrl = TextEditingController(text: d['area']?.toString() ?? '');
    _cityCtrl = TextEditingController(text: d['city']?.toString() ?? '');
    _districtCtrl = TextEditingController(text: d['district']?.toString() ?? '');
    _postalCodeCtrl = TextEditingController(text: d['postal_code']?.toString() ?? '');
    _paymentTermsCtrl = TextEditingController(text: d['payment_terms']?.toString() ?? '');
    _notesCtrl = TextEditingController(text: d['notes']?.toString() ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _businessNameCtrl.dispose();
    _groupCtrl.dispose();
    _typeCtrl.dispose();
    _contactPersonCtrl.dispose();
    _mobileCtrl.dispose();
    _phoneCtrl.dispose();
    _whatsappCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _areaCtrl.dispose();
    _cityCtrl.dispose();
    _districtCtrl.dispose();
    _postalCodeCtrl.dispose();
    _paymentTermsCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isSubmitting = true;
      _dialogError = null;
    });

    try {
      if (isEdit) {
        final sid = widget.initialData!['id']?.toString() ?? widget.initialData!['name']?.toString() ?? '';
        await widget.apiService.updateSupplier(
          supplierId: sid,
          supplierName: _nameCtrl.text.trim(),
          businessName: _businessNameCtrl.text.trim(),
          supplierGroup: _groupCtrl.text.trim(),
          supplierType: _typeCtrl.text.trim(),
          contactPerson: _contactPersonCtrl.text.trim(),
          mobileNo: _mobileCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          whatsappNo: _whatsappCtrl.text.trim(),
          emailId: _emailCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
          area: _areaCtrl.text.trim(),
          city: _cityCtrl.text.trim(),
          district: _districtCtrl.text.trim(),
          postalCode: _postalCodeCtrl.text.trim(),
          paymentTerms: _paymentTermsCtrl.text.trim(),
          notes: _notesCtrl.text.trim(),
        );
      } else {
        await widget.apiService.createSupplier(
          supplierName: _nameCtrl.text.trim(),
          businessName: _businessNameCtrl.text.trim(),
          supplierGroup: _groupCtrl.text.trim(),
          supplierType: _typeCtrl.text.trim(),
          contactPerson: _contactPersonCtrl.text.trim(),
          mobileNo: _mobileCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          whatsappNo: _whatsappCtrl.text.trim(),
          emailId: _emailCtrl.text.trim(),
          address: _addressCtrl.text.trim(),
          area: _areaCtrl.text.trim(),
          city: _cityCtrl.text.trim(),
          district: _districtCtrl.text.trim(),
          postalCode: _postalCodeCtrl.text.trim(),
          paymentTerms: _paymentTermsCtrl.text.trim(),
          notes: _notesCtrl.text.trim(),
        );
      }

      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _dialogError = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        padding: const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.menu_book, color: Color(0xFFE11D48), size: 22),
                      const SizedBox(width: 10),
                      Text(
                        isEdit ? 'Edit Supplier Notebook Profile' : 'Add New Supplier to Notebook',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white70, size: 20),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const Divider(color: Color(0xFF27272A), height: 20),

              if (_dialogError != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF450A0A),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFF43F5E)),
                  ),
                  child: Text(_dialogError!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12)),
                ),
              ],

              // Scrollable Form Fields
              Expanded(
                child: ListView(
                  children: [
                    // Section 1: Business Identity
                    Text(context.loc.businessIdentity, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE11D48))),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _nameCtrl,
                            enabled: !isEdit,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: isEdit ? 'Supplier ID (Locked)' : 'Supplier Name / ID *',
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty) ? 'Supplier name required' : null,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _businessNameCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.shopDisplayName,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _groupCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.supplierGroupHint,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _typeCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.supplierTypeHint,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Section 2: Contact Details
                    Text(context.loc.contactInformation, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE11D48))),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _contactPersonCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.contactPersonName,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _mobileCtrl,
                            keyboardType: TextInputType.phone,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.primaryMobileNumber,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _whatsappCtrl,
                            keyboardType: TextInputType.phone,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.whatsAppNumber,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _phoneCtrl,
                            keyboardType: TextInputType.phone,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.alternativePhone,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: context.loc.emailAddress,
                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF141417),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Section 3: Address & Location
                    Text(context.loc.locationAndAddress, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE11D48))),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _addressCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: context.loc.fullAddress,
                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF141417),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _areaCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.marketArea,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _cityCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.cityThana,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _districtCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.district,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _postalCodeCtrl,
                            style: const TextStyle(color: Colors.white, fontSize: 13),
                            decoration: InputDecoration(
                              labelText: context.loc.postalCode,
                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                              filled: true,
                              fillColor: const Color(0xFF141417),
                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Section 4: Terms & Notes
                    Text(context.loc.commercialTermsTitle, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFE11D48))),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: _paymentTermsCtrl,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: context.loc.paymentCreditTerms,
                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF141417),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _notesCtrl,
                      maxLines: 4,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: context.loc.notebookDiaryNotes,
                        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                        hintText: 'Enter trade notes, bank details, delivery timings, or special arrangements...',
                        hintStyle: const TextStyle(color: Color(0xFF555555), fontSize: 12),
                        filled: true,
                        fillColor: const Color(0xFF141417),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                      ),
                    ),
                  ],
                ),
              ),

              const Divider(color: Color(0xFF27272A), height: 24),

              // Action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    onPressed: _isSubmitting ? null : _submit,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE11D48),
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                    ),
                    child: _isSubmitting
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(isEdit ? 'UPDATE NOTEBOOK' : 'SAVE SUPPLIER', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =============================================================
// PURCHASE MEMO CORRECTION (void / amend, supervisor-approved)
// =============================================================
class _CorrectionLine {
  final PurchaseDetailItem item;
  final TextEditingController qtyCtrl;
  final TextEditingController rateCtrl;

  _CorrectionLine(this.item)
      : qtyCtrl = TextEditingController(text: _plain(item.qty)),
        rateCtrl = TextEditingController(text: formatBdAmountText(_plain(item.rate)));

  static String _plain(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toString();

  double get qty => double.tryParse(qtyCtrl.text.trim()) ?? 0;
  double get rate => parseBdAmount(rateCtrl.text);
  bool get changed => qty != item.qty || rate != item.rate;

  void dispose() {
    qtyCtrl.dispose();
    rateCtrl.dispose();
  }
}

class CorrectPurchaseDialog extends StatefulWidget {
  final PosApiService apiService;
  final PurchaseInvoiceDetail invoice;
  final bool voidMemo;
  final void Function(String? amendedInvoice) onSuccess;

  const CorrectPurchaseDialog({
    super.key,
    required this.apiService,
    required this.invoice,
    required this.voidMemo,
    required this.onSuccess,
  });

  @override
  State<CorrectPurchaseDialog> createState() => _CorrectPurchaseDialogState();
}

class _CorrectPurchaseDialogState extends State<CorrectPurchaseDialog> {
  late final List<_CorrectionLine> _lines = widget.invoice.items.map(_CorrectionLine.new).toList();
  final _reasonCtrl = TextEditingController();
  bool _busy = false;
  String? _error;
  bool _locked = false;

  @override
  void dispose() {
    for (final l in _lines) {
      l.dispose();
    }
    _reasonCtrl.dispose();
    super.dispose();
  }

  double get _newTotal => _lines.fold(0.0, (sum, l) => sum + l.qty * l.rate);
  bool get _anyQtyDown => _lines.any((l) => l.qty < l.item.qty);

  String? _validate() {
    if (_reasonCtrl.text.trim().length < 5) return 'Please give a reason (at least 5 characters).';
    if (widget.voidMemo) return null;
    if (_lines.any((l) => l.qty <= 0 || l.rate < 0)) return 'Quantities must be above 0 and rates cannot be negative.';
    if (!_lines.any((l) => l.changed)) return 'Nothing changed yet. Edit a quantity or rate first.';
    return null;
  }

  Future<void> _submit({bool override = false}) async {
    final invalid = _validate();
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    // Every correction of a submitted memo needs a supervisor; this prompts only if not already unlocked.
    if (!await MasterControlDialog.ensureMasterControl(context, widget.apiService) || !mounted) return;

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final res = await widget.apiService.correctPurchaseInvoice(
        invoiceId: widget.invoice.id,
        action: widget.voidMemo ? 'void' : 'amend',
        reason: _reasonCtrl.text.trim(),
        items: widget.voidMemo
            ? null
            : [
                for (final l in _lines)
                  {'purchase_invoice_item': l.item.purchaseInvoiceItem, 'qty': l.qty, 'rate': l.rate},
              ],
        overrideStockLock: override,
      );
      if (!mounted) return;
      if (res['success'] == true) {
        final amended = res['amended_invoice']?.toString();
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          backgroundColor: const Color(0xFF065F46),
          content: Text(amended != null
              ? 'Memo ${widget.invoice.id} corrected. New memo: $amended'
              : 'Memo ${widget.invoice.id} voided. Stock and payable reversed.'),
        ));
        widget.onSuccess(amended);
        return;
      }
      setState(() {
        _busy = false;
        _error = res['error']?.toString() ?? 'Correction failed.';
        _locked = res['locked'] == true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Widget _field(TextEditingController c, String label, {bool money = false, double width = 110}) => SizedBox(
        width: width,
        child: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: money ? const [BdAmountInputFormatter()] : null,
          style: const TextStyle(color: Colors.white, fontSize: 13),
          decoration: InputDecoration(
            labelText: label,
            labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
            isDense: true,
            filled: true,
            fillColor: const Color(0xFF1F1F23),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
          ),
          onChanged: (_) => setState(() {
            _error = null;
            _locked = false;
          }),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final inv = widget.invoice;
    final canOverride = _locked && !widget.voidMemo && !_anyQtyDown;
    return AlertDialog(
      backgroundColor: const Color(0xFF181818),
      title: Text(widget.voidMemo ? 'Void Memo ${inv.id}' : 'Edit / Adjust Memo ${inv.id}',
          style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.voidMemo
                    ? 'Voiding cancels this memo: its stock leaves inventory and the supplier payable is reversed. A supervisor must approve.'
                    : 'Fix typing mistakes (e.g. 1,00,000 typed for 10,000). The memo is cancelled and re-issued with the same date. A supervisor must approve.',
                style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
              ),
              const SizedBox(height: 14),
              if (!widget.voidMemo) ...[
                for (final l in _lines)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text('${l.item.itemName}\n${l.item.itemCode}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white, fontSize: 12)),
                        ),
                        _field(l.qtyCtrl, 'Qty', width: 70),
                        const SizedBox(width: 8),
                        _field(l.rateCtrl, 'Rate (৳)', money: true),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 100,
                          child: Text('৳ ${formatBdAmountText((l.qty * l.rate).toStringAsFixed(0))}',
                              textAlign: TextAlign.right,
                              style: TextStyle(
                                  color: l.changed ? const Color(0xFFFBBF24) : Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                Text(
                  'Items total: ৳ ${formatBdAmountText(inv.items.fold(0.0, (s, i) => s + i.amount).toStringAsFixed(0))}'
                  '  →  ৳ ${formatBdAmountText(_newTotal.toStringAsFixed(0))}',
                  textAlign: TextAlign.right,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                key: const ValueKey('correction_reason'),
                controller: _reasonCtrl,
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                  labelText: 'Reason (required)',
                  hintText: 'e.g. Typed 100000 instead of 10000',
                  labelStyle: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                  filled: true,
                  fillColor: Color(0xFF1F1F23),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(_error!, style: const TextStyle(color: Color(0xFFF87171), fontSize: 12)),
              ],
              if (_locked && !widget.voidMemo) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B2A06),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFFB45309)),
                  ),
                  child: Text(
                    canOverride
                        ? 'Stock from this memo was already sold, so a normal correction is blocked. '
                            'A supervisor emergency override can still fix rates or add quantity: stock never ends up negative.'
                        : 'Stock from this memo was already sold. Reducing quantity is not possible; record a purchase return for the excess instead.',
                    style: const TextStyle(color: Color(0xFFFDE68A), fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel', style: TextStyle(color: Color(0xFFA1A1AA))),
        ),
        if (canOverride)
          FilledButton.icon(
            key: const ValueKey('btn_correction_override'),
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFFB45309)),
            onPressed: _busy ? null : () => _submit(override: true),
            icon: const Icon(Icons.admin_panel_settings, size: 16),
            label: const Text('Supervisor Override & Save'),
          ),
        FilledButton.icon(
          key: const ValueKey('btn_correction_submit'),
          style: FilledButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          onPressed: _busy ? null : () => _submit(),
          icon: _busy
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Icon(widget.voidMemo ? Icons.block : Icons.save, size: 16),
          label: Text(widget.voidMemo ? 'Void Memo' : 'Save Correction'),
        ),
      ],
    );
  }
}

/// Finds a product by name, code or barcode while typing. Picking one puts its code on the line and, when no rate
/// was typed yet, its last buying price. Typing a code or scanning a barcode without picking still works.
class _ProductSearchField extends StatefulWidget {
  final PosApiService api;
  final _IntakeLineItem line;
  final VoidCallback onPicked;
  const _ProductSearchField({required this.api, required this.line, required this.onPicked});

  @override
  State<_ProductSearchField> createState() => _ProductSearchFieldState();
}

class _ProductSearchFieldState extends State<_ProductSearchField> {
  final _focus = FocusNode();
  String _lastQuery = '';

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<Iterable<ItemModel>> _search(TextEditingValue v) async {
    final q = v.text.trim();
    if (q.length < 2 || q == widget.line.codeCtrl.text && widget.line.pickedName.isNotEmpty) return const [];
    _lastQuery = q;
    await Future.delayed(const Duration(milliseconds: 250)); // wait for typing to pause
    if (q != _lastQuery) return const [];
    try {
      final res = await widget.api.getProducts(search: q, pageLength: 8);
      return (res['products'] as List).cast<ItemModel>();
    } catch (_) {
      return const [];
    }
  }

  String _taka(double v) => '৳ ${formatBdAmountText(v.toStringAsFixed(0))}';

  @override
  Widget build(BuildContext context) {
    final line = widget.line;
    return RawAutocomplete<ItemModel>(
      textEditingController: line.codeCtrl,
      focusNode: _focus,
      displayStringForOption: (o) => o.itemCode,
      optionsBuilder: _search,
      onSelected: (o) {
        line.pickedName = o.itemName;
        if (line.rate <= 0 && o.buyingPrice > 0) line.rateCtrl.text = formatBdAmountText(o.buyingPrice.toStringAsFixed(0));
        widget.onPicked();
      },
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextFormField(
        key: const ValueKey('intake_product_search'),
        controller: ctrl,
        focusNode: focus,
        style: const TextStyle(color: Colors.white, fontSize: 13),
        onChanged: (_) {
          if (line.pickedName.isNotEmpty) setState(() => line.pickedName = '');
        },
        decoration: InputDecoration(
          labelText: 'Product: type name, code or scan barcode *',
          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
          helperText: line.pickedName.isEmpty ? null : '✓ ${line.pickedName}',
          helperStyle: const TextStyle(color: Color(0xFF34D399), fontSize: 11),
          prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
          filled: true,
          fillColor: const Color(0xFF1F1F23),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
        ),
      ),
      optionsViewBuilder: (context, onSelect, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          color: const Color(0xFF1F1F23),
          elevation: 8,
          borderRadius: BorderRadius.circular(8),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280, maxWidth: 460),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final o in options)
                  ListTile(
                    dense: true,
                    title: Text(o.itemName, style: const TextStyle(color: Colors.white, fontSize: 13)),
                    subtitle: Text(
                      [o.itemCode, if (o.buyingPrice > 0) 'bought for ${_taka(o.buyingPrice)}', if (o.supplierName.isNotEmpty) o.supplierName].join(' · '),
                      style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11, fontFeatures: [FontFeature.tabularFigures()]),
                    ),
                    onTap: () => onSelect(o),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

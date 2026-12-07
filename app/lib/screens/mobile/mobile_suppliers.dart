import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/finance_model.dart';
import '../../models/purchase_model.dart';
import '../../models/supplier_model.dart';
import '../../services/pos_api_service.dart';
import '../../utils/bd_amount_format.dart';
import 'mobile_buying_trip.dart';
import 'mobile_supplier_return.dart';
import 'mobile_theme.dart';
import '../../widgets/motion.dart';

/// The phone's Supplier menu: who you buy from, what you owe, their purchase memos and what was on them, plus the two
/// things done out in the market: **Scan to return** (supplier returns and exchanges by scanning the pieces) and the
/// **Buying trip** (note what you buy shop to shop; it becomes one memo per shop).
class MobileSuppliersView extends StatefulWidget {
  final PosApiService apiService;
  final bool cameraSupported;
  const MobileSuppliersView({super.key, required this.apiService, this.cameraSupported = true});

  @override
  State<MobileSuppliersView> createState() => _MobileSuppliersViewState();
}

class _MobileSuppliersViewState extends State<MobileSuppliersView> {
  List<SupplierModel> _suppliers = const [];
  String _q = '';
  bool _loading = true;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => (_loading = true, _error = null));
    try {
      final r = await widget.apiService.getSuppliers(search: _q.isEmpty ? null : _q, pageLength: 50);
      // who you owe most first, then the biggest buyers: the list answers "whom do I pay next?"
      final list = (r['suppliers'] as List).cast<SupplierModel>().toList()
        ..sort((a, b) => b.outstandingAmount != a.outstandingAmount
            ? b.outstandingAmount.compareTo(a.outstandingAmount)
            : b.totalPurchased.compareTo(a.totalPurchased));
      if (mounted) setState(() => _suppliers = list);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Widget _action(Key key, IconData icon, String title, String sub, VoidCallback onTap) => Expanded(
        child: InkWell(
          key: key,
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: Zinc.cardBox(color: Zinc.raised),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(icon, color: Zinc.accent),
              const SizedBox(height: 8),
              Text(title, style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
              Text(sub, style: TextStyle(color: Zinc.muted, fontSize: 11)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: Row(children: [
          _action(const ValueKey('btn_scan_return'), Icons.qr_code_scanner, 'Scan to return', 'Return or exchange pieces by scanning their stickers',
              () => _push(SupplierReturnPage(api: widget.apiService, cameraSupported: widget.cameraSupported))),
          const SizedBox(width: 10),
          _action(const ValueKey('btn_buying_trip'), Icons.shopping_bag_outlined, 'Buying trip', 'Note what you buy, shop to shop',
              () => _push(Scaffold(backgroundColor: Zinc.canvas, appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text('Buying trip')), body: BuyingTripView(apiService: widget.apiService)))),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: TextField(
          key: const ValueKey('supplier_search'),
          style: TextStyle(color: Zinc.text),
          decoration: InputDecoration(
              hintText: 'Find a supplier', hintStyle: TextStyle(color: Zinc.muted), prefixIcon: Icon(Icons.search, color: Zinc.muted), filled: true, fillColor: Zinc.card, isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
          onChanged: (v) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 300), () {
              _q = v.trim();
              _load();
            });
          },
        ),
      ),
      Expanded(
        child: _loading && _suppliers.isEmpty
            ? const SkeletonList()
            : _error != null
                ? Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)))
                : _suppliers.isEmpty
                    ? Center(child: Text('No suppliers found', style: TextStyle(color: Zinc.muted)))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                        itemCount: _suppliers.length + 1,
                        itemBuilder: (_, i) {
                          if (i == 0) return _OweSummary(_suppliers);
                          final s = _suppliers[i - 1];
                          final owe = s.outstandingAmount > 0;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: DecoratedBox(
                              decoration: Zinc.cardBox(),
                              child: Pressable(
                                key: ValueKey('supplier_${s.id}'),
                                onTap: () => _push(_SupplierPage(api: widget.apiService, supplier: s, cameraSupported: widget.cameraSupported)),
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(12, 12, 14, 12),
                                  child: Row(children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(12)),
                                      child: Text(s.name.trim().isEmpty ? '?' : s.name.trim()[0].toUpperCase(),
                                          style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.w600)),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                        Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600)),
                                        const SizedBox(height: 2),
                                        Text('${s.invoiceCount} memo${s.invoiceCount == 1 ? '' : 's'} · bought ${Zinc.taka(s.totalPurchased)}',
                                            style: TextStyle(color: Zinc.muted, fontSize: 13, fontFeatures: Zinc.tabular)),
                                      ]),
                                    ),
                                    const SizedBox(width: 8),
                                    Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                      Text(owe ? Zinc.taka(s.outstandingAmount) : 'Settled',
                                          style: TextStyle(color: owe ? Zinc.text : Zinc.ok, fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
                                      if (owe) Text('you owe', style: TextStyle(color: Zinc.warn, fontSize: 12)),
                                    ]),
                                  ]),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
      ),
    ]);
  }
}

class _SupplierPage extends StatefulWidget {
  final PosApiService api;
  final SupplierModel supplier;
  final bool cameraSupported;
  const _SupplierPage({required this.api, required this.supplier, required this.cameraSupported});

  @override
  State<_SupplierPage> createState() => _SupplierPageState();
}

class _SupplierPageState extends State<_SupplierPage> {
  List<PurchaseInvoiceListItem>? _memos;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.api.getPurchaseInvoices(supplier: widget.supplier.id, pageLength: 40).then((r) {
      if (mounted) setState(() => _memos = (r['invoices'] as List).cast<PurchaseInvoiceListItem>());
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    });
  }

  late double _owed = widget.supplier.outstandingAmount;

  /// Pay this supplier from cash / bank / wallet (same server call as Finance → Accounts → "tap to pay").
  Future<void> _pay() async {
    final paid = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _PaySheet(api: widget.api, supplier: widget.supplier, owed: _owed),
    );
    if (paid == null || !mounted) return;
    setState(() => _owed = (_owed - paid).clamp(0, double.infinity));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Paid ${Zinc.taka(paid)} to ${widget.supplier.name}')));
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.supplier, memos = _memos;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: Text(s.name)),
      body: ListView(children: [
        Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(14),
          decoration: Zinc.cardBox(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_owed > 0 ? 'You owe ${Zinc.taka(_owed)}' : 'Nothing owed',
                key: const ValueKey('supplier_owed'),
                style: TextStyle(color: _owed > 0 ? Zinc.text : Zinc.ok, fontSize: 24, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
            const SizedBox(height: 4),
            Text('Bought ${Zinc.taka(s.totalPurchased)} in ${s.invoiceCount} memo${s.invoiceCount == 1 ? '' : 's'}${s.mobileNo.isEmpty ? '' : ' · ${s.mobileNo}'}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          ]),
        ),
        if (_owed > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: FilledButton.icon(
              key: const ValueKey('btn_supplier_pay'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _pay,
              icon: const Icon(Icons.payments_outlined),
              label: Text('Pay ${s.name.split(' ').first}'),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: OutlinedButton.icon(
            key: const ValueKey('btn_supplier_scan_return'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupplierReturnPage(api: widget.api, cameraSupported: widget.cameraSupported))),
            icon: const Icon(Icons.qr_code_scanner),
            label: const Text('Scan pieces to return'),
          ),
        ),
        Padding(padding: EdgeInsets.fromLTRB(16, 16, 16, 4), child: Text('Memos', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold))),
        if (_error != null) Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: Colors.redAccent))),
        if (memos == null && _error == null) Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: Zinc.accent))),
        for (final m in memos ?? const <PurchaseInvoiceListItem>[])
          ListTile(
            key: ValueKey('memo_${m.id}'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => _MemoPage(api: widget.api, memo: m, cameraSupported: widget.cameraSupported))),
            title: Text('${m.isReturn ? 'Return · ' : ''}${m.id}', style: TextStyle(color: Zinc.text, fontSize: 14)),
            subtitle: Text('${m.postingDate}${m.billNo.isEmpty ? '' : ' · bill ${m.billNo}'}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(Zinc.taka(m.grandTotal.abs()), style: TextStyle(color: Zinc.text, fontSize: 13)),
              if (m.outstandingAmount > 0) Text('owe ${Zinc.taka(m.outstandingAmount)}', style: TextStyle(color: Zinc.warn, fontSize: 11)),
            ]),
          ),
      ]),
    );
  }
}

class _MemoPage extends StatefulWidget {
  final PosApiService api;
  final PurchaseInvoiceListItem memo;
  final bool cameraSupported;
  const _MemoPage({required this.api, required this.memo, required this.cameraSupported});

  @override
  State<_MemoPage> createState() => _MemoPageState();
}

class _MemoPageState extends State<_MemoPage> {
  PurchaseInvoiceDetail? _d;
  String? _error;

  @override
  void initState() {
    super.initState();
    widget.api.getPurchaseInvoiceDetail(widget.memo.id).then((d) {
      if (mounted) setState(() => _d = d);
    }).catchError((Object e) {
      if (mounted) setState(() => _error = '$e'.replaceAll('PosApiException: ', ''));
    });
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      backgroundColor: Zinc.canvas,
      appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: Text(widget.memo.id)),
      body: _error != null
          ? Center(child: Text(_error!, style: const TextStyle(color: Colors.redAccent)))
          : d == null
              ? Center(child: CircularProgressIndicator(color: Zinc.accent))
              : ListView(padding: const EdgeInsets.all(12), children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: Zinc.cardBox(),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('${d.supplierName} · ${d.postingDate}', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      Text('Total ${Zinc.taka(d.grandTotal)} · paid ${Zinc.taka(d.paidAmount)}${d.returnedAmount > 0 ? ' · sent back ${Zinc.taka(d.returnedAmount)}' : ''}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                      Text(d.outstandingAmount > 0 ? 'Still owed ${Zinc.taka(d.outstandingAmount)}' : 'Settled', style: TextStyle(color: d.outstandingAmount > 0 ? Zinc.warn : Zinc.ok, fontSize: 13, fontWeight: FontWeight.w600)),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Text('On this memo', style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold)),
                  for (final (i, it) in d.items.indexed)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(it.itemName, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.text, fontSize: 13)),
                      subtitle: Text('Line ${i + 1}', style: TextStyle(color: Zinc.muted, fontSize: 11)),
                      trailing: Text('${it.qty.toStringAsFixed(0)} × ${Zinc.taka(it.rate)}', style: TextStyle(color: Zinc.muted, fontSize: 12)),
                    ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    key: const ValueKey('btn_memo_scan_return'),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SupplierReturnPage(api: widget.api, cameraSupported: widget.cameraSupported))),
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('Scan pieces to return'),
                  ),
                ]),
    );
  }
}

/// "You owe ৳X to N suppliers" on top of the list.
class _OweSummary extends StatelessWidget {
  final List<SupplierModel> suppliers;
  const _OweSummary(this.suppliers);

  @override
  Widget build(BuildContext context) {
    final owed = suppliers.where((s) => s.outstandingAmount > 0);
    final total = owed.fold<double>(0, (t, s) => t + s.outstandingAmount);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('You owe', style: TextStyle(color: Zinc.muted, fontSize: 13)),
            Text(Zinc.taka(total), key: const ValueKey('suppliers_owed_total'),
                style: TextStyle(color: Zinc.text, fontSize: 28, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular, letterSpacing: -.5)),
          ]),
        ),
        Text(owed.isEmpty ? 'all settled' : 'to ${owed.length} supplier${owed.length == 1 ? '' : 's'}',
            style: TextStyle(color: Zinc.muted, fontSize: 13)),
      ]),
    );
  }
}

class _PaySheet extends StatefulWidget {
  final PosApiService api;
  final SupplierModel supplier;
  final double owed;
  const _PaySheet({required this.api, required this.supplier, required this.owed});

  @override
  State<_PaySheet> createState() => _PaySheetState();
}

class _PaySheetState extends State<_PaySheet> {
  late final _amount = TextEditingController(text: formatBdAmountText(widget.owed.toStringAsFixed(0)));
  // one id per payment: a double tap or a retry after a slow answer is not paid twice
  final _txId = 'phone-pay-${DateTime.now().microsecondsSinceEpoch}';
  List<FinancialAccountItem>? _accounts;
  String? _from, _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    widget.api.getFinancialOverview().then((ov) {
      final all = [...ov.cashAccounts, ...ov.bankAccounts, ...ov.walletAccounts];
      if (mounted) setState(() => (_accounts = all, _from = all.isEmpty ? null : all.first.account));
    }).catchError((Object e) {
      if (mounted) setState(() => (_accounts = const [], _error = '$e'.replaceAll('PosApiException: ', '')));
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amt = parseBdAmount(_amount.text);
    if (amt <= 0 || _from == null) return setState(() => _error = 'Type the amount and pick where the money comes from.');
    setState(() => (_saving = true, _error = null));
    try {
      await widget.api.recordSupplierSettlement(supplier: widget.supplier.id, amount: amt, paymentAccount: _from, clientTxId: _txId);
      if (mounted) Navigator.pop(context, amt);
    } catch (e) {
      if (mounted) setState(() => (_saving = false, _error = '$e'.replaceAll('PosApiException: ', '')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Pay ${widget.supplier.name}', style: TextStyle(color: Zinc.text, fontSize: 20, fontWeight: FontWeight.w600)),
        Text('You owe ${Zinc.taka(widget.owed)}', style: TextStyle(color: Zinc.muted, fontFeatures: Zinc.tabular)),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('pay_amount'),
          controller: _amount,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: const [BdAmountInputFormatter()],
          style: TextStyle(color: Zinc.text, fontSize: 22, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular),
          decoration: const InputDecoration(labelText: 'Amount', prefixText: '৳ '),
        ),
        const SizedBox(height: 14),
        Text('Paid from', style: TextStyle(color: Zinc.muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (accounts == null)
          const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator())
        else
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final a in accounts)
              ChoiceChip(
                key: ValueKey('pay_from_${a.account}'),
                label: Text('${a.name} · ${Zinc.taka(a.balance)}'),
                selected: _from == a.account,
                showCheckmark: false,
                onSelected: (_) => setState(() => _from = a.account),
              ),
          ]),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Zinc.error))),
        const SizedBox(height: 18),
        FilledButton(
          key: const ValueKey('pay_save'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          onPressed: _saving ? null : _save,
          child: _saving ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Pay'),
        ),
      ]),
    );
  }
}

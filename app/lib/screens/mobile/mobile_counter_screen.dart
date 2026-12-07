import '../../services/scan_beep.dart';
import '../../services/scan_filter.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../../widgets/barcode_camera.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../models/cart_item.dart';
import '../../models/item_model.dart';
import '../../models/sale_response.dart';
import '../../services/pos_api_service.dart';
import '../../state/cart_controller.dart';
import '../../widgets/cash_tender_modal.dart';
import '../../widgets/packet_picker.dart';
import '../../services/receipt_payload.dart';
import '../../widgets/phone_discount.dart';
import '../../widgets/receipt_dialog.dart' show normalizeBdPhone;
import '../../widgets/piece_return.dart';
import '../../services/catalog_store.dart';
import '../../widgets/motion.dart';
import 'mobile_products_view.dart' show productVariantShort;
import 'mobile_theme.dart';

/// Phone counter: camera scanner (top 25%), cart + search (middle 45%), checkout bar (bottom 30%).
class MobileCounterScreen extends StatefulWidget {
  final PosApiService apiService;
  final CartController cartController;

  /// Camera preview; off on platforms mobile_scanner doesn't support (Linux desktop, tests).
  final bool cameraSupported;

  /// `/scan` of the PC counter on this Wi-Fi; with "Send scans to PC" on, scans go to that PC's cart.
  final String? counterScanUrl;
  final http.Client? scanClient;

  /// Another screen needs the camera (pairing): release it, and turn it back on afterwards if it was on.
  final bool cameraPaused;

  MobileCounterScreen({
    super.key,
    required this.apiService,
    required this.cartController,
    bool? cameraSupported,
    this.counterScanUrl,
    this.scanClient,
    this.cameraPaused = false,
  }) : cameraSupported = cameraSupported ?? (Platform.isAndroid || Platform.isIOS);

  @override
  State<MobileCounterScreen> createState() => _MobileCounterScreenState();
}

class _MobileCounterScreenState extends State<MobileCounterScreen> {
  MobileScannerController? _scanner;
  static final _previewCamera = Platform.environment['TILLPOST_PREVIEW_CAMERA'] == '1'; // PC preview: no real camera
  bool _cameraOn = false;
  final _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<ItemModel> _matches = [];
  bool _busy = false;
  bool _sendToPc = false;

  CartController get _cart => widget.cartController;

  @override
  void initState() {
    super.initState();
    _cart.addListener(_refresh);
    if (widget.cameraSupported) _setCamera(true);
  }

  @override
  void dispose() {
    _cart.removeListener(_refresh);
    _debounce?.cancel();
    _searchCtrl.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  bool _resumeCamera = false;

  @override
  void didUpdateWidget(MobileCounterScreen old) {
    super.didUpdateWidget(old);
    if (widget.cameraPaused == old.cameraPaused) return;
    if (widget.cameraPaused) {
      _resumeCamera = _cameraOn;
      if (_cameraOn) _setCamera(false);
    } else if (_resumeCamera) {
      _resumeCamera = false;
      _setCamera(true);
    }
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _setCamera(bool on) {
    setState(() {
      _cameraOn = on;
      if (on) {
        if (!_previewCamera) _scanner ??= barcodeController();
      } else {
        _scanner?.dispose();
        _scanner = null;
      }
    });
  }

  void _toast(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: error ? Zinc.error : null,
        duration: const Duration(seconds: 2),
      ));
  }

  Future<void> _onScan(String code) async {
    if (_busy || isWebLink(code)) return; // the hang tag's website QR sits next to the barcode: not a product
    _busy = true;
    if (_sendToPc && widget.counterScanUrl != null) {
      final c = widget.scanClient ?? http.Client();
      try {
        final r = await c
            .post(Uri.parse(widget.counterScanUrl!), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'barcode': code}))
            .timeout(const Duration(seconds: 5));
        r.statusCode == 200 ? ScanBeep.ok() : ScanBeep.error();
        _toast(r.statusCode == 200 ? 'Sent to PC: $code' : 'PC refused the scan', error: r.statusCode != 200);
      } catch (_) {
        ScanBeep.error();
        _toast('PC not reachable', error: true);
      } finally {
        if (widget.scanClient == null) c.close();
        _busy = false;
      }
      return;
    }
    try {
      final item = await widget.apiService.lookupItem(code);
      ScanBeep.ok();
      await _add(item);
    } on PieceSold catch (sold) {
      ScanBeep.ok();
      try {
        final msg = mounted ? await takeBackSoldPiece(context, widget.apiService, sold) : null;
        if (msg != null) _toast(msg);
      } catch (e) {
        _toast('$e', error: true);
      }
    } on PacketScanned catch (p) {
      ScanBeep.ok();
      final picked = mounted ? await pickFromPacket(context, p) : null;
      if (picked != null) {
        try {
          await _add(await widget.apiService.lookupItem(picked));
        } catch (e) {
          _toast('$e', error: true);
        }
      }
    } catch (e) {
      ScanBeep.error();
      _toast('Not found: $code', error: true);
    } finally {
      _busy = false;
    }
  }

  /// Adds one unit. A repeat of an item already in the cart asks first (no silent increments).
  Future<void> _add(ItemModel item) async {
    final local = CatalogStore.instance.lookup(item.itemCode);
    if (local != null && local.title.isNotEmpty) item = item.copyWith(title: local.title, subtitle: local.subtitle);
    if (item.pieceNo case final piece?) {  // a piece sticker is exactly one piece
      if (_cart.hasPiece(piece)) return _toast('This sticker is already in the cart', error: true);
      _cart.addItemWithQty(item, 1);
      return _toast('Added ${item.itemName}');
    }
    final inCart = _cart.items.where((c) => c.item.itemCode == item.itemCode).firstOrNull;
    if (inCart != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Zinc.raised,
          title: Text(item.itemName, style: TextStyle(color: Zinc.text, fontSize: 16)),
          content: Text('Already ${inCart.qty} in cart. Add one more?', style: TextStyle(color: Zinc.muted)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              key: const ValueKey('btn_confirm_repeat'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add +1'),
            ),
          ],
        ),
      );
      if (ok != true) return;
      _cart.updateQuantity(item.itemCode, inCart.qty + 1);
    } else {
      if (item.stockAvailable <= 0) {
        _toast('${item.itemName} is out of stock', error: true);
        return;
      }
      _cart.addItem(item);
    }
    _toast('Added ${item.itemName}');
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().length < 2) {
      setState(() => _matches = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final res = await widget.apiService.getProducts(search: q.trim(), pageLength: 20);
        if (mounted && _searchCtrl.text == q) setState(() => _matches = (res['products'] as List).cast<ItemModel>());
      } catch (_) {
        if (mounted) setState(() => _matches = []);
      }
    });
  }

  /// Search results grouped by product name; a product with several sizes/colours opens a variant picker.
  Map<String, List<ItemModel>> get _grouped {
    final g = <String, List<ItemModel>>{};
    for (final m in _matches) {
      g.putIfAbsent(m.itemName, () => []).add(m);
    }
    return g;
  }

  Future<void> _pick(List<ItemModel> variants) async {
    final chosen = variants.length == 1
        ? variants.first
        : await showModalBottomSheet<ItemModel>(
            context: context,
            backgroundColor: Zinc.card,
            builder: (ctx) => SafeArea(
              child: ListView(
                shrinkWrap: true,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(variants.first.itemName,
                        style: TextStyle(color: Zinc.text, fontWeight: FontWeight.bold, fontSize: 16)),
                  ),
                  for (final v in variants)
                    ListTile(
                      key: ValueKey('variant_${v.itemCode}'),
                      title: Text(v.variant.isNotEmpty ? v.variant : v.itemCode, style: TextStyle(color: Zinc.text)),
                      subtitle: Text('Stock ${v.stockAvailable.toStringAsFixed(0)}',
                          style: TextStyle(color: v.stockAvailable > 0 ? Zinc.muted : Zinc.error)),
                      trailing: Text(Zinc.taka(v.sellingPrice),
                          style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular)),
                      onTap: () => Navigator.pop(ctx, v),
                    ),
                ],
              ),
            ),
          );
    if (chosen == null) return;
    _searchCtrl.clear();
    setState(() => _matches = []);
    await _add(chosen);
  }

  Future<void> _discount() async {
    final msg = await showPhoneDiscount(context, widget.apiService, _cart);
    if (msg != null && mounted) _toast(msg);
  }

  /// Receipt number typed for this cart (kept per held cart in lookupText).
  String? get _phone => normalizeBdPhone(_cart.lookupText);

  Future<void> _askPhone() async {
    final c = TextEditingController(text: _cart.lookupText);
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text('Customer phone', style: TextStyle(color: Zinc.text, fontSize: 17)),
        content: TextField(
            key: const ValueKey('customer_phone_field'),
            controller: c,
            autofocus: true,
            keyboardType: TextInputType.phone,
            style: TextStyle(color: Zinc.text, fontSize: 20),
            decoration: const InputDecoration(labelText: '01XXXXXXXXX (receipt goes here)', isDense: true),
            onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
              key: const ValueKey('customer_phone_save'),
              style: FilledButton.styleFrom(backgroundColor: Zinc.accent),
              onPressed: () => Navigator.pop(ctx, c.text),
              child: const Text('Save')),
        ],
      ),
    );
    if (r == null || !mounted) return;
    if (r.trim().isNotEmpty && normalizeBdPhone(r) == null) return _toast('That is not a valid mobile number', error: true);
    _cart.lookupText = r.trim();
    setState(() {});
  }

  Future<void> _checkout() async {
    final phone = _phone; // read before checkout: a sale clears the cart
    final payload = receiptPayload(widget.apiService, _cart, phone: phone);
    final res = await showDialog<SaleResponse>(
      context: context,
      builder: (_) => CashTenderModal(cartController: _cart, apiService: widget.apiService),
    );
    if (res == null || !mounted) return;
    if (res.success && phone != null) queueReceipt(payload, res);
    _toast(res.isOffline ? 'Saved offline; will sync' : 'Sale ${res.invoiceId ?? ''} complete${phone != null ? ' · receipt sending' : ''}');
  }

  /// Sold something that is not in the POS yet (no time to add it): type what it was and the price, it goes in the cart.
  Future<void> _quickSale() async {
    final r = await showDialog<(String, double, int)>(context: context, builder: (_) => const _QuickSaleDialog());
    if (r == null || !mounted) return;
    final (what, price, qty) = r;
    _cart.addItemWithQty(
        ItemModel(itemCode: 'QUICK-SALE#${DateTime.now().microsecondsSinceEpoch}', itemName: what, itemGroup: 'Quick sale', sellingPrice: price, currency: 'BDT', stockAvailable: 9999, uom: 'Nos'),
        qty);
    _toast('Added $what');
  }

  /// Held carts + customer phone: serve the next customer without losing this one. One scrolling row, nothing cut.
  Widget _cartTabs() {
    int units(int i) => _cart.tabAt(i).items.fold<int>(0, (n, ci) => n + ci.qty);
    final phone = _cart.lookupText.trim();
    Widget gap(Widget w) => Padding(padding: const EdgeInsets.only(right: 8), child: w);
    return SizedBox(
      height: 40,
      child: ListView(scrollDirection: Axis.horizontal, children: [
        for (var i = 0; i < _cart.tabCount; i++)
          gap(ChoiceChip(
            key: ValueKey('cart_tab_$i'),
            label: Text(i == _cart.activeTab ? 'Cart ${i + 1}' : 'Cart ${i + 1} · ${units(i)}'),
            selected: i == _cart.activeTab,
            onSelected: (_) => _cart.switchTab(i),
          )),
        if (_cart.tabCount < CartController.maxTabs)
          gap(ActionChip(
            key: const ValueKey('btn_hold_cart'),
            avatar: const Icon(Icons.pause_circle_outline, size: 18),
            label: const Text('Hold · new'),
            onPressed: _cart.isEmpty ? null : _cart.holdAndNewTab,
          )),
        gap(ActionChip(
          key: const ValueKey('btn_customer_phone'),
          avatar: Icon(_phone != null ? Icons.check_circle : Icons.phone_iphone, size: 18, color: _phone != null ? Zinc.ok : null),
          label: Text(phone.length < 4 ? 'Customer phone' : '…${phone.substring(phone.length - 4)}'),
          onPressed: _askPhone,
        )),
        gap(ActionChip(
          key: const ValueKey('btn_quick_sale'),
          avatar: const Icon(Icons.edit_note, size: 18),
          label: const Text('Not in POS'),
          onPressed: _quickSale,
        )),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final camH = (box.maxHeight * 0.26).clamp(140.0, 230.0);
      return Column(children: [
        if (widget.cameraSupported) Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 0), child: SizedBox(height: camH, child: _buildScanner())),
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 0), child: _searchField()),
        Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 6), child: _cartTabs()),
        Expanded(child: _buildMiddle()),
        _buildCheckoutBar(),
      ]);
    });
  }

  Widget _buildScanner() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: const Color(0xFF0E0B0C),
        child: Stack(fit: StackFit.expand, children: [
          AnimatedSwitcher(
            duration: Zinc.mid,
            child: _cameraOn && _previewCamera
                ? const SizedBox.expand(key: ValueKey('cam_on'))
                : _cameraOn && _scanner != null
                ? BarcodeCamera(key: const ValueKey('cam_on'), controller: _scanner!, onCode: _onScan)
                : Center(
                    key: const ValueKey('cam_off'),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.videocam_off_outlined, color: Color(0x99F7F2EB), size: 28),
                      const SizedBox(height: 6),
                      Text('Camera off', style: TextStyle(color: const Color(0x99F7F2EB), fontSize: 13)),
                    ]),
                  ),
          ),
          if (_cameraOn) const IgnorePointer(child: _ScanFrame()),
          if (widget.counterScanUrl != null)
            Positioned(
              left: 10,
              top: 10,
              child: FilterChip(
                key: const ValueKey('chip_send_to_pc'),
                label: const Text('Send scans to PC'),
                selected: _sendToPc,
                onSelected: (v) => setState(() => _sendToPc = v),
              ),
            ),
          Positioned(
            right: 10,
            top: 10,
            child: IconButton.filled(
              key: const ValueKey('btn_camera_toggle'),
              style: IconButton.styleFrom(backgroundColor: const Color(0x66000000), foregroundColor: Colors.white),
              tooltip: _cameraOn ? 'Camera off' : 'Camera on',
              onPressed: () => _setCamera(!_cameraOn),
              icon: Icon(_cameraOn ? Icons.videocam_off_outlined : Icons.videocam_outlined, size: 20),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _searchField() => TextField(
        key: const ValueKey('mobile_search_field'),
        controller: _searchCtrl,
        onChanged: _onSearchChanged,
        style: TextStyle(color: Zinc.text, fontSize: 16),
        decoration: InputDecoration(
          hintText: widget.cameraSupported ? 'Search by name, code or barcode' : 'No camera here: search by name or code',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchCtrl.text.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() {
                    _searchCtrl.clear();
                    _matches = [];
                  }),
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: Zinc.border)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: Zinc.border)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide(color: Zinc.text, width: 1.2)),
        ),
      );

  Widget _buildMiddle() {
    final groups = _grouped;
    final Widget body;
    if (groups.isNotEmpty) {
      body = ListView(key: const ValueKey('results'), padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
        for (final (i, e) in groups.entries.indexed)
          EnterOnce(
            key: ValueKey('enter_m_${e.key}'),
            delayMs: (i * 25).clamp(0, 150),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: DecoratedBox(
                decoration: Zinc.cardBox(radius: 14),
                child: Pressable(
                  key: ValueKey('match_${e.key}'),
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => _pick(e.value),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                    child: Row(children: [
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(e.value.first.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          Text(e.value.length > 1 ? '${e.value.length} variants' : productVariantShort(e.value.first.variant),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.muted, fontSize: 13)),
                        ]),
                      ),
                      Text(Zinc.taka(e.value.first.sellingPrice),
                          style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
                      const SizedBox(width: 8),
                      Icon(Icons.add_circle, color: Zinc.accent, size: 26),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ]);
    } else if (_cart.isEmpty) {
      body = Center(
        key: const ValueKey('empty'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Opacity(opacity: Zinc.palette.isDark ? .7 : .9, child: Image.asset('assets/logo/tillpost-mark.png', height: 64)),
            const SizedBox(height: 14),
            Text('Ready for the next customer', style: TextStyle(color: Zinc.text, fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(widget.cameraSupported ? 'Scan a sticker or search by name' : 'Search by name or code',
                style: TextStyle(color: Zinc.muted, fontSize: 14)),
          ]),
        ),
      );
    } else {
      body = ListView(key: const ValueKey('cart'), padding: const EdgeInsets.fromLTRB(16, 4, 16, 12), children: [
        for (final c in _cart.items)
          EnterOnce(
            key: ValueKey('enter_${c.item.itemCode}'),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Dismissible(
                key: ValueKey('cart_${c.item.itemCode}'),
                direction: DismissDirection.endToStart,
                onDismissed: (_) => _cart.removeItem(c.item.itemCode),
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 20),
                  decoration: BoxDecoration(color: Zinc.error, borderRadius: BorderRadius.circular(14)),
                  child: const Icon(Icons.delete_outline, color: Colors.white),
                ),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                  decoration: Zinc.cardBox(radius: 14),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(c.item.displayName, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text(
                          [if (c.item.variant.isNotEmpty) productVariantShort(c.item.variant), Zinc.taka(c.item.sellingPrice)].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Zinc.muted, fontSize: 13, fontFeatures: Zinc.tabular),
                        ),
                      ]),
                    ),
                    if (c.item.pieceNo == null) _stepper(c) else _pieceBadge(),
                  ]),
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Text('Swipe left to remove', textAlign: TextAlign.center, style: TextStyle(color: Zinc.muted, fontSize: 12)),
        ),
      ]);
    }
    return AnimatedSwitcher(duration: Zinc.mid, switchInCurve: Zinc.ease, child: body);
  }

  Widget _pieceBadge() => Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(20)),
          child: Text('1 pc', style: TextStyle(color: Zinc.muted, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
      );

  Widget _stepper(CartItem c) => Container(
        decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(24)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'One less',
            icon: Icon(c.qty > 1 ? Icons.remove : Icons.delete_outline, size: 20, color: Zinc.text),
            onPressed: () => c.qty > 1 ? _cart.updateQuantity(c.item.itemCode, c.qty - 1) : _cart.removeItem(c.item.itemCode),
          ),
          AnimatedSwitcher(
            duration: Zinc.fast,
            transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
            child: Text('${c.qty}', key: ValueKey(c.qty),
                style: TextStyle(color: Zinc.text, fontSize: 16, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'One more',
            icon: Icon(Icons.add, size: 20, color: Zinc.text),
            onPressed: () => _add(c.item),
          ),
        ]),
      );

  Widget _buildCheckoutBar() {
    final empty = _cart.isEmpty;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 14, 16, 14 + MediaQuery.paddingOf(context).bottom),
      decoration: BoxDecoration(
        color: Zinc.card,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Zinc.palette.isDark ? Border(top: BorderSide(color: Zinc.border)) : null,
        boxShadow: Zinc.palette.isDark ? null : const [BoxShadow(color: Color(0x141D1617), blurRadius: 24, offset: Offset(0, -6))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${_cart.totalUnits} ${_cart.totalUnits == 1 ? 'item' : 'items'}',
                  style: TextStyle(color: Zinc.muted, fontSize: 14, fontFeatures: Zinc.tabular)),
              if (_cart.discountAmount > 0)
                Text('Discount −${Zinc.taka(_cart.discountAmount)}',
                    style: TextStyle(color: Zinc.accent, fontSize: 13, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
            ]),
          ),
          RollingTaka(_cart.totalPayable,
              key: const ValueKey('mobile_total'),
              style: TextStyle(color: Zinc.text, fontSize: 32, fontWeight: FontWeight.w600, letterSpacing: -.5, fontFeatures: Zinc.tabular)),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          _roundAction(Icons.delete_sweep_outlined, 'Clear', empty ? null : _cart.clear),
          const SizedBox(width: 8),
          _roundAction(Icons.percent, _cart.discountAmount > 0 ? 'Discount ✓' : 'Discount', empty ? null : _discount,
              key: const ValueKey('btn_mobile_discount'), on: _cart.discountAmount > 0),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              key: const ValueKey('btn_mobile_pay'),
              onPressed: empty ? null : _checkout,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, 56),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(empty ? 'Pay' : 'Pay ${Zinc.taka(_cart.totalPayable)}',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600, fontFeatures: Zinc.tabular)),
              ),
            ),
          ),
        ]),
      ]),
    );
  }

  /// Clear / Discount: square icon buttons with their name as the tooltip, so Pay gets the width.
  Widget _roundAction(IconData icon, String label, VoidCallback? onTap, {Key? key, bool on = false}) => SizedBox(
        width: 56,
        height: 56,
        child: IconButton.outlined(
          key: key,
          tooltip: label,
          onPressed: onTap,
          style: IconButton.styleFrom(
            backgroundColor: on ? Zinc.soft : null,
            foregroundColor: on ? Zinc.accent : Zinc.text,
            side: BorderSide(color: on ? Zinc.accent : Zinc.border),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          ),
          icon: Icon(icon),
        ),
      );
}

/// Corner brackets and a slow sweep line over the camera: shows it is live and where to hold the sticker.
class _ScanFrame extends StatefulWidget {
  const _ScanFrame();
  @override
  State<_ScanFrame> createState() => _ScanFrameState();
}

class _ScanFrameState extends State<_ScanFrame> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, _) => CustomPaint(painter: _FramePainter(Curves.easeInOut.transform(_c.value), Zinc.accent)),
      );
}

class _FramePainter extends CustomPainter {
  final double t;
  final Color accent;
  _FramePainter(this.t, this.accent);

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCenter(center: size.center(Offset.zero), width: size.width * .72, height: size.height * .56);
    final p = Paint()
      ..color = Colors.white.withValues(alpha: .9)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const l = 22.0;
    for (final (o, dx, dy) in [(r.topLeft, 1, 1), (r.topRight, -1, 1), (r.bottomLeft, 1, -1), (r.bottomRight, -1, -1)]) {
      canvas.drawLine(o, o + Offset(l * dx, 0), p);
      canvas.drawLine(o, o + Offset(0, l * dy), p);
    }
    final y = r.top + 10 + (r.height - 20) * t;
    canvas.drawLine(Offset(r.left + 12, y), Offset(r.right - 12, y),
        Paint()
          ..color = accent.withValues(alpha: .85)
          ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.t != t;
}

/// What was sold, for how much, how many. Pops (name, price each, qty) or null.
class _QuickSaleDialog extends StatefulWidget {
  const _QuickSaleDialog();
  @override
  State<_QuickSaleDialog> createState() => _QuickSaleDialogState();
}

class _QuickSaleDialogState extends State<_QuickSaleDialog> {
  final _what = TextEditingController(), _price = TextEditingController(), _qty = TextEditingController(text: '1');
  String? _error;

  @override
  void dispose() {
    _what.dispose();
    _price.dispose();
    _qty.dispose();
    super.dispose();
  }

  void _save() {
    final what = _what.text.trim(), price = double.tryParse(_price.text.trim()) ?? 0, qty = int.tryParse(_qty.text.trim()) ?? 0;
    if (what.isEmpty || price <= 0 || qty <= 0) return setState(() => _error = 'Type what it was, the price and how many.');
    Navigator.pop(context, (what, price, qty));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        backgroundColor: Zinc.raised,
        title: Text('Not in POS yet', style: TextStyle(color: Zinc.text, fontSize: 17)),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Sold something that has no product yet? Type it here. It is sorted out after the fair.', style: TextStyle(color: Zinc.muted, fontSize: 12)),
          const SizedBox(height: 14), // the field's floating label needs room: it overlapped this line
          TextField(key: const ValueKey('quick_what'), controller: _what, autofocus: true, textCapitalization: TextCapitalization.sentences, style: TextStyle(color: Zinc.text), decoration: const InputDecoration(labelText: 'What (e.g. Corset chondri 2-piece)', isDense: true)),
          Row(children: [
            Expanded(flex: 2, child: TextField(key: const ValueKey('quick_price'), controller: _price, keyboardType: TextInputType.number, style: TextStyle(color: Zinc.text, fontFeatures: Zinc.tabular), decoration: const InputDecoration(labelText: 'Price each (৳ got)', isDense: true))),
            const SizedBox(width: 12),
            Expanded(child: TextField(key: const ValueKey('quick_qty'), controller: _qty, keyboardType: TextInputType.number, style: TextStyle(color: Zinc.text), decoration: const InputDecoration(labelText: 'How many', isDense: true), onSubmitted: (_) => _save())),
          ]),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Zinc.error))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(key: const ValueKey('quick_add'), style: FilledButton.styleFrom(backgroundColor: Zinc.accent), onPressed: _save, child: const Text('Add to cart')),
        ],
      );
}

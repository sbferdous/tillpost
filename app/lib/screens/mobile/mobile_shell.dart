import 'dart:async';
import 'dart:io' show File, Platform;

import 'package:flutter/material.dart';

import '../../services/catalog_store.dart';
import '../../services/counter_discovery.dart';
import '../../services/money_widget.dart';
import '../../services/pairing.dart';
import '../../services/update_service.dart';
import '../../services/pos_api_service.dart';
import '../../state/cart_controller.dart';
import '../../widgets/cash_tender_modal.dart';
import '../../widgets/update_log.dart';
import '../money/money_home.dart';
import '../reports/reports_home.dart';
import 'mobile_pending_pieces.dart';
import 'mobile_sales_hub.dart';
import 'mobile_sales_view.dart';
import '../../services/app_config.dart';
import '../settings/app_settings_view.dart';
import 'mobile_suppliers.dart';
import 'mobile_counter_screen.dart';
import 'mobile_pair_screen.dart';
import '../../services/studio_queue.dart';
import '../studio/studio_home.dart';
import '../website_admin_screen.dart';
import 'mobile_theme.dart';
import 'mobile_product_names.dart';
import 'mobile_add_product.dart';
import 'phone_sign_in.dart';
import 'price_stickers_page.dart';
import 'mobile_products_view.dart';

enum MobilePage { counter, sales, suppliers, products, money, reports, settings, studio, website }

/// Phone / narrow-window Tillpost: counter plus a drawer to Products, Sales, Finance…; pairing sits in the top bar.
class MobileShell extends StatefulWidget {
  final PosApiService apiService;
  final CartController cartController;
  final PairingStore? store;
  final VoidCallback? onLogout;
  final bool? cameraSupported;
  final CounterDiscovery? discovery;

  const MobileShell({
    super.key,
    required this.apiService,
    required this.cartController,
    this.store,
    this.onLogout,
    this.cameraSupported,
    this.discovery,
  });

  /// Below this width the desktop app routes here instead of the POS shell.
  static const double breakpoint = 600;

  @override
  State<MobileShell> createState() => _MobileShellState();
}

class _MobileShellState extends State<MobileShell> with WidgetsBindingObserver {
  late final PairingStore _store = widget.store ?? PairingStore.device();
  late MobilePage _page;
  late final bool _camera = widget.cameraSupported ?? (Platform.isAndroid || Platform.isIOS);
  late final CounterDiscovery _discovery = widget.discovery ?? CounterDiscovery();

  /// Counter (PC) this phone currently works through; null = none on this Wi-Fi.
  String? _counter;
  String _linkStatus = '';
  bool _connecting = false;
  Timer? _watch;
  bool _pairOpen = false; // the pairing camera is up: the counter's scanner pauses meanwhile
  int _productsRev = 0; // bumped after adding products so the list reloads
  final _scaffold = GlobalKey<ScaffoldState>();
  int _openChecks = 0; // "Sales to check" waiting: shown on the menu, fetched when the menu opens

  void _configChanged() {
    if (mounted) setState(() {});
  }

  /// Menu pages in the shop's chosen order (setting phone.menu); Counter and Settings can never disappear.
  static List<MobilePage> _menuPages() {
    final byName = {for (final p in MobilePage.values) p.name: p};
    final pages = [for (final id in AppConfig.instance.listOf('phone.menu')) ?byName[id]];
    for (final must in [MobilePage.counter, MobilePage.settings]) {
      if (!pages.contains(must)) pages.add(must);
    }
    return pages;
  }

  /// Menu sections: Sell (counter, sales) · Stock (suppliers, products) · Money · More.
  static String _group(MobilePage p) => switch (p) {
        MobilePage.counter || MobilePage.sales => 'Sell',
        MobilePage.suppliers || MobilePage.products => 'Stock',
        MobilePage.money || MobilePage.reports => 'Money',
        _ => 'More',
      };

  Widget _menuItem(MobilePage p) {
    final on = p == _page;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: on ? Zinc.accent.withValues(alpha: 0.12) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          key: ValueKey('drawer_${p.name}'),
          borderRadius: BorderRadius.circular(12),
          onTap: () => _go(p),
          child: SizedBox(
            height: 48,
            child: Row(children: [
              const SizedBox(width: 16),
              Icon(_icons[p], size: 22, color: on ? Zinc.accent : Zinc.muted),
              const SizedBox(width: 16),
              Expanded(
                child: Text(_titles[p]!,
                    style: TextStyle(color: on ? Zinc.accent : Zinc.text, fontSize: 15, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
              ),
              if (p == MobilePage.sales && _openChecks > 0)
                Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: Badge(
                      key: const ValueKey('checks_badge'),
                      backgroundColor: Zinc.accent,
                      textColor: Zinc.onAccent,
                      label: Text('$_openChecks')),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _countChecks() async {
    try {
      final n = ((await widget.apiService.saleChecks())['open_count'] as num?)?.toInt() ?? 0;
      if (mounted && n != _openChecks) setState(() => _openChecks = n);
    } catch (_) {} // offline: keep the last count
  }

  /// A tap on the home-screen Money widget: open Money (and the entry form it asked for).
  MoneyEntry? _widgetEntry;
  int _widgetTaps = 0;

  Future<void> _checkWidgetTap() async {
    final action = await MoneyWidget.takeAction();
    if (action == null || !mounted) return;
    setState(() {
      _page = MobilePage.money;
      _widgetEntry = switch (action) {
        'spent' => MoneyEntry.spent,
        'received' => MoneyEntry.received,
        _ => null,
      };
      _widgetTaps++;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkWidgetTap();
  }

  @override
  void initState() {
    super.initState();
    // Studios photos reach the shop even when the Studios page is closed
    if (!Platform.environment.containsKey('FLUTTER_TEST')) StudioQueue.instance.keepSending(widget.apiService);
    // v2 offline: finds a route every 15 s (offline -> sales queue at once) and keeps the phone's catalog copy fresh
    if (!Platform.environment.containsKey('FLUTTER_TEST')) widget.apiService.startHealthMonitor();
    AppConfig.instance.addListener(_configChanged); // menu order / pages follow the shop's settings at once
    if (!Platform.environment.containsKey('FLUTTER_TEST')) _countChecks(); // badge on Sales without opening the menu
    WidgetsBinding.instance.addObserver(this);
    _checkWidgetTap();
    final saved = _store.load();
    _page = MobilePage.counter;
    // developer preview only: start on the page named in <TILLPOST_HOME>/preview_page (scripts/phone_preview.sh)
    final home = Platform.environment['TILLPOST_HOME'];
    if (Platform.environment['TILLPOST_PHONE_PREVIEW'] == '1' && home != null) {
      final f = File('$home/preview_page');
      final want = f.existsSync() ? f.readAsStringSync().trim() : '';
      _page = MobilePage.values.asNameMap()[want.replaceFirst('menu:', '')] ?? _page;
      if (want.startsWith('menu:')) WidgetsBinding.instance.addPostFrameCallback((_) => _scaffold.currentState?.openDrawer());
      if (want == 'names') {
        _page = MobilePage.products;
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ProductNamesPage(api: widget.apiService))));
      }
      if (want == 'cart' || want == 'pay') {
        // preview only: three products from the phone copy in the cart, to see the counter in use
        _page = MobilePage.counter;
        final inStock = CatalogStore.instance.products.where((p) => p.stockAvailable > 0);
        final demo = inStock.where((p) => p.itemCode.startsWith('DEMO-')).toList(); // the seeded shop-like products
        final pick = (demo.length >= 3 ? demo : inStock.toList()).take(3).toList();
        for (final p in pick) {
          widget.cartController.addItem(p);
        }
      }
      if (want == 'pay') {
        // preview only: the payment window over that cart (tutorial video)
        WidgetsBinding.instance.addPostFrameCallback((_) => showDialog<void>(
            context: context, builder: (_) => CashTenderModal(cartController: widget.cartController, apiService: widget.apiService)));
      }
      if (want == 'prices') {
        _page = MobilePage.products;
        WidgetsBinding.instance.addPostFrameCallback(
            (_) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PriceStickersPage(api: widget.apiService))));
      }
      if (want.startsWith('sticker:')) {
        _page = MobilePage.products;
        WidgetsBinding.instance.addPostFrameCallback((_) => openProductBySticker(context, widget.apiService, want.substring(8)));
      }
      if (want == 'add') {
        _page = MobilePage.products;
        WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => Scaffold(appBar: AppBar(title: const Text('New product')), body: MobileAddProductView(apiService: widget.apiService)))));
      }
      if (want.startsWith('sale:')) {
        _page = MobilePage.sales;
        WidgetsBinding.instance.addPostFrameCallback((_) => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => MobileSaleDetail(apiService: widget.apiService, invoiceId: want.substring(5)))));
      }
    }
    // A phone that was never paired opens the pairing camera straight away; desktops are already configured.
    if (saved == null && Platform.isAndroid) WidgetsBinding.instance.addPostFrameCallback((_) => _openPair());
    if (saved != null) {
      saved.applyOffline(widget.apiService); // pages opened before the counter is found use the last route
      _connect();
      // Follow the phone between Wi-Fi networks (shop PC <-> fair laptop).
      _watch = Timer.periodic(const Duration(seconds: 20), (_) => _checkLink());
    }
  }

  @override
  void dispose() {
    AppConfig.instance.removeListener(_configChanged);
    WidgetsBinding.instance.removeObserver(this);
    _watch?.cancel();
    super.dispose();
  }

  /// Finds the counter on this Wi-Fi (last one first) and routes the app through it.
  Future<void> _connect() async {
    final saved = _store.load();
    if (saved == null || _connecting) return;
    _connecting = true;
    if (mounted) setState(() => _linkStatus = 'Looking for a Tillpost counter on this Wi-Fi…');
    try {
      final host = await _discovery.find(preferred: saved.lanHost, port: saved.lanPort);
      final info = host == null ? saved : saved.withLanHost(host);
      await info.applyTo(widget.apiService);
      if (host != null) _store.save(info);
      _counter = host;
      _linkStatus = host != null ? 'Via counter $host' : 'Via Tailscale';
    } catch (e) {
      _counter = null;
      saved.applyOffline(widget.apiService); // pages still open, from what this phone saved
      _linkStatus = 'No counter found on this Wi-Fi';
    } finally {
      _connecting = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _checkLink() async {
    final saved = _store.load();
    if (saved == null) return;
    if (_counter == null || !await _discovery.isCounter(_counter!, saved.lanPort)) await _connect();
    unawaited(widget.apiService.checkIn()); // shows this phone in the counter's "Counters & phones" list
    // New app versions come through the counter as well (it serves or forwards the update channel).
    if (_counter != null && Platform.isAndroid) {
      unawaited(UpdateService.instance.checkAndroid('http://$_counter:${saved.lanPort}/updates'));
    }
  }

  static const _titles = {
    MobilePage.counter: 'Counter',
    MobilePage.products: 'Products',
    MobilePage.studio: 'Tillpost Studios',
    MobilePage.website: 'Website',
    MobilePage.sales: 'Sales',
    MobilePage.suppliers: 'Suppliers',
    MobilePage.money: 'Finance',
    MobilePage.reports: 'Reports',
    MobilePage.settings: 'Settings',
  };
  static const _icons = {
    MobilePage.counter: Icons.point_of_sale,
    MobilePage.products: Icons.inventory_2_outlined,
    MobilePage.studio: Icons.camera_outlined,
    MobilePage.website: Icons.language,
    MobilePage.sales: Icons.receipt_long_outlined,
    MobilePage.suppliers: Icons.storefront_outlined,
    MobilePage.money: Icons.account_balance_wallet_outlined,
    MobilePage.reports: Icons.insights_outlined,
    MobilePage.settings: Icons.tune,
  };

  void _go(MobilePage p) {
    Navigator.of(context).maybePop(); // close the drawer
    setState(() => (_page = p, _widgetEntry = null));
  }

  Widget _body() => switch (_page) {
        MobilePage.counter => MobileCounterScreen(
            apiService: widget.apiService,
            cartController: widget.cartController,
            cameraSupported: _camera || Platform.environment['TILLPOST_PREVIEW_CAMERA'] == '1', // PC preview: a dark stand-in camera
            counterScanUrl: _counter == null ? null : 'http://$_counter:${_store.load()?.lanPort ?? 8088}/scan',
            cameraPaused: _pairOpen,
          ),
        MobilePage.products => MobileProductsView(key: ValueKey('products$_productsRev'), apiService: widget.apiService, cameraSupported: _camera),
        MobilePage.studio => StudioHome(api: widget.apiService, cameraSupported: _camera, addProduct: (_) => _openAddProducts()),
        MobilePage.website => WebsiteAdminScreen(api: widget.apiService),
        MobilePage.sales => MobileSalesHub(apiService: widget.apiService, openChecks: _openChecks),
        MobilePage.suppliers => MobileSuppliersView(apiService: widget.apiService, cameraSupported: _camera),
        MobilePage.money => MoneyHome(key: ValueKey('money$_widgetTaps'), apiService: widget.apiService, openEntry: _widgetEntry),
        MobilePage.reports => ReportsHome(apiService: widget.apiService),
        MobilePage.settings => AppSettingsView(apiService: widget.apiService),
      };

  /// Opens the pairing camera on top of the current page; the counter (and its cart) stays where it was.
  Future<void> _openPair() async {
    if (_pairOpen || !mounted) return;
    setState(() => _pairOpen = true);
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text),
        body: SafeArea(
          child: MobilePairScreen(
            apiService: widget.apiService,
            store: _store,
            cameraSupported: _camera,
            onPaired: (info) {
              setState(() {
                _counter = info.lanHost;
                _linkStatus = 'Via counter ${info.lanHost}';
              });
              _watch ??= Timer.periodic(const Duration(seconds: 20), (_) => _checkLink());
              Navigator.of(ctx).maybePop();
            },
          ),
        ),
      ),
    ));
    if (mounted) setState(() => _pairOpen = false);
  }

  /// Products → + : new products and pieces waiting from purchase memos / buying trips, in one place.
  Future<void> _openAddProducts() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Zinc.canvas,
        appBar: AppBar(backgroundColor: Zinc.card, foregroundColor: Zinc.text, title: const Text('Add products')),
        body: SafeArea(child: MobilePendingPiecesView(apiService: widget.apiService)),
      ),
    ));
    if (mounted) setState(() => _productsRev++);
  }

  /// Green when linked to the shop (counter or Tailscale), amber while searching, red when nothing answers.
  Widget _linkBadge() {
    final color = _connecting
        ? Zinc.warn
        : _linkStatus.startsWith('Via')
            ? Zinc.ok
            : Zinc.error;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(width: 9, height: 9, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      const SizedBox(width: 6),
      Flexible(
        child: Text(_linkStatus,
            key: const ValueKey('mobile_link_status'),
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color)),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffold,
      backgroundColor: Zinc.canvas,
      appBar: AppBar(
        backgroundColor: Zinc.canvas,
        foregroundColor: Zinc.text,
        titleSpacing: 4,
        title: Text(_titles[_page]!, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, letterSpacing: -0.3)),
        actions: [
          if (_page == MobilePage.counter)
            IconButton(
              key: const ValueKey('counter_open_sales'),
              tooltip: 'Sales',
              icon: Badge(
                isLabelVisible: _openChecks > 0,
                backgroundColor: Zinc.accent,
                label: Text('$_openChecks'),
                child: const Icon(Icons.receipt_long_outlined),
              ),
              onPressed: () => setState(() => _page = MobilePage.sales),
            ),
        ],
        // Connection line + Pair button: on the Counter only (owner, 3 Dec: saves space on every other page).
        bottom: _page != MobilePage.counter ? null : PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
            child: Row(children: [
              Expanded(
                child: _linkStatus.isEmpty
                    ? Row(children: [
                        Container(width: 8, height: 8, decoration: BoxDecoration(color: Zinc.muted, shape: BoxShape.circle)),
                        const SizedBox(width: 8),
                        Flexible(child: Text('Not paired with a POS', overflow: TextOverflow.ellipsis, style: TextStyle(color: Zinc.muted, fontSize: 13))),
                      ])
                    : _linkBadge(),
              ),
              if (_store.load() != null)
                IconButton(tooltip: 'Reconnect', icon: const Icon(Icons.sync, size: 20), onPressed: _connecting ? null : _connect),
              TextButton.icon(
                key: const ValueKey('btn_pair'),
                style: TextButton.styleFrom(foregroundColor: Zinc.text, minimumSize: const Size(0, 40)),
                icon: const Icon(Icons.qr_code_scanner, size: 18),
                label: Text(_store.load() == null ? 'Pair with POS' : 'Pair again', style: const TextStyle(fontWeight: FontWeight.w600)),
                onPressed: _openPair,
              ),
            ]),
          ),
        ),
      ),
      floatingActionButton: _page != MobilePage.products
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey('fab_add_products'),
              backgroundColor: Zinc.accent,
              foregroundColor: Zinc.onAccent,
              icon: const Icon(Icons.add),
              label: const Text('Add products'),
              onPressed: _openAddProducts,
            ),
      onDrawerChanged: (open) => open ? _countChecks() : null,
      drawer: Drawer(
        backgroundColor: Zinc.card,
        child: SafeArea(
          child: ListView(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                // the brand lockup (mark + script Tillpost + Tillpost): paper on ink, red+ink on paper
                child: Image.asset(
                    Zinc.palette.isDark ? 'assets/logo/tillpost-lockup-paper.png' : 'assets/logo/tillpost-lockup-primary.png',
                    key: const ValueKey('drawer_logo'), height: 76, semanticLabel: 'Tillpost'),
              ),
            ),
            if (PhoneSession.instance.account case final acc?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  decoration: BoxDecoration(color: Zinc.raised, borderRadius: BorderRadius.circular(16)),
                  child: Row(children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: Zinc.soft,
                      child: Text(acc.initials, style: TextStyle(color: Zinc.accent, fontWeight: FontWeight.w600, fontSize: 13)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(acc.name, key: const ValueKey('drawer_account'), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Zinc.text, fontWeight: FontWeight.w600)),
                    ),
                    TextButton.icon(
                      key: const ValueKey('drawer_lock'),
                      style: TextButton.styleFrom(foregroundColor: Zinc.text),
                      icon: const Icon(Icons.lock_outline, size: 18),
                      label: const Text('Lock'),
                      onPressed: () {
                        Navigator.of(context).pop();
                        PhoneSession.instance.lock();
                      },
                    ),
                  ]),
                ),
              ),
            for (final (i, p) in _menuPages().indexed) ...[
              if (i == 0 || _group(p) != _group(_menuPages()[i - 1]))
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 18, 16, 6),
                  child: Text(_group(p).toUpperCase(),
                      style: TextStyle(color: Zinc.muted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
                ),
              _menuItem(p),
            ],
            Divider(color: Zinc.border),
            ListTile(
              key: const ValueKey('drawer_update_log'),
              leading: Icon(Icons.system_update_alt, color: Zinc.muted),
              title: Text('Updates', style: TextStyle(color: Zinc.text)),
              subtitle: Text(appVersionLabel, style: TextStyle(color: Zinc.muted, fontSize: 12)),
              onTap: () => showModalBottomSheet<void>(
                context: context,
                backgroundColor: Zinc.card,
                isScrollControlled: true,
                builder: (_) => const SafeArea(
                  child: SingleChildScrollView(padding: EdgeInsets.all(20), child: UpdateLog()),
                ),
              ),
            ),
            if (widget.onLogout != null)
              ListTile(
                leading: Icon(Icons.logout, color: Zinc.muted),
                title: Text('Log out', style: TextStyle(color: Zinc.text)),
                onTap: widget.onLogout,
              ),
          ]),
        ),
      ),
      // menu page changes cross-fade with a small rise; instant when animations are off (setting appearance.animations)
      body: SafeArea(
        child: Column(children: [
          // the page on screen is this phone's saved copy (shop out of reach): say how old it is
          ValueListenableBuilder<DateTime?>(
            valueListenable: widget.apiService.savedCopy,
            builder: (_, at, _) => at == null || _page == MobilePage.counter
                ? const SizedBox.shrink()
                : Container(
                    key: const Key('saved_copy_bar'),
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    color: Zinc.soft,
                    child: Row(children: [
                      Icon(Icons.cloud_off, size: 16, color: Zinc.warn),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('Offline · saved ${_savedWhen(at)}. New changes show when the shop is back.',
                              style: TextStyle(color: Zinc.text, fontSize: 13))),
                    ]),
                  ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(a), child: child),
              ),
              child: KeyedSubtree(key: ValueKey(_page), child: _body()),
            ),
          ),
        ]),
      ),
    );
  }
}

/// "at 22:15" today, else "on 2 Dec 22:15".
String _savedWhen(DateTime at) {
  final now = DateTime.now();
  final hm = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  if (at.year == now.year && at.month == now.month && at.day == now.day) return 'at $hm';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return 'on ${at.day} ${m[at.month - 1]} $hm';
}

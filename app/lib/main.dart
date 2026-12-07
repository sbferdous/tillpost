import 'dart:io' show Directory, File, Platform;
import 'services/app_home.dart' show tillpostHome;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'screens/website_admin_screen.dart';
import 'screens/customer_screen.dart';
import 'screens/login_screen.dart';
import 'screens/mobile/mobile_shell.dart';
import 'screens/mobile/phone_sign_in.dart';
import 'screens/money_screen.dart';
import 'screens/money/money_home.dart';
import 'screens/pos_cashier_screen.dart';
import 'screens/products_screen.dart';
import 'screens/purchase_screen.dart';
import 'screens/reports_screen.dart';
import 'screens/reports/reports_home.dart';
import 'theme/app_theme.dart';
import 'screens/sales_screen.dart';
import 'screens/settings_screen.dart';
import 'models/cashier_model.dart';
import 'models/settings_models.dart';
import 'l10n/app_localizations.dart';
import 'services/sticker_print.dart';
import 'services/desktop_entry.dart';
import 'services/lan_scanner_server.dart';
import 'services/receipt_outbox.dart';
import 'services/update_service.dart';
import 'widgets/update_banner.dart';
import 'services/localization_service.dart';
import 'services/app_config.dart';
import 'screens/mobile/mobile_theme.dart';
import 'widgets/phone_preview_frame.dart';
import 'services/catalog_store.dart';
import 'services/pos_api_service.dart';
import 'state/cart_controller.dart';

/// Developer preview: the phone app in a phone-sized frame on the PC (any window size, tiling window managers too).
/// Run: pos/scripts/phone_preview.sh. Never set on shop PCs.
final bool _phonePreview = !kIsWeb && Platform.environment['TILLPOST_PHONE_PREVIEW'] == '1';
final bool _phoneUi = !kIsWeb && (Platform.isAndroid || _phonePreview);

/// The preview's start page (scripts/phone_preview.sh writes it), '' when none.
String _previewPage() {
  try {
    return File('${Platform.environment['TILLPOST_HOME'] ?? ''}/preview_page').readAsStringSync().trim();
  } catch (_) {
    return '';
  }
}

void main() {
  AppConfig.instance.load(); // settings kept from the shop's last answer (offline start)
  CatalogStore.instance.load(); // phone's offline catalog copy, before anything can scan
  runApp(const TillpostApp(initialAuthenticated: false));
  DesktopEntry.refresh(); // PC menu/taskbar icon follows app updates
}

class TillpostApp extends StatefulWidget {
  final CartController? cartController;
  final PosApiService? apiService;
  final bool initialAuthenticated;

  const TillpostApp({
    super.key,
    this.cartController,
    this.apiService,
    this.initialAuthenticated = true,
  });

  @override
  State<TillpostApp> createState() => _TillpostAppState();
}

class _TillpostAppState extends State<TillpostApp> {
  /// One cart for the whole app: the wide and narrow layouts swap when the window is resized (or shrinks while the
  /// screen is locked), and each used to make its own, so the cart was lost.
  late final CartController _cart = widget.cartController ?? CartController();
  late bool _isAuthenticated;
  String _currentOperator = 'Operator';
  String? _currentCashierId;
  late final PosApiService _apiService;
  late final TillpostEnvironmentConfig _bootConfig;
  bool _isSandbox = false;

  @override
  void initState() {
    super.initState();
    _isAuthenticated = widget.initialAuthenticated;
    _apiService = widget.apiService ?? PosApiService();
    _bootConfig = _apiService.config;
    // Phones keep the last answer of every page, shown when the shop is out of reach.
    if (_phoneUi && widget.apiService == null) {
      _apiService.readCache =
          File('${Platform.isAndroid ? Directory.systemTemp.parent.path : '$tillpostHome/.tillpost'}/read_cache.json');
    }
    // Paired phones reach the shop server through this counter (LAN listener, /backend/...).
    LanScannerServer.instance.backendBaseUrl = () => _apiService.baseUrl;
    // Phones print stickers on this counter's printer through the same listener.
    if (!kIsWeb && !Platform.isAndroid) LanScannerServer.instance.onPrintRequest = (r) => printForPhone(_apiService, r);
    // Counters: background updates from the update channel (TILLPOST_UPDATE_URL). Phones check via their counter.
    if (!kIsWeb && !Platform.isAndroid) UpdateService.instance.startDesktop();
    // Counters: offline sales go up and waiting receipts go out on their own (every minute, and on reconnect).
    // Phones too: a sale saved offline on a phone must reach the shop on its own.
    if (!kIsWeb && !Platform.environment.containsKey('FLUTTER_TEST')) {
      startBackgroundSending(_apiService);
    }
  }

  void _onEnterSandbox() {
    setState(() {
      _isSandbox = true;
      _isAuthenticated = true;
      _currentOperator = 'Sandbox';
      _currentCashierId = null;
    });
  }

  void _onLoginSuccess(String operatorName, String? cashierId) {
    if (widget.cartController != null && cashierId != null) {
      widget.cartController!.setSelectedCashier(
        CashierModel(id: cashierId, name: operatorName),
      );
    }
    setState(() {
      _isAuthenticated = true;
      _currentOperator = operatorName;
      _currentCashierId = cashierId;
    });
  }

  void _onLogout() {
    _apiService.revokeMasterControl();
    _cart
      ..discardAllTabs() // the next cashier starts clean; held sandbox carts must not leak into the real shop
      ..setSelectedCashier(null);
    if (_isSandbox) _apiService.resetEnvironment(_bootConfig);
    setState(() {
      _isAuthenticated = false;
      _isSandbox = false;
    });
  }

  Widget _buildSandboxBanner(BuildContext context) {
    return Material(
      key: const ValueKey('sandbox_banner'),
      color: const Color(0xFF141417),
      shape: const Border.fromBorderSide(BorderSide(color: Color(0xFFE11D48))),
      child: SizedBox(
        height: 32,
        child: Row(
          children: [
            const SizedBox(width: 12),
            Expanded(
              child: Text(context.loc.sandboxBanner,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
            TextButton(
              key: const ValueKey('btn_exit_sandbox'),
              onPressed: _onLogout,
              child: Text(context.loc.exitSandbox, style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([LocalizationService(), AppConfig.instance]), // language, light/dark, animations
      builder: (context, _) {
        final loc = LocalizationService();
        final cfg = AppConfig.instance;
        return MaterialApp(
          title: 'Tillpost Retail POS',
          debugShowCheckedModeBanner: false,
          // "Update ready" strip above every screen (login included).
          builder: (context, child) {
            // Zinc.* colours follow the mode in use; a mode change rebuilds the whole tree (keyed) so nothing keeps old colours
            final brightness = Theme.of(context).brightness;
            Zinc.palette = brightness == Brightness.dark ? Palette.dark : Palette.light;
            final app = KeyedSubtree(
              key: ValueKey(brightness),
              child: Column(children: [const UpdateBanner(), Expanded(child: child ?? const SizedBox())]),
            );
            return _phonePreview ? PhonePreviewFrame(child: app) : app;
          },
          locale: loc.currentLocale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: tillpostTheme(Palette.light),
          darkTheme: tillpostTheme(Palette.dark),
          // phones follow the setting (this phone's own choice first); PC screens are dark-only until they are converted
          themeMode: _phoneUi ? cfg.themeMode : ThemeMode.dark,
          themeAnimationDuration: const Duration(milliseconds: 250),
          home: (_phoneUi && !Platform.environment.containsKey('FLUTTER_TEST'))
              ? PhoneGate(
                  api: _apiService,
                  previewPage: _phonePreview ? _previewPage() : null,
                  child: MobileShell(apiService: _apiService, cartController: _cart),
                )
              : (_isAuthenticated
                  ? Builder(
                      builder: (context) {
                        if (MediaQuery.of(context).size.width < MobileShell.breakpoint) {
                          return MobileShell(apiService: _apiService, cartController: _cart, onLogout: _onLogout);
                        }
                        final shell = TillpostShell(
                          cartController: _cart,
                          apiService: _apiService,
                          currentOperator: _currentOperator,
                          cashierId: _currentCashierId,
                          onLogout: _onLogout,
                        );
                        if (!_isSandbox) return shell;
                        return Column(children: [_buildSandboxBanner(context), Expanded(child: shell)]);
                      },
                    )
                  : LoginScreen(
                      apiService: _apiService,
                      onLoginSuccess: _onLoginSuccess,
                      onEnterSandbox: _onEnterSandbox,
                      cartController: widget.cartController,
                    )),
        );
      },
    );
  }
}

class TillpostShell extends StatefulWidget {
  final CartController? cartController;
  final PosApiService? apiService;
  final String currentOperator;
  final String? cashierId;
  final VoidCallback? onLogout;

  const TillpostShell({
    super.key,
    this.cartController,
    this.apiService,
    this.currentOperator = 'Operator',
    this.cashierId,
    this.onLogout,
  });

  @override
  State<TillpostShell> createState() => _TillpostShellState();
}

class _SidebarItem {
  final int moduleIndex;
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const _SidebarItem({
    required this.moduleIndex,
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });
}

class _TillpostShellState extends State<TillpostShell> {
  // Default to index 0: HOME = POS
  int selectedIndex = 0;
  // Set by Reports > Data Health deep links; cleared on any sidebar navigation.
  String? _productsSearch;
  int _productsTab = 0;
  String? _purchaseMemo; // a memo opened from a product's details ("Open memo")
  int _productsLink = 0; // bumped by a Data Health link: Products opens fresh with the new search

  // Screens stay alive once opened, so switching back is instant (no rebuild, no reload, filters kept).
  // A screen's widget is rebuilt only when it becomes shown or hidden, or the language changes; others are reused as-is.
  final Map<int, (bool, bool, Widget)> _modules = {};

  void _openDataHealthTarget(String target, String? itemCode) {
    final index = switch (target) {
      'item_master' || 'stock_reconciliation' => 3,
      'purchasing_intake' => 2,
      'loyalty_ledger' => 4,
      _ => null,
    };
    if (index == null) return;
    setState(() {
      _productsSearch = index == 3 ? itemCode : null;
      _productsTab = target == 'stock_reconciliation' ? 1 : 0;
      _productsLink++;
      _modules.remove(3);
      selectedIndex = index;
    });
  }

  late final CartController _cartController;
  late final PosApiService _apiService;
  SidebarSettingsModel _sidebarSettings = const SidebarSettingsModel();

  // The 8 canonical sidebar destinations
  static const List<_SidebarItem> sidebarItems = [
    _SidebarItem(
      moduleIndex: 0,
      label: 'Home',
      icon: Icons.storefront_outlined,
      selectedIcon: Icons.storefront,
    ),
    _SidebarItem(
      moduleIndex: 1,
      label: 'Sales',
      icon: Icons.receipt_long_outlined,
      selectedIcon: Icons.receipt_long,
    ),
    _SidebarItem(
      moduleIndex: 2,
      label: 'Purchasing',
      icon: Icons.shopping_bag_outlined,
      selectedIcon: Icons.shopping_bag,
    ),
    _SidebarItem(
      moduleIndex: 3,
      label: 'Products',
      icon: Icons.checkroom_outlined,
      selectedIcon: Icons.checkroom,
    ),
    _SidebarItem(
      moduleIndex: 4,
      label: 'Customers',
      icon: Icons.people_outline,
      selectedIcon: Icons.people,
    ),
    _SidebarItem(
      moduleIndex: 5,
      label: 'Money',
      icon: Icons.account_balance_wallet_outlined,
      selectedIcon: Icons.account_balance_wallet,
    ),
    _SidebarItem(
      moduleIndex: 6,
      label: 'Reports',
      icon: Icons.bar_chart_outlined,
      selectedIcon: Icons.bar_chart,
    ),
    _SidebarItem(
      moduleIndex: 7,
      label: 'Settings',
      icon: Icons.settings_outlined,
      selectedIcon: Icons.settings,
    ),
    _SidebarItem(
      moduleIndex: 8,
      label: 'Website',
      icon: Icons.language_outlined,
      selectedIcon: Icons.language,
    ),
  ];

  static const Map<String, int> _moduleKeyToIndex = {
    'home': 0,
    'sales': 1,
    'purchasing': 2,
    'products': 3,
    'customers': 4,
    'money': 5,
    'reports': 6,
    'settings': 7,
    'website': 8,
  };

  String _getSidebarItemLabel(_SidebarItem item, BuildContext context) {
    final loc = context.loc;
    switch (item.moduleIndex) {
      case 0:
        return loc.navHome;
      case 1:
        return loc.navSales;
      case 2:
        return loc.navPurchasing;
      case 3:
        return loc.navProducts;
      case 4:
        return loc.navCustomers;
      case 5:
        return loc.navMoney;
      case 6:
        return loc.navReports;
      case 7:
        return loc.navSettings;
      default:
        return item.label;
    }
  }

  List<_SidebarItem> get _visibleSidebarItems {
    final List<_SidebarItem> list = [];
    final order = _sidebarSettings.moduleOrder;
    for (final key in order) {
      final idx = _moduleKeyToIndex[key];
      if (idx != null && _isModuleVisible(idx)) {
        list.add(sidebarItems[idx]);
      }
    }
    // Safeguard: Ensure Home is always included (first if missing)
    if (!list.any((item) => item.moduleIndex == 0)) {
      list.insert(0, sidebarItems[0]);
    }
    // Safeguard: Ensure Settings is always included (last if missing)
    if (!list.any((item) => item.moduleIndex == 7)) {
      list.add(sidebarItems[7]);
    }
    // Website (the website's admin) always sits just above Settings; it is not in the saved order.
    if (!list.any((item) => item.moduleIndex == 8)) list.insert(list.indexWhere((item) => item.moduleIndex == 7), sidebarItems[8]);
    return list;
  }

  bool _isModuleVisible(int index) {
    switch (index) {
      case 0:
        return true;
      case 1:
        return _sidebarSettings.sales;
      case 2:
        return _sidebarSettings.purchasing;
      case 3:
        return _sidebarSettings.products;
      case 4:
        return _sidebarSettings.customers;
      case 5:
        return _sidebarSettings.money;
      case 6:
        return _sidebarSettings.reports;
      case 7:
        return true;
      default:
        return true;
    }
  }

  @override
  void initState() {
    super.initState();
    _cartController = widget.cartController ?? CartController();
    if (widget.cashierId != null && _cartController.selectedCashier == null) {
      _cartController.setSelectedCashier(
        CashierModel(id: widget.cashierId!, name: widget.currentOperator),
      );
    }
    _apiService = widget.apiService ?? PosApiService();
    _loadSidebarSettings();
  }

  Future<void> _loadSidebarSettings() async {
    try {
      final settings = await _apiService.getSidebarSettings();
      if (mounted) {
        setState(() {
          _sidebarSettings = settings;
          if (!_isModuleVisible(selectedIndex)) {
            selectedIndex = 0;
          }
        });
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    if (widget.cartController == null) {
      _cartController.dispose();
    }
    if (widget.apiService == null) {
      _apiService.dispose();
    }
    super.dispose();
  }

  Widget _buildBody() {
    final current = selectedIndex >= 0 && selectedIndex < sidebarItems.length ? selectedIndex : 0;
    final bangla = LocalizationService().isBangla;
    if (!_modules.containsKey(current)) _modules[current] = (false, bangla, const SizedBox.shrink());
    for (final i in _modules.keys.toList()) {
      final active = i == current;
      final (wasActive, wasBangla, built) = _modules[i]!;
      if (wasActive != active || wasBangla != bangla || built is SizedBox) {
        _modules[i] = (
          active,
          bangla,
          TickerMode(
            enabled: active,
            // A hidden screen can't hold the keyboard (the counter's barcode box would swallow typing elsewhere).
            child: ExcludeFocus(
              excluding: !active,
              child: KeyedSubtree(key: ValueKey('module-$i-${i == 3 ? _productsLink : 0}'), child: _buildModule(i, active)),
            ),
          ),
        );
      }
    }
    return IndexedStack(
      index: current,
      children: [for (var i = 0; i < sidebarItems.length; i++) _modules[i]?.$3 ?? const SizedBox.shrink()],
    );
  }

  Widget _buildModule(int index, bool active) {
    switch (index) {
      case 0:
        return PosCashierScreen(
          cartController: _cartController,
          apiService: _apiService,
          isActive: active,
          onNavigateToSettings: () => setState(() => selectedIndex = 7),
        );
      case 1:
        return SalesScreen(
          apiService: _apiService,
          isActive: active,
          onReturnHome: () => setState(() => selectedIndex = 0),
        );
      case 2:
        return PurchaseScreen(
          apiService: _apiService,
          onReturnHome: () => setState(() => selectedIndex = 0),
          initialInvoiceId: _purchaseMemo,
        );
      case 3:
        return ProductsScreen(
          apiService: _apiService,
          isActive: active,
          onReturnHome: () => setState(() => selectedIndex = 0),
          onOpenMemo: (memo) => setState(() {
            _purchaseMemo = memo;
            selectedIndex = 2;
          }),
          initialSearch: _productsSearch,
          initialTab: _productsTab,
        );
      case 4:
        return CustomerScreen(
          apiService: _apiService,
          onReturnHome: () => setState(() => selectedIndex = 0),
        );
      case 5:
        return MoneyHome(
          apiService: _apiService,
          isActive: active,
          onReturnHome: () => setState(() => selectedIndex = 0),
          onOpenAdvanced: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (ctx) => Scaffold(
              body: MoneyScreen(
                apiService: _apiService,
                onReturnHome: () => Navigator.of(ctx).pop(),
                onNavigateToPurchasing: () {
                  Navigator.of(ctx).pop();
                  setState(() => selectedIndex = 2);
                },
              ),
            ),
          )),
        );
      case 6:
        return ReportsHome(
          apiService: _apiService,
          isActive: active,
          onReturnHome: () => setState(() => selectedIndex = 0),
          // The detailed reports (data health fixes, AI advisor) stay one tap away.
          onOpenAdvanced: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (ctx) => Scaffold(
              body: ReportsScreen(
                apiService: _apiService,
                onReturnHome: () => Navigator.of(ctx).pop(),
                onDataHealthAction: (target, code) {
                  Navigator.of(ctx).pop();
                  _openDataHealthTarget(target, code);
                },
              ),
            ),
          )),
        );
      case 8:
        return WebsiteAdminScreen(api: _apiService);
      case 7:
        return SettingsScreen(
          apiService: _apiService,
          onReturnHome: () => setState(() => selectedIndex = 0),
          onSidebarSettingsChanged: (updated) {
            setState(() {
              _sidebarSettings = updated;
              if (!_isModuleVisible(selectedIndex)) {
                selectedIndex = 0;
              }
            });
          },
        );
      default:
        return const SizedBox.shrink();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 768;

        if (isDesktop) {
          return Scaffold(
            backgroundColor: const Color(0xFF09090B),
            body: Row(
              children: [
                // Permanent Left Sidebar
                SizedBox(
                  width: 210,
                  child: _buildSidebar(),
                ),
                const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                // Main Workspace Area
                Expanded(child: _buildBody()),
              ],
            ),
          );
        }

        // Narrow screen fallback
        return Scaffold(
          backgroundColor: const Color(0xFF09090B),
          body: _buildBody(),
          bottomNavigationBar: NavigationBar(
            backgroundColor: const Color(0xFF141417),
            indicatorColor: const Color(0xFF2A080A),
            selectedIndex: () {
              final idx = _visibleSidebarItems.indexWhere((item) => item.moduleIndex == selectedIndex);
              return idx >= 0 && idx < 5 ? idx : 0;
            }(),
            onDestinationSelected: (visibleIdx) {
              if (visibleIdx < _visibleSidebarItems.length) {
                setState(() {
                  selectedIndex = _visibleSidebarItems[visibleIdx].moduleIndex;
                  _productsSearch = null;
                  _productsTab = 0;
                });
              }
            },
            destinations: _visibleSidebarItems
                .take(5)
                .map(
                  (item) => NavigationDestination(
                    icon: Icon(item.icon, color: const Color(0xFFA0A0A0)),
                    selectedIcon:
                        Icon(item.selectedIcon, color: const Color(0xFFE11D48)),
                    label: _getSidebarItemLabel(item, context),
                  ),
                )
                .toList(),
          ),
        );
      },
    );
  }

  Widget _buildSidebar() {
    return Container(
      color: const Color(0xFF141417),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Sidebar Header with Brand Logo & Title
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                Image.asset(
                  'assets/logo/tillpost-logo.png',
                  height: 32,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.storefront,
                    color: Color(0xFFE11D48),
                    size: 28,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.loc.loginTitle,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.5,
                          color: Colors.white,
                        ),
                      ),
                      Text(
                        context.loc.appSubtitle,
                        style: const TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w500,
                          letterSpacing: 0.6,
                          color: Color(0xFFE11D48),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFF27272A)),

          // Dynamic Navigation Items
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 8),
              itemCount: _visibleSidebarItems.length,
              itemBuilder: (context, index) {
                final item = _visibleSidebarItems[index];
                final isSelected = selectedIndex == item.moduleIndex;

                return InkWell(
                  onTap: () {
                    setState(() {
                      selectedIndex = item.moduleIndex;
                      _productsSearch = null;
                      _productsTab = 0;
                    });
                  },
                  child: Container(
                    margin:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? const Color(0xFF2A080A)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                      border: isSelected
                          ? Border.all(
                              color: const Color(0xFFE11D48).withValues(alpha: 0.5))
                          : null,
                    ),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Icon(
                          isSelected ? item.selectedIcon : item.icon,
                          size: 18,
                          color: isSelected
                              ? const Color(0xFFE11D48)
                              : const Color(0xFFA0A0A0),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _getSidebarItemLabel(item, context),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color:
                                  isSelected ? Colors.white : const Color(0xFFA0A0A0),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (item.moduleIndex == 0) ...[
                          const SizedBox(width: 4),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE11D48),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              context.loc.posBadge,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          const Divider(height: 1, color: Color(0xFF27272A)),
          // Footer with Operator Info & Logout
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            color: const Color(0xFF0F0F0F),
            child: Row(
              children: [
                const Icon(Icons.person, size: 16, color: Color(0xFFE11D48)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.currentOperator == 'Operator' ? context.loc.operator : widget.currentOperator,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        widget.cashierId ?? 'ERPNext v16',
                        style: const TextStyle(fontSize: 10, color: Color(0xFF666666)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (widget.onLogout != null)
                  IconButton(
                    icon: const Icon(Icons.logout, size: 16, color: Color(0xFFA0A0A0)),
                    tooltip: context.loc.lockTerminal,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: widget.onLogout,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PagePlaceholder extends StatelessWidget {
  final String title;
  final IconData icon;
  final VoidCallback? onReturnHome;

  const PagePlaceholder({
    super.key,
    required this.title,
    required this.icon,
    this.onReturnHome,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Center(
        child: Container(
          width: 480,
          padding: const EdgeInsets.all(32),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  color: Color(0xFF1F1F23),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, size: 48, color: const Color(0xFFE11D48)),
              ),
              const SizedBox(height: 20),
              Text(
                '$title Module',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                context.loc.managedThroughErpnextBackendDesc,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: Color(0xFFA0A0A0)),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                icon: const Icon(Icons.storefront, size: 18),
                label: Text(context.loc.returnToPosHomeBtn),
                onPressed: onReturnHome,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

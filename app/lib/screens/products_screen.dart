import 'studio/studio_home.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../widgets/quick_stock.dart';
import 'product_web_screen.dart';
import '../models/item_model.dart';
import '../models/purchase_model.dart';
import '../models/settings_models.dart';
import '../models/stock_model.dart';
import '../services/pos_api_service.dart';
import '../models/sticker_model.dart';
import 'products/barcode_studio.dart';
import '../widgets/product_editor.dart';
import '../widgets/sticker_names_dialog.dart';
import '../widgets/vat_picker.dart';
import '../services/localization_service.dart';
import 'login_screen.dart';
import '../utils/bd_amount_format.dart';
import '../widgets/error_bubble.dart';
import '../services/app_home.dart';

/// Attribute values (sizes, colours) arrive as `'32B'` or `{'value': '32B', 'abbr': '32B'}`; return the plain value.
String attrValueOf(dynamic e) => e is Map ? (e['value'] ?? e['abbr'] ?? '').toString() : e.toString();

class ProductsScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  /// Opens a purchase memo in Purchasing (from a product's details).
  final void Function(String memo)? onOpenMemo;
  final String? initialSearch; // pre-filled catalog + stock search (Data Health deep link)
  final int initialTab; // 0 Catalog, 1 Stock, 2 Barcodes
  /// The app keeps this screen alive; becoming shown again refreshes the list (stock changes with sales).
  final bool isActive;

  const ProductsScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.onOpenMemo,
    this.initialSearch,
    this.initialTab = 0,
    this.isActive = true,
  });

  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> with SingleTickerProviderStateMixin {
  @override
  void didUpdateWidget(ProductsScreen old) {
    super.didUpdateWidget(old);
    if (widget.isActive && !old.isActive) _loadProducts(page: _catalogPage);
  }

  late final TabController _tabController;

  // -------------------------------------------------------------
  // TAB 0: PRODUCT CATALOG STATE
  // -------------------------------------------------------------
  final TextEditingController _catalogSearchCtrl = TextEditingController();
  String _selectedGroup = 'All';
  List<String> _itemGroups = ['All'];
  List<CategoryModel> _categories = [];
  bool _isLoadingCategories = false;
  bool _isCategoryPanelVisible = true;
  final Set<String> _expandedCategoryNodes = {};

  int _catalogPage = 1;
  int _catalogTotalCount = 0;
  bool _isLoadingCatalog = false;
  String? _catalogError;
  List<ItemModel> _products = [];
  Map<String, dynamic>? _selectedDetail;
  bool _isLoadingDetail = false;
  int _pendingCount = 0;

  // Multi-selection & Bulk operations
  final Set<String> _selectedProductCodes = {};
  bool _isBulkActionRunning = false;

  // -------------------------------------------------------------
  // TAB 1: STOCK & INVENTORY STATE
  // -------------------------------------------------------------
  final TextEditingController _stockSearchCtrl = TextEditingController();
  String _selectedWarehouse = 'All';
  List<String> _warehouses = ['All'];
  bool _isStockLedgerSubtab = false;
  bool _isLoadingStock = false;
  String? _stockError;
  List<StockBalanceItem> _balances = [];
  int _balanceTotalCount = 0;
  List<StockLedgerItem> _ledgerEntries = [];
  int _ledgerTotalCount = 0;

  // The Barcode tab is its own widget (BarcodeStudio); the Catalog's "Generate Printable Barcode" tells it which product.
  final ValueNotifier<String?> _studioFocus = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    // Exactly 3 Canonical Tabs: Product Catalog, Stock & Inventory, Barcode Generator
    _tabController = TabController(length: 4, vsync: this, initialIndex: widget.initialTab);
    _catalogSearchCtrl.text = _stockSearchCtrl.text = widget.initialSearch ?? '';
    _tabController.addListener(() {
      if (_tabController.indexIsChanging) setState(() {});
    });

    _loadCatalogDependencies();
    _loadCategories();
    _loadProducts(page: 1);
    _loadStockData();
    _loadPendingProductsCount();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _catalogSearchCtrl.dispose();
    _stockSearchCtrl.dispose();
    _studioFocus.dispose();
    super.dispose();
  }

  // =============================================================
  // CATALOG ACTIONS & CATEGORY HIERARCHY
  // =============================================================
  Future<void> _loadCatalogDependencies() async {
    try {
      final groups = await widget.apiService.getItemGroups();
      if (mounted) {
        setState(() {
          _itemGroups = ['All', ...groups];
        });
      }
    } catch (_) {}
  }

  Future<void> _loadPendingProductsCount() async {
    try {
      final pending = await widget.apiService.getPendingProducts();
      if (mounted) setState(() => _pendingCount = pending.length);
    } catch (_) {}
  }

  void _openPendingProductsDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _PendingProductsDialog(
        apiService: widget.apiService,
        onAllocationComplete: () {
          _loadProducts(page: 1);
          _loadPendingProductsCount();
        },
      ),
    );
  }

  void _openAllocateDialogFromItem(Map<String, dynamic> item, {bool convert = false}) {
    final stockVal = (item['stock_available'] ?? item['total_stock'] as num?)?.toDouble() ?? 0.0;
    final rateVal = (item['valuation_rate'] ?? item['buying_price'] as num?)?.toDouble() ?? 0.0;
    final pending = PendingProduct(
      itemCode: item['item_code']?.toString() ?? '',
      itemName: item['item_name']?.toString() ?? '',
      itemGroup: item['item_group']?.toString() ?? 'All Item Groups',
      brand: item['brand']?.toString() ?? '',
      stockQty: stockVal,
      valuationRate: rateVal,
      description: item['description']?.toString() ?? '',
      creation: '',
    );

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AllocateVariantsDialog(
        apiService: widget.apiService,
        pendingProduct: pending,
        convert: convert,
        onSuccess: () {
          _loadProducts(page: _catalogPage);
          _loadPendingProductsCount();
          if (convert) _loadStockData();
        },
      ),
    );
  }

  Future<void> _loadCategories() async {
    setState(() => _isLoadingCategories = true);
    try {
      final cats = await widget.apiService.getCategoriesDetail();
      if (mounted) {
        setState(() {
          _categories = cats;
          _isLoadingCategories = false;
          // Auto expand group nodes that have children
          for (final c in cats) {
            if (c.isGroup) {
              _expandedCategoryNodes.add(c.name);
            }
          }
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingCategories = false);
    }
  }

  Future<void> _loadProducts({int page = 1}) async {
    setState(() {
      _isLoadingCatalog = true;
      _catalogError = null;
      _catalogPage = page;
    });

    try {
      final res = await widget.apiService.getProducts(
        search: _catalogSearchCtrl.text.trim(),
        itemGroup: _selectedGroup,
        isEnabled: true, // archived products (5 Dec 2026 re-count) stay out of the list
        page: _catalogPage,
        pageLength: _catalogPageSize,
      );
      if (mounted) {
        setState(() {
          _products = res['products'] as List<ItemModel>;
          _catalogTotalCount = res['total_count'] as int;
          _isLoadingCatalog = false;

          // Clear bulk selections that are not on current page
          _selectedProductCodes.removeWhere((c) => !_products.any((p) => p.itemCode == c));

          if (_products.isNotEmpty) {
            final currentCode = _selectedDetail?['item_code']?.toString();
            final detailMatch = _products.where((p) => p.itemCode == currentCode).firstOrNull;
            if (detailMatch == null) {
              _loadProductDetail(_products.first.itemCode);
            }
          } else {
            _selectedDetail = null;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _catalogError = e.toString().replaceAll('Exception: ', '');
          _isLoadingCatalog = false;
        });
      }
    }
  }

  Future<void> _loadProductDetail(String itemCode) async {
    setState(() => _isLoadingDetail = true);
    try {
      final detail = await widget.apiService.getProductDetail(itemCode);
      if (mounted) {
        setState(() {
          _selectedDetail = detail;
          _isLoadingDetail = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingDetail = false);
    }
  }

  void _openAddProductDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _AddProductDialog(
        apiService: widget.apiService,
        itemGroups: _itemGroups.where((g) => g != 'All').toList(),
        initialGroup: _selectedGroup != 'All' ? _selectedGroup : null,
        onSuccess: () {
          _loadProducts(page: 1);
          _loadCategories();
          _loadStockData();
        },
      ),
    );
  }

  void _openTemplateVariantDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _TemplateVariantDialog(
        apiService: widget.apiService,
        itemGroups: _itemGroups.where((g) => g != 'All').toList(),
        initialGroup: _selectedGroup != 'All' ? _selectedGroup : null,
        onSuccess: () {
          _loadProducts(page: 1);
          _loadCategories();
          _loadStockData();
        },
      ),
    );
  }

  /// One editor to fix everything about a product: whole-product fields and every size/colour/quality piece.
  Future<void> _openEditProductDialog(Map<String, dynamic> item) async {
    final saved = await showProductEditor(context, widget.apiService, item['item_code']?.toString() ?? '', itemGroups: _itemGroups.where((g) => g != 'All').toList());
    if (saved == true && mounted) {
      _loadProducts(page: _catalogPage);
      _loadProductDetail(item['item_code']?.toString() ?? '');
      _loadCategories();
      _loadStockData();
    }
  }

  Future<void> _toggleDeactivateProduct(Map<String, dynamic> item) async {
    final code = item['item_code']?.toString() ?? '';
    final isCurrentlyDisabled = item['is_disabled'] == true;
    final actionName = isCurrentlyDisabled ? 'Activate' : 'Deactivate';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('$actionName Product', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          isCurrentlyDisabled
              ? 'Re-activate product "$code"? It will become available again for POS sales and stock movements.'
              : 'Deactivate product "$code"? It will be hidden from POS sales while preserving all historical sales invoices and stock logs.',
          style: const TextStyle(color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: isCurrentlyDisabled ? const Color(0xFF10B981) : const Color(0xFFE11D48),
            ),
            child: Text('CONFIRM $actionName', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      await widget.apiService.updateProduct(
        itemCode: code,
        isDisabled: !isCurrentlyDisabled,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF064E3B),
            content: Text('Product $code ${isCurrentlyDisabled ? 'activated' : 'deactivated'} successfully.'),
          ),
        );
        _loadProducts(page: _catalogPage);
        _loadProductDetail(code);
      }
    } catch (e) {
      if (mounted) {
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  Future<void> _deleteProduct(Map<String, dynamic> item, {bool permanent = false}) async {
    final code = item['item_code']?.toString() ?? '';

    if (permanent) {
      // 1. Master Control Elevation Check
      final authorized = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
      if (!authorized || !mounted) return;

      // 2. Pre-delete Dependency Audit Breakdown (No manual SKU string typing!)
      final proceed = await DependencyAuditDialog.show(
        context,
        apiService: widget.apiService,
        itemCodes: [code],
      );
      if (proceed != true || !mounted) return;
    } else {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1F1F23),
          title: const Text('Delete Product', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          content: Text(
            'Attempt to delete product "$code"?\n\n'
            'If this product has existing sales invoices or ledger transactions, ERPNext will safely deactivate it instead to protect accounting integrity.',
            style: const TextStyle(color: Color(0xFFA1A1AA)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              child: Text(context.loc.confirmDelete, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      );
      if (confirm != true) return;
    }

    try {
      final res = await widget.apiService.deleteProduct(code, permanent: permanent);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: res['permanent'] == true
                ? const Color(0xFF991B1B)
                : (res['deactivated'] == true ? const Color(0xFFB45309) : const Color(0xFF064E3B)),
            content: Text(res['message']?.toString() ?? 'Operation complete.'),
          ),
        );
        _loadProducts(page: 1);
        _loadCategories();
        _loadStockData();
      }
    } catch (e) {
      if (mounted) {
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  // =============================================================
  // CATEGORY MANAGEMENT INSIDE CATALOG
  // =============================================================
  void _openAddCategoryDialog({String? parent}) {
    showDialog(
      context: context,
      builder: (ctx) => _AddCategoryDialog(
        apiService: widget.apiService,
        existingCategories: _categories,
        initialParent: parent ?? 'All Item Groups',
        onSuccess: () {
          _loadCategories();
          _loadCatalogDependencies();
        },
      ),
    );
  }

  void _openRenameCategoryDialog(CategoryModel category) {
    showDialog(
      context: context,
      builder: (ctx) => _RenameCategoryDialog(
        apiService: widget.apiService,
        category: category,
        onSuccess: (newName) {
          if (_selectedGroup == category.name) {
            _selectedGroup = newName;
          }
          _loadCategories();
          _loadCatalogDependencies();
          _loadProducts(page: 1);
        },
      ),
    );
  }

  void _openMoveCategoryDialog(CategoryModel category) {
    showDialog(
      context: context,
      builder: (ctx) => _MoveCategoryDialog(
        apiService: widget.apiService,
        category: category,
        existingCategories: _categories,
        onSuccess: () {
          _loadCategories();
          _loadCatalogDependencies();
        },
      ),
    );
  }

  void _openDeleteCategoryDialog(CategoryModel category) {
    showDialog(
      context: context,
      builder: (ctx) => _DeleteCategoryDialog(
        apiService: widget.apiService,
        category: category,
        existingCategories: _categories,
        onSuccess: () {
          if (_selectedGroup == category.name) {
            _selectedGroup = 'All';
          }
          _loadCategories();
          _loadCatalogDependencies();
          _loadProducts(page: 1);
        },
      ),
    );
  }

  // =============================================================
  // BULK OPERATIONS
  // =============================================================
  Future<void> _handleBulkMove() async {
    if (_selectedProductCodes.isEmpty) return;

    final targetGroup = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('Move ${_selectedProductCodes.length} Item(s) to Category',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: SizedBox(
          width: 360,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.loc.selectDestinationCategory, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _categories.isNotEmpty ? _categories.first.name : 'Saree',
                dropdownColor: const Color(0xFF1F1F23),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(labelText: context.loc.targetCategory, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                items: _categories.map((c) => DropdownMenuItem(value: c.name, child: Text(c.name))).toList(),
                onChanged: (val) {
                  if (val != null) Navigator.pop(ctx, val);
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ],
      ),
    );

    if (targetGroup == null || targetGroup.isEmpty) return;

    setState(() => _isBulkActionRunning = true);
    try {
      final res = await widget.apiService.bulkUpdateProducts(
        itemCodes: _selectedProductCodes.toList(),
        itemGroup: targetGroup,
      );
      if (mounted) {
        setState(() {
          _isBulkActionRunning = false;
          _selectedProductCodes.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? 'Moved items.')),
        );
        _loadProducts(page: _catalogPage);
        _loadCategories();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isBulkActionRunning = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  Future<void> _handleBulkToggleStatus({required bool disable}) async {
    if (_selectedProductCodes.isEmpty) return;
    final action = disable ? 'Deactivate' : 'Activate';

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('Bulk $action (${_selectedProductCodes.length} Items)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Are you sure you want to $action ${_selectedProductCodes.length} selected product(s)?',
          style: const TextStyle(color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: disable ? const Color(0xFFE11D48) : const Color(0xFF10B981)),
            child: Text('CONFIRM $action', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isBulkActionRunning = true);
    try {
      final res = await widget.apiService.bulkUpdateProducts(
        itemCodes: _selectedProductCodes.toList(),
        isDisabled: disable,
      );
      if (mounted) {
        setState(() {
          _isBulkActionRunning = false;
          _selectedProductCodes.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? 'Status updated.')),
        );
        _loadProducts(page: _catalogPage);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isBulkActionRunning = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  Future<void> _handleBulkDelete() async {
    if (_selectedProductCodes.isEmpty) return;

    final mode = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text('Bulk Delete (${_selectedProductCodes.length} Items)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Choose deletion mode for ${_selectedProductCodes.length} selected item(s):\n\n'
          '• Safe Delete / Deactivate: Deletes unlinked items; automatically deactivates items with history to preserve financial integrity.\n\n'
          '• Master Administrator Purge: Elevated operation. Evaluates ledger dependencies, permanently purges free items, and safely deactivates linked items.',
          style: const TextStyle(color: Color(0xFFA1A1AA), height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, null), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'safe'),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
            child: Text(context.loc.safeDelete, style: TextStyle(color: Colors.white)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'master'),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            child: Text(context.loc.masterPurge, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (mode == null || !mounted) return;
    final isPermanent = mode == 'master';

    if (isPermanent) {
      final authorized = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
      if (!authorized || !mounted) return;

      final proceed = await DependencyAuditDialog.show(
        context,
        apiService: widget.apiService,
        itemCodes: _selectedProductCodes.toList(),
      );
      if (proceed != true || !mounted) return;
    }

    setState(() => _isBulkActionRunning = true);
    try {
      final res = await widget.apiService.bulkDeleteProducts(
        itemCodes: _selectedProductCodes.toList(),
        permanent: isPermanent,
      );
      if (mounted) {
        setState(() {
          _isBulkActionRunning = false;
          _selectedProductCodes.clear();
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? 'Items deleted.')),
        );
        _loadProducts(page: 1);
        _loadCategories();
        _loadStockData();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isBulkActionRunning = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  // =============================================================
  // STOCK ACTIONS & ADJUSTMENTS
  // =============================================================
  Future<void> _loadStockData() async {
    setState(() {
      _isLoadingStock = true;
      _stockError = null;
    });

    try {
      final whList = await widget.apiService.getWarehouses();
      final effectiveWh = _selectedWarehouse != 'All' ? _selectedWarehouse : null;

      final balRes = await widget.apiService.getStockBalance(
        search: _stockSearchCtrl.text.trim(),
        warehouse: effectiveWh,
        pageLength: 50,
      );
      final ledRes = await widget.apiService.getStockLedger(
        itemCode: _stockSearchCtrl.text.trim().isNotEmpty ? _stockSearchCtrl.text.trim() : null,
        warehouse: effectiveWh,
        pageLength: 50,
      );

      if (mounted) {
        setState(() {
          _warehouses = ['All', ...whList];
          _balances = balRes['balances'] as List<StockBalanceItem>;
          _balanceTotalCount = balRes['total_count'] as int;

          // Safe cast handling for entries / ledger keys
          final rawLedger = ledRes['entries'] ?? ledRes['ledger'];
          _ledgerEntries = (rawLedger as List<dynamic>?)?.cast<StockLedgerItem>() ?? [];
          _ledgerTotalCount = ledRes['total_count'] as int;
          _isLoadingStock = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _stockError = e.toString().replaceAll('Exception: ', '');
          _isLoadingStock = false;
        });
      }
    }
  }

  void _openStockAdjustmentDialog({StockBalanceItem? preselectedItem}) {
    showDialog(
      context: context,
      builder: (ctx) => _StockAdjustmentDialog(
        apiService: widget.apiService,
        warehouses: _warehouses.where((w) => w != 'All').toList(),
        items: _products,
        preselectedItem: preselectedItem,
        onSuccess: () {
          _loadStockData();
          _loadProducts(page: _catalogPage);
          if (_selectedDetail != null) {
            _loadProductDetail(_selectedDetail!['item_code'].toString());
          }
        },
      ),
    );
  }

  // =============================================================
  // A4 LABEL SHEET (a PDF; the sticker printer is handled by BarcodeStudio)
  // =============================================================
  void _openA4Sheet(List<StickerProduct> products, Map<String, int> copies) {
    final items = [
      for (final p in products)
        ItemModel(
            itemCode: p.itemCode,
            itemName: p.itemName,
            itemGroup: p.itemGroup,
            sellingPrice: p.sellingPrice,
            buyingPrice: p.buyingPrice,
            currency: 'BDT',
            stockAvailable: p.stock,
            uom: 'Nos',
            barcode: p.barcode),
    ];
    showDialog(
      context: context,
      builder: (ctx) => _BatchPrintModal(apiService: widget.apiService, items: items, quantities: copies, initialFormat: 'a4_sheet'),
    );
  }

  // =============================================================
  // MAIN BUILD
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
                _buildCatalogTab(),
                _buildStockTab(),
                BarcodeStudio(api: widget.apiService, onOpenMemo: widget.onOpenMemo, onA4Sheet: _openA4Sheet, focus: _studioFocus),
                // Tillpost Studios on the PC: review edited pictures, see each product's photos (the camera is on phones).
                StudioHome(api: widget.apiService, cameraSupported: false),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      decoration: const BoxDecoration(
        color: Color(0xFF141417),
        border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                const Icon(Icons.checkroom, color: Color(0xFFE11D48), size: 24),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.loc.productCatalog, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                      Text(
                        LocalizationService().isBangla
                            ? 'পোশাকের তালিকা, সাইজ প্রোফাইল, গুদাম মজুত ও বারকোড'
                            : 'ERPNext Item Master, Nested Hierarchy, Stock Control & Label Studio',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Master Control Elevation Status Indicator
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.apiService.isMasterUnlocked) ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2A1B0A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFEAB308)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.shield, color: Color(0xFFEAB308), size: 16),
                      const SizedBox(width: 6),
                      Text(
                        'Master: ${(widget.apiService.masterTokenRemainingSeconds / 60).ceil()}m',
                        style: const TextStyle(color: Color(0xFFEAB308), fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () async {
                          await widget.apiService.revokeMasterControl();
                          if (mounted) setState(() {});
                        },
                        child: const Tooltip(
                          message: 'Lock Master Control Now',
                          child: Icon(Icons.lock_outline, color: Color(0xFFA1A1AA), size: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                InkWell(
                  onTap: () async {
                    final ok = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
                    if (ok && mounted) setState(() {});
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F1F23),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF27272A)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.shield_outlined, color: Color(0xFFA1A1AA), size: 16),
                        SizedBox(width: 6),
                        Text(context.loc.masterLocked,
                          style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (widget.onReturnHome != null)
            Padding(
              padding: const EdgeInsets.only(left: 12),
              child: ElevatedButton.icon(
                onPressed: widget.onReturnHome,
                icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 13)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1F1F23),
                  side: const BorderSide(color: Color(0xFF27272A)),
                ),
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
            icon: const Icon(Icons.inventory_2, size: 16),
            text: isBn
                ? '${context.loc.tabCatalogHierarchy} (${LocalizationService().formatNumber(_catalogTotalCount)})'
                : 'Product Catalog ($_catalogTotalCount)',
          ),
          Tab(
            icon: const Icon(Icons.warehouse, size: 16),
            text: isBn
                ? '${context.loc.tabStockBatches} (${LocalizationService().formatNumber(_balanceTotalCount)})'
                : 'Stock & Inventory ($_balanceTotalCount / $_ledgerTotalCount)',
          ),
          Tab(icon: const Icon(Icons.qr_code, size: 16), text: context.loc.tabBarcodeStudio),
          const Tab(key: ValueKey('products_tab_studios'), icon: Icon(Icons.camera_outlined, size: 16), text: 'Tillpost Studios'),
        ],
      ),
    );
  }

  // =============================================================
  // TAB 0: PRODUCT CATALOG CONTENT (WITH FOLDER TREE & BREADCRUMBS)
  // =============================================================
  Widget _buildCatalogTab() {
    return Column(
      children: [
        _buildCatalogToolbar(),
        if (_selectedProductCodes.isNotEmpty) _buildBulkActionBar(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Collapsible Left Pane: File-Explorer Category Hierarchy
              if (_isCategoryPanelVisible)
                SizedBox(
                  width: 260,
                  child: Container(
                    decoration: const BoxDecoration(
                      color: Color(0xFF141417),
                      border: Border(right: BorderSide(color: Color(0xFF27272A))),
                    ),
                    child: _buildCategoryTreePanel(),
                  ),
                ),

              // 2. Center Pane: Products List & Breadcrumbs
              Expanded(
                flex: 3,
                child: Column(
                  children: [
                    _buildBreadcrumbBar(),
                    Expanded(
                      child: _isLoadingCatalog && _products.isEmpty // a reload keeps the old list on screen
                          ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                          : _catalogError != null
                              ? Center(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 36),
                                      const SizedBox(height: 12),
                                      Text(_catalogError!, style: const TextStyle(color: Color(0xFFF43F5E))),
                                      const SizedBox(height: 12),
                                      ElevatedButton(onPressed: () => _loadProducts(page: _catalogPage), child: Text(context.loc.retry)),
                                    ],
                                  ),
                                )
                              : _products.isEmpty
                                  ? Center(
                                      child: Column(
                                        mainAxisAlignment: MainAxisAlignment.center,
                                        children: [
                                          const Icon(Icons.inventory_2_outlined, color: Color(0xFF71717A), size: 48),
                                          const SizedBox(height: 12),
                                          Text('No products found under "$_selectedGroup".',
                                              style: const TextStyle(color: Color(0xFFA1A1AA))),
                                          const SizedBox(height: 12),
                                          ElevatedButton.icon(
                                            onPressed: _openAddProductDialog,
                                            icon: const Icon(Icons.add, size: 16),
                                            label: Text(context.loc.addFirstProduct),
                                          ),
                                        ],
                                      ),
                                    )
                                  : _buildProductList(),
                    ),
                    _buildPaginationBar(),
                  ],
                ),
              ),

              const VerticalDivider(width: 1, color: Color(0xFF27272A)),

              // 3. Right Pane: Product Detail Specifications
              Expanded(
                flex: 2,
                child: _buildProductDetailPanel(),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCatalogToolbar() {
    return Container(
      color: const Color(0xFF161616),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Toggle Category Panel
                      IconButton(
                        tooltip: _isCategoryPanelVisible ? 'Hide Categories' : 'Show Categories',
                        icon: Icon(_isCategoryPanelVisible ? Icons.menu_open : Icons.menu, color: const Color(0xFFA1A1AA), size: 20),
                        onPressed: () => setState(() => _isCategoryPanelVisible = !_isCategoryPanelVisible),
                      ),
                      const SizedBox(width: 8),
                      // Search Box with Clear Button
                      SizedBox(
                        width: 240,
                        height: 38,
                        child: TextField(
                          controller: _catalogSearchCtrl,
                          style: const TextStyle(fontSize: 13, color: Colors.white),
                          decoration: InputDecoration(
                            hintText: context.loc.searchSkuNameBarcode,
                            hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                            prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
                            suffixIcon: _catalogSearchCtrl.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear, size: 16, color: Colors.grey),
                                    onPressed: () {
                                      _catalogSearchCtrl.clear();
                                      _loadProducts(page: 1);
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: const Color(0xFF1F1F23),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                          ),
                          onSubmitted: (_) => _loadProducts(page: 1),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Master "Select All on Page"
                      if (_products.isNotEmpty) ...[
                        Checkbox(
                          value: _selectedProductCodes.length == _products.length && _products.isNotEmpty,
                          activeColor: const Color(0xFFE11D48),
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedProductCodes.addAll(_products.map((p) => p.itemCode));
                              } else {
                                _selectedProductCodes.clear();
                              }
                            });
                          },
                        ),
                        Text(context.loc.selectAll, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                      ],
                    ],
                  ),
                  const SizedBox(width: 12),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _openPendingProductsDialog,
                        icon: const Icon(Icons.pending_actions_outlined, size: 15, color: Color(0xFFF59E0B)),
                        label: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(context.loc.pendingIntake, style: TextStyle(color: Color(0xFFF59E0B), fontSize: 13, fontWeight: FontWeight.w600)),
                            if (_pendingCount > 0) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text('$_pendingCount', style: const TextStyle(color: Colors.black, fontSize: 11, fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ],
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFFF59E0B)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const ValueKey('btn_sticker_names'),
                        onPressed: () async {
                          final n = await showDialog<int>(context: context, builder: (_) => StickerNamesDialog(api: widget.apiService));
                          if (n != null && mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Saved $n sticker names.')));
                          }
                        },
                        icon: const Icon(Icons.label_outline, size: 15, color: Colors.white),
                        label: const Text('Sticker names', style: TextStyle(color: Colors.white, fontSize: 13)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF3F3F46)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        onPressed: _openTemplateVariantDialog,
                        icon: const Icon(Icons.account_tree_outlined, size: 15, color: Colors.white),
                        label: Text(context.loc.templateFamily, style: TextStyle(color: Colors.white, fontSize: 13)),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: Color(0xFF3F3F46)),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: _openAddProductDialog,
                        icon: const Icon(Icons.add, size: 16, color: Colors.white),
                        label: Text(context.loc.addProduct, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFE11D48),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildBulkActionBar() {
    return Container(
      color: const Color(0xFF241416),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFE11D48),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text('${_selectedProductCodes.length} selected',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
          ),
          const SizedBox(width: 16),
          ElevatedButton.icon(
            onPressed: _isBulkActionRunning ? null : _handleBulkMove,
            icon: const Icon(Icons.drive_file_move_outline, size: 15, color: Colors.white),
            label: Text(context.loc.bulkMove, style: TextStyle(color: Colors.white, fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _isBulkActionRunning ? null : () => _handleBulkToggleStatus(disable: true),
            icon: const Icon(Icons.block, size: 15, color: Colors.white),
            label: Text(context.loc.bulkDeactivate, style: TextStyle(color: Colors.white, fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _isBulkActionRunning ? null : () => _handleBulkToggleStatus(disable: false),
            icon: const Icon(Icons.check_circle_outline, size: 15, color: Colors.white),
            label: Text(context.loc.bulkActivate, style: TextStyle(color: Colors.white, fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _isBulkActionRunning ? null : _handleBulkDelete,
            icon: const Icon(Icons.delete_outline, size: 15, color: Colors.white),
            label: Text(context.loc.bulkDelete, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFB91C1C)),
          ),
          const Spacer(),
          TextButton(
            onPressed: () => setState(() => _selectedProductCodes.clear()),
            child: Text(context.loc.clearSelection, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbBar() {
    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.folder_open, size: 14, color: Color(0xFFE11D48)),
          const SizedBox(width: 8),
          InkWell(
            onTap: () {
              setState(() => _selectedGroup = 'All');
              _loadProducts(page: 1);
            },
            child: Text(context.loc.allCategories,
              style: TextStyle(
                fontSize: 12,
                fontWeight: _selectedGroup == 'All' ? FontWeight.bold : FontWeight.normal,
                color: _selectedGroup == 'All' ? const Color(0xFFE11D48) : const Color(0xFFA1A1AA),
              ),
            ),
          ),
          if (_selectedGroup != 'All') ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 6),
              child: Text('/', style: TextStyle(color: Color(0xFF71717A), fontSize: 12)),
            ),
            Text(
              _selectedGroup,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ],
          const Spacer(),
          Text('$_catalogTotalCount item(s) found', style: const TextStyle(fontSize: 11, color: Color(0xFF71717A))),
        ],
      ),
    );
  }

  Widget _buildCategoryTreePanel() {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: const BoxDecoration(
            color: Color(0xFF1F1F23),
            border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(context.loc.categoriesUpper, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2, color: Colors.white)),
              IconButton(
                icon: const Icon(Icons.add, size: 18, color: Color(0xFFE11D48)),
                tooltip: context.loc.addRootCategory,
                onPressed: () => _openAddCategoryDialog(),
              ),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingCategories
              ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48), strokeWidth: 2))
              : ListView(
                  key: const Key('category_tree_view'),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  children: [
                    // Root 'All Categories' Node
                    _buildCategoryTreeNode(
                      name: 'All',
                      label: 'All Categories',
                      isRoot: true,
                      productCount: _catalogTotalCount,
                      depth: 0,
                    ),
                    ..._buildCategoryTreeItems(parent: 'All Item Groups', depth: 0),
                  ],
                ),
        ),
      ],
    );
  }

  List<Widget> _buildCategoryTreeItems({required String parent, required int depth}) {
    final children = _categories.where((c) => c.parent == parent).toList();
    final List<Widget> widgets = [];

    for (final cat in children) {
      final isExpanded = _expandedCategoryNodes.contains(cat.name);
      final hasChildren = _categories.any((c) => c.parent == cat.name);

      widgets.add(_buildCategoryTreeNode(
        name: cat.name,
        label: cat.label,
        category: cat,
        depth: depth,
        hasChildren: hasChildren,
        isExpanded: isExpanded,
        productCount: cat.productCount,
      ));

      if (isExpanded && hasChildren) {
        widgets.addAll(_buildCategoryTreeItems(parent: cat.name, depth: depth + 1));
      }
    }

    return widgets;
  }

  Widget _buildCategoryTreeNode({
    required String name,
    required String label,
    CategoryModel? category,
    required int depth,
    bool isRoot = false,
    bool hasChildren = false,
    bool isExpanded = false,
    int productCount = 0,
  }) {
    final isSelected = _selectedGroup == name;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: isSelected ? const Color(0xFF1F1F23) : Colors.transparent,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: isSelected ? const Color(0x73E11D48) : Colors.transparent,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: () {
          setState(() => _selectedGroup = name);
          _loadProducts(page: 1);
        },
        child: Padding(
          padding: EdgeInsets.only(left: 6.0 + (depth * 14.0), right: 6, top: 4, bottom: 4),
          child: Row(
            children: [
              if (hasChildren)
                InkWell(
                  onTap: () {
                    setState(() {
                      if (isExpanded) {
                        _expandedCategoryNodes.remove(name);
                      } else {
                        _expandedCategoryNodes.add(name);
                      }
                    });
                  },
                  child: Icon(
                    isExpanded ? Icons.keyboard_arrow_down : Icons.keyboard_arrow_right,
                    size: 16,
                    color: const Color(0xFFA1A1AA),
                  ),
                )
              else
                const SizedBox(width: 16),
              const SizedBox(width: 4),
              Icon(
                isRoot
                    ? Icons.grid_view
                    : (category?.isGroup == true ? Icons.folder : Icons.label_outline),
                size: 15,
                color: isSelected
                    ? const Color(0xFFE11D48)
                    : (category?.isGroup == true ? const Color(0xFFF59E0B) : const Color(0xFFA1A1AA)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (productCount > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('$productCount', style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                ),
              if (!isRoot && category != null) ...[
                const SizedBox(width: 2),
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 14, color: Color(0xFF71717A)),
                  padding: EdgeInsets.zero,
                  color: const Color(0xFF1F1F23),
                  onSelected: (val) {
                    if (val == 'add_child') _openAddCategoryDialog(parent: category.name);
                    if (val == 'rename') _openRenameCategoryDialog(category);
                    if (val == 'move') _openMoveCategoryDialog(category);
                    if (val == 'delete') _openDeleteCategoryDialog(category);
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem(value: 'add_child', child: Text(context.loc.addSubcategory, style: TextStyle(color: Colors.white, fontSize: 12))),
                    PopupMenuItem(value: 'rename', child: Text(context.loc.renameCategory, style: TextStyle(color: Colors.white, fontSize: 12))),
                    PopupMenuItem(value: 'move', child: Text(context.loc.moveCategory, style: TextStyle(color: Colors.white, fontSize: 12))),
                    PopupMenuItem(value: 'delete', child: Text(context.loc.safeDeleteEllipsis, style: TextStyle(color: Color(0xFFF43F5E), fontSize: 12))),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // shortcut: 60 pieces a page so a product's sizes/colours sit together; a product can still split across two
  // pages (rare: its pieces are saved together). Group on the server if the catalogue grows much bigger.
  static const _catalogPageSize = 60;

  /// Who gave this product to us and on which memo: "Gausia Market · ACC-PINV-…" ("· 2 memos" when its pieces came on several).
  static String _sourceLine(List<ItemModel> pieces) {
    final memos = {for (final p in pieces) if (p.memoNo.isNotEmpty) p.memoNo};
    if (memos.isEmpty) return 'No supplier memo';
    final first = pieces.firstWhere((p) => p.memoNo.isNotEmpty);
    final who = first.supplierName.isEmpty ? 'Supplier' : first.supplierName;
    return memos.length == 1 ? '$who · ${first.memoNo}' : '$who · ${memos.length} memos';
  }

  /// A product = its sizes/colours: true variants share a template; phone-made pieces share name + category.
  static String _familyKey(ItemModel p) => p.variantOf.isNotEmpty ? p.variantOf : '${p.itemGroup}|${p.itemName.trim().toLowerCase()}';

  /// "Size: Large · Colour: Pink · Quality: Standard" → "Large · Pink" (Standard type left out).
  static String _pieceLabel(ItemModel p) {
    final parts = [
      for (final part in p.variant.split(' · '))
        if (part.contains(': ')) part.substring(part.indexOf(': ') + 2),
    ].where((v) => v.isNotEmpty && v != 'Standard').toList();
    return parts.isEmpty ? (p.variant.isEmpty ? 'One size' : p.variant) : parts.join(' · ');
  }

  void _selectPiece(ItemModel item) {
    _loadProductDetail(item.itemCode);
  }

  Widget _buildProductList() {
    final families = <String, List<ItemModel>>{};
    for (final p in _products) {
      families.putIfAbsent(_familyKey(p), () => []).add(p);
    }
    final groups = families.values.toList();
    const muted = TextStyle(fontSize: 11, color: Color(0xFFA1A1AA));
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: groups.length,
      separatorBuilder: (_, _) => const SizedBox(height: 6),
      itemBuilder: (context, index) {
        final pieces = groups[index];
        final first = pieces.first;
        final codes = [for (final p in pieces) p.itemCode];
        final selectedCode = _selectedDetail?['item_code'];
        final isSelected = codes.contains(selectedCode);
        final checked = codes.every(_selectedProductCodes.contains);
        final stock = pieces.fold<double>(0, (a, p) => a + p.stockAvailable);
        final prices = pieces.map((p) => p.sellingPrice).toSet();
        final minP = prices.reduce((a, b) => a < b ? a : b), maxP = prices.reduce((a, b) => a > b ? a : b);
        final name = first.variantOf.isNotEmpty ? first.itemName.split(' - ').first : first.itemName;
        final showPieces = pieces.length > 1 || first.variant.isNotEmpty;

        return InkWell(
          key: ValueKey('family_${_familyKey(first)}'),
          onTap: () => _selectPiece(first),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFF1F1F23) : const Color(0xFF141417),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: isSelected ? const Color(0x73E11D48) : const Color(0xFF27272A)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Checkbox(
                  value: checked,
                  activeColor: const Color(0xFFE11D48),
                  onChanged: (val) => setState(() {
                    if (val == true) {
                      _selectedProductCodes.addAll(codes);
                    } else {
                      _selectedProductCodes.removeAll(codes);
                    }
                  }),
                ),
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: const Icon(Icons.checkroom, color: Color(0xFFE11D48), size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 3),
                    Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, runSpacing: 2, children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(color: const Color(0xFF1F1F23), borderRadius: BorderRadius.circular(4)),
                        child: Text(first.itemGroup, style: const TextStyle(fontSize: 10, color: Color(0xFF71717A))),
                      ),
                      if (pieces.length > 1) Text('${pieces.length} sizes/colours', style: muted),
                      if (pieces.length == 1) Text('SKU: ${first.itemCode}', style: muted),
                      if (first.brand.isNotEmpty) Text(first.brand, style: const TextStyle(fontSize: 10, color: Color(0xFF60A5FA))),
                      if (first.buyingPrice > 0) Text('Bought ${taka(first.buyingPrice)}', style: muted),
                    ]),
                    Text(_sourceLine(pieces), key: ValueKey('source_${first.itemCode}'), style: TextStyle(fontSize: 10, color: first.memoNo.isEmpty ? const Color(0xFFFBBF24) : const Color(0xFFA1A1AA))),
                  ]),
                ),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(minP == maxP ? taka(minP) : '${taka(minP)} – ${taka(maxP)}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFE11D48), fontFeatures: [FontFeature.tabularFigures()])),
                  const SizedBox(height: 3),
                  Text('${stock.toStringAsFixed(0)} in stock',
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: stock > 0 ? const Color(0xFFD1FAE5) : const Color(0xFFFCA5A5))),
                ]),
              ]),
              if (showPieces)
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 6),
                  child: Wrap(spacing: 6, runSpacing: 6, children: [
                    for (final p in pieces)
                      InkWell(
                        key: ValueKey('piece_${p.itemCode}'),
                        onTap: () => _selectPiece(p),
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: p.itemCode == selectedCode ? const Color(0x33E11D48) : const Color(0xFF1F1F23),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: p.itemCode == selectedCode ? const Color(0xFFE11D48) : const Color(0xFF27272A)),
                          ),
                          child: Text.rich(TextSpan(children: [
                            TextSpan(text: _pieceLabel(p), style: TextStyle(fontSize: 11, color: p.stockAvailable > 0 ? Colors.white : const Color(0xFF71717A))),
                            TextSpan(
                                text: '  ${p.stockAvailable.toStringAsFixed(0)}',
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    fontFeatures: const [FontFeature.tabularFigures()],
                                    color: p.stockAvailable > 0 ? const Color(0xFF10B981) : const Color(0xFFF43F5E))),
                            if (prices.length > 1) TextSpan(text: '  ${taka(p.sellingPrice)}', style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
                          ])),
                        ),
                      ),
                  ]),
                ),
            ]),
          ),
        );
      },
    );
  }

  Widget _buildPaginationBar() {
    final totalPages = (_catalogTotalCount / _catalogPageSize).ceil().clamp(1, 9999);

    return Container(
      color: const Color(0xFF161616),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('Page $_catalogPage of $totalPages ($_catalogTotalCount total)',
              style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left, size: 18),
                color: _catalogPage > 1 ? Colors.white : Colors.grey,
                onPressed: _catalogPage > 1 ? () => _loadProducts(page: _catalogPage - 1) : null,
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right, size: 18),
                color: _catalogPage < totalPages ? Colors.white : Colors.grey,
                onPressed: _catalogPage < totalPages ? () => _loadProducts(page: _catalogPage + 1) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProductDetailPanel() {
    if (_isLoadingDetail) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_selectedDetail == null) {
      return Center(child: Text(context.loc.selectItemToViewSpecs, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    final d = _selectedDetail!;
    final stockByWh = (d['warehouses_stock'] ?? d['stock_by_warehouse']) as List<dynamic>? ?? [];
    final stockUom = d['uom']?.toString() ?? d['stock_uom']?.toString() ?? 'Nos';
    final totalStock = (d['stock_available'] ?? d['total_stock'] as num?)?.toDouble() ?? 0.0;
    final isDisabled = d['is_disabled'] == true;

    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.all(18),
      child: ListView(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: const Icon(Icons.checkroom, color: Color(0xFFE11D48), size: 28),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            d['item_name']?.toString() ?? '',
                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isDisabled ? const Color(0xFF7F1D1D) : const Color(0xFF064E3B),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            isDisabled ? 'Inactive' : 'Active',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isDisabled ? const Color(0xFFFECACA) : const Color(0xFFD1FAE5),
                            ),
                          ),
                        ),
                        if (d['item_code']?.toString().startsWith('PND-') == true) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B).withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: const Color(0xFFF59E0B)),
                            ),
                            child: Text(context.loc.pendingDetails,
                              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFF59E0B)),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text('SKU: ${d['item_code']}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                    Text('Category: ${d['item_group']}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
            ],
          ),
          if (d['item_code']?.toString().startsWith('PND-') == true) ...[
            Container(
              margin: const EdgeInsets.only(top: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.6)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.pending_actions, color: Color(0xFFF59E0B), size: 16),
                      SizedBox(width: 8),
                      Text(context.loc.stockAwaitingDetails,
                          style: TextStyle(color: Color(0xFFF59E0B), fontWeight: FontWeight.bold, fontSize: 13)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Purchased ${totalStock.toStringAsFixed(0)} units at wholesale. Allocate size, colour, and quality variants to generate sellable POS inventory.',
                    style: const TextStyle(color: Colors.white70, fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () => _openAllocateDialogFromItem(d),
                    icon: const Icon(Icons.tune, size: 14, color: Colors.black),
                    label: Text(context.loc.completeDetailsAllocate,
                        style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          const Divider(color: Color(0xFF27272A)),
          const SizedBox(height: 8),
          // Size, colour, type and buying price come from the list row (the detail call doesn't carry them).
          for (final (k, v) in _pieceFacts(d['item_code']?.toString())) _buildSpecRow(k, v),
          _buildSpecRow('Supplier', _pieceOf(d['item_code']?.toString())?.supplierName.isNotEmpty == true ? _pieceOf(d['item_code']?.toString())!.supplierName : 'not known'),
          _buildSpecRow('Purchase memo', _pieceOf(d['item_code']?.toString())?.memoNo.isNotEmpty == true ? _pieceOf(d['item_code']?.toString())!.memoNo : 'none (listed without a memo)'),
          _buildSpecRow('Selling price', taka((d['selling_price'] as num?) ?? 0), highlight: true),
          if (_pieceOf(d['item_code']?.toString()) case final piece? when piece.buyingPrice > 0) ...[
            _buildSpecRow('Bought for', taka(piece.buyingPrice)),
            _buildSpecRow('Profit per piece', taka(((d['selling_price'] as num?) ?? 0) - piece.buyingPrice)),
          ],
          if (_pieceOf(d['item_code']?.toString()) case final piece? when piece.vatRate > 0)
            _buildSpecRow('VAT', '${piece.vatRate.toStringAsFixed(piece.vatRate % 1 == 0 ? 0 : 1)}% on top'),
          _buildSpecRow('Total Stock on Hand', '${totalStock.toStringAsFixed(1)} $stockUom'),
          _buildSpecRow('Primary Barcode', d['barcode']?.toString() ?? 'None'),
          _buildSpecRow('Catalog Status', isDisabled ? 'Disabled (Hidden from POS)' : 'Active (Available)',
              highlight: isDisabled),
          const SizedBox(height: 14),
          Text(context.loc.stockDistributionByWarehouse, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
          const SizedBox(height: 8),
          if (stockByWh.isEmpty)
            Text(context.loc.noWarehouseStockLedger, style: TextStyle(fontSize: 11, color: Color(0xFF71717A)))
          else
            ...stockByWh.map((wh) => Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1F1F23),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xFF27272A)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        child: Text(
                          wh['warehouse']?.toString() ?? '',
                          style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text('${(wh['actual_qty'] as num?)?.toStringAsFixed(1) ?? '0'} $stockUom',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white)),
                    ],
                  ),
                )),
          const SizedBox(height: 14),
          if (d['has_variants'] != true && d['has_variants'] != 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: QuickStock(
                key: ValueKey('qs_${d['item_code']}'),
                api: widget.apiService,
                itemCode: d['item_code']?.toString() ?? '',
                itemName: d['item_name']?.toString() ?? '',
                stock: (d['stock_available'] ?? d['total_stock'] as num?)?.toDouble() ?? 0,
                buyingPrice: (d['buying_price'] as num?)?.toDouble() ?? 0,
                onChanged: (_) {
                  _loadProducts(page: _catalogPage);
                  _loadStockData();
                },
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              key: const ValueKey('btn_product_website'),
              onPressed: () => openProductWeb(context, widget.apiService, d['item_code']?.toString() ?? '', d['item_name']?.toString() ?? ''),
              icon: const Icon(Icons.public, size: 14),
              label: const Text('Website: photos & description', style: TextStyle(fontSize: 11)),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('convert_product'),
                  onPressed: totalStock > 0 ? () => _openAllocateDialogFromItem(d, convert: true) : null,
                  icon: const Icon(Icons.call_split, size: 14),
                  label: const Text('Convert…', style: TextStyle(fontSize: 11)),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _openEditProductDialog(d),
                  icon: const Icon(Icons.edit, size: 14, color: Colors.white),
                  label: Text(context.loc.editProduct, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1F1F23), side: const BorderSide(color: Color(0xFF27272A))),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _toggleDeactivateProduct(d),
                  icon: Icon(isDisabled ? Icons.check_circle_outline : Icons.block, size: 14, color: isDisabled ? Colors.green : Colors.amber),
                  label: Text(isDisabled ? 'Activate' : 'Deactivate',
                      style: TextStyle(color: isDisabled ? Colors.green : Colors.amber, fontSize: 11)),
                  style: OutlinedButton.styleFrom(side: BorderSide(color: isDisabled ? Colors.green : Colors.amber)),
                ),
              ),
              const SizedBox(width: 6),
              PopupMenuButton<String>(
                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                color: const Color(0xFF1F1F23),
                onSelected: (val) {
                  if (val == 'normal') _deleteProduct(d, permanent: false);
                  if (val == 'master') _deleteProduct(d, permanent: true);
                },
                itemBuilder: (ctx) => [
                  PopupMenuItem(value: 'normal', child: Text(context.loc.normalDelete, style: TextStyle(color: Colors.white, fontSize: 12))),
                  PopupMenuItem(value: 'master', child: Text(context.loc.masterPermanentPurge, style: TextStyle(color: Color(0xFFF43F5E), fontWeight: FontWeight.bold, fontSize: 12))),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          ElevatedButton.icon(
            onPressed: () {
              _studioFocus.value = _selectedDetail?['item_code']?.toString();
              _tabController.animateTo(2); // the sticker studio, with this product shown and ticked
            },
            icon: const Icon(Icons.qr_code, size: 15, color: Colors.white),
            label: Text(context.loc.generatePrintableBarcode, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          ),
        ],
      ),
    );
  }

  ItemModel? _pieceOf(String? code) => _products.where((p) => p.itemCode == code).firstOrNull;

  /// [('Size', 'Large'), ('Colour', 'Pink')…] from "Size: Large · Colour: Pink · Quality: Standard".
  List<(String, String)> _pieceFacts(String? code) {
    final v = _pieceOf(code)?.variant ?? '';
    return [
      for (final part in v.split(' · '))
        if (part.contains(': '))
          (switch (part.substring(0, part.indexOf(': '))) { 'Quality' => 'Type', final k => k }, part.substring(part.indexOf(': ') + 2)),
    ];
  }

  Widget _buildSpecRow(String label, String value, {bool highlight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            flex: 2,
            child: Text(
              value,
              textAlign: TextAlign.right, // a long value (a memo number, "none (listed without a memo)") wraps
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: highlight ? const Color(0xFFE11D48) : Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =============================================================
  // TAB 1: STOCK & INVENTORY CONTENT
  // =============================================================
  Widget _buildStockTab() {
    return Column(
      children: [
        Container(
          color: const Color(0xFF161616),
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          child: Row(
            children: [
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(context.loc.balances)),
                  ButtonSegment(value: true, label: Text(context.loc.ledgerHistory)),
                ],
                selected: {_isStockLedgerSubtab},
                onSelectionChanged: (set) => setState(() => _isStockLedgerSubtab = set.first),
                style: SegmentedButton.styleFrom(
                  selectedBackgroundColor: const Color(0xFFE11D48),
                  foregroundColor: const Color(0xFFA1A1AA),
                  selectedForegroundColor: Colors.white,
                ),
              ),
              const SizedBox(width: 16),
              SizedBox(
                width: 200,
                height: 36,
                child: TextField(
                  controller: _stockSearchCtrl,
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: context.loc.searchItemOrCode,
                    hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                    prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
                    filled: true,
                    fillColor: const Color(0xFF1F1F23),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                  ),
                  onSubmitted: (_) => _loadStockData(),
                ),
              ),
              const SizedBox(width: 12),
              Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _selectedWarehouse,
                    dropdownColor: const Color(0xFF1F1F23),
                    style: const TextStyle(fontSize: 12, color: Colors.white),
                    items: _warehouses.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setState(() => _selectedWarehouse = val);
                        _loadStockData();
                      }
                    },
                  ),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: () => _openStockAdjustmentDialog(),
                icon: const Icon(Icons.add_shopping_cart, size: 16, color: Colors.white),
                label: Text(context.loc.adjustReplenishStock, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              ),
              const SizedBox(width: 8),
              IconButton(icon: const Icon(Icons.refresh, color: Colors.grey), onPressed: _loadStockData),
            ],
          ),
        ),
        Expanded(
          child: _isLoadingStock
              ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
              : _stockError != null
                  ? Center(child: Text(_stockError!, style: const TextStyle(color: Colors.red)))
                  : _isStockLedgerSubtab
                      ? _buildStockLedgerTable()
                      : _buildStockBalanceTable(),
        ),
      ],
    );
  }

  Widget _buildStockBalanceTable() {
    if (_balances.isEmpty) {
      return Center(child: Text(context.loc.noStockBalancesFound, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Table(
        border: TableBorder.all(color: const Color(0xFF27272A)),
        columnWidths: const {
          0: FlexColumnWidth(2),
          1: FlexColumnWidth(3),
          2: FlexColumnWidth(2),
          3: FlexColumnWidth(1.5),
          4: FlexColumnWidth(1.5),
          5: FlexColumnWidth(2),
          6: FlexColumnWidth(1.2),
        },
        children: [
          TableRow(
            decoration: const BoxDecoration(color: Color(0xFF1F1F23)),
            children: [
              _buildTableHeaderCell('Item Code'),
              _buildTableHeaderCell('Item Name'),
              _buildTableHeaderCell('Warehouse'),
              _buildTableHeaderCell('Balance'),
              _buildTableHeaderCell('Valuation'),
              _buildTableHeaderCell('Stock Value'),
              _buildTableHeaderCell('Action'),
            ],
          ),
          ..._balances.map((b) => TableRow(
                decoration: const BoxDecoration(color: Color(0xFF141417)),
                children: [
                  _buildTableCell(b.itemCode, isBold: true),
                  _buildTableCell(b.itemName),
                  _buildTableCell(b.warehouse),
                  _buildTableCell('${b.actualQty.toStringAsFixed(1)} ${b.uom}',
                      color: b.actualQty > 0 ? const Color(0xFF10B981) : Colors.red),
                  _buildTableCell('৳ ${b.valuationRate.toStringAsFixed(2)}'),
                  _buildTableCell('৳ ${b.stockValue.toStringAsFixed(2)}', color: Colors.white, isBold: true),
                  Center(
                    child: IconButton(
                      icon: const Icon(Icons.tune, size: 16, color: Color(0xFFE11D48)),
                      tooltip: 'Adjust ${b.itemCode}',
                      onPressed: () => _openStockAdjustmentDialog(preselectedItem: b),
                    ),
                  ),
                ],
              )),
        ],
      ),
    );
  }

  Widget _buildStockLedgerTable() {
    if (_ledgerEntries.isEmpty) {
      return Center(child: Text(context.loc.noLedgerEntries, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Table(
        border: TableBorder.all(color: const Color(0xFF27272A)),
        columnWidths: const {
          0: FlexColumnWidth(2),
          1: FlexColumnWidth(2),
          2: FlexColumnWidth(2),
          3: FlexColumnWidth(2),
          4: FlexColumnWidth(1.5),
          5: FlexColumnWidth(1.5),
        },
        children: [
          TableRow(
            decoration: const BoxDecoration(color: Color(0xFF1F1F23)),
            children: [
              _buildTableHeaderCell('Date & Time'),
              _buildTableHeaderCell('Item Code'),
              _buildTableHeaderCell('Voucher No'),
              _buildTableHeaderCell('Warehouse'),
              _buildTableHeaderCell('Qty Change'),
              _buildTableHeaderCell('Balance After'),
            ],
          ),
          ..._ledgerEntries.map((l) => TableRow(
                decoration: const BoxDecoration(color: Color(0xFF141417)),
                children: [
                  _buildTableCell('${l.postingDate} ${l.postingTime}'),
                  _buildTableCell(l.itemCode, isBold: true),
                  _buildTableCell('${l.voucherType}\n${l.voucherNo}'),
                  _buildTableCell(l.warehouse),
                  _buildTableCell('${l.actualQty > 0 ? '+' : ''}${l.actualQty.toStringAsFixed(1)}',
                      color: l.actualQty > 0 ? const Color(0xFF10B981) : const Color(0xFFF43F5E), isBold: true),
                  _buildTableCell(l.qtyAfterTransaction.toStringAsFixed(1)),
                ],
              )),
        ],
      ),
    );
  }

  Widget _buildTableHeaderCell(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white)),
    );
  }

  Widget _buildTableCell(String text, {Color? color, bool isBold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      child: Text(text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: color ?? const Color(0xFFA1A1AA),
          )),
    );
  }

  // =============================================================
  // TAB 2: BARCODE GENERATOR CONTENT (BATCH + 50x30mm THERMAL)
  // =============================================================

}

// =========================================================================
// BARCODE STRIPE CUSTOM PAINTER
// =========================================================================
class BarcodeStripeWidget extends StatelessWidget {
  final String barcode;
  final double height;
  final double width;

  const BarcodeStripeWidget({
    super.key,
    required this.barcode,
    this.height = 38,
    this.width = 200,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: width,
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: CustomPaint(
        painter: _BarcodeStripePainter(barcode),
      ),
    );
  }
}

class _BarcodeStripePainter extends CustomPainter {
  final String text;
  _BarcodeStripePainter(this.text);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill;

    final bytes = text.codeUnits;
    final totalUnits = 8 + (bytes.length * 6);
    final unitWidth = size.width / totalUnits;

    double currentX = 0;
    // Start sentinel bars
    canvas.drawRect(Rect.fromLTWH(currentX, 0, unitWidth, size.height), paint);
    currentX += unitWidth * 2;
    canvas.drawRect(Rect.fromLTWH(currentX, 0, unitWidth, size.height), paint);
    currentX += unitWidth * 2;

    for (int b in bytes) {
      for (int bit = 0; bit < 5; bit++) {
        final draw = ((b >> bit) & 1) == 1;
        if (draw) {
          canvas.drawRect(Rect.fromLTWH(currentX, 0, unitWidth, size.height), paint);
        }
        currentX += unitWidth;
      }
      currentX += unitWidth;
    }

    // Stop sentinel bars
    canvas.drawRect(Rect.fromLTWH(currentX, 0, unitWidth, size.height), paint);
    currentX += unitWidth * 2;
    canvas.drawRect(Rect.fromLTWH(currentX, 0, unitWidth, size.height), paint);
  }

  @override
  bool shouldRepaint(covariant _BarcodeStripePainter oldDelegate) => oldDelegate.text != text;
}

// =========================================================================
// CONFIGURE CATEGORY SIZE PROFILE DIALOG
// =========================================================================
class _ConfigureSizeProfileDialog extends StatefulWidget {
  final PosApiService apiService;
  final String category;
  final Map<String, List<String>> sizeProfiles;
  final String? currentProfile;
  final void Function(String profileName, List<String> sizes) onProfileAssigned;

  const _ConfigureSizeProfileDialog({
    required this.apiService,
    required this.category,
    required this.sizeProfiles,
    this.currentProfile,
    required this.onProfileAssigned,
  });

  @override
  State<_ConfigureSizeProfileDialog> createState() => _ConfigureSizeProfileDialogState();
}

class _ConfigureSizeProfileDialogState extends State<_ConfigureSizeProfileDialog> {
  late String _selectedProfile;
  bool _isCreatingNew = false;
  final _newProfileNameCtrl = TextEditingController();
  final _newSizesCtrl = TextEditingController();
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.currentProfile != null && widget.sizeProfiles.containsKey(widget.currentProfile)) {
      _selectedProfile = widget.currentProfile!;
    } else if (widget.sizeProfiles.isNotEmpty) {
      _selectedProfile = widget.sizeProfiles.keys.first;
    } else {
      _selectedProfile = '';
      _isCreatingNew = true;
    }
  }

  @override
  void dispose() {
    _newProfileNameCtrl.dispose();
    _newSizesCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    setState(() {
      _isSaving = true;
      _error = null;
    });

    try {
      if (_isCreatingNew) {
        final profileName = _newProfileNameCtrl.text.trim();
        if (profileName.isEmpty) throw 'Please enter a profile name.';
        final rawSizes = _newSizesCtrl.text
            .split(RegExp(r'[,;\n]'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toList();
        if (rawSizes.isEmpty) throw 'Please enter at least one size value.';

        await widget.apiService.saveSizeProfile(profileName: profileName, sizes: rawSizes);
        await widget.apiService.assignCategorySizeProfile(category: widget.category, profileName: profileName);

        if (mounted) {
          widget.onProfileAssigned(profileName, rawSizes);
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Profile '$profileName' created and assigned to ${widget.category}!"),
              backgroundColor: const Color(0xFF10B981),
            ),
          );
        }
      } else {
        if (_selectedProfile.isEmpty) throw 'Please select a profile.';
        await widget.apiService.assignCategorySizeProfile(category: widget.category, profileName: _selectedProfile);
        final assignedSizes = widget.sizeProfiles[_selectedProfile] ?? [];
        if (mounted) {
          widget.onProfileAssigned(_selectedProfile, assignedSizes);
          Navigator.pop(context);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Size profile '$_selectedProfile' assigned to ${widget.category}!"),
              backgroundColor: const Color(0xFF10B981),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _error = e.toString().replaceAll('PosApiException: ', '').replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final existingSizes = widget.sizeProfiles[_selectedProfile] ?? [];

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Row(
        children: [
          const Icon(Icons.tune, color: Color(0xFFE11D48), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Size Profile for ${widget.category}',
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_error != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF451A1A),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0xFFF43F5E)),
                  ),
                  child: Text(_error!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12)),
                ),
              const Text(
                'Select which size profile should apply when adding products or creating variants in this category.',
                style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: ChoiceChip(
                      label: Center(child: Text(context.loc.existingProfile)),
                      selected: !_isCreatingNew,
                      selectedColor: const Color(0xFFE11D48).withValues(alpha: 0.3),
                      checkmarkColor: const Color(0xFFE11D48),
                      backgroundColor: const Color(0xFF242424),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: !_isCreatingNew ? Colors.white : const Color(0xFFA1A1AA),
                        fontWeight: !_isCreatingNew ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _isCreatingNew = false);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ChoiceChip(
                      label: Center(child: Text(context.loc.createNewPlus)),
                      selected: _isCreatingNew,
                      selectedColor: const Color(0xFFE11D48).withValues(alpha: 0.3),
                      checkmarkColor: const Color(0xFFE11D48),
                      backgroundColor: const Color(0xFF242424),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        color: _isCreatingNew ? Colors.white : const Color(0xFFA1A1AA),
                        fontWeight: _isCreatingNew ? FontWeight.bold : FontWeight.normal,
                      ),
                      onSelected: (val) {
                        if (val) setState(() => _isCreatingNew = true);
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (!_isCreatingNew) ...[
                DropdownButtonFormField<String>(
                  initialValue: widget.sizeProfiles.containsKey(_selectedProfile) ? _selectedProfile : null,
                  dropdownColor: const Color(0xFF242424),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: context.loc.selectSizeProfile,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                  items: widget.sizeProfiles.keys.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedProfile = val);
                  },
                ),
                const SizedBox(height: 12),
                if (existingSizes.isNotEmpty) ...[
                  Text(context.loc.sizesInThisProfile, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: existingSizes.map((s) => Chip(
                      label: Text(s, style: const TextStyle(color: Colors.white, fontSize: 11)),
                      backgroundColor: const Color(0xFF27272A),
                      side: const BorderSide(color: Color(0xFF3F3F46)),
                      padding: EdgeInsets.zero,
                    )).toList(),
                  ),
                ],
              ] else ...[
                TextFormField(
                  controller: _newProfileNameCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: context.loc.newProfileNameHint,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _newSizesCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(
                    labelText: context.loc.sizesCommaSeparated,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isSaving ? null : () => Navigator.pop(context),
          child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
        ),
        ElevatedButton(
          onPressed: _isSaving ? null : _handleSave,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSaving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.saveAndAssign, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// =========================================================================
// ADD PRODUCT DIALOG (UNIFIED CLOTHING PRODUCT & VARIANT ENTRY WORKFLOW)
// =========================================================================
class _AddProductDialog extends StatefulWidget {
  final PosApiService apiService;
  final List<String> itemGroups;
  final String? initialGroup;
  final VoidCallback onSuccess;

  const _AddProductDialog({
    required this.apiService,
    required this.itemGroups,
    this.initialGroup,
    required this.onSuccess,
  });

  @override
  State<_AddProductDialog> createState() => _AddProductDialogState();
}

class _AddProductDialogState extends State<_AddProductDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _barcodeCtrl = TextEditingController();
  final _buyPriceCtrl = TextEditingController();
  final _rateCtrl = TextEditingController();
  final _descCtrl = TextEditingController();

  late String _group;
  String? _brand;
  String? _size;
  String? _colour;
  String? _quality;
  double _vat = 0;

  List<String> _categories = [];
  List<String> _brands = [];
  List<String> _sizes = [];
  List<String> _colours = [];
  List<String> _qualities = [];

  Map<String, List<String>> _categorySizes = {};
  Map<String, String> _categoryProfiles = {};
  Map<String, List<String>> _sizeProfiles = {};

  bool _isLoadingMeta = true;
  String? _metaError;
  bool _isSubmitting = false;
  String? _errorMessage;
  String? _successBanner;

  @override
  void initState() {
    super.initState();
    _categories = List<String>.from(widget.itemGroups.where((g) => g != 'All' && g != 'All Item Groups'));
    if (_categories.isEmpty) _categories = ['Kurti', 'Pant', 'Saree', '1 Piece', '2 Piece', 'Shirt', 'Western Clothes'];
    if (widget.initialGroup != null && _categories.contains(widget.initialGroup)) {
      _group = widget.initialGroup!;
    } else {
      _group = _categories.isNotEmpty ? _categories.first : 'Kurti';
    }

    _loadMetadata();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _barcodeCtrl.dispose();
    _buyPriceCtrl.dispose();
    _rateCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  List<String> _getSizesForCategory(String category) {
    if (_categorySizes.containsKey(category)) {
      return List<String>.from(_categorySizes[category]!);
    }
    final profile = _categoryProfiles[category];
    if (profile != null && _sizeProfiles.containsKey(profile)) {
      return List<String>.from(_sizeProfiles[profile]!);
    }
    return [];
  }

  void _openConfigureProfileDialog(String category) {
    showDialog(
      context: context,
      builder: (ctx) => _ConfigureSizeProfileDialog(
        apiService: widget.apiService,
        category: category,
        sizeProfiles: _sizeProfiles,
        currentProfile: _categoryProfiles[category],
        onProfileAssigned: (profileName, sizes) {
          setState(() {
            _categoryProfiles[category] = profileName;
            _categorySizes[category] = List<String>.from(sizes);
            _sizeProfiles[profileName] = List<String>.from(sizes);
            if (_group == category) {
              _sizes = _getSizesForCategory(category);
              if (_sizes.isNotEmpty && (_size == null || !_sizes.contains(_size))) {
                _size = _sizes.first;
              }
            }
          });
        },
      ),
    );
  }

  Future<void> _loadMetadata() async {
    setState(() {
      _isLoadingMeta = true;
      _metaError = null;
    });

    try {
      final meta = await widget.apiService.getProductMeta();
      if (!mounted) return;

      final serverBrands = (meta['brands'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
      final serverCats = (meta['item_groups'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];

      final rawAttrs = meta['attributes'] as Map<String, dynamic>? ?? {};
      final serverColours = (rawAttrs['Colour'] as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? [];
      final serverQualities = (rawAttrs['Quality'] as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? [];

      if (meta['category_sizes'] is Map) {
        final rawCatSizes = meta['category_sizes'] as Map<String, dynamic>;
        _categorySizes = rawCatSizes.map((k, v) => MapEntry(
              k,
              (v as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? <String>[],
            ));
      }
      if (meta['category_profiles'] is Map) {
        final rawCatProfiles = meta['category_profiles'] as Map<String, dynamic>;
        _categoryProfiles = rawCatProfiles.map((k, v) => MapEntry(k, v.toString()));
      }
      if (meta['size_profiles'] is Map) {
        final rawSizeProfiles = meta['size_profiles'] as Map<String, dynamic>;
        _sizeProfiles = rawSizeProfiles.map((k, v) => MapEntry(
              k,
              (v as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? <String>[],
            ));
      }

      final defaultBrands = ['Company A', 'Company B', 'Aarong', 'Tillpost Standard'];
      final defaultColours = ['Black', 'Blue', 'White', 'Red', 'Green', 'Maroon', 'Navy', 'Pink', 'Yellow'];
      final defaultQualities = ['Standard', 'Premium', 'Luxury', 'Export quality'];

      setState(() {
        _brands = <String>{...defaultBrands, ...serverBrands}.toList()..sort();
        _categories = <String>{..._categories, ...serverCats}.toList()..sort();
        _colours = <String>{...defaultColours, ...serverColours}.toList()..sort();
        _qualities = <String>{...defaultQualities, ...serverQualities}.toList()..sort();

        _sizes = _getSizesForCategory(_group);

        if (_brand == null && _brands.isNotEmpty) _brand = _brands.first;
        if (_size == null || !_sizes.contains(_size)) {
          _size = _sizes.isNotEmpty ? _sizes.first : null;
        }
        if (_colour == null && _colours.contains('Black')) _colour = 'Black';
        if (_quality == null && _qualities.contains('Standard')) _quality = 'Standard';

        _isLoadingMeta = false;
      });
    } catch (e) {
      if (mounted) {
        final defaultBrands = ['Company A', 'Company B', 'Aarong', 'Tillpost Standard'];
        final defaultColours = ['Black', 'Blue', 'White', 'Red', 'Green', 'Maroon', 'Navy', 'Pink', 'Yellow'];
        final defaultQualities = ['Standard', 'Premium', 'Luxury', 'Export quality'];

        setState(() {
          _brands = <String>{...defaultBrands, ..._brands}.toList()..sort();
          _colours = <String>{...defaultColours, ..._colours}.toList()..sort();
          _qualities = <String>{...defaultQualities, ..._qualities}.toList()..sort();

          _sizes = _getSizesForCategory(_group);

          if (_brand == null && _brands.isNotEmpty) _brand = _brands.first;
          if (_size == null || !_sizes.contains(_size)) {
            _size = _sizes.isNotEmpty ? _sizes.first : null;
          }
          if (_colour == null && _colours.contains('Black')) _colour = 'Black';
          if (_quality == null && _qualities.contains('Standard')) _quality = 'Standard';

          _isLoadingMeta = false;
          _metaError = e.toString().replaceAll('PosApiException: ', '').replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _promptAddValue({
    required String title,
    required String label,
    required Future<void> Function(String val) onAdd,
  }) async {
    final ctrl = TextEditingController();
    String? localError;
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF242424),
          title: Text(title, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: ctrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: label,
                  labelStyle: const TextStyle(color: Color(0xFFA1A1AA)),
                  errorText: localError,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) {
                  setDlgState(() => localError = 'Value cannot be empty');
                  return;
                }
                try {
                  await onAdd(text);
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  setDlgState(() => localError = e.toString().replaceAll('PosApiException: ', ''));
                }
              },
              child: Text(context.loc.add.toUpperCase(), style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit({required bool andAddSimilar}) async {
    if (!_formKey.currentState!.validate()) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _successBanner = null;
    });

    try {
      final name = _nameCtrl.text.trim();
      final buyRate = double.tryParse(_buyPriceCtrl.text.trim()) ?? 0.0;
      final sellRate = double.tryParse(_rateCtrl.text.trim()) ?? 0.0;

      final attrs = <String, String>{};
      if (_size != null && _size!.isNotEmpty) attrs['Size'] = _size!;
      if (_colour != null && _colour!.isNotEmpty) attrs['Colour'] = _colour!;
      if (_quality != null && _quality!.isNotEmpty) attrs['Quality'] = _quality!;

      final res = await widget.apiService.createProduct(
        itemCode: _codeCtrl.text.trim().isNotEmpty ? _codeCtrl.text.trim() : null,
        itemName: name,
        itemGroup: _group,
        brand: _brand,
        sellingPrice: sellRate,
        buyingPrice: buyRate,
        barcode: _barcodeCtrl.text.trim().isNotEmpty ? _barcodeCtrl.text.trim() : null,
        description: _descCtrl.text.trim().isNotEmpty ? _descCtrl.text.trim() : null,
        attributes: attrs,
        vatRate: _vat > 0 ? _vat : null,
      );

      final createdProduct = res['product'] as Map<String, dynamic>? ?? {};
      final createdCode = createdProduct['item_code'] ?? _codeCtrl.text.trim();
      final createdBarcode = createdProduct['barcode'] ?? _barcodeCtrl.text.trim();

      widget.onSuccess();

      if (!mounted) return;

      if (andAddSimilar) {
        // PRESERVE common fields (name, group, brand, size, colour, quality, prices)
        // CLEAR unique identifiers (code, barcode) so the next variant receives a fresh unique code & barcode!
        setState(() {
          _isSubmitting = false;
          _codeCtrl.text = '';
          _barcodeCtrl.text = '';
          _successBanner = "✓ Saved '$name' (SKU: $createdCode, Barcode: $createdBarcode). Reusable fields kept — change size, colour, or prices and save next.";
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Saved '$name' ($createdCode). Ready to enter similar product."),
            backgroundColor: const Color(0xFF10B981),
            duration: const Duration(seconds: 3),
          ),
        );
      } else {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Product '$name' created successfully (Barcode: $createdBarcode)!"),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('PosApiException: ', '').replaceAll('Exception: ', '');
        });
      }
    }
  }

  Widget _buildSelectField({
    required String label,
    required String? value,
    required List<String> options,
    required ValueChanged<String?> onChanged,
    required VoidCallback onAddNew,
  }) {
    final effectiveOptions = <String>{...options, if (value != null && value.isNotEmpty) value}.toList()..sort();

    return DropdownButtonFormField<String>(
      initialValue: effectiveOptions.contains(value) ? value : (effectiveOptions.isNotEmpty ? effectiveOptions.first : null),
      dropdownColor: const Color(0xFF1F1F23),
      style: const TextStyle(color: Colors.white, fontSize: 13),
      isDense: true,
      isExpanded: true,
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      ),
      items: [
        ...effectiveOptions.map((opt) => DropdownMenuItem(value: opt, child: Text(opt, overflow: TextOverflow.ellipsis))),
        const DropdownMenuItem(
          value: '__ADD_NEW__',
          child: Row(
            children: [
              Icon(Icons.add_circle_outline, color: Color(0xFFE11D48), size: 14),
              SizedBox(width: 6),
              Expanded(
                child: Text('+ Add new...',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold, fontSize: 12)),
              ),
            ],
          ),
        ),
      ],
      onChanged: (val) {
        if (val == '__ADD_NEW__') {
          onAddNew();
        } else if (val != null) {
          onChanged(val);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Row(
        children: [
          const Icon(Icons.inventory_2_outlined, color: Color(0xFFE11D48), size: 22),
          const SizedBox(width: 10),
          Text(context.loc.addNewProduct, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 17)),
          const Spacer(),
          if (_isLoadingMeta)
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFE11D48))),
        ],
      ),
      content: SizedBox(
        width: 640,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_metaError != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF451A1A),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFF43F5E)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Failed to load metadata: $_metaError',
                            style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _loadMetadata,
                          icon: const Icon(Icons.refresh, size: 14, color: Colors.white),
                          label: const Text('RETRY', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),

                if (_errorMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF451A1A),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFF43F5E)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_amber_rounded, color: Color(0xFFF43F5E), size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text(_errorMessage!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12))),
                      ],
                    ),
                  ),

                if (_successBanner != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF143825),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF10B981)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 18),
                        const SizedBox(width: 8),
                        Expanded(child: Text(_successBanner!, style: const TextStyle(color: Color(0xFFA7F3D0), fontSize: 12))),
                      ],
                    ),
                  ),

                // Row 1: Product Name & Category
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _nameCtrl,
                        autofocus: true,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.productNameHint,
                          labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                        ),
                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Product name is required' : null,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: _buildSelectField(
                        label: 'Category / Type *',
                        value: _group,
                        options: _categories,
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _group = val;
                              _sizes = _getSizesForCategory(val);
                              if (_size != null && !_sizes.contains(_size)) {
                                _size = _sizes.isNotEmpty ? _sizes.first : null;
                              }
                            });
                          }
                        },
                        onAddNew: () => _promptAddValue(
                          title: 'Add New Category',
                          label: 'Category Name (e.g. Scarf, Western Clothes)',
                          onAdd: (newCat) async {
                            await widget.apiService.createItemGroup(newCat);
                            setState(() {
                              _categories.add(newCat);
                              _categories.sort();
                              _group = newCat;
                              _sizes = _getSizesForCategory(newCat);
                              if (_size != null && !_sizes.contains(_size)) {
                                _size = _sizes.isNotEmpty ? _sizes.first : null;
                              }
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Row 2: Brand & Size
                Row(
                  children: [
                    Expanded(
                      child: _buildSelectField(
                        label: 'Company / Brand',
                        value: _brand,
                        options: _brands,
                        onChanged: (val) => setState(() => _brand = val),
                        onAddNew: () => _promptAddValue(
                          title: 'Add New Brand',
                          label: 'Brand / Manufacturer Name',
                          onAdd: (newBrand) async {
                            await widget.apiService.createBrand(newBrand);
                            setState(() {
                              _brands.add(newBrand);
                              _brands.sort();
                              _brand = newBrand;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _sizes.isEmpty
                          ? Container(
                              height: 48,
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1F1F23),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: const Color(0xFF3F3F46)),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('Size ($_group)', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 10)),
                                        Text(context.loc.noProfileAssigned, style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 11)),
                                      ],
                                    ),
                                  ),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                    onPressed: () => _openConfigureProfileDialog(_group),
                                    child: Text(context.loc.configure, style: TextStyle(color: Color(0xFFF87171), fontSize: 11, fontWeight: FontWeight.bold)),
                                  ),
                                ],
                              ),
                            )
                          : DropdownButtonFormField<String>(
                              initialValue: _sizes.contains(_size) ? _size : (_sizes.isNotEmpty ? _sizes.first : null),
                              dropdownColor: const Color(0xFF1F1F23),
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              isDense: true,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Size ($_group)',
                                labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                isDense: true,
                                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                              ),
                              items: [
                                ..._sizes.map((opt) => DropdownMenuItem(value: opt, child: Text(opt, overflow: TextOverflow.ellipsis))),
                                DropdownMenuItem(
                                  value: '__ADD_NEW__',
                                  child: Row(
                                    children: [
                                      const Icon(Icons.add_circle_outline, color: Color(0xFFE11D48), size: 14),
                                      const SizedBox(width: 6),
                                      Expanded(
                                        child: Text('+ Add size to $_group...',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold, fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ),
                                DropdownMenuItem(
                                  value: '__CONFIG_PROFILE__',
                                  child: Row(
                                    children: [
                                      Icon(Icons.tune, color: Color(0xFFA1A1AA), size: 14),
                                      SizedBox(width: 6),
                                      Expanded(
                                        child: Text(context.loc.configureProfileEllipsis,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              onChanged: (val) {
                                if (val == '__ADD_NEW__') {
                                  _promptAddValue(
                                    title: 'Add Size to $_group',
                                    label: 'Size Value (e.g. 35 inch, 32B, XL)',
                                    onAdd: (newSize) async {
                                      final res = await widget.apiService.addSizeToCategoryProfile(
                                        category: _group,
                                        sizeValue: newSize,
                                      );
                                      final resolvedSize = res['size']?.toString() ?? newSize;
                                      setState(() {
                                        final current = _categorySizes[_group] ?? [];
                                        if (!current.contains(resolvedSize)) {
                                          _categorySizes[_group] = [...current, resolvedSize];
                                        }
                                        _sizes = _getSizesForCategory(_group);
                                        _size = resolvedSize;
                                      });
                                    },
                                  );
                                } else if (val == '__CONFIG_PROFILE__') {
                                  _openConfigureProfileDialog(_group);
                                } else if (val != null) {
                                  setState(() => _size = val);
                                }
                              },
                            ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Row 3: Colour & Quality
                Row(
                  children: [
                    Expanded(
                      child: _buildSelectField(
                        label: 'Colour / Fabric Shade',
                        value: _colour,
                        options: _colours,
                        onChanged: (val) => setState(() => _colour = val),
                        onAddNew: () => _promptAddValue(
                          title: 'Add New Colour',
                          label: 'Colour Name (e.g. Teal, Olive, Lavender)',
                          onAdd: (newCol) async {
                            await widget.apiService.createAttributeValue(attribute: 'Colour', value: newCol);
                            setState(() {
                              _colours.add(newCol);
                              _colours.sort();
                              _colour = newCol;
                            });
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildSelectField(
                        label: 'Quality / Fabric Grade',
                        value: _quality,
                        options: _qualities,
                        onChanged: (val) => setState(() => _quality = val),
                        onAddNew: () => _promptAddValue(
                          title: 'Add Custom Quality Grade',
                          label: 'Quality Description (e.g. Export quality, Luxury)',
                          onAdd: (newQual) async {
                            await widget.apiService.createAttributeValue(attribute: 'Quality', value: newQual);
                            setState(() {
                              _qualities.add(newQual);
                              _qualities.sort();
                              _quality = newQual;
                            });
                          },
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Row 4: Buying Price & Selling Price
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _buyPriceCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.buyingPriceCost,
                          labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _rateCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          labelText: context.loc.sellingPriceRetail,
                          labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                        ),
                        validator: (v) {
                          if (v == null || v.trim().isEmpty) return 'Selling price required';
                          final val = double.tryParse(v.trim());
                          if (val == null || val < 0) return 'Invalid selling price';
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                VatPicker(value: _vat, onChanged: (v) => setState(() => _vat = v)),
                const SizedBox(height: 14),

                // Row 5: SKU / Code & Barcode
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _codeCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          labelText: context.loc.itemCodeSkuAuto,
                          labelStyle: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _barcodeCtrl,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                        decoration: InputDecoration(
                          labelText: context.loc.barcodeAuto,
                          labelStyle: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Description
                TextFormField(
                  controller: _descCtrl,
                  maxLines: 2,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                  decoration: InputDecoration(
                    labelText: context.loc.descriptionNotesOptional,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
        ),
        OutlinedButton.icon(
          onPressed: _isSubmitting ? null : () => _submit(andAddSimilar: true),
          icon: const Icon(Icons.copy_rounded, size: 15, color: Color(0xFF60A5FA)),
          label: Text(context.loc.saveAndAddSimilar, style: TextStyle(color: Color(0xFF93C5FD), fontWeight: FontWeight.bold, fontSize: 12)),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: Color(0xFF2563EB)),
            backgroundColor: const Color(0xFF172554),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          ),
        ),
        ElevatedButton(
          onPressed: _isSubmitting ? null : () => _submit(andAddSimilar: false),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFE11D48),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.saveProduct, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// =========================================================================
// EDIT PRODUCT DIALOG
// =========================================================================
// =========================================================================
// CATEGORY CRUD DIALOGS
// =========================================================================
class _AddCategoryDialog extends StatefulWidget {
  final PosApiService apiService;
  final List<CategoryModel> existingCategories;
  final String initialParent;
  final VoidCallback onSuccess;

  const _AddCategoryDialog({
    required this.apiService,
    required this.existingCategories,
    required this.initialParent,
    required this.onSuccess,
  });

  @override
  State<_AddCategoryDialog> createState() => _AddCategoryDialogState();
}

class _AddCategoryDialogState extends State<_AddCategoryDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  late String _parent;
  bool _isGroup = false;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _parent = widget.initialParent;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.createItemGroup(
        _nameCtrl.text.trim(),
        parent: _parent,
        isGroup: _isGroup,
      );
      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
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
    final parentOptions = ['All Item Groups', ...widget.existingCategories.map((c) => c.name)];

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text(context.loc.createCategory, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(labelText: context.loc.categoryNameRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Category name required' : null,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: parentOptions.contains(_parent) ? _parent : 'All Item Groups',
                dropdownColor: const Color(0xFF1F1F23),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(labelText: context.loc.parentCategory, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                items: parentOptions.toSet().map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _parent = val);
                },
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.loc.isGroupNode, style: TextStyle(color: Colors.white, fontSize: 13)),
                subtitle: Text(context.loc.canHoldSubcategories, style: TextStyle(color: Colors.grey, fontSize: 11)),
                value: _isGroup,
                activeTrackColor: const Color(0xFFE11D48),
                onChanged: (val) => setState(() => _isGroup = val),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.createCategoryUpper, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _RenameCategoryDialog extends StatefulWidget {
  final PosApiService apiService;
  final CategoryModel category;
  final ValueChanged<String> onSuccess;

  const _RenameCategoryDialog({
    required this.apiService,
    required this.category,
    required this.onSuccess,
  });

  @override
  State<_RenameCategoryDialog> createState() => _RenameCategoryDialogState();
}

class _RenameCategoryDialogState extends State<_RenameCategoryDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.category.name);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final newName = _nameCtrl.text.trim();
    if (newName == widget.category.name) {
      Navigator.pop(context);
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await widget.apiService.renameItemGroup(widget.category.name, newName);
      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess(newName);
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
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text('Rename Category (${widget.category.name})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _formKey,
          child: TextFormField(
            controller: _nameCtrl,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(labelText: context.loc.newCategoryNameRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
            validator: (v) => (v == null || v.trim().isEmpty) ? 'Category name required' : null,
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.renameCategoryUpper, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _MoveCategoryDialog extends StatefulWidget {
  final PosApiService apiService;
  final CategoryModel category;
  final List<CategoryModel> existingCategories;
  final VoidCallback onSuccess;

  const _MoveCategoryDialog({
    required this.apiService,
    required this.category,
    required this.existingCategories,
    required this.onSuccess,
  });

  @override
  State<_MoveCategoryDialog> createState() => _MoveCategoryDialogState();
}

class _MoveCategoryDialogState extends State<_MoveCategoryDialog> {
  late String _targetParent;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _targetParent = widget.category.parent;
  }

  Future<void> _submit() async {
    setState(() => _isSubmitting = true);
    try {
      await widget.apiService.moveItemGroup(widget.category.name, _targetParent);
      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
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
    final validParents = ['All Item Groups', ...widget.existingCategories.where((c) => c.name != widget.category.name).map((c) => c.name)];

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text('Move Category (${widget.category.name})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Choose new parent node in hierarchy:', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: validParents.contains(_targetParent) ? _targetParent : 'All Item Groups',
              dropdownColor: const Color(0xFF1F1F23),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(labelText: context.loc.newParentCategory, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
              items: validParents.map((p) => DropdownMenuItem(value: p, child: Text(p))).toList(),
              onChanged: (val) {
                if (val != null) setState(() => _targetParent = val);
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.moveCategoryUpper, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _DeleteCategoryDialog extends StatefulWidget {
  final PosApiService apiService;
  final CategoryModel category;
  final List<CategoryModel> existingCategories;
  final VoidCallback onSuccess;

  const _DeleteCategoryDialog({
    required this.apiService,
    required this.category,
    required this.existingCategories,
    required this.onSuccess,
  });

  @override
  State<_DeleteCategoryDialog> createState() => _DeleteCategoryDialogState();
}

class _DeleteCategoryDialogState extends State<_DeleteCategoryDialog> {
  String? _reassignTo;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final otherCategories = widget.existingCategories.where((c) => c.name != widget.category.name).toList();
    if (otherCategories.isNotEmpty) {
      _reassignTo = otherCategories.first.name;
    }
  }

  Future<void> _submit() async {
    final authorized = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
    if (!authorized || !mounted) return;

    setState(() => _isSubmitting = true);
    try {
      await widget.apiService.deleteItemGroups([widget.category.name], reassignTo: _reassignTo);
      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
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
    final otherOptions = widget.existingCategories.where((c) => c.name != widget.category.name).map((c) => c.name).toList();

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text('Delete Category (${widget.category.name})', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Category "${widget.category.name}" contains ${widget.category.productCount} product(s).',
                style: const TextStyle(color: Colors.white, fontSize: 13)),
            const SizedBox(height: 8),
            const Text('Select a destination category to safely reassign all existing products and child categories before deletion:',
                style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
            const SizedBox(height: 12),
            if (otherOptions.isNotEmpty)
              DropdownButtonFormField<String>(
                initialValue: _reassignTo ?? otherOptions.first,
                dropdownColor: const Color(0xFF1F1F23),
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(labelText: context.loc.reassignProductsTo, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                items: otherOptions.map((o) => DropdownMenuItem(value: o, child: Text(o))).toList(),
                onChanged: (val) {
                  if (val != null) setState(() => _reassignTo = val);
                },
              )
            else
              Text(context.loc.noOtherCategoryAvailable, style: TextStyle(color: Colors.red, fontSize: 12)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: (_isSubmitting || otherOptions.isEmpty) ? null : _submit,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.reassignAndDelete, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// =========================================================================
// STOCK ADJUSTMENT MODAL (RECEIPT VS ISSUE WITH REAL ERPNEXT SLE/GL POST)
// =========================================================================
class _StockAdjustmentDialog extends StatefulWidget {
  final PosApiService apiService;
  final List<String> warehouses;
  final List<ItemModel> items;
  final StockBalanceItem? preselectedItem;
  final VoidCallback onSuccess;

  const _StockAdjustmentDialog({
    required this.apiService,
    required this.warehouses,
    required this.items,
    this.preselectedItem,
    required this.onSuccess,
  });

  @override
  State<_StockAdjustmentDialog> createState() => _StockAdjustmentDialogState();
}

class _StockAdjustmentDialogState extends State<_StockAdjustmentDialog> {
  final _formKey = GlobalKey<FormState>();
  String _purpose = 'Material Receipt'; // 'Material Receipt' or 'Material Issue'
  String? _selectedItemCode;
  String? _selectedWarehouse;
  final _qtyCtrl = TextEditingController(text: '1.0');
  final _rateCtrl = TextEditingController();
  final _remarksCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final preWh = widget.preselectedItem?.warehouse;
    if (preWh != null && widget.warehouses.contains(preWh)) {
      _selectedWarehouse = preWh;
    } else if (widget.warehouses.isNotEmpty) {
      _selectedWarehouse = widget.warehouses.first;
    } else {
      _selectedWarehouse = preWh ?? 'Stores - DS';
    }
    _selectedItemCode = widget.preselectedItem?.itemCode ?? (widget.items.isNotEmpty ? widget.items.first.itemCode : null);

    final preRate = widget.preselectedItem?.valuationRate ??
        (widget.items.where((i) => i.itemCode == _selectedItemCode).firstOrNull?.sellingPrice ?? 2800.0);
    _rateCtrl.text = preRate.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _qtyCtrl.dispose();
    _rateCtrl.dispose();
    _remarksCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedItemCode == null) return;

    setState(() => _isSubmitting = true);
    try {
      final res = await widget.apiService.createStockEntry(
        purpose: _purpose,
        warehouse: _selectedWarehouse,
        remarks: _remarksCtrl.text.trim().isNotEmpty ? _remarksCtrl.text.trim() : null,
        items: [
          {
            'item_code': _selectedItemCode,
            'qty': double.tryParse(_qtyCtrl.text.trim()) ?? 1.0,
            'basic_rate': double.tryParse(_rateCtrl.text.trim()) ?? 0.0,
          }
        ],
      );

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF064E3B),
            content: Text(res['message']?.toString() ?? 'Stock Entry submitted successfully.'),
          ),
        );
        widget.onSuccess();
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
    final itemCandidates = widget.items.map((i) => i.itemCode).toSet();
    if (widget.preselectedItem != null) {
      itemCandidates.add(widget.preselectedItem!.itemCode);
    }

    return AlertDialog(
      backgroundColor: Color(0xFF1F1F23),
      title: Text(context.loc.adjustReplenishStock, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(value: 'Material Receipt', label: Text(context.loc.restockInward)),
                    ButtonSegment(value: 'Material Issue', label: Text(context.loc.writeOffOutward)),
                  ],
                  selected: {_purpose},
                  onSelectionChanged: (set) => setState(() => _purpose = set.first),
                  style: SegmentedButton.styleFrom(
                    selectedBackgroundColor: _purpose == 'Material Receipt' ? const Color(0xFF059669) : const Color(0xFFE11D48),
                    foregroundColor: const Color(0xFFA1A1AA),
                    selectedForegroundColor: Colors.white,
                  ),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _selectedItemCode,
                  isExpanded: true,
                  dropdownColor: const Color(0xFF1F1F23),
                  style: const TextStyle(color: Colors.white, fontSize: 13),
                  decoration: InputDecoration(labelText: context.loc.productSkuRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                  items: itemCandidates.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _selectedItemCode = val;
                        final match = widget.items.where((i) => i.itemCode == val).firstOrNull;
                        if (match != null) _rateCtrl.text = match.sellingPrice.toStringAsFixed(2);
                      });
                    }
                  },
                ),
                const SizedBox(height: 12),
                Builder(
                  builder: (context) {
                    final whItems = widget.warehouses.toSet();
                    if (_selectedWarehouse != null && _selectedWarehouse!.isNotEmpty) {
                      whItems.add(_selectedWarehouse!);
                    }
                    return DropdownButtonFormField<String>(
                      initialValue: _selectedWarehouse,
                      dropdownColor: const Color(0xFF1F1F23),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(labelText: context.loc.warehouseRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                      items: whItems.map((w) => DropdownMenuItem(value: w, child: Text(w))).toList(),
                      onChanged: (val) {
                        if (val != null) setState(() => _selectedWarehouse = val);
                      },
                    );
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _qtyCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(labelText: context.loc.quantityRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                        validator: (v) {
                          final n = double.tryParse(v ?? '');
                          if (n == null || n <= 0) return 'Must be > 0';
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _rateCtrl,
                        keyboardType: TextInputType.number,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(labelText: context.loc.valuationRate, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _remarksCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.stockRemarksHint,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: _purpose == 'Material Receipt' ? const Color(0xFF059669) : const Color(0xFFE11D48),
          ),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.submitStockEntry, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// =========================================================================
// BATCH PRINT / PDF EXPORT MODAL (50x30mm THERMAL LABELS)
// =========================================================================
class _BatchPrintModal extends StatefulWidget {
  final PosApiService apiService;
  final List<ItemModel> items;
  final Map<String, int> quantities;

  final String initialFormat;

  const _BatchPrintModal({
    required this.apiService,
    required this.items,
    required this.quantities,
    this.initialFormat = 'thermal_50x30',
  });

  @override
  State<_BatchPrintModal> createState() => _BatchPrintModalState();
}

class _BatchPrintModalState extends State<_BatchPrintModal> {
  late final Map<String, int> _qtys;
  late String _format;
  bool _isGeneratingPdf = false;
  String? _pdfExportMessage;

  @override
  void initState() {
    super.initState();
    _format = widget.initialFormat;
    _qtys = {for (final item in widget.items) item.itemCode: widget.quantities[item.itemCode] ?? 1};
  }

  int get totalLabels => _qtys.values.fold(0, (sum, q) => sum + q);

  Future<void> _exportPdf({String? targetFormat}) async {
    final useFormat = targetFormat ?? _format;
    setState(() {
      _isGeneratingPdf = true;
      _format = useFormat;
      _pdfExportMessage = null;
    });

    try {
      final labelPayload = widget.items.map((item) => {
            'item_code': item.itemCode,
            'qty': _qtys[item.itemCode] ?? 1,
          }).toList();

      final res = await widget.apiService.getBarcodeLabelsPdf(
        labels: labelPayload,
        format: useFormat,
      );
      final b64 = res['pdf_base64']?.toString() ?? '';

      if (b64.isNotEmpty) {
        final bytes = base64Decode(b64);
        final home = tillpostHome;
        final downloadDir = Directory('$home/Downloads');
        final targetDir = downloadDir.existsSync() ? downloadDir : Directory(home);
        final fileName = useFormat == 'a4_sheet'
            ? 'tillpost_barcode_a4_sheet.pdf'
            : 'tillpost_barcode_stickers_50x30mm.pdf';
        final targetFile = File('${targetDir.path}/$fileName');
        await targetFile.writeAsBytes(bytes);

        // Attempt system viewer launch
        try {
          Process.run('xdg-open', [targetFile.path]);
        } catch (_) {}

        if (mounted) {
          final isA4 = useFormat == 'a4_sheet';
          final pages = isA4 ? ((totalLabels + 23) ~/ 24) : totalLabels;
          setState(() {
            _isGeneratingPdf = false;
            _pdfExportMessage = isA4
                ? 'Saved A4 Sheet ($totalLabels labels on $pages page(s)): ${targetFile.path}'
                : 'Saved Thermal 50x30mm ($totalLabels sticker(s)): ${targetFile.path}';
          });
        }
      } else {
        throw Exception('No PDF data received from server.');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isGeneratingPdf = false;
          _pdfExportMessage = 'Error: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final a4Pages = (totalLabels + 23) ~/ 24;

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(Icons.print, color: Color(0xFFE11D48), size: 20),
              const SizedBox(width: 8),
              Text('Print Barcode Labels ($totalLabels Copies)',
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ],
          ),
          Text('${widget.items.length} Product(s)',
              style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
        ],
      ),
      content: SizedBox(
        width: 640,
        height: 480,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(4)),
              child: Row(children: [
                const Icon(Icons.info_outline, size: 14, color: Color(0xFF60A5FA)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'A4 sheet (a PDF): 24 labels per sheet (3 columns × 8 rows) with cut guides. Total: $totalLabels label(s) on $a4Pages page(s). '
                    'For the sticker printer use "Print" in the sticker studio.',
                    style: const TextStyle(fontSize: 11, color: Color(0xFF93C5FD)),
                  ),
                ),
              ]),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: ListView.separated(
                itemCount: widget.items.length,
                separatorBuilder: (_, _) => const Divider(color: Color(0xFF27272A), height: 1),
                itemBuilder: (context, i) {
                  final item = widget.items[i];
                  final qty = _qtys[item.itemCode] ?? 1;

                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.itemName,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                              Text('SKU: ${item.itemCode} | Barcode: ${item.barcode.isEmpty ? "FER..." : item.barcode}',
                                  style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                            ],
                          ),
                        ),
                        Row(
                          children: [
                            IconButton.outlined(
                              icon: const Icon(Icons.remove, size: 14),
                              onPressed: qty > 1 ? () => setState(() => _qtys[item.itemCode] = qty - 1) : null,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text('$qty', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                            ),
                            IconButton.outlined(
                              icon: const Icon(Icons.add, size: 14),
                              onPressed: () => setState(() => _qtys[item.itemCode] = qty + 1),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (_pdfExportMessage != null) ...[
              const SizedBox(height: 8),
              Text(_pdfExportMessage!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _pdfExportMessage!.startsWith('Error') ? Colors.red : const Color(0xFF10B981),
                  )),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.loc.close.toUpperCase(), style: TextStyle(color: Colors.grey)),
        ),
        ElevatedButton.icon(
          onPressed: _isGeneratingPdf ? null : () => _exportPdf(targetFormat: 'a4_sheet'),
          icon: _isGeneratingPdf && _format == 'a4_sheet'
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.table_chart, size: 16, color: Colors.white),
          label: Text(context.loc.generateA4Grid,
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
        ),
      ],
    );
  }
}

// =========================================================================
// PRODUCT TEMPLATE & VARIANT GENERATION DIALOG
// =========================================================================

class _TemplateVariantDialog extends StatefulWidget {
  final PosApiService apiService;
  final List<String> itemGroups;
  final String? initialGroup;
  final VoidCallback onSuccess;

  const _TemplateVariantDialog({
    required this.apiService,
    required this.itemGroups,
    this.initialGroup,
    required this.onSuccess,
  });

  @override
  State<_TemplateVariantDialog> createState() => _TemplateVariantDialogState();
}

class _VariantRowModel {
  bool isSelected;
  final TextEditingController codeCtrl;
  final String itemName;
  String brand;
  final TextEditingController barcodeCtrl;
  final TextEditingController buyPriceCtrl;
  final TextEditingController sellPriceCtrl;
  final Map<String, dynamic> attributes;
  final bool codeExists;
  final bool barcodeExists;

  _VariantRowModel({
    required this.isSelected,
    required this.codeCtrl,
    required this.itemName,
    required this.brand,
    required this.barcodeCtrl,
    required this.buyPriceCtrl,
    required this.sellPriceCtrl,
    required this.attributes,
    required this.codeExists,
    required this.barcodeExists,
  });

  void dispose() {
    codeCtrl.dispose();
    barcodeCtrl.dispose();
    buyPriceCtrl.dispose();
    sellPriceCtrl.dispose();
  }
}

class _TemplateVariantDialogState extends State<_TemplateVariantDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _prefixCtrl = TextEditingController();
  final _buyPriceCtrl = TextEditingController(text: '1200');
  final _sellPriceCtrl = TextEditingController(text: '1800');
  final _descCtrl = TextEditingController();

  late String _group;
  String _brand = '';
  List<String> _brands = [];
  Map<String, List<Map<String, String>>> _attributesMeta = {};

  Map<String, List<String>> _categorySizes = {};
  Map<String, String> _categoryProfiles = {};
  Map<String, List<String>> _sizeProfiles = {};

  final Set<String> _selectedSizes = {};
  final Set<String> _selectedColours = {};
  final Set<String> _selectedQualities = {};

  bool _isLoadingMeta = true;
  bool _isPreviewing = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  List<_VariantRowModel> _variantRows = [];
  int _currentStep = 0; // 0: Config & Attributes, 1: Preview & Edit

  @override
  void initState() {
    super.initState();
    _group = (widget.initialGroup != null && widget.itemGroups.contains(widget.initialGroup))
        ? widget.initialGroup!
        : (widget.itemGroups.isNotEmpty ? widget.itemGroups.first : 'Saree');
    _loadMetadata();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _prefixCtrl.dispose();
    _buyPriceCtrl.dispose();
    _sellPriceCtrl.dispose();
    _descCtrl.dispose();
    for (final r in _variantRows) {
      r.dispose();
    }
    super.dispose();
  }

  void _openConfigureProfileDialog(String category) {
    showDialog(
      context: context,
      builder: (ctx) => _ConfigureSizeProfileDialog(
        apiService: widget.apiService,
        category: category,
        sizeProfiles: _sizeProfiles,
        currentProfile: _categoryProfiles[category],
        onProfileAssigned: (profileName, sizes) {
          setState(() {
            _categoryProfiles[category] = profileName;
            _categorySizes[category] = List<String>.from(sizes);
            _sizeProfiles[profileName] = List<String>.from(sizes);
            final allowed = _categorySizes[_group] ?? [];
            _selectedSizes.removeWhere((s) => !allowed.contains(s));
            if (_selectedSizes.isEmpty && allowed.isNotEmpty) {
              _selectedSizes.addAll(allowed.take(3));
            }
          });
        },
      ),
    );
  }

  void _openAddSizeDialog(String category) {
    final ctrl = TextEditingController();
    String? localError;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF242424),
          title: Text('Add Size to $category', style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: ctrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  labelText: 'Size Value (e.g. 35 inch, 32B, XL)',
                  labelStyle: const TextStyle(color: Color(0xFFA1A1AA)),
                  errorText: localError,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
              onPressed: () async {
                final text = ctrl.text.trim();
                if (text.isEmpty) {
                  setDlgState(() => localError = 'Size cannot be empty');
                  return;
                }
                try {
                  final res = await widget.apiService.addSizeToCategoryProfile(category: category, sizeValue: text);
                  final resolvedSize = res['size']?.toString() ?? text;
                  if (ctx.mounted) Navigator.pop(ctx);
                  setState(() {
                    final current = _categorySizes[category] ?? [];
                    if (!current.contains(resolvedSize)) {
                      _categorySizes[category] = [...current, resolvedSize];
                    }
                    _selectedSizes.add(resolvedSize);
                  });
                } catch (e) {
                  setDlgState(() => localError = e.toString().replaceAll('PosApiException: ', ''));
                }
              },
              child: Text(context.loc.add.toUpperCase(), style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _loadMetadata() async {
    try {
      final meta = await widget.apiService.getProductMeta();
      if (mounted) {
        setState(() {
          _brands = (meta['brands'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
          if (_brands.isNotEmpty) _brand = _brands.first;

          final rawAttrs = meta['attributes'] as Map<String, dynamic>? ?? {};
          _attributesMeta = {};
          rawAttrs.forEach((k, v) {
            if (v is List) {
              _attributesMeta[k] = v.map((item) {
                if (item is Map) {
                  return {
                    'value': item['value']?.toString() ?? '',
                    'abbr': item['abbr']?.toString() ?? '',
                  };
                }
                return {'value': item.toString(), 'abbr': ''};
              }).toList();
            }
          });

          if (meta['category_sizes'] is Map) {
            final rawCatSizes = meta['category_sizes'] as Map<String, dynamic>;
            _categorySizes = rawCatSizes.map((k, v) => MapEntry(
                  k,
                  (v as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? <String>[],
                ));
          }
          if (meta['category_profiles'] is Map) {
            final rawCatProfiles = meta['category_profiles'] as Map<String, dynamic>;
            _categoryProfiles = rawCatProfiles.map((k, v) => MapEntry(k, v.toString()));
          }
          if (meta['size_profiles'] is Map) {
            final rawSizeProfiles = meta['size_profiles'] as Map<String, dynamic>;
            _sizeProfiles = rawSizeProfiles.map((k, v) => MapEntry(
                  k,
                  (v as List<dynamic>?)?.map(attrValueOf).where((x) => x.isNotEmpty).toList() ?? <String>[],
                ));
          }

          final allowedSizes = _categorySizes[_group] ?? [];
          _selectedSizes.clear();
          _selectedSizes.addAll(allowedSizes.take(3));

          final colVals = _attributesMeta['Colour']?.map((e) => e['value']!).toSet() ?? {};
          _selectedColours.retainAll(colVals);
          if (_selectedColours.isEmpty && colVals.isNotEmpty) {
            _selectedColours.add(colVals.first);
          }

          final qualVals = _attributesMeta['Quality']?.map((e) => e['value']!).toSet() ?? {};
          _selectedQualities.retainAll(qualVals);
          if (_selectedQualities.isEmpty && qualVals.isNotEmpty) {
            _selectedQualities.add(qualVals.first);
          }

          _isLoadingMeta = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingMeta = false;
          _errorMessage = 'Failed to load metadata: $e';
        });
      }
    }
  }

  void _onNameChanged(String val) {
    if (_prefixCtrl.text.isEmpty || _prefixCtrl.text.startsWith('FER-')) {
      final clean = val.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
      final sub = clean.length > 8 ? clean.substring(0, 8) : clean;
      _prefixCtrl.text = sub.isNotEmpty ? 'FER-$sub' : '';
    }
  }

  Future<void> _generatePreview() async {
    if (!_formKey.currentState!.validate()) return;

    final selectedAttrs = <String, List<String>>{};
    if (_selectedColours.isNotEmpty) selectedAttrs['Colour'] = _selectedColours.toList();
    if (_selectedSizes.isNotEmpty) selectedAttrs['Size'] = _selectedSizes.toList();
    if (_selectedQualities.isNotEmpty) selectedAttrs['Quality'] = _selectedQualities.toList();

    if (selectedAttrs.isEmpty) {
      setState(() => _errorMessage = 'Please select at least one attribute value to generate variants.');
      return;
    }

    setState(() {
      _isPreviewing = true;
      _errorMessage = null;
    });

    try {
      final res = await widget.apiService.previewTemplateVariants(
        templateName: _nameCtrl.text.trim(),
        itemGroup: _group,
        brand: _brand.isNotEmpty ? _brand : null,
        codePrefix: _prefixCtrl.text.trim().isNotEmpty ? _prefixCtrl.text.trim() : null,
        buyingPrice: double.tryParse(_buyPriceCtrl.text.trim()) ?? 0.0,
        sellingPrice: double.tryParse(_sellPriceCtrl.text.trim()) ?? 0.0,
        attributes: selectedAttrs,
      );

      final rawVariants = (res['variants'] as List<dynamic>?) ?? [];
      for (final r in _variantRows) {
        r.dispose();
      }
      _variantRows = rawVariants.map((v) {
        final m = v as Map<String, dynamic>;
        return _VariantRowModel(
          isSelected: m['is_selected'] != false,
          codeCtrl: TextEditingController(text: m['item_code']?.toString() ?? ''),
          itemName: m['item_name']?.toString() ?? '',
          brand: m['brand']?.toString() ?? _brand,
          barcodeCtrl: TextEditingController(text: m['barcode']?.toString() ?? ''),
          buyPriceCtrl: TextEditingController(text: (m['buying_price'] as num?)?.toStringAsFixed(0) ?? '0'),
          sellPriceCtrl: TextEditingController(text: (m['selling_price'] as num?)?.toStringAsFixed(0) ?? '0'),
          attributes: Map<String, dynamic>.from(m['attributes'] as Map? ?? {}),
          codeExists: m['code_exists'] == true,
          barcodeExists: m['barcode_exists'] == true,
        );
      }).toList();

      if (mounted) {
        setState(() {
          _isPreviewing = false;
          _currentStep = 1;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isPreviewing = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitVariants() async {
    final selectedRows = _variantRows.where((r) => r.isSelected).toList();
    if (selectedRows.isEmpty) {
      setState(() => _errorMessage = 'Please select at least one variant to create.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      final variantsPayload = selectedRows.map((r) => {
        'item_code': r.codeCtrl.text.trim(),
        'item_name': r.itemName,
        'brand': r.brand,
        'barcode': r.barcodeCtrl.text.trim(),
        'buying_price': double.tryParse(r.buyPriceCtrl.text.trim()) ?? 0.0,
        'selling_price': double.tryParse(r.sellPriceCtrl.text.trim()) ?? 0.0,
        'attributes': r.attributes,
      }).toList();

      final res = await widget.apiService.createProductTemplateWithVariants(
        templateName: _nameCtrl.text.trim(),
        templateCode: _prefixCtrl.text.trim().isNotEmpty ? 'TMPL-${_prefixCtrl.text.trim().replaceAll('FER-', '')}' : null,
        itemGroup: _group,
        brand: _brand.isNotEmpty ? _brand : null,
        description: _descCtrl.text.trim().isNotEmpty ? _descCtrl.text.trim() : null,
        attributes: ['Colour', 'Size', 'Quality'].where((a) {
          if (a == 'Colour') return _selectedColours.isNotEmpty;
          if (a == 'Size') return _selectedSizes.isNotEmpty;
          if (a == 'Quality') return _selectedQualities.isNotEmpty;
          return false;
        }).toList(),
        variants: variantsPayload,
      );

      if (mounted) {
        final createdCount = res['created_count'] ?? selectedRows.length;
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Successfully created template and $createdCount variants!'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
        widget.onSuccess();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Row(
        children: [
          const Icon(Icons.account_tree_outlined, color: Color(0xFFE11D48), size: 22),
          const SizedBox(width: 10),
          Text(
            _currentStep == 0 ? 'Create Product Template & Variant Family' : 'Preview & Customize Variant Combinations',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ],
      ),
      content: SizedBox(
        width: 820,
        child: _isLoadingMeta
            ? const SizedBox(height: 250, child: Center(child: CircularProgressIndicator(color: Color(0xFFE11D48))))
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_errorMessage != null)
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF451A1A),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFFF43F5E)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 18),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_errorMessage!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12))),
                          ],
                        ),
                      ),
                    if (_currentStep == 0) _buildStep0Config() else _buildStep1Preview(),
                  ],
                ),
              ),
      ),
      actions: _buildDialogActions(),
    );
  }

  Widget _buildStep0Config() {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: _nameCtrl,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  onChanged: _onNameChanged,
                  decoration: InputDecoration(
                    labelText: context.loc.templateNameHint,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Template name is required' : null,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: TextFormField(
                  controller: _prefixCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.skuPrefixAuto,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _group,
                  dropdownColor: const Color(0xFF1F1F23),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.categoryItemGroupRequired,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                  items: widget.itemGroups.map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() {
                        _group = val;
                        final allowed = _categorySizes[_group] ?? [];
                        _selectedSizes.removeWhere((s) => !allowed.contains(s));
                        if (_selectedSizes.isEmpty && allowed.isNotEmpty) {
                          _selectedSizes.addAll(allowed.take(3));
                        }
                      });
                    }
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _brands.contains(_brand) ? _brand : (_brands.isNotEmpty ? _brands.first : null),
                  dropdownColor: const Color(0xFF1F1F23),
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.brandManufacturer,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                  items: _brands.map((b) => DropdownMenuItem(value: b, child: Text(b))).toList(),
                  onChanged: (val) {
                    if (val != null) setState(() => _brand = val);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  controller: _buyPriceCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.defaultBuyingPrice,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextFormField(
                  controller: _sellPriceCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.defaultSellingPrice,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Divider(color: Color(0xFF27272A)),
          const SizedBox(height: 8),
          Text(context.loc.selectAttributesVariantFamily,
            style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13),
          ),
          Text(context.loc.chooseAttributesSubtitle,
            style: TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
          ),
          const SizedBox(height: 12),
          _buildAttributeSection(
            title: 'Sizes',
            attributeKey: 'Size',
            selectedValues: _selectedSizes,
          ),
          const SizedBox(height: 8),
          _buildAttributeSection(
            title: 'Colours / Fabric Shades',
            attributeKey: 'Colour',
            selectedValues: _selectedColours,
          ),
          const SizedBox(height: 8),
          _buildAttributeSection(
            title: 'Quality / Fabric Grade',
            attributeKey: 'Quality',
            selectedValues: _selectedQualities,
          ),
        ],
      ),
    );
  }

  Widget _buildAttributeSection({
    required String title,
    required String attributeKey,
    required Set<String> selectedValues,
  }) {
    final List<Map<String, String>> values;
    if (attributeKey == 'Size') {
      final allowedSizes = _categorySizes[_group] ?? [];
      values = allowedSizes.map((s) => {'value': s, 'abbr': ''}).toList();
    } else {
      values = _attributesMeta[attributeKey] ?? [];
    }

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFF141417),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF282828)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                attributeKey == 'Size' ? '$title ($_group)' : title,
                style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFE0E0E0), fontSize: 12),
              ),
              if (attributeKey == 'Size')
                TextButton.icon(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  ),
                  onPressed: () => _openConfigureProfileDialog(_group),
                  icon: const Icon(Icons.tune, size: 13, color: Color(0xFFF87171)),
                  label: const Text('Profile', style: TextStyle(color: Color(0xFFF87171), fontSize: 11)),
                )
              else
                Text('${selectedValues.length} selected', style: const TextStyle(color: Color(0xFF71717A), fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          if (attributeKey == 'Size' && values.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  const Text('No size profile assigned for category. ', style: TextStyle(color: Color(0xFFFCA5A5), fontSize: 11)),
                  InkWell(
                    onTap: () => _openConfigureProfileDialog(_group),
                    child: Text(context.loc.configureNow, style: TextStyle(color: Color(0xFFF87171), fontSize: 11, fontWeight: FontWeight.bold, decoration: TextDecoration.underline)),
                  ),
                ],
              ),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                ...values.map((valMap) {
                  final val = valMap['value'] ?? '';
                  final abbr = valMap['abbr'] ?? '';
                  final isSelected = selectedValues.contains(val);

                  return FilterChip(
                    label: Text(abbr.isNotEmpty && abbr != val ? '$val ($abbr)' : val),
                    selected: isSelected,
                    selectedColor: const Color(0xFFE11D48).withValues(alpha: 0.3),
                    checkmarkColor: const Color(0xFFE11D48),
                    backgroundColor: const Color(0xFF27272A),
                    labelStyle: TextStyle(
                      fontSize: 11,
                      color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                    ),
                    side: BorderSide(color: isSelected ? const Color(0x73E11D48) : const Color(0xFF27272A)),
                    onSelected: (bool selected) {
                      setState(() {
                        if (selected) {
                          selectedValues.add(val);
                        } else {
                          selectedValues.remove(val);
                        }
                      });
                    },
                  );
                }),
                if (attributeKey == 'Size')
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 14, color: Color(0xFFF87171)),
                    label: Text(context.loc.addSize, style: TextStyle(color: Color(0xFFF87171), fontSize: 11)),
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF3F3F46)),
                    onPressed: () => _openAddSizeDialog(_group),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildStep1Preview() {
    final selectedCount = _variantRows.where((r) => r.isSelected).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF16202C),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: const Color(0xFF1E3A5F)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Generated ${_variantRows.length} combinations ($selectedCount selected for creation)',
                  style: const TextStyle(color: Color(0xFF93C5FD), fontSize: 12, fontWeight: FontWeight.bold),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => setState(() {
                      for (final r in _variantRows) {
                        r.isSelected = true;
                      }
                    }),
                    child: Text(context.loc.selectAll, style: TextStyle(color: Color(0xFF60A5FA), fontSize: 11)),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      for (final r in _variantRows) {
                        r.isSelected = false;
                      }
                    }),
                    child: Text(context.loc.deselectAll, style: TextStyle(color: Colors.grey, fontSize: 11)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 380,
          child: ListView.separated(
            itemCount: _variantRows.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, idx) {
              final row = _variantRows[idx];

              return Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: row.isSelected ? const Color(0xFF1C1C1C) : const Color(0xFF141417),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: row.isSelected ? const Color(0xFF383838) : const Color(0xFF27272A)),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 900),
                    child: Row(
                      children: [
                        Checkbox(
                          value: row.isSelected,
                          activeColor: const Color(0xFFE11D48),
                          onChanged: (val) => setState(() => row.isSelected = val ?? false),
                        ),
                        SizedBox(
                          width: 240,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(row.itemName,
                                  style: TextStyle(
                                    color: row.isSelected ? Colors.white : Colors.grey,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              const SizedBox(height: 2),
                              Wrap(
                                spacing: 4,
                                children: row.attributes.entries.map((e) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF27272A),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text('${e.key}: ${e.value}', style: const TextStyle(fontSize: 9, color: Color(0xFFA1A1AA))),
                                  );
                                }).toList(),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 140,
                          child: DropdownButtonFormField<String>(
                            initialValue: (<String>{..._brands, if (row.brand.isNotEmpty) row.brand}.contains(row.brand))
                                ? row.brand
                                : (_brands.isNotEmpty ? _brands.first : null),
                            dropdownColor: const Color(0xFF1F1F23),
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                            isDense: true,
                            decoration: const InputDecoration(
                              labelText: 'Brand',
                              labelStyle: TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                            items: <String>{..._brands, if (row.brand.isNotEmpty) row.brand}
                                .map((b) => DropdownMenuItem(value: b, child: Text(b, style: const TextStyle(fontSize: 11))))
                                .toList(),
                            onChanged: row.isSelected
                                ? (val) {
                                    if (val != null) setState(() => row.brand = val);
                                  }
                                : null,
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 140,
                          child: TextFormField(
                            controller: row.codeCtrl,
                            enabled: row.isSelected,
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                            decoration: InputDecoration(
                              labelText: 'SKU / Code',
                              labelStyle: const TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              suffixIcon: row.codeExists ? const Icon(Icons.warning, color: Colors.amber, size: 14) : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 120,
                          child: TextFormField(
                            controller: row.barcodeCtrl,
                            enabled: row.isSelected,
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                            decoration: InputDecoration(
                              labelText: 'Barcode',
                              labelStyle: const TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                              suffixIcon: row.barcodeExists ? const Icon(Icons.warning, color: Colors.amber, size: 14) : null,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 90,
                          child: TextFormField(
                            controller: row.buyPriceCtrl,
                            enabled: row.isSelected,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                            decoration: const InputDecoration(
                              labelText: 'Buy ৳',
                              labelStyle: TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: 90,
                          child: TextFormField(
                            controller: row.sellPriceCtrl,
                            enabled: row.isSelected,
                            keyboardType: TextInputType.number,
                            style: const TextStyle(color: Colors.white, fontSize: 11),
                            decoration: const InputDecoration(
                              labelText: 'Sell ৳',
                              labelStyle: TextStyle(fontSize: 10, color: Color(0xFF71717A)),
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _buildDialogActions() {
    if (_currentStep == 0) {
      return [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
        ),
        ElevatedButton.icon(
          onPressed: _isPreviewing ? null : _generatePreview,
          icon: _isPreviewing
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.arrow_forward, size: 16, color: Colors.white),
          label: Text(context.loc.previewCombinations, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
        ),
      ];
    } else {
      final selectedCount = _variantRows.where((r) => r.isSelected).length;

      return [
        TextButton(
          onPressed: _isSubmitting ? null : () => setState(() => _currentStep = 0),
          child: Text(context.loc.backToConfig, style: TextStyle(color: Colors.grey)),
        ),
        ElevatedButton.icon(
          onPressed: (_isSubmitting || selectedCount == 0) ? null : _submitVariants,
          icon: _isSubmitting
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.check, size: 16, color: Colors.white),
          label: Text('CREATE $selectedCount VARIANTS', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
        ),
      ];
    }
  }
}

// =========================================================================
// PENDING PRODUCTS DIALOG
// =========================================================================
class _PendingProductsDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onAllocationComplete;

  const _PendingProductsDialog({
    required this.apiService,
    required this.onAllocationComplete,
  });

  @override
  State<_PendingProductsDialog> createState() => _PendingProductsDialogState();
}

class _PendingProductsDialogState extends State<_PendingProductsDialog> {
  bool _isLoading = true;
  String? _error;
  List<PendingProduct> _pendingProducts = [];

  @override
  void initState() {
    super.initState();
    _loadPending();
  }

  Future<void> _loadPending() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final items = await widget.apiService.getPendingProducts();
      if (mounted) {
        setState(() {
          _pendingProducts = items;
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

  void _openAllocateDialog(PendingProduct p) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _AllocateVariantsDialog(
        apiService: widget.apiService,
        pendingProduct: p,
        onSuccess: () {
          _loadPending();
          widget.onAllocationComplete();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: const Color(0xFFF59E0B).withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                        child: const Icon(Icons.pending_actions, color: Color(0xFFF59E0B), size: 22),
                      ),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(context.loc.purchasedStockAwaitingDetails, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                          Text(context.loc.allocateSpecsSubtitle,
                              style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                        ],
                      ),
                    ],
                  ),
                  IconButton(icon: const Icon(Icons.close, color: Colors.grey), onPressed: () => Navigator.pop(context)),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 12),

              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                    : _error != null
                        ? Center(child: Text(_error!, style: const TextStyle(color: Colors.red)))
                        : _pendingProducts.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.check_circle_outline, color: Color(0xFF10B981), size: 48),
                                    SizedBox(height: 12),
                                    Text(context.loc.allStockAllocated, style: TextStyle(color: Colors.white70)),
                                  ],
                                ),
                              )
                            : ListView.builder(
                                itemCount: _pendingProducts.length,
                                itemBuilder: (ctx, idx) {
                                  final p = _pendingProducts[idx];
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 10),
                                    padding: const EdgeInsets.all(14),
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
                                              Row(
                                                children: [
                                                  Text(p.itemName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
                                                  const SizedBox(width: 8),
                                                  Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                    decoration: BoxDecoration(color: const Color(0xFF27272A), borderRadius: BorderRadius.circular(4)),
                                                    child: Text(p.itemGroup, style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              Text('Code: ${p.itemCode} | Valuation Rate: ${taka(p.valuationRate)}',
                                                  style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                                              if (p.description.isNotEmpty) ...[
                                                const SizedBox(height: 2),
                                                Text(p.description, maxLines: 1, overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 11, color: Color(0xFF71717A))),
                                              ],
                                            ],
                                          ),
                                        ),
                                        Column(
                                          crossAxisAlignment: CrossAxisAlignment.end,
                                          children: [
                                            Text('${p.stockQty.toStringAsFixed(0)} units',
                                                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFF59E0B))),
                                            const SizedBox(height: 6),
                                            ElevatedButton.icon(
                                              onPressed: () => _openAllocateDialog(p),
                                              icon: const Icon(Icons.tune, size: 14, color: Colors.black),
                                              label: Text(context.loc.allocateVariants, style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)),
                                              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFF59E0B)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
              ),

              const SizedBox(height: 12),
              const Divider(color: Color(0xFF27272A)),
              const SizedBox(height: 8),

              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.close.toUpperCase(), style: TextStyle(color: Colors.grey))),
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
// ALLOCATE VARIANTS DIALOG (NATIVE ERPNEXT REPACK WORKFLOW)
// =========================================================================
class _AllocateVariantsDialog extends StatefulWidget {
  final PosApiService apiService;
  final PendingProduct pendingProduct;
  final VoidCallback onSuccess;

  /// Convert a real product into others (a saree cut into two 1-pieces): uses [_srcQty] of it, cost shared.
  final bool convert;

  const _AllocateVariantsDialog({
    required this.apiService,
    required this.pendingProduct,
    required this.onSuccess,
    this.convert = false,
  });

  @override
  State<_AllocateVariantsDialog> createState() => _AllocateVariantsDialogState();
}

class _AllocationRowData {
  String size;
  final TextEditingController colourCtrl;
  String quality;
  final TextEditingController qtyCtrl;
  final TextEditingController sellingPriceCtrl;
  final TextEditingController buyingPriceCtrl;

  _AllocationRowData({
    this.size = 'Medium',
    String colour = 'Red',
    this.quality = 'Standard',
    String qty = '1',
    String sellingPrice = '1200',
    String buyingPrice = '750',
  })  : colourCtrl = TextEditingController(text: colour),
        qtyCtrl = TextEditingController(text: qty),
        sellingPriceCtrl = TextEditingController(text: sellingPrice),
        buyingPriceCtrl = TextEditingController(text: buyingPrice);

  double get qty => double.tryParse(qtyCtrl.text.trim()) ?? 0.0;
  double get sellingPrice => double.tryParse(sellingPriceCtrl.text.trim()) ?? 0.0;
  double get buyingPrice => double.tryParse(buyingPriceCtrl.text.trim()) ?? 0.0;

  void dispose() {
    colourCtrl.dispose();
    qtyCtrl.dispose();
    sellingPriceCtrl.dispose();
    buyingPriceCtrl.dispose();
  }
}

class _AllocateVariantsDialogState extends State<_AllocateVariantsDialog> {
  final _formKey = GlobalKey<FormState>();
  final _templateNameCtrl = TextEditingController();
  final _srcQtyCtrl = TextEditingController(text: '1'), _reasonCtrl = TextEditingController();
  double get _srcQty => widget.convert ? (double.tryParse(_srcQtyCtrl.text.trim()) ?? 0) : _totalAllocatedQty;
  double get _unitCost => _totalAllocatedQty > 0 ? widget.pendingProduct.valuationRate * _srcQty / _totalAllocatedQty : 0;

  List<String> _categorySizes = [];
  bool _isLoadingSizes = true;
  bool _isSubmitting = false;
  String? _submitError; // shown inside the dialog: a SnackBar would sit behind it, unreadable

  final List<_AllocationRowData> _allocations = [];

  final List<String> _standardColours = [
    'Red',
    'Blue',
    'Black',
    'White',
    'Green',
    'Yellow',
    'Pink',
    'Maroon',
    'Navy',
  ];

  final List<String> _standardQualities = [
    'Standard',
    'Premium',
    'Luxury',
  ];

  @override
  void initState() {
    super.initState();
    String prodName = widget.pendingProduct.itemName;
    if (prodName.startsWith('Pending ')) {
      prodName = prodName.replaceFirst('Pending ', '');
    }
    // Converting: the new product needs its own name; pre-filling the saree's family name put it inside that family.
    _templateNameCtrl.text = widget.convert ? '' : prodName;
    _category = widget.pendingProduct.itemGroup;
    widget.apiService.getItemGroups().then((g) {
      if (mounted) setState(() => _groups = {...g, _category}.toList()..sort());
    }).catchError((_) {});
    _loadSizesAndInit();
  }

  late String _category;
  List<String> _groups = [];

  /// Logged under the wrong category (a "saree" that is really 3-piece material): pick the right one; sizes follow it.
  Future<void> _changeCategory(String g) async {
    setState(() => _category = g);
    try {
      final res = await widget.apiService.getCategorySizes(g);
      final sizes = (res['sizes'] as List<dynamic>? ?? [])
          .map((s) => s is Map ? (s['value']?.toString() ?? '') : s.toString())
          .where((s) => s.isNotEmpty)
          .toList();
      if (!mounted || sizes.isEmpty) return;
      setState(() {
        _categorySizes = sizes;
        for (final a in _allocations) {
          if (!sizes.contains(a.size)) a.size = sizes.first;
        }
      });
    } catch (_) {}
  }

  Future<void> _loadSizesAndInit() async {
    try {
      final res = await widget.apiService.getCategorySizes(widget.pendingProduct.itemGroup);
      final rawSizes = res['sizes'] as List<dynamic>? ?? [];
      final sizesList = rawSizes
          .map((s) => s is Map ? (s['value']?.toString() ?? '') : s.toString())
          .where((s) => s.isNotEmpty)
          .toList();

      if (mounted) {
        setState(() {
          _categorySizes = sizesList.isNotEmpty ? sizesList : ['Small', 'Medium', 'Large', 'Extra Large', 'Free Size'];
          _isLoadingSizes = false;

          final defaultSize = _categorySizes.isNotEmpty ? _categorySizes.first : 'Free Size';
          final defaultQty = (widget.pendingProduct.stockQty / 2).clamp(1.0, widget.pendingProduct.stockQty).toStringAsFixed(0);

          _allocations.add(_AllocationRowData(
            size: defaultSize,
            colour: 'Red',
            quality: 'Standard',
            qty: defaultQty,
            buyingPrice: widget.pendingProduct.valuationRate.toStringAsFixed(0),
            sellingPrice: (widget.pendingProduct.valuationRate * 1.5).toStringAsFixed(0),
          ));
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _categorySizes = ['Small', 'Medium', 'Large', 'Extra Large', 'Free Size'];
          _isLoadingSizes = false;
          _allocations.add(_AllocationRowData(
            size: 'Medium',
            colour: 'Red',
            quality: 'Standard',
            qty: widget.pendingProduct.stockQty.toStringAsFixed(0),
            buyingPrice: widget.pendingProduct.valuationRate.toStringAsFixed(0),
            sellingPrice: (widget.pendingProduct.valuationRate * 1.5).toStringAsFixed(0),
          ));
        });
      }
    }
  }

  @override
  void dispose() {
    _templateNameCtrl.dispose();
    _srcQtyCtrl.dispose();
    _reasonCtrl.dispose();
    for (final a in _allocations) {
      a.dispose();
    }
    super.dispose();
  }

  double get _totalAllocatedQty => _allocations.fold(0.0, (sum, a) => sum + a.qty);
  double get _remainingStock => widget.pendingProduct.stockQty - _srcQty;

  Future<void> _submitAllocation() async {
    if (!_formKey.currentState!.validate()) return;

    if (_allocations.isEmpty) return setState(() => _submitError = 'At least one variant allocation is required.');

    if (_totalAllocatedQty <= 0) return setState(() => _submitError = 'Total allocated quantity must be greater than zero.');

    if (widget.convert && _srcQty <= 0) return setState(() => _submitError = 'How many to use must be at least 1.');
    final family = widget.pendingProduct.itemName.split(' - ').first.trim().toLowerCase();
    if (widget.convert && (_templateNameCtrl.text.trim().isEmpty || _templateNameCtrl.text.trim().toLowerCase() == family)) {
      return setState(() => _submitError = 'Give the new product its own name (not "${widget.pendingProduct.itemName.split(' - ').first}"), e.g. "Jamdani 3 Piece".');
    }
    if (_remainingStock < 0) {
      return setState(() => _submitError =
          'Cannot use ${_srcQty.toStringAsFixed(0)}; only ${widget.pendingProduct.stockQty.toStringAsFixed(0)} in stock.');
    }

    setState(() => (_isSubmitting = true, _submitError = null));

    try {
      final allocationsPayload = _allocations.map((a) => {
            'size': a.size,
            'colour': a.colourCtrl.text.trim().isEmpty ? 'Standard' : a.colourCtrl.text.trim(),
            'quality': a.quality,
            'qty': a.qty,
            'selling_price': a.sellingPrice,
            if (!widget.convert) 'buying_price': a.buyingPrice, // convert: the server shares the real cost
          }).toList();

      await widget.apiService.allocatePendingProduct(
        pendingItemCode: widget.pendingProduct.itemCode,
        templateName: _templateNameCtrl.text.trim(),
        allocations: allocationsPayload,
        itemGroup: _category != widget.pendingProduct.itemGroup ? _category : null,
        convertQty: widget.convert ? _srcQty : null,
        reason: _reasonCtrl.text.trim().isEmpty ? null : _reasonCtrl.text.trim(),
      );

      if (mounted) {
        Navigator.pop(context);
        widget.onSuccess();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(widget.convert
                ? 'Converted. The new products are in the Barcode tab, ready for their stickers.'
                : 'Successfully allocated $_totalAllocatedQty items into concrete variants!'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        // Nothing was saved (the server rolls the whole allocation back): fix the rows and confirm again.
        setState(() => (_isSubmitting = false, _submitError = '${e.toString().replaceAll('Exception: ', '')}\nNothing was saved — fix the rows above and press Confirm again.'));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.convert ? 'Convert product' : context.loc.completeDetailsAllocate,
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                        Text(
                            widget.convert
                                ? '${widget.pendingProduct.itemName} · ${widget.pendingProduct.stockQty.toStringAsFixed(0)} in stock · bought for ৳${widget.pendingProduct.valuationRate.toStringAsFixed(0)} each'
                                : 'Pending Item: ${widget.pendingProduct.itemCode} | Total In-Stock: ${widget.pendingProduct.stockQty} units',
                            style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                      ],
                    )),
                    IconButton(icon: const Icon(Icons.close, color: Colors.grey), onPressed: () => Navigator.pop(context)),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(color: Color(0xFF27272A)),
                const SizedBox(height: 10),

                Expanded(
                  child: _isLoadingSizes
                      ? const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))
                      : ListView(
                          children: [
                            if (widget.convert) ...[
                              Row(children: [
                                SizedBox(
                                  width: 200,
                                  child: TextFormField(
                                    key: const ValueKey('convert_src_qty'),
                                    controller: _srcQtyCtrl,
                                    keyboardType: TextInputType.number,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: const InputDecoration(labelText: 'How many of this to use', filled: true, fillColor: Color(0xFF141417)),
                                    onChanged: (_) => setState(() {}),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: TextFormField(
                                    key: const ValueKey('convert_reason'),
                                    controller: _reasonCtrl,
                                    style: const TextStyle(color: Colors.white, fontSize: 13),
                                    decoration: const InputDecoration(labelText: 'Why (optional), e.g. cut into two 1-pieces', filled: true, fillColor: Color(0xFF141417)),
                                  ),
                                ),
                              ]),
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: Text('Turn it into the products below. Name them, pick their category, and add one row per colour/size.',
                                    style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                              ),
                            ],
                            // Product Family / Template Name
                            TextFormField(
                              key: const ValueKey('alloc_product_name'),
                              controller: _templateNameCtrl,
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              decoration: InputDecoration(
                                labelText: context.loc.productNameGarmentFamilyRequired,
                                labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                hintText: 'e.g. Cotton Lawn Three Piece (Floral)',
                                filled: true,
                                fillColor: const Color(0xFF141417),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                              ),
                              validator: (val) => val == null || val.trim().isEmpty ? 'Product name is required' : null,
                            ),
                            const SizedBox(height: 12),
                            DropdownButtonFormField<String>(
                              key: const ValueKey('allocate_category'),
                              initialValue: _category,
                              isExpanded: true,
                              dropdownColor: const Color(0xFF27272A),
                              style: const TextStyle(color: Colors.white, fontSize: 13),
                              decoration: InputDecoration(
                                labelText: 'Category (change it if this was logged wrongly)',
                                labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                                filled: true,
                                fillColor: const Color(0xFF141417),
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
                              ),
                              items: [for (final g in (_groups.isEmpty ? [_category] : _groups)) DropdownMenuItem(value: g, child: Text(g))],
                              onChanged: (g) {
                                if (g != null && g != _category) _changeCategory(g);
                              },
                            ),
                            const SizedBox(height: 16),

                            // Allocation Rows Header
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(child: Text(context.loc.variantBreakdown,
                                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white))),
                                TextButton.icon(
                                  onPressed: () {
                                    setState(() {
                                      final defSize = _categorySizes.isNotEmpty ? _categorySizes.first : 'Free Size';
                                      _allocations.add(_AllocationRowData(
                                        size: defSize,
                                        colour: 'Blue',
                                        quality: 'Standard',
                                        qty: '1',
                                        buyingPrice: widget.pendingProduct.valuationRate.toStringAsFixed(0),
                                        sellingPrice: (widget.pendingProduct.valuationRate * 1.5).toStringAsFixed(0),
                                      ));
                                    });
                                  },
                                  icon: const Icon(Icons.add, size: 14, color: Color(0xFF10B981)),
                                  label: Text(context.loc.addVariant, style: TextStyle(color: Color(0xFF10B981), fontSize: 12)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),

                            // Rows
                            ..._allocations.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final a = entry.value;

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
                                    // Size Dropdown
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        isExpanded: true,
                                        initialValue: _categorySizes.contains(a.size) ? a.size : (_categorySizes.isNotEmpty ? _categorySizes.first : null),
                                        dropdownColor: const Color(0xFF27272A),
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                        decoration: InputDecoration(
                                          labelText: 'Size',
                                          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                                          filled: true,
                                          fillColor: const Color(0xFF1F1F23),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                        ),
                                        items: _categorySizes
                                            .map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12))))
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) setState(() => a.size = val);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),

                                    // Colour (Editable Autocomplete)
                                    Expanded(
                                      flex: 2,
                                      child: Autocomplete<String>(
                                        initialValue: TextEditingValue(text: a.colourCtrl.text),
                                        optionsBuilder: (textVal) {
                                          if (textVal.text.isEmpty) return _standardColours;
                                          return _standardColours.where((c) => c.toLowerCase().contains(textVal.text.toLowerCase()));
                                        },
                                        onSelected: (val) => a.colourCtrl.text = val,
                                        fieldViewBuilder: (ctx, textEditingCtrl, focusNode, onFieldSubmitted) {
                                          textEditingCtrl.addListener(() => a.colourCtrl.text = textEditingCtrl.text);
                                          return TextFormField(
                                            controller: textEditingCtrl,
                                            focusNode: focusNode,
                                            style: const TextStyle(color: Colors.white, fontSize: 12),
                                            decoration: InputDecoration(
                                              labelText: 'Colour',
                                              labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                                              filled: true,
                                              fillColor: const Color(0xFF1F1F23),
                                              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),

                                    // Quality
                                    Expanded(
                                      flex: 2,
                                      child: DropdownButtonFormField<String>(
                                        initialValue: a.quality,
                                        dropdownColor: const Color(0xFF27272A),
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                        decoration: InputDecoration(
                                          labelText: 'Quality',
                                          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                                          filled: true,
                                          fillColor: const Color(0xFF1F1F23),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                        ),
                                        items: _standardQualities
                                            .map((q) => DropdownMenuItem(value: q, child: Text(q, style: const TextStyle(fontSize: 12))))
                                            .toList(),
                                        onChanged: (val) {
                                          if (val != null) setState(() => a.quality = val);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),

                                    // Qty
                                    SizedBox(
                                      width: 65,
                                      child: TextFormField(
                                        controller: a.qtyCtrl,
                                        keyboardType: TextInputType.number,
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                        decoration: InputDecoration(
                                          labelText: 'Qty',
                                          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                                          filled: true,
                                          fillColor: const Color(0xFF1F1F23),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                        ),
                                        onChanged: (_) => setState(() {}),
                                      ),
                                    ),
                                    const SizedBox(width: 8),

                                    // Selling Price
                                    SizedBox(
                                      width: 90,
                                      child: TextFormField(
                                        controller: a.sellingPriceCtrl,
                                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                        style: const TextStyle(color: Colors.white, fontSize: 12),
                                        decoration: InputDecoration(
                                          labelText: 'Sell ৳',
                                          labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11),
                                          filled: true,
                                          fillColor: const Color(0xFF1F1F23),
                                          contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),

                                    if (_allocations.length > 1)
                                      IconButton(
                                        icon: const Icon(Icons.close, size: 16, color: Colors.grey),
                                        onPressed: () => setState(() => _allocations.removeAt(idx)),
                                      ),
                                  ],
                                ),
                              );
                            }),
                            const SizedBox(height: 12),

                            // Allocation Summary Banner
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFF141417),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: _remainingStock >= 0 ? const Color(0xFF10B981) : const Color(0xFFF43F5E)),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Flexible(
                                    child: Text(
                                        widget.convert
                                            ? 'Uses ${_srcQty.toStringAsFixed(0)} → ${_totalAllocatedQty.toStringAsFixed(0)} new pieces · cost ৳${_unitCost.toStringAsFixed(0)} each'
                                            : 'Allocated: ${_totalAllocatedQty.toStringAsFixed(0)} / ${widget.pendingProduct.stockQty.toStringAsFixed(0)} units',
                                        key: const ValueKey('alloc_summary'),
                                        style: const TextStyle(fontSize: 12, color: Colors.white, fontFeatures: [FontFeature.tabularFigures()])),
                                  ),
                                  Text(
                                    widget.convert && _remainingStock >= 0
                                        ? '${_remainingStock.toStringAsFixed(0)} left of this product'
                                        : _remainingStock == 0
                                        ? 'All stock will be allocated'
                                        : _remainingStock > 0
                                            ? '${_remainingStock.toStringAsFixed(0)} units will remain pending'
                                            : 'Exceeds stock by ${(-_remainingStock).toStringAsFixed(0)} units!',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: _remainingStock >= 0 ? const Color(0xFF10B981) : const Color(0xFFF43F5E),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                ),

                if (_submitError != null)
                  Container(
                    key: const ValueKey('alloc_error'),
                    width: double.infinity,
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0x26F43F5E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFF43F5E)),
                    ),
                    child: SelectableText(_submitError!, style: const TextStyle(color: Color(0xFFFDA4AF), fontSize: 13)),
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
                      onPressed: (_isSubmitting || _remainingStock < 0) ? null : _submitAllocation,
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
                      child: _isSubmitting
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : Text(widget.convert ? 'Convert' : context.loc.confirmAllocation, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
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

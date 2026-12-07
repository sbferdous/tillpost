import 'package:flutter/foundation.dart';
import '../models/cart_item.dart';
import '../models/cashier_model.dart';
import '../models/customer_model.dart';
import '../models/item_model.dart';

/// A held customer: everything the cashier would lose by serving someone else meanwhile.
class CartTab {
  final List<CartItem> items;
  final double discountAmount;
  final double discountPercentage;
  final bool isPercentageDiscount;
  final CustomerModel? customer;
  final String lookupText;
  final String paymentMode;

  const CartTab({
    this.items = const [],
    this.discountAmount = 0.0,
    this.discountPercentage = 0.0,
    this.isPercentageDiscount = false,
    this.customer,
    this.lookupText = '',
    this.paymentMode = 'Cash',
  });
}

class CartController extends ChangeNotifier {
  static const maxTabs = 3;

  /// Snapshots per tab. The active tab's live state is in the fields below; its slot is stale.
  final List<CartTab> _tabs = [const CartTab()];
  int _activeTab = 0;

  /// Customer lookup box text and tender mode, kept so a held tab restores them.
  /// The POS screen writes these before switching tabs.
  String lookupText = '';
  String paymentMode = 'Cash';

  final List<CartItem> _items = [];
  double _discountAmount = 0.0;
  double _discountPercentage = 0.0;
  bool _isPercentageDiscount = false;
  CustomerModel? _customer;
  CashierModel? _selectedCashier;

  List<CartItem> get items => List.unmodifiable(_items);

  int get itemCount => _items.length;

  int get totalUnits => _items.fold<int>(0, (sum, item) => sum + item.qty);

  double get subtotal =>
      _items.fold<double>(0.0, (sum, item) => sum + item.lineTotal);

  double get discountAmount => _isPercentageDiscount
      ? (subtotal * (_discountPercentage / 100.0))
      : _discountAmount;

  double get discountPercentage => _discountPercentage;

  /// What the cart cost the shop (pieces with no buying price count as 0).
  double get costTotal => _items.fold<double>(0.0, (sum, i) => sum + i.item.buyingPrice * i.qty);

  bool get isPercentageDiscount => _isPercentageDiscount;

  /// Per-product VAT, charged on each line after its share of the bill discount (the shop server does the same).
  double get vatAmount {
    final sub = subtotal;
    if (sub <= 0) return 0.0;
    final keep = (1 - discountAmount / sub).clamp(0.0, 1.0);
    return _items.fold<double>(0.0, (s, i) => s + i.lineTotal * keep * i.item.vatRate / 100);
  }

  /// Rounded to whole taka when VAT applies, as the server rounds its total.
  double get totalPayable {
    final net = (subtotal - discountAmount).clamp(0.0, double.infinity);
    final vat = vatAmount;
    return vat > 0 ? (net + vat).roundToDouble() : net;
  }

  CustomerModel? get customer => _customer;

  CashierModel? get selectedCashier => _selectedCashier;

  bool get isEmpty => _items.isEmpty;

  bool get isNotEmpty => _items.isNotEmpty;

  int get tabCount => _tabs.length;
  int get activeTab => _activeTab;

  /// True when another tab still holds a cart or customer (used to guard environment switches).
  bool get hasHeldTabs {
    for (var i = 0; i < _tabs.length; i++) {
      if (i != _activeTab && (_tabs[i].items.isNotEmpty || _tabs[i].customer != null)) return true;
    }
    return false;
  }

  /// Snapshot of tab [i]; for the active tab this reflects live state.
  CartTab tabAt(int i) => i == _activeTab ? _snapshot() : _tabs[i];

  CartTab _snapshot() => CartTab(
        items: List.of(_items),
        discountAmount: _discountAmount,
        discountPercentage: _discountPercentage,
        isPercentageDiscount: _isPercentageDiscount,
        customer: _customer,
        lookupText: lookupText,
        paymentMode: paymentMode,
      );

  void _restore(CartTab t) {
    _items
      ..clear()
      ..addAll(t.items);
    _discountAmount = t.discountAmount;
    _discountPercentage = t.discountPercentage;
    _isPercentageDiscount = t.isPercentageDiscount;
    _customer = t.customer;
    lookupText = t.lookupText;
    paymentMode = t.paymentMode;
  }

  void switchTab(int i) {
    if (i == _activeTab || i < 0 || i >= _tabs.length) return;
    _tabs[_activeTab] = _snapshot();
    _activeTab = i;
    _restore(_tabs[i]);
    notifyListeners();
  }

  /// Holds the current customer and opens an empty tab. Returns false when all tabs are in use.
  bool holdAndNewTab() {
    if (_tabs.length >= maxTabs) return false;
    _tabs[_activeTab] = _snapshot();
    _tabs.add(const CartTab());
    _activeTab = _tabs.length - 1;
    _restore(const CartTab());
    notifyListeners();
    return true;
  }

  /// Drops every tab, held ones included (environment switch / logout).
  void discardAllTabs() {
    _tabs
      ..clear()
      ..add(const CartTab());
    _activeTab = 0;
    _restore(const CartTab());
    notifyListeners();
  }

  void setSelectedCashier(CashierModel? cashier) {
    _selectedCashier = cashier;
    notifyListeners();
  }

  void addItem(ItemModel item) {
    addItemWithQty(item, 1);
  }

  /// Every piece sticker in the cart (sent with the sale, so those pieces are marked sold).
  List<String> get pieces => [for (final ci in _items) ...ci.pieces];

  bool hasPiece(String pieceNo) => _items.any((ci) => ci.pieces.contains(pieceNo));

  void addItemWithQty(ItemModel item, int qty) {
    if (qty <= 0) return;
    final piece = item.pieceNo;
    final index = _items.indexWhere((ci) => ci.item.itemCode == item.itemCode);
    if (index >= 0) {
      final existing = _items[index];
      _items[index] = existing.copyWith(qty: existing.qty + qty, pieces: [...existing.pieces, ?piece]);
    } else {
      _items.add(CartItem(item: item, qty: qty, pieces: [?piece]));
    }
    notifyListeners();
  }

  void updateQuantity(String itemCode, int qty) {
    final index = _items.indexWhere((ci) => ci.item.itemCode == itemCode);
    if (index < 0) return;

    if (qty <= 0) {
      _items.removeAt(index);
    } else {
      final ci = _items[index];
      _items[index] = ci.copyWith(qty: qty, pieces: ci.pieces.take(qty).toList());
    }
    notifyListeners();
  }

  void removeItem(String itemCode) {
    final index = _items.indexWhere((ci) => ci.item.itemCode == itemCode);
    if (index >= 0) {
      _items.removeAt(index);
      notifyListeners();
    }
  }

  void setDiscount(double discount) {
    _isPercentageDiscount = false;
    _discountPercentage = 0.0;
    _discountAmount = discount.clamp(0.0, subtotal);
    notifyListeners();
  }

  void setPercentageDiscount(double percentage) {
    _isPercentageDiscount = true;
    _discountPercentage = percentage.clamp(0.0, 100.0);
    _discountAmount = subtotal * (_discountPercentage / 100.0);
    notifyListeners();
  }

  void setCustomer(CustomerModel? customer) {
    _customer = customer;
    notifyListeners();
  }

  void clear() {
    bool changed = false;
    if (_items.isNotEmpty) {
      _items.clear();
      changed = true;
    }
    if (_discountAmount != 0.0 || _discountPercentage != 0.0) {
      _discountAmount = 0.0;
      _discountPercentage = 0.0;
      _isPercentageDiscount = false;
      changed = true;
    }
    if (changed) {
      notifyListeners();
    }
  }

  /// Called after a completed sale: closes the active tab and resumes a held one, if any.
  void resetSale() {
    if (_tabs.length > 1) {
      _tabs.removeAt(_activeTab);
      _activeTab = _activeTab.clamp(0, _tabs.length - 1);
      _restore(_tabs[_activeTab]);
    } else {
      _restore(const CartTab());
    }
    notifyListeners();
  }
}

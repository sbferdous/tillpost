import 'package:flutter/material.dart';
import '../models/stock_model.dart';
import '../services/pos_api_service.dart';
import '../utils/bd_amount_format.dart';

class StockScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  const StockScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
  });

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  String _selectedWarehouse = 'All';
  List<String> _warehouses = ['All'];

  // Balances
  bool _isLoadingBalances = false;
  String? _balanceError;
  List<StockBalanceItem> _balances = [];
  int _balanceTotalCount = 0;

  // Ledger
  bool _isLoadingLedger = false;
  String? _ledgerError;
  List<StockLedgerItem> _ledgerEntries = [];
  int _ledgerTotalCount = 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadWarehouses();
    _loadBalances();
    _loadLedger();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadWarehouses() async {
    try {
      final list = await widget.apiService.getWarehouses();
      if (mounted) {
        setState(() {
          _warehouses = ['All', ...list];
        });
      }
    } catch (_) {}
  }

  Future<void> _loadBalances() async {
    setState(() {
      _isLoadingBalances = true;
      _balanceError = null;
    });

    try {
      final res = await widget.apiService.getStockBalance(
        search: _searchController.text.trim(),
        warehouse: _selectedWarehouse,
        pageLength: 50,
      );
      if (mounted) {
        setState(() {
          _balances = res['balances'] as List<StockBalanceItem>;
          _balanceTotalCount = res['total_count'] as int;
          _isLoadingBalances = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _balanceError = e.toString().replaceAll('Exception: ', '');
          _isLoadingBalances = false;
        });
      }
    }
  }

  Future<void> _loadLedger() async {
    setState(() {
      _isLoadingLedger = true;
      _ledgerError = null;
    });

    try {
      final res = await widget.apiService.getStockLedger(
        warehouse: _selectedWarehouse != 'All' ? _selectedWarehouse : null,
        pageLength: 50,
      );
      if (mounted) {
        setState(() {
          _ledgerEntries = res['entries'] as List<StockLedgerItem>;
          _ledgerTotalCount = res['total_count'] as int;
          _isLoadingLedger = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _ledgerError = e.toString().replaceAll('Exception: ', '');
          _isLoadingLedger = false;
        });
      }
    }
  }

  void _onFilterChanged() {
    _loadBalances();
    _loadLedger();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          _buildFilterBar(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildBalancesTab(),
                _buildLedgerTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      decoration: const BoxDecoration(
        color: Color(0xFF141417),
        border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              const Icon(Icons.warehouse, color: Color(0xFFE11D48), size: 24),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Stock & Inventory', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text('Perpetual inventory tracked in ERPNext', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                ],
              ),
            ],
          ),
          if (widget.onReturnHome != null)
            ElevatedButton.icon(
              onPressed: widget.onReturnHome,
              icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
              label: const Text('Return to POS [Home]', style: TextStyle(color: Colors.white, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF1F1F23),
                side: const BorderSide(color: Color(0xFF27272A)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFilterBar() {
    return Container(
      color: const Color(0xFF141417),
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      child: Row(
        children: [
          TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: const Color(0xFFE11D48),
            unselectedLabelColor: const Color(0xFFA1A1AA),
            indicatorColor: const Color(0xFFE11D48),
            tabs: [
              Tab(text: 'Current Stock Balance ($_balanceTotalCount)'),
              Tab(text: 'Stock Movement Ledger ($_ledgerTotalCount)'),
            ],
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      width: 180,
                      height: 36,
                      child: TextField(
                        controller: _searchController,
                        style: const TextStyle(fontSize: 12, color: Colors.white),
                        decoration: InputDecoration(
                          hintText: 'Search item or warehouse...',
                          hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
                          prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFFA1A1AA)),
                          filled: true,
                          fillColor: const Color(0xFF1F1F23),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none),
                        ),
                        onSubmitted: (_) => _onFilterChanged(),
                      ),
                    ),
                    const SizedBox(width: 10),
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
                              _onFilterChanged();
                            }
                          },
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 18, color: Color(0xFFA1A1AA)),
                      tooltip: 'Refresh',
                      onPressed: _onFilterChanged,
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

  Widget _buildBalancesTab() {
    if (_isLoadingBalances) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_balanceError != null) {
      return Center(child: Text(_balanceError!, style: const TextStyle(color: Color(0xFFF43F5E))));
    }
    if (_balances.isEmpty) {
      return const Center(child: Text('No stock balance records found.', style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    return ListView.separated(
      padding: const EdgeInsets.all(24),
      itemCount: _balances.length,
      separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
      itemBuilder: (ctx, idx) {
        final b = _balances[idx];
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(b.itemName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                    const SizedBox(height: 2),
                    Text('${b.itemCode} • ${b.itemGroup}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(b.warehouse, style: const TextStyle(fontSize: 13, color: Color(0xFFD4D4D8))),
              ),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${b.actualQty.toStringAsFixed(0)} ${b.uom}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: b.actualQty > 0 ? const Color(0xFF34D399) : const Color(0xFFF43F5E),
                      ),
                    ),
                    Text('Avail: ${b.availableQty.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(taka(b.stockValue), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                    Text('@ ${taka(b.valuationRate)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLedgerTab() {
    if (_isLoadingLedger) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_ledgerError != null) {
      return Center(child: Text(_ledgerError!, style: const TextStyle(color: Color(0xFFF43F5E))));
    }
    if (_ledgerEntries.isEmpty) {
      return const Center(child: Text('No stock ledger transactions found.', style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    return ListView.separated(
      padding: const EdgeInsets.all(24),
      itemCount: _ledgerEntries.length,
      separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
      itemBuilder: (ctx, idx) {
        final e = _ledgerEntries[idx];
        final isPositive = e.actualQty > 0;

        return Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.postingDate, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white)),
                    Text(e.postingTime, style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(e.itemCode, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: Colors.white)),
                    Text(e.warehouse, style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
              Expanded(
                flex: 3,
                child: Text('${e.voucherType}\n${e.voucherNo}', style: const TextStyle(fontSize: 12, color: Color(0xFFD4D4D8))),
              ),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${isPositive ? '+' : ''}${e.actualQty.toStringAsFixed(0)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: isPositive ? const Color(0xFF34D399) : const Color(0xFFF43F5E),
                      ),
                    ),
                    Text('Balance: ${e.qtyAfterTransaction.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

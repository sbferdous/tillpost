import 'package:flutter/material.dart';
import '../models/customer_model.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';
import 'login_screen.dart';
import '../utils/bd_amount_format.dart';
import '../widgets/error_bubble.dart';

class CustomerScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  const CustomerScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
  });

  @override
  State<CustomerScreen> createState() => _CustomerScreenState();
}

class _CustomerScreenState extends State<CustomerScreen> with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  String _statusFilter = 'active'; // 'active' | 'archived'
  String _classificationFilter = 'All'; // 'All', 'New', 'Regular', 'VIP', 'Inactive'
  String _sortBy = 'recent'; // 'recent', 'spending', 'dues', 'points'
  int _currentPage = 1;
  int _totalCount = 0;
  int _activeCount = 0;
  int _archivedCount = 0;
  bool _isLoading = false;
  String? _errorMessage;
  List<CustomerModel> _customers = [];
  CustomerProfile? _selectedProfile;
  bool _isLoadingProfile = false;
  late TabController _detailTabController;

  @override
  void initState() {
    super.initState();
    _detailTabController = TabController(length: 6, vsync: this);
    _loadCustomers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _detailTabController.dispose();
    super.dispose();
  }

  Future<void> _loadCustomers({int page = 1}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentPage = page;
    });

    try {
      final res = await widget.apiService.getCustomersDirectory(
        search: _searchController.text.trim(),
        status: _statusFilter,
        classification: _classificationFilter,
        sortBy: _sortBy,
        page: _currentPage,
        pageLength: 15,
      );
      if (mounted) {
        final rawList = (res['customers'] as List<dynamic>?) ?? [];
        final list = rawList
            .whereType<Map<String, dynamic>>()
            .map((e) => CustomerModel.fromJson(e))
            .toList();

        setState(() {
          _customers = list;
          _totalCount = res['total_count'] as int;
          _activeCount = res['active_count'] as int;
          _archivedCount = res['archived_count'] as int;
          _isLoading = false;
          if (_customers.isNotEmpty &&
              (_selectedProfile == null ||
                  !_customers.any((c) => c.name == _selectedProfile!.customer.name))) {
            _loadProfile(_customers.first.name);
          } else if (_customers.isEmpty) {
            _selectedProfile = null;
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString().replaceAll('Exception: ', '');
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadProfile(String customerId) async {
    if (customerId.isEmpty) return;
    setState(() => _isLoadingProfile = true);
    try {
      final profile = await widget.apiService.getCustomerDetailedProfile(customerId);
      if (mounted) {
        setState(() {
          _selectedProfile = profile;
          _isLoadingProfile = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingProfile = false);
    }
  }

  void _openAddCustomerDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _AddCustomerDialog(
        apiService: widget.apiService,
        onSuccess: () => _loadCustomers(page: 1),
      ),
    );
  }

  void _openEditCustomerDialog(CustomerModel customer) {
    showDialog(
      context: context,
      builder: (ctx) => _EditCustomerDialog(
        apiService: widget.apiService,
        customer: customer,
        onSuccess: () {
          _loadCustomers(page: _currentPage);
          _loadProfile(customer.name);
        },
      ),
    );
  }

  void _openSettingsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _LoyaltySettingsDialog(
        apiService: widget.apiService,
        onSaved: () {
          _loadCustomers(page: _currentPage);
          if (_selectedProfile != null) {
            _loadProfile(_selectedProfile!.customer.name);
          }
        },
      ),
    );
  }

  void _openAdjustPointsDialog(String customerId, String customerName) {
    showDialog(
      context: context,
      builder: (ctx) => _AdjustPointsDialog(
        apiService: widget.apiService,
        customerId: customerId,
        customerName: customerName,
        onSuccess: () {
          _loadCustomers(page: _currentPage);
          _loadProfile(customerId);
        },
      ),
    );
  }

  Future<void> _toggleArchiveCustomer(String customerId, bool currentlyDisabled) async {
    try {
      if (currentlyDisabled) {
        await widget.apiService.restoreCustomer(customerId);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF064E3B),
              content: Text('Customer "$customerId" restored to active list.'),
            ),
          );
        }
      } else {
        await widget.apiService.updateCustomerProfile(customerId: customerId, isDisabled: true);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFFB45309),
              content: Text('Customer "$customerId" safely archived. Hidden from active views.'),
            ),
          );
        }
      }
      _loadCustomers(page: _currentPage);
      _loadProfile(customerId);
    } catch (e) {
      if (mounted) {
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  Future<void> _deleteCustomer(String customerId, String customerName) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text(context.loc.deleteCustomerTooltip, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Attempt to delete customer "$customerName" ($customerId)?\n\n'
          '• If this customer has sales invoices or transactions, ERPNext will safely archive it instead.\n'
          '• If this is a demo customer record, Master Control elevation is required to permanently purge.',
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
      final res = await widget.apiService.deleteCustomer(customerId: customerId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: res['action'] == 'purged'
                ? const Color(0xFF991B1B)
                : (res['action'] == 'archived' ? const Color(0xFFB45309) : const Color(0xFF064E3B)),
            content: Text(res['message']?.toString() ?? 'Operation complete.'),
          ),
        );
        _loadCustomers(page: 1);
      }
    } catch (e) {
      if (e is PosApiException && e.statusCode == 403) {
        if (!mounted) return;
        final elevated = await MasterControlDialog.ensureMasterControl(context, widget.apiService);
        if (elevated && mounted) {
          try {
            final res = await widget.apiService.deleteCustomer(customerId: customerId);
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  backgroundColor: const Color(0xFF991B1B),
                  content: Text(res['message']?.toString() ?? 'Customer permanently purged.'),
                ),
              );
              _loadCustomers(page: 1);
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

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          _buildFilters(),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: _buildCustomerTable()),
                const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                Expanded(flex: 3, child: _buildDetailPanel()),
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
              const Icon(Icons.people, color: Color(0xFFE11D48), size: 24),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(context.loc.customerDirectory, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text(
                    isBn
                        ? '${LocalizationService().formatNumber(_totalCount)} জন গ্রাহক নিবন্ধিত'
                        : '$_totalCount registered in ERPNext',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                  ),
                ],
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.settings_outlined, color: Colors.white70),
                tooltip: isBn ? 'লয়্যালটি ও গ্রাহক সেটিংস' : 'Loyalty & CRM Settings',
                onPressed: _openSettingsDialog,
              ),
              const SizedBox(width: 8),
              if (widget.onReturnHome != null) ...[
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                  label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              ElevatedButton.icon(
                onPressed: _openAddCustomerDialog,
                icon: const Icon(Icons.person_add, size: 16, color: Colors.white),
                label: Text(context.loc.addCustomer, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFilters() {
    final isBn = LocalizationService().isBangla;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      color: const Color(0xFF141417),
      child: Row(
        children: [
          // Active vs Archived chips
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
                    if (_statusFilter != 'active') {
                      setState(() => _statusFilter = 'active');
                      _loadCustomers(page: 1);
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: _statusFilter == 'active' ? const Color(0xFF064E3B) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.check_circle_outline, size: 14, color: _statusFilter == 'active' ? const Color(0xFF34D399) : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Text(
                          isBn ? 'সক্রিয় (${LocalizationService().formatNumber(_activeCount)})' : 'Active ($_activeCount)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _statusFilter == 'active' ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () {
                    if (_statusFilter != 'archived') {
                      setState(() => _statusFilter = 'archived');
                      _loadCustomers(page: 1);
                    }
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: _statusFilter == 'archived' ? const Color(0xFF78350F) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.archive_outlined, size: 14, color: _statusFilter == 'archived' ? const Color(0xFFFBBF24) : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 6),
                        Text(
                          isBn ? 'আর্কাইভকৃত (${LocalizationService().formatNumber(_archivedCount)})' : 'Archived ($_archivedCount)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _statusFilter == 'archived' ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),

          // Classification dropdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Color(0xFF27272A)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _classificationFilter,
                dropdownColor: Color(0xFF1F1F23),
                style: TextStyle(fontSize: 12, color: Colors.white),
                items: [
                  DropdownMenuItem(value: 'All', child: Text(context.loc.allTypes)),
                  DropdownMenuItem(value: 'VIP', child: Text(context.loc.vipBadge)),
                  DropdownMenuItem(value: 'Regular', child: Text(context.loc.regular)),
                  DropdownMenuItem(value: 'New', child: Text(context.loc.newBadge)),
                  DropdownMenuItem(value: 'Inactive', child: Text(context.loc.inactive)),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _classificationFilter = val);
                    _loadCustomers(page: 1);
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Sort dropdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Color(0xFF27272A)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _sortBy,
                dropdownColor: Color(0xFF1F1F23),
                style: TextStyle(fontSize: 12, color: Colors.white),
                items: [
                  DropdownMenuItem(value: 'recent', child: Text(context.loc.sortRecent)),
                  DropdownMenuItem(value: 'spending', child: Text(context.loc.sortMostSpent)),
                  DropdownMenuItem(value: 'dues', child: Text(context.loc.sortOutstandingDues)),
                  DropdownMenuItem(value: 'points', child: Text(context.loc.sortLoyaltyPoints)),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _sortBy = val);
                    _loadCustomers(page: 1);
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Search bar
          Expanded(
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _searchController,
                style: const TextStyle(fontSize: 13, color: Colors.white),
                decoration: InputDecoration(
                  hintText: context.loc.searchCustomerHint,
                  hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                  prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFFA1A1AA)),
                  filled: true,
                  fillColor: const Color(0xFF1F1F23),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _loadCustomers(page: 1),
              ),
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFFA1A1AA)),
            tooltip: context.loc.refresh,
            onPressed: () => _loadCustomers(page: _currentPage),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomerTable() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }
    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 36),
            const SizedBox(height: 12),
            Text(_errorMessage!, style: const TextStyle(color: Color(0xFFF43F5E))),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: () => _loadCustomers(), child: Text(context.loc.retry)),
          ],
        ),
      );
    }
    if (_customers.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.people_outline, color: Color(0xFF71717A), size: 48),
            SizedBox(height: 12),
            Text(context.loc.noCustomersFound, style: TextStyle(color: Color(0xFFA1A1AA))),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: _customers.length,
      separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
      itemBuilder: (ctx, idx) {
        final c = _customers[idx];
        final isSelected = _selectedProfile?.customer.name == c.name;

        return InkWell(
          onTap: () => _loadProfile(c.name),
          child: Container(
            color: isSelected ? const Color(0xFF1F1F23) : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              c.displayName,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (c.isMember) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: const Color(0xFF064E3B),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(context.loc.memberBadge,
                                style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: Color(0xFFD1FAE5)),
                              ),
                            ),
                          ],
                          if (c.classification.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(
                                color: c.classification == 'VIP'
                                    ? const Color(0xFF78350F)
                                    : (c.classification == 'Regular'
                                        ? const Color(0xFF1E3A8A)
                                        : (c.classification == 'New'
                                            ? const Color(0xFF065F46)
                                            : const Color(0xFF374151))),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                c.classification,
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: c.classification == 'VIP'
                                      ? const Color(0xFFFDE68A)
                                      : (c.classification == 'Regular'
                                          ? const Color(0xFFBFDBFE)
                                          : (c.classification == 'New'
                                              ? const Color(0xFFA7F3D0)
                                              : const Color(0xFFD1D5DB))),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${c.mobileNo.isNotEmpty ? c.mobileNo : 'No Phone'}'
                        '${c.emailId.isNotEmpty ? ' • ${c.emailId}' : ''}',
                        style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          if (c.availablePoints > 0)
                            Text(
                              '★ ${c.availablePoints} pts (${taka(c.pointsValue)})',
                              style: const TextStyle(fontSize: 11, color: Color(0xFFFBBF24), fontWeight: FontWeight.bold),
                            ),
                          if (c.availablePoints > 0 && c.outstandingBalance > 0)
                            const Text(' • ', style: TextStyle(color: Color(0xFF71717A))),
                          if (c.outstandingBalance > 0)
                            Text(
                              'Due: ${taka(c.outstandingBalance)}',
                              style: const TextStyle(fontSize: 11, color: Color(0xFFF87171), fontWeight: FontWeight.bold),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      taka(c.totalSpent),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${c.invoiceCount} invoices',
                      style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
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

  Widget _buildDetailPanel() {
    if (_isLoadingProfile) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    final p = _selectedProfile;
    if (p == null) {
      return Center(child: Text(context.loc.selectCustomerPrompt, style: TextStyle(color: Color(0xFF71717A))));
    }

    final c = p.customer;

    return Container(
      color: const Color(0xFF141417),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header Card
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF27272A)))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              c.displayName,
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: c.isDisabled ? const Color(0xFF78350F) : const Color(0xFF064E3B),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              c.isDisabled ? 'Archived' : 'Active',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: c.isDisabled ? const Color(0xFFFBBF24) : const Color(0xFF34D399),
                              ),
                            ),
                          ),
                          if (c.isMember) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF064E3B),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(context.loc.memberBadge,
                                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFFD1FAE5)),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: c.classification == 'VIP'
                                  ? const Color(0xFF78350F)
                                  : (c.classification == 'Regular'
                                      ? const Color(0xFF1E3A8A)
                                      : const Color(0xFF374151)),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              c.classification,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: c.classification == 'VIP'
                                    ? const Color(0xFFFDE68A)
                                    : (c.classification == 'Regular'
                                        ? const Color(0xFFBFDBFE)
                                        : const Color(0xFFD1D5DB)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.stars, size: 18, color: Color(0xFFFBBF24)),
                          tooltip: context.loc.adjustLoyaltyPointsTooltip,
                          onPressed: () => _openAdjustPointsDialog(c.name, c.displayName),
                        ),
                        IconButton(
                          icon: const Icon(Icons.edit, size: 18, color: Color(0xFFE11D48)),
                          tooltip: context.loc.editProfileTooltip,
                          onPressed: () => _openEditCustomerDialog(c),
                        ),
                        IconButton(
                          icon: Icon(
                            c.isDisabled ? Icons.unarchive : Icons.archive,
                            size: 18,
                            color: c.isDisabled ? const Color(0xFF34D399) : const Color(0xFFFBBF24),
                          ),
                          tooltip: c.isDisabled ? 'Restore to Active' : 'Archive Customer',
                          onPressed: () => _toggleArchiveCustomer(c.name, c.isDisabled),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                          tooltip: context.loc.deleteCustomerTooltip,
                          onPressed: () => _deleteCustomer(c.name, c.displayName),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('ID: ${c.name}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                if (c.mobileNo.isNotEmpty)
                  Text('Mobile: ${c.mobileNo}', style: const TextStyle(fontSize: 12, color: Color(0xFF34D399), fontWeight: FontWeight.w600)),
                if (c.emailId.isNotEmpty)
                  Text('Email: ${c.emailId}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                if (c.address.isNotEmpty)
                  Text('Address: ${c.address}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
              ],
            ),
          ),

          // Tabs
          TabBar(
            controller: _detailTabController,
            isScrollable: true,
            labelColor: const Color(0xFFE11D48),
            unselectedLabelColor: const Color(0xFFA1A1AA),
            indicatorColor: const Color(0xFFE11D48),
            tabs: const [
              Tab(text: 'Overview'),
              Tab(text: 'Purchases'),
              Tab(text: 'Returns'),
              Tab(text: 'Loyalty'),
              Tab(text: 'Halkhata / Dues'),
              Tab(text: 'Preferences'),
            ],
          ),

          // Tab content
          Expanded(
            child: TabBarView(
              controller: _detailTabController,
              children: [
                _buildOverviewTab(p),
                _buildPurchasesTab(p),
                _buildReturnsTab(p),
                _buildLoyaltyTab(p),
                _buildDuesTab(p),
                _buildPreferencesTab(p),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewTab(CustomerProfile p) {
    final c = p.customer;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // KPI Grid
        Row(
          children: [
            Expanded(child: _buildKpiCard('Total Spent', taka(c.totalSpent), Icons.payments, const Color(0xFF10B981))),
            const SizedBox(width: 8),
            Expanded(child: _buildKpiCard('Invoices', '${c.invoiceCount}', Icons.receipt_long, const Color(0xFF3B82F6))),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: _buildKpiCard('Available Points', '${c.availablePoints} (${taka(c.pointsValue)})', Icons.stars, const Color(0xFFF59E0B))),
            const SizedBox(width: 8),
            Expanded(child: _buildKpiCard('Outstanding Dues', taka(c.outstandingBalance), Icons.account_balance_wallet, c.outstandingBalance > 0 ? const Color(0xFFF43F5E) : const Color(0xFF10B981))),
          ],
        ),
        const SizedBox(height: 16),
        _buildInfoRow('Average Purchase Value', taka(c.averagePurchaseValue)),
        _buildInfoRow('Last Purchase Date', c.lastPurchaseDate.isNotEmpty ? c.lastPurchaseDate : 'Never'),
        _buildInfoRow('Date of Birth', c.dob.isNotEmpty ? c.dob : 'Not provided'),
        if (c.details.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(context.loc.customerNotes, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
          const SizedBox(height: 4),
          Text(c.details, style: const TextStyle(color: Colors.white70, fontSize: 13)),
        ],
        if (p.nextExpiry != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF78350F).withOpacity(0.3),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFD97706)),
            ),
            child: Row(
              children: [
                const Icon(Icons.alarm, color: Color(0xFFFBBF24), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${p.nextExpiry!['points']} points expiring on ${p.nextExpiry!['date']} (${p.nextExpiry!['days_remaining']} days remaining).',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFFDE68A)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPurchasesTab(CustomerProfile p) {
    if (p.purchaseHistory.isEmpty) {
      return Center(child: Text(context.loc.noPurchaseInvoicesCustomer, style: TextStyle(color: Color(0xFF71717A))));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: p.purchaseHistory.length,
      separatorBuilder: (_, _) => const Divider(height: 16, color: Color(0xFF27272A)),
      itemBuilder: (ctx, i) {
        final doc = p.purchaseHistory[i];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF1F1F23),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(doc.id, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
                  Text(doc.date, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Total: ${taka(doc.total)}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  Text('Paid: ${taka(doc.paid)}', style: const TextStyle(color: Color(0xFF34D399))),
                  if (doc.outstanding > 0)
                    Text('Due: ${taka(doc.outstanding)}', style: const TextStyle(color: Color(0xFFF87171), fontWeight: FontWeight.bold))
                  else
                    Text(context.loc.fullyPaid, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                ],
              ),
              if (doc.items.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Divider(height: 8, color: Color(0xFF27272A)),
                ...doc.items.map((it) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text('${it.itemName} (${it.itemCode})', style: const TextStyle(fontSize: 12, color: Colors.white70), overflow: TextOverflow.ellipsis)),
                      Text('${it.qty.toStringAsFixed(0)} × ${taka(it.rate)} = ${taka(it.amount)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                    ],
                  ),
                )),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildReturnsTab(CustomerProfile p) {
    if (p.returnsAndExchanges.isEmpty) {
      return Center(child: Text(context.loc.noReturnsRecorded, style: TextStyle(color: Color(0xFF71717A))));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: p.returnsAndExchanges.length,
      separatorBuilder: (_, _) => const Divider(height: 16, color: Color(0xFF27272A)),
      itemBuilder: (ctx, i) {
        final doc = p.returnsAndExchanges[i];
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF1F1F23),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(doc.id, style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFF87171), fontSize: 13)),
                  Text(doc.date, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                ],
              ),
              if (doc.returnAgainst != null)
                Text('Returned against: ${doc.returnAgainst}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
              const SizedBox(height: 6),
              Text('Total Refunded: ${taka(doc.total.abs())}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              if (doc.items.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Divider(height: 8, color: Color(0xFF27272A)),
                ...doc.items.map((it) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text('${it.itemName} (${it.itemCode})', style: const TextStyle(fontSize: 12, color: Colors.white70), overflow: TextOverflow.ellipsis)),
                      Text('${it.qty.abs().toStringAsFixed(0)} × ${taka(it.rate)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                    ],
                  ),
                )),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildLoyaltyTab(CustomerProfile p) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          color: const Color(0xFF1A1A1A),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Balance: ${p.customer.availablePoints} points', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFFBBF24), fontSize: 14)),
                  Text('Redemption value: ${taka(p.customer.pointsValue)}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () => _openAdjustPointsDialog(p.customer.name, p.customer.displayName),
                icon: const Icon(Icons.add, size: 14, color: Colors.white),
                label: Text(context.loc.adjustPoints, style: TextStyle(color: Colors.white, fontSize: 12)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1E3A8A)),
              ),
            ],
          ),
        ),
        Expanded(
          child: p.loyaltyLedger.isEmpty
              ? Center(child: Text(context.loc.noLoyaltyTransactions, style: TextStyle(color: Color(0xFF71717A))))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: p.loyaltyLedger.length,
                  separatorBuilder: (_, _) => const Divider(height: 12, color: Color(0xFF27272A)),
                  itemBuilder: (ctx, i) {
                    final entry = p.loyaltyLedger[i];
                    final isPositive = entry.points > 0;
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1F23),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isPositive ? Icons.add_circle_outline : Icons.remove_circle_outline,
                            size: 18,
                            color: isPositive ? const Color(0xFF34D399) : const Color(0xFFF43F5E),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(entry.transactionType, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.white)),
                                    Text(
                                      '${isPositive ? '+' : ''}${entry.points} pts',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                        color: isPositive ? const Color(0xFF34D399) : const Color(0xFFF43F5E),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${entry.postingDate}'
                                  '${entry.invoice != null ? ' • Ref: ${entry.invoice}' : ''}'
                                  '${entry.reason.isNotEmpty ? ' • ${entry.reason}' : ''}',
                                  style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildDuesTab(CustomerProfile p) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          color: p.customer.outstandingBalance > 0 ? const Color(0xFF7F1D1D).withOpacity(0.3) : const Color(0xFF064E3B).withOpacity(0.3),
          child: Row(
            children: [
              Icon(
                p.customer.outstandingBalance > 0 ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                color: p.customer.outstandingBalance > 0 ? const Color(0xFFF43F5E) : const Color(0xFF34D399),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Outstanding Halkhata Balance: ${taka(p.customer.outstandingBalance)}',
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white),
                    ),
                    const SizedBox(height: 2),
                    Text(context.loc.halkhataArNotice,
                      style: TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: p.outstandingDues.isEmpty
              ? Center(child: Text(context.loc.noOutstandingDuesCustomer, style: TextStyle(color: Color(0xFF71717A))))
              : ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: p.outstandingDues.length,
                  separatorBuilder: (_, _) => const Divider(height: 12, color: Color(0xFF27272A)),
                  itemBuilder: (ctx, i) {
                    final due = p.outstandingDues[i];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1F23),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(due.id, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Colors.white)),
                              Text('Date: ${due.date}${due.dueDate.isNotEmpty ? ' • Due: ${due.dueDate}' : ''}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(taka(due.outstandingAmount), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFFF87171))),
                              Text('of ${taka(due.grandTotal)} total', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildPreferencesTab(CustomerProfile p) {
    return _PreferencesEditor(
      apiService: widget.apiService,
      customerId: p.customer.name,
      initialPreferences: p.customer.preferences,
      onSaved: () => _loadProfile(p.customer.name),
    );
  }

  Widget _buildKpiCard(String label, String value, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F23),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 24, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA), fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
        ],
      ),
    );
  }
}

class _PreferencesEditor extends StatefulWidget {
  final PosApiService apiService;
  final String customerId;
  final CustomerPreferences initialPreferences;
  final VoidCallback onSaved;

  const _PreferencesEditor({
    required this.apiService,
    required this.customerId,
    required this.initialPreferences,
    required this.onSaved,
  });

  @override
  State<_PreferencesEditor> createState() => _PreferencesEditorState();
}

class _PreferencesEditorState extends State<_PreferencesEditor> {
  late final TextEditingController _categoriesCtrl;
  late final TextEditingController _sizesCtrl;
  late final TextEditingController _coloursCtrl;
  late final TextEditingController _brandsCtrl;
  late final TextEditingController _fabricsCtrl;
  late final TextEditingController _notesCtrl;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.initialPreferences;
    _categoriesCtrl = TextEditingController(text: p.preferredCategories.join(', '));
    _sizesCtrl = TextEditingController(text: p.preferredSizes.join(', '));
    _coloursCtrl = TextEditingController(text: p.favouriteColours.join(', '));
    _brandsCtrl = TextEditingController(text: p.brandPreferences.join(', '));
    _fabricsCtrl = TextEditingController(text: p.fabricPreferences);
    _notesCtrl = TextEditingController(text: p.notes);
  }

  @override
  void dispose() {
    _categoriesCtrl.dispose();
    _sizesCtrl.dispose();
    _coloursCtrl.dispose();
    _brandsCtrl.dispose();
    _fabricsCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  List<String> _splitComma(String text) {
    return text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      final updatedPref = CustomerPreferences(
        preferredCategories: _splitComma(_categoriesCtrl.text),
        preferredSizes: _splitComma(_sizesCtrl.text),
        favouriteColours: _splitComma(_coloursCtrl.text),
        brandPreferences: _splitComma(_brandsCtrl.text),
        fabricPreferences: _fabricsCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
      );

      await widget.apiService.updateCustomerDetailed(
        customerId: widget.customerId,
        preferences: updatedPref.toJson(),
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF064E3B),
            content: Text('Customer preferences saved successfully.'),
          ),
        );
        widget.onSaved();
      }
    } catch (e) {
      if (mounted) {
        showErrorBubble(context, 'Error: $e');
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(context.loc.apparelPreferencesLabel,
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13),
        ),
        const SizedBox(height: 12),
        _buildTextField('Preferred Categories', 'e.g. Saree, Kurti, Three-Piece, Unstitched', _categoriesCtrl),
        const SizedBox(height: 10),
        _buildTextField('Preferred Sizes', 'e.g. M, 34C, 36, 38, Free Size', _sizesCtrl),
        const SizedBox(height: 10),
        _buildTextField('Favourite Colours', 'e.g. Pastel Pink, Mint Green, Royal Blue', _coloursCtrl),
        const SizedBox(height: 10),
        _buildTextField('Brand Preferences', 'e.g. Aarong, Yellow, Local Handloom', _brandsCtrl),
        const SizedBox(height: 10),
        _buildTextField('Fabric Preferences', 'e.g. Pure Cotton, Georgette, Silk, Linen', _fabricsCtrl),
        const SizedBox(height: 10),
        _buildTextField('Special Apparel Notes', 'e.g. Prefers light pastel shades, daughter size 32', _notesCtrl, maxLines: 2),
        const SizedBox(height: 16),
        ElevatedButton.icon(
          onPressed: _isSaving ? null : _save,
          icon: _isSaving
              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Icon(Icons.save, size: 16, color: Colors.white),
          label: Text(context.loc.saveApparelPreferences, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFE11D48),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
        ),
      ],
    );
  }

  Widget _buildTextField(String label, String hint, TextEditingController ctrl, {int maxLines = 1}) {
    return TextField(
      controller: ctrl,
      maxLines: maxLines,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
        hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 12),
        filled: true,
        fillColor: const Color(0xFF1F1F23),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
      ),
    );
  }
}

class _AddCustomerDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onSuccess;

  const _AddCustomerDialog({
    required this.apiService,
    required this.onSuccess,
  });

  @override
  State<_AddCustomerDialog> createState() => _AddCustomerDialogState();
}

class _AddCustomerDialogState extends State<_AddCustomerDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _dobCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  bool _isSubmitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _dobCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final phone = _phoneCtrl.text.trim();
    final email = _emailCtrl.text.trim();
    if (phone.isEmpty && email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('At least Mobile Phone OR Email is required for registration.'),
          backgroundColor: Colors.amber,
        ),
      );
      return;
    }

    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.createCustomerDetailed(
        name: _nameCtrl.text.trim(),
        phone: phone.isNotEmpty ? phone : null,
        email: email.isNotEmpty ? email : null,
        address: _addressCtrl.text.trim().isNotEmpty ? _addressCtrl.text.trim() : null,
        dob: _dobCtrl.text.trim().isNotEmpty ? _dobCtrl.text.trim() : null,
        notes: _notesCtrl.text.trim().isNotEmpty ? _notesCtrl.text.trim() : null,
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
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text(context.loc.addCustomer, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.customerNameRequired,
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.mobilePhone,
                    hintText: 'e.g. 01711000111',
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.emailAddress,
                    hintText: 'e.g. tasnim@example.com',
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _addressCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.addressOptional,
                    hintText: 'e.g. Dhanmondi, Dhaka',
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _dobCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.dobOptional,
                    hintText: 'YYYY-MM-DD',
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    labelText: context.loc.notesPreferencesOptional,
                    hintText: 'e.g. Prefers pastel shades',
                    labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                  ),
                ),
                const SizedBox(height: 8),
                Text(context.loc.customerRegNotice,
                  style: TextStyle(fontSize: 11, color: Color(0xFF71717A)),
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
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.loc.saveCustomer, style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _EditCustomerDialog extends StatefulWidget {
  final PosApiService apiService;
  final CustomerModel customer;
  final VoidCallback onSuccess;

  const _EditCustomerDialog({
    required this.apiService,
    required this.customer,
    required this.onSuccess,
  });

  @override
  State<_EditCustomerDialog> createState() => _EditCustomerDialogState();
}

class _EditCustomerDialogState extends State<_EditCustomerDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _emailCtrl;
  late final TextEditingController _addressCtrl;
  late final TextEditingController _dobCtrl;
  late final TextEditingController _notesCtrl;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.customer.displayName);
    _phoneCtrl = TextEditingController(text: widget.customer.mobileNo);
    _emailCtrl = TextEditingController(text: widget.customer.emailId);
    _addressCtrl = TextEditingController(text: widget.customer.address);
    _dobCtrl = TextEditingController(text: widget.customer.dob);
    _notesCtrl = TextEditingController(text: widget.customer.details);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _dobCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.updateCustomerDetailed(
        customerId: widget.customer.name,
        name: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        address: _addressCtrl.text.trim(),
        dob: _dobCtrl.text.trim(),
        notes: _notesCtrl.text.trim(),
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
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text('Edit ${widget.customer.displayName}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.customerNameRequired, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                  validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.mobilePhone, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.emailAddress, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _addressCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.addressLabel, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _dobCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.dobLabel, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notesCtrl,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(labelText: context.loc.customerDetailsNotes, labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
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
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('SAVE CHANGES', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _AdjustPointsDialog extends StatefulWidget {
  final PosApiService apiService;
  final String customerId;
  final String customerName;
  final VoidCallback onSuccess;

  const _AdjustPointsDialog({
    required this.apiService,
    required this.customerId,
    required this.customerName,
    required this.onSuccess,
  });

  @override
  State<_AdjustPointsDialog> createState() => _AdjustPointsDialogState();
}

class _AdjustPointsDialogState extends State<_AdjustPointsDialog> {
  final _pointsCtrl = TextEditingController();
  final _reasonCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _isPositive = true;
  bool _isSubmitting = false;

  @override
  void dispose() {
    _pointsCtrl.dispose();
    _reasonCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final ptsVal = int.tryParse(_pointsCtrl.text.trim()) ?? 0;
    if (ptsVal <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Points amount must be greater than zero.'), backgroundColor: Colors.amber),
      );
      return;
    }
    final reason = _reasonCtrl.text.trim();
    if (reason.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Audit reason is mandatory for manual adjustments.'), backgroundColor: Colors.amber),
      );
      return;
    }

    final pass = _passwordCtrl.text.trim();

    setState(() => _isSubmitting = true);
    try {
      final effectivePoints = _isPositive ? ptsVal : -ptsVal;
      final res = await widget.apiService.adjustLoyaltyPoints(
        customerId: widget.customerId,
        points: effectivePoints,
        reason: reason,
        masterPassword: pass.isNotEmpty ? pass : null,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(backgroundColor: const Color(0xFF064E3B), content: Text(res['message']?.toString() ?? 'Points adjusted successfully.')),
        );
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
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: Text('Adjust Points: ${widget.customerName}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: ChoiceChip(
                    label: const Text('+ Award Points'),
                    selected: _isPositive,
                    selectedColor: const Color(0xFF064E3B),
                    onSelected: (val) => setState(() => _isPositive = true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: const Text('- Deduct Points'),
                    selected: !_isPositive,
                    selectedColor: const Color(0xFF7F1D1D),
                    onSelected: (val) => setState(() => _isPositive = false),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _pointsCtrl,
              keyboardType: TextInputType.number,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: 'Points (${_isPositive ? 'Add' : 'Deduct'})',
                labelStyle: const TextStyle(color: Color(0xFFA1A1AA)),
                filled: true,
                fillColor: const Color(0xFF141417),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _reasonCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Mandatory Reason / Note *',
                hintText: 'e.g. Festival goodwill bonus or reconciliation',
                labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                filled: true,
                fillColor: Color(0xFF141417),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordCtrl,
              obscureText: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Master Password (Authorization)',
                labelStyle: TextStyle(color: Color(0xFFA1A1AA)),
                filled: true,
                fillColor: Color(0xFF141417),
              ),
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
              : const Text('CONFIRM ADJUSTMENT', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _LoyaltySettingsDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onSaved;

  const _LoyaltySettingsDialog({
    required this.apiService,
    required this.onSaved,
  });

  @override
  State<_LoyaltySettingsDialog> createState() => _LoyaltySettingsDialogState();
}

class _LoyaltySettingsDialogState extends State<_LoyaltySettingsDialog> {
  bool _isLoading = true;
  bool _isSaving = false;

  late bool _loyaltyEnabled;
  late final TextEditingController _earnSpendCtrl;
  late final TextEditingController _conversionRateCtrl;
  late final TextEditingController _minRedemptionCtrl;
  late final TextEditingController _maxPctCtrl;
  late final TextEditingController _expiryMonthsCtrl;
  late bool _neverExpire;
  late final TextEditingController _vipThresholdCtrl;
  late final TextEditingController _regularVisitsCtrl;
  late final TextEditingController _inactiveDaysCtrl;

  @override
  void initState() {
    super.initState();
    _earnSpendCtrl = TextEditingController();
    _conversionRateCtrl = TextEditingController();
    _minRedemptionCtrl = TextEditingController();
    _maxPctCtrl = TextEditingController();
    _expiryMonthsCtrl = TextEditingController();
    _vipThresholdCtrl = TextEditingController();
    _regularVisitsCtrl = TextEditingController();
    _inactiveDaysCtrl = TextEditingController();
    _fetch();
  }

  Future<void> _fetch() async {
    try {
      final s = await widget.apiService.getCustomerSettings();
      _loyaltyEnabled = s.loyaltyEnabled;
      _earnSpendCtrl.text = s.earnRateSpend.toStringAsFixed(0);
      _conversionRateCtrl.text = s.redemptionConversionRate.toString();
      _minRedemptionCtrl.text = s.minRedemptionPoints.toString();
      _maxPctCtrl.text = s.maxRedemptionPercentage.toStringAsFixed(0);
      _expiryMonthsCtrl.text = s.expiryDurationMonths.toString();
      _neverExpire = s.neverExpire;
      _vipThresholdCtrl.text = s.vipThresholdSpend.toStringAsFixed(0);
      _regularVisitsCtrl.text = s.regularThresholdVisits.toString();
      _inactiveDaysCtrl.text = s.inactiveThresholdDays.toString();
      if (mounted) setState(() => _isLoading = false);
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  void dispose() {
    _earnSpendCtrl.dispose();
    _conversionRateCtrl.dispose();
    _minRedemptionCtrl.dispose();
    _maxPctCtrl.dispose();
    _expiryMonthsCtrl.dispose();
    _vipThresholdCtrl.dispose();
    _regularVisitsCtrl.dispose();
    _inactiveDaysCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    try {
      final updated = CustomerSettings(
        loyaltyEnabled: _loyaltyEnabled,
        earnRateSpend: double.tryParse(_earnSpendCtrl.text.trim()) ?? 100.0,
        earnRatePoints: 1,
        redemptionConversionRate: double.tryParse(_conversionRateCtrl.text.trim()) ?? 0.5,
        minRedemptionPoints: int.tryParse(_minRedemptionCtrl.text.trim()) ?? 100,
        maxRedemptionPercentage: double.tryParse(_maxPctCtrl.text.trim()) ?? 50.0,
        expiryDurationMonths: int.tryParse(_expiryMonthsCtrl.text.trim()) ?? 12,
        neverExpire: _neverExpire,
        vipThresholdSpend: double.tryParse(_vipThresholdCtrl.text.trim()) ?? 15000.0,
        regularThresholdVisits: int.tryParse(_regularVisitsCtrl.text.trim()) ?? 3,
        inactiveThresholdDays: int.tryParse(_inactiveDaysCtrl.text.trim()) ?? 90,
      );

      await widget.apiService.saveCustomerSettings(updated);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(backgroundColor: Color(0xFF064E3B), content: Text('Loyalty & Customer Settings saved.')),
        );
        Navigator.pop(context);
        widget.onSaved();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        showErrorBubble(context, 'Error: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const AlertDialog(
        backgroundColor: Color(0xFF1F1F23),
        content: SizedBox(height: 100, child: Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)))),
      );
    }

    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      title: const Text('Loyalty & Customer Settings', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                title: const Text('Enable Loyalty Points Program', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                subtitle: const Text('Award and redeem points at POS', style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                value: _loyaltyEnabled,
                activeColor: const Color(0xFF10B981),
                onChanged: (val) => setState(() => _loyaltyEnabled = val),
              ),
              const Divider(color: Color(0xFF27272A)),
              const Text('Earning & Redemption Rules', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
              const SizedBox(height: 8),
              _buildField('Spend for 1 Point (৳)', _earnSpendCtrl),
              const SizedBox(height: 8),
              _buildField('Point Value in BDT (৳ per pt, e.g. 0.50)', _conversionRateCtrl),
              const SizedBox(height: 8),
              _buildField('Minimum Points to Redeem (e.g. 100)', _minRedemptionCtrl),
              const SizedBox(height: 8),
              _buildField('Max Redemption % of Bill (e.g. 50)', _maxPctCtrl),
              const Divider(color: Color(0xFF27272A)),
              const Text('Expiry Rules', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
              SwitchListTile(
                title: const Text('Never Expire Points', style: TextStyle(color: Colors.white)),
                value: _neverExpire,
                activeColor: const Color(0xFF10B981),
                onChanged: (val) => setState(() => _neverExpire = val),
              ),
              if (!_neverExpire) ...[
                const SizedBox(height: 4),
                _buildField('Expiry Duration (Months, e.g. 12)', _expiryMonthsCtrl),
              ],
              const Divider(color: Color(0xFF27272A)),
              const Text('Classification Thresholds', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13)),
              const SizedBox(height: 8),
              _buildField('VIP Spending Threshold (৳)', _vipThresholdCtrl),
              const SizedBox(height: 8),
              _buildField('Regular Customer Visits Threshold', _regularVisitsCtrl),
              const SizedBox(height: 8),
              _buildField('Inactive Customer Days Threshold', _inactiveDaysCtrl),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSaving ? null : _save,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSaving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('SAVE SETTINGS', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }

  Widget _buildField(String label, TextEditingController ctrl) {
    return TextField(
      controller: ctrl,
      keyboardType: TextInputType.number,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
        filled: true,
        fillColor: const Color(0xFF141417),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: const BorderSide(color: Color(0xFF27272A))),
      ),
    );
  }
}

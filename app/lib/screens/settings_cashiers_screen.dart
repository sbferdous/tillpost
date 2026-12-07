import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/cashier_model.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';

class SettingsCashiersScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  const SettingsCashiersScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
  });

  @override
  State<SettingsCashiersScreen> createState() => _SettingsCashiersScreenState();
}

class _SettingsCashiersScreenState extends State<SettingsCashiersScreen> {
  List<CashierModel> _cashiers = [];
  bool _isLoading = false;
  bool _showAllStaff = false; // false = Active staff only, true = All staff
  String? _errorMessage;
  String? _statusBanner;

  @override
  void initState() {
    super.initState();
    _loadCashiers();
  }

  Future<void> _loadCashiers() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final list = await widget.apiService.getCashiers(includeInactive: true);
      if (mounted) {
        setState(() {
          _cashiers = list;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to load staff list: $e';
          _isLoading = false;
        });
      }
    }
  }

  List<CashierModel> get _filteredCashiers {
    if (_showAllStaff) return _cashiers;
    return _cashiers.where((c) => c.isActive).toList();
  }

  Future<void> _showAddStaffDialog() async {
    final Map<String, dynamic>? data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => const _AddStaffDialog(),
    );

    if (data != null && data['name'] != null) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      try {
        final newCashier = await widget.apiService.createCashier(
          data['name'].toString(),
          designation: data['designation']?.toString(),
          cellNumber: data['cell_number']?.toString(),
          personalEmail: data['personal_email']?.toString(),
          status: data['status']?.toString() ?? 'Active',
          pin: data['pin']?.toString(),
          permissions: data['permissions'] as Map<String, bool>?,
        );
        if (mounted) {
          setState(() {
            _statusBanner = 'Staff member "${newCashier.name}" registered successfully.';
          });
          await _loadCashiers();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = 'Registration failed: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  Future<void> _showEditStaffDialog(CashierModel cashier) async {
    final Map<String, dynamic>? data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => _EditStaffProfileDialog(cashier: cashier),
    );

    if (data != null) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      try {
        final updated = await widget.apiService.updateCashier(
          cashier.id,
          name: data['name']?.toString(),
          designation: data['designation']?.toString(),
          cellNumber: data['cell_number']?.toString(),
          personalEmail: data['personal_email']?.toString(),
          status: data['status']?.toString(),
        );
        if (mounted) {
          setState(() {
            _statusBanner = 'Profile for "${updated.name}" updated successfully.';
          });
          await _loadCashiers();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = 'Update failed: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  Future<void> _showPermissionsDialog(CashierModel cashier) async {
    final Map<String, bool>? newPerms = await showDialog<Map<String, bool>>(
      context: context,
      builder: (ctx) => _StaffPermissionsDialog(cashier: cashier),
    );

    if (newPerms != null) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      try {
        await widget.apiService.updateCashier(
          cashier.id,
          permissions: newPerms,
        );
        if (mounted) {
          setState(() {
            _statusBanner = 'Permissions for "${cashier.name}" updated successfully.';
          });
          await _loadCashiers();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = 'Permission update failed: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  Future<void> _showSetPinDialog(CashierModel cashier) async {
    final String? pin = await showDialog<String>(
      context: context,
      builder: (ctx) => _SetStaffPinDialog(cashier: cashier),
    );

    if (pin != null && pin.isNotEmpty) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      try {
        await widget.apiService.setCashierPin(cashier.id, pin);
        if (mounted) {
          setState(() {
            _statusBanner = '4-Digit PIN for "${cashier.name}" set successfully.';
          });
          await _loadCashiers();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = 'Setting PIN failed: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  Future<void> _confirmDeleteStaff(CashierModel cashier) async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: Color(0xFF27272A)),
        ),
        title: Row(
          children: [
            const Icon(Icons.warning_amber_rounded, color: Color(0xFFF43F5E), size: 22),
            const SizedBox(width: 10),
            Text(
              ctx.loc.removeCashierTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        content: Text(
          '${ctx.loc.removeCashierConfirm} "${cashier.name}"',
          style: const TextStyle(fontSize: 13, color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(ctx.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFF43F5E),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(ctx.loc.deactivate),
          ),
        ],
      ),
    );

    if (confirm == true) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });

      try {
        await widget.apiService.deleteCashier(cashier.id);
        if (mounted) {
          setState(() {
            _statusBanner = 'Cashier removed successfully.';
          });
          await _loadCashiers();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _errorMessage = 'Deactivation failed: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'active':
        return const Color(0xFF10B981);
      case 'suspended':
        return const Color(0xFFF59E0B);
      case 'left':
      default:
        return const Color(0xFFF43F5E);
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filteredCashiers;

    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Navigation / Header Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: const BoxDecoration(
              color: Color(0xFF141417),
              border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
            ),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 16,
              runSpacing: 12,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          context.loc.settings,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.8,
                            color: Color(0xFFA1A1AA),
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.chevron_right, size: 14, color: Color(0xFF71717A)),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2A080A),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: const Color(0xFFE11D48).withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            context.loc.staffManagement,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFFE11D48),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      context.loc.cashierManagement,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),

                // Filter Buttons + Actions
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1F1F23),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: () => setState(() => _showAllStaff = false),
                            borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: !_showAllStaff ? const Color(0xFFE11D48) : Colors.transparent,
                                borderRadius: const BorderRadius.horizontal(left: Radius.circular(8)),
                              ),
                              child: Text(
                                '${context.loc.activeStaffCount} (${LocalizationService().formatNumber(_cashiers.where((c) => c.isActive).length)})',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: !_showAllStaff ? Colors.white : const Color(0xFFA1A1AA),
                                ),
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: () => setState(() => _showAllStaff = true),
                            borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: _showAllStaff ? const Color(0xFFE11D48) : Colors.transparent,
                                borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                              ),
                              child: Text(
                                '${context.loc.allStaffCount} (${LocalizationService().formatNumber(_cashiers.length)})',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: _showAllStaff ? Colors.white : const Color(0xFFA1A1AA),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFFE11D48),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(context.loc.addCashier),
                      onPressed: _showAddStaffDialog,
                    ),
                    if (widget.onReturnHome != null)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFA1A1AA),
                          side: const BorderSide(color: Color(0xFF3F3F46)),
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.storefront, size: 16),
                        label: Text(context.loc.backToPos),
                        onPressed: widget.onReturnHome,
                      ),
                  ],
                ),
              ],
            ),
          ),

          // Status & Error Banners
          if (_statusBanner != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              color: const Color(0xFF064E3B).withValues(alpha: 0.5),
              child: Row(
                children: [
                  const Icon(Icons.check_circle, color: Color(0xFF10B981), size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _statusBanner!,
                      style: const TextStyle(color: Color(0xFFD1FAE5), fontSize: 13),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16, color: Color(0xFFD1FAE5)),
                    onPressed: () => setState(() => _statusBanner = null),
                  ),
                ],
              ),
            ),
          if (_errorMessage != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              color: const Color(0xFF450A0A),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _errorMessage!,
                      style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 16, color: Color(0xFFFCA5A5)),
                    onPressed: () => setState(() => _errorMessage = null),
                  ),
                ],
              ),
            ),

          // Main Table / List Body
          Expanded(
            child: _isLoading
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: Color(0xFFE11D48)),
                        const SizedBox(height: 16),
                        Text(
                          LocalizationService().isBangla ? 'ইআরপিনেক্সট হতে স্টাফ তথ্য লোড হচ্ছে...' : 'Loading staff from ERPNext...',
                          style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
                        ),
                      ],
                    ),
                  )
                : filtered.isEmpty
                    ? Center(
                        child: Container(
                          width: 440,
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
                                child: const Icon(
                                  Icons.badge_outlined,
                                  size: 40,
                                  color: Color(0xFFE11D48),
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                _showAllStaff
                                    ? (LocalizationService().isBangla ? 'কোনো স্টাফ পাওয়া যায়নি' : 'No Staff Records Found')
                                    : (LocalizationService().isBangla ? 'কোনো সক্রিয় স্টাফ নেই' : 'No Active Staff Members'),
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                _showAllStaff
                                    ? (LocalizationService().isBangla ? 'কাউন্টারে বিক্রয় রেকর্ড করার জন্য অন্তত একজন স্টাফ সদস্য নিবন্ধন করুন।' : 'Register at least one staff member so counter sales can be logged accurately.')
                                    : (LocalizationService().isBangla ? 'বর্তমানে কোনো সক্রিয় স্টাফ নেই। সক্রিয় বা পর্যালোচনা করতে "সকল স্টাফ"-এ যান।' : 'There are currently no active staff members. Switch to "All Staff" to review or reactivate staff.'),
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 13, color: Color(0xFFA1A1AA)),
                              ),
                              const SizedBox(height: 20),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFE11D48),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                icon: const Icon(Icons.add, size: 18),
                                label: Text(context.loc.addCashier),
                                onPressed: _showAddStaffDialog,
                              ),
                            ],
                          ),
                        ),
                      )
                    : ListView(
                        padding: const EdgeInsets.all(24),
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: const Color(0xFF141417),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFF27272A)),
                            ),
                            child: Column(
                              children: [
                                // Table Header
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 20, vertical: 12),
                                  decoration: const BoxDecoration(
                                    border: Border(
                                      bottom: BorderSide(color: Color(0xFF27272A)),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: Text(
                                          context.loc.tableStaffMember,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          context.loc.tableDesignation,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          context.loc.tablePhone,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          context.loc.tableErpnextId,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        flex: 2,
                                        child: Text(
                                          context.loc.tableStatus,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                      SizedBox(
                                        width: 200,
                                        child: Text(
                                          context.loc.tableActions,
                                          textAlign: TextAlign.end,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            letterSpacing: 0.8,
                                            color: Color(0xFFA1A1AA),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                // Cashier Rows
                                ...filtered.asMap().entries.map((entry) {
                                  final idx = entry.key;
                                  final cashier = entry.value;
                                  final isLast = idx == filtered.length - 1;
                                  final statusColor = _getStatusColor(cashier.status);

                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 20, vertical: 14),
                                    decoration: BoxDecoration(
                                      border: isLast
                                          ? null
                                          : const Border(
                                              bottom: BorderSide(
                                                  color: Color(0xFF27272A)),
                                            ),
                                    ),
                                    child: Row(
                                      children: [
                                        // Avatar + Name
                                        Expanded(
                                          flex: 3,
                                          child: Row(
                                            children: [
                                              CircleAvatar(
                                                radius: 16,
                                                backgroundColor: cashier.isActive
                                                    ? const Color(0xFF2A080A)
                                                    : const Color(0xFF27272A),
                                                child: Text(
                                                  cashier.name.isNotEmpty
                                                      ? cashier.name[0].toUpperCase()
                                                      : 'C',
                                                  style: TextStyle(
                                                    color: cashier.isActive
                                                        ? const Color(0xFFE11D48)
                                                        : const Color(0xFFA1A1AA),
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 12),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment: CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      cashier.name,
                                                      style: TextStyle(
                                                        fontSize: 14,
                                                        fontWeight: FontWeight.w600,
                                                        color: cashier.isActive ? Colors.white : const Color(0xFFA1A1AA),
                                                      ),
                                                    ),
                                                    if (cashier.personalEmail.isNotEmpty)
                                                      Text(
                                                        cashier.personalEmail,
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                          color: Color(0xFF777777),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),

                                        // Designation
                                        Expanded(
                                          flex: 2,
                                          child: Text(
                                            cashier.designation,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              color: Color(0xFFA1A1AA),
                                            ),
                                          ),
                                        ),

                                        // Phone / Contact
                                        Expanded(
                                          flex: 2,
                                          child: Text(
                                            cashier.cellNumber.isNotEmpty ? cashier.cellNumber : '—',
                                            style: const TextStyle(
                                              fontSize: 12,
                                              color: Color(0xFFA1A1AA),
                                            ),
                                          ),
                                        ),

                                        // ERPNext ID
                                        Expanded(
                                          flex: 2,
                                          child: Text(
                                            cashier.id,
                                            style: const TextStyle(
                                              fontSize: 12,
                                              fontFamily: 'monospace',
                                              color: Color(0xFFA1A1AA),
                                            ),
                                          ),
                                        ),

                                        // Status Badge
                                        Expanded(
                                          flex: 2,
                                          child: Row(
                                            children: [
                                              Container(
                                                width: 8,
                                                height: 8,
                                                decoration: BoxDecoration(
                                                  color: statusColor,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                cashier.status,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: statusColor,
                                                  fontWeight: FontWeight.w500,
                                                ),
                                              ),
                                              if (cashier.hasCustomPin) ...[
                                                const SizedBox(width: 8),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFF064E3B),
                                                    borderRadius: BorderRadius.circular(4),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.lock, size: 10, color: Color(0xFF34D399)),
                                                      SizedBox(width: 3),
                                                      Text(
                                                        'PIN',
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          color: Color(0xFF34D399),
                                                          fontWeight: FontWeight.bold,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),

                                        // Actions
                                        SizedBox(
                                          width: 200,
                                          child: Row(
                                            mainAxisAlignment: MainAxisAlignment.end,
                                            children: [
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.security,
                                                  size: 18,
                                                  color: Color(0xFF60A5FA),
                                                ),
                                                tooltip: context.loc.staffPermissionsTitle,
                                                onPressed: () => _showPermissionsDialog(cashier),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.pin,
                                                  size: 18,
                                                  color: Color(0xFFFBBF24),
                                                ),
                                                tooltip: context.loc.setStaffPinTitle,
                                                onPressed: () => _showSetPinDialog(cashier),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.edit_outlined,
                                                  size: 18,
                                                  color: Color(0xFFA1A1AA),
                                                ),
                                                tooltip: context.loc.editStaffProfile,
                                                onPressed: () => _showEditStaffDialog(cashier),
                                              ),
                                              IconButton(
                                                icon: const Icon(
                                                  Icons.delete_outline,
                                                  size: 18,
                                                  color: Color(0xFFF43F5E),
                                                ),
                                                tooltip: context.loc.removeCashierTitle,
                                                onPressed: () => _confirmDeleteStaff(cashier),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                              ],
                            ),
                          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }
}

// ==========================================
// Dialog: Add Staff / Cashier
// ==========================================
class _AddStaffDialog extends StatefulWidget {
  const _AddStaffDialog();

  @override
  State<_AddStaffDialog> createState() => _AddStaffDialogState();
}

class _AddStaffDialogState extends State<_AddStaffDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _designationController = TextEditingController(text: 'Cashier');
  final _phoneController = TextEditingController();
  final _emailController = TextEditingController();
  final _pinController = TextEditingController();

  String _status = 'Active';
  Map<String, bool> _permissions = {
    'pos_access': true,
    'apply_discounts': true,
    'dues_collection': true,
    'view_products': false,
    'manage_products': false,
    'inventory_intake': false,
    'view_customers': false,
    'manage_customers': false,
    'money_operations': false,
    'view_reports': false,
    'system_settings': false,
  };

  @override
  void dispose() {
    _nameController.dispose();
    _designationController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  void _applyPreset(bool isManager) {
    setState(() {
      if (isManager) {
        _designationController.text = 'Manager';
        _permissions = {
          for (final key in _permissions.keys) key: true,
        };
      } else {
        _designationController.text = 'Cashier';
        _permissions = {
          for (final key in _permissions.keys)
            key: ['pos_access', 'apply_discounts', 'dues_collection'].contains(key),
        };
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      title: Row(
        children: [
          const Icon(Icons.person_add_alt_1, color: Color(0xFFE11D48), size: 22),
          const SizedBox(width: 10),
          Text(
            context.loc.registerNewCashier,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.loc.registerStaffSubtitle,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                ),
                const SizedBox(height: 16),

                // Name
                TextFormField(
                  controller: _nameController,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: _inputDecoration('${context.loc.staffFullName} *', 'e.g. Fatima Akhter'),
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return LocalizationService().isBangla ? 'স্টাফের নাম আবশ্যক' : 'Please enter staff name';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),

                // Designation & Status
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        controller: _designationController,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: _inputDecoration(context.loc.designationRole, 'Cashier, Manager, Associate'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<String>(
                        initialValue: ['Active', 'Suspended', 'Left'].contains(_status) ? _status : 'Active',
                        dropdownColor: const Color(0xFF1F1F23),
                        style: const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: _inputDecoration(context.loc.tableStatus, ''),
                        items: [
                          DropdownMenuItem(value: 'Active', child: Text(context.loc.active)),
                          DropdownMenuItem(value: 'Suspended', child: Text(context.loc.statusSuspended)),
                          DropdownMenuItem(value: 'Left', child: Text(context.loc.statusLeft)),
                        ],
                        onChanged: (val) {
                          if (val != null) setState(() => _status = val);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Phone & Email
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: _inputDecoration(context.loc.cellPhone, '+880 1700-000000'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: _inputDecoration(context.loc.personalEmail, 'staff@example.com'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // 4-Digit PIN
                TextFormField(
                  controller: _pinController,
                  keyboardType: TextInputType.number,
                  obscureText: true,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  style: const TextStyle(color: Colors.white, fontSize: 14, letterSpacing: 4),
                  decoration: _inputDecoration(context.loc.newPin, 'Leave empty for default').copyWith(
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 16),

                // Permission Presets
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.loc.quickAccessPresets,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        side: const BorderSide(color: Color(0xFF3F3F46)),
                      ),
                      onPressed: () => _applyPreset(false),
                      child: Text(context.loc.cashierPreset, style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                    ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        side: const BorderSide(color: Color(0xFFE11D48)),
                      ),
                      onPressed: () => _applyPreset(true),
                      child: Text(context.loc.managerPreset, style: const TextStyle(fontSize: 11, color: Color(0xFFE11D48))),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFE11D48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.of(context).pop({
                'name': _nameController.text.trim(),
                'designation': _designationController.text.trim(),
                'cell_number': _phoneController.text.trim(),
                'personal_email': _emailController.text.trim(),
                'status': _status,
                'pin': _pinController.text.trim(),
                'permissions': _permissions,
              });
            }
          },
          child: Text(context.loc.btnRegisterCashier),
        ),
      ],
    );
  }
}

// ==========================================
// Dialog: Edit Staff Profile & Status
// ==========================================
class _EditStaffProfileDialog extends StatefulWidget {
  final CashierModel cashier;

  const _EditStaffProfileDialog({required this.cashier});

  @override
  State<_EditStaffProfileDialog> createState() => _EditStaffProfileDialogState();
}

class _EditStaffProfileDialogState extends State<_EditStaffProfileDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _designationController;
  late final TextEditingController _phoneController;
  late final TextEditingController _emailController;
  late String _status;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.cashier.name);
    _designationController = TextEditingController(text: widget.cashier.designation);
    _phoneController = TextEditingController(text: widget.cashier.cellNumber);
    _emailController = TextEditingController(text: widget.cashier.personalEmail);
    _status = widget.cashier.status;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _designationController.dispose();
    _phoneController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      title: Row(
        children: [
          const Icon(Icons.badge, color: Color(0xFFE11D48), size: 22),
          const SizedBox(width: 10),
          Text(
            '${context.loc.editStaffProfile} — ${widget.cashier.id}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                controller: _nameController,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                decoration: _inputDecoration(context.loc.staffFullName, ''),
                validator: (val) {
                  if (val == null || val.trim().isEmpty) {
                    return LocalizationService().isBangla ? 'স্টাফের নাম আবশ্যক' : 'Name cannot be empty';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TextFormField(
                      controller: _designationController,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _inputDecoration(context.loc.designationRole, ''),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<String>(
                      initialValue: ['Active', 'Suspended', 'Left'].contains(_status) ? _status : 'Active',
                      dropdownColor: const Color(0xFF1F1F23),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: _inputDecoration(context.loc.tableStatus, ''),
                      items: [
                        DropdownMenuItem(value: 'Active', child: Text(context.loc.active)),
                        DropdownMenuItem(value: 'Suspended', child: Text(context.loc.statusSuspended)),
                        DropdownMenuItem(value: 'Left', child: Text(context.loc.statusLeft)),
                      ],
                      onChanged: (val) {
                        if (val != null) setState(() => _status = val);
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
                      controller: _phoneController,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _inputDecoration(context.loc.cellPhone, ''),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _emailController,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: _inputDecoration(context.loc.personalEmail, ''),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFE11D48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.of(context).pop({
                'name': _nameController.text.trim(),
                'designation': _designationController.text.trim(),
                'cell_number': _phoneController.text.trim(),
                'personal_email': _emailController.text.trim(),
                'status': _status,
              });
            }
          },
          child: Text(context.loc.saveChanges.toUpperCase()),
        ),
      ],
    );
  }
}

// ==========================================
// Dialog: Staff Permissions & Access Controls
// ==========================================
class _StaffPermissionsDialog extends StatefulWidget {
  final CashierModel cashier;

  const _StaffPermissionsDialog({required this.cashier});

  @override
  State<_StaffPermissionsDialog> createState() => _StaffPermissionsDialogState();
}

class _StaffPermissionsDialogState extends State<_StaffPermissionsDialog> {
  late Map<String, bool> _perms;

  static const List<Map<String, String>> _permissionDefinitions = [
    {
      'key': 'pos_access',
      'title': 'POS Access & Counter Sales',
      'title_bn': 'পিওএস ও কাউন্টারে বিক্রয় অনুমোদন',
      'desc': 'Allow cashier to login at counter and ring up sales',
      'desc_bn': 'কাউন্টারে লগইন করে বিল ও ক্যাশ মেমো তৈরির অনুমতি'
    },
    {
      'key': 'apply_discounts',
      'title': 'Apply POS Manual Discounts',
      'title_bn': 'বিক্রয়ে ম্যানুয়াল ডিসকাউন্ট বা ছাড়',
      'desc': 'Allow cashier to apply line-item or invoice discounts',
      'desc_bn': 'পোশাকে বা চালানে বিশেষ ছাড় দেওয়ার অনুমতি'
    },
    {
      'key': 'dues_collection',
      'title': 'Halkhata Dues Collection',
      'title_bn': 'হালখাতা বাকি টাকা আদায়',
      'desc': 'Allow collecting dues from registered customer accounts',
      'desc_bn': 'গ্রাহকদের বকেয়া বা বাকি টাকা জমার এন্ট্রি করার অনুমতি'
    },
    {
      'key': 'view_products',
      'title': 'View Products & Stock Catalog',
      'title_bn': 'পণ্য ও গুদাম মজুত দেখা',
      'desc': 'Allow viewing product inventory, variants, and pricing',
      'desc_bn': 'মজুত পোশাক, সাইজ, রঙ ও দাম দেখার অনুমতি'
    },
    {
      'key': 'manage_products',
      'title': 'Create & Edit Products',
      'title_bn': 'নতুন পণ্য তৈরি ও সংশোধন',
      'desc': 'Allow creating new garments, editing prices and categories',
      'desc_bn': 'পোশাকের ক্যাটালগ ও দাম পরিবর্তনের অনুমতি'
    },
    {
      'key': 'inventory_intake',
      'title': 'Purchasing & Stock Intake',
      'title_bn': 'পাইকারি ক্রয় ও মাল তোলা',
      'desc': 'Allow recording wholesale vendor memos and intake stock',
      'desc_bn': 'মহাজনদের ক্রয় মেমো ও মাল গুদামে তোলার অনুমতি'
    },
    {
      'key': 'view_customers',
      'title': 'View Customer Directory',
      'title_bn': 'গ্রাহক তালিকা ও খতিয়ান দেখা',
      'desc': 'Allow viewing customer profiles and purchase history',
      'desc_bn': 'গ্রাহকের তথ্য ও পূর্বের ক্রয়ের ইতিহাস দেখার অনুমতি'
    },
    {
      'key': 'manage_customers',
      'title': 'Register & Edit Customers',
      'title_bn': 'নতুন গ্রাহক যোগ ও বাকির সীমা',
      'desc': 'Allow adding new customers and managing credit limits',
      'desc_bn': 'গ্রাহক যোগ ও বাকির লিমিট নির্ধারণের অনুমতি'
    },
    {
      'key': 'money_operations',
      'title': 'Daily Expenses & Money Ops',
      'title_bn': 'দোকান খরচ ও ক্যাশ লেনদেন',
      'desc': 'Allow recording petty cash expenses and bank transfers',
      'desc_bn': 'ছোটখাটো ফুটফরমাশ খরচ ও ব্যাংকে স্থানান্তরের অনুমতি'
    },
    {
      'key': 'view_reports',
      'title': 'View BI & Reports',
      'title_bn': 'ব্যবসার রিপোর্ট ও বিশ্লেষণ দেখা',
      'desc': 'Allow access to financial insights and sales reports',
      'desc_bn': 'লাভ-ক্ষতি ও বিক্রির রিপোর্ট দেখার অনুমতি'
    },
    {
      'key': 'system_settings',
      'title': 'Access System Settings',
      'title_bn': 'সিস্টেম সেটিংস নিয়ন্ত্রণ',
      'desc': 'Allow modifying shop preferences, hardware, and staff',
      'desc_bn': 'দোকানের মূল সেটিংস ও স্টাফ পরিবর্তনের অনুমতি'
    },
  ];

  @override
  void initState() {
    super.initState();
    _perms = Map<String, bool>.from(widget.cashier.permissions);
    for (final def in _permissionDefinitions) {
      _perms.putIfAbsent(def['key']!, () {
        if (widget.cashier.designation.toLowerCase() == 'manager') return true;
        return ['pos_access', 'apply_discounts', 'dues_collection'].contains(def['key']);
      });
    }
  }

  void _applyCashierPreset() {
    setState(() {
      for (final def in _permissionDefinitions) {
        _perms[def['key']!] = ['pos_access', 'apply_discounts', 'dues_collection'].contains(def['key']);
      }
    });
  }

  void _applyManagerPreset() {
    setState(() {
      for (final def in _permissionDefinitions) {
        _perms[def['key']!] = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      title: Row(
        children: [
          const Icon(Icons.shield, color: Color(0xFF60A5FA), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${context.loc.staffPermissionsTitle} — ${widget.cashier.name}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 620,
        height: 480,
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF141417),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Row(
                children: [
                  Text(context.loc.quickAccessPresets, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                  const Spacer(),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      side: const BorderSide(color: Color(0xFF3F3F46)),
                    ),
                    onPressed: _applyCashierPreset,
                    child: Text(context.loc.cashierPreset, style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      side: const BorderSide(color: Color(0xFF60A5FA)),
                    ),
                    onPressed: _applyManagerPreset,
                    child: Text(context.loc.managerPreset, style: const TextStyle(fontSize: 11, color: Color(0xFF60A5FA))),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: _permissionDefinitions.length,
                separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
                itemBuilder: (ctx, i) {
                  final def = _permissionDefinitions[i];
                  final key = def['key']!;
                  final isGranted = _perms[key] == true;
                  final isBn = LocalizationService().isBangla;

                  return SwitchListTile(
                    activeColor: const Color(0xFF10B981),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    value: isGranted,
                    title: Text(
                      isBn ? (def['title_bn'] ?? def['title']!) : def['title']!,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
                    ),
                    subtitle: Text(
                      isBn ? (def['desc_bn'] ?? def['desc']!) : def['desc']!,
                      style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA)),
                    ),
                    onChanged: (val) {
                      setState(() {
                        _perms[key] = val;
                      });
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF60A5FA),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          onPressed: () => Navigator.of(context).pop(_perms),
          child: Text(context.loc.saveChanges.toUpperCase(), style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

// ==========================================
// Dialog: Set Personal 4-Digit PIN
// ==========================================
class _SetStaffPinDialog extends StatefulWidget {
  final CashierModel cashier;

  const _SetStaffPinDialog({required this.cashier});

  @override
  State<_SetStaffPinDialog> createState() => _SetStaffPinDialogState();
}

class _SetStaffPinDialogState extends State<_SetStaffPinDialog> {
  final _formKey = GlobalKey<FormState>();
  final _pinController = TextEditingController();
  final _confirmPinController = TextEditingController();

  @override
  void dispose() {
    _pinController.dispose();
    _confirmPinController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF27272A)),
      ),
      title: Row(
        children: [
          const Icon(Icons.key, color: Color(0xFFFBBF24), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${context.loc.setStaffPinTitle} — ${widget.cashier.name}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.loc.setStaffPinSubtitle,
                style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
              ),
              const SizedBox(height: 18),
              TextFormField(
                controller: _pinController,
                autofocus: true,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(color: Colors.white, fontSize: 16, letterSpacing: 8),
                decoration: _inputDecoration(context.loc.newPin, '••••').copyWith(
                  counterText: '',
                ),
                validator: (val) {
                  if (val == null || val.length != 4) {
                    return LocalizationService().isBangla ? 'পিন ঠিক ৪ সংখ্যার হতে হবে' : 'PIN must be exactly 4 digits';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _confirmPinController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                style: const TextStyle(color: Colors.white, fontSize: 16, letterSpacing: 8),
                decoration: _inputDecoration(context.loc.confirmPin, '••••').copyWith(
                  counterText: '',
                ),
                validator: (val) {
                  if (val != _pinController.text) {
                    return LocalizationService().isBangla ? 'উভয় পিন একই হতে হবে' : 'PINs do not match';
                  }
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(context.loc.cancel.toUpperCase(), style: const TextStyle(color: Color(0xFFA1A1AA))),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFFFBBF24),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
          onPressed: () {
            if (_formKey.currentState?.validate() ?? false) {
              Navigator.of(context).pop(_pinController.text.trim());
            }
          },
          child: Text(context.loc.savePin, style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

InputDecoration _inputDecoration(String label, String hint) {
  return InputDecoration(
    labelText: label,
    hintText: hint.isNotEmpty ? hint : null,
    labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
    hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
    filled: true,
    fillColor: const Color(0xFF141417),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: Color(0xFF27272A)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: Color(0xFFE11D48)),
    ),
  );
}

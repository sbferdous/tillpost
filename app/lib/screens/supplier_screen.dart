import 'package:flutter/material.dart';
import '../models/supplier_model.dart';
import '../services/pos_api_service.dart';
import '../utils/bd_amount_format.dart';
import '../widgets/error_bubble.dart';

class SupplierScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;

  const SupplierScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
  });

  @override
  State<SupplierScreen> createState() => _SupplierScreenState();
}

class _SupplierScreenState extends State<SupplierScreen> {
  final TextEditingController _searchController = TextEditingController();
  int _currentPage = 1;
  int _totalCount = 0;
  bool _isLoading = false;
  String? _errorMessage;
  List<SupplierModel> _suppliers = [];
  Map<String, dynamic>? _selectedDetail;
  bool _isLoadingDetail = false;

  @override
  void initState() {
    super.initState();
    _loadSuppliers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSuppliers({int page = 1}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentPage = page;
    });

    try {
      final res = await widget.apiService.getSuppliers(
        search: _searchController.text.trim(),
        page: _currentPage,
        pageLength: 15,
      );
      if (mounted) {
        setState(() {
          _suppliers = res['suppliers'] as List<SupplierModel>;
          _totalCount = res['total_count'] as int;
          _isLoading = false;
          if (_suppliers.isNotEmpty && _selectedDetail == null) {
            _loadDetail(_suppliers.first.id);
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

  Future<void> _loadDetail(String supplierId) async {
    if (supplierId.isEmpty) return;
    setState(() => _isLoadingDetail = true);
    try {
      final detail = await widget.apiService.getSupplierDetail(supplierId);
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

  void _openAddSupplierDialog() {
    showDialog(
      context: context,
      builder: (ctx) => _AddSupplierDialog(
        apiService: widget.apiService,
        onSuccess: () => _loadSuppliers(page: 1),
      ),
    );
  }

  void _openEditSupplierDialog(Map<String, dynamic> supplier) {
    showDialog(
      context: context,
      builder: (ctx) => _EditSupplierDialog(
        apiService: widget.apiService,
        supplier: supplier,
        onSuccess: () {
          _loadSuppliers(page: _currentPage);
          _loadDetail(supplier['id']?.toString() ?? '');
        },
      ),
    );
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
                Expanded(flex: 3, child: _buildSupplierTable()),
                const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                Expanded(flex: 2, child: _buildDetailPanel()),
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
              const Icon(Icons.local_shipping, color: Color(0xFFE11D48), size: 24),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Suppliers & Vendors', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white)),
                  Text('$_totalCount vendors in ERPNext', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                ],
              ),
            ],
          ),
          Row(
            children: [
              if (widget.onReturnHome != null) ...[
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 16, color: Colors.white),
                  label: const Text('Return to POS [Home]', style: TextStyle(color: Colors.white, fontSize: 13)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              ElevatedButton.icon(
                onPressed: _openAddSupplierDialog,
                icon: const Icon(Icons.add, size: 16, color: Colors.white),
                label: const Text('Add Supplier', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold)),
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
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      color: const Color(0xFF141417),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _searchController,
                style: const TextStyle(fontSize: 13, color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Search by Supplier Name or Country...',
                  hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                  prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFFA1A1AA)),
                  filled: true,
                  fillColor: const Color(0xFF1F1F23),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _loadSuppliers(page: 1),
              ),
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFFA1A1AA)),
            tooltip: 'Refresh',
            onPressed: () => _loadSuppliers(page: _currentPage),
          ),
        ],
      ),
    );
  }

  Widget _buildSupplierTable() {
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
            ElevatedButton(onPressed: () => _loadSuppliers(), child: const Text('Retry')),
          ],
        ),
      );
    }
    if (_suppliers.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.local_shipping_outlined, color: Color(0xFF71717A), size: 48),
            SizedBox(height: 12),
            Text('No suppliers found.', style: TextStyle(color: Color(0xFFA1A1AA))),
          ],
        ),
      );
    }

    return ListView.separated(
      itemCount: _suppliers.length,
      separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
      itemBuilder: (ctx, idx) {
        final s = _suppliers[idx];
        final isSelected = _selectedDetail?['id'] == s.id;

        return InkWell(
          onTap: () => _loadDetail(s.id),
          child: Container(
            color: isSelected ? const Color(0xFF1F1F23) : Colors.transparent,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white)),
                      const SizedBox(height: 3),
                      Text('${s.group} • ${s.country}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(taka(s.totalPurchased), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white)),
                    const SizedBox(height: 3),
                    Text('${s.invoiceCount} bills', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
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
    if (_isLoadingDetail) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    final d = _selectedDetail;
    if (d == null) {
      return const Center(child: Text('Select a supplier to view details', style: TextStyle(color: Color(0xFF71717A))));
    }

    final recentInvoices = (d['recent_invoices'] as List<dynamic>?) ?? [];

    return Container(
      color: const Color(0xFF141417),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: Color(0xFF27272A)))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        d['name']?.toString() ?? '',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 18, color: Color(0xFFE11D48)),
                      tooltip: 'Edit Supplier',
                      onPressed: () => _openEditSupplierDialog(d),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('${d['group']} • ${d['country']}', style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                _buildInfoRow('Total Purchases', '৳${(d['total_purchased'] as num?)?.toStringAsFixed(0) ?? '0'}'),
                _buildInfoRow('Outstanding Payable', '৳${(d['outstanding_amount'] as num?)?.toStringAsFixed(0) ?? '0'}'),
                _buildInfoRow('Total Invoices', '${d['invoice_count'] ?? 0}'),
                const Divider(height: 24, color: Color(0xFF27272A)),
                const Text('RECENT PURCHASES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF71717A))),
                const SizedBox(height: 8),
                if (recentInvoices.isEmpty)
                  const Text('No recent purchase bills found.', style: TextStyle(fontSize: 12, color: Color(0xFF71717A)))
                else
                  ...recentInvoices.map((inv) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(inv['name']?.toString() ?? '', style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w500)),
                                Text(inv['posting_date']?.toString() ?? '', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                              ],
                            ),
                            Text('৳${(inv['grand_total'] as num?)?.toStringAsFixed(0) ?? '0'}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                          ],
                        ),
                      )),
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
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 14)),
        ],
      ),
    );
  }
}

class _AddSupplierDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onSuccess;

  const _AddSupplierDialog({
    required this.apiService,
    required this.onSuccess,
  });

  @override
  State<_AddSupplierDialog> createState() => _AddSupplierDialogState();
}

class _AddSupplierDialogState extends State<_AddSupplierDialog> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _countryCtrl = TextEditingController(text: 'Bangladesh');
  bool _isSubmitting = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _countryCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.createSupplier(
        supplierName: _nameCtrl.text.trim(),
        country: _countryCtrl.text.trim(),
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
      title: const Text('Add Supplier', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Supplier / Company Name *', labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _countryCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Country', labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL', style: TextStyle(color: Colors.grey))),
        ElevatedButton(
          onPressed: _isSubmitting ? null : _submit,
          style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
          child: _isSubmitting
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const Text('SAVE SUPPLIER', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _EditSupplierDialog extends StatefulWidget {
  final PosApiService apiService;
  final Map<String, dynamic> supplier;
  final VoidCallback onSuccess;

  const _EditSupplierDialog({
    required this.apiService,
    required this.supplier,
    required this.onSuccess,
  });

  @override
  State<_EditSupplierDialog> createState() => _EditSupplierDialogState();
}

class _EditSupplierDialogState extends State<_EditSupplierDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _countryCtrl;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.supplier['name']?.toString() ?? '');
    _countryCtrl = TextEditingController(text: widget.supplier['country']?.toString() ?? 'Bangladesh');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _countryCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSubmitting = true);

    try {
      await widget.apiService.updateSupplier(
        supplierId: widget.supplier['id']?.toString() ?? '',
        supplierName: _nameCtrl.text.trim(),
        country: _countryCtrl.text.trim(),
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
      title: Text('Edit ${widget.supplier['name']}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _nameCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Supplier Name *', labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _countryCtrl,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Country', labelStyle: TextStyle(color: Color(0xFFA1A1AA))),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL', style: TextStyle(color: Colors.grey))),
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

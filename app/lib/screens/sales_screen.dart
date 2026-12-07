import 'package:flutter/material.dart';
import 'online_orders_screen.dart';
import '../models/historical_sales_model.dart';
import '../models/sales_invoice_model.dart';
import '../services/pos_api_service.dart';
import '../services/localization_service.dart';
import '../widgets/emergency_sale_correction_dialog.dart';
import '../utils/bd_amount_format.dart';
import '../widgets/error_bubble.dart';

class SalesScreen extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback? onReturnHome;
  /// The app keeps this screen alive; becoming shown again refreshes the list quietly.
  final bool isActive;

  const SalesScreen({
    super.key,
    required this.apiService,
    this.onReturnHome,
    this.isActive = true,
  });

  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  @override
  void didUpdateWidget(SalesScreen old) {
    super.didUpdateWidget(old);
    if (widget.isActive && !old.isActive) _loadInvoices(page: _currentPage);
  }

  // Top-level Navigation: 0 = Invoices, 1 = Calendar & Halkhata
  int _currentViewIndex = 0;

  // Invoices View State
  final TextEditingController _searchController = TextEditingController();
  String _selectedStatus = 'All';
  String? _filterDate;
  int _currentPage = 1;
  int _totalCount = 0;
  bool _isLoading = false;
  String? _errorMessage;
  List<SalesInvoiceListItem> _invoices = [];
  SalesInvoiceDetail? _selectedDetail;
  bool _isLoadingDetail = false;

  // Calendar View State
  DateTime _calendarDate = DateTime.now();
  SalesCalendarMonth? _calendarMonth;
  bool _isLoadingCalendar = false;
  String? _calendarError;
  String? _selectedCalendarDateStr;
  SalesCalendarDay? _selectedCalendarDay;
  int _calendarSubView = 0; // 0 = Calendar Grid, 1 = Halkhata Records Table

  // Historical Records Listing State
  List<HistoricalSaleListItem> _historicalRecords = [];
  int _historicalTotalCount = 0;
  bool _isLoadingHistorical = false;
  int _historicalCurrentPage = 1;

  @override
  void initState() {
    super.initState();
    _loadInvoices();
    _loadCalendar();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // ==========================================
  // Invoices Workflow
  // ==========================================
  Future<void> _loadInvoices({int page = 1}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _currentPage = page;
    });

    try {
      final res = await widget.apiService.getSalesInvoices(
        search: _searchController.text.trim(),
        status: _selectedStatus,
        fromDate: _filterDate,
        toDate: _filterDate,
        page: _currentPage,
        pageLength: 15,
      );
      if (mounted) {
        setState(() {
          _invoices = res['invoices'] as List<SalesInvoiceListItem>;
          _totalCount = res['total_count'] as int;
          _isLoading = false;
          if (_invoices.isNotEmpty && _selectedDetail == null) {
            _loadDetail(_invoices.first.id);
          } else if (_invoices.isEmpty) {
            _selectedDetail = null;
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

  Future<void> _loadDetail(String invoiceId) async {
    setState(() => _isLoadingDetail = true);
    try {
      final detail = await widget.apiService.getSalesInvoiceDetail(invoiceId);
      if (mounted) {
        setState(() {
          _selectedDetail = detail;
          _isLoadingDetail = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingDetail = false);
      }
    }
  }

  void _openEmergencySaleCorrection({String? invoiceId, SalesInvoiceDetail? invoice}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => EmergencySaleCorrectionDialog(
        apiService: widget.apiService,
        initialInvoiceId: invoiceId,
        initialInvoice: invoice,
        onCorrectionSuccess: () {
          _loadInvoices(page: _currentPage);
          if (invoiceId != null) {
            _loadDetail(invoiceId);
          } else if (_selectedDetail != null) {
            _loadDetail(_selectedDetail!.id);
          }
          _loadCalendar();
        },
      ),
    );
  }

  Future<void> _openSalesReturnDialog(SalesInvoiceDetail invoice) async {
    final returnQtys = <String, double>{
      for (final item in invoice.items) item.itemCode: 0.0,
    };
    String returnReason = 'Size Mismatch (সাইজ অমিল)';
    final remarksController = TextEditingController();
    bool isSubmitting = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          double totalReturnAmount = 0.0;
          for (final item in invoice.items) {
            final qty = returnQtys[item.itemCode] ?? 0.0;
            totalReturnAmount += (qty * item.rate);
          }

          return AlertDialog(
            backgroundColor: const Color(0xFF1F1F23),
            title: Row(
              children: [
                const Icon(Icons.assignment_return_outlined, color: Color(0xFFFBBF24)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(ctx.loc.processSalesReturnTitle, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                      Text('Invoice: ${invoice.id} • Customer: ${invoice.customer}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 540,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      LocalizationService().isBangla ? 'ফেরত দেওয়ার পোশাক ও পরিমাণ নির্বাচন করুন:' : 'Select Items to Return & Quantity:',
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF141417),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFF27272A)),
                      ),
                      child: Column(
                        children: invoice.items.map((it) {
                          final curQty = returnQtys[it.itemCode] ?? 0.0;
                          return Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(it.itemName, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w500)),
                                      Text('Code: ${it.itemCode} • Sold: ${LocalizationService().formatNumber(it.qty)} • Rate: ${LocalizationService().formatCurrency(it.rate)}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11)),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.remove_circle_outline, size: 20, color: Color(0xFFA1A1AA)),
                                      onPressed: curQty > 0
                                          ? () => setDialogState(() => returnQtys[it.itemCode] = curQty - 1.0)
                                          : null,
                                    ),
                                    Text(LocalizationService().formatNumber(curQty.toInt()), style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold)),
                                    IconButton(
                                      icon: const Icon(Icons.add_circle_outline, size: 20, color: Color(0xFFFBBF24)),
                                      onPressed: curQty < it.qty
                                          ? () => setDialogState(() => returnQtys[it.itemCode] = curQty + 1.0)
                                          : null,
                                    ),
                                    TextButton(
                                      onPressed: () => setDialogState(() => returnQtys[it.itemCode] = it.qty),
                                      child: Text(ctx.loc.all.toUpperCase(), style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11)),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(ctx.loc.refundAmount, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
                        Text(LocalizationService().formatCurrency(totalReturnAmount), style: const TextStyle(color: Color(0xFF10B981), fontSize: 16, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<String>(
                      initialValue: returnReason,
                      dropdownColor: const Color(0xFF27272A),
                      decoration: InputDecoration(
                        labelText: ctx.loc.returnReason,
                        border: const OutlineInputBorder(),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      items: const [
                        DropdownMenuItem(value: 'Size Mismatch (সাইজ অমিল)', child: Text('Size Mismatch (সাইজ অমিল)')),
                        DropdownMenuItem(value: 'Customer Exchange (বিনিময়)', child: Text('Customer Exchange (বিনিময়)')),
                        DropdownMenuItem(value: 'Defective Fabric / Stitching (ত্রুটিপূর্ণ)', child: Text('Defective Fabric / Stitching (ত্রুটিপূর্ণ)')),
                        DropdownMenuItem(value: 'Customer Return (ফেরত)', child: Text('Customer Return (ফেরত)')),
                        DropdownMenuItem(value: 'Other Reason (অন্যান্য কারণ)', child: Text('Other Reason (অন্যান্য কারণ)')),
                      ],
                      onChanged: (val) {
                        if (val != null) setDialogState(() => returnReason = val);
                      },
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: remarksController,
                      style: const TextStyle(color: Colors.white, fontSize: 13),
                      decoration: InputDecoration(
                        labelText: ctx.loc.notes,
                        border: const OutlineInputBorder(),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                child: Text(ctx.loc.cancel.toUpperCase(), style: const TextStyle(color: Colors.grey)),
              ),
              ElevatedButton.icon(
                icon: isSubmitting
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.black))
                    : const Icon(Icons.check, size: 16, color: Colors.black),
                label: Text(ctx.loc.confirmReturn.toUpperCase(), style: const TextStyle(color: Colors.black, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFBBF24)),
                onPressed: (isSubmitting || totalReturnAmount <= 0)
                    ? null
                    : () async {
                        final itemsToReturn = <Map<String, dynamic>>[];
                        returnQtys.forEach((code, qty) {
                          if (qty > 0) {
                            itemsToReturn.add({'item_code': code, 'qty': qty});
                          }
                        });

                        setDialogState(() => isSubmitting = true);
                        try {
                          final remarks = '$returnReason - ${remarksController.text.trim()}';
                          final res = await widget.apiService.createSalesReturn(
                            invoiceId: invoice.id,
                            items: itemsToReturn,
                            remarks: remarks,
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: const Color(0xFF10B981),
                                content: Text([
                                  'Return processed: ${res['return_invoice_id'] ?? 'Success'}',
                                  for (final r in (res['refunds'] as List? ?? const []))
                                    'Give back ${r['mode_of_payment']} ${r['amount']}',
                                  if (((res['credit_to_dues'] as num?) ?? 0) > 0) 'Taken off dues ${res['credit_to_dues']}',
                                ].join(' • ')),
                              ),
                            );
                            _loadInvoices(page: _currentPage);
                            _loadDetail(invoice.id);
                            _loadCalendar();
                          }
                        } catch (e) {
                          setDialogState(() => isSubmitting = false);
                          if (mounted) {
                            showErrorBubble(context, 'Failed: $e');
                          }
                        }
                      },
              ),
            ],
          );
        },
      ),
    );
  }

  // ==========================================
  // Calendar Workflow
  // ==========================================
  Future<void> _loadCalendar({int? year, int? month}) async {
    setState(() {
      _isLoadingCalendar = true;
      _calendarError = null;
    });

    final y = year ?? _calendarDate.year;
    final m = month ?? _calendarDate.month;

    try {
      final cal = await widget.apiService.getSalesCalendar(year: y, month: m);
      if (mounted) {
        setState(() {
          _calendarDate = DateTime(y, m);
          _calendarMonth = cal;
          _isLoadingCalendar = false;

          // Retain or select default day
          if (_selectedCalendarDateStr != null && cal.days.containsKey(_selectedCalendarDateStr)) {
            _selectedCalendarDay = cal.days[_selectedCalendarDateStr];
          } else {
            final today = DateTime.now();
            final todayKey = '${y.toString().padLeft(4, '0')}-${m.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
            if (cal.days.containsKey(todayKey)) {
              _selectedCalendarDateStr = todayKey;
              _selectedCalendarDay = cal.days[todayKey];
            } else if (cal.days.isNotEmpty) {
              final activeKey = cal.days.keys.firstWhere((k) => cal.days[k]!.hasSales, orElse: () => cal.days.keys.first);
              _selectedCalendarDateStr = activeKey;
              _selectedCalendarDay = cal.days[activeKey];
            }
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _calendarError = e.toString().replaceAll('Exception: ', '');
          _isLoadingCalendar = false;
        });
      }
    }
  }

  Future<void> _loadHistoricalRecords({int page = 1}) async {
    setState(() => _isLoadingHistorical = true);
    try {
      final res = await widget.apiService.getHistoricalSales(page: page, pageLength: 15);
      if (mounted) {
        setState(() {
          _historicalRecords = res['records'] as List<HistoricalSaleListItem>;
          _historicalTotalCount = res['total_count'] as int;
          _historicalCurrentPage = page;
          _isLoadingHistorical = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingHistorical = false);
      }
    }
  }

  Future<void> _deleteHistoricalSale(String name, String date) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1F1F23),
        title: Text(context.loc.deleteHistoricalSale, style: TextStyle(color: Colors.white)),
        content: Text(
          'Are you sure you want to delete historical Halkhata record for $date?\nThis will remove it from the calendar and historical reports.',
          style: const TextStyle(color: Color(0xFFA1A1AA)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(context.loc.cancel.toUpperCase(), style: TextStyle(color: Colors.grey)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(context.loc.deleteRecord, style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await widget.apiService.deleteHistoricalSales(names: [name]);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Deleted historical record for $date')),
          );
          _loadCalendar(year: _calendarDate.year, month: _calendarDate.month);
          _loadHistoricalRecords(page: _historicalCurrentPage);
        }
      } catch (e) {
        if (mounted) {
          showErrorBubble(context, 'Error: $e');
        }
      }
    }
  }

  // ==========================================
  // Historical Import Dialog
  // ==========================================
  void _showHistoricalImportDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _HistoricalImportWizardDialog(
        apiService: widget.apiService,
        onImportSuccess: () {
          _loadCalendar(year: _calendarDate.year, month: _calendarDate.month);
          _loadHistoricalRecords(page: 1);
          _loadInvoices(page: 1);
        },
      ),
    );
  }

  // ==========================================
  // Build Methods
  // ==========================================
  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF09090B),
      child: Column(
        children: [
          _buildHeader(),
          if (_currentViewIndex == 0) ...[
            _buildFilters(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 3, child: _buildInvoiceTable()),
                  const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                  Expanded(flex: 2, child: _buildDetailPanel()),
                ],
              ),
            ),
          ] else ...[
            Expanded(child: _buildSalesCalendarView()),
          ],
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final isBn = LocalizationService().isBangla;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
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
          // Left: Title + Mode Toggle
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.receipt_long, color: Color(0xFFE11D48), size: 24),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.loc.salesHistory,
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  Text(
                    _currentViewIndex == 0
                        ? (isBn ? '${LocalizationService().formatNumber(_totalCount)}টি চালান সংরক্ষিত' : '$_totalCount recorded in ERPNext')
                        : '${isBn ? LocalizationService().formatNumber(_calendarMonth?.activeDaysCount ?? 0) : (_calendarMonth?.activeDaysCount ?? 0)} ${isBn ? "দিন সক্রিয়" : "active days"}',
                    style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                  ),
                ],
              ),
              const SizedBox(width: 16),
              // Segmented View Toggle
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                padding: const EdgeInsets.all(3),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildTabButton(0, context.loc.tabInvoices, Icons.receipt_outlined),
                    _buildTabButton(1, context.loc.tabCalendar, Icons.calendar_month_outlined),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              OnlineOrdersButton(apiService: widget.apiService),
            ],
          ),

          // Right: Action Buttons
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ElevatedButton.icon(
                onPressed: () => _openEmergencySaleCorrection(),
                icon: const Icon(Icons.build_circle_outlined, size: 15, color: Colors.white),
                label: Text(
                  LocalizationService().isBangla ? 'জরুরি বিক্রয় সংশোধন' : 'Emergency Correction',
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFE11D48),
                  side: const BorderSide(color: Color(0xFFF43F5E)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _showHistoricalImportDialog,
                icon: const Icon(Icons.upload_file, size: 15, color: Colors.white),
                label: Text(context.loc.importSales, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1F1F23),
                  side: const BorderSide(color: Color(0xFF27272A)),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
              if (widget.onReturnHome != null) ...[
                const SizedBox(width: 10),
                ElevatedButton.icon(
                  onPressed: widget.onReturnHome,
                  icon: const Icon(Icons.storefront, size: 15, color: Colors.white),
                  label: Text(context.loc.returnToPos, style: const TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF1F1F23),
                    side: const BorderSide(color: Color(0xFF27272A)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton(int index, String label, IconData icon) {
    final isSelected = _currentViewIndex == index;
    return InkWell(
      onTap: () {
        setState(() => _currentViewIndex = index);
        if (index == 1) {
          _loadCalendar();
        }
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFE11D48) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            Icon(icon, size: 15, color: isSelected ? Colors.white : const Color(0xFFA1A1AA)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilters() {
    final isBn = LocalizationService().isBangla;
    final statusMap = {
      'All': isBn ? 'সকল' : 'All',
      'Paid': isBn ? 'পরিশোধিত' : 'Paid',
      'Unpaid': isBn ? 'বকেয়া' : 'Unpaid',
      'Draft': isBn ? 'খসড়া' : 'Draft',
      'Cancelled': isBn ? 'বাতিলকৃত' : 'Cancelled',
    };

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
                  hintText: isBn ? 'চালান নম্বর, গ্রাহক বা ক্যাশিয়ার দিয়ে খুঁজুন...' : 'Search by Invoice #, Customer, or Cashier...',
                  hintStyle: const TextStyle(color: Color(0xFF71717A), fontSize: 13),
                  prefixIcon: const Icon(Icons.search, size: 18, color: Color(0xFFA1A1AA)),
                  filled: true,
                  fillColor: const Color(0xFF1F1F23),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                ),
                onSubmitted: (_) => _loadInvoices(page: 1),
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (_filterDate != null) ...[
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF2A080A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFE11D48)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.event, size: 15, color: Color(0xFFE11D48)),
                  const SizedBox(width: 6),
                  Text(
                    isBn ? 'তারিখ: ${LocalizationService().toBengaliDigits(_filterDate!)}' : 'Date: $_filterDate',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(Icons.close, size: 14, color: Colors.white70),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                    onPressed: () {
                      setState(() => _filterDate = null);
                      _loadInvoices(page: 1);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
          ],
          Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1F1F23),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _selectedStatus,
                dropdownColor: const Color(0xFF1F1F23),
                style: const TextStyle(fontSize: 13, color: Colors.white),
                items: ['All', 'Paid', 'Unpaid', 'Draft', 'Cancelled'].map((s) {
                  return DropdownMenuItem(value: s, child: Text(statusMap[s] ?? s));
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _selectedStatus = val);
                    _loadInvoices(page: 1);
                  }
                },
              ),
            ),
          ),
          const SizedBox(width: 12),
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFFA1A1AA)),
            tooltip: context.loc.refresh,
            onPressed: () => _loadInvoices(page: _currentPage),
          ),
        ],
      ),
    );
  }

  Widget _buildInvoiceTable() {
    if (_isLoading && _invoices.isEmpty) { // a reload keeps the old list on screen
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
            ElevatedButton(onPressed: () => _loadInvoices(), child: Text(context.loc.retry)),
          ],
        ),
      );
    }

    if (_invoices.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inbox_outlined, color: Color(0xFF71717A), size: 48),
            SizedBox(height: 12),
            Text(context.loc.noSalesInvoicesFound, style: TextStyle(color: Color(0xFFA1A1AA))),
          ],
        ),
      );
    }

    return Column(
      children: [
        Expanded(
          child: ListView.separated(
            itemCount: _invoices.length,
            separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
            itemBuilder: (ctx, idx) {
              final inv = _invoices[idx];
              final isSelected = _selectedDetail?.id == inv.id;

              return InkWell(
                onTap: () => _loadDetail(inv.id),
                child: Container(
                  color: isSelected ? const Color(0xFF1F1F23) : Colors.transparent,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: inv.isPos ? const Color(0xFF2A080A) : const Color(0xFF1F1F23),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Icon(
                          inv.isPos ? Icons.point_of_sale : Icons.receipt,
                          size: 18,
                          color: inv.isPos ? const Color(0xFFE11D48) : const Color(0xFFA1A1AA),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              inv.id,
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.white),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${inv.customerName} • ${inv.postingDate}',
                              style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                            ),
                          ],
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            taka(inv.grandTotal),
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.white),
                          ),
                          const SizedBox(height: 4),
                          _buildStatusBadge(inv.status),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        _buildPagination(),
      ],
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg = const Color(0xFF27272A);
    Color fg = Colors.white;
    final isBn = LocalizationService().isBangla;

    String displayStatus = status;
    if (status == 'Paid') {
      bg = const Color(0xFF064E3B);
      fg = const Color(0xFF34D399);
      displayStatus = isBn ? 'পরিশোধিত' : 'Paid';
    } else if (status == 'Cancelled') {
      bg = const Color(0xFF450A0A);
      fg = const Color(0xFFF87171);
      displayStatus = isBn ? 'বাতিলকৃত' : 'Cancelled';
    } else if (status == 'Unpaid') {
      bg = const Color(0xFF78350F);
      fg = const Color(0xFFFBBF24);
      displayStatus = isBn ? 'বকেয়া' : 'Unpaid';
    } else if (status == 'Draft') {
      displayStatus = isBn ? 'খসড়া' : 'Draft';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
      child: Text(displayStatus, style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg)),
    );
  }

  Widget _buildPagination() {
    final totalPages = (_totalCount / 15).ceil();
    if (totalPages <= 1) return const SizedBox.shrink();
    final isBn = LocalizationService().isBangla;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF141417),
        border: Border(top: BorderSide(color: Color(0xFF27272A))),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            isBn
                ? 'পৃষ্ঠা ${LocalizationService().formatNumber(_currentPage)} / ${LocalizationService().formatNumber(totalPages)}'
                : 'Page $_currentPage of $totalPages',
            style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
          ),
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left, size: 20),
                onPressed: _currentPage > 1 ? () => _loadInvoices(page: _currentPage - 1) : null,
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right, size: 20),
                onPressed: _currentPage < totalPages ? () => _loadInvoices(page: _currentPage + 1) : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPanel() {
    if (_isLoadingDetail) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    final d = _selectedDetail;
    if (d == null) {
      return Center(
        child: Text(
          LocalizationService().isBangla ? 'বিস্তারিত দেখতে একটি চালান নির্বাচন করুন' : 'Select an invoice to view details',
          style: const TextStyle(color: Color(0xFF71717A)),
        ),
      );
    }

    return Container(
      color: const Color(0xFF141417),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Detail Header
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      d.id,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    _buildStatusBadge(d.status),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '${d.customerName} • ${d.postingDate} ${d.postingTime}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                ),
                Text(
                  '${LocalizationService().isBangla ? "ক্যাশিয়ার: " : "Cashier: "}${d.cashier}',
                  style: const TextStyle(fontSize: 12, color: Color(0xFFE11D48), fontWeight: FontWeight.w600),
                ),
              ],
            ),
          ),

          // Items Table
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(context.loc.tableItems, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF71717A))),
                const SizedBox(height: 8),
                ...d.items.map((itm) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(itm.itemName, style: const TextStyle(fontSize: 13, color: Colors.white, fontWeight: FontWeight.w500)),
                                Text('${LocalizationService().formatNumber(itm.qty.toInt())} × ${LocalizationService().formatCurrency(itm.rate)}', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                              ],
                            ),
                          ),
                          Text(LocalizationService().formatCurrency(itm.amount), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                        ],
                      ),
                    )),
                const Divider(height: 24, color: Color(0xFF27272A)),

                // Totals
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(context.loc.subtotal, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
                    Text(LocalizationService().formatCurrency(d.netTotal), style: const TextStyle(color: Colors.white, fontSize: 13)),
                  ],
                ),
                if (d.totalDiscount > 0) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(context.loc.discount, style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 13)),
                      Text('-${LocalizationService().formatCurrency(d.totalDiscount)}', style: const TextStyle(color: Color(0xFFF43F5E), fontSize: 13)),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(context.loc.total, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 15)),
                    Text(LocalizationService().formatCurrency(d.grandTotal), style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 16)),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(context.loc.paid, style: const TextStyle(color: Color(0xFF34D399), fontSize: 13)),
                    Text(LocalizationService().formatCurrency(d.paidAmount), style: const TextStyle(color: Color(0xFF34D399), fontSize: 13)),
                  ],
                ),
                if (d.changeAmount > 0) ...[
                  const SizedBox(height: 4),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(context.loc.changeDue, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
                      Text(LocalizationService().formatCurrency(d.changeAmount), style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
                    ],
                  ),
                ],

                if (d.receiptFormattedText != null && d.receiptFormattedText!.isNotEmpty) ...[
                  const Divider(height: 24, color: Color(0xFF27272A)),
                  Text(context.loc.digitalReceipt, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFF71717A))),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1F1F23),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFF27272A)),
                    ),
                    child: Text(
                      d.receiptFormattedText!,
                      style: const TextStyle(fontFamily: 'monospace', fontSize: 11, color: Color(0xFFE0E0E0)),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Detail Actions
          if (d.docstatus == 1)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFF27272A))),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openSalesReturnDialog(d),
                      icon: const Icon(Icons.assignment_return_outlined, size: 16, color: Colors.white),
                      label: Text(context.loc.processSalesReturnTitle.toUpperCase(), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: Color(0xFF27272A)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _openEmergencySaleCorrection(invoiceId: d.id, invoice: d),
                      icon: const Icon(Icons.build_circle_outlined, size: 16, color: Colors.white),
                      label: Text(
                        LocalizationService().isBangla ? 'জরুরি বিক্রয় সংশোধন' : 'EMERGENCY CORRECTION',
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF450A0A),
                        side: const BorderSide(color: Color(0xFFF43F5E)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // ==========================================
  // Calendar View Implementation
  // ==========================================
  Widget _buildSalesCalendarView() {
    if (_isLoadingCalendar) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFE11D48)));
    }

    if (_calendarError != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 36),
            const SizedBox(height: 12),
            Text(_calendarError!, style: const TextStyle(color: Color(0xFFF43F5E))),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: () => _loadCalendar(), child: Text(context.loc.retry)),
          ],
        ),
      );
    }

    final cal = _calendarMonth;
    if (cal == null) {
      return Center(child: Text(context.loc.noCalendarData, style: TextStyle(color: Color(0xFFA1A1AA))));
    }

    return Column(
      children: [
        // Sub-bar: Month switcher, sub-view toggle, and KPI badges
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
          color: const Color(0xFF141417),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              // Month Switcher
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.chevron_left, color: Colors.white),
                    tooltip: context.loc.previousMonth,
                    onPressed: () {
                      var prevMonth = cal.month - 1;
                      var prevYear = cal.year;
                      if (prevMonth < 1) {
                        prevMonth = 12;
                        prevYear--;
                      }
                      _loadCalendar(year: prevYear, month: prevMonth);
                    },
                  ),
                  Text(
                    '${cal.monthName} ${cal.year}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right, color: Colors.white),
                    tooltip: context.loc.nextMonth,
                    onPressed: () {
                      var nextMonth = cal.month + 1;
                      var nextYear = cal.year;
                      if (nextMonth > 12) {
                        nextMonth = 1;
                        nextYear++;
                      }
                      _loadCalendar(year: nextYear, month: nextMonth);
                    },
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () {
                      final now = DateTime.now();
                      _loadCalendar(year: now.year, month: now.month);
                    },
                    icon: const Icon(Icons.today, size: 14, color: Color(0xFFE11D48)),
                    label: Text(context.loc.today, style: TextStyle(color: Color(0xFFE11D48), fontSize: 12)),
                  ),
                ],
              ),

              // KPI Badges
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  _buildCalendarKpiBadge('Total Sales', taka(cal.totalSales), const Color(0xFF34D399)),
                  _buildCalendarKpiBadge('Live POS', '${taka(cal.liveSales)} (${cal.liveInvoicesCount})', const Color(0xFF10B981)),
                  _buildCalendarKpiBadge('Historical Halkhata', '${taka(cal.historicalSales)} (${cal.historicalDaysCount} days)', const Color(0xFFA78BFA)),
                  _buildCalendarKpiBadge('Active Days', '${cal.activeDaysCount} / ${cal.daysInMonth}', const Color(0xFF60A5FA)),
                ],
              ),

              // Sub-view Toggle
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF1F1F23),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFF27272A)),
                ),
                padding: const EdgeInsets.all(2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildSubViewButton(0, 'Calendar Grid', Icons.grid_view),
                    _buildSubViewButton(1, 'Halkhata Records (${cal.historicalDaysCount})', Icons.list_alt),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Body Content
        Expanded(
          child: _calendarSubView == 0
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: _buildCalendarGrid(cal)),
                    const VerticalDivider(width: 1, color: Color(0xFF27272A)),
                    Expanded(flex: 2, child: _buildSelectedDayInspector(cal)),
                  ],
                )
              : _buildHistoricalRecordsTable(),
        ),
      ],
    );
  }

  Widget _buildSubViewButton(int idx, String label, IconData icon) {
    final isSelected = _calendarSubView == idx;
    return InkWell(
      onTap: () {
        setState(() => _calendarSubView = idx);
        if (idx == 1 && _historicalRecords.isEmpty) {
          _loadHistoricalRecords(page: 1);
        }
      },
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF27272A) : Colors.transparent,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          children: [
            Icon(icon, size: 14, color: isSelected ? Colors.white : const Color(0xFFA1A1AA)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? Colors.white : const Color(0xFFA1A1AA),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarKpiBadge(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: const Color(0xFF1F1F23),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text('$label: ', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
          Text(value, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }

  Widget _buildCalendarGrid(SalesCalendarMonth cal) {
    final weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final offset = cal.firstDayWeekday; // 0=Mon..6=Sun
    final totalCells = offset + cal.daysInMonth;
    final rowCount = (totalCells / 7).ceil();

    return Column(
      children: [
        // Weekday Header
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
          color: const Color(0xFF181818),
          child: Row(
            children: weekdayNames.map((w) {
              final isWeekend = w == 'Fri';
              return Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: isWeekend ? const Color(0xFFE11D48) : const Color(0xFFA1A1AA),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // Grid Cells
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: rowCount * 7,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 1.15,
            ),
            itemBuilder: (ctx, index) {
              if (index < offset || index >= offset + cal.daysInMonth) {
                return Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF141417).withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(8),
                  ),
                );
              }

              final dayNum = index - offset + 1;
              final dateStr = '${cal.year.toString().padLeft(4, '0')}-${cal.month.toString().padLeft(2, '0')}-${dayNum.toString().padLeft(2, '0')}';
              final dayData = cal.days[dateStr];

              final isToday = DateTime.now().year == cal.year && DateTime.now().month == cal.month && DateTime.now().day == dayNum;
              final isSelected = _selectedCalendarDateStr == dateStr;

              return InkWell(
                onTap: () {
                  setState(() {
                    _selectedCalendarDateStr = dateStr;
                    _selectedCalendarDay = dayData;
                  });
                },
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  decoration: BoxDecoration(
                    color: isSelected ? const Color(0xFF261214) : const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isSelected
                          ? const Color(0xFFE11D48)
                          : isToday
                              ? const Color(0xFFE11D48)
                              : const Color(0xFF27272A),
                      width: isSelected || isToday ? 2 : 1,
                    ),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Top: Day number + Today Tag
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '$dayNum',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isToday ? FontWeight.bold : FontWeight.w600,
                              color: isToday ? const Color(0xFFF43F5E) : Colors.white,
                            ),
                          ),
                          if (dayData != null && dayData.hasSales)
                            _buildSalesTypeIndicator(dayData.salesType),
                        ],
                      ),

                      // Bottom: Sales Amount
                      if (dayData != null && dayData.hasSales)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              takaShort(dayData.totalSales),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF34D399),
                              ),
                            ),
                            if (dayData.salesType == 'mixed')
                              Text(
                                'POS+Halkhata',
                                style: TextStyle(fontSize: 9, color: Colors.purple.shade200),
                              )
                            else if (dayData.salesType == 'historical')
                              Text(
                                'Halkhata',
                                style: TextStyle(fontSize: 9, color: Colors.purple.shade300),
                              )
                            else
                              Text(
                                '${dayData.liveCount} sale(s)',
                                style: const TextStyle(fontSize: 9, color: Color(0xFFA1A1AA)),
                              ),
                          ],
                        )
                      else
                        const Text(
                          '—',
                          style: TextStyle(fontSize: 11, color: Color(0xFF3F3F46)),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildSalesTypeIndicator(String salesType) {
    Color dotColor = Colors.grey;
    String tag = '';
    if (salesType == 'live') {
      dotColor = const Color(0xFF10B981);
      tag = 'LIVE';
    } else if (salesType == 'historical') {
      dotColor = const Color(0xFFA78BFA);
      tag = 'HIST';
    } else if (salesType == 'mixed') {
      dotColor = const Color(0xFF38BDF8);
      tag = 'MIX';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: dotColor.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: dotColor.withValues(alpha: 0.5), width: 0.5),
      ),
      child: Text(
        tag,
        style: TextStyle(fontSize: 8, fontWeight: FontWeight.bold, color: dotColor),
      ),
    );
  }

  Widget _buildSelectedDayInspector(SalesCalendarMonth cal) {
    final dayStr = _selectedCalendarDateStr;
    final day = _selectedCalendarDay;

    if (dayStr == null || day == null) {
      return Center(
        child: Text(context.loc.selectDateCalendarPrompt, style: TextStyle(color: Color(0xFF71717A))),
      );
    }

    return Container(
      color: const Color(0xFF141417),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Inspector Header
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFF27272A))),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      dayStr,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                    _buildSalesTypeIndicator(day.salesType),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(context.loc.totalDaySales, style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13)),
                    Text(
                      taka(day.totalSales),
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF34D399)),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Inspector Body
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                // 1. Live POS Transactions Section
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2E2E2E)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.point_of_sale, size: 16, color: Color(0xFF10B981)),
                              SizedBox(width: 8),
                              Text(context.loc.livePosInvoices, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                            ],
                          ),
                          Text(taka(day.liveTotal), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF10B981))),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (day.liveCount > 0) ...[
                        Text('${day.liveCount} invoice(s) recorded:', style: const TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                        const SizedBox(height: 8),
                        ...day.liveInvoices.map((inv) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(inv['name']?.toString() ?? '', style: const TextStyle(fontSize: 12, color: Colors.white70)),
                                  Text('৳${((inv['amount'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
                                ],
                              ),
                            )),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: () {
                            setState(() {
                              _currentViewIndex = 0;
                              _filterDate = dayStr;
                              _loadInvoices(page: 1);
                            });
                          },
                          icon: const Icon(Icons.filter_alt, size: 14, color: Colors.white),
                          label: Text(context.loc.filterInvoicesDate, style: TextStyle(color: Colors.white, fontSize: 12)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1F1F23),
                            side: const BorderSide(color: Color(0xFF27272A)),
                            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
                          ),
                        ),
                      ] else ...[
                        Text(context.loc.noLivePosInvoicesDate, style: TextStyle(fontSize: 11, color: Color(0xFF71717A))),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 2. Historical Halkhata Section
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1A1A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2E2E2E)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.menu_book, size: 16, color: Color(0xFFA78BFA)),
                              SizedBox(width: 8),
                              Text(context.loc.halkhataEntry, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.white)),
                            ],
                          ),
                          Text(taka(day.historicalTotal), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFFA78BFA))),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (day.historicalTotal > 0 || day.historicalNotes.isNotEmpty) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(context.loc.cashSalesColon, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                            Text(taka(day.historicalCash), style: const TextStyle(fontSize: 12, color: Colors.white)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(context.loc.creditDueColon, style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA))),
                            Text(taka(day.historicalCredit), style: const TextStyle(fontSize: 12, color: Color(0xFFFBBF24))),
                          ],
                        ),
                        if (day.historicalNotes.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(context.loc.notesColon, style: TextStyle(fontSize: 11, color: Color(0xFFA1A1AA))),
                          const SizedBox(height: 2),
                          Text(day.historicalNotes, style: const TextStyle(fontSize: 12, color: Colors.white)),
                        ],
                        const SizedBox(height: 14),
                        OutlinedButton.icon(
                          onPressed: () {
                            // Find historical record ID by date
                            final rec = _historicalRecords.firstWhere(
                              (r) => r.salesDate == dayStr,
                              orElse: () => HistoricalSaleListItem(
                                name: dayStr,
                                salesDate: dayStr,
                                totalSales: day.historicalTotal,
                                cashSales: day.historicalCash,
                                creditSales: day.historicalCredit,
                                notes: day.historicalNotes,
                                source: '',
                                importBatch: '',
                                creation: '',
                              ),
                            );
                            _deleteHistoricalSale(rec.name, dayStr);
                          },
                          icon: const Icon(Icons.delete_outline, size: 14, color: Color(0xFFF43F5E)),
                          label: Text(context.loc.deleteHistoricalRecord, style: TextStyle(color: Color(0xFFF43F5E), fontSize: 12)),
                          style: OutlinedButton.styleFrom(
                            side: const BorderSide(color: Color(0xFFF43F5E)),
                          ),
                        ),
                      ] else ...[
                        Text(context.loc.noHistoricalRecordDate, style: TextStyle(fontSize: 11, color: Color(0xFF71717A))),
                        const SizedBox(height: 8),
                        TextButton.icon(
                          onPressed: _showHistoricalImportDialog,
                          icon: const Icon(Icons.add, size: 14, color: Color(0xFFA78BFA)),
                          label: Text(context.loc.importOrAddHistorical, style: TextStyle(color: Color(0xFFA78BFA), fontSize: 12)),
                        ),
                      ],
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

  Widget _buildHistoricalRecordsTable() {
    if (_isLoadingHistorical) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF8B5CF6)));
    }

    if (_historicalRecords.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.menu_book, color: Color(0xFF71717A), size: 48),
            const SizedBox(height: 12),
            Text(context.loc.noImportedHalkhata, style: TextStyle(color: Color(0xFFA1A1AA))),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _showHistoricalImportDialog,
              icon: const Icon(Icons.upload_file, size: 16, color: Colors.white),
              label: Text(context.loc.importSalesNow, style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE11D48)),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
          color: const Color(0xFF141417),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Showing ${_historicalRecords.length} of $_historicalTotalCount Halkhata records',
                style: const TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, size: 16, color: Color(0xFFA1A1AA)),
                tooltip: context.loc.refresh,
                onPressed: () => _loadHistoricalRecords(page: _historicalCurrentPage),
              ),
            ],
          ),
        ),
        // Table Header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          color: const Color(0xFF181818),
          child: const Row(
            children: [
              Expanded(flex: 2, child: Text('DATE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              Expanded(flex: 2, child: Text('TOTAL SALES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              Expanded(flex: 2, child: Text('CASH', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              Expanded(flex: 2, child: Text('CREDIT (বাকি)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              Expanded(flex: 3, child: Text('NOTES', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              Expanded(flex: 2, child: Text('BATCH', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
              SizedBox(width: 48, child: Text('ACTION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Color(0xFFA1A1AA)))),
            ],
          ),
        ),

        // Table Rows
        Expanded(
          child: ListView.separated(
            itemCount: _historicalRecords.length,
            separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
            itemBuilder: (ctx, idx) {
              final r = _historicalRecords[idx];
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                child: Row(
                  children: [
                    Expanded(flex: 2, child: Text(r.salesDate, style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 13))),
                    Expanded(flex: 2, child: Text(taka(r.totalSales), style: const TextStyle(color: Color(0xFF34D399), fontWeight: FontWeight.bold, fontSize: 13))),
                    Expanded(flex: 2, child: Text(taka(r.cashSales), style: const TextStyle(color: Colors.white, fontSize: 13))),
                    Expanded(flex: 2, child: Text(taka(r.creditSales), style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 13))),
                    Expanded(flex: 3, child: Text(r.notes.isEmpty ? '—' : r.notes, style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12))),
                    Expanded(flex: 2, child: Text(r.importBatch.isEmpty ? 'Manual' : r.importBatch, style: const TextStyle(color: Color(0xFF71717A), fontSize: 11))),
                    SizedBox(
                      width: 48,
                      child: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18, color: Color(0xFFF43F5E)),
                        onPressed: () => _deleteHistoricalSale(r.name, r.salesDate),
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
}

// =============================================================================
// HISTORICAL IMPORT WIZARD DIALOG
// =============================================================================
class _HistoricalImportWizardDialog extends StatefulWidget {
  final PosApiService apiService;
  final VoidCallback onImportSuccess;

  const _HistoricalImportWizardDialog({
    required this.apiService,
    required this.onImportSuccess,
  });

  @override
  State<_HistoricalImportWizardDialog> createState() => _HistoricalImportWizardDialogState();
}

class _HistoricalImportWizardDialogState extends State<_HistoricalImportWizardDialog> {
  final TextEditingController _csvTextController = TextEditingController();
  final TextEditingController _sheetUrlController = TextEditingController();
  final TextEditingController _notesController = TextEditingController();

  int _inputTab = 0; // 0 = Paste CSV, 1 = Google Sheets Link
  bool _isValidating = false;
  bool _isImporting = false;
  String? _dialogError;
  HistoricalValidationResult? _validationResult;
  String _duplicateMode = 'skip'; // 'skip' | 'overwrite' | 'abort'

  @override
  void dispose() {
    _csvTextController.dispose();
    _sheetUrlController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _fillSampleCsv() {
    _csvTextController.text =
        'Date,Total Sales,Cash Sales,Credit Sales,Notes\n'
        '2024-01-01,15000,10000,5000,Halkhata opening\n'
        '2024-01-02,12000,8000,4000,Regular sales\n'
        '2024-01-03,18500,15000,3500,Weekend rush\n'
        '2024-01-04,9500,7000,2500,Rainy day';
  }

  Future<void> _validateSpreadsheet() async {
    String? rawCsv;
    String? sheetUrl;
    if (_inputTab == 0) {
      rawCsv = _csvTextController.text.trim();
      if (rawCsv.isEmpty) {
        setState(() => _dialogError = 'Please paste spreadsheet CSV data or insert sample template.');
        return;
      }
    } else {
      sheetUrl = _sheetUrlController.text.trim();
      if (sheetUrl.isEmpty) {
        setState(() => _dialogError = 'Please enter a valid Google Sheets URL.');
        return;
      }
    }

    setState(() {
      _isValidating = true;
      _dialogError = null;
      _validationResult = null;
    });

    try {
      final res = await widget.apiService.parseAndValidateHistoricalSales(
        rawCsvText: rawCsv,
        sheetUrl: sheetUrl,
      );
      if (mounted) {
        setState(() {
          _isValidating = false;
          _validationResult = res;
          if (!res.success) {
            _dialogError = res.errorMessage ?? 'Validation failed.';
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isValidating = false;
          _dialogError = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _executeImport() async {
    final vr = _validationResult;
    if (vr == null || vr.previewRows.isEmpty) return;

    setState(() {
      _isImporting = true;
      _dialogError = null;
    });

    try {
      final res = await widget.apiService.importHistoricalSales(
        rows: vr.previewRows,
        duplicateHandling: _duplicateMode,
        importNotes: _notesController.text.trim(),
      );

      if (mounted) {
        setState(() => _isImporting = false);
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF064E3B),
            content: Text(res['message']?.toString() ?? 'Historical sales imported successfully.'),
          ),
        );
        widget.onImportSuccess();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isImporting = false;
          _dialogError = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF1F1F23),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 820, maxHeight: 650),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.upload_file, color: Color(0xFF8B5CF6), size: 24),
                      SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(context.loc.importHistoricalSpreadsheet,
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.white),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(context.loc.importCsvHelp,
                              style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const Divider(height: 24, color: Color(0xFF27272A)),

            // Error Banner
            if (_dialogError != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFF450A0A),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFF43F5E)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline, color: Color(0xFFF43F5E), size: 20),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_dialogError!, style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 13))),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Content Area: Input or Preview
            Expanded(
              child: _validationResult == null
                  ? _buildInputStep()
                  : _buildPreviewStep(_validationResult!),
            ),

            const Divider(height: 24, color: Color(0xFF27272A)),

            // Footer Actions
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                if (_validationResult != null)
                  TextButton.icon(
                    onPressed: () => setState(() => _validationResult = null),
                    icon: const Icon(Icons.arrow_back, size: 16, color: Colors.white70),
                    label: Text(context.loc.backToEditInput, style: TextStyle(color: Colors.white70)),
                  )
                else
                  TextButton.icon(
                    onPressed: _fillSampleCsv,
                    icon: const Icon(Icons.text_snippet_outlined, size: 16, color: Color(0xFF8B5CF6)),
                    label: Text(context.loc.insertSampleTemplate, style: TextStyle(color: Color(0xFF8B5CF6))),
                  ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(context.loc.cancel, style: TextStyle(color: Colors.grey)),
                    ),
                    const SizedBox(width: 12),
                    if (_validationResult == null)
                      ElevatedButton.icon(
                        onPressed: _isValidating ? null : _validateSpreadsheet,
                        icon: _isValidating
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check_circle_outline, size: 16, color: Colors.white),
                        label: Text(_isValidating ? 'Validating...' : 'Validate & Preview', style: const TextStyle(color: Colors.white)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFFE11D48),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        ),
                      )
                    else
                      ElevatedButton.icon(
                        onPressed: _isImporting || _validationResult!.validCount == 0 ? null : _executeImport,
                        icon: _isImporting
                            ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.cloud_upload_outlined, size: 16, color: Colors.white),
                        label: Text(_isImporting ? 'Importing...' : 'Confirm & Import (${_validationResult!.validCount} rows)', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Mode Switcher: CSV Text vs Google Sheets Link
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          padding: const EdgeInsets.all(4),
          child: Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _inputTab = 0),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: _inputTab == 0 ? const Color(0xFF8B5CF6) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.text_snippet_outlined, size: 16, color: _inputTab == 0 ? Colors.white : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 8),
                        Text(context.loc.pasteCsvText,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _inputTab == 0 ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _inputTab = 1),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: _inputTab == 1 ? const Color(0xFF8B5CF6) : Colors.transparent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    alignment: Alignment.center,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.link, size: 16, color: _inputTab == 1 ? Colors.white : const Color(0xFFA1A1AA)),
                        const SizedBox(width: 8),
                        Text(context.loc.googleSheetsLink,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: _inputTab == 1 ? Colors.white : const Color(0xFFA1A1AA),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (_inputTab == 0) ...[
          Text(context.loc.pasteCsvPrompt,
            style: TextStyle(color: Color(0xFFA1A1AA), fontSize: 13),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF141417),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _csvTextController,
                maxLines: null,
                expands: true,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12, color: Colors.white),
                decoration: const InputDecoration(
                  hintText: 'Date,Total Sales,Cash Sales,Credit Sales,Notes\n2024-01-01,15000,10000,5000,Sample notes',
                  hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 12, color: Color(0xFF555555)),
                  border: InputBorder.none,
                ),
              ),
            ),
          ),
        ] else ...[
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFF141417),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF27272A)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Direct Google Sheets Cloud Import',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Colors.white),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Paste your Google Sheet link below. In Google Sheets, make sure to set sharing to "Anyone with the link can view" or choose File → Share → Publish to web.',
                    style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA), height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _sheetUrlController,
                    style: const TextStyle(fontSize: 13, color: Colors.white),
                    decoration: InputDecoration(
                      labelText: 'Google Sheet URL *',
                      labelStyle: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 12),
                      hintText: 'https://docs.google.com/spreadsheets/d/.../edit#gid=0',
                      hintStyle: const TextStyle(color: Color(0xFF555555), fontSize: 12),
                      prefixIcon: const Icon(Icons.table_chart_outlined, size: 18, color: Color(0xFF8B5CF6)),
                      suffixIcon: _sheetUrlController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear, size: 16, color: Color(0xFFA1A1AA)),
                              onPressed: () => setState(() => _sheetUrlController.clear()),
                            )
                          : null,
                      filled: true,
                      fillColor: const Color(0xFF1F1F23),
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: Color(0xFF27272A))),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1A1A2E),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF4C1D95)),
                    ),
                    child: const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.info_outline, color: Color(0xFFA78BFA), size: 18),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '• Zero OAuth overhead: Tillpost directly extracts the document ID and sheet gid to stream the CSV.\n'
                            '• Works with multi-tab spreadsheets by preserving the #gid parameter.\n'
                            '• Supports English and Bengali column headers automatically.',
                            style: TextStyle(fontSize: 11, color: Color(0xFFDDD6FE), height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPreviewStep(HistoricalValidationResult vr) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Summary Chips Row
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF141417),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Wrap(
            alignment: WrapAlignment.spaceAround,
            spacing: 12,
            runSpacing: 8,
            children: [
              _buildStatChip('Total Rows', '${vr.totalRows}', Colors.white),
              _buildStatChip('Valid Rows', '${vr.validCount}', const Color(0xFF34D399)),
              _buildStatChip('Errors', '${vr.errorCount}', vr.errorCount > 0 ? const Color(0xFFF43F5E) : Colors.grey),
              _buildStatChip('Duplicates in File', '${vr.duplicateInFileCount}', vr.duplicateInFileCount > 0 ? const Color(0xFFFBBF24) : Colors.grey),
              _buildStatChip('Already in Database', '${vr.existingInDbCount}', vr.existingInDbCount > 0 ? const Color(0xFF60A5FA) : Colors.grey),
              _buildStatChip('Total Sum', taka(vr.totalSalesSum), const Color(0xFF34D399)),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Duplicate Handling Selection
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF181818),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              const Text('Duplicate Dates Resolution: ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
              _buildDupRadio('skip', 'Skip duplicates (Recommended)'),
              _buildDupRadio('overwrite', 'Overwrite existing'),
              _buildDupRadio('abort', 'Abort import'),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Errors Accordion (if any)
        if (vr.errors.isNotEmpty) ...[
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFF2A080A),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFF43F5E).withValues(alpha: 0.5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('⚠️ ${vr.errors.length} validation error(s) found (these rows will be skipped):', style: const TextStyle(color: Color(0xFFFCA5A5), fontSize: 12, fontWeight: FontWeight.bold)),
                const SizedBox(height: 6),
                SizedBox(
                  height: 65,
                  child: ListView(
                    children: vr.errors.take(10).map((e) {
                      return Text('Row ${e['row']}: ${e['error']}', style: const TextStyle(fontSize: 11, color: Color(0xFFF87171)));
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],

        // Valid Preview Table
        const Text('Valid Rows Preview (first 50):', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
        const SizedBox(height: 6),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF141417),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: ListView.separated(
              itemCount: vr.previewRows.length,
              separatorBuilder: (ctx, i) => const Divider(height: 1, color: Color(0xFF27272A)),
              itemBuilder: (ctx, idx) {
                final r = vr.previewRows[idx];
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(
                    children: [
                      Expanded(flex: 2, child: Text(r['sales_date']?.toString() ?? '', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold))),
                      Expanded(flex: 2, child: Text('৳${((r['total_sales'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}', style: const TextStyle(color: Color(0xFF34D399), fontSize: 12, fontWeight: FontWeight.bold))),
                      Expanded(flex: 2, child: Text('Cash: ৳${((r['cash_sales'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}', style: const TextStyle(color: Color(0xFFA1A1AA), fontSize: 11))),
                      Expanded(flex: 2, child: Text('Due: ৳${((r['credit_sales'] as num?)?.toDouble() ?? 0).toStringAsFixed(0)}', style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 11))),
                      Expanded(flex: 3, child: Text(r['notes']?.toString() ?? '', style: const TextStyle(color: Color(0xFF71717A), fontSize: 11))),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStatChip(String label, String value, Color color) {
    return Column(
      children: [
        Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
        const SizedBox(height: 2),
        Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFFA1A1AA))),
      ],
    );
  }

  Widget _buildDupRadio(String mode, String label) {
    final isSelected = _duplicateMode == mode;
    return InkWell(
      onTap: () => setState(() => _duplicateMode = mode),
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 16,
              height: 16,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? const Color(0xFF8B5CF6) : const Color(0xFF71717A),
                  width: 2,
                ),
              ),
              child: isSelected
                  ? Center(
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0xFF8B5CF6),
                        ),
                      ),
                    )
                  : null,
            ),
            Text(label, style: TextStyle(fontSize: 12, color: isSelected ? Colors.white : const Color(0xFFA1A1AA))),
          ],
        ),
      ),
    );
  }
}

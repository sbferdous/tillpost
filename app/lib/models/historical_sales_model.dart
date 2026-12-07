class HistoricalSaleListItem {
  final String name;
  final String salesDate;
  final double totalSales;
  final double cashSales;
  final double creditSales;
  final String notes;
  final String source;
  final String importBatch;
  final String creation;

  const HistoricalSaleListItem({
    required this.name,
    required this.salesDate,
    required this.totalSales,
    required this.cashSales,
    required this.creditSales,
    required this.notes,
    required this.source,
    required this.importBatch,
    required this.creation,
  });

  factory HistoricalSaleListItem.fromJson(Map<String, dynamic> json) {
    return HistoricalSaleListItem(
      name: json['name']?.toString() ?? '',
      salesDate: json['sales_date']?.toString() ?? '',
      totalSales: (json['total_sales'] as num?)?.toDouble() ?? 0.0,
      cashSales: (json['cash_sales'] as num?)?.toDouble() ?? 0.0,
      creditSales: (json['credit_sales'] as num?)?.toDouble() ?? 0.0,
      notes: json['notes']?.toString() ?? '',
      source: json['source']?.toString() ?? 'Historical Import',
      importBatch: json['import_batch']?.toString() ?? '',
      creation: json['creation']?.toString() ?? '',
    );
  }
}

class HistoricalValidationResult {
  final bool success;
  final List<String> headers;
  final Map<String, String> mappedFields;
  final int totalRows;
  final int validCount;
  final int errorCount;
  final int duplicateInFileCount;
  final int existingInDbCount;
  final List<String> existingDates;
  final List<Map<String, dynamic>> errors;
  final List<Map<String, dynamic>> previewRows;
  final double totalSalesSum;
  final String? errorMessage;

  const HistoricalValidationResult({
    required this.success,
    required this.headers,
    required this.mappedFields,
    required this.totalRows,
    required this.validCount,
    required this.errorCount,
    required this.duplicateInFileCount,
    required this.existingInDbCount,
    required this.existingDates,
    required this.errors,
    required this.previewRows,
    required this.totalSalesSum,
    this.errorMessage,
  });

  factory HistoricalValidationResult.fromJson(Map<String, dynamic> json) {
    final rawHeaders = (json['headers'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
    final rawMapped = (json['mapped_fields'] as Map<String, dynamic>?)?.map((k, v) => MapEntry(k, v.toString())) ?? {};
    final rawDates = (json['existing_dates'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
    final rawErrors = (json['errors'] as List<dynamic>?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [];
    final rawPreview = (json['preview_rows'] as List<dynamic>?)?.map((e) => Map<String, dynamic>.from(e as Map)).toList() ?? [];

    return HistoricalValidationResult(
      success: json['success'] == true,
      headers: rawHeaders,
      mappedFields: rawMapped,
      totalRows: (json['total_rows'] as num?)?.toInt() ?? 0,
      validCount: (json['valid_count'] as num?)?.toInt() ?? 0,
      errorCount: (json['error_count'] as num?)?.toInt() ?? 0,
      duplicateInFileCount: (json['duplicate_in_file_count'] as num?)?.toInt() ?? 0,
      existingInDbCount: (json['existing_in_db_count'] as num?)?.toInt() ?? 0,
      existingDates: rawDates,
      errors: rawErrors,
      previewRows: rawPreview,
      totalSalesSum: (json['total_sales_sum'] as num?)?.toDouble() ?? 0.0,
      errorMessage: json['error']?.toString(),
    );
  }
}

class SalesCalendarDay {
  final String date;
  final int day;
  final bool hasSales;
  final String salesType; // 'live' | 'historical' | 'mixed' | 'none'
  final double totalSales;
  final double liveTotal;
  final int liveCount;
  final List<Map<String, dynamic>> liveInvoices;
  final double historicalTotal;
  final double historicalCash;
  final double historicalCredit;
  final String historicalNotes;

  const SalesCalendarDay({
    required this.date,
    required this.day,
    required this.hasSales,
    required this.salesType,
    required this.totalSales,
    required this.liveTotal,
    required this.liveCount,
    required this.liveInvoices,
    required this.historicalTotal,
    required this.historicalCash,
    required this.historicalCredit,
    required this.historicalNotes,
  });

  factory SalesCalendarDay.fromJson(Map<String, dynamic> json) {
    final invs = (json['live_invoices'] as List<dynamic>?)
            ?.map((e) => Map<String, dynamic>.from(e as Map))
            .toList() ??
        [];
    return SalesCalendarDay(
      date: json['date']?.toString() ?? '',
      day: (json['day'] as num?)?.toInt() ?? 1,
      hasSales: json['has_sales'] == true,
      salesType: json['sales_type']?.toString() ?? 'none',
      totalSales: (json['total_sales'] as num?)?.toDouble() ?? 0.0,
      liveTotal: (json['live_total'] as num?)?.toDouble() ?? 0.0,
      liveCount: (json['live_count'] as num?)?.toInt() ?? 0,
      liveInvoices: invs,
      historicalTotal: (json['historical_total'] as num?)?.toDouble() ?? 0.0,
      historicalCash: (json['historical_cash'] as num?)?.toDouble() ?? 0.0,
      historicalCredit: (json['historical_credit'] as num?)?.toDouble() ?? 0.0,
      historicalNotes: json['historical_notes']?.toString() ?? '',
    );
  }
}

class SalesCalendarMonth {
  final int year;
  final int month;
  final String monthName;
  final int daysInMonth;
  final int firstDayWeekday; // 0=Mon..6=Sun
  final Map<String, SalesCalendarDay> days;
  final double totalSales;
  final double liveSales;
  final double historicalSales;
  final int liveInvoicesCount;
  final int historicalDaysCount;
  final int activeDaysCount;

  const SalesCalendarMonth({
    required this.year,
    required this.month,
    required this.monthName,
    required this.daysInMonth,
    required this.firstDayWeekday,
    required this.days,
    required this.totalSales,
    required this.liveSales,
    required this.historicalSales,
    required this.liveInvoicesCount,
    required this.historicalDaysCount,
    required this.activeDaysCount,
  });

  factory SalesCalendarMonth.fromJson(Map<String, dynamic> json) {
    final daysMap = <String, SalesCalendarDay>{};
    if (json['days'] is Map<String, dynamic>) {
      (json['days'] as Map<String, dynamic>).forEach((k, v) {
        if (v is Map<String, dynamic>) {
          daysMap[k] = SalesCalendarDay.fromJson(v);
        }
      });
    }

    final summary = (json['summary'] as Map<String, dynamic>?) ?? {};

    return SalesCalendarMonth(
      year: (json['year'] as num?)?.toInt() ?? DateTime.now().year,
      month: (json['month'] as num?)?.toInt() ?? DateTime.now().month,
      monthName: json['month_name']?.toString() ?? '',
      daysInMonth: (json['days_in_month'] as num?)?.toInt() ?? 30,
      firstDayWeekday: (json['first_day_weekday'] as num?)?.toInt() ?? 0,
      days: daysMap,
      totalSales: (summary['total_sales'] as num?)?.toDouble() ?? 0.0,
      liveSales: (summary['live_sales'] as num?)?.toDouble() ?? 0.0,
      historicalSales: (summary['historical_sales'] as num?)?.toDouble() ?? 0.0,
      liveInvoicesCount: (summary['live_invoices_count'] as num?)?.toInt() ?? 0,
      historicalDaysCount: (summary['historical_days_count'] as num?)?.toInt() ?? 0,
      activeDaysCount: (summary['active_days_count'] as num?)?.toInt() ?? 0,
    );
  }
}

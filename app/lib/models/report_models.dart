// Copyright (c) 2026, Tillpost and contributors
// For license information, please see license.txt

class DailyTrendPoint {
  final String date;
  final double total;
  final double liveTotal;
  final double historicalTotal;
  final int count;
  final bool hasHistorical;

  const DailyTrendPoint({
    required this.date,
    required this.total,
    this.liveTotal = 0.0,
    this.historicalTotal = 0.0,
    required this.count,
    this.hasHistorical = false,
  });

  factory DailyTrendPoint.fromJson(Map<String, dynamic> json) {
    return DailyTrendPoint(
      date: json['date']?.toString() ?? '',
      total: (json['total'] as num?)?.toDouble() ?? 0.0,
      liveTotal: (json['live_total'] as num?)?.toDouble() ?? (json['total'] as num?)?.toDouble() ?? 0.0,
      historicalTotal: (json['historical_total'] as num?)?.toDouble() ?? 0.0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      hasHistorical: json['has_historical'] == true,
    );
  }
}

class CategoryBreakdownItem {
  final String category;
  final double total;
  final double qty;
  final double percentage;

  const CategoryBreakdownItem({
    required this.category,
    required this.total,
    required this.qty,
    required this.percentage,
  });

  factory CategoryBreakdownItem.fromJson(Map<String, dynamic> json) {
    return CategoryBreakdownItem(
      category: json['category']?.toString() ?? 'General',
      total: (json['total'] as num?)?.toDouble() ?? 0.0,
      qty: (json['qty'] as num?)?.toDouble() ?? 0.0,
      percentage: (json['percentage'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class PaymentDistributionItem {
  final String mode;
  final double total;
  final int count;
  final double percentage;

  const PaymentDistributionItem({
    required this.mode,
    required this.total,
    required this.count,
    required this.percentage,
  });

  factory PaymentDistributionItem.fromJson(Map<String, dynamic> json) {
    return PaymentDistributionItem(
      mode: json['mode']?.toString() ?? 'Cash',
      total: (json['total'] as num?)?.toDouble() ?? 0.0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      percentage: (json['percentage'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class TopProductItem {
  final String itemCode;
  final String itemName;
  final double total;
  final double qty;

  const TopProductItem({
    required this.itemCode,
    required this.itemName,
    required this.total,
    required this.qty,
  });

  factory TopProductItem.fromJson(Map<String, dynamic> json) {
    return TopProductItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? json['item_code']?.toString() ?? '',
      total: (json['total'] as num?)?.toDouble() ?? 0.0,
      qty: (json['qty'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class SalesAnalyticsReport {
  final String fromDate;
  final String toDate;
  final double grossSales;
  final double netSales;
  final double liveGrossSales;
  final double historicalGrossSales;
  final double historicalCashSales;
  final double historicalCreditSales;
  final int historicalDaysCount;
  final int invoiceCount;
  final double totalItemsSold;
  final double averageTicket;
  final double grossProfit;
  final double profitMargin;
  final double totalCogs;
  final double todaySales;
  final double yesterdaySales;
  final double dayGrowthPct;
  final double purchasesTotal;
  final int purchasesCount;
  final int lowStockCount;
  final List<Map<String, dynamic>> lowStockItems;
  final bool forecastingInsufficientData;
  final String forecastingMessage;
  final double projectedDailySales;
  final List<Map<String, dynamic>> forecastTrend;
  final List<DailyTrendPoint> dailyTrend;
  final List<CategoryBreakdownItem> categoryBreakdown;
  final List<PaymentDistributionItem> paymentDistribution;
  final List<TopProductItem> topProducts;

  const SalesAnalyticsReport({
    required this.fromDate,
    required this.toDate,
    required this.grossSales,
    required this.netSales,
    this.liveGrossSales = 0.0,
    this.historicalGrossSales = 0.0,
    this.historicalCashSales = 0.0,
    this.historicalCreditSales = 0.0,
    this.historicalDaysCount = 0,
    required this.invoiceCount,
    required this.totalItemsSold,
    required this.averageTicket,
    this.grossProfit = 0.0,
    this.profitMargin = 0.0,
    this.totalCogs = 0.0,
    this.todaySales = 0.0,
    this.yesterdaySales = 0.0,
    this.dayGrowthPct = 0.0,
    this.purchasesTotal = 0.0,
    this.purchasesCount = 0,
    this.lowStockCount = 0,
    this.lowStockItems = const [],
    this.forecastingInsufficientData = true,
    this.forecastingMessage = '',
    this.projectedDailySales = 0.0,
    this.forecastTrend = const [],
    required this.dailyTrend,
    required this.categoryBreakdown,
    required this.paymentDistribution,
    required this.topProducts,
  });

  factory SalesAnalyticsReport.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] as Map<String, dynamic>? ?? {};
    final fcast = json['forecasting'] as Map<String, dynamic>? ?? {};
    final stock = json['stock_summary'] as Map<String, dynamic>? ?? {};
    final purch = json['purchasing_summary'] as Map<String, dynamic>? ?? {};

    return SalesAnalyticsReport(
      fromDate: json['from_date']?.toString() ?? '',
      toDate: json['to_date']?.toString() ?? '',
      grossSales: (summary['gross_sales'] as num?)?.toDouble() ?? 0.0,
      netSales: (summary['net_sales'] as num?)?.toDouble() ?? 0.0,
      liveGrossSales: (summary['live_gross_sales'] as num?)?.toDouble() ?? 0.0,
      historicalGrossSales: (summary['historical_gross_sales'] as num?)?.toDouble() ?? 0.0,
      historicalCashSales: (summary['historical_cash_sales'] as num?)?.toDouble() ?? 0.0,
      historicalCreditSales: (summary['historical_credit_sales'] as num?)?.toDouble() ?? 0.0,
      historicalDaysCount: (summary['historical_days_count'] as num?)?.toInt() ?? 0,
      invoiceCount: (summary['invoice_count'] as num?)?.toInt() ?? 0,
      totalItemsSold: (summary['total_items_sold'] as num?)?.toDouble() ?? 0.0,
      averageTicket: (summary['average_ticket'] as num?)?.toDouble() ?? 0.0,
      grossProfit: (summary['gross_profit'] as num?)?.toDouble() ?? 0.0,
      profitMargin: (summary['profit_margin'] as num?)?.toDouble() ?? 0.0,
      totalCogs: (summary['total_cogs'] as num?)?.toDouble() ?? 0.0,
      todaySales: (summary['today_sales'] as num?)?.toDouble() ?? 0.0,
      yesterdaySales: (summary['yesterday_sales'] as num?)?.toDouble() ?? 0.0,
      dayGrowthPct: (summary['day_growth_pct'] as num?)?.toDouble() ?? 0.0,
      purchasesTotal: (purch['total_purchases'] as num?)?.toDouble() ?? 0.0,
      purchasesCount: (purch['invoice_count'] as num?)?.toInt() ?? 0,
      lowStockCount: (stock['low_stock_count'] as num?)?.toInt() ?? 0,
      lowStockItems: (stock['low_stock_items'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      forecastingInsufficientData: fcast['insufficient_data'] == true,
      forecastingMessage: fcast['message']?.toString() ?? '',
      projectedDailySales: (fcast['projected_daily_sales'] as num?)?.toDouble() ?? 0.0,
      forecastTrend: (fcast['projected_trend'] as List<dynamic>?)
              ?.map((e) => Map<String, dynamic>.from(e as Map))
              .toList() ??
          const [],
      dailyTrend: (json['daily_trend'] as List<dynamic>?)
              ?.map((e) => DailyTrendPoint.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      categoryBreakdown: (json['category_breakdown'] as List<dynamic>?)
              ?.map((e) => CategoryBreakdownItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      paymentDistribution: (json['payment_distribution'] as List<dynamic>?)
              ?.map((e) => PaymentDistributionItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
      topProducts: (json['top_products'] as List<dynamic>?)
              ?.map((e) => TopProductItem.fromJson(e as Map<String, dynamic>))
              .toList() ??
          const [],
    );
  }
}

// ==============================================================================
// Comprehensive BI & Analytics Models
// ==============================================================================

class KpiMetric {
  final String title;
  final double value;
  final double compValue;
  final double delta;
  final double pctChange;
  final String trend; // 'up', 'down', 'neutral'
  final String explanation;
  final String drillDownTarget;
  final String benchmarkStatus; // 'healthy', 'fair', 'warning'

  const KpiMetric({
    required this.title,
    required this.value,
    this.compValue = 0.0,
    this.delta = 0.0,
    this.pctChange = 0.0,
    this.trend = 'neutral',
    this.explanation = '',
    this.drillDownTarget = '',
    this.benchmarkStatus = 'healthy',
  });

  factory KpiMetric.fromJson(Map<String, dynamic> json) {
    return KpiMetric(
      title: json['title']?.toString() ?? '',
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
      compValue: (json['comp_value'] as num?)?.toDouble() ?? 0.0,
      delta: (json['delta'] as num?)?.toDouble() ?? 0.0,
      pctChange: (json['pct_change'] as num?)?.toDouble() ?? 0.0,
      trend: json['trend']?.toString() ?? 'neutral',
      explanation: json['explanation']?.toString() ?? '',
      drillDownTarget: json['drill_down_target']?.toString() ?? '',
      benchmarkStatus: json['benchmark_status']?.toString() ?? 'healthy',
    );
  }
}

class ExecutiveOverviewReport {
  final String preset;
  final String fromDate;
  final String toDate;
  final String compFrom;
  final String compTo;
  final String compareWith;
  final Map<String, KpiMetric> kpis;
  final int insightsCount;
  final int criticalInsightsCount;

  const ExecutiveOverviewReport({
    required this.preset,
    required this.fromDate,
    required this.toDate,
    required this.compFrom,
    required this.compTo,
    required this.compareWith,
    required this.kpis,
    this.insightsCount = 0,
    this.criticalInsightsCount = 0,
  });

  factory ExecutiveOverviewReport.fromJson(Map<String, dynamic> json) {
    final period = json['period'] as Map<String, dynamic>? ?? {};
    final rawKpis = json['kpis'] as Map<String, dynamic>? ?? {};

    final parsedKpis = <String, KpiMetric>{};
    rawKpis.forEach((key, val) {
      if (val is Map<String, dynamic>) {
        parsedKpis[key] = KpiMetric.fromJson(val);
      }
    });

    return ExecutiveOverviewReport(
      preset: period['preset']?.toString() ?? '30d',
      fromDate: period['from_date']?.toString() ?? '',
      toDate: period['to_date']?.toString() ?? '',
      compFrom: period['comp_from']?.toString() ?? '',
      compTo: period['comp_to']?.toString() ?? '',
      compareWith: period['compare_with']?.toString() ?? 'prev_period',
      kpis: parsedKpis,
      insightsCount: (json['insights_count'] as num?)?.toInt() ?? 0,
      criticalInsightsCount: (json['critical_insights_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class BusinessInsight {
  final String id;
  final String priority; // 'Critical', 'High', 'Medium', 'Informational'
  final String category; // 'Inventory', 'Sales', 'Profitability', 'Purchasing', 'Customers', 'Data Health'
  final String title;
  final String explanation;
  final String evidence;
  final String recommendedAction;
  final String actionType;
  final Map<String, dynamic> actionPayload;
  final String status; // 'Active', 'Reviewed', 'Snoozed', 'Dismissed'

  const BusinessInsight({
    required this.id,
    required this.priority,
    required this.category,
    required this.title,
    required this.explanation,
    required this.evidence,
    required this.recommendedAction,
    required this.actionType,
    this.actionPayload = const {},
    this.status = 'Active',
  });

  factory BusinessInsight.fromJson(Map<String, dynamic> json) {
    return BusinessInsight(
      id: json['id']?.toString() ?? '',
      priority: json['priority']?.toString() ?? 'Medium',
      category: json['category']?.toString() ?? 'General',
      title: json['title']?.toString() ?? '',
      explanation: json['explanation']?.toString() ?? '',
      evidence: json['evidence']?.toString() ?? '',
      recommendedAction: json['recommended_action']?.toString() ?? '',
      actionType: json['action_type']?.toString() ?? '',
      actionPayload: json['action_payload'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['action_payload'])
          : const {},
      status: json['status']?.toString() ?? 'Active',
    );
  }
}

class HourlyDistributionItem {
  final String hour;
  final double sales;

  const HourlyDistributionItem({required this.hour, required this.sales});

  factory HourlyDistributionItem.fromJson(Map<String, dynamic> json) {
    return HourlyDistributionItem(
      hour: json['hour']?.toString() ?? '',
      sales: (json['sales'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class DayOfWeekDistributionItem {
  final String day;
  final double sales;

  const DayOfWeekDistributionItem({required this.day, required this.sales});

  factory DayOfWeekDistributionItem.fromJson(Map<String, dynamic> json) {
    return DayOfWeekDistributionItem(
      day: json['day']?.toString() ?? '',
      sales: (json['sales'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class CategoryPerformanceItem {
  final String category;
  final double revenue;
  final double cogs;
  final double grossProfit;
  final double grossMarginPct;
  final double qtySold;
  final double sharePct;

  const CategoryPerformanceItem({
    required this.category,
    required this.revenue,
    required this.cogs,
    required this.grossProfit,
    required this.grossMarginPct,
    required this.qtySold,
    required this.sharePct,
  });

  factory CategoryPerformanceItem.fromJson(Map<String, dynamic> json) {
    return CategoryPerformanceItem(
      category: json['category']?.toString() ?? '',
      revenue: (json['revenue'] as num?)?.toDouble() ?? 0.0,
      cogs: (json['cogs'] as num?)?.toDouble() ?? 0.0,
      grossProfit: (json['gross_profit'] as num?)?.toDouble() ?? 0.0,
      grossMarginPct: (json['gross_margin_pct'] as num?)?.toDouble() ?? 0.0,
      qtySold: (json['qty_sold'] as num?)?.toDouble() ?? 0.0,
      sharePct: (json['share_pct'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class ProductPerformanceItem {
  final String itemCode;
  final String itemName;
  final String category;
  final double revenue;
  final double cogs;
  final double grossProfit;
  final double grossMarginPct;
  final double qtySold;
  final double returnsQty;
  final double returnRatePct;

  const ProductPerformanceItem({
    required this.itemCode,
    required this.itemName,
    required this.category,
    required this.revenue,
    required this.cogs,
    required this.grossProfit,
    required this.grossMarginPct,
    required this.qtySold,
    required this.returnsQty,
    required this.returnRatePct,
  });

  factory ProductPerformanceItem.fromJson(Map<String, dynamic> json) {
    return ProductPerformanceItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      revenue: (json['revenue'] as num?)?.toDouble() ?? 0.0,
      cogs: (json['cogs'] as num?)?.toDouble() ?? 0.0,
      grossProfit: (json['gross_profit'] as num?)?.toDouble() ?? 0.0,
      grossMarginPct: (json['gross_margin_pct'] as num?)?.toDouble() ?? 0.0,
      qtySold: (json['qty_sold'] as num?)?.toDouble() ?? 0.0,
      returnsQty: (json['returns_qty'] as num?)?.toDouble() ?? 0.0,
      returnRatePct: (json['return_rate_pct'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class AgeingBucket {
  final String bucket;
  final String label;
  final double value;
  final double qty;
  final int itemCount;
  final double sharePct;

  const AgeingBucket({
    required this.bucket,
    required this.label,
    required this.value,
    required this.qty,
    required this.itemCount,
    required this.sharePct,
  });

  factory AgeingBucket.fromJson(Map<String, dynamic> json) {
    return AgeingBucket(
      bucket: json['bucket']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      value: (json['value'] as num?)?.toDouble() ?? 0.0,
      qty: (json['qty'] as num?)?.toDouble() ?? 0.0,
      itemCount: (json['item_count'] as num?)?.toInt() ?? 0,
      sharePct: (json['share_pct'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class TurnoverItem {
  final String itemCode;
  final String itemName;
  final String category;
  final double qtyOnHand;
  final double soldLast30d;
  final dynamic daysOnHand;
  final String movementStatus;

  const TurnoverItem({
    required this.itemCode,
    required this.itemName,
    required this.category,
    required this.qtyOnHand,
    required this.soldLast30d,
    required this.daysOnHand,
    required this.movementStatus,
  });

  factory TurnoverItem.fromJson(Map<String, dynamic> json) {
    return TurnoverItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      qtyOnHand: (json['qty_on_hand'] as num?)?.toDouble() ?? 0.0,
      soldLast30d: (json['sold_last_30d'] as num?)?.toDouble() ?? 0.0,
      daysOnHand: json['days_on_hand'],
      movementStatus: json['movement_status']?.toString() ?? '',
    );
  }
}

class DeadStockItem {
  final String itemCode;
  final String itemName;
  final String category;
  final double actualQty;
  final double stockValue;
  final String warehouse;
  final String suggestedAction;

  const DeadStockItem({
    required this.itemCode,
    required this.itemName,
    required this.category,
    required this.actualQty,
    required this.stockValue,
    required this.warehouse,
    required this.suggestedAction,
  });

  factory DeadStockItem.fromJson(Map<String, dynamic> json) {
    return DeadStockItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      actualQty: (json['actual_qty'] as num?)?.toDouble() ?? 0.0,
      stockValue: (json['stock_value'] as num?)?.toDouble() ?? 0.0,
      warehouse: json['warehouse']?.toString() ?? '',
      suggestedAction: json['suggested_action']?.toString() ?? '',
    );
  }
}

class PendingIntakeItem {
  final String itemCode;
  final String itemName;
  final double pendingQty;
  final double estimatedValue;
  final String intakeDate;

  const PendingIntakeItem({
    required this.itemCode,
    required this.itemName,
    required this.pendingQty,
    required this.estimatedValue,
    required this.intakeDate,
  });

  factory PendingIntakeItem.fromJson(Map<String, dynamic> json) {
    return PendingIntakeItem(
      itemCode: json['item_code']?.toString() ?? '',
      itemName: json['item_name']?.toString() ?? '',
      pendingQty: (json['pending_qty'] as num?)?.toDouble() ?? 0.0,
      estimatedValue: (json['estimated_value'] as num?)?.toDouble() ?? 0.0,
      intakeDate: json['intake_date']?.toString() ?? '',
    );
  }
}

class VendorSpendingItem {
  final String vendor;
  final double totalSpent;
  final int invoiceCount;
  final double outstandingDue;
  final double sharePct;

  const VendorSpendingItem({
    required this.vendor,
    required this.totalSpent,
    required this.invoiceCount,
    required this.outstandingDue,
    required this.sharePct,
  });

  factory VendorSpendingItem.fromJson(Map<String, dynamic> json) {
    return VendorSpendingItem(
      vendor: json['vendor']?.toString() ?? '',
      totalSpent: (json['total_spent'] as num?)?.toDouble() ?? 0.0,
      invoiceCount: (json['invoice_count'] as num?)?.toInt() ?? 0,
      outstandingDue: (json['outstanding_due'] as num?)?.toDouble() ?? 0.0,
      sharePct: (json['share_pct'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class VipCustomerItem {
  final String customerId;
  final String customerName;
  final double totalSpent;
  final int visitCount;
  final double avgBasket;

  const VipCustomerItem({
    required this.customerId,
    required this.customerName,
    required this.totalSpent,
    required this.visitCount,
    required this.avgBasket,
  });

  factory VipCustomerItem.fromJson(Map<String, dynamic> json) {
    return VipCustomerItem(
      customerId: json['customer_id']?.toString() ?? '',
      customerName: json['customer_name']?.toString() ?? '',
      totalSpent: (json['total_spent'] as num?)?.toDouble() ?? 0.0,
      visitCount: (json['visit_count'] as num?)?.toInt() ?? 0,
      avgBasket: (json['avg_basket'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class HalkhataBucket {
  final String bucket;
  final String label;
  final double total;
  final int count;
  final double sharePct;

  const HalkhataBucket({
    required this.bucket,
    required this.label,
    required this.total,
    required this.count,
    required this.sharePct,
  });

  factory HalkhataBucket.fromJson(Map<String, dynamic> json) {
    return HalkhataBucket(
      bucket: json['bucket']?.toString() ?? '',
      label: json['label']?.toString() ?? '',
      total: (json['total'] as num?)?.toDouble() ?? 0.0,
      count: (json['count'] as num?)?.toInt() ?? 0,
      sharePct: (json['share_pct'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class DataDiagnosticItem {
  final String code;
  final String severity;
  final String title;
  final String description;
  final int affectedCount;
  final List<String> sampleItems;
  final String actionLabel;
  final String actionTarget;

  const DataDiagnosticItem({
    required this.code,
    required this.severity,
    required this.title,
    required this.description,
    required this.affectedCount,
    required this.sampleItems,
    required this.actionLabel,
    required this.actionTarget,
  });

  factory DataDiagnosticItem.fromJson(Map<String, dynamic> json) {
    return DataDiagnosticItem(
      code: json['code']?.toString() ?? '',
      severity: json['severity']?.toString() ?? 'Info',
      title: json['title']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      affectedCount: (json['affected_count'] as num?)?.toInt() ?? 0,
      sampleItems: (json['sample_items'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? const [],
      actionLabel: json['action_label']?.toString() ?? '',
      actionTarget: json['action_target']?.toString() ?? '',
    );
  }
}

class AiSettingsModel {
  final bool enabled;
  final String provider;
  final String apiEndpoint;
  final String model;
  final int maxTokens;
  final double temperature;
  final int monthlyBudget;
  final int requestsThisMonth;
  final bool anonymizeData;
  final bool hasApiKey;

  const AiSettingsModel({
    required this.enabled,
    required this.provider,
    required this.apiEndpoint,
    required this.model,
    required this.maxTokens,
    required this.temperature,
    required this.monthlyBudget,
    required this.requestsThisMonth,
    required this.anonymizeData,
    required this.hasApiKey,
  });

  factory AiSettingsModel.fromJson(Map<String, dynamic> json) {
    return AiSettingsModel(
      enabled: json['enabled'] == true,
      provider: json['provider']?.toString() ?? 'disabled',
      apiEndpoint: json['api_endpoint']?.toString() ?? 'http://127.0.0.1:3001/v1',
      model: json['model']?.toString() ?? 'gpt-4o-mini',
      maxTokens: (json['max_tokens'] as num?)?.toInt() ?? 1000,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.2,
      monthlyBudget: (json['monthly_budget'] as num?)?.toInt() ?? 1000,
      requestsThisMonth: (json['requests_this_month'] as num?)?.toInt() ?? 0,
      anonymizeData: json['anonymize_data'] != false,
      hasApiKey: json['has_api_key'] == true,
    );
  }
}

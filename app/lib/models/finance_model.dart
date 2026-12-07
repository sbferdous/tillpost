// Copyright (c) 2026, Tillpost and contributors
// Models for Tillpost Money Management & Financial Operations

export 'settings_models.dart' show CashReconciliationModel;

class FinancialAccountItem {
  final String account;
  final String name;
  final String type;
  final String rootType;
  final double balance;

  const FinancialAccountItem({
    required this.account,
    required this.name,
    required this.type,
    required this.rootType,
    required this.balance,
  });

  factory FinancialAccountItem.fromJson(Map<String, dynamic> json) {
    return FinancialAccountItem(
      account: json['account']?.toString() ?? '',
      name: json['name']?.toString() ?? json['account']?.toString() ?? '',
      type: json['type']?.toString() ?? 'Cash',
      rootType: json['root_type']?.toString() ?? 'Asset',
      balance: (json['balance'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class GlEntryItem {
  final String name;
  final String postingDate;
  final String account;
  final double debit;
  final double credit;
  final String voucherType;
  final String voucherNo;
  final String remarks;

  const GlEntryItem({
    required this.name,
    required this.postingDate,
    required this.account,
    required this.debit,
    required this.credit,
    required this.voucherType,
    required this.voucherNo,
    required this.remarks,
  });

  factory GlEntryItem.fromJson(Map<String, dynamic> json) {
    return GlEntryItem(
      name: json['name']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? '',
      account: json['account']?.toString() ?? '',
      debit: (json['debit'] as num?)?.toDouble() ?? 0.0,
      credit: (json['credit'] as num?)?.toDouble() ?? 0.0,
      voucherType: json['voucher_type']?.toString() ?? '',
      voucherNo: json['voucher_no']?.toString() ?? '',
      remarks: json['remarks']?.toString() ?? '',
    );
  }
}


class CanonicalAccountsModel {
  final double shopCash;
  final double pettyCash;
  final double bank;
  final double bkash;
  final double nagad;
  final double cardSettlement;
  final double totalAvailable;

  const CanonicalAccountsModel({
    this.shopCash = 0.0,
    this.pettyCash = 0.0,
    this.bank = 0.0,
    this.bkash = 0.0,
    this.nagad = 0.0,
    this.cardSettlement = 0.0,
    this.totalAvailable = 0.0,
  });

  factory CanonicalAccountsModel.fromJson(Map<String, dynamic> json) {
    return CanonicalAccountsModel(
      shopCash: (json['shop_cash'] as num?)?.toDouble() ?? 0.0,
      pettyCash: (json['petty_cash'] as num?)?.toDouble() ?? 0.0,
      bank: (json['bank'] as num?)?.toDouble() ?? 0.0,
      bkash: (json['bkash'] as num?)?.toDouble() ?? 0.0,
      nagad: (json['nagad'] as num?)?.toDouble() ?? 0.0,
      cardSettlement: (json['card_settlement'] as num?)?.toDouble() ?? 0.0,
      totalAvailable: (json['total_available'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class MoneyFlowModel {
  final double moneyIn;
  final double moneyOut;
  final double netFlow;
  final double inDelta;
  final double inPct;
  final String inTrend;
  final double directExpenses;
  final double supplierSettlements;
  final double customerCollections;
  final double transfers;

  const MoneyFlowModel({
    this.moneyIn = 0.0,
    this.moneyOut = 0.0,
    this.netFlow = 0.0,
    this.inDelta = 0.0,
    this.inPct = 0.0,
    this.inTrend = 'neutral',
    this.directExpenses = 0.0,
    this.supplierSettlements = 0.0,
    this.customerCollections = 0.0,
    this.transfers = 0.0,
  });

  factory MoneyFlowModel.fromJson(Map<String, dynamic> json) {
    return MoneyFlowModel(
      moneyIn: (json['money_in'] as num?)?.toDouble() ?? 0.0,
      moneyOut: (json['money_out'] as num?)?.toDouble() ?? 0.0,
      netFlow: (json['net_flow'] as num?)?.toDouble() ?? 0.0,
      inDelta: (json['in_delta'] as num?)?.toDouble() ?? 0.0,
      inPct: (json['in_pct'] as num?)?.toDouble() ?? 0.0,
      inTrend: json['in_trend']?.toString() ?? 'neutral',
      directExpenses: (json['direct_expenses'] as num?)?.toDouble() ?? 0.0,
      supplierSettlements: (json['supplier_settlements'] as num?)?.toDouble() ?? 0.0,
      customerCollections: (json['customer_collections'] as num?)?.toDouble() ?? 0.0,
      transfers: (json['transfers'] as num?)?.toDouble() ?? 0.0,
    );
  }
}

class PendingAttentionModel {
  final int pendingExpensesCount;
  final double pendingExpensesAmount;
  final double pendingCardSettlementsAmount;
  final int overdueReceivablesCount;
  final double overdueReceivablesAmount;
  final int upcomingPayablesCount;
  final double upcomingPayablesAmount;
  final int unresolvedDiscrepanciesCount;
  final double unresolvedDiscrepanciesAmount;
  final Map<String, dynamic>? activeCashSession;

  const PendingAttentionModel({
    this.pendingExpensesCount = 0,
    this.pendingExpensesAmount = 0.0,
    this.pendingCardSettlementsAmount = 0.0,
    this.overdueReceivablesCount = 0,
    this.overdueReceivablesAmount = 0.0,
    this.upcomingPayablesCount = 0,
    this.upcomingPayablesAmount = 0.0,
    this.unresolvedDiscrepanciesCount = 0,
    this.unresolvedDiscrepanciesAmount = 0.0,
    this.activeCashSession,
  });

  factory PendingAttentionModel.fromJson(Map<String, dynamic> json) {
    final exp = json['pending_expenses'] as Map<String, dynamic>? ?? {};
    final card = json['pending_card_settlements'] as Map<String, dynamic>? ?? {};
    final cust = json['overdue_customer_receivables'] as Map<String, dynamic>? ?? {};
    final supp = json['upcoming_supplier_payables'] as Map<String, dynamic>? ?? {};
    final disc = json['unresolved_cash_discrepancies'] as Map<String, dynamic>? ?? {};

    return PendingAttentionModel(
      pendingExpensesCount: (exp['count'] as num?)?.toInt() ?? 0,
      pendingExpensesAmount: (exp['amount'] as num?)?.toDouble() ?? 0.0,
      pendingCardSettlementsAmount: (card['amount'] as num?)?.toDouble() ?? 0.0,
      overdueReceivablesCount: (cust['count'] as num?)?.toInt() ?? 0,
      overdueReceivablesAmount: (cust['amount'] as num?)?.toDouble() ?? 0.0,
      upcomingPayablesCount: (supp['count'] as num?)?.toInt() ?? 0,
      upcomingPayablesAmount: (supp['amount'] as num?)?.toDouble() ?? 0.0,
      unresolvedDiscrepanciesCount: (disc['count'] as num?)?.toInt() ?? 0,
      unresolvedDiscrepanciesAmount: (disc['amount'] as num?)?.toDouble() ?? 0.0,
      activeCashSession: json['active_cash_session'] as Map<String, dynamic>?,
    );
  }
}

class FinancialOverviewModel {
  final double totalCash;
  final double totalBank;
  final double totalWallets;
  final double totalLiquid;
  final double totalReceivable;
  final double totalPayable;
  final double totalLoans;
  final Map<String, dynamic> purchasingSummary;
  final CanonicalAccountsModel canonicalAccounts;
  final MoneyFlowModel flow;
  final PendingAttentionModel pendingAttention;
  final List<FinancialAccountItem> cashAccounts;
  final List<FinancialAccountItem> bankAccounts;
  final List<FinancialAccountItem> walletAccounts;

  /// Accounts the owner hid from Money (kept for someone else, not in use); not in any total.
  final List<FinancialAccountItem> hiddenAccounts;
  final List<FinancialAccountItem> loanAccounts;
  final List<GlEntryItem> recentGlEntries;

  const FinancialOverviewModel({
    required this.totalCash,
    required this.totalBank,
    this.totalWallets = 0.0,
    required this.totalLiquid,
    required this.totalReceivable,
    required this.totalPayable,
    this.totalLoans = 0.0,
    this.purchasingSummary = const {},
    this.canonicalAccounts = const CanonicalAccountsModel(),
    this.flow = const MoneyFlowModel(),
    this.pendingAttention = const PendingAttentionModel(),
    required this.cashAccounts,
    required this.bankAccounts,
    this.walletAccounts = const [],
    this.hiddenAccounts = const [],
    this.loanAccounts = const [],
    required this.recentGlEntries,
  });

  factory FinancialOverviewModel.fromJson(Map<String, dynamic> json) {
    final summary = json['summary'] as Map<String, dynamic>? ?? {};
    final cashList = (json['cash_accounts'] as List<dynamic>?)
            ?.map((e) => FinancialAccountItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];
    final bankList = (json['bank_accounts'] as List<dynamic>?)
            ?.map((e) => FinancialAccountItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];
    final walletList = (json['wallet_accounts'] as List<dynamic>?)
            ?.map((e) => FinancialAccountItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];
    final loanList = (json['loan_accounts'] as List<dynamic>?)
            ?.map((e) => FinancialAccountItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];
    final glList = (json['recent_gl_entries'] as List<dynamic>?)
            ?.map((e) => GlEntryItem.fromJson(e as Map<String, dynamic>))
            .toList() ??
        [];

    final pSummary = summary['purchasing'] as Map<String, dynamic>? ?? {};
    final flowObj = summary['flow'] as Map<String, dynamic>? ?? {};
    final canonObj = json['canonical_accounts'] as Map<String, dynamic>? ?? {};
    final pendingObj = json['pending_attention'] as Map<String, dynamic>? ?? {};

    return FinancialOverviewModel(
      totalCash: (summary['total_cash'] as num?)?.toDouble() ?? 0.0,
      totalBank: (summary['total_bank'] as num?)?.toDouble() ?? 0.0,
      totalWallets: (summary['total_wallets'] as num?)?.toDouble() ?? 0.0,
      totalLiquid: (summary['total_liquid'] as num?)?.toDouble() ?? 0.0,
      totalReceivable: (summary['total_receivable'] as num?)?.toDouble() ?? 0.0,
      totalPayable: (summary['total_payable'] as num?)?.toDouble() ?? 0.0,
      totalLoans: (summary['total_loans'] as num?)?.toDouble() ?? 0.0,
      purchasingSummary: pSummary,
      canonicalAccounts: CanonicalAccountsModel.fromJson(canonObj),
      flow: MoneyFlowModel.fromJson(flowObj),
      pendingAttention: PendingAttentionModel.fromJson(pendingObj),
      cashAccounts: cashList,
      bankAccounts: bankList,
      walletAccounts: walletList,
      hiddenAccounts: [for (final e in (json['hidden_accounts'] as List<dynamic>?) ?? const []) FinancialAccountItem.fromJson(e as Map<String, dynamic>)],
      loanAccounts: loanList,
      recentGlEntries: glList,
    );
  }
}

class CashbookTransaction {
  final String id;
  final String postingDate;
  final String creation;
  final String voucherType;
  final String voucherNo;
  final String transactionType;
  final String category;
  final String account;
  final String accountName;
  final String party;
  final String partyType;
  final double moneyIn;
  final double moneyOut;
  final double netAmount;
  final double runningBalance;
  final String remarks;

  bool get isIn => moneyIn > 0;
  String get type => moneyIn > 0 ? 'in' : 'out';
  double get amount => moneyIn > 0 ? moneyIn : (moneyOut > 0 ? moneyOut : netAmount.abs());

  const CashbookTransaction({
    required this.id,
    required this.postingDate,
    required this.creation,
    required this.voucherType,
    required this.voucherNo,
    required this.transactionType,
    required this.category,
    required this.account,
    required this.accountName,
    required this.party,
    required this.partyType,
    required this.moneyIn,
    required this.moneyOut,
    required this.netAmount,
    this.runningBalance = 0.0,
    required this.remarks,
  });

  factory CashbookTransaction.fromJson(Map<String, dynamic> json) {
    return CashbookTransaction(
      id: json['id']?.toString() ?? '',
      postingDate: json['posting_date']?.toString() ?? '',
      creation: json['creation']?.toString() ?? '',
      voucherType: json['voucher_type']?.toString() ?? '',
      voucherNo: json['voucher_no']?.toString() ?? '',
      transactionType: json['transaction_type']?.toString() ?? 'General',
      category: json['category']?.toString() ?? 'General',
      account: json['account']?.toString() ?? '',
      accountName: json['account_name']?.toString() ?? json['account']?.toString() ?? '',
      party: json['party']?.toString() ?? '',
      partyType: json['party_type']?.toString() ?? '',
      moneyIn: (json['money_in'] as num?)?.toDouble() ?? 0.0,
      moneyOut: (json['money_out'] as num?)?.toDouble() ?? 0.0,
      netAmount: (json['net_amount'] as num?)?.toDouble() ?? 0.0,
      runningBalance: (json['running_balance'] as num?)?.toDouble() ?? 0.0,
      remarks: json['remarks']?.toString() ?? '',
    );
  }
}

class ExpenseVoucherModel {
  final String name;
  final String clientTxId;
  final String expenseCategory;
  final double amount;
  final String status;
  final String expenseAccount;
  final String paymentAccount;
  final String modeOfPayment;
  final String transactionDate;
  final String recordedBy;
  final String paidBy;
  final String party;
  final String description;
  final String? journalEntry;
  final String? approvedBy;
  final String? rejectionReason;

  const ExpenseVoucherModel({
    required this.name,
    required this.clientTxId,
    required this.expenseCategory,
    required this.amount,
    required this.status,
    required this.expenseAccount,
    required this.paymentAccount,
    this.modeOfPayment = 'Cash',
    required this.transactionDate,
    this.recordedBy = '',
    this.paidBy = '',
    this.party = '',
    this.description = '',
    this.journalEntry,
    this.approvedBy,
    this.rejectionReason,
  });

  factory ExpenseVoucherModel.fromJson(Map<String, dynamic> json) {
    return ExpenseVoucherModel(
      name: json['name']?.toString() ?? '',
      clientTxId: json['client_tx_id']?.toString() ?? '',
      expenseCategory: json['expense_category']?.toString() ?? '',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Draft',
      expenseAccount: json['expense_account']?.toString() ?? '',
      paymentAccount: json['payment_account']?.toString() ?? '',
      modeOfPayment: json['mode_of_payment']?.toString() ?? 'Cash',
      transactionDate: json['transaction_date']?.toString() ?? '',
      recordedBy: json['recorded_by']?.toString() ?? '',
      paidBy: json['paid_by']?.toString() ?? '',
      party: json['party']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      journalEntry: json['journal_entry']?.toString(),
      approvedBy: json['approved_by']?.toString(),
      rejectionReason: json['rejection_reason']?.toString(),
    );
  }
}

class CashSessionModel {
  final String name;
  final String register;
  final String operator;
  final String status;
  final String openedAt;
  final String? closedAt;
  final double openingBalance;
  final double expectedClosing;
  final double countedClosing;
  final double difference;
  final String? discrepancyReason;
  final String discrepancyApprovalStatus;

  String get cashRegister => register;

  const CashSessionModel({
    required this.name,
    required this.register,
    required this.operator,
    required this.status,
    required this.openedAt,
    this.closedAt,
    required this.openingBalance,
    this.expectedClosing = 0.0,
    this.countedClosing = 0.0,
    this.difference = 0.0,
    this.discrepancyReason,
    this.discrepancyApprovalStatus = 'None',
  });

  factory CashSessionModel.fromJson(Map<String, dynamic> json) {
    return CashSessionModel(
      name: json['name']?.toString() ?? '',
      register: json['register']?.toString() ?? '',
      operator: json['operator']?.toString() ?? '',
      status: json['status']?.toString() ?? 'Open',
      openedAt: json['opened_at']?.toString() ?? '',
      closedAt: json['closed_at']?.toString(),
      openingBalance: (json['opening_balance'] as num?)?.toDouble() ?? 0.0,
      expectedClosing: (json['expected_closing'] as num?)?.toDouble() ?? 0.0,
      countedClosing: (json['counted_closing'] as num?)?.toDouble() ?? 0.0,
      difference: (json['difference'] as num?)?.toDouble() ?? 0.0,
      discrepancyReason: json['discrepancy_reason']?.toString(),
      discrepancyApprovalStatus: json['discrepancy_approval_status']?.toString() ?? 'None',
    );
  }
}

class LoanRecordModel {
  final String name;
  final String loanTitle;
  final String lender;
  final String loanType;
  final double principalAmount;
  final double outstandingBalance;
  final double totalPrincipalPaid;
  final double totalInterestPaid;
  final double monthlyEmi;
  final String status;
  final String? disbursementDate;
  final double interestRatePct;
  final String loanAccount;

  double get outstandingPrincipal => outstandingBalance;

  const LoanRecordModel({
    required this.name,
    required this.loanTitle,
    required this.lender,
    required this.loanType,
    required this.principalAmount,
    required this.outstandingBalance,
    required this.totalPrincipalPaid,
    required this.totalInterestPaid,
    required this.monthlyEmi,
    required this.status,
    this.disbursementDate,
    this.interestRatePct = 0.0,
    required this.loanAccount,
  });

  factory LoanRecordModel.fromJson(Map<String, dynamic> json) {
    return LoanRecordModel(
      name: json['name']?.toString() ?? '',
      loanTitle: json['loan_title']?.toString() ?? '',
      lender: json['lender']?.toString() ?? '',
      loanType: json['loan_type']?.toString() ?? 'Bank Loan',
      principalAmount: (json['principal_amount'] as num?)?.toDouble() ?? 0.0,
      outstandingBalance: (json['outstanding_balance'] as num?)?.toDouble() ?? 0.0,
      totalPrincipalPaid: (json['total_principal_paid'] as num?)?.toDouble() ?? 0.0,
      totalInterestPaid: (json['total_interest_paid'] as num?)?.toDouble() ?? 0.0,
      monthlyEmi: (json['monthly_emi'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Active',
      disbursementDate: json['disbursement_date']?.toString(),
      interestRatePct: (json['interest_rate_pct'] as num?)?.toDouble() ?? 0.0,
      loanAccount: json['loan_account']?.toString() ?? '',
    );
  }
}

class ReconciliationRecordModel {
  final String name;
  final String account;
  final String reconciliationType;
  final String statementDate;
  final double statementBalance;
  final double bookBalance;
  final double difference;
  final String status;
  final String notes;
  final String reconciledBy;

  const ReconciliationRecordModel({
    required this.name,
    required this.account,
    required this.reconciliationType,
    required this.statementDate,
    required this.statementBalance,
    required this.bookBalance,
    required this.difference,
    required this.status,
    this.notes = '',
    this.reconciledBy = '',
  });

  factory ReconciliationRecordModel.fromJson(Map<String, dynamic> json) {
    return ReconciliationRecordModel(
      name: json['name']?.toString() ?? '',
      account: json['account']?.toString() ?? '',
      reconciliationType: json['reconciliation_type']?.toString() ?? 'Bank',
      statementDate: json['statement_date']?.toString() ?? '',
      statementBalance: (json['statement_balance'] as num?)?.toDouble() ?? 0.0,
      bookBalance: (json['book_balance'] as num?)?.toDouble() ?? 0.0,
      difference: (json['difference'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Unreconciled',
      notes: json['notes']?.toString() ?? '',
      reconciledBy: json['reconciled_by']?.toString() ?? '',
    );
  }
}

class RecurringObligationModel {
  final String name;
  final String title;
  final String obligationType;
  final double amount;
  final String frequency;
  final int dayOfMonth;
  final String? nextDueDate;
  final bool isActive;
  final String? expenseAccount;
  final String? paymentAccount;
  final String? responsiblePerson;
  final String dueStatus;

  const RecurringObligationModel({
    required this.name,
    required this.title,
    required this.obligationType,
    required this.amount,
    required this.frequency,
    this.dayOfMonth = 1,
    this.nextDueDate,
    this.isActive = true,
    this.expenseAccount,
    this.paymentAccount,
    this.responsiblePerson,
    this.dueStatus = 'Scheduled',
  });

  factory RecurringObligationModel.fromJson(Map<String, dynamic> json) {
    return RecurringObligationModel(
      name: json['name']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      obligationType: json['obligation_type']?.toString() ?? 'Other',
      amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
      frequency: json['frequency']?.toString() ?? 'Monthly',
      dayOfMonth: (json['day_of_month'] as num?)?.toInt() ?? 1,
      nextDueDate: json['next_due_date']?.toString(),
      isActive: json['is_active'] == 1 || json['is_active'] == true,
      expenseAccount: json['expense_account']?.toString(),
      paymentAccount: json['payment_account']?.toString(),
      responsiblePerson: json['responsible_person']?.toString(),
      dueStatus: json['due_status']?.toString() ?? 'Scheduled',
    );
  }
}

class BudgetModel {
  final String name;
  final String month;
  final String category;
  final String expenseAccount;
  final double budgetAmount;
  final double actualSpend;
  final double remaining;
  final double pctConsumed;
  final String status;

  double get monthlyBudget => budgetAmount;
  double get actualSpent => actualSpend;
  double get pctUsed => pctConsumed;

  const BudgetModel({
    required this.name,
    required this.month,
    required this.category,
    required this.expenseAccount,
    required this.budgetAmount,
    required this.actualSpend,
    required this.remaining,
    required this.pctConsumed,
    required this.status,
  });

  factory BudgetModel.fromJson(Map<String, dynamic> json) {
    return BudgetModel(
      name: json['name']?.toString() ?? '',
      month: json['month']?.toString() ?? '',
      category: json['category']?.toString() ?? '',
      expenseAccount: json['expense_account']?.toString() ?? '',
      budgetAmount: (json['budget_amount'] as num?)?.toDouble() ?? 0.0,
      actualSpend: (json['actual_spend'] as num?)?.toDouble() ?? 0.0,
      remaining: (json['remaining'] as num?)?.toDouble() ?? 0.0,
      pctConsumed: (json['pct_consumed'] as num?)?.toDouble() ?? 0.0,
      status: json['status']?.toString() ?? 'Normal',
    );
  }
}

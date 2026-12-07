/// Canonical Bilingual Business Glossary for Tillpost
///
/// Mandate: Professional accounting, inventory, and POS terms must NEVER
/// be dumbed down or replaced with colloquial slang. Instead, terms are
/// presented in standard English and standard professional Bengali,
/// accompanied by explicit plain-language definitions and ERPNext mappings.

class BusinessTerm {
  final String key;
  final String termEnglish;
  final String termBangla;
  final String definitionEnglish;
  final String definitionBangla;
  final String category;
  final String? erpnextDocType;

  const BusinessTerm({
    required this.key,
    required this.termEnglish,
    required this.termBangla,
    required this.definitionEnglish,
    required this.definitionBangla,
    required this.category,
    this.erpnextDocType,
  });

  String getDisplayTerm(bool isBangla) => isBangla ? termBangla : termEnglish;
  String getDefinition(bool isBangla) => isBangla ? definitionBangla : definitionEnglish;
}

class BusinessGlossary {
  static const List<BusinessTerm> terms = [
    BusinessTerm(
      key: 'accounts_receivable',
      termEnglish: 'Accounts Receivable (A/R)',
      termBangla: 'দেনাদার খতিয়ান (প্রাপ্য হিসাব)',
      definitionEnglish: 'Money owed to your business by customers for goods purchased on credit (Halkhata / Dues).',
      definitionBangla: 'বাকিতে বিক্রি করা পণ্যের জন্য গ্রাহকদের নিকট থেকে যে টাকা পাওনা আছে (হালখাতা / বাকি টাকা)।',
      category: 'Accounting',
      erpnextDocType: 'Sales Invoice / Customer',
    ),
    BusinessTerm(
      key: 'accounts_payable',
      termEnglish: 'Accounts Payable (A/P)',
      termBangla: 'পাওনাদার খতিয়ান (প্রদেয় হিসাব)',
      definitionEnglish: 'Money your business owes to suppliers or vendors for goods purchased on credit.',
      definitionBangla: 'পাইকার ও সরবরাহকারীদের কাছ থেকে বাকিতে আনা পণ্যের জন্য যে টাকা দোকানকে পরিশোধ করতে হবে।',
      category: 'Accounting',
      erpnextDocType: 'Purchase Invoice / Supplier',
    ),
    BusinessTerm(
      key: 'gross_profit',
      termEnglish: 'Gross Profit',
      termBangla: 'মোট লাভ (Gross Profit)',
      definitionEnglish: 'Total sales revenue minus the direct cost of purchasing the goods sold (COGS), before operating expenses.',
      definitionBangla: 'মোট বিক্রয় মূল্য থেকে বিক্রিত কাপড়ের পাইকারি ক্রয়মূল্য বাদ দেওয়ার পর উদ্বৃত্ত লাভ (দোকান খরচ বাদ দেওয়ার পূর্বে)।',
      category: 'Finance',
      erpnextDocType: 'Profit and Loss Statement',
    ),
    BusinessTerm(
      key: 'net_profit',
      termEnglish: 'Net Profit',
      termBangla: 'নিট লাভ (Net Profit)',
      definitionEnglish: 'The actual final profit remaining after deducting all operating expenses (rent, salaries, electricity, transport) from gross profit.',
      definitionBangla: 'মোট লাভ থেকে দোকানের যাবতীয় আনুষঙ্গিক খরচ (ভাড়া, বেতন, বিদ্যুৎ, গাড়িভাড়া ইত্যাদি) বাদ দেওয়ার পর প্রকৃত টিকে থাকা লাভ।',
      category: 'Finance',
      erpnextDocType: 'Profit and Loss Statement',
    ),
    BusinessTerm(
      key: 'cogs',
      termEnglish: 'Cost of Goods Sold (COGS)',
      termBangla: 'বিক্রিত পণ্যের ব্যয় (COGS)',
      definitionEnglish: 'The direct wholesale cost of the merchandise that was actually sold during a specific period.',
      definitionBangla: 'নির্দিষ্ট সময়ে যে পণ্যগুলো বিক্রি হয়েছে, সেগুলোর আসল পাইকারি ক্রয়মূল্য।',
      category: 'Accounting',
      erpnextDocType: 'GL Entry / Stock Ledger',
    ),
    BusinessTerm(
      key: 'reconciliation',
      termEnglish: 'Reconciliation',
      termBangla: 'সমন্বয়করণ (Reconciliation)',
      definitionEnglish: 'Comparing recorded ledger transactions against physical cash in the drawer or bank statements to verify 100% agreement.',
      definitionBangla: 'খাতায় বা সফটওয়্যারে থাকা হিসাবের সাথে ড্রয়ারের আসল নগদ টাকা অথবা ব্যাংক অ্যাকাউন্টের ব্যালেন্স মিলিয়ে দেখার প্রক্রিয়া।',
      category: 'Finance',
      erpnextDocType: 'Bank Clearance / Cash Session',
    ),
    BusinessTerm(
      key: 'general_ledger',
      termEnglish: 'General Ledger (GL)',
      termBangla: 'সাধারণ খতিয়ান (General Ledger)',
      definitionEnglish: 'The complete master record of all double-entry financial debit and credit transactions in the business.',
      definitionBangla: 'ব্যবসার যাবতীয় আয়, ব্যয়, দেনা ও পাওনার প্রতিটি ডেবিট ও ক্রেডিট লেনদেনের পূর্ণাঙ্গ হিসাব খতিয়ান।',
      category: 'Accounting',
      erpnextDocType: 'GL Entry',
    ),
    BusinessTerm(
      key: 'payment_entry',
      termEnglish: 'Payment Entry',
      termBangla: 'জমা-খরচ দাখিলা (Payment Entry)',
      definitionEnglish: 'The official voucher recording money coming in from customers or money going out to suppliers and operating expenses.',
      definitionBangla: 'গ্রাহকের নিকট হতে টাকা আদায় অথবা সরবরাহকারী ও অন্যান্য খরচ পরিশোধের অফিসিয়াল ভাউচার।',
      category: 'Accounting',
      erpnextDocType: 'Payment Entry',
    ),
    BusinessTerm(
      key: 'chart_of_accounts',
      termEnglish: 'Chart of Accounts (CoA)',
      termBangla: 'হিসাব তালিকা (Chart of Accounts)',
      definitionEnglish: 'The structured hierarchy of all financial accounts (Assets, Liabilities, Equity, Income, Expenses).',
      definitionBangla: 'ব্যবসার সকল আর্থিক হিসাবের কাঠামোবদ্ধ শ্রেণিবিন্যাস (সম্পদ, দায়, ইকুইটি, আয় ও ব্যয়)।',
      category: 'Accounting',
      erpnextDocType: 'Account',
    ),
    BusinessTerm(
      key: 'inventory_valuation',
      termEnglish: 'Inventory Valuation',
      termBangla: 'মজুত পণ্যের মূল্যায়ন (Inventory Valuation)',
      definitionEnglish: 'The total monetary value of unsold stock currently sitting in the shop warehouse, calculated via Moving Average or FIFO.',
      definitionBangla: 'দোকানের গুদামে বা তাকে থাকা অবিক্রিত কাপড়ের বর্তমান মোট পাইকারি আর্থিক মূল্য।',
      category: 'Inventory',
      erpnextDocType: 'Stock Ledger Entry',
    ),
    BusinessTerm(
      key: 'cash_flow',
      termEnglish: 'Cash Flow',
      termBangla: 'নগদ প্রবাহ (Cash Flow)',
      definitionEnglish: 'The net movement of liquid cash coming into and moving out of the business drawers and bank accounts.',
      definitionBangla: 'দোকানের ক্যাশ ড্রয়ার ও ব্যাংক অ্যাকাউন্টে প্রকৃত নগদ টাকার গমনাগমনের খতিয়ান।',
      category: 'Finance',
      erpnextDocType: 'Cash Flow',
    ),
    BusinessTerm(
      key: 'balance_sheet',
      termEnglish: 'Balance Sheet',
      termBangla: 'উদ্বৃত্তপত্র / আর্থিক অবস্থার বিবরণী (Balance Sheet)',
      definitionEnglish: 'A financial statement summarizing the business assets, liabilities, and owners equity at a single point in time.',
      definitionBangla: 'নির্দিষ্ট তারিখে ব্যবসার মোট আর্থিক সম্পদ, দেনা বা দায় এবং মালিকের মূলধনের সামগ্রিক চিত্র।',
      category: 'Accounting',
      erpnextDocType: 'Balance Sheet',
    ),
    BusinessTerm(
      key: 'profit_and_loss',
      termEnglish: 'Profit & Loss (P&L)',
      termBangla: 'লাভ-ক্ষতি বিবরণী (Profit & Loss)',
      definitionEnglish: 'A financial report summarizing revenues, costs, and expenses incurred during a specific period.',
      definitionBangla: 'নির্দিষ্ট সময়কালে ব্যবসার মোট আয়, পণ্যের খরচ ও পরিচালন ব্যয়ের নিট ফলাফল বা লাভ-ক্ষতির পূর্ণাঙ্গ বিবরণী।',
      category: 'Accounting',
      erpnextDocType: 'Profit and Loss Statement',
    ),
    BusinessTerm(
      key: 'repack',
      termEnglish: 'Repack / Bundle',
      termBangla: 'রিবক্সিং ও নতুন বান্ডিল (Repack Entry)',
      definitionEnglish: 'Stock entry taking wholesale bulk pieces or multipacks and re-bundling or unbundling them into individual retail sale items.',
      definitionBangla: 'পাইকারি থান কাপড় বা মাল্টিপ্যাক খুলে খুচরা বিক্রয়ের উপযোগী আলাদা পিস বা সেটে বিভক্ত করার স্টক এন্ট্রি।',
      category: 'Inventory',
      erpnextDocType: 'Stock Entry (Repack)',
    ),
    BusinessTerm(
      key: 'halkhata',
      termEnglish: 'Halkhata / Customer Ledger',
      termBangla: 'হালখাতা (গ্রাহক বাকি হিসাব)',
      definitionEnglish: 'The traditional Bangladeshi credit ledger tracking individual customer outstanding balances, credit limits, and dues collections.',
      definitionBangla: 'বিশ্বস্ত গ্রাহকদের বাকিতে পণ্য দেওয়া ও কিস্তিতে আদায়ের ঐতিহ্যবাহী বাকির খাতা ও দেনা-পাওনার হিসাব।',
      category: 'Customers',
      erpnextDocType: 'Sales Invoice / Payment Entry',
    ),
    BusinessTerm(
      key: 'cash_session',
      termEnglish: 'Cash Session / Drawer Shift',
      termBangla: 'ক্যাশ সেশন (ড্রয়ার শিফট হিসাব)',
      definitionEnglish: 'The lifecycle of a physical cash drawer shift: opening count, real-time sales/payout tracking, closing physical count, and variance resolution.',
      definitionBangla: 'দোকানের ক্যাশ ড্রয়ারের শুরু থেকে শেষ পর্যন্ত হিসাব: খোলার সময়ের ব্যালেন্স, বেচাকেনা ও ফুটফরমাশ খরচ, এবং দিনশেষে ড্রয়ারের আসল নগদ মিলিয়ে দেখা।',
      category: 'POS',
      erpnextDocType: 'Tillpost Cash Session',
    ),
    BusinessTerm(
      key: 'stock_entry',
      termEnglish: 'Stock Entry',
      termBangla: 'মজুত পণ্যের এন্ট্রি (Stock Entry)',
      definitionEnglish: 'An official inventory movement document for receipts, issues, transfers, manufacturing, or damage write-offs.',
      definitionBangla: 'দোকানে নতুন মাল ঢোকা, গুদাম বদল, ক্ষতিপূরণ বা পণ্য নষ্টের হিসাব অন্তর্ভুক্ত করার অফিসিয়াল রেকর্ড।',
      category: 'Inventory',
      erpnextDocType: 'Stock Entry',
    ),
    BusinessTerm(
      key: 'sales_return',
      termEnglish: 'Sales Return / Exchange',
      termBangla: 'বিক্রয় ফেরত ও বদল (Sales Return & Exchange)',
      definitionEnglish: 'Processing returned clothing from customers, automatically replenishing inventory, reversing general ledger revenue, and balancing payment.',
      definitionBangla: 'গ্রাহকের ফেরত দেওয়া কাপড় গ্রহণ, গোডাউনে মজুত পুনঃসংযোজন এবং হিসাবের খতিয়ানে বিক্রির টাকা সমন্বয় বা বদল করা।',
      category: 'POS',
      erpnextDocType: 'Sales Invoice (is_return=1)',
    ),
  ];

  static BusinessTerm? find(String key) {
    try {
      return terms.firstWhere(
        (t) => t.key.toLowerCase() == key.toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  static List<BusinessTerm> search(String query) {
    if (query.isEmpty) return terms;
    final q = query.toLowerCase();
    return terms.where((t) {
      return t.key.toLowerCase().contains(q) ||
          t.termEnglish.toLowerCase().contains(q) ||
          t.termBangla.toLowerCase().contains(q) ||
          t.definitionEnglish.toLowerCase().contains(q) ||
          t.definitionBangla.toLowerCase().contains(q);
    }).toList();
  }
}

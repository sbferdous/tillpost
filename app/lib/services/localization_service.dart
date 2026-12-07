import 'dart:convert';
import 'dart:io' show Directory, File;
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../l10n/app_localizations.dart';
import '../l10n/app_localizations_bn.dart';
import '../l10n/app_localizations_en.dart';
import 'app_home.dart';

enum AppLanguage {
  english('en', 'English'),
  bangla('bn', 'বাংলা');

  final String code;
  final String displayName;
  const AppLanguage(this.code, this.displayName);
}

class LocalizationService extends ChangeNotifier {
  static final LocalizationService _instance = LocalizationService._internal();
  factory LocalizationService() => _instance;

  LocalizationService._internal() {
    _loadPersistedLanguage();
  }

  AppLanguage _currentLanguage = AppLanguage.english;
  AppLanguage get currentLanguage => _currentLanguage;
  bool get isBangla => _currentLanguage == AppLanguage.bangla;
  Locale get currentLocale => Locale(_currentLanguage.code);

  /// Direct access to current locale string getters without needing BuildContext
  AppLocalizations get strings => isBangla ? AppLocalizationsBn() : AppLocalizationsEn();

  File _resolvePreferencesFile() {
    final home = tillpostHome;
    final tillpostDir = Directory('$home/.tillpost');
    if (!tillpostDir.existsSync()) {
      try {
        tillpostDir.createSync(recursive: true);
      } catch (_) {}
    }
    return File('${tillpostDir.path}/app_preferences.json');
  }

  void _loadPersistedLanguage() {
    try {
      final file = _resolvePreferencesFile();
      if (file.existsSync()) {
        final content = file.readAsStringSync();
        final data = jsonDecode(content);
        if (data is Map && data['language'] != null) {
          final code = data['language'].toString();
          if (code == 'bn') {
            _currentLanguage = AppLanguage.bangla;
          } else if (code == 'en') {
            _currentLanguage = AppLanguage.english;
          }
        }
      }
    } catch (_) {}
  }

  void _persistLanguage() {
    try {
      final file = _resolvePreferencesFile();
      Map<String, dynamic> data = {};
      if (file.existsSync()) {
        try {
          final content = file.readAsStringSync();
          final existing = jsonDecode(content);
          if (existing is Map) {
            data = Map<String, dynamic>.from(existing);
          }
        } catch (_) {}
      }
      data['language'] = _currentLanguage.code;
      file.writeAsStringSync(jsonEncode(data));
    } catch (_) {}
  }

  void setLanguage(AppLanguage lang) {
    if (_currentLanguage != lang) {
      _currentLanguage = lang;
      _persistLanguage();
      notifyListeners();
    }
  }

  void toggleLanguage() {
    setLanguage(isBangla ? AppLanguage.english : AppLanguage.bangla);
  }

  /// Converts Latin digits (0-9) to Bengali digits (০-৯)
  String toBengaliDigits(String input) {
    const englishDigits = ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'];
    const bengaliDigits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];
    var output = input;
    for (int i = 0; i < 10; i++) {
      output = output.replaceAll(englishDigits[i], bengaliDigits[i]);
    }
    return output;
  }

  /// Formats currency with BDT symbol `৳`
  String formatCurrency(num amount, {bool decimal = true}) {
    final formatter = NumberFormat(decimal ? '#,##0.00' : '#,##0', 'en_US');
    final formatted = formatter.format(amount);
    if (isBangla) {
      return '৳ ${toBengaliDigits(formatted)}';
    }
    return '৳ $formatted';
  }

  /// Formats standard integer or decimal numbers
  String formatNumber(num number) {
    final str = number.toString();
    return isBangla ? toBengaliDigits(str) : str;
  }

  /// Formats date
  String formatDate(DateTime date) {
    final str = DateFormat('dd MMM yyyy').format(date);
    return isBangla ? toBengaliDigits(str) : str;
  }

  String t(String key) {
    if (_translations.containsKey(key)) {
      final map = _translations[key]!;
      return isBangla ? (map['bn'] ?? map['en'] ?? key) : (map['en'] ?? key);
    }
    return key;
  }

  static const Map<String, Map<String, String>> _translations = {
    // Nav & Shell
    'nav_home': {'en': 'Home', 'bn': 'হোম'},
    'nav_pos': {'en': 'POS Cashier', 'bn': 'পিওএস ক্যাশিয়ার'},
    'nav_products': {'en': 'Products', 'bn': 'পণ্য ও স্টক'},
    'nav_purchases': {'en': 'Purchases', 'bn': 'পাইকারি ক্রয়'},
    'nav_sales': {'en': 'Sales', 'bn': 'বিক্রয় রশিদ'},
    'nav_customers': {'en': 'Customers', 'bn': 'গ্রাহক ও হালখাতা'},
    'nav_money': {'en': 'Money Ops', 'bn': 'অর্থ ও ক্যাশ লেনদেন'},
    'nav_reports': {'en': 'Reports & BI', 'bn': 'রিপোর্ট ও বিশ্লেষণ'},
    'nav_settings': {'en': 'Settings', 'bn': 'সেটিংস'},

    // Common Actions
    'save': {'en': 'Save', 'bn': 'সংরক্ষণ করুন'},
    'cancel': {'en': 'Cancel', 'bn': 'বাতিল করুন'},
    'delete': {'en': 'Delete', 'bn': 'মুছে ফেলুন'},
    'edit': {'en': 'Edit', 'bn': 'সম্পাদনা করুন'},
    'submit': {'en': 'Submit', 'bn': 'দাখিল করুন'},
    'confirm': {'en': 'Confirm', 'bn': 'নিশ্চিত করুন'},
    'close': {'en': 'Close', 'bn': 'বন্ধ করুন'},
    'search': {'en': 'Search', 'bn': 'অনুসন্ধান করুন'},
    'filter': {'en': 'Filter', 'bn': 'ফিল্টার'},
    'refresh': {'en': 'Refresh', 'bn': 'রিফ্রেশ'},
    'print': {'en': 'Print', 'bn': 'প্রিন্ট করুন'},
    'status': {'en': 'Status', 'bn': 'অবস্থা'},
    'details': {'en': 'Details', 'bn': 'বিস্তারিত'},
    'actions': {'en': 'Actions', 'bn': 'পদক্ষেপ'},
    'all': {'en': 'All', 'bn': 'সকল'},

    // POS Screen
    'pos_search_hint': {'en': 'Search clothing by name, SKU, or barcode...', 'bn': 'নাম, বারকোড বা কোড দিয়ে পোশাক খুঁজুন...'},
    'hold_cart': {'en': 'Hold Cart', 'bn': 'কার্ট হোল্ড করুন'},
    'clear_cart': {'en': 'Clear Cart', 'bn': 'কার্ট খালি করুন'},
    'recall_cart': {'en': 'Recall Cart', 'bn': 'হোল্ড কার্ট আনুন'},
    'cart_items': {'en': 'Cart Items', 'bn': 'কার্টের পণ্যসমূহ'},
    'subtotal': {'en': 'Subtotal', 'bn': 'উপ-মোট'},
    'discount': {'en': 'Discount', 'bn': 'ছাড় / ডিসকাউন্ট'},
    'vat_tax': {'en': 'VAT / Tax', 'bn': 'ভ্যাট / ট্যাক্স'},
    'net_payable': {'en': 'Net Payable', 'bn': 'মোট প্রদেয় টাকা'},
    'tender_payment': {'en': 'Tender Payment', 'bn': 'টাকা গ্রহণ ও বিল'},
    'split_payment': {'en': 'Split / Multi-tender', 'bn': 'মিশ্র মাধ্যম (ক্যাশ + বিকাশ)'},
    'change_due': {'en': 'Change Due', 'bn': 'ফেরত টাকা'},
    'shift_active': {'en': 'SHIFT: ACTIVE', 'bn': 'শিফট: চালু আছে'},
    'open_drawer': {'en': 'Open Cash Drawer', 'bn': 'ক্যাশ ড্রয়ার খুলুন'},
    'close_drawer': {'en': 'Close Drawer Shift', 'bn': 'শিফট সমাপ্ত ও ব্যালেন্স হিসাব'},
    'drawer_cash': {'en': 'Drawer Cash', 'bn': 'ড্রয়ারের নগদ'},

    // Cash Drawer Session
    'opening_count': {'en': 'Opening Cash Count', 'bn': 'খোলার সময়ের নগদ টাকা'},
    'closing_count': {'en': 'Closing Cash Count', 'bn': 'সমাপনী নগদ টাকার গণনা'},
    'expected_cash': {'en': 'Expected Cash', 'bn': 'হিসাব অনুযায়ী নগদ'},
    'actual_cash': {'en': 'Actual Physical Cash', 'bn': 'ড্রয়ারের প্রকৃত নগদ'},
    'variance': {'en': 'Discrepancy / Variance', 'bn': 'পার্থক্য / গরমিল'},
    'variance_reason': {'en': 'Reason for Discrepancy', 'bn': 'পার্থক্যের সুনির্দিষ্ট কারণ'},
    'variance_note': {'en': 'Supervisor approval is required when physical cash differs from system expected balance.', 'bn': 'ড্রয়ারের টাকা সফটওয়্যারের হিসাবের সাথে না মিললে সুপারভাইজারের অনুমোদন প্রয়োজন।'},

    // Sales Returns
    'sales_return_title': {'en': 'Process Sales Return & Exchange', 'bn': 'বিক্রয় ফেরত ও কাপড় বদল'},
    'return_qty': {'en': 'Return Quantity', 'bn': 'ফেরতের পরিমাণ'},
    'return_reason': {'en': 'Reason for Return', 'bn': 'ফেরতের কারণ'},
    'restock_items': {'en': 'Replenish Inventory (Restock)', 'bn': 'গুদামে মজুত পুনরায় যোগ করুন'},
    'refund_amount': {'en': 'Refund Amount', 'bn': 'ফেরত টাকা'},

    // Customers & Halkhata
    'halkhata_dues': {'en': 'Halkhata Dues (A/R)', 'bn': 'হালখাতা বাকি (দেনাদার)'},
    'loyalty_points': {'en': 'Loyalty Points', 'bn': 'লয়্যালটি পয়েন্ট'},
    'credit_limit': {'en': 'Credit Limit', 'bn': 'বাকির সর্বোচ্চ সীমা'},
    'record_dues_payment': {'en': 'Record Dues Collection', 'bn': 'বাকি টাকা জমা নিন'},

    // Purchasing
    'vendor': {'en': 'Wholesale Vendor', 'bn': 'পাইকার / মহাজন'},
    'purchase_memo': {'en': 'Purchase Memo', 'bn': 'ক্রয় মেমো'},
    'buying_rate': {'en': 'Wholesale Buying Rate', 'bn': 'পাইকারি দর'},
    'intake_stock': {'en': 'Intake Stock', 'bn': 'মালামাল গুদামে তুলুন'},

    // Money Ops
    'quick_expense': {'en': 'Quick Shop Expense', 'bn': 'ছোটখাটো দোকান খরচ'},
    'cash_transfer': {'en': 'Cash to Bank Transfer', 'bn': 'ক্যাশ হতে ব্যাংকে জমা'},
    'operator_approval': {'en': 'Operator Approval', 'bn': 'ম্যানেজার অনুমোদন'},

    // Settings & Staff Management
    'staff_management': {'en': 'Cashier & Staff Management', 'bn': 'ক্যাশিয়ার ও স্টাফ পরিচালনা'},
    'active_staff': {'en': 'Active Staff', 'bn': 'সক্রিয় স্টাফ'},
    'all_staff': {'en': 'All Staff', 'bn': 'সকল স্টাফ'},
    'add_cashier': {'en': 'Add Cashier', 'bn': 'নতুন ক্যাশিয়ার যোগ করুন'},
    'register_cashier': {'en': 'Register New Cashier', 'bn': 'ক্যাশিয়ার নিবন্ধন'},
    'permissions_access': {'en': 'Permissions & Access', 'bn': 'অনুমতি ও এক্সেস নিয়ন্ত্রণ'},
    'set_pin': {'en': 'Set 4-Digit PIN', 'bn': '৪-সংখ্যার পিন নির্ধারণ'},
    'terminal_settings': {'en': 'Terminal & Counter Settings', 'bn': 'টার্মিনাল ও কাউন্টার সেটিংস'},
    'default_warehouse': {'en': 'Default Warehouse', 'bn': 'ডিফল্ট গুদাম / ওয়্যারহাউস'},
    'receipt_width': {'en': 'Receipt Width', 'bn': 'রশিদের মাপ (প্রস্থ)'},
    'ui_customization': {'en': 'UI Customization', 'bn': 'ইউজার ইন্টারফেস কাস্টমাইজেশন'},
    'reorder_modules': {'en': 'Reorder Modules', 'bn': 'মডিউলের ক্রম সাজান'},
    'reset_default': {'en': 'Reset to Default', 'bn': 'পূর্বাবস্থায় ফেরান'},
    'save_preferences': {'en': 'Save UI Preferences', 'bn': 'পছন্দসমূহ সংরক্ষণ করুন'},
    'discount_policies': {'en': 'Discount Policies', 'bn': 'ডিসকাউন্ট ও ছাড়ের নীতিমালা'},
    'manager_approval': {'en': 'Manager Approval Required', 'bn': 'ম্যানেজারের অনুমোদন আবশ্যক'},
  };
}

/// Ergonomic Extension for accessing AppLocalizations in BuildContext
extension AppLocalizationsX on BuildContext {
  AppLocalizations get loc =>
      AppLocalizations.of(this) ??
      (LocalizationService().isBangla ? AppLocalizationsBn() : AppLocalizationsEn());
}

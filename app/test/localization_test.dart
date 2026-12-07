import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/services/localization_service.dart';
import 'package:app/l10n/app_localizations.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';
import 'package:app/widgets/product_confirmation_dialog.dart';
import 'package:app/widgets/receipt_dialog.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/models/item_model.dart';
import 'package:app/models/receipt_model.dart';
import 'package:app/services/app_home.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Tillpost Localization System Tests', () {
    setUp(() {
      LocalizationService().setLanguage(AppLanguage.english);
    });

    tearDown(() {
      LocalizationService().setLanguage(AppLanguage.english);
    });

    test('1. ARB Translation Completeness: English & Bangla keys match 100%', () {
      final enFile = File('lib/l10n/app_en.arb');
      final bnFile = File('lib/l10n/app_bn.arb');

      expect(enFile.existsSync(), isTrue, reason: 'app_en.arb must exist');
      expect(bnFile.existsSync(), isTrue, reason: 'app_bn.arb must exist');

      final enJson = jsonDecode(enFile.readAsStringSync()) as Map<String, dynamic>;
      final bnJson = jsonDecode(bnFile.readAsStringSync()) as Map<String, dynamic>;

      final enKeys = enJson.keys.where((k) => !k.startsWith('@')).toSet();
      final bnKeys = bnJson.keys.where((k) => !k.startsWith('@')).toSet();

      expect(enKeys.isNotEmpty, isTrue);
      expect(bnKeys.isNotEmpty, isTrue);

      // Verify exact parity
      final missingInBn = enKeys.difference(bnKeys);
      final missingInEn = bnKeys.difference(enKeys);

      expect(missingInBn, isEmpty, reason: 'Missing keys in app_bn.arb: $missingInBn');
      expect(missingInEn, isEmpty, reason: 'Missing keys in app_en.arb: $missingInEn');

      // Verify no empty translations
      for (final key in enKeys) {
        final enVal = enJson[key]?.toString().trim() ?? '';
        final bnVal = bnJson[key]?.toString().trim() ?? '';
        expect(enVal.isNotEmpty, isTrue, reason: 'en key $key should not be empty');
        expect(bnVal.isNotEmpty, isTrue, reason: 'bn key $key should not be empty');
      }
    });

    test('2. Number, Date & Currency Localization Formats', () {
      final loc = LocalizationService();

      loc.setLanguage(AppLanguage.english);
      expect(loc.formatNumber(12345), '12345');
      expect(loc.formatCurrency(1500), '৳ 1,500.00');
      expect(loc.formatNumber(42), '42');

      loc.setLanguage(AppLanguage.bangla);
      expect(loc.toBengaliDigits('12345'), '১২৩৪৫');
      expect(loc.formatNumber(12345), '১২৩৪৫');
      expect(loc.formatCurrency(1500), '৳ ১,৫০০.০০');
      expect(loc.formatNumber(42), '৪২');
    });

    testWidgets('3. Shell & Sidebar Navigation Reactively Switch Between English & Bangla', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.english);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const TillpostApp(initialAuthenticated: true));
      await tester.pumpAndSettle();

      // In English mode
      expect(find.text('TILLPOST'), findsAtLeastNWidgets(1));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Purchasing'), findsOneWidget);
      expect(find.text('Products'), findsOneWidget);
      expect(find.text('Customers'), findsOneWidget);
      expect(find.text('Finance'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('POS'), findsOneWidget);

      // Switch to Bangla Live
      loc.setLanguage(AppLanguage.bangla);
      await tester.pumpAndSettle();

      // Verify all sidebar navigation translated to Bengali immediately
      expect(find.text('Tillpost'), findsAtLeastNWidgets(1));
      expect(find.text('হোম'), findsOneWidget);
      expect(find.text('বিক্রয়'), findsOneWidget);
      expect(find.text('পাইকারি ক্রয়'), findsOneWidget);
      expect(find.text('পণ্য ও স্টক'), findsOneWidget);
      expect(find.text('গ্রাহক ও হালখাতা'), findsOneWidget);
      expect(find.text('ফাইন্যান্স'), findsOneWidget);
      expect(find.text('রিপোর্ট ও বিআই'), findsOneWidget);
      expect(find.text('সেটিংস'), findsOneWidget);
      expect(find.text('পিওএস'), findsOneWidget);

      // Switch back to English Live
      loc.setLanguage(AppLanguage.english);
      await tester.pumpAndSettle();

      expect(find.text('TILLPOST'), findsAtLeastNWidgets(1));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('4. Login Screen Bilingual Switching & Toggle Control', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.english);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final api = PosApiService(
        baseUrl: 'http://127.0.0.1:8082',
        client: MockClient((request) async => http.Response(
              '{"message": {"success": true, "initialized": true, "cashiers": [{"id": "HR-EMP-00001", "employee_name": "Zahra"}]}}',
              200,
            )),
      );
      await tester.pumpWidget(TillpostApp(initialAuthenticated: false, apiService: api));
      await tester.pumpAndSettle();

      // Check English UI on Login Screen
      expect(find.text('Tillpost'), findsOneWidget);
      expect(find.text('SIGN IN'), findsOneWidget);
      expect(find.text('Enter ↵ to sign in'), findsOneWidget);
      expect(find.text('Scan with Tillpost Android to Pair & Authenticate'), findsOneWidget);
      expect(find.text('🛠 Developer Mode'), findsOneWidget);

      // Tap the বাং segment of the EN | বাং toggle
      await tester.tap(find.byKey(const ValueKey('lang_toggle_bn')));
      await tester.pumpAndSettle();

      // Verify Login Screen immediately switches to Bangla
      expect(loc.isBangla, isTrue);
      expect(find.text('সাইন ইন'), findsOneWidget);
      expect(find.text('সাইন ইন করতে Enter ↵ চাপুন'), findsOneWidget);
      expect(find.text('ফোনের অপেক্ষায়…'), findsOneWidget);
      expect(find.text('🛠 ডেভেলপার মোড'), findsOneWidget);

      // Tap EN to switch back
      await tester.tap(find.byKey(const ValueKey('lang_toggle_en')));
      await tester.pumpAndSettle();

      expect(loc.isBangla, isFalse);
      expect(find.text('SIGN IN'), findsOneWidget);
    });

    test('5. Language Preference Persistence to Disk', () {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.bangla);

      final home = tillpostHome;
      final prefFile = File('$home/.tillpost/app_preferences.json');
      expect(prefFile.existsSync(), isTrue);

      final content = prefFile.readAsStringSync();
      final data = jsonDecode(content);
      expect(data['language'], 'bn');

      // Re-switch to English and assert file update
      loc.setLanguage(AppLanguage.english);
      final updatedContent = prefFile.readAsStringSync();
      final updatedData = jsonDecode(updatedContent);
      expect(updatedData['language'], 'en');
    });

    testWidgets('6. All Core Business Modules Switch Reactively Between English and Bangla', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.english);

      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const TillpostApp(initialAuthenticated: true));
      await tester.pumpAndSettle();

      // In English: Sales
      await tester.tap(find.text('Sales'));
      await tester.pumpAndSettle();
      expect(find.text('Sales Invoices'), findsAtLeastNWidgets(1));
      expect(find.text('Invoices'), findsAtLeastNWidgets(1));

      // In English: Purchasing
      await tester.tap(find.text('Purchasing'));
      await tester.pumpAndSettle();
      expect(find.text('Purchasing & Suppliers'), findsAtLeastNWidgets(1));

      // In English: Products
      await tester.tap(find.text('Products'));
      await tester.pumpAndSettle();
      expect(find.text('Products & Catalog'), findsAtLeastNWidgets(1));

      // In English: Customers
      await tester.tap(find.text('Customers'));
      await tester.pumpAndSettle();
      expect(find.text('Customer Directory (CRM)'), findsAtLeastNWidgets(1));

      // In English: Money
      await tester.tap(find.text('Finance'));
      await tester.pumpAndSettle();
      expect(find.text('Finance'), findsAtLeastNWidgets(2));

      // In English: Reports
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      expect(find.text('Reports'), findsAtLeastNWidgets(2));

      // In English: Settings
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Terminal & System Settings'), findsAtLeastNWidgets(1));
      expect(find.text('Sidebar Modules'), findsAtLeastNWidgets(1));

      // ----------------------------------------------------
      // SWITCH TO BANGLA
      // ----------------------------------------------------
      loc.setLanguage(AppLanguage.bangla);
      await tester.pumpAndSettle();

      // In Bangla: Settings is currently active
      expect(find.text('টার্মিনাল ও সিস্টেম সেটিংস'), findsAtLeastNWidgets(1));
      expect(find.text('দোকানের পরিচিতি'), findsAtLeastNWidgets(1));
      expect(find.text('ক্যাশিয়ার ও স্টাফ'), findsAtLeastNWidgets(1));

      // Navigate to Sales in Bangla
      await tester.tap(find.text('বিক্রয়'));
      await tester.pumpAndSettle();
      expect(find.text('বিক্রয় ও চালান'), findsAtLeastNWidgets(1));
      expect(find.text('চালান তালিকা'), findsAtLeastNWidgets(1));

      // Navigate to Purchasing in Bangla
      await tester.tap(find.text('পাইকারি ক্রয়'));
      await tester.pumpAndSettle();
      expect(find.text('পাইকারি ক্রয় ও সরবরাহকারী'), findsAtLeastNWidgets(1));

      // Navigate to Products in Bangla
      await tester.tap(find.text('পণ্য ও স্টক'));
      await tester.pumpAndSettle();
      expect(find.text('পোশাকের তালিকা ও মজুত'), findsAtLeastNWidgets(1));

      // Navigate to Customers in Bangla
      await tester.tap(find.text('গ্রাহক ও হালখাতা'));
      await tester.pumpAndSettle();
      expect(find.text('গ্রাহক তালিকা ও হালখাতা'), findsAtLeastNWidgets(1));

      // Navigate to Money in Bangla
      await tester.tap(find.text('ফাইন্যান্স'));
      await tester.pumpAndSettle();
      expect(find.text('ফাইন্যান্স'), findsAtLeastNWidgets(2));

      // Navigate to Reports in Bangla
      await tester.tap(find.text('রিপোর্ট ও বিআই'));
      await tester.pumpAndSettle();
      expect(find.text('রিপোর্ট'), findsAtLeastNWidgets(1));
    });

    testWidgets('7. Cash Tender Modal renders authentic Bengali in Bangla mode', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.bangla);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final cart = CartController();
      final api = PosApiService();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('bn'),
          home: Scaffold(
            body: CashTenderModal(
              cartController: cart,
              apiService: api,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ক্যাশ গ্রহণ'), findsOneWidget);
      expect(find.text('নগদ ক্যাশ'), findsOneWidget);
      expect(find.text('কার্ড'), findsOneWidget);
      expect(find.text('বিকাশ'), findsOneWidget);
      expect(find.text('নগদ'), findsOneWidget);
      expect(find.text('বিক্রয় নিশ্চিত করুন'), findsOneWidget);
    });

    testWidgets('8. PosCashierScreen renders authentic Bengali in Bangla mode', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.bangla);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final cart = CartController();
      final api = PosApiService();

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('bn'),
          home: Scaffold(
            body: PosCashierScreen(
              cartController: cart,
              apiService: api,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('স্ক্যানার'), findsOneWidget);
      expect(find.text('গ্রাহক'), findsOneWidget);
      expect(find.text('চলতি কার্ট'), findsOneWidget);
      expect(find.text('কার্ট খালি'), findsOneWidget);
      expect(find.text('কিবোর্ড শর্টকাট'), findsOneWidget);
      expect(find.text('বিক্রয় তথ্য'), findsNothing); // decorative Sale Information card removed
    });

    testWidgets('9. ProductConfirmationDialog renders authentic Bengali in Bangla mode', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.bangla);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const item = ItemModel(
        itemCode: 'FER01001',
        itemName: 'Cotton Jamdani Saree',
        itemGroup: 'Saree',
        sellingPrice: 4500.0,
        currency: 'BDT',
        stockAvailable: 8,
        uom: 'Pcs',
      );

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('bn'),
          home: Scaffold(
            body: ProductConfirmationDialog(item: item),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('পণ্য নিশ্চিতকরণ'), findsOneWidget);
      expect(find.text('একক মূল্য'), findsOneWidget);
      expect(find.text('যোগ করার পরিমাণ'), findsOneWidget);
      expect(find.text('বাতিল [Esc]'), findsOneWidget);
      expect(find.text('কার্টে যোগ করুন [Enter] (৳ 4500)'), findsOneWidget);
    });

    testWidgets('10. ReceiptDialog renders authentic Bengali in Bangla mode and preserves thermal body', (tester) async {
      final loc = LocalizationService();
      loc.setLanguage(AppLanguage.bangla);

      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const receipt = ReceiptModel(
        shopName: 'TILLPOST RETAIL',
        invoiceId: 'POS-INV-2026-0001',
        date: '2026-11-04',
        cashier: 'Sabbir',
        grandTotal: 4500.0,
        paidAmount: 5000.0,
        changeAmount: 500.0,
        paymentMode: 'Cash',
        returnPolicy: '7-day policy',
        formattedText: '=== TILLPOST RETAIL ===\nINVOICE: POS-INV-2026-0001\nTOTAL: 4,500\nPAID: 5,000\nCHANGE: 500\n=====================',
      );

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: Locale('bn'),
          home: Scaffold(
            body: ReceiptDialog(receipt: receipt),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ডিজিটাল রশিদ'), findsOneWidget);
      expect(find.text('[Esc] বন্ধ / নতুন বিক্রয়'), findsOneWidget);
      expect(find.text(receipt.formattedText), findsOneWidget);
    });
  });
}

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_bn.dart';
import 'app_localizations_en.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('bn'),
    Locale('en'),
  ];

  /// No description provided for @appName.
  ///
  /// In en, this message translates to:
  /// **'Tillpost Retail POS'**
  String get appName;

  /// No description provided for @appSubtitle.
  ///
  /// In en, this message translates to:
  /// **'RETAIL POINT OF SALE & INVENTORY'**
  String get appSubtitle;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navSales.
  ///
  /// In en, this message translates to:
  /// **'Sales'**
  String get navSales;

  /// No description provided for @navPurchasing.
  ///
  /// In en, this message translates to:
  /// **'Purchasing'**
  String get navPurchasing;

  /// No description provided for @navProducts.
  ///
  /// In en, this message translates to:
  /// **'Products'**
  String get navProducts;

  /// No description provided for @navCustomers.
  ///
  /// In en, this message translates to:
  /// **'Customers'**
  String get navCustomers;

  /// No description provided for @navMoney.
  ///
  /// In en, this message translates to:
  /// **'Finance'**
  String get navMoney;

  /// No description provided for @navReports.
  ///
  /// In en, this message translates to:
  /// **'Reports'**
  String get navReports;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @posBadge.
  ///
  /// In en, this message translates to:
  /// **'POS'**
  String get posBadge;

  /// No description provided for @operator.
  ///
  /// In en, this message translates to:
  /// **'Operator'**
  String get operator;

  /// No description provided for @cashier.
  ///
  /// In en, this message translates to:
  /// **'Cashier'**
  String get cashier;

  /// No description provided for @lockTerminal.
  ///
  /// In en, this message translates to:
  /// **'Lock Terminal / Sign Out'**
  String get lockTerminal;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @submit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get submit;

  /// No description provided for @confirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get confirm;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @filter.
  ///
  /// In en, this message translates to:
  /// **'Filter'**
  String get filter;

  /// No description provided for @refresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refresh;

  /// No description provided for @print.
  ///
  /// In en, this message translates to:
  /// **'Print'**
  String get print;

  /// No description provided for @status.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get status;

  /// No description provided for @details.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get details;

  /// No description provided for @actions.
  ///
  /// In en, this message translates to:
  /// **'Actions'**
  String get actions;

  /// No description provided for @all.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get all;

  /// No description provided for @active.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get active;

  /// No description provided for @inactive.
  ///
  /// In en, this message translates to:
  /// **'Inactive'**
  String get inactive;

  /// No description provided for @yes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get yes;

  /// No description provided for @no.
  ///
  /// In en, this message translates to:
  /// **'No'**
  String get no;

  /// No description provided for @back.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// No description provided for @next.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @loading.
  ///
  /// In en, this message translates to:
  /// **'Loading...'**
  String get loading;

  /// No description provided for @error.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get error;

  /// No description provided for @success.
  ///
  /// In en, this message translates to:
  /// **'Success'**
  String get success;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @warning.
  ///
  /// In en, this message translates to:
  /// **'Warning'**
  String get warning;

  /// No description provided for @reset.
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// No description provided for @newLabel.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get newLabel;

  /// No description provided for @add.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// No description provided for @remove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// No description provided for @select.
  ///
  /// In en, this message translates to:
  /// **'Select'**
  String get select;

  /// Clear button label
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clear;

  /// No description provided for @total.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get total;

  /// No description provided for @subtotal.
  ///
  /// In en, this message translates to:
  /// **'Subtotal'**
  String get subtotal;

  /// No description provided for @notes.
  ///
  /// In en, this message translates to:
  /// **'Notes'**
  String get notes;

  /// No description provided for @description.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get description;

  /// No description provided for @date.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get date;

  /// No description provided for @time.
  ///
  /// In en, this message translates to:
  /// **'Time'**
  String get time;

  /// No description provided for @amount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get amount;

  /// No description provided for @quantity.
  ///
  /// In en, this message translates to:
  /// **'Qty'**
  String get quantity;

  /// No description provided for @rate.
  ///
  /// In en, this message translates to:
  /// **'Rate'**
  String get rate;

  /// No description provided for @price.
  ///
  /// In en, this message translates to:
  /// **'Price'**
  String get price;

  /// No description provided for @balance.
  ///
  /// In en, this message translates to:
  /// **'Balance'**
  String get balance;

  /// No description provided for @discount.
  ///
  /// In en, this message translates to:
  /// **'Discount'**
  String get discount;

  /// No description provided for @vatTax.
  ///
  /// In en, this message translates to:
  /// **'VAT / Tax'**
  String get vatTax;

  /// No description provided for @paid.
  ///
  /// In en, this message translates to:
  /// **'Paid'**
  String get paid;

  /// No description provided for @unpaid.
  ///
  /// In en, this message translates to:
  /// **'Unpaid'**
  String get unpaid;

  /// No description provided for @partial.
  ///
  /// In en, this message translates to:
  /// **'Partial'**
  String get partial;

  /// No description provided for @due.
  ///
  /// In en, this message translates to:
  /// **'Due'**
  String get due;

  /// No description provided for @returns.
  ///
  /// In en, this message translates to:
  /// **'Returns'**
  String get returns;

  /// No description provided for @loginTitle.
  ///
  /// In en, this message translates to:
  /// **'TILLPOST'**
  String get loginTitle;

  /// No description provided for @loginSubtitle.
  ///
  /// In en, this message translates to:
  /// **'RETAIL POINT OF SALE & INVENTORY'**
  String get loginSubtitle;

  /// No description provided for @selectCashier.
  ///
  /// In en, this message translates to:
  /// **'Select Cashier / Operator'**
  String get selectCashier;

  /// No description provided for @operatorPasswordPin.
  ///
  /// In en, this message translates to:
  /// **'Operator Password or PIN'**
  String get operatorPasswordPin;

  /// No description provided for @enterOperatorPasswordPin.
  ///
  /// In en, this message translates to:
  /// **'Enter operator password or PIN'**
  String get enterOperatorPasswordPin;

  /// No description provided for @signIn.
  ///
  /// In en, this message translates to:
  /// **'SIGN IN'**
  String get signIn;

  /// No description provided for @forgotPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot / Reset Password'**
  String get forgotPassword;

  /// No description provided for @securitySetupRequired.
  ///
  /// In en, this message translates to:
  /// **'Security Setup Required'**
  String get securitySetupRequired;

  /// No description provided for @securitySetupDesc.
  ///
  /// In en, this message translates to:
  /// **'This terminal requires first-time configuration of operator and master security credentials.'**
  String get securitySetupDesc;

  /// No description provided for @setupCredentialsNow.
  ///
  /// In en, this message translates to:
  /// **'SETUP CREDENTIALS NOW'**
  String get setupCredentialsNow;

  /// No description provided for @startingShopEngine.
  ///
  /// In en, this message translates to:
  /// **'Starting Shop Engine...'**
  String get startingShopEngine;

  /// No description provided for @reconnectNow.
  ///
  /// In en, this message translates to:
  /// **'RECONNECT NOW'**
  String get reconnectNow;

  /// No description provided for @credentialRecoveryTitle.
  ///
  /// In en, this message translates to:
  /// **'CREDENTIAL RECOVERY & RESET'**
  String get credentialRecoveryTitle;

  /// No description provided for @forgotOperatorPin.
  ///
  /// In en, this message translates to:
  /// **'Forgot Operator PIN'**
  String get forgotOperatorPin;

  /// No description provided for @forgotMasterPassword.
  ///
  /// In en, this message translates to:
  /// **'Forgot Master Password'**
  String get forgotMasterPassword;

  /// No description provided for @resetOperatorPin.
  ///
  /// In en, this message translates to:
  /// **'RESET OPERATOR PIN'**
  String get resetOperatorPin;

  /// No description provided for @resetMasterControl.
  ///
  /// In en, this message translates to:
  /// **'RESET MASTER CONTROL'**
  String get resetMasterControl;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @bangla.
  ///
  /// In en, this message translates to:
  /// **'বাংলা'**
  String get bangla;

  /// No description provided for @posSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Search clothing by name, SKU, or barcode...'**
  String get posSearchHint;

  /// No description provided for @cart.
  ///
  /// In en, this message translates to:
  /// **'Cart'**
  String get cart;

  /// No description provided for @cartItems.
  ///
  /// In en, this message translates to:
  /// **'Cart Items'**
  String get cartItems;

  /// No description provided for @cartEmpty.
  ///
  /// In en, this message translates to:
  /// **'Cart is empty'**
  String get cartEmpty;

  /// No description provided for @scanBarcodeOrSelect.
  ///
  /// In en, this message translates to:
  /// **'Scan a barcode or search by name to add garments.'**
  String get scanBarcodeOrSelect;

  /// No description provided for @holdCart.
  ///
  /// In en, this message translates to:
  /// **'Hold Cart'**
  String get holdCart;

  /// No description provided for @recallCart.
  ///
  /// In en, this message translates to:
  /// **'Recall Cart'**
  String get recallCart;

  /// No description provided for @clearCart.
  ///
  /// In en, this message translates to:
  /// **'Clear Cart'**
  String get clearCart;

  /// No description provided for @netPayable.
  ///
  /// In en, this message translates to:
  /// **'Net Payable'**
  String get netPayable;

  /// No description provided for @tenderPayment.
  ///
  /// In en, this message translates to:
  /// **'Tender Payment'**
  String get tenderPayment;

  /// No description provided for @exactAmount.
  ///
  /// In en, this message translates to:
  /// **'Exact'**
  String get exactAmount;

  /// No description provided for @confirmSale.
  ///
  /// In en, this message translates to:
  /// **'CONFIRM SALE'**
  String get confirmSale;

  /// No description provided for @newSale.
  ///
  /// In en, this message translates to:
  /// **'NEW SALE [Enter / Esc]'**
  String get newSale;

  /// No description provided for @receiptQueuedForDelivery.
  ///
  /// In en, this message translates to:
  /// **'Receipt queued for delivery'**
  String get receiptQueuedForDelivery;

  /// No description provided for @guestCheckoutNoDetails.
  ///
  /// In en, this message translates to:
  /// **'Guest Checkout (No details)'**
  String get guestCheckoutNoDetails;

  /// No description provided for @closeNewSale.
  ///
  /// In en, this message translates to:
  /// **'[Esc] Close / New Sale'**
  String get closeNewSale;

  /// No description provided for @printOptionalThermal.
  ///
  /// In en, this message translates to:
  /// **'[Print] (Optional Thermal)'**
  String get printOptionalThermal;

  /// No description provided for @digitalReceipt.
  ///
  /// In en, this message translates to:
  /// **'RECEIPT TICKET'**
  String get digitalReceipt;

  /// No description provided for @reprintReceipt.
  ///
  /// In en, this message translates to:
  /// **'Reprint Receipt'**
  String get reprintReceipt;

  /// No description provided for @openDrawerShift.
  ///
  /// In en, this message translates to:
  /// **'Open Cash Drawer Shift'**
  String get openDrawerShift;

  /// No description provided for @closeDrawerShift.
  ///
  /// In en, this message translates to:
  /// **'Close Drawer Shift'**
  String get closeDrawerShift;

  /// No description provided for @shiftActive.
  ///
  /// In en, this message translates to:
  /// **'REGISTER: OPEN'**
  String get shiftActive;

  /// No description provided for @shiftClosed.
  ///
  /// In en, this message translates to:
  /// **'SHIFT: CLOSED'**
  String get shiftClosed;

  /// No description provided for @drawerCash.
  ///
  /// In en, this message translates to:
  /// **'Drawer Cash'**
  String get drawerCash;

  /// No description provided for @openingCount.
  ///
  /// In en, this message translates to:
  /// **'Opening Cash Count'**
  String get openingCount;

  /// No description provided for @closingCount.
  ///
  /// In en, this message translates to:
  /// **'Closing Cash Count'**
  String get closingCount;

  /// No description provided for @expectedCash.
  ///
  /// In en, this message translates to:
  /// **'Expected Cash'**
  String get expectedCash;

  /// No description provided for @actualCash.
  ///
  /// In en, this message translates to:
  /// **'Actual Physical Cash'**
  String get actualCash;

  /// No description provided for @variance.
  ///
  /// In en, this message translates to:
  /// **'Discrepancy / Variance'**
  String get variance;

  /// No description provided for @varianceReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for Discrepancy'**
  String get varianceReason;

  /// No description provided for @varianceNote.
  ///
  /// In en, this message translates to:
  /// **'Supervisor approval is required when physical cash differs from system expected balance.'**
  String get varianceNote;

  /// No description provided for @customerPhone.
  ///
  /// In en, this message translates to:
  /// **'Customer Mobile Number'**
  String get customerPhone;

  /// No description provided for @walkInCustomer.
  ///
  /// In en, this message translates to:
  /// **'Walk-in Customer'**
  String get walkInCustomer;

  /// No description provided for @quickAddCustomer.
  ///
  /// In en, this message translates to:
  /// **'Quick Add Customer'**
  String get quickAddCustomer;

  /// No description provided for @changeDue.
  ///
  /// In en, this message translates to:
  /// **'Change Due'**
  String get changeDue;

  /// No description provided for @cash.
  ///
  /// In en, this message translates to:
  /// **'Cash'**
  String get cash;

  /// No description provided for @bKash.
  ///
  /// In en, this message translates to:
  /// **'bKash'**
  String get bKash;

  /// No description provided for @nagad.
  ///
  /// In en, this message translates to:
  /// **'Nagad'**
  String get nagad;

  /// No description provided for @card.
  ///
  /// In en, this message translates to:
  /// **'Card'**
  String get card;

  /// No description provided for @splitPayment.
  ///
  /// In en, this message translates to:
  /// **'Split / Multi-tender'**
  String get splitPayment;

  /// No description provided for @itemAdded.
  ///
  /// In en, this message translates to:
  /// **'Item added to cart'**
  String get itemAdded;

  /// No description provided for @outOfStock.
  ///
  /// In en, this message translates to:
  /// **'Out of Stock'**
  String get outOfStock;

  /// No description provided for @insufficientStock.
  ///
  /// In en, this message translates to:
  /// **'Insufficient Stock'**
  String get insufficientStock;

  /// No description provided for @applyDiscount.
  ///
  /// In en, this message translates to:
  /// **'Apply Discount'**
  String get applyDiscount;

  /// No description provided for @maxDiscountExceeded.
  ///
  /// In en, this message translates to:
  /// **'Discount exceeds allowed limit'**
  String get maxDiscountExceeded;

  /// No description provided for @salesHistory.
  ///
  /// In en, this message translates to:
  /// **'Sales Invoices'**
  String get salesHistory;

  /// No description provided for @searchInvoices.
  ///
  /// In en, this message translates to:
  /// **'Search invoices by number or customer...'**
  String get searchInvoices;

  /// No description provided for @allInvoices.
  ///
  /// In en, this message translates to:
  /// **'All Invoices'**
  String get allInvoices;

  /// No description provided for @invoiceNumber.
  ///
  /// In en, this message translates to:
  /// **'Invoice #'**
  String get invoiceNumber;

  /// No description provided for @customer.
  ///
  /// In en, this message translates to:
  /// **'Customer'**
  String get customer;

  /// No description provided for @itemsCount.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get itemsCount;

  /// No description provided for @invoiceTotal.
  ///
  /// In en, this message translates to:
  /// **'Invoice Total'**
  String get invoiceTotal;

  /// No description provided for @paymentStatus.
  ///
  /// In en, this message translates to:
  /// **'Payment Status'**
  String get paymentStatus;

  /// No description provided for @salesReturn.
  ///
  /// In en, this message translates to:
  /// **'Process Return & Exchange'**
  String get salesReturn;

  /// No description provided for @returnQuantity.
  ///
  /// In en, this message translates to:
  /// **'Return Quantity'**
  String get returnQuantity;

  /// No description provided for @returnReason.
  ///
  /// In en, this message translates to:
  /// **'Reason for Return'**
  String get returnReason;

  /// No description provided for @refundAmount.
  ///
  /// In en, this message translates to:
  /// **'Refund Amount'**
  String get refundAmount;

  /// No description provided for @restockInventory.
  ///
  /// In en, this message translates to:
  /// **'Replenish Inventory (Restock)'**
  String get restockInventory;

  /// No description provided for @confirmReturn.
  ///
  /// In en, this message translates to:
  /// **'Confirm Return'**
  String get confirmReturn;

  /// No description provided for @calendarView.
  ///
  /// In en, this message translates to:
  /// **'Calendar View'**
  String get calendarView;

  /// No description provided for @invoicesView.
  ///
  /// In en, this message translates to:
  /// **'Invoices View'**
  String get invoicesView;

  /// No description provided for @purchasingTitle.
  ///
  /// In en, this message translates to:
  /// **'Purchasing & Suppliers'**
  String get purchasingTitle;

  /// No description provided for @purchaseMemo.
  ///
  /// In en, this message translates to:
  /// **'Purchase Memo'**
  String get purchaseMemo;

  /// No description provided for @newPurchaseMemo.
  ///
  /// In en, this message translates to:
  /// **'Record Purchase'**
  String get newPurchaseMemo;

  /// No description provided for @wholesaleVendor.
  ///
  /// In en, this message translates to:
  /// **'Wholesale Vendor'**
  String get wholesaleVendor;

  /// No description provided for @sourceMarket.
  ///
  /// In en, this message translates to:
  /// **'Market / Source'**
  String get sourceMarket;

  /// No description provided for @memoNumber.
  ///
  /// In en, this message translates to:
  /// **'Memo Number'**
  String get memoNumber;

  /// No description provided for @buyingPrice.
  ///
  /// In en, this message translates to:
  /// **'Wholesale Buying Price'**
  String get buyingPrice;

  /// No description provided for @transportExpense.
  ///
  /// In en, this message translates to:
  /// **'Transport / Porter Expense'**
  String get transportExpense;

  /// No description provided for @otherExpenses.
  ///
  /// In en, this message translates to:
  /// **'Other Costs'**
  String get otherExpenses;

  /// No description provided for @landedCost.
  ///
  /// In en, this message translates to:
  /// **'Net Landed Cost'**
  String get landedCost;

  /// No description provided for @intakeStock.
  ///
  /// In en, this message translates to:
  /// **'Intake Stock into Warehouse'**
  String get intakeStock;

  /// No description provided for @confirmIntake.
  ///
  /// In en, this message translates to:
  /// **'Confirm Inventory Intake'**
  String get confirmIntake;

  /// No description provided for @vendorDirectory.
  ///
  /// In en, this message translates to:
  /// **'Supplier / Vendor Directory'**
  String get vendorDirectory;

  /// No description provided for @addVendor.
  ///
  /// In en, this message translates to:
  /// **'Add Vendor'**
  String get addVendor;

  /// No description provided for @productCatalog.
  ///
  /// In en, this message translates to:
  /// **'Products & Catalog'**
  String get productCatalog;

  /// No description provided for @addProduct.
  ///
  /// In en, this message translates to:
  /// **'Add Product'**
  String get addProduct;

  /// No description provided for @editProduct.
  ///
  /// In en, this message translates to:
  /// **'Edit Product'**
  String get editProduct;

  /// No description provided for @barcodeStudio.
  ///
  /// In en, this message translates to:
  /// **'Barcode Studio'**
  String get barcodeStudio;

  /// No description provided for @sizeProfiles.
  ///
  /// In en, this message translates to:
  /// **'Dynamic Size Profiles'**
  String get sizeProfiles;

  /// No description provided for @category.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get category;

  /// No description provided for @brandCompany.
  ///
  /// In en, this message translates to:
  /// **'Brand / Company'**
  String get brandCompany;

  /// No description provided for @quality.
  ///
  /// In en, this message translates to:
  /// **'Quality Tier'**
  String get quality;

  /// No description provided for @color.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get color;

  /// No description provided for @size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get size;

  /// No description provided for @sellingPrice.
  ///
  /// In en, this message translates to:
  /// **'Selling Price (MRP)'**
  String get sellingPrice;

  /// No description provided for @inStock.
  ///
  /// In en, this message translates to:
  /// **'In Stock'**
  String get inStock;

  /// No description provided for @lowStock.
  ///
  /// In en, this message translates to:
  /// **'Low Stock'**
  String get lowStock;

  /// No description provided for @stockLevel.
  ///
  /// In en, this message translates to:
  /// **'Stock Level'**
  String get stockLevel;

  /// No description provided for @printBarcodeLabels.
  ///
  /// In en, this message translates to:
  /// **'Print Barcode Labels'**
  String get printBarcodeLabels;

  /// No description provided for @customerDirectory.
  ///
  /// In en, this message translates to:
  /// **'Customer Directory (CRM)'**
  String get customerDirectory;

  /// No description provided for @btnRegisterCashier.
  ///
  /// In en, this message translates to:
  /// **'REGISTER CASHIER'**
  String get btnRegisterCashier;

  /// No description provided for @addCustomer.
  ///
  /// In en, this message translates to:
  /// **'Add Customer'**
  String get addCustomer;

  /// No description provided for @customerName.
  ///
  /// In en, this message translates to:
  /// **'Full Name'**
  String get customerName;

  /// No description provided for @mobile.
  ///
  /// In en, this message translates to:
  /// **'Mobile'**
  String get mobile;

  /// No description provided for @customerGroup.
  ///
  /// In en, this message translates to:
  /// **'Customer Group'**
  String get customerGroup;

  /// No description provided for @creditLimit.
  ///
  /// In en, this message translates to:
  /// **'Credit Limit'**
  String get creditLimit;

  /// No description provided for @halkhataDues.
  ///
  /// In en, this message translates to:
  /// **'Halkhata Dues (A/R)'**
  String get halkhataDues;

  /// No description provided for @recordDuesPayment.
  ///
  /// In en, this message translates to:
  /// **'Record Dues Collection'**
  String get recordDuesPayment;

  /// No description provided for @loyaltyPoints.
  ///
  /// In en, this message translates to:
  /// **'Loyalty Points'**
  String get loyaltyPoints;

  /// No description provided for @pointsAvailable.
  ///
  /// In en, this message translates to:
  /// **'Points Available'**
  String get pointsAvailable;

  /// No description provided for @redeemPoints.
  ///
  /// In en, this message translates to:
  /// **'Redeem Points'**
  String get redeemPoints;

  /// No description provided for @purchaseHistory.
  ///
  /// In en, this message translates to:
  /// **'Purchase History'**
  String get purchaseHistory;

  /// No description provided for @moneyOps.
  ///
  /// In en, this message translates to:
  /// **'Finance'**
  String get moneyOps;

  /// No description provided for @overview.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get overview;

  /// No description provided for @cashbook.
  ///
  /// In en, this message translates to:
  /// **'Cashbook'**
  String get cashbook;

  /// No description provided for @drawerReconciliation.
  ///
  /// In en, this message translates to:
  /// **'Drawer Reconciliation'**
  String get drawerReconciliation;

  /// No description provided for @quickExpense.
  ///
  /// In en, this message translates to:
  /// **'Quick Shop Expense'**
  String get quickExpense;

  /// No description provided for @receiveAndPay.
  ///
  /// In en, this message translates to:
  /// **'Receive & Pay'**
  String get receiveAndPay;

  /// No description provided for @cashTransfers.
  ///
  /// In en, this message translates to:
  /// **'Transfers'**
  String get cashTransfers;

  /// No description provided for @bankWallets.
  ///
  /// In en, this message translates to:
  /// **'Bank & Wallets'**
  String get bankWallets;

  /// No description provided for @loansEquity.
  ///
  /// In en, this message translates to:
  /// **'Loans & Capital'**
  String get loansEquity;

  /// No description provided for @budgets.
  ///
  /// In en, this message translates to:
  /// **'Budgets'**
  String get budgets;

  /// No description provided for @payables.
  ///
  /// In en, this message translates to:
  /// **'Payables (A/P)'**
  String get payables;

  /// No description provided for @accountingPolicy.
  ///
  /// In en, this message translates to:
  /// **'Policy'**
  String get accountingPolicy;

  /// No description provided for @cashInHand.
  ///
  /// In en, this message translates to:
  /// **'Cash in Hand'**
  String get cashInHand;

  /// No description provided for @bankBalance.
  ///
  /// In en, this message translates to:
  /// **'Bank Balances'**
  String get bankBalance;

  /// No description provided for @mfsBalance.
  ///
  /// In en, this message translates to:
  /// **'bKash / Nagad'**
  String get mfsBalance;

  /// No description provided for @totalLiquidFunds.
  ///
  /// In en, this message translates to:
  /// **'Total Available Funds'**
  String get totalLiquidFunds;

  /// No description provided for @recordExpense.
  ///
  /// In en, this message translates to:
  /// **'Record Shop Expense'**
  String get recordExpense;

  /// No description provided for @expenseCategory.
  ///
  /// In en, this message translates to:
  /// **'Expense Category'**
  String get expenseCategory;

  /// No description provided for @transferMoney.
  ///
  /// In en, this message translates to:
  /// **'Transfer Funds'**
  String get transferMoney;

  /// No description provided for @reportsAndBI.
  ///
  /// In en, this message translates to:
  /// **'Business Intelligence & Reports'**
  String get reportsAndBI;

  /// No description provided for @executiveSummary.
  ///
  /// In en, this message translates to:
  /// **'Executive Summary'**
  String get executiveSummary;

  /// No description provided for @salesAndProfit.
  ///
  /// In en, this message translates to:
  /// **'Sales & Profit'**
  String get salesAndProfit;

  /// No description provided for @productPerformance.
  ///
  /// In en, this message translates to:
  /// **'Product Performance'**
  String get productPerformance;

  /// No description provided for @stockHealth.
  ///
  /// In en, this message translates to:
  /// **'Stock Health & Dead Stock'**
  String get stockHealth;

  /// No description provided for @customerHalkhata.
  ///
  /// In en, this message translates to:
  /// **'Halkhata Analysis'**
  String get customerHalkhata;

  /// No description provided for @financialHealth.
  ///
  /// In en, this message translates to:
  /// **'Financial Health'**
  String get financialHealth;

  /// No description provided for @dataHealth.
  ///
  /// In en, this message translates to:
  /// **'Data Health'**
  String get dataHealth;

  /// No description provided for @aiAssistant.
  ///
  /// In en, this message translates to:
  /// **'AI Decision Assistant'**
  String get aiAssistant;

  /// No description provided for @revenue.
  ///
  /// In en, this message translates to:
  /// **'Revenue'**
  String get revenue;

  /// No description provided for @grossProfit.
  ///
  /// In en, this message translates to:
  /// **'Gross Profit'**
  String get grossProfit;

  /// No description provided for @netProfit.
  ///
  /// In en, this message translates to:
  /// **'Net Profit'**
  String get netProfit;

  /// No description provided for @cogs.
  ///
  /// In en, this message translates to:
  /// **'Cost of Goods Sold (COGS)'**
  String get cogs;

  /// No description provided for @deadStock.
  ///
  /// In en, this message translates to:
  /// **'Dead Stock'**
  String get deadStock;

  /// No description provided for @topSelling.
  ///
  /// In en, this message translates to:
  /// **'Top Selling Garments'**
  String get topSelling;

  /// No description provided for @askAiQuestion.
  ///
  /// In en, this message translates to:
  /// **'Ask AI a question about your shop...'**
  String get askAiQuestion;

  /// No description provided for @suggestions.
  ///
  /// In en, this message translates to:
  /// **'Strategic Suggestions'**
  String get suggestions;

  /// No description provided for @settings.
  ///
  /// In en, this message translates to:
  /// **'System Settings'**
  String get settings;

  /// No description provided for @storeProfile.
  ///
  /// In en, this message translates to:
  /// **'Store Profile'**
  String get storeProfile;

  /// No description provided for @staffManagement.
  ///
  /// In en, this message translates to:
  /// **'Cashier & Staff Management'**
  String get staffManagement;

  /// No description provided for @terminalSettings.
  ///
  /// In en, this message translates to:
  /// **'Terminal & Outlets'**
  String get terminalSettings;

  /// No description provided for @securitySettings.
  ///
  /// In en, this message translates to:
  /// **'Security & Authorization'**
  String get securitySettings;

  /// No description provided for @uiCustomization.
  ///
  /// In en, this message translates to:
  /// **'UI Customization'**
  String get uiCustomization;

  /// No description provided for @businessControls.
  ///
  /// In en, this message translates to:
  /// **'Business Controls'**
  String get businessControls;

  /// No description provided for @systemDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get systemDiagnostics;

  /// No description provided for @storeName.
  ///
  /// In en, this message translates to:
  /// **'Store Name'**
  String get storeName;

  /// No description provided for @taxId.
  ///
  /// In en, this message translates to:
  /// **'Tax / BIN ID'**
  String get taxId;

  /// No description provided for @phone.
  ///
  /// In en, this message translates to:
  /// **'Phone Number'**
  String get phone;

  /// No description provided for @address.
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get address;

  /// No description provided for @website.
  ///
  /// In en, this message translates to:
  /// **'Website'**
  String get website;

  /// No description provided for @addCashier.
  ///
  /// In en, this message translates to:
  /// **'Add Cashier'**
  String get addCashier;

  /// No description provided for @permissions.
  ///
  /// In en, this message translates to:
  /// **'Permissions & Access'**
  String get permissions;

  /// No description provided for @defaultWarehouse.
  ///
  /// In en, this message translates to:
  /// **'Default Warehouse'**
  String get defaultWarehouse;

  /// No description provided for @receiptWidth.
  ///
  /// In en, this message translates to:
  /// **'Receipt Width'**
  String get receiptWidth;

  /// No description provided for @discountPolicies.
  ///
  /// In en, this message translates to:
  /// **'Discount Policies'**
  String get discountPolicies;

  /// No description provided for @reorderModules.
  ///
  /// In en, this message translates to:
  /// **'Reorder Modules'**
  String get reorderModules;

  /// No description provided for @savePreferences.
  ///
  /// In en, this message translates to:
  /// **'Save UI Preferences'**
  String get savePreferences;

  /// No description provided for @resetDefaults.
  ///
  /// In en, this message translates to:
  /// **'Reset to Default'**
  String get resetDefaults;

  /// No description provided for @connRefused.
  ///
  /// In en, this message translates to:
  /// **'Cannot connect to server. Check network connection.'**
  String get connRefused;

  /// No description provided for @invalidPin.
  ///
  /// In en, this message translates to:
  /// **'Invalid operator password or PIN.'**
  String get invalidPin;

  /// No description provided for @accessDenied.
  ///
  /// In en, this message translates to:
  /// **'Access Denied: You do not have permission for this action.'**
  String get accessDenied;

  /// No description provided for @saleSuccess.
  ///
  /// In en, this message translates to:
  /// **'Sale completed successfully.'**
  String get saleSuccess;

  /// No description provided for @drawerOpened.
  ///
  /// In en, this message translates to:
  /// **'Cash drawer shift opened successfully.'**
  String get drawerOpened;

  /// No description provided for @drawerClosed.
  ///
  /// In en, this message translates to:
  /// **'Cash drawer shift closed successfully.'**
  String get drawerClosed;

  /// No description provided for @itemNotFound.
  ///
  /// In en, this message translates to:
  /// **'Item not found for this barcode.'**
  String get itemNotFound;

  /// No description provided for @backToPos.
  ///
  /// In en, this message translates to:
  /// **'Back to POS'**
  String get backToPos;

  /// No description provided for @returnToPos.
  ///
  /// In en, this message translates to:
  /// **'Return to POS [Home]'**
  String get returnToPos;

  /// No description provided for @importSales.
  ///
  /// In en, this message translates to:
  /// **'Import Sales'**
  String get importSales;

  /// No description provided for @importPurchases.
  ///
  /// In en, this message translates to:
  /// **'Import Purchases'**
  String get importPurchases;

  /// No description provided for @exportReport.
  ///
  /// In en, this message translates to:
  /// **'Export Report'**
  String get exportReport;

  /// No description provided for @dismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get dismiss;

  /// No description provided for @noDataFound.
  ///
  /// In en, this message translates to:
  /// **'No records found'**
  String get noDataFound;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search...'**
  String get searchHint;

  /// No description provided for @saveChanges.
  ///
  /// In en, this message translates to:
  /// **'Save Changes'**
  String get saveChanges;

  /// No description provided for @tableInvoice.
  ///
  /// In en, this message translates to:
  /// **'INVOICE #'**
  String get tableInvoice;

  /// No description provided for @tableCustomer.
  ///
  /// In en, this message translates to:
  /// **'CUSTOMER'**
  String get tableCustomer;

  /// No description provided for @tableItems.
  ///
  /// In en, this message translates to:
  /// **'ITEMS'**
  String get tableItems;

  /// No description provided for @tableTotal.
  ///
  /// In en, this message translates to:
  /// **'TOTAL'**
  String get tableTotal;

  /// No description provided for @tableTotalAmount.
  ///
  /// In en, this message translates to:
  /// **'TOTAL AMOUNT'**
  String get tableTotalAmount;

  /// No description provided for @tableOutstanding.
  ///
  /// In en, this message translates to:
  /// **'OUTSTANDING'**
  String get tableOutstanding;

  /// No description provided for @tableStatus.
  ///
  /// In en, this message translates to:
  /// **'STATUS'**
  String get tableStatus;

  /// No description provided for @tableActions.
  ///
  /// In en, this message translates to:
  /// **'ACTIONS'**
  String get tableActions;

  /// No description provided for @tableStaffMember.
  ///
  /// In en, this message translates to:
  /// **'STAFF MEMBER'**
  String get tableStaffMember;

  /// No description provided for @tableDesignation.
  ///
  /// In en, this message translates to:
  /// **'DESIGNATION'**
  String get tableDesignation;

  /// No description provided for @tablePhone.
  ///
  /// In en, this message translates to:
  /// **'CONTACT / PHONE'**
  String get tablePhone;

  /// No description provided for @tableErpnextId.
  ///
  /// In en, this message translates to:
  /// **'ERPNEXT ID'**
  String get tableErpnextId;

  /// No description provided for @tablePinAuth.
  ///
  /// In en, this message translates to:
  /// **'PIN / AUTH'**
  String get tablePinAuth;

  /// No description provided for @tableVendor.
  ///
  /// In en, this message translates to:
  /// **'SUPPLIER / VENDOR'**
  String get tableVendor;

  /// No description provided for @tableDate.
  ///
  /// In en, this message translates to:
  /// **'DATE'**
  String get tableDate;

  /// No description provided for @tableItemCode.
  ///
  /// In en, this message translates to:
  /// **'ITEM CODE'**
  String get tableItemCode;

  /// No description provided for @tableItemName.
  ///
  /// In en, this message translates to:
  /// **'ITEM NAME'**
  String get tableItemName;

  /// No description provided for @tableCategory.
  ///
  /// In en, this message translates to:
  /// **'CATEGORY'**
  String get tableCategory;

  /// No description provided for @tableSize.
  ///
  /// In en, this message translates to:
  /// **'SIZE'**
  String get tableSize;

  /// No description provided for @tableMrp.
  ///
  /// In en, this message translates to:
  /// **'MRP (RETAIL)'**
  String get tableMrp;

  /// No description provided for @tableStock.
  ///
  /// In en, this message translates to:
  /// **'STOCK'**
  String get tableStock;

  /// No description provided for @tableCreditLimit.
  ///
  /// In en, this message translates to:
  /// **'CREDIT LIMIT'**
  String get tableCreditLimit;

  /// No description provided for @tableLoyaltyPoints.
  ///
  /// In en, this message translates to:
  /// **'POINTS'**
  String get tableLoyaltyPoints;

  /// No description provided for @tableDues.
  ///
  /// In en, this message translates to:
  /// **'HALKHATA DUES'**
  String get tableDues;

  /// No description provided for @cashierManagement.
  ///
  /// In en, this message translates to:
  /// **'Cashier Management'**
  String get cashierManagement;

  /// No description provided for @activeStaffCount.
  ///
  /// In en, this message translates to:
  /// **'Active Staff'**
  String get activeStaffCount;

  /// No description provided for @allStaffCount.
  ///
  /// In en, this message translates to:
  /// **'All Staff'**
  String get allStaffCount;

  /// No description provided for @registerNewCashier.
  ///
  /// In en, this message translates to:
  /// **'Register New Cashier'**
  String get registerNewCashier;

  /// No description provided for @registerStaffSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Register staff to assign sales, manage permissions, and provide a secure personal PIN.'**
  String get registerStaffSubtitle;

  /// No description provided for @staffFullName.
  ///
  /// In en, this message translates to:
  /// **'Staff Full Name'**
  String get staffFullName;

  /// No description provided for @designationRole.
  ///
  /// In en, this message translates to:
  /// **'Designation'**
  String get designationRole;

  /// No description provided for @cellPhone.
  ///
  /// In en, this message translates to:
  /// **'Cell / Phone'**
  String get cellPhone;

  /// No description provided for @personalEmail.
  ///
  /// In en, this message translates to:
  /// **'Personal Email'**
  String get personalEmail;

  /// No description provided for @pinAuthBadge.
  ///
  /// In en, this message translates to:
  /// **'PIN'**
  String get pinAuthBadge;

  /// No description provided for @editStaffProfile.
  ///
  /// In en, this message translates to:
  /// **'Edit Staff Profile'**
  String get editStaffProfile;

  /// No description provided for @staffPermissionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Permissions & Access'**
  String get staffPermissionsTitle;

  /// No description provided for @setStaffPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Set 4-Digit Personal PIN'**
  String get setStaffPinTitle;

  /// No description provided for @setStaffPinSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Set a secret 4-digit PIN to quickly sign in at the POS counter.'**
  String get setStaffPinSubtitle;

  /// No description provided for @newPin.
  ///
  /// In en, this message translates to:
  /// **'New 4-Digit PIN'**
  String get newPin;

  /// No description provided for @confirmPin.
  ///
  /// In en, this message translates to:
  /// **'Confirm 4-Digit PIN'**
  String get confirmPin;

  /// No description provided for @savePin.
  ///
  /// In en, this message translates to:
  /// **'SET PIN'**
  String get savePin;

  /// No description provided for @removeCashierTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove Cashier'**
  String get removeCashierTitle;

  /// No description provided for @removeCashierConfirm.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to remove/deactivate this cashier?'**
  String get removeCashierConfirm;

  /// No description provided for @deactivate.
  ///
  /// In en, this message translates to:
  /// **'DEACTIVATE'**
  String get deactivate;

  /// No description provided for @cashierPreset.
  ///
  /// In en, this message translates to:
  /// **'Cashier Preset (POS & Sales)'**
  String get cashierPreset;

  /// No description provided for @managerPreset.
  ///
  /// In en, this message translates to:
  /// **'Full Manager Preset'**
  String get managerPreset;

  /// No description provided for @quickAccessPresets.
  ///
  /// In en, this message translates to:
  /// **'Quick Access Presets:'**
  String get quickAccessPresets;

  /// No description provided for @periodToday.
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get periodToday;

  /// No description provided for @periodYesterday.
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get periodYesterday;

  /// No description provided for @period7Days.
  ///
  /// In en, this message translates to:
  /// **'Last 7 Days'**
  String get period7Days;

  /// No description provided for @period30Days.
  ///
  /// In en, this message translates to:
  /// **'Last 30 Days'**
  String get period30Days;

  /// No description provided for @periodThisMonth.
  ///
  /// In en, this message translates to:
  /// **'This Month'**
  String get periodThisMonth;

  /// No description provided for @periodThisYear.
  ///
  /// In en, this message translates to:
  /// **'This Year'**
  String get periodThisYear;

  /// No description provided for @periodCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom Range'**
  String get periodCustom;

  /// No description provided for @tabInvoices.
  ///
  /// In en, this message translates to:
  /// **'Invoices'**
  String get tabInvoices;

  /// No description provided for @tabCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar'**
  String get tabCalendar;

  /// No description provided for @tabPurchases.
  ///
  /// In en, this message translates to:
  /// **'Purchase Invoices'**
  String get tabPurchases;

  /// No description provided for @tabSuppliersNotebook.
  ///
  /// In en, this message translates to:
  /// **'Suppliers & Vendors (Notebook)'**
  String get tabSuppliersNotebook;

  /// No description provided for @tabCatalogHierarchy.
  ///
  /// In en, this message translates to:
  /// **'Catalog & Hierarchy'**
  String get tabCatalogHierarchy;

  /// No description provided for @tabStockBatches.
  ///
  /// In en, this message translates to:
  /// **'Stock & Inventory'**
  String get tabStockBatches;

  /// No description provided for @tabBarcodeStudio.
  ///
  /// In en, this message translates to:
  /// **'Barcode Generator'**
  String get tabBarcodeStudio;

  /// No description provided for @tabOverviewInsights.
  ///
  /// In en, this message translates to:
  /// **'Overview & Insights'**
  String get tabOverviewInsights;

  /// No description provided for @tabSalesProfit.
  ///
  /// In en, this message translates to:
  /// **'Sales & Profit'**
  String get tabSalesProfit;

  /// No description provided for @tabInventoryIntel.
  ///
  /// In en, this message translates to:
  /// **'Inventory Intelligence'**
  String get tabInventoryIntel;

  /// No description provided for @tabPurchasingCosts.
  ///
  /// In en, this message translates to:
  /// **'Purchasing & Costs'**
  String get tabPurchasingCosts;

  /// No description provided for @tabCustomerHalkhata.
  ///
  /// In en, this message translates to:
  /// **'Customer & Halkhata'**
  String get tabCustomerHalkhata;

  /// No description provided for @tabFinancialHealth.
  ///
  /// In en, this message translates to:
  /// **'Financial Health'**
  String get tabFinancialHealth;

  /// No description provided for @tabDataHealth.
  ///
  /// In en, this message translates to:
  /// **'Data Health'**
  String get tabDataHealth;

  /// No description provided for @tabAiAssistant.
  ///
  /// In en, this message translates to:
  /// **'AI Assistant'**
  String get tabAiAssistant;

  /// No description provided for @tabCashbook.
  ///
  /// In en, this message translates to:
  /// **'Cashbook'**
  String get tabCashbook;

  /// No description provided for @tabReconciliation.
  ///
  /// In en, this message translates to:
  /// **'Cash Reconciliation'**
  String get tabReconciliation;

  /// No description provided for @tabExpenses.
  ///
  /// In en, this message translates to:
  /// **'Expenses'**
  String get tabExpenses;

  /// No description provided for @tabReceivePay.
  ///
  /// In en, this message translates to:
  /// **'Receive & Pay'**
  String get tabReceivePay;

  /// No description provided for @tabTransfers.
  ///
  /// In en, this message translates to:
  /// **'Transfers & Settlements'**
  String get tabTransfers;

  /// No description provided for @tabVerification.
  ///
  /// In en, this message translates to:
  /// **'Account Verification'**
  String get tabVerification;

  /// No description provided for @tabLoansCapital.
  ///
  /// In en, this message translates to:
  /// **'Loans & Equity'**
  String get tabLoansCapital;

  /// No description provided for @tabBudgets.
  ///
  /// In en, this message translates to:
  /// **'Recurring & Budgets'**
  String get tabBudgets;

  /// No description provided for @tabPayables.
  ///
  /// In en, this message translates to:
  /// **'Purchasing Payables'**
  String get tabPayables;

  /// No description provided for @tabPolicyControls.
  ///
  /// In en, this message translates to:
  /// **'Policy & Settings'**
  String get tabPolicyControls;

  /// No description provided for @cashTender.
  ///
  /// In en, this message translates to:
  /// **'CASH TENDER'**
  String get cashTender;

  /// No description provided for @checkoutPayment.
  ///
  /// In en, this message translates to:
  /// **'CHECKOUT & PAYMENT'**
  String get checkoutPayment;

  /// No description provided for @memberBadge.
  ///
  /// In en, this message translates to:
  /// **'★ Member'**
  String get memberBadge;

  /// No description provided for @cashTendered.
  ///
  /// In en, this message translates to:
  /// **'CASH TENDERED'**
  String get cashTendered;

  /// No description provided for @totalPayableLabel.
  ///
  /// In en, this message translates to:
  /// **'TOTAL PAYABLE'**
  String get totalPayableLabel;

  /// No description provided for @shortfall.
  ///
  /// In en, this message translates to:
  /// **'SHORTFALL'**
  String get shortfall;

  /// No description provided for @quickCashExact.
  ///
  /// In en, this message translates to:
  /// **'Exact'**
  String get quickCashExact;

  /// No description provided for @confirmSaleEnter.
  ///
  /// In en, this message translates to:
  /// **'CONFIRM SALE [Enter]'**
  String get confirmSaleEnter;

  /// No description provided for @processSalesReturnTitle.
  ///
  /// In en, this message translates to:
  /// **'Process Sales Return & Exchange'**
  String get processSalesReturnTitle;

  /// No description provided for @exchangeItem.
  ///
  /// In en, this message translates to:
  /// **'Exchange for Other Item'**
  String get exchangeItem;

  /// No description provided for @cancelInvoiceTitle.
  ///
  /// In en, this message translates to:
  /// **'Cancel Sales Invoice'**
  String get cancelInvoiceTitle;

  /// No description provided for @cancelInvoicePrompt.
  ///
  /// In en, this message translates to:
  /// **'Are you sure you want to cancel this invoice? This will reverse GL entries and restore stock.'**
  String get cancelInvoicePrompt;

  /// No description provided for @statusSuspended.
  ///
  /// In en, this message translates to:
  /// **'Suspended'**
  String get statusSuspended;

  /// No description provided for @statusLeft.
  ///
  /// In en, this message translates to:
  /// **'Left'**
  String get statusLeft;

  /// Title of the digital receipt preview dialog
  ///
  /// In en, this message translates to:
  /// **'DIGITAL RECEIPT'**
  String get dialogDigitalReceipt;

  /// Header title of the product confirmation modal on POS scan
  ///
  /// In en, this message translates to:
  /// **'PRODUCT CONFIRMATION'**
  String get productConfirmationTitle;

  /// Subtitle indicating ERPNext backend scan verification
  ///
  /// In en, this message translates to:
  /// **'Scan Verified via ERPNext'**
  String get scanVerifiedViaErpnext;

  /// SKU badge in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'SKU: {code}'**
  String productSkuBadge(String code);

  /// Barcode badge in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Barcode: {code}'**
  String productBarcodeBadge(String code);

  /// Item group badge in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Group: {group}'**
  String productGroupBadge(String group);

  /// Stock availability badge in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Stock: {count} {uom}'**
  String productStockBadge(String count, String uom);

  /// Out of stock warning badge in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Out of Stock (0 {uom})'**
  String productOutOfStockBadge(String uom);

  /// Unit price label
  ///
  /// In en, this message translates to:
  /// **'Unit Price'**
  String get unitPrice;

  /// Quantity to add label in product confirmation dialog
  ///
  /// In en, this message translates to:
  /// **'Quantity to Add'**
  String get quantityToAdd;

  /// Cancel button with Esc shortcut indicator
  ///
  /// In en, this message translates to:
  /// **'CANCEL [Esc]'**
  String get cancelEsc;

  /// Add to cart button with Enter shortcut indicator and total amount
  ///
  /// In en, this message translates to:
  /// **'ADD TO CART [Enter] (৳ {amount})'**
  String addToCartEnter(String amount);

  /// Offline sale confirmation notice banner
  ///
  /// In en, this message translates to:
  /// **'⚡ Sale recorded offline ({txId}). Queued for sync.'**
  String saleRecordedOffline(String txId);

  /// Checkbox title for redeeming customer loyalty points
  ///
  /// In en, this message translates to:
  /// **'Redeem Loyalty Points'**
  String get redeemLoyaltyPoints;

  /// Available loyalty points summary
  ///
  /// In en, this message translates to:
  /// **'{points} pts available'**
  String loyaltyPointsAvailable(String points);

  /// Loyalty points redemption explanation
  ///
  /// In en, this message translates to:
  /// **'Apply {points} pts for ৳{discount} discount on this bill'**
  String applyLoyaltyDiscount(String points, String discount);

  /// Net amount due header in cash tender modal
  ///
  /// In en, this message translates to:
  /// **'Net Amount Due'**
  String get netAmountDue;

  /// Payment amount label with payment mode name
  ///
  /// In en, this message translates to:
  /// **'Payment Amount ({mode}):'**
  String paymentAmountMode(String mode);

  /// MFS or card transaction ID text field label
  ///
  /// In en, this message translates to:
  /// **'{mode} Transaction ID / Ref No (Optional)'**
  String transactionIdOptional(String mode);

  /// Placeholder hint for transaction ID
  ///
  /// In en, this message translates to:
  /// **'e.g. 9J47AB12 or POS slip number'**
  String get transactionIdHint;

  /// Enter shortcut badge
  ///
  /// In en, this message translates to:
  /// **'[Enter]'**
  String get enterShortcut;

  /// Header for split payment breakdown rows
  ///
  /// In en, this message translates to:
  /// **'Split Payment Tenders'**
  String get splitPaymentTenders;

  /// Button to add a split tender line
  ///
  /// In en, this message translates to:
  /// **'Add Tender Row'**
  String get addTenderRow;

  /// Compact hint for split tender transaction reference
  ///
  /// In en, this message translates to:
  /// **'Txn ID / Ref'**
  String get txnIdRefHint;

  /// Running split tender total vs payable status
  ///
  /// In en, this message translates to:
  /// **'Tendered: ৳{tendered} / Due: ৳{due}'**
  String splitTenderSummary(String tendered, String due);

  /// Error message when split tender total is insufficient
  ///
  /// In en, this message translates to:
  /// **'Total split tendered (৳ {tendered}) is less than total payable (৳ {payable}).'**
  String splitTenderShortfallError(String tendered, String payable);

  /// Dialog title for opening a physical cash drawer shift
  ///
  /// In en, this message translates to:
  /// **'Open Cash Drawer Shift'**
  String get openCashDrawerShift;

  /// Description explaining table drawer shift opening
  ///
  /// In en, this message translates to:
  /// **'Tillpost software-managed physical table drawer shift. Enter the starting cash counted inside the physical drawer.'**
  String get openDrawerShiftDesc;

  /// Label for opening cash input
  ///
  /// In en, this message translates to:
  /// **'Opening Cash Balance (৳)'**
  String get openingCashBalanceLabel;

  /// Label for opening shift notes
  ///
  /// In en, this message translates to:
  /// **'Opening Notes (Optional)'**
  String get openingNotesLabel;

  /// All caps cancel button
  ///
  /// In en, this message translates to:
  /// **'CANCEL'**
  String get cancelUpper;

  /// Start drawer shift button label
  ///
  /// In en, this message translates to:
  /// **'START SHIFT'**
  String get startShift;

  /// Error notification prefix
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String failedWithError(String error);

  /// Reconciliation modal title
  ///
  /// In en, this message translates to:
  /// **'Cash Drawer Shift Reconciliation'**
  String get drawerReconciliationTitle;

  /// Drawer session metadata summary
  ///
  /// In en, this message translates to:
  /// **'Session: {session} • Opened by: {operator}'**
  String sessionOpenedBy(String session, String operator);

  /// Closing count input label
  ///
  /// In en, this message translates to:
  /// **'Actual Counted Cash in Physical Drawer (৳)'**
  String get actualCountedCashLabel;

  /// Drawer discrepancy header
  ///
  /// In en, this message translates to:
  /// **'Drawer Variance:'**
  String get drawerVarianceLabel;

  /// Reason selector for cash shortage/surplus
  ///
  /// In en, this message translates to:
  /// **'Discrepancy Reason'**
  String get discrepancyReasonLabel;

  /// Discrepancy reason: balanced
  ///
  /// In en, this message translates to:
  /// **'Normal balancing (No variance)'**
  String get reasonNormalBalancing;

  /// Discrepancy reason: cash shortage
  ///
  /// In en, this message translates to:
  /// **'Cash shortage'**
  String get reasonCashShortage;

  /// Discrepancy reason: incorrect change
  ///
  /// In en, this message translates to:
  /// **'Incorrect change given'**
  String get reasonIncorrectChange;

  /// Discrepancy reason: cash surplus
  ///
  /// In en, this message translates to:
  /// **'Cash surplus'**
  String get reasonCashSurplus;

  /// Discrepancy reason: tip or round off
  ///
  /// In en, this message translates to:
  /// **'Customer tip / round-off'**
  String get reasonCustomerTip;

  /// Discrepancy reason: other
  ///
  /// In en, this message translates to:
  /// **'Other reason'**
  String get reasonOther;

  /// Label for closing shift notes
  ///
  /// In en, this message translates to:
  /// **'Closing Shift Notes (Optional)'**
  String get closingNotesLabel;

  /// Button to dismiss reconciliation without closing shift
  ///
  /// In en, this message translates to:
  /// **'KEEP OPEN'**
  String get keepOpen;

  /// Button to close drawer and submit reconciliation
  ///
  /// In en, this message translates to:
  /// **'CLOSE DRAWER & END SHIFT'**
  String get closeDrawerEndShift;

  /// Warning when no cashiers exist in the system
  ///
  /// In en, this message translates to:
  /// **'No cashier registered. Please register a cashier in Settings → Cashiers first.'**
  String get noCashierRegistered;

  /// Cashier selection dialog title
  ///
  /// In en, this message translates to:
  /// **'Select Active Cashier'**
  String get selectActiveCashier;

  /// Cashier prompt description
  ///
  /// In en, this message translates to:
  /// **'Please select which cashier is processing this POS transaction:'**
  String get selectCashierPrompt;

  /// Cashier prefix label
  ///
  /// In en, this message translates to:
  /// **'Cashier:'**
  String get cashierLabel;

  /// Unassigned cashier indicator
  ///
  /// In en, this message translates to:
  /// **'Unassigned'**
  String get unassigned;

  /// Add button with plus prefix
  ///
  /// In en, this message translates to:
  /// **'+ Add'**
  String get addPlus;

  /// Dropdown label to select cashier
  ///
  /// In en, this message translates to:
  /// **'Select Cashier ▼'**
  String get selectCashierDropdown;

  /// Elevation password prompt label
  ///
  /// In en, this message translates to:
  /// **'Manager Master Password'**
  String get managerMasterPasswordLabel;

  /// Elevation approval button label
  ///
  /// In en, this message translates to:
  /// **'AUTHORIZE'**
  String get authorizeUpper;

  /// Policy error when percentage discounts are locked
  ///
  /// In en, this message translates to:
  /// **'Percentage discounts are disabled by store policy.'**
  String get percentageDiscountsDisabled;

  /// Policy error when flat discounts are locked
  ///
  /// In en, this message translates to:
  /// **'Fixed amount discounts are disabled by store policy.'**
  String get flatDiscountsDisabled;

  /// Policy error when percentage discount exceeds limit
  ///
  /// In en, this message translates to:
  /// **'Discount exceeds maximum limit of {limit}%.'**
  String discountExceedsMaxPercent(String limit);

  /// Policy error when flat discount exceeds limit
  ///
  /// In en, this message translates to:
  /// **'Discount exceeds maximum limit of ৳{limit}.'**
  String discountExceedsMaxFlat(String limit);

  /// Error banner when manager elevation is rejected
  ///
  /// In en, this message translates to:
  /// **'Manager authorization declined.'**
  String get managerAuthDeclined;

  /// Scanner workstation card header
  ///
  /// In en, this message translates to:
  /// **'SCANNER'**
  String get scannerTitle;

  /// F2 keyboard shortcut chip
  ///
  /// In en, this message translates to:
  /// **'[F2]'**
  String get f2Shortcut;

  /// Input hint for barcode scanner field
  ///
  /// In en, this message translates to:
  /// **'Scan or type barcode (e.g. FER01001)...'**
  String get scanBarcodeHint;

  /// Manual quick product chips header
  ///
  /// In en, this message translates to:
  /// **'QUICK CATALOG (MANUAL FALLBACK)'**
  String get quickCatalogTitle;

  /// Shortcuts cheat-sheet header
  ///
  /// In en, this message translates to:
  /// **'KEYBOARD SHORTCUTS'**
  String get keyboardShortcutsTitle;

  /// Keybinding cheat-sheet line
  ///
  /// In en, this message translates to:
  /// **'[/] or [F2] Search • [F12] Pay • [Alt+1..3] Tabs • [Esc] Cancel'**
  String get keyboardShortcutsHelp;

  /// Store return and exchange policy reminder
  ///
  /// In en, this message translates to:
  /// **'7-Day Exchange Policy with invoice & tags attached.'**
  String get exchangePolicyNotice;

  /// Customer card header
  ///
  /// In en, this message translates to:
  /// **'CUSTOMER'**
  String get customerTitle;

  /// Skip customer lookup button
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// Registered customer loyalty badge
  ///
  /// In en, this message translates to:
  /// **'★ Member'**
  String get memberStarBadge;

  /// Points value badge
  ///
  /// In en, this message translates to:
  /// **'★ {pts} pts (৳{val})'**
  String customerPointsBadge(String pts, String val);

  /// Customer outstanding dues badge
  ///
  /// In en, this message translates to:
  /// **'Due: ৳{due}'**
  String customerDueBadge(String due);

  /// Customer phone badge
  ///
  /// In en, this message translates to:
  /// **'Mobile: {phone}'**
  String customerMobileBadge(String phone);

  /// Customer email badge
  ///
  /// In en, this message translates to:
  /// **'Email: {email}'**
  String customerEmailBadge(String email);

  /// Customer birthday badge
  ///
  /// In en, this message translates to:
  /// **'DOB: {dob}'**
  String customerDobBadge(String dob);

  /// Tooltip to detach selected customer from cart
  ///
  /// In en, this message translates to:
  /// **'Clear Customer'**
  String get clearCustomerTooltip;

  /// Walk-in customer sub-label
  ///
  /// In en, this message translates to:
  /// **'Guest / No phone registered'**
  String get guestNoPhone;

  /// Customer search input header
  ///
  /// In en, this message translates to:
  /// **'LOOKUP OR ENTER MOBILE NUMBER'**
  String get lookupMobileNumberTitle;

  /// Customer phone/name search field hint
  ///
  /// In en, this message translates to:
  /// **'e.g. 01711000111 or name...'**
  String get customerSearchHint;

  /// Quick customer creation accordion header
  ///
  /// In en, this message translates to:
  /// **'QUICK CREATE CUSTOMER'**
  String get quickCreateCustomerTitle;

  /// Name input label for new customer
  ///
  /// In en, this message translates to:
  /// **'Customer Name'**
  String get customerNameLabel;

  /// Email input label for new customer
  ///
  /// In en, this message translates to:
  /// **'Email Address (Optional)'**
  String get emailOptionalLabel;

  /// Birthdate input label for new customer
  ///
  /// In en, this message translates to:
  /// **'Date of Birth (YYYY-MM-DD, Optional)'**
  String get dobOptionalLabel;

  /// Notes input label for new customer
  ///
  /// In en, this message translates to:
  /// **'WhatsApp / Telegram / Notes'**
  String get notesOptionalLabel;

  /// Button to save new customer and attach to cart
  ///
  /// In en, this message translates to:
  /// **'SAVE & SELECT CUSTOMER'**
  String get saveSelectCustomer;

  /// Customer search instructional line 1
  ///
  /// In en, this message translates to:
  /// **'Search customer by mobile number or name.'**
  String get searchCustomerHelp1;

  /// Customer search instructional line 2
  ///
  /// In en, this message translates to:
  /// **'Unregistered numbers can be saved with one click.'**
  String get searchCustomerHelp2;

  /// Sale context card header
  ///
  /// In en, this message translates to:
  /// **'SALE INFORMATION'**
  String get saleInformationTitle;

  /// Store branch metadata label
  ///
  /// In en, this message translates to:
  /// **'Store Branch:'**
  String get storeBranchLabel;

  /// Default shop outlet name
  ///
  /// In en, this message translates to:
  /// **'Dhaka Flagship Outlet'**
  String get dhakaFlagshipOutlet;

  /// Price list metadata label
  ///
  /// In en, this message translates to:
  /// **'Price List:'**
  String get priceListLabel;

  /// Default price list value
  ///
  /// In en, this message translates to:
  /// **'Standard Selling (BDT ৳)'**
  String get standardSellingBdt;

  /// Invoice type metadata label
  ///
  /// In en, this message translates to:
  /// **'Invoice Type:'**
  String get invoiceTypeLabel;

  /// ERPNext POS invoice type description
  ///
  /// In en, this message translates to:
  /// **'Native POS Sales Invoice'**
  String get nativePosSalesInvoice;

  /// Shopping cart pane header
  ///
  /// In en, this message translates to:
  /// **'CURRENT CART'**
  String get currentCartTitle;

  /// Flat amount discount toggle button
  ///
  /// In en, this message translates to:
  /// **'৳ Flat'**
  String get flatDiscountToggle;

  /// Percentage discount toggle button
  ///
  /// In en, this message translates to:
  /// **'% Pct'**
  String get percentDiscountToggle;

  /// Primary POS checkout button with total and F12 shortcut
  ///
  /// In en, this message translates to:
  /// **'PAY / CHECKOUT (৳ {total}) [F12]'**
  String payCheckoutWithTotal(String total);

  /// Disabled checkout button label when cart is empty
  ///
  /// In en, this message translates to:
  /// **'CART EMPTY'**
  String get cartEmptyUpper;

  /// Remove line item button tooltip
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get removeTooltip;

  /// Offline drawer title
  ///
  /// In en, this message translates to:
  /// **'Offline Sales Queue & Sync Log'**
  String get offlineQueueTitle;

  /// Offline drawer subtitle
  ///
  /// In en, this message translates to:
  /// **'Local write-ahead log for load shedding resilience'**
  String get offlineQueueSubtitle;

  /// Button to trigger immediate offline sync
  ///
  /// In en, this message translates to:
  /// **'SYNC NOW'**
  String get syncNow;

  /// Number of companion mobile scanner scans
  ///
  /// In en, this message translates to:
  /// **'{count} scans'**
  String scansCount(String count);

  /// Button to prune completed offline queue records
  ///
  /// In en, this message translates to:
  /// **'Prune Synced'**
  String get pruneSynced;

  /// Empty state label for offline queue
  ///
  /// In en, this message translates to:
  /// **'No offline transactions in queue.'**
  String get noOfflineTxns;

  /// Offline queue accounting integrity note
  ///
  /// In en, this message translates to:
  /// **'ERPNext remains single accounting truth. Queue automatically manages idempotency.'**
  String get offlineQueueFooterNotice;

  /// Offline queue transaction line summary
  ///
  /// In en, this message translates to:
  /// **'Customer: {cust} • Cashier: {cashier} • {count} item(s)'**
  String offlineTxnItemDesc(String cust, String cashier, String count);

  /// Synced ERPNext invoice identifier
  ///
  /// In en, this message translates to:
  /// **'ERPNext Invoice: {id}'**
  String erpnextInvoiceIdDesc(String id);

  /// Offline sync error description
  ///
  /// In en, this message translates to:
  /// **'Error: {err}'**
  String offlineTxnErrorDesc(String err);

  /// Payment method header in tender modal
  ///
  /// In en, this message translates to:
  /// **'PAYMENT METHOD'**
  String get paymentMethodUpper;

  /// Active split payment toggle badge
  ///
  /// In en, this message translates to:
  /// **'SPLIT (Cash+MFS)'**
  String get splitModeActive;

  /// Split payment toggle button label
  ///
  /// In en, this message translates to:
  /// **'Split Payment'**
  String get splitPaymentToggle;

  /// Tender modal cash received label
  ///
  /// In en, this message translates to:
  /// **'CASH RECEIVED FROM CUSTOMER'**
  String get cashReceivedFromCustomer;

  /// Cancel button with Esc key label
  ///
  /// In en, this message translates to:
  /// **'Cancel [Esc]'**
  String get cancelWithEsc;

  /// Change amount in split tender summary
  ///
  /// In en, this message translates to:
  /// **'Change: ৳{amount}'**
  String splitChangeAmount(String amount);

  /// Shortfall amount in split tender summary
  ///
  /// In en, this message translates to:
  /// **'Shortfall: -৳{amount}'**
  String splitShortfallAmount(String amount);

  /// Banner message when item added to cart
  ///
  /// In en, this message translates to:
  /// **'Added: {name} (x{qty}) - ৳{total}'**
  String itemAddedStatus(String name, String qty, String total);

  /// Banner message when customer selected
  ///
  /// In en, this message translates to:
  /// **'Customer selected: {name}'**
  String customerSelectedStatus(String name);

  /// Banner message when continuing as walk-in
  ///
  /// In en, this message translates to:
  /// **'Continuing as Walk-in Customer'**
  String get continuingWalkInStatus;

  /// Banner message when customer created
  ///
  /// In en, this message translates to:
  /// **'Customer created: {name}{member}'**
  String customerCreatedStatus(String name, String member);

  /// Error message when customer creation fails
  ///
  /// In en, this message translates to:
  /// **'Failed to create customer.'**
  String get failedCreateCustomer;

  /// Error message with details when customer creation fails
  ///
  /// In en, this message translates to:
  /// **'Failed to create customer: {error}'**
  String failedCreateCustomerError(String error);

  /// Title of manager authorization dialog
  ///
  /// In en, this message translates to:
  /// **'Manager Approval Required'**
  String get managerApprovalRequired;

  /// Reason for manager discount approval
  ///
  /// In en, this message translates to:
  /// **'Discount of {discount} exceeds cashier limit. Manager authorization required.'**
  String managerDiscountApprovalReason(String discount);

  /// No description provided for @belowBuyingPriceTitle.
  ///
  /// In en, this message translates to:
  /// **'Below buying price'**
  String get belowBuyingPriceTitle;

  /// No description provided for @belowBuyingPriceReason.
  ///
  /// In en, this message translates to:
  /// **'This discount sells the cart below what it cost (৳{cost}). Enter the master password to allow it.'**
  String belowBuyingPriceReason(String cost);

  /// Validation error when manager password is empty
  ///
  /// In en, this message translates to:
  /// **'Password required'**
  String get passwordRequired;

  /// Validation error when manager password is wrong
  ///
  /// In en, this message translates to:
  /// **'Invalid manager password'**
  String get invalidManagerPassword;

  /// Button label to sync pending sales with count
  ///
  /// In en, this message translates to:
  /// **'Sync Pending ({count})'**
  String syncPendingCount(String count);

  /// Metric label for total logged offline sales
  ///
  /// In en, this message translates to:
  /// **'Total Logged'**
  String get totalLogged;

  /// Metric label for pending sync offline sales
  ///
  /// In en, this message translates to:
  /// **'Pending Sync'**
  String get pendingSync;

  /// Metric label for offline sales requiring attention
  ///
  /// In en, this message translates to:
  /// **'Requires Attention'**
  String get requiresAttention;

  /// Sync in progress status
  ///
  /// In en, this message translates to:
  /// **'Syncing...'**
  String get syncing;

  /// Pill label when sync has alerts
  ///
  /// In en, this message translates to:
  /// **'Sync alert ({count})'**
  String syncAlertCount(String count);

  /// Pill label showing 1 pending sync sale
  ///
  /// In en, this message translates to:
  /// **'1 sale waiting to sync'**
  String get saleWaitingToSync;

  /// Pill label showing pending sync sales count
  ///
  /// In en, this message translates to:
  /// **'{count} sales waiting to sync'**
  String salesWaitingToSync(String count);

  /// Pill label when all sales are synced
  ///
  /// In en, this message translates to:
  /// **'All sales synced'**
  String get allSalesSynced;

  /// No description provided for @lanConnected.
  ///
  /// In en, this message translates to:
  /// **'LAN Connected'**
  String get lanConnected;

  /// No description provided for @tailscaleSynced.
  ///
  /// In en, this message translates to:
  /// **'Tailscale Synced'**
  String get tailscaleSynced;

  /// No description provided for @offlineQueueActive.
  ///
  /// In en, this message translates to:
  /// **'Offline Queue Active ({count} pending)'**
  String offlineQueueActive(String count);

  /// No description provided for @paymentWaitingAlert.
  ///
  /// In en, this message translates to:
  /// **'Waiting for {mode} payment alert…'**
  String paymentWaitingAlert(String mode);

  /// No description provided for @paymentAlertMatched.
  ///
  /// In en, this message translates to:
  /// **'Payment received · {trxId} · completing…'**
  String paymentAlertMatched(String trxId);

  /// No description provided for @manualVerifyCustomerScreen.
  ///
  /// In en, this message translates to:
  /// **'Manual Verify (Customer Screen Checked) [F9]'**
  String get manualVerifyCustomerScreen;

  /// No description provided for @auditPendingDelayedSlip.
  ///
  /// In en, this message translates to:
  /// **'Audit Pending / Delayed Slip'**
  String get auditPendingDelayedSlip;

  /// No description provided for @auditPendingHint.
  ///
  /// In en, this message translates to:
  /// **'Sell now; the payment is flagged for the owner to check later.'**
  String get auditPendingHint;

  /// No description provided for @customerTrxIdOrLast4.
  ///
  /// In en, this message translates to:
  /// **'Customer TrxID / Last 4 Digits'**
  String get customerTrxIdOrLast4;

  /// LAN companion scanner running address
  ///
  /// In en, this message translates to:
  /// **'Mobile Scanner: {address}'**
  String mobileScannerAddress(String address);

  /// LAN companion scanner standby status
  ///
  /// In en, this message translates to:
  /// **'Mobile Scanner: Standby'**
  String get mobileScannerStandby;

  /// Shift reconciliation sales cash in label
  ///
  /// In en, this message translates to:
  /// **'POS Sales Cash-In:'**
  String get posSalesCashIn;

  /// Shift reconciliation expenses payout label
  ///
  /// In en, this message translates to:
  /// **'Expenses & Payouts:'**
  String get expensesPayouts;

  /// Shift reconciliation expected cash label
  ///
  /// In en, this message translates to:
  /// **'Expected Cash in Drawer:'**
  String get expectedCashInDrawer;

  /// Shift reconciliation opening cash label
  ///
  /// In en, this message translates to:
  /// **'Opening Cash Balance:'**
  String get openingCashBalanceColon;

  /// Snackbar message when drawer shift opened
  ///
  /// In en, this message translates to:
  /// **'Cash drawer shift opened successfully.'**
  String get drawerShiftOpenedSuccess;

  /// Snackbar message when drawer shift closed
  ///
  /// In en, this message translates to:
  /// **'Cash drawer shift closed and reconciled successfully.'**
  String get drawerShiftClosedSuccess;

  /// Drawer variance label
  ///
  /// In en, this message translates to:
  /// **'Drawer Variance:'**
  String get drawerVarianceColon;

  /// Variance indicator when drawer is perfectly balanced
  ///
  /// In en, this message translates to:
  /// **'৳0 (Balanced)'**
  String get varianceBalanced;

  /// Variance indicator when drawer has excess cash
  ///
  /// In en, this message translates to:
  /// **'+৳{amount} (Excess)'**
  String varianceExcess(String amount);

  /// Variance indicator when drawer has shortage
  ///
  /// In en, this message translates to:
  /// **'-৳{amount} (Shortage)'**
  String varianceShortage(String amount);

  /// None chip label
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get none;

  /// Sync result notification on success
  ///
  /// In en, this message translates to:
  /// **'Sync complete: {synced} synced successfully ({duplicates} duplicates ignored)'**
  String syncResultSuccess(String synced, String duplicates);

  /// Sync result notification on failure
  ///
  /// In en, this message translates to:
  /// **'Sync result: {synced} synced, {failed} failed ({message})'**
  String syncResultFailed(String synced, String failed, String message);

  /// Synced status or count label
  ///
  /// In en, this message translates to:
  /// **'Synced'**
  String get synced;

  /// Barcode label
  ///
  /// In en, this message translates to:
  /// **'Barcode'**
  String get barcode;

  /// Batch A translation key for categoriesUpper
  ///
  /// In en, this message translates to:
  /// **'CATEGORIES'**
  String get categoriesUpper;

  /// Batch A translation key for allCategories
  ///
  /// In en, this message translates to:
  /// **'All Categories'**
  String get allCategories;

  /// Batch A translation key for selectAll
  ///
  /// In en, this message translates to:
  /// **'Select All'**
  String get selectAll;

  /// Batch A translation key for deselectAll
  ///
  /// In en, this message translates to:
  /// **'Deselect All'**
  String get deselectAll;

  /// Batch A translation key for clearSelection
  ///
  /// In en, this message translates to:
  /// **'Clear Selection'**
  String get clearSelection;

  /// Batch A translation key for addRootCategory
  ///
  /// In en, this message translates to:
  /// **'Add Root Category'**
  String get addRootCategory;

  /// Batch A translation key for addSubcategory
  ///
  /// In en, this message translates to:
  /// **'Add Subcategory'**
  String get addSubcategory;

  /// Batch A translation key for renameCategory
  ///
  /// In en, this message translates to:
  /// **'Rename Category'**
  String get renameCategory;

  /// Batch A translation key for moveCategory
  ///
  /// In en, this message translates to:
  /// **'Move Category'**
  String get moveCategory;

  /// Batch A translation key for safeDeleteEllipsis
  ///
  /// In en, this message translates to:
  /// **'Safe Delete...'**
  String get safeDeleteEllipsis;

  /// Batch A translation key for addNewProduct
  ///
  /// In en, this message translates to:
  /// **'Add New Product'**
  String get addNewProduct;

  /// Batch A translation key for templateFamily
  ///
  /// In en, this message translates to:
  /// **'Template / Family'**
  String get templateFamily;

  /// Batch A translation key for pendingIntake
  ///
  /// In en, this message translates to:
  /// **'Pending Intake'**
  String get pendingIntake;

  /// Batch A translation key for bulkMove
  ///
  /// In en, this message translates to:
  /// **'Bulk Move'**
  String get bulkMove;

  /// Batch A translation key for bulkDeactivate
  ///
  /// In en, this message translates to:
  /// **'Bulk Deactivate'**
  String get bulkDeactivate;

  /// Batch A translation key for bulkActivate
  ///
  /// In en, this message translates to:
  /// **'Bulk Activate'**
  String get bulkActivate;

  /// Batch A translation key for bulkDelete
  ///
  /// In en, this message translates to:
  /// **'Bulk Delete'**
  String get bulkDelete;

  /// Batch A translation key for balances
  ///
  /// In en, this message translates to:
  /// **'Balances'**
  String get balances;

  /// Batch A translation key for ledgerHistory
  ///
  /// In en, this message translates to:
  /// **'Ledger History'**
  String get ledgerHistory;

  /// Batch A translation key for adjustReplenishStock
  ///
  /// In en, this message translates to:
  /// **'Adjust / Replenish Stock'**
  String get adjustReplenishStock;

  /// Batch A translation key for barcodeStudioTitle
  ///
  /// In en, this message translates to:
  /// **'Printable Barcode Label Studio'**
  String get barcodeStudioTitle;

  /// Batch A translation key for barcodeStudioSubtitle
  ///
  /// In en, this message translates to:
  /// **'Generate unique barcodes for inventory and print via Thermal Label Printer (50x30mm) or A4 Print Sheets (3x8 grid).'**
  String get barcodeStudioSubtitle;

  /// Batch A translation key for thermalLabelPreviewTitle
  ///
  /// In en, this message translates to:
  /// **'50mm x 30mm THERMAL LABEL PREVIEW'**
  String get thermalLabelPreviewTitle;

  /// Batch A translation key for printCopiesColon
  ///
  /// In en, this message translates to:
  /// **'Print Copies:'**
  String get printCopiesColon;

  /// Batch A translation key for printStickersThermal
  ///
  /// In en, this message translates to:
  /// **'Print Stickers (Thermal)'**
  String get printStickersThermal;

  /// Batch A translation key for generateA4Sheet
  ///
  /// In en, this message translates to:
  /// **'Generate A4 Sheet'**
  String get generateA4Sheet;

  /// Batch A translation key for generateA4Grid
  ///
  /// In en, this message translates to:
  /// **'Generate A4 Print Sheet (3×8 Grid)'**
  String get generateA4Grid;

  /// Batch A translation key for missingBarcodesOnly
  ///
  /// In en, this message translates to:
  /// **'Missing Barcodes Only'**
  String get missingBarcodesOnly;

  /// Batch A translation key for toggleAll
  ///
  /// In en, this message translates to:
  /// **'Toggle All'**
  String get toggleAll;

  /// Batch A translation key for batchLabelSelection
  ///
  /// In en, this message translates to:
  /// **'BATCH LABEL SELECTION'**
  String get batchLabelSelection;

  /// Batch A translation key for manualSkuBarcodeAssignment
  ///
  /// In en, this message translates to:
  /// **'MANUAL SKU / BARCODE ASSIGNMENT'**
  String get manualSkuBarcodeAssignment;

  /// Batch A translation key for targetItem
  ///
  /// In en, this message translates to:
  /// **'Target Item'**
  String get targetItem;

  /// Batch A translation key for barcodeString
  ///
  /// In en, this message translates to:
  /// **'Barcode String'**
  String get barcodeString;

  /// Batch A translation key for update
  ///
  /// In en, this message translates to:
  /// **'Update'**
  String get update;

  /// Batch A translation key for saveAndAddSimilar
  ///
  /// In en, this message translates to:
  /// **'SAVE AND ADD SIMILAR PRODUCT'**
  String get saveAndAddSimilar;

  /// Batch A translation key for saveProduct
  ///
  /// In en, this message translates to:
  /// **'SAVE PRODUCT'**
  String get saveProduct;

  /// Batch A translation key for normalDelete
  ///
  /// In en, this message translates to:
  /// **'Normal Delete (Safe Deactivate)'**
  String get normalDelete;

  /// Batch A translation key for masterPermanentPurge
  ///
  /// In en, this message translates to:
  /// **'Master Permanent Purge...'**
  String get masterPermanentPurge;

  /// Batch A translation key for generatePrintableBarcode
  ///
  /// In en, this message translates to:
  /// **'Generate Printable Barcode'**
  String get generatePrintableBarcode;

  /// Batch A translation key for productNameHint
  ///
  /// In en, this message translates to:
  /// **'Product Name * (e.g. Casual Pant, Embroidered Kurti)'**
  String get productNameHint;

  /// Batch A translation key for categoryGroup
  ///
  /// In en, this message translates to:
  /// **'Category / Group'**
  String get categoryGroup;

  /// Batch A translation key for categoryTypeRequired
  ///
  /// In en, this message translates to:
  /// **'Category / Type *'**
  String get categoryTypeRequired;

  /// Batch A translation key for categoryItemGroupRequired
  ///
  /// In en, this message translates to:
  /// **'Category / Item Group *'**
  String get categoryItemGroupRequired;

  /// Batch A translation key for noProfileAssigned
  ///
  /// In en, this message translates to:
  /// **'No profile assigned'**
  String get noProfileAssigned;

  /// Batch A translation key for configure
  ///
  /// In en, this message translates to:
  /// **'Configure'**
  String get configure;

  /// Batch A translation key for configureProfileEllipsis
  ///
  /// In en, this message translates to:
  /// **'⚙ Configure profile...'**
  String get configureProfileEllipsis;

  /// Batch A translation key for itemCodeSkuAuto
  ///
  /// In en, this message translates to:
  /// **'Item Code / SKU (Auto-generated if empty)'**
  String get itemCodeSkuAuto;

  /// Batch A translation key for barcodeAuto
  ///
  /// In en, this message translates to:
  /// **'Barcode (Auto-generated if empty or scan tag)'**
  String get barcodeAuto;

  /// Batch A translation key for descriptionNotesOptional
  ///
  /// In en, this message translates to:
  /// **'Description / Fabric Care Notes (Optional)'**
  String get descriptionNotesOptional;

  /// Batch A translation key for isGroupNode
  ///
  /// In en, this message translates to:
  /// **'Is Group Node?'**
  String get isGroupNode;

  /// Batch A translation key for canHoldSubcategories
  ///
  /// In en, this message translates to:
  /// **'Can hold subcategories inside'**
  String get canHoldSubcategories;

  /// Batch A translation key for createCategory
  ///
  /// In en, this message translates to:
  /// **'Create Category'**
  String get createCategory;

  /// Batch A translation key for createCategoryUpper
  ///
  /// In en, this message translates to:
  /// **'CREATE CATEGORY'**
  String get createCategoryUpper;

  /// Batch A translation key for categoryNameRequired
  ///
  /// In en, this message translates to:
  /// **'Category Name *'**
  String get categoryNameRequired;

  /// Batch A translation key for parentCategory
  ///
  /// In en, this message translates to:
  /// **'Parent Category'**
  String get parentCategory;

  /// Batch A translation key for newCategoryNameRequired
  ///
  /// In en, this message translates to:
  /// **'New Category Name *'**
  String get newCategoryNameRequired;

  /// Batch A translation key for renameCategoryUpper
  ///
  /// In en, this message translates to:
  /// **'RENAME CATEGORY'**
  String get renameCategoryUpper;

  /// Batch A translation key for newParentCategory
  ///
  /// In en, this message translates to:
  /// **'New Parent Category'**
  String get newParentCategory;

  /// Batch A translation key for moveCategoryUpper
  ///
  /// In en, this message translates to:
  /// **'MOVE CATEGORY'**
  String get moveCategoryUpper;

  /// Batch A translation key for reassignProductsTo
  ///
  /// In en, this message translates to:
  /// **'Reassign Products To'**
  String get reassignProductsTo;

  /// Batch A translation key for reassignAndDelete
  ///
  /// In en, this message translates to:
  /// **'REASSIGN & DELETE'**
  String get reassignAndDelete;

  /// Batch A translation key for restockInward
  ///
  /// In en, this message translates to:
  /// **'+ Restock / Inward'**
  String get restockInward;

  /// Batch A translation key for writeOffOutward
  ///
  /// In en, this message translates to:
  /// **'- Write-off / Outward'**
  String get writeOffOutward;

  /// Batch A translation key for productSkuRequired
  ///
  /// In en, this message translates to:
  /// **'Product / Item SKU *'**
  String get productSkuRequired;

  /// Batch A translation key for warehouseRequired
  ///
  /// In en, this message translates to:
  /// **'Warehouse *'**
  String get warehouseRequired;

  /// Batch A translation key for quantityRequired
  ///
  /// In en, this message translates to:
  /// **'Quantity *'**
  String get quantityRequired;

  /// Batch A translation key for stockRemarksHint
  ///
  /// In en, this message translates to:
  /// **'Remarks / Reason (e.g. Audit restock, damaged silk)'**
  String get stockRemarksHint;

  /// Batch A translation key for submitStockEntry
  ///
  /// In en, this message translates to:
  /// **'SUBMIT STOCK ENTRY'**
  String get submitStockEntry;

  /// Batch A translation key for sizesCommaSeparated
  ///
  /// In en, this message translates to:
  /// **'Sizes (comma-separated, e.g. 36, 37, 38, 39, 40)'**
  String get sizesCommaSeparated;

  /// Batch A translation key for newProfileNameHint
  ///
  /// In en, this message translates to:
  /// **'New Profile Name (e.g. Footwear, Belts)'**
  String get newProfileNameHint;

  /// Batch A translation key for sizesInThisProfile
  ///
  /// In en, this message translates to:
  /// **'Sizes in this profile:'**
  String get sizesInThisProfile;

  /// Batch A translation key for selectSizeProfile
  ///
  /// In en, this message translates to:
  /// **'Select Size Profile'**
  String get selectSizeProfile;

  /// Batch A translation key for existingProfile
  ///
  /// In en, this message translates to:
  /// **'Existing Profile'**
  String get existingProfile;

  /// Batch A translation key for createNewPlus
  ///
  /// In en, this message translates to:
  /// **'+ Create New'**
  String get createNewPlus;

  /// Batch A translation key for saveAndAssign
  ///
  /// In en, this message translates to:
  /// **'SAVE & ASSIGN'**
  String get saveAndAssign;

  /// Batch A translation key for sizeProfileDesc
  ///
  /// In en, this message translates to:
  /// **'Select which size profile should apply when adding products or creating variants in this category.'**
  String get sizeProfileDesc;

  /// Batch A translation key for outputMode
  ///
  /// In en, this message translates to:
  /// **'Output Mode:'**
  String get outputMode;

  /// Batch A translation key for selectItemToViewSpecs
  ///
  /// In en, this message translates to:
  /// **'Select an item to view specifications.'**
  String get selectItemToViewSpecs;

  /// Batch A translation key for selectProductLabelPreview
  ///
  /// In en, this message translates to:
  /// **'Select a product to view the label preview.'**
  String get selectProductLabelPreview;

  /// Batch A translation key for noStockBalancesFound
  ///
  /// In en, this message translates to:
  /// **'No stock balances found.'**
  String get noStockBalancesFound;

  /// Batch A translation key for noLedgerEntries
  ///
  /// In en, this message translates to:
  /// **'No ledger entries recorded.'**
  String get noLedgerEntries;

  /// Batch A translation key for noWarehouseStockLedger
  ///
  /// In en, this message translates to:
  /// **'No warehouse stock ledger found.'**
  String get noWarehouseStockLedger;

  /// Batch A translation key for stockDistributionByWarehouse
  ///
  /// In en, this message translates to:
  /// **'Stock Distribution by Warehouse'**
  String get stockDistributionByWarehouse;

  /// Batch A translation key for purchasedStockAwaitingDetails
  ///
  /// In en, this message translates to:
  /// **'Purchased Stock Awaiting Details'**
  String get purchasedStockAwaitingDetails;

  /// Batch A translation key for allocateSpecsSubtitle
  ///
  /// In en, this message translates to:
  /// **'Allocate specifications (sizes, colours) to generate sellable POS inventory'**
  String get allocateSpecsSubtitle;

  /// Batch A translation key for allStockAllocated
  ///
  /// In en, this message translates to:
  /// **'All purchased stock is fully allocated and specified!'**
  String get allStockAllocated;

  /// Batch A translation key for completeDetailsAllocate
  ///
  /// In en, this message translates to:
  /// **'Complete Details & Allocate Variants'**
  String get completeDetailsAllocate;

  /// Batch A translation key for allocateVariants
  ///
  /// In en, this message translates to:
  /// **'Allocate Variants'**
  String get allocateVariants;

  /// Batch A translation key for confirmAllocation
  ///
  /// In en, this message translates to:
  /// **'CONFIRM ALLOCATION'**
  String get confirmAllocation;

  /// Batch A translation key for addVariant
  ///
  /// In en, this message translates to:
  /// **'Add Variant'**
  String get addVariant;

  /// Batch A translation key for variantBreakdown
  ///
  /// In en, this message translates to:
  /// **'Variant Breakdown (Size, Colour, Quantity, Price)'**
  String get variantBreakdown;

  /// Batch A translation key for previewCombinations
  ///
  /// In en, this message translates to:
  /// **'PREVIEW COMBINATIONS'**
  String get previewCombinations;

  /// Batch A translation key for backToConfig
  ///
  /// In en, this message translates to:
  /// **'BACK TO CONFIG'**
  String get backToConfig;

  /// Batch A translation key for selectAttributesVariantFamily
  ///
  /// In en, this message translates to:
  /// **'Select Attributes to Generate Variant Family:'**
  String get selectAttributesVariantFamily;

  /// Batch A translation key for chooseAttributesSubtitle
  ///
  /// In en, this message translates to:
  /// **'Choose size, color and quality values. Unchecked attributes will not be added to variants.'**
  String get chooseAttributesSubtitle;

  /// Batch A translation key for createProductTemplateTitle
  ///
  /// In en, this message translates to:
  /// **'Create Product Template & Variant Family'**
  String get createProductTemplateTitle;

  /// Batch A translation key for templateNameHint
  ///
  /// In en, this message translates to:
  /// **'Template Name * (e.g. Casual Pant, Embroidered Kurti)'**
  String get templateNameHint;

  /// Batch A translation key for skuPrefixAuto
  ///
  /// In en, this message translates to:
  /// **'SKU Prefix (Auto-generated)'**
  String get skuPrefixAuto;

  /// Batch A translation key for brandManufacturer
  ///
  /// In en, this message translates to:
  /// **'Brand / Manufacturer'**
  String get brandManufacturer;

  /// Batch A translation key for defaultBuyingPrice
  ///
  /// In en, this message translates to:
  /// **'Default Buying / Cost Price (৳)'**
  String get defaultBuyingPrice;

  /// Batch A translation key for defaultSellingPrice
  ///
  /// In en, this message translates to:
  /// **'Default Selling Price (৳)'**
  String get defaultSellingPrice;

  /// Batch A translation key for buyingPriceCost
  ///
  /// In en, this message translates to:
  /// **'Buying Price (৳) (Cost)'**
  String get buyingPriceCost;

  /// Batch A translation key for sellingPriceRetail
  ///
  /// In en, this message translates to:
  /// **'Selling Price (৳) * (Retail MRP)'**
  String get sellingPriceRetail;

  /// Batch A translation key for sellingPriceRequired
  ///
  /// In en, this message translates to:
  /// **'Selling Price (৳) *'**
  String get sellingPriceRequired;

  /// Batch A translation key for valuationRate
  ///
  /// In en, this message translates to:
  /// **'Valuation Rate (৳)'**
  String get valuationRate;

  /// Batch A translation key for stockAwaitingDetails
  ///
  /// In en, this message translates to:
  /// **'Stock Awaiting Specification Details'**
  String get stockAwaitingDetails;

  /// Batch A translation key for safeDelete
  ///
  /// In en, this message translates to:
  /// **'SAFE DELETE'**
  String get safeDelete;

  /// Batch A translation key for masterPurge
  ///
  /// In en, this message translates to:
  /// **'MASTER PURGE'**
  String get masterPurge;

  /// Batch A translation key for addFirstProduct
  ///
  /// In en, this message translates to:
  /// **'Add First Product'**
  String get addFirstProduct;

  /// Batch A translation key for searchSkuNameBarcode
  ///
  /// In en, this message translates to:
  /// **'Search SKU, name, barcode...'**
  String get searchSkuNameBarcode;

  /// Batch A translation key for searchItemOrCode
  ///
  /// In en, this message translates to:
  /// **'Search item or code...'**
  String get searchItemOrCode;

  /// Batch A translation key for masterLocked
  ///
  /// In en, this message translates to:
  /// **'Master: Locked'**
  String get masterLocked;

  /// Batch A translation key for recordPurchase
  ///
  /// In en, this message translates to:
  /// **'Record Purchase'**
  String get recordPurchase;

  /// Batch A translation key for recordPurchaseInvoice
  ///
  /// In en, this message translates to:
  /// **'Record Purchase Invoice'**
  String get recordPurchaseInvoice;

  /// Batch A translation key for recordPurchasesSubtitle
  ///
  /// In en, this message translates to:
  /// **'Record wholesale clothing purchases & market expenses'**
  String get recordPurchasesSubtitle;

  /// Batch A translation key for shopVendorSource
  ///
  /// In en, this message translates to:
  /// **'Shop / Vendor / Market Source *'**
  String get shopVendorSource;

  /// Batch A translation key for memoBillNo
  ///
  /// In en, this message translates to:
  /// **'Memo / Bill No'**
  String get memoBillNo;

  /// Batch A translation key for purchaseDate
  ///
  /// In en, this message translates to:
  /// **'Purchase Date'**
  String get purchaseDate;

  /// Batch A translation key for purchasedProductLines
  ///
  /// In en, this message translates to:
  /// **'Purchased Product Lines'**
  String get purchasedProductLines;

  /// Batch A translation key for addItem
  ///
  /// In en, this message translates to:
  /// **'Add Item'**
  String get addItem;

  /// Batch A translation key for productNameDescRequired
  ///
  /// In en, this message translates to:
  /// **'Product Name / Description *'**
  String get productNameDescRequired;

  /// Batch A translation key for rateBdt
  ///
  /// In en, this message translates to:
  /// **'Rate (৳)'**
  String get rateBdt;

  /// Batch A translation key for additionalMarketExpenses
  ///
  /// In en, this message translates to:
  /// **'Additional Market Expenses (Rickshaw / Van / Coolie)'**
  String get additionalMarketExpenses;

  /// Batch A translation key for addExpense
  ///
  /// In en, this message translates to:
  /// **'Add Expense'**
  String get addExpense;

  /// Batch A translation key for noAdditionalExpenses
  ///
  /// In en, this message translates to:
  /// **'No additional transport or packaging expenses added.'**
  String get noAdditionalExpenses;

  /// Batch A translation key for expenseDescHint
  ///
  /// In en, this message translates to:
  /// **'Expense Description (e.g. Rickshaw fare)'**
  String get expenseDescHint;

  /// Batch A translation key for amountBdt
  ///
  /// In en, this message translates to:
  /// **'Amount (৳)'**
  String get amountBdt;

  /// Batch A translation key for paidInFullCash
  ///
  /// In en, this message translates to:
  /// **'Paid in Full (Cash)'**
  String get paidInFullCash;

  /// Batch A translation key for partialPayment
  ///
  /// In en, this message translates to:
  /// **'Partial Payment'**
  String get partialPayment;

  /// Batch A translation key for unpaidPayableLater
  ///
  /// In en, this message translates to:
  /// **'Unpaid (Payable Later)'**
  String get unpaidPayableLater;

  /// Batch A translation key for amountPaidBdt
  ///
  /// In en, this message translates to:
  /// **'Amount Paid (৳)'**
  String get amountPaidBdt;

  /// Batch A translation key for memoNotesRemarks
  ///
  /// In en, this message translates to:
  /// **'Memo Notes / Remarks (Optional)'**
  String get memoNotesRemarks;

  /// Batch A translation key for submitInvoice
  ///
  /// In en, this message translates to:
  /// **'SUBMIT INVOICE'**
  String get submitInvoice;

  /// Batch A translation key for purchaseReturn
  ///
  /// In en, this message translates to:
  /// **'Purchase Return'**
  String get purchaseReturn;

  /// Batch A translation key for supplierExchange
  ///
  /// In en, this message translates to:
  /// **'Supplier Exchange'**
  String get supplierExchange;

  /// Batch A translation key for executeExchange
  ///
  /// In en, this message translates to:
  /// **'EXECUTE EXCHANGE'**
  String get executeExchange;

  /// Batch A translation key for addSupplier
  ///
  /// In en, this message translates to:
  /// **'Add Supplier'**
  String get addSupplier;

  /// Batch A translation key for editNotebook
  ///
  /// In en, this message translates to:
  /// **'Edit Notebook'**
  String get editNotebook;

  /// Batch A translation key for deleteArchiveSupplier
  ///
  /// In en, this message translates to:
  /// **'Delete / Archive Supplier'**
  String get deleteArchiveSupplier;

  /// Batch A translation key for deleteArchive
  ///
  /// In en, this message translates to:
  /// **'DELETE / ARCHIVE'**
  String get deleteArchive;

  /// Batch A translation key for procuredLineItems
  ///
  /// In en, this message translates to:
  /// **'Procured Line Items'**
  String get procuredLineItems;

  /// Batch A translation key for returnItems
  ///
  /// In en, this message translates to:
  /// **'Return Items'**
  String get returnItems;

  /// Batch A translation key for exchangeItems
  ///
  /// In en, this message translates to:
  /// **'Exchange Items'**
  String get exchangeItems;

  /// Batch A translation key for recentPurchaseInvoices
  ///
  /// In en, this message translates to:
  /// **'Recent Purchase Invoices'**
  String get recentPurchaseInvoices;

  /// Batch A translation key for noRecentInvoices
  ///
  /// In en, this message translates to:
  /// **'No recent invoices found.'**
  String get noRecentInvoices;

  /// Batch A translation key for businessIdentity
  ///
  /// In en, this message translates to:
  /// **'BUSINESS IDENTITY'**
  String get businessIdentity;

  /// Batch A translation key for shopDisplayName
  ///
  /// In en, this message translates to:
  /// **'Shop / Business Display Name'**
  String get shopDisplayName;

  /// Batch A translation key for supplierGroupHint
  ///
  /// In en, this message translates to:
  /// **'Supplier Group (e.g. Local, Distributor)'**
  String get supplierGroupHint;

  /// Batch A translation key for supplierTypeHint
  ///
  /// In en, this message translates to:
  /// **'Supplier Type (Company / Individual)'**
  String get supplierTypeHint;

  /// Batch A translation key for contactInformation
  ///
  /// In en, this message translates to:
  /// **'CONTACT INFORMATION'**
  String get contactInformation;

  /// Batch A translation key for contactPersonName
  ///
  /// In en, this message translates to:
  /// **'Contact Person / Manager Name'**
  String get contactPersonName;

  /// Batch A translation key for primaryMobileNumber
  ///
  /// In en, this message translates to:
  /// **'Primary Mobile Number'**
  String get primaryMobileNumber;

  /// Batch A translation key for whatsAppNumber
  ///
  /// In en, this message translates to:
  /// **'WhatsApp Number'**
  String get whatsAppNumber;

  /// Batch A translation key for alternativePhone
  ///
  /// In en, this message translates to:
  /// **'Alternative Phone / Landline'**
  String get alternativePhone;

  /// Batch A translation key for emailAddress
  ///
  /// In en, this message translates to:
  /// **'Email Address'**
  String get emailAddress;

  /// Batch A translation key for locationAndAddress
  ///
  /// In en, this message translates to:
  /// **'LOCATION & ADDRESS'**
  String get locationAndAddress;

  /// Batch A translation key for fullAddress
  ///
  /// In en, this message translates to:
  /// **'Full Shop / Warehouse Address'**
  String get fullAddress;

  /// Batch A translation key for marketArea
  ///
  /// In en, this message translates to:
  /// **'Market / Area (e.g. Islampur)'**
  String get marketArea;

  /// Batch A translation key for cityThana
  ///
  /// In en, this message translates to:
  /// **'City / Thana (e.g. Kotwali)'**
  String get cityThana;

  /// Batch A translation key for district
  ///
  /// In en, this message translates to:
  /// **'District (e.g. Dhaka)'**
  String get district;

  /// Batch A translation key for postalCode
  ///
  /// In en, this message translates to:
  /// **'Postal Code'**
  String get postalCode;

  /// Batch A translation key for commercialTermsTitle
  ///
  /// In en, this message translates to:
  /// **'COMMERCIAL TERMS & NOTEBOOK REMARKS'**
  String get commercialTermsTitle;

  /// Batch A translation key for paymentCreditTerms
  ///
  /// In en, this message translates to:
  /// **'Payment / Credit Terms (e.g. Cash, Net 15, Halkhata)'**
  String get paymentCreditTerms;

  /// Batch A translation key for notebookDiaryNotes
  ///
  /// In en, this message translates to:
  /// **'Notebook Diary Notes & Remarks'**
  String get notebookDiaryNotes;

  /// Batch A translation key for notebookSearchHint
  ///
  /// In en, this message translates to:
  /// **'Search notebook (name, phone, WhatsApp, contact, notes)...'**
  String get notebookSearchHint;

  /// Batch A translation key for selectSupplierPrompt
  ///
  /// In en, this message translates to:
  /// **'Select a supplier to view details and history.'**
  String get selectSupplierPrompt;

  /// Batch A translation key for selectInvoicePrompt
  ///
  /// In en, this message translates to:
  /// **'Select an invoice to inspect line items.'**
  String get selectInvoicePrompt;

  /// Batch A translation key for settled
  ///
  /// In en, this message translates to:
  /// **'Settled'**
  String get settled;

  /// Batch A translation key for archived
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get archived;

  /// Batch A translation key for pendingDetails
  ///
  /// In en, this message translates to:
  /// **'Pending Details'**
  String get pendingDetails;

  /// Batch A translation key for deleteSupplier
  ///
  /// In en, this message translates to:
  /// **'Delete Supplier'**
  String get deleteSupplier;

  /// Batch A translation key for targetCategory
  ///
  /// In en, this message translates to:
  /// **'Target Category'**
  String get targetCategory;

  /// Batch A translation key for selectDestinationCategory
  ///
  /// In en, this message translates to:
  /// **'Select destination item group / category:'**
  String get selectDestinationCategory;

  /// Batch A translation key for confirmDelete
  ///
  /// In en, this message translates to:
  /// **'CONFIRM DELETE'**
  String get confirmDelete;

  /// Batch A translation key for itemNameRequired
  ///
  /// In en, this message translates to:
  /// **'Item Name *'**
  String get itemNameRequired;

  /// Batch A translation key for barcodeSku
  ///
  /// In en, this message translates to:
  /// **'Barcode SKU'**
  String get barcodeSku;

  /// Batch A translation key for descriptionOptional
  ///
  /// In en, this message translates to:
  /// **'Description (Optional)'**
  String get descriptionOptional;

  /// Batch A translation key for chooseNewParentNode
  ///
  /// In en, this message translates to:
  /// **'Choose new parent node in hierarchy:'**
  String get chooseNewParentNode;

  /// Batch A translation key for reassignCategoryPrompt
  ///
  /// In en, this message translates to:
  /// **'Select a destination category to safely reassign all existing products and child categories before deletion:'**
  String get reassignCategoryPrompt;

  /// Batch A translation key for noOtherCategoryAvailable
  ///
  /// In en, this message translates to:
  /// **'No other category available for reassignment.'**
  String get noOtherCategoryAvailable;

  /// Batch A translation key for noSizeProfileAssigned
  ///
  /// In en, this message translates to:
  /// **'No size profile assigned for category.'**
  String get noSizeProfileAssigned;

  /// Batch A translation key for configureNow
  ///
  /// In en, this message translates to:
  /// **'Configure now'**
  String get configureNow;

  /// Batch A translation key for addSize
  ///
  /// In en, this message translates to:
  /// **'Add Size'**
  String get addSize;

  /// Batch A translation key for productNameGarmentFamilyRequired
  ///
  /// In en, this message translates to:
  /// **'Product Name / Garment Family *'**
  String get productNameGarmentFamilyRequired;

  /// Batch B translation key for noSalesInvoicesFound
  ///
  /// In en, this message translates to:
  /// **'No Sales Invoices found.'**
  String get noSalesInvoicesFound;

  /// Batch B translation key for deleteHistoricalSale
  ///
  /// In en, this message translates to:
  /// **'Delete Historical Sale'**
  String get deleteHistoricalSale;

  /// Batch B translation key for deleteRecord
  ///
  /// In en, this message translates to:
  /// **'DELETE RECORD'**
  String get deleteRecord;

  /// Batch B translation key for noCalendarData
  ///
  /// In en, this message translates to:
  /// **'No calendar data available.'**
  String get noCalendarData;

  /// Batch B translation key for previousMonth
  ///
  /// In en, this message translates to:
  /// **'Previous Month'**
  String get previousMonth;

  /// Batch B translation key for nextMonth
  ///
  /// In en, this message translates to:
  /// **'Next Month'**
  String get nextMonth;

  /// Batch B translation key for today
  ///
  /// In en, this message translates to:
  /// **'Today'**
  String get today;

  /// Batch B translation key for selectDateCalendarPrompt
  ///
  /// In en, this message translates to:
  /// **'Select a date on the calendar to inspect sales'**
  String get selectDateCalendarPrompt;

  /// Batch B translation key for totalDaySales
  ///
  /// In en, this message translates to:
  /// **'Total Day Sales'**
  String get totalDaySales;

  /// Batch B translation key for livePosInvoices
  ///
  /// In en, this message translates to:
  /// **'Live POS Invoices'**
  String get livePosInvoices;

  /// Batch B translation key for filterInvoicesDate
  ///
  /// In en, this message translates to:
  /// **'Filter Invoices Table for this Date'**
  String get filterInvoicesDate;

  /// Batch B translation key for noLivePosInvoicesDate
  ///
  /// In en, this message translates to:
  /// **'No live POS invoices on this date.'**
  String get noLivePosInvoicesDate;

  /// Batch B translation key for halkhataEntry
  ///
  /// In en, this message translates to:
  /// **'Halkhata Entry'**
  String get halkhataEntry;

  /// Batch B translation key for cashSalesColon
  ///
  /// In en, this message translates to:
  /// **'Cash Sales:'**
  String get cashSalesColon;

  /// Batch B translation key for creditDueColon
  ///
  /// In en, this message translates to:
  /// **'Credit / Due (বাকি):'**
  String get creditDueColon;

  /// Batch B translation key for notesColon
  ///
  /// In en, this message translates to:
  /// **'Notes:'**
  String get notesColon;

  /// Batch B translation key for deleteHistoricalRecord
  ///
  /// In en, this message translates to:
  /// **'Delete Historical Record'**
  String get deleteHistoricalRecord;

  /// Batch B translation key for noHistoricalRecordDate
  ///
  /// In en, this message translates to:
  /// **'No historical Halkhata record for this date.'**
  String get noHistoricalRecordDate;

  /// Batch B translation key for importOrAddHistorical
  ///
  /// In en, this message translates to:
  /// **'Import or Add Historical Sale'**
  String get importOrAddHistorical;

  /// Batch B translation key for noImportedHalkhata
  ///
  /// In en, this message translates to:
  /// **'No imported historical Halkhata records found.'**
  String get noImportedHalkhata;

  /// Batch B translation key for importSalesNow
  ///
  /// In en, this message translates to:
  /// **'Import Sales Now'**
  String get importSalesNow;

  /// Batch B translation key for importHistoricalSpreadsheet
  ///
  /// In en, this message translates to:
  /// **'Import Historical Sales (Halkhata Spreadsheet)'**
  String get importHistoricalSpreadsheet;

  /// Batch B translation key for importCsvHelp
  ///
  /// In en, this message translates to:
  /// **'Supports CSV text with English or Bengali headers (তারিখ, মোট, নগদ, বাকি)'**
  String get importCsvHelp;

  /// Batch B translation key for backToEditInput
  ///
  /// In en, this message translates to:
  /// **'Back to Edit Input'**
  String get backToEditInput;

  /// Batch B translation key for insertSampleTemplate
  ///
  /// In en, this message translates to:
  /// **'Insert Sample Template'**
  String get insertSampleTemplate;

  /// Batch B translation key for pasteCsvText
  ///
  /// In en, this message translates to:
  /// **'Paste CSV Text'**
  String get pasteCsvText;

  /// Batch B translation key for googleSheetsLink
  ///
  /// In en, this message translates to:
  /// **'Google Sheets Link'**
  String get googleSheetsLink;

  /// Batch B translation key for pasteCsvPrompt
  ///
  /// In en, this message translates to:
  /// **'Paste Halkhata CSV text below (Standard columns: Date, Total Sales, Cash Sales, Credit Sales, Notes):'**
  String get pasteCsvPrompt;

  /// Batch B translation key for validateAndPreview
  ///
  /// In en, this message translates to:
  /// **'Validate & Preview'**
  String get validateAndPreview;

  /// Batch B translation key for validRows
  ///
  /// In en, this message translates to:
  /// **'Valid Rows'**
  String get validRows;

  /// Batch B translation key for skipDuplicatesRecommended
  ///
  /// In en, this message translates to:
  /// **'Skip duplicates (Recommended)'**
  String get skipDuplicatesRecommended;

  /// Batch B translation key for grossRevenue
  ///
  /// In en, this message translates to:
  /// **'GROSS REVENUE'**
  String get grossRevenue;

  /// Batch B translation key for creditHalkhata
  ///
  /// In en, this message translates to:
  /// **'Credit / Halkhata'**
  String get creditHalkhata;

  /// Batch B translation key for totalSalesColon
  ///
  /// In en, this message translates to:
  /// **'Total Sales: '**
  String get totalSalesColon;

  /// Batch B translation key for livePosColon
  ///
  /// In en, this message translates to:
  /// **'Live POS: '**
  String get livePosColon;

  /// Batch B translation key for historicalHalkhataColon
  ///
  /// In en, this message translates to:
  /// **'Historical Halkhata: '**
  String get historicalHalkhataColon;

  /// Batch B translation key for allTypes
  ///
  /// In en, this message translates to:
  /// **'All Types'**
  String get allTypes;

  /// Batch B translation key for vipBadge
  ///
  /// In en, this message translates to:
  /// **'★ VIP'**
  String get vipBadge;

  /// Batch B translation key for regular
  ///
  /// In en, this message translates to:
  /// **'Regular'**
  String get regular;

  /// Batch B translation key for newBadge
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get newBadge;

  /// Batch B translation key for sortRecent
  ///
  /// In en, this message translates to:
  /// **'Sort: Recent'**
  String get sortRecent;

  /// Batch B translation key for sortMostSpent
  ///
  /// In en, this message translates to:
  /// **'Sort: Most Spent'**
  String get sortMostSpent;

  /// Batch B translation key for sortOutstandingDues
  ///
  /// In en, this message translates to:
  /// **'Sort: Outstanding Dues'**
  String get sortOutstandingDues;

  /// Batch B translation key for sortLoyaltyPoints
  ///
  /// In en, this message translates to:
  /// **'Sort: Loyalty Points'**
  String get sortLoyaltyPoints;

  /// Batch B translation key for searchCustomerHint
  ///
  /// In en, this message translates to:
  /// **'Search by Customer Name, Mobile Number, or Email...'**
  String get searchCustomerHint;

  /// Batch B translation key for noCustomersFound
  ///
  /// In en, this message translates to:
  /// **'No customers found.'**
  String get noCustomersFound;

  /// Batch B translation key for selectCustomerPrompt
  ///
  /// In en, this message translates to:
  /// **'Select a customer to view details'**
  String get selectCustomerPrompt;

  /// Batch B translation key for adjustLoyaltyPointsTooltip
  ///
  /// In en, this message translates to:
  /// **'Adjust Loyalty Points'**
  String get adjustLoyaltyPointsTooltip;

  /// Batch B translation key for editProfileTooltip
  ///
  /// In en, this message translates to:
  /// **'Edit Profile'**
  String get editProfileTooltip;

  /// Batch B translation key for deleteCustomerTooltip
  ///
  /// In en, this message translates to:
  /// **'Delete Customer'**
  String get deleteCustomerTooltip;

  /// Batch B translation key for tabOverview
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get tabOverview;

  /// Batch B translation key for tabReturns
  ///
  /// In en, this message translates to:
  /// **'Returns'**
  String get tabReturns;

  /// Batch B translation key for tabLoyalty
  ///
  /// In en, this message translates to:
  /// **'Loyalty'**
  String get tabLoyalty;

  /// Batch B translation key for tabHalkhataDues
  ///
  /// In en, this message translates to:
  /// **'Halkhata / Dues'**
  String get tabHalkhataDues;

  /// Batch B translation key for tabPreferences
  ///
  /// In en, this message translates to:
  /// **'Preferences'**
  String get tabPreferences;

  /// Batch B translation key for customerNotes
  ///
  /// In en, this message translates to:
  /// **'Customer Notes'**
  String get customerNotes;

  /// Batch B translation key for noPurchaseInvoicesCustomer
  ///
  /// In en, this message translates to:
  /// **'No purchase invoices recorded.'**
  String get noPurchaseInvoicesCustomer;

  /// Batch B translation key for fullyPaid
  ///
  /// In en, this message translates to:
  /// **'Fully Paid'**
  String get fullyPaid;

  /// Batch B translation key for noReturnsRecorded
  ///
  /// In en, this message translates to:
  /// **'No returns or exchanges recorded.'**
  String get noReturnsRecorded;

  /// Batch B translation key for adjustPoints
  ///
  /// In en, this message translates to:
  /// **'Adjust Points'**
  String get adjustPoints;

  /// Batch B translation key for noLoyaltyTransactions
  ///
  /// In en, this message translates to:
  /// **'No loyalty transactions.'**
  String get noLoyaltyTransactions;

  /// Batch B translation key for halkhataArNotice
  ///
  /// In en, this message translates to:
  /// **'Balances are live reflections of ERPNext Accounts Receivable. Collections are recorded via the Money module.'**
  String get halkhataArNotice;

  /// Batch B translation key for noOutstandingDuesCustomer
  ///
  /// In en, this message translates to:
  /// **'No outstanding dues. Customer account is fully cleared.'**
  String get noOutstandingDuesCustomer;

  /// Batch B translation key for apparelPreferencesLabel
  ///
  /// In en, this message translates to:
  /// **'Apparel Preferences (comma-separated)'**
  String get apparelPreferencesLabel;

  /// Batch B translation key for customerRegNotice
  ///
  /// In en, this message translates to:
  /// **'Note: A customer becomes a member with Name + (Phone or Email). Auto-enrolled in Tillpost Rewards.'**
  String get customerRegNotice;

  /// Batch B translation key for saveCustomer
  ///
  /// In en, this message translates to:
  /// **'SAVE CUSTOMER'**
  String get saveCustomer;

  /// Batch B translation key for customerNameRequired
  ///
  /// In en, this message translates to:
  /// **'Customer Name *'**
  String get customerNameRequired;

  /// Batch B translation key for mobilePhone
  ///
  /// In en, this message translates to:
  /// **'Mobile Phone'**
  String get mobilePhone;

  /// Batch B translation key for addressOptional
  ///
  /// In en, this message translates to:
  /// **'Address (Optional)'**
  String get addressOptional;

  /// Batch B translation key for addressLabel
  ///
  /// In en, this message translates to:
  /// **'Address'**
  String get addressLabel;

  /// Batch B translation key for dobOptional
  ///
  /// In en, this message translates to:
  /// **'Date of Birth (Optional)'**
  String get dobOptional;

  /// Batch B translation key for dobLabel
  ///
  /// In en, this message translates to:
  /// **'Date of Birth (YYYY-MM-DD)'**
  String get dobLabel;

  /// Batch B translation key for notesPreferencesOptional
  ///
  /// In en, this message translates to:
  /// **'Notes / Preferences (Optional)'**
  String get notesPreferencesOptional;

  /// Batch B translation key for customerDetailsNotes
  ///
  /// In en, this message translates to:
  /// **'Customer Details / Notes'**
  String get customerDetailsNotes;

  /// Batch B translation key for deleteCustomer
  ///
  /// In en, this message translates to:
  /// **'Delete Customer'**
  String get deleteCustomer;

  /// Button label to save customer apparel preferences
  ///
  /// In en, this message translates to:
  /// **'SAVE PREFERENCES'**
  String get saveApparelPreferences;

  /// Customer screen purchases tab
  ///
  /// In en, this message translates to:
  /// **'Purchases'**
  String get customerTabPurchases;

  /// Batch C translation key for totalLiquidAssetsUpper
  ///
  /// In en, this message translates to:
  /// **'TOTAL LIQUID ASSETS'**
  String get totalLiquidAssetsUpper;

  /// Batch C translation key for reviewVouchers
  ///
  /// In en, this message translates to:
  /// **'Review Vouchers'**
  String get reviewVouchers;

  /// Batch C translation key for chartOfAccounts
  ///
  /// In en, this message translates to:
  /// **'Canonical Accounts (Chart of Accounts)'**
  String get chartOfAccounts;

  /// Batch C translation key for moneyFlowBreakdown
  ///
  /// In en, this message translates to:
  /// **'Money Flow & Operational Breakdown'**
  String get moneyFlowBreakdown;

  /// Batch C translation key for liquidAccountsBreakdown
  ///
  /// In en, this message translates to:
  /// **'Liquid Accounts Breakdown'**
  String get liquidAccountsBreakdown;

  /// Batch C translation key for cashAccountsUpper
  ///
  /// In en, this message translates to:
  /// **'CASH ACCOUNTS'**
  String get cashAccountsUpper;

  /// Batch C translation key for bankAccountsUpper
  ///
  /// In en, this message translates to:
  /// **'BANK ACCOUNTS'**
  String get bankAccountsUpper;

  /// Batch C translation key for digitalWalletsUpper
  ///
  /// In en, this message translates to:
  /// **'DIGITAL WALLETS'**
  String get digitalWalletsUpper;

  /// Batch C translation key for recentGlEntries
  ///
  /// In en, this message translates to:
  /// **'Recent General Ledger Entries'**
  String get recentGlEntries;

  /// Batch C translation key for noGlEntriesFound
  ///
  /// In en, this message translates to:
  /// **'No GL entries found.'**
  String get noGlEntriesFound;

  /// Batch C translation key for unifiedCashbookTitle
  ///
  /// In en, this message translates to:
  /// **'Unified Cashbook & Transaction Register'**
  String get unifiedCashbookTitle;

  /// Batch C translation key for cashbookSubtitle
  ///
  /// In en, this message translates to:
  /// **'Auditable general ledger cash & bank transactions with running balance'**
  String get cashbookSubtitle;

  /// Batch C translation key for exportCsv
  ///
  /// In en, this message translates to:
  /// **'Export CSV'**
  String get exportCsv;

  /// Batch C translation key for searchCashbookHint
  ///
  /// In en, this message translates to:
  /// **'Search remarks, voucher no, party...'**
  String get searchCashbookHint;

  /// Batch C translation key for allAccounts
  ///
  /// In en, this message translates to:
  /// **'All Accounts'**
  String get allAccounts;

  /// Batch C translation key for moneyIn
  ///
  /// In en, this message translates to:
  /// **'Money In (Inflow)'**
  String get moneyIn;

  /// Batch C translation key for moneyOut
  ///
  /// In en, this message translates to:
  /// **'Money Out (Outflow)'**
  String get moneyOut;

  /// Batch C translation key for noCashbookEntries
  ///
  /// In en, this message translates to:
  /// **'No cashbook entries match current filters.'**
  String get noCashbookEntries;

  /// Batch C translation key for tableAccount
  ///
  /// In en, this message translates to:
  /// **'ACCOUNT'**
  String get tableAccount;

  /// Batch C translation key for tableVoucher
  ///
  /// In en, this message translates to:
  /// **'VOUCHER'**
  String get tableVoucher;

  /// Batch C translation key for tableRemarks
  ///
  /// In en, this message translates to:
  /// **'REMARKS / NARRATION'**
  String get tableRemarks;

  /// Batch C translation key for tableIn
  ///
  /// In en, this message translates to:
  /// **'IN (+)'**
  String get tableIn;

  /// Batch C translation key for tableOut
  ///
  /// In en, this message translates to:
  /// **'OUT (-)'**
  String get tableOut;

  /// Batch C translation key for tableRunningBal
  ///
  /// In en, this message translates to:
  /// **'RUNNING BAL'**
  String get tableRunningBal;

  /// Batch C translation key for cashDeskReconTitle
  ///
  /// In en, this message translates to:
  /// **'Cash Desk End-of-Day Reconciliation'**
  String get cashDeskReconTitle;

  /// Batch C translation key for cashDeskReconSubtitle
  ///
  /// In en, this message translates to:
  /// **'Match physical cash in till with ERPNext POS cash transactions'**
  String get cashDeskReconSubtitle;

  /// Batch C translation key for denominations
  ///
  /// In en, this message translates to:
  /// **'Denominations'**
  String get denominations;

  /// Batch C translation key for recalculateTill
  ///
  /// In en, this message translates to:
  /// **'Re-Calculate Till'**
  String get recalculateTill;

  /// Batch C translation key for cashRegisterShiftsTitle
  ///
  /// In en, this message translates to:
  /// **'Cash Register Shifts & Drawer Audit Sessions'**
  String get cashRegisterShiftsTitle;

  /// Batch C translation key for openShift
  ///
  /// In en, this message translates to:
  /// **'Open Shift'**
  String get openShift;

  /// Batch C translation key for closeShift
  ///
  /// In en, this message translates to:
  /// **'Close Shift'**
  String get closeShift;

  /// Batch C translation key for noCashRegisterSessions
  ///
  /// In en, this message translates to:
  /// **'No cash register sessions recorded yet.'**
  String get noCashRegisterSessions;

  /// Batch C translation key for activeShiftBadge
  ///
  /// In en, this message translates to:
  /// **'ACTIVE SHIFT'**
  String get activeShiftBadge;

  /// Batch C translation key for operationalExpensesTitle
  ///
  /// In en, this message translates to:
  /// **'Operational Expenses'**
  String get operationalExpensesTitle;

  /// Batch C translation key for operationalExpensesSubtitle
  ///
  /// In en, this message translates to:
  /// **'Record store expenses directly into native ERPNext Journal Entries'**
  String get operationalExpensesSubtitle;

  /// Batch C translation key for expenseVouchersApprovals
  ///
  /// In en, this message translates to:
  /// **'Expense Vouchers & Approvals'**
  String get expenseVouchersApprovals;

  /// Batch C translation key for noPendingVouchers
  ///
  /// In en, this message translates to:
  /// **'No pending expense vouchers requiring approval.'**
  String get noPendingVouchers;

  /// Batch C translation key for expenseAccountsTitle
  ///
  /// In en, this message translates to:
  /// **'Expense Accounts (ERPNext Chart of Accounts)'**
  String get expenseAccountsTitle;

  /// Batch C translation key for noExpenseAccounts
  ///
  /// In en, this message translates to:
  /// **'No expense accounts discovered in ERPNext.'**
  String get noExpenseAccounts;

  /// Batch C translation key for recentLedgerExpenses
  ///
  /// In en, this message translates to:
  /// **'Recent Ledger Expense Transactions'**
  String get recentLedgerExpenses;

  /// Batch C translation key for noExpenseEntries
  ///
  /// In en, this message translates to:
  /// **'No expense entries found.'**
  String get noExpenseEntries;

  /// Batch C translation key for receiveAndPayTitle
  ///
  /// In en, this message translates to:
  /// **'Receive & Pay (Customer Collections & Supplier Settlements)'**
  String get receiveAndPayTitle;

  /// Batch C translation key for receiveAndPaySubtitle
  ///
  /// In en, this message translates to:
  /// **'Native ERPNext Payment Entry records linked directly to customer receivables and supplier payables'**
  String get receiveAndPaySubtitle;

  /// Batch C translation key for customerDueCollectionTitle
  ///
  /// In en, this message translates to:
  /// **'Customer Due Collection (Halkhata)'**
  String get customerDueCollectionTitle;

  /// Batch C translation key for customerDueCollectionSubtitle
  ///
  /// In en, this message translates to:
  /// **'Collect outstanding customer balances into Cash, Bank, bKash, or Nagad.'**
  String get customerDueCollectionSubtitle;

  /// Batch C translation key for recordCustomerPayment
  ///
  /// In en, this message translates to:
  /// **'Record Customer Payment'**
  String get recordCustomerPayment;

  /// Batch C translation key for supplierBillSettlementTitle
  ///
  /// In en, this message translates to:
  /// **'Supplier Bill Settlement (Payable)'**
  String get supplierBillSettlementTitle;

  /// Batch C translation key for supplierBillSettlementSubtitle
  ///
  /// In en, this message translates to:
  /// **'Pay supplier procurement invoices from Cash or Bank.'**
  String get supplierBillSettlementSubtitle;

  /// Batch C translation key for paySupplierBill
  ///
  /// In en, this message translates to:
  /// **'Pay Supplier Bill'**
  String get paySupplierBill;

  /// Batch C translation key for nonPosOtherIncome
  ///
  /// In en, this message translates to:
  /// **'Non-POS Other Income'**
  String get nonPosOtherIncome;

  /// Batch C translation key for recordOtherIncome
  ///
  /// In en, this message translates to:
  /// **'Record Other Income'**
  String get recordOtherIncome;

  /// Batch C translation key for otherIncomeSubtitle
  ///
  /// In en, this message translates to:
  /// **'Record scrap carton sales, commission income, or bank interest into native ERPNext Indirect Income.'**
  String get otherIncomeSubtitle;

  /// Batch C translation key for internalTransfersTitle
  ///
  /// In en, this message translates to:
  /// **'Internal Account Transfers & Card Batch Settlements'**
  String get internalTransfersTitle;

  /// Batch C translation key for internalTransfersSubtitle
  ///
  /// In en, this message translates to:
  /// **'Never counted as business revenue or expense • Pure asset ledger reallocations'**
  String get internalTransfersSubtitle;

  /// Batch C translation key for internalAccountTransfer
  ///
  /// In en, this message translates to:
  /// **'Internal Account Transfer'**
  String get internalAccountTransfer;

  /// Batch C translation key for internalTransferSubtitle
  ///
  /// In en, this message translates to:
  /// **'Transfer money between Shop Cash, Bank, Petty Cash, and MFS Wallets.'**
  String get internalTransferSubtitle;

  /// Batch C translation key for newAccountTransfer
  ///
  /// In en, this message translates to:
  /// **'New Account Transfer'**
  String get newAccountTransfer;

  /// Batch C translation key for cardSettlementBatchTitle
  ///
  /// In en, this message translates to:
  /// **'Card Settlement Batch Clearing'**
  String get cardSettlementBatchTitle;

  /// Batch C translation key for cardSettlementSubtitle
  ///
  /// In en, this message translates to:
  /// **'Settle POS card swipes from Card Settlement clearing account into Shop Bank with processing fees.'**
  String get cardSettlementSubtitle;

  /// Batch C translation key for settleCardBatch
  ///
  /// In en, this message translates to:
  /// **'Settle Card Batch to Bank'**
  String get settleCardBatch;

  /// Batch C translation key for bankWalletVerificationTitle
  ///
  /// In en, this message translates to:
  /// **'Bank & Wallet Statement Verification'**
  String get bankWalletVerificationTitle;

  /// Batch C translation key for bankWalletVerificationSubtitle
  ///
  /// In en, this message translates to:
  /// **'Compare physical bank or MFS statement balance against ERPNext General Ledger'**
  String get bankWalletVerificationSubtitle;

  /// Batch C translation key for reconcileStatement
  ///
  /// In en, this message translates to:
  /// **'Reconcile Statement'**
  String get reconcileStatement;

  /// Batch C translation key for activeAccountBookBalances
  ///
  /// In en, this message translates to:
  /// **'Active Account Book Balances for Verification'**
  String get activeAccountBookBalances;

  /// Batch C translation key for verifyStatement
  ///
  /// In en, this message translates to:
  /// **'Verify Statement'**
  String get verifyStatement;

  /// Batch C translation key for loansFinancingEquityTitle
  ///
  /// In en, this message translates to:
  /// **'Loans, Financing & Owner Equity'**
  String get loansFinancingEquityTitle;

  /// Batch C translation key for loansFinancingEquitySubtitle
  ///
  /// In en, this message translates to:
  /// **'Natively tracks Capital Stock, Owner Drawings, and Principal/Interest splits'**
  String get loansFinancingEquitySubtitle;

  /// Batch C translation key for ownerCapitalDrawings
  ///
  /// In en, this message translates to:
  /// **'Owner Capital / Drawings'**
  String get ownerCapitalDrawings;

  /// Batch C translation key for payLoanEmi
  ///
  /// In en, this message translates to:
  /// **'Pay Loan EMI'**
  String get payLoanEmi;

  /// Batch C translation key for activeLoansBorrowings
  ///
  /// In en, this message translates to:
  /// **'Active Loans & Borrowings'**
  String get activeLoansBorrowings;

  /// Batch C translation key for noActiveLoans
  ///
  /// In en, this message translates to:
  /// **'No active loans configured.'**
  String get noActiveLoans;

  /// Batch C translation key for recurringBudgetsTitle
  ///
  /// In en, this message translates to:
  /// **'Recurring Obligations & Monthly Budgets'**
  String get recurringBudgetsTitle;

  /// Batch C translation key for recurringBudgetsSubtitle
  ///
  /// In en, this message translates to:
  /// **'Proactively manage monthly shop rent, bills, staff salaries, and spending limits'**
  String get recurringBudgetsSubtitle;

  /// Batch C translation key for recurringObligations
  ///
  /// In en, this message translates to:
  /// **'Recurring Obligations'**
  String get recurringObligations;

  /// Batch C translation key for noRecurringObligations
  ///
  /// In en, this message translates to:
  /// **'No recurring obligations recorded.'**
  String get noRecurringObligations;

  /// Batch C translation key for monthlyCategoryBudgets
  ///
  /// In en, this message translates to:
  /// **'Monthly Category Budgets'**
  String get monthlyCategoryBudgets;

  /// Batch C translation key for setBudget
  ///
  /// In en, this message translates to:
  /// **'Set Budget'**
  String get setBudget;

  /// Batch C translation key for noBudgetCaps
  ///
  /// In en, this message translates to:
  /// **'No budget caps set for this period.'**
  String get noBudgetCaps;

  /// Batch C translation key for purchasingPayablesTitle
  ///
  /// In en, this message translates to:
  /// **'Purchasing Payables & Procurement Overview'**
  String get purchasingPayablesTitle;

  /// Batch C translation key for purchasingPayablesSubtitle
  ///
  /// In en, this message translates to:
  /// **'Track vendor liabilities and inventory procurement spend'**
  String get purchasingPayablesSubtitle;

  /// Batch C translation key for procurementIntegration
  ///
  /// In en, this message translates to:
  /// **'Procurement Integration'**
  String get procurementIntegration;

  /// Batch C translation key for procurementIntegrationDesc
  ///
  /// In en, this message translates to:
  /// **'Purchasing transactions recorded in the Purchasing module update inventory stock balances and credit accounts payable automatically via native ERPNext double-entry accounting.'**
  String get procurementIntegrationDesc;

  /// Batch C translation key for openPurchasingModule
  ///
  /// In en, this message translates to:
  /// **'Open Purchasing Module [Purchasing Tab in Sidebar]'**
  String get openPurchasingModule;

  /// Batch C translation key for financialControlsTitle
  ///
  /// In en, this message translates to:
  /// **'Financial Controls & Approval Policies'**
  String get financialControlsTitle;

  /// Batch C translation key for financialControlsSubtitle
  ///
  /// In en, this message translates to:
  /// **'Govern shop cash limits, petty cash thresholds, and approval chains'**
  String get financialControlsSubtitle;

  /// Batch C translation key for expenseApprovalLimits
  ///
  /// In en, this message translates to:
  /// **'Expense Approval Limits (BDT)'**
  String get expenseApprovalLimits;

  /// Batch C translation key for quickFinancialActions
  ///
  /// In en, this message translates to:
  /// **'Quick Financial Actions'**
  String get quickFinancialActions;

  /// Batch C translation key for recordStoreExpense
  ///
  /// In en, this message translates to:
  /// **'Record Store Expense'**
  String get recordStoreExpense;

  /// Batch C translation key for expenseCategoryAccount
  ///
  /// In en, this message translates to:
  /// **'Expense Category Account'**
  String get expenseCategoryAccount;

  /// Batch C translation key for paidVia
  ///
  /// In en, this message translates to:
  /// **'Paid Via'**
  String get paidVia;

  /// Batch C translation key for cashTill
  ///
  /// In en, this message translates to:
  /// **'Cash (Store Till)'**
  String get cashTill;

  /// Batch C translation key for shopBank
  ///
  /// In en, this message translates to:
  /// **'Shop Bank'**
  String get shopBank;

  /// Batch C translation key for bKashWallet
  ///
  /// In en, this message translates to:
  /// **'bKash Wallet'**
  String get bKashWallet;

  /// Batch C translation key for nagadWallet
  ///
  /// In en, this message translates to:
  /// **'Nagad Wallet'**
  String get nagadWallet;

  /// Batch C translation key for pettyCash
  ///
  /// In en, this message translates to:
  /// **'Petty Cash'**
  String get pettyCash;

  /// Batch C translation key for remarksMemo
  ///
  /// In en, this message translates to:
  /// **'Remarks / Memo'**
  String get remarksMemo;

  /// Batch C translation key for expenseRemarksHint
  ///
  /// In en, this message translates to:
  /// **'e.g. Store tea & snacks, bulb replacement'**
  String get expenseRemarksHint;

  /// Batch C translation key for submitExpense
  ///
  /// In en, this message translates to:
  /// **'Submit Expense'**
  String get submitExpense;

  /// Batch C translation key for collectCustomerDue
  ///
  /// In en, this message translates to:
  /// **'Collect Customer Due (Receive)'**
  String get collectCustomerDue;

  /// Batch C translation key for refInvoicePhone
  ///
  /// In en, this message translates to:
  /// **'Reference / Invoice / Phone'**
  String get refInvoicePhone;

  /// Batch C translation key for recordCollection
  ///
  /// In en, this message translates to:
  /// **'Record Collection'**
  String get recordCollection;

  /// Batch C translation key for dateRangeColon
  ///
  /// In en, this message translates to:
  /// **'Date Range: '**
  String get dateRangeColon;

  /// Batch C translation key for yesterday
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get yesterday;

  /// Batch C translation key for last7Days
  ///
  /// In en, this message translates to:
  /// **'Last 7 Days'**
  String get last7Days;

  /// Batch C translation key for last30Days
  ///
  /// In en, this message translates to:
  /// **'Last 30 Days'**
  String get last30Days;

  /// Batch C translation key for grossSales
  ///
  /// In en, this message translates to:
  /// **'Gross Sales'**
  String get grossSales;

  /// Batch C translation key for netSales
  ///
  /// In en, this message translates to:
  /// **'Net Sales'**
  String get netSales;

  /// Batch C translation key for grossMarginPct
  ///
  /// In en, this message translates to:
  /// **'Gross Margin %'**
  String get grossMarginPct;

  /// Batch C translation key for cashCollected
  ///
  /// In en, this message translates to:
  /// **'Cash Collected'**
  String get cashCollected;

  /// Batch C translation key for customerDuesHalkhata
  ///
  /// In en, this message translates to:
  /// **'Customer Dues (Halkhata)'**
  String get customerDuesHalkhata;

  /// Batch C translation key for supplierPayables
  ///
  /// In en, this message translates to:
  /// **'Supplier Payables'**
  String get supplierPayables;

  /// Batch C translation key for inventoryValuation
  ///
  /// In en, this message translates to:
  /// **'Inventory Valuation'**
  String get inventoryValuation;

  /// Batch C translation key for businessInsightsActionCentre
  ///
  /// In en, this message translates to:
  /// **'Business Insights & Action Centre'**
  String get businessInsightsActionCentre;

  /// Batch C translation key for takeAction
  ///
  /// In en, this message translates to:
  /// **'Take Action'**
  String get takeAction;

  /// Batch C translation key for executeAction
  ///
  /// In en, this message translates to:
  /// **'Execute Action'**
  String get executeAction;

  /// Batch C translation key for markReviewed
  ///
  /// In en, this message translates to:
  /// **'Mark Reviewed'**
  String get markReviewed;

  /// Batch C translation key for categoryBreakdownMargin
  ///
  /// In en, this message translates to:
  /// **'Dynamic Category Breakdown & Margin %'**
  String get categoryBreakdownMargin;

  /// Batch C translation key for paymentMethodDistribution
  ///
  /// In en, this message translates to:
  /// **'Payment Method Distribution'**
  String get paymentMethodDistribution;

  /// Batch C translation key for financialHealthTab
  ///
  /// In en, this message translates to:
  /// **'Financial Health'**
  String get financialHealthTab;

  /// Batch C translation key for inPlainBusinessLanguage
  ///
  /// In en, this message translates to:
  /// **'In Plain Business Language'**
  String get inPlainBusinessLanguage;

  /// Batch C translation key for profitAndLossSummary
  ///
  /// In en, this message translates to:
  /// **'Profit & Loss Summary (GL Source)'**
  String get profitAndLossSummary;

  /// Batch C translation key for balanceSheetHighlights
  ///
  /// In en, this message translates to:
  /// **'Balance Sheet Highlights'**
  String get balanceSheetHighlights;

  /// Batch C translation key for operatingCashFlow
  ///
  /// In en, this message translates to:
  /// **'Operating Cash Flow'**
  String get operatingCashFlow;

  /// Batch C translation key for dataHealthDiagnostics
  ///
  /// In en, this message translates to:
  /// **'Data Integrity & Diagnostic Audit'**
  String get dataHealthDiagnostics;

  /// Batch C translation key for updateItemRates
  ///
  /// In en, this message translates to:
  /// **'Update Item Rates'**
  String get updateItemRates;

  /// Batch C translation key for groundedAiAssistant
  ///
  /// In en, this message translates to:
  /// **'Grounded Business Intelligence Assistant'**
  String get groundedAiAssistant;

  /// Batch C translation key for summarizeTodayPerformance
  ///
  /// In en, this message translates to:
  /// **'Summarize today\'s performance'**
  String get summarizeTodayPerformance;

  /// Batch C translation key for aiAssistantConfig
  ///
  /// In en, this message translates to:
  /// **'AI Assistant Configuration'**
  String get aiAssistantConfig;

  /// Batch C translation key for openAiEndpointUrl
  ///
  /// In en, this message translates to:
  /// **'OpenAI-Compatible Endpoint URL'**
  String get openAiEndpointUrl;

  /// Batch C translation key for anonymizeShopData
  ///
  /// In en, this message translates to:
  /// **'Anonymize Shop Data'**
  String get anonymizeShopData;

  /// Batch C translation key for testConnection
  ///
  /// In en, this message translates to:
  /// **'Test Connection'**
  String get testConnection;

  /// Batch C translation key for saveSettings
  ///
  /// In en, this message translates to:
  /// **'Save Settings'**
  String get saveSettings;

  /// Batch C translation key for executivePerformanceOverview
  ///
  /// In en, this message translates to:
  /// **'Executive Performance Overview'**
  String get executivePerformanceOverview;

  /// Batch C translation key for salesTrendOverTime
  ///
  /// In en, this message translates to:
  /// **'Sales Trend (Over Time)'**
  String get salesTrendOverTime;

  /// Batch C translation key for paymentDistribution
  ///
  /// In en, this message translates to:
  /// **'Payment Distribution'**
  String get paymentDistribution;

  /// Batch C translation key for dailyRevenuePosHalkhata
  ///
  /// In en, this message translates to:
  /// **'Daily Revenue (Live POS vs Historical)'**
  String get dailyRevenuePosHalkhata;

  /// Batch C translation key for noSalesTrendPoints
  ///
  /// In en, this message translates to:
  /// **'No sales trend points recorded in this period.'**
  String get noSalesTrendPoints;

  /// No description provided for @recordExpenseMoney.
  ///
  /// In en, this message translates to:
  /// **'Record Expense'**
  String get recordExpenseMoney;

  /// No description provided for @initialSecuritySetupUpper.
  ///
  /// In en, this message translates to:
  /// **'INITIAL SECURITY SETUP'**
  String get initialSecuritySetupUpper;

  /// No description provided for @initialSecuritySetupDesc.
  ///
  /// In en, this message translates to:
  /// **'Configure normal operator access and elevated Master Control credentials for this Tillpost terminal.'**
  String get initialSecuritySetupDesc;

  /// No description provided for @normalOperatorPinHint.
  ///
  /// In en, this message translates to:
  /// **'Normal Operator Password / PIN (Min 4 chars)'**
  String get normalOperatorPinHint;

  /// No description provided for @masterControlPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Master Control Password (Min 6 chars)'**
  String get masterControlPasswordHint;

  /// No description provided for @confirmMasterControlPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Confirm Master Control Password'**
  String get confirmMasterControlPasswordHint;

  /// No description provided for @initializeSecurityBtn.
  ///
  /// In en, this message translates to:
  /// **'INITIALIZE SECURITY'**
  String get initializeSecurityBtn;

  /// No description provided for @recoveryFlowDescription.
  ///
  /// In en, this message translates to:
  /// **'Use this recovery flow to regain access if credentials are lost or forgotten.\nTo routinely change active passwords, sign in and use Settings.'**
  String get recoveryFlowDescription;

  /// No description provided for @authWithMasterToResetPin.
  ///
  /// In en, this message translates to:
  /// **'Authenticate with Master Control to reset and assign a new Operator PIN.'**
  String get authWithMasterToResetPin;

  /// No description provided for @masterControlPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Master Control Password'**
  String get masterControlPasswordLabel;

  /// No description provided for @newOperatorPinHint.
  ///
  /// In en, this message translates to:
  /// **'New Operator PIN (min 4 characters)'**
  String get newOperatorPinHint;

  /// No description provided for @confirmNewOperatorPinHint.
  ///
  /// In en, this message translates to:
  /// **'Confirm New Operator PIN'**
  String get confirmNewOperatorPinHint;

  /// No description provided for @authWithFrappeToResetMaster.
  ///
  /// In en, this message translates to:
  /// **'Authenticate with Frappe / ERPNext System Administrator password to reset Master Control.'**
  String get authWithFrappeToResetMaster;

  /// No description provided for @frappeAdminPasswordLabel.
  ///
  /// In en, this message translates to:
  /// **'Frappe Administrator Password'**
  String get frappeAdminPasswordLabel;

  /// No description provided for @newMasterPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'New Master Control Password (min 6 characters)'**
  String get newMasterPasswordHint;

  /// No description provided for @confirmNewMasterPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Confirm New Master Password'**
  String get confirmNewMasterPasswordHint;

  /// No description provided for @newOperatorPinOptionalHint.
  ///
  /// In en, this message translates to:
  /// **'New Operator PIN (Optional, min 4 chars)'**
  String get newOperatorPinOptionalHint;

  /// No description provided for @operatorPinResetSuccess.
  ///
  /// In en, this message translates to:
  /// **'Operator PIN reset successfully. Please sign in.'**
  String get operatorPinResetSuccess;

  /// No description provided for @masterControlResetSuccess.
  ///
  /// In en, this message translates to:
  /// **'Master Control reset successfully. Please sign in.'**
  String get masterControlResetSuccess;

  /// No description provided for @targetPrefix.
  ///
  /// In en, this message translates to:
  /// **'Target: '**
  String get targetPrefix;

  /// No description provided for @notConfigured.
  ///
  /// In en, this message translates to:
  /// **'Not Configured'**
  String get notConfigured;

  /// No description provided for @shopEngineStartingUpDesc.
  ///
  /// In en, this message translates to:
  /// **'Tillpost is starting up the local shop engine.\nThis usually takes 15–30 seconds after boot.'**
  String get shopEngineStartingUpDesc;

  /// No description provided for @masterControlElevationTitle.
  ///
  /// In en, this message translates to:
  /// **'MASTER CONTROL ELEVATION'**
  String get masterControlElevationTitle;

  /// No description provided for @masterControlElevationDesc.
  ///
  /// In en, this message translates to:
  /// **'Destructive operations (permanent catalog deletion, category removal) require Master Administrator authentication.\n\nElevated session remains unlocked for 15 minutes.'**
  String get masterControlElevationDesc;

  /// No description provided for @enterMasterPasswordHint.
  ///
  /// In en, this message translates to:
  /// **'Enter Master Administrator Password'**
  String get enterMasterPasswordHint;

  /// No description provided for @unlockMasterControlBtn.
  ///
  /// In en, this message translates to:
  /// **'UNLOCK MASTER CONTROL'**
  String get unlockMasterControlBtn;

  /// No description provided for @preDeleteDependencyAuditTitle.
  ///
  /// In en, this message translates to:
  /// **'PRE-DELETE DEPENDENCY AUDIT'**
  String get preDeleteDependencyAuditTitle;

  /// No description provided for @badgeTotalSelected.
  ///
  /// In en, this message translates to:
  /// **'TOTAL SELECTED'**
  String get badgeTotalSelected;

  /// No description provided for @badgeDemoPurge.
  ///
  /// In en, this message translates to:
  /// **'DEMO PURGE'**
  String get badgeDemoPurge;

  /// No description provided for @badgeSafeToPurge.
  ///
  /// In en, this message translates to:
  /// **'SAFE TO PURGE'**
  String get badgeSafeToPurge;

  /// No description provided for @badgeBlockedByHistory.
  ///
  /// In en, this message translates to:
  /// **'BLOCKED BY HISTORY'**
  String get badgeBlockedByHistory;

  /// No description provided for @realBusinessRecordsSafeNotice.
  ///
  /// In en, this message translates to:
  /// **'Real Business Records: Items with historical sales invoices or stock ledger entries cannot be permanently destroyed. ERPNext will safely DEACTIVATE them instead to protect accounting integrity.'**
  String get realBusinessRecordsSafeNotice;

  /// No description provided for @blockedProductsDetail.
  ///
  /// In en, this message translates to:
  /// **'Blocked Products Detail:'**
  String get blockedProductsDetail;

  /// No description provided for @allZeroDepsNotice.
  ///
  /// In en, this message translates to:
  /// **'All selected products have zero historical financial dependencies and can be safely purged from the ERPNext master database.'**
  String get allZeroDepsNotice;

  /// No description provided for @proceedPurgeAndDeactivate.
  ///
  /// In en, this message translates to:
  /// **'PROCEED (PURGE & DEACTIVATE)'**
  String get proceedPurgeAndDeactivate;

  /// No description provided for @permanentlyPurgeDemoData.
  ///
  /// In en, this message translates to:
  /// **'PERMANENTLY PURGE ALL DEMO DATA'**
  String get permanentlyPurgeDemoData;

  /// No description provided for @confirmPermanentPurge.
  ///
  /// In en, this message translates to:
  /// **'CONFIRM PERMANENT PURGE'**
  String get confirmPermanentPurge;

  /// No description provided for @managedThroughErpnextBackendDesc.
  ///
  /// In en, this message translates to:
  /// **'This section is managed through ERPNext v16 backend. The Tillpost cashier workspace is available in Home.'**
  String get managedThroughErpnextBackendDesc;

  /// No description provided for @returnToPosHomeBtn.
  ///
  /// In en, this message translates to:
  /// **'Return to POS [Home]'**
  String get returnToPosHomeBtn;

  /// No description provided for @erpnextBackend.
  ///
  /// In en, this message translates to:
  /// **'ERPNext Backend'**
  String get erpnextBackend;

  /// No description provided for @saveChangesUpper.
  ///
  /// In en, this message translates to:
  /// **'SAVE CHANGES'**
  String get saveChangesUpper;

  /// No description provided for @printBarcodeStickersThermal.
  ///
  /// In en, this message translates to:
  /// **'Print Barcode Stickers (Thermal)'**
  String get printBarcodeStickersThermal;

  /// No description provided for @sendViaWhatsApp.
  ///
  /// In en, this message translates to:
  /// **'Send via WhatsApp'**
  String get sendViaWhatsApp;

  /// No description provided for @copyText.
  ///
  /// In en, this message translates to:
  /// **'Copy Text'**
  String get copyText;

  /// No description provided for @receiptCopied.
  ///
  /// In en, this message translates to:
  /// **'Receipt copied to clipboard'**
  String get receiptCopied;

  /// No description provided for @invalidBdPhone.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid BD mobile number (01XXXXXXXXX)'**
  String get invalidBdPhone;

  /// No description provided for @whatsAppLaunchFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open WhatsApp'**
  String get whatsAppLaunchFailed;

  /// No description provided for @enterToSignIn.
  ///
  /// In en, this message translates to:
  /// **'Enter ↵ to sign in'**
  String get enterToSignIn;

  /// No description provided for @scanToPairCaption.
  ///
  /// In en, this message translates to:
  /// **'Scan with Tillpost Android to Pair & Authenticate'**
  String get scanToPairCaption;

  /// No description provided for @waitingForPhone.
  ///
  /// In en, this message translates to:
  /// **'Waiting for phone…'**
  String get waitingForPhone;

  /// No description provided for @devicePaired.
  ///
  /// In en, this message translates to:
  /// **'{name} — Paired'**
  String devicePaired(String name);

  /// No description provided for @unpairDevice.
  ///
  /// In en, this message translates to:
  /// **'Unpair'**
  String get unpairDevice;

  /// No description provided for @developerMode.
  ///
  /// In en, this message translates to:
  /// **'Developer Mode'**
  String get developerMode;

  /// No description provided for @enterSandboxTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter Sandbox?'**
  String get enterSandboxTitle;

  /// No description provided for @enterSandboxBody.
  ///
  /// In en, this message translates to:
  /// **'Everything you do here uses practice data, separate from the real shop.'**
  String get enterSandboxBody;

  /// No description provided for @enterSandboxBtn.
  ///
  /// In en, this message translates to:
  /// **'Enter Sandbox'**
  String get enterSandboxBtn;

  /// No description provided for @sandboxBanner.
  ///
  /// In en, this message translates to:
  /// **'SANDBOX — practice data, separate from the real shop'**
  String get sandboxBanner;

  /// No description provided for @exitSandbox.
  ///
  /// In en, this message translates to:
  /// **'Exit'**
  String get exitSandbox;

  /// No description provided for @serverUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Can\'t reach the shop server. Check that it is running, then retry.'**
  String get serverUnreachable;

  /// No description provided for @serverNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'Shop server address is not set. Set TILLPOST_SERVER_URL and restart.'**
  String get serverNotConfigured;

  /// No description provided for @sendViaTelegram.
  ///
  /// In en, this message translates to:
  /// **'Telegram'**
  String get sendViaTelegram;

  /// No description provided for @sendViaSms.
  ///
  /// In en, this message translates to:
  /// **'SMS'**
  String get sendViaSms;

  /// No description provided for @sendViaEmail.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get sendViaEmail;

  /// No description provided for @customerEmailPrompt.
  ///
  /// In en, this message translates to:
  /// **'Customer Email'**
  String get customerEmailPrompt;

  /// No description provided for @invalidEmail.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid email address'**
  String get invalidEmail;

  /// No description provided for @shareLaunchFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the app for sending'**
  String get shareLaunchFailed;

  /// Sync pill: receipts not yet delivered to WhatsApp/SMS
  ///
  /// In en, this message translates to:
  /// **'{count} receipts waiting to send'**
  String receiptsWaiting(String count);

  /// No description provided for @receiptsWaitingLabel.
  ///
  /// In en, this message translates to:
  /// **'Receipts waiting'**
  String get receiptsWaitingLabel;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['bn', 'en'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'bn':
      return AppLocalizationsBn();
    case 'en':
      return AppLocalizationsEn();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}

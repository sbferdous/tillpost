import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:app/models/customer_model.dart';
import 'package:app/screens/customer_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';
import 'package:app/widgets/cash_tender_modal.dart';
import 'package:app/models/item_model.dart';

void main() {
  group('Customer & Loyalty Module Tests', () {
    test('1. CustomerModel, Preferences & Profile parsing', () {
      final json = {
        'id': 'Tasnim Jahan',
        'name': 'Tasnim Jahan',
        'customer_name': 'Tasnim Jahan',
        'mobile_no': '01788990011',
        'email_id': 'tasnim@example.com',
        'is_member': true,
        'classification': 'VIP',
        'available_points': 150,
        'points_value': 75.0,
        'outstanding_balance': 2000.0,
        'total_spent': 18000.0,
        'invoice_count': 4,
        'average_purchase_value': 4500.0,
        'last_purchase_date': '2026-10-31',
        'customer_address': 'Shop address not set',
        'preferences': {
          'preferred_categories': ['Saree', 'Kurti'],
          'preferred_sizes': ['M', '34C'],
          'favourite_colours': ['Pastel Pink', 'Mint Green'],
          'brand_preferences': ['Aarong'],
          'fabric_preferences': 'Pure Cotton',
          'notes': 'Prefers pastel shades',
        },
        'purchase_history': [
          {
            'id': 'ACC-SINV-2026-00001',
            'date': '2026-10-31',
            'total': 2000.0,
            'paid': 2000.0,
            'outstanding': 0.0,
            'items_count': 1,
            'items': [
              {
                'item_code': 'TEST-KURTI-01',
                'item_name': 'Embroidered Kurti',
                'qty': 1,
                'rate': 2000.0,
                'amount': 2000.0,
              }
            ],
          }
        ],
        'returns_and_exchanges': [],
        'loyalty_ledger': [
          {
            'id': 'LE-001',
            'posting_date': '2026-10-31',
            'transaction_type': 'Purchase Reward',
            'points': 20,
            'purchase_amount': 2000.0,
            'expiry_date': '2027-10-31',
            'invoice': 'ACC-SINV-2026-00001',
            'reason': 'Points earned',
            'notes': '',
          }
        ],
        'outstanding_dues': [
          {
            'id': 'ACC-SINV-2026-00002',
            'date': '2026-10-31',
            'total': 3000.0,
            'paid': 1000.0,
            'outstanding': 2000.0,
            'due_date': '2026-11-15',
          }
        ],
        'next_expiry': {
          'date': '2027-10-31',
          'points': 20,
          'days_remaining': 365,
        },
      };

      final profile = CustomerProfile.fromJson(json);
      final c = profile.customer;

      expect(c.name, 'Tasnim Jahan');
      expect(c.displayName, 'Tasnim Jahan');
      expect(c.isMember, isTrue);
      expect(c.classification, 'VIP');
      expect(c.availablePoints, 150);
      expect(c.pointsValue, 75.0);
      expect(c.outstandingBalance, 2000.0);
      expect(c.address, 'Shop address not set');
      expect(c.preferences.preferredCategories, ['Saree', 'Kurti']);
      expect(c.preferences.preferredSizes, ['M', '34C']);
      expect(c.preferences.fabricPreferences, 'Pure Cotton');

      expect(profile.purchaseHistory.length, 1);
      expect(profile.purchaseHistory[0].items[0].itemName, 'Embroidered Kurti');
      expect(profile.loyaltyLedger.length, 1);
      expect(profile.loyaltyLedger[0].transactionType, 'Purchase Reward');
      expect(profile.outstandingDues.length, 1);
      expect(profile.outstandingDues[0].outstandingAmount, 2000.0);
      expect(profile.nextExpiry!['points'], 20);
    });

    test('2. CustomerSettings default rules & serialization', () {
      const s = CustomerSettings();
      expect(s.loyaltyEnabled, isTrue);
      expect(s.earnRateSpend, 100.0);
      expect(s.redemptionConversionRate, 0.5);
      expect(s.minRedemptionPoints, 100);
      expect(s.maxRedemptionPercentage, 50.0);
      expect(s.expiryDurationMonths, 12);
      expect(s.vipThresholdSpend, 15000.0);

      final map = s.toJson();
      expect(map['loyalty_enabled'], isTrue);
      expect(map['min_redemption_points'], 100);

      final deserialized = CustomerSettings.fromJson(map);
      expect(deserialized.loyaltyEnabled, isTrue);
      expect(deserialized.earnRateSpend, 100.0);
    });

    testWidgets('3. CustomerScreen renders directory, stats and switches tabs', (tester) async {
      final mockClient = MockClient((request) async {
        final path = request.url.path;

        if (path.contains('get_customers_directory')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'customers': [
                {
                  'id': 'Tasnim Jahan',
                  'name': 'Tasnim Jahan',
                  'customer_name': 'Tasnim Jahan',
                  'mobile_no': '01788990011',
                  'email_id': 'tasnim@example.com',
                  'is_member': true,
                  'classification': 'VIP',
                  'available_points': 150,
                  'points_value': 75.0,
                  'outstanding_balance': 2000.0,
                  'total_spent': 18000.0,
                  'invoice_count': 4,
                  'is_disabled': 0,
                }
              ],
              'total_count': 1,
              'active_count': 1,
              'archived_count': 0,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('get_customer_profile')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'customer': {
                'id': 'Tasnim Jahan',
                'name': 'Tasnim Jahan',
                'customer_name': 'Tasnim Jahan',
                'mobile_no': '01788990011',
                'email_id': 'tasnim@example.com',
                'is_member': true,
                'classification': 'VIP',
                'available_points': 150,
                'points_value': 75.0,
                'outstanding_balance': 2000.0,
                'total_spent': 18000.0,
                'invoice_count': 4,
                'average_purchase_value': 4500.0,
                'last_purchase_date': '2026-10-31',
                'customer_address': 'Dhanmondi, Dhaka',
                'preferences': {
                  'preferred_categories': ['Saree'],
                  'preferred_sizes': ['M'],
                  'favourite_colours': ['Pastel Pink'],
                  'fabric_preferences': 'Pure Cotton',
                },
                'purchase_history': [],
                'returns_and_exchanges': [],
                'loyalty_ledger': [
                  {
                    'id': 'LE-1',
                    'posting_date': '2026-10-31',
                    'transaction_type': 'Purchase Reward',
                    'points': 150,
                    'reason': 'Points earned',
                  }
                ],
                'outstanding_dues': [],
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(jsonEncode({'success': true}), 200);
      });

      final apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);

      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CustomerScreen(apiService: apiService),
        ),
      ));
      await tester.pumpAndSettle();

      // Header verification
      expect(find.text('Customer Directory (CRM)'), findsOneWidget);
      expect(find.text('1 registered in ERPNext'), findsOneWidget);

      // Customer row in table
      expect(find.text('Tasnim Jahan'), findsAtLeastNWidgets(1));
      expect(find.text('★ Member'), findsAtLeastNWidgets(1));
      expect(find.text('VIP'), findsAtLeastNWidgets(1));
      expect(find.text('★ 150 pts (৳ 75)'), findsOneWidget);
      expect(find.text('Due: ৳ 2,000'), findsOneWidget);

      // Detail panel Overview
      expect(find.text('Total Spent'), findsOneWidget);
      expect(find.text('৳ 18,000'), findsAtLeastNWidgets(1));
      expect(find.text('Available Points'), findsOneWidget);

      // Switch to Loyalty Tab
      await tester.tap(find.text('Loyalty'));
      await tester.pumpAndSettle();
      expect(find.text('Balance: 150 points'), findsOneWidget);
      expect(find.text('Redemption value: ৳ 75'), findsOneWidget);
      expect(find.text('Purchase Reward'), findsOneWidget);

      // Switch to Halkhata / Dues Tab
      await tester.tap(find.text('Halkhata / Dues'));
      await tester.pumpAndSettle();
      expect(find.text('Outstanding Halkhata Balance: ৳ 2,000'), findsOneWidget);

      // Switch to Preferences Tab
      await tester.tap(find.text('Preferences'));
      await tester.pumpAndSettle();
      expect(find.text('Apparel Preferences (comma-separated)'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('SAVE PREFERENCES'), 100, scrollable: find.byType(Scrollable).last);
      expect(find.text('SAVE PREFERENCES'), findsOneWidget);
    });

    testWidgets('4. CashTenderModal displays loyalty redemption when eligible and updates total payable', (tester) async {
      final mockClient = MockClient((request) async {
        final path = request.url.path;

        if (path.contains('get_customer_loyalty_summary')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'eligible': true,
              'available_points': 150,
              'eligible_redemption_points': 100,
              'eligible_discount_amount': 50.0,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        if (path.contains('submit_sale')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'invoice_id': 'ACC-SINV-2026-00099',
              'grand_total': 950.0,
              'paid_amount': 950.0,
              'change_amount': 0.0,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        return http.Response(jsonEncode({'success': true}), 200);
      });

      final apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);
      final cartController = CartController();

      // Setup cart with item of ৳1,000 and member customer
      cartController.addItem(
        const ItemModel(
          itemCode: 'TEST-ITEM-1',
          itemName: 'Georgette Kurti',
          itemGroup: 'Kurti',
          sellingPrice: 1000.0,
          currency: 'BDT',
          stockAvailable: 10.0,
          uom: 'Nos',
        ),
      );

      cartController.setCustomer(
        const CustomerModel(
          name: 'Tasnim Jahan',
          customerName: 'Tasnim Jahan',
          isMember: true,
          availablePoints: 150,
        ),
      );

      await tester.binding.setSurfaceSize(const Size(1000, 800));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CashTenderModal(
            cartController: cartController,
            apiService: apiService,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Check header and customer badge
      expect(find.text('CASH TENDER'), findsOneWidget);
      expect(find.text('Tasnim Jahan'), findsOneWidget);
      expect(find.text('★ Member'), findsOneWidget);

      // Initial Total: ৳ 1000
      expect(find.text('৳ 1,000'), findsOneWidget);

      // Loyalty redemption toggle should appear
      expect(find.text('Redeem Loyalty Points'), findsOneWidget);
      expect(find.text('Apply 100 pts for ৳50 discount on this bill'), findsOneWidget);

      // Toggle Switch to redeem
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      // Total payable is now ৳ 950 (1000 - 50)
      expect(find.text('৳ 950'), findsOneWidget);
    });
  });
}

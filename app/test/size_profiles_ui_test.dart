import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/screens/products_screen.dart';
import 'package:app/services/pos_api_service.dart';

void main() {
  group('Category-Based Dynamic Size Profiles Tests', () {
    test('attrValueOf extracts the plain size from Map or String items', () {
      expect(attrValueOf({'value': '32B', 'abbr': '32B'}), '32B');
      expect(attrValueOf({'abbr': 'XL'}), 'XL');
      expect(attrValueOf('32B'), '32B');
      expect(attrValueOf({'other': 1}), '');
    });

    late PosApiService apiService;

    // In-memory mock database state for size profiles
    final mockSizeProfiles = <String, List<String>>{
      'General Clothing': ['Extra Small', 'Small', 'Medium', 'Large', 'Extra Large', '2XL', '3XL'],
      'Trousers / Pants': ['28 inch', '30 inch', '32 inch', '34 inch', '35 inch', '36 inch'],
      'Bra': ['32B', '34B', '34C', '36B', '36C'],
      'Free Size Only': ['Free Size'],
    };

    final mockCategoryProfiles = <String, String>{
      'Pant': 'Trousers / Pants',
      'Bra': 'Bra',
      'Kurti': 'General Clothing',
      'Shirt': 'General Clothing',
      'Saree': 'Free Size Only',
    };

    setUp(() {
      apiService = PosApiService(
        client: MockClient((request) async {
          final uri = request.url;

          // get_product_meta
          if (uri.path.contains('get_product_meta')) {
            final categorySizes = <String, List<String>>{};
            mockCategoryProfiles.forEach((cat, prof) {
              categorySizes[cat] = mockSizeProfiles[prof] ?? [];
            });

            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'brands': ['Company A', 'Company B', 'Aarong'],
                  'item_groups': ['Pant', 'Bra', 'Kurti', 'Shirt', 'Saree', 'Unassigned Category'],
                  'attributes': {
                    'Size': [
                      {'value': 'Extra Small', 'abbr': 'XS'},
                      {'value': 'Small', 'abbr': 'S'},
                      {'value': 'Medium', 'abbr': 'M'},
                      {'value': 'Large', 'abbr': 'L'},
                      {'value': 'Extra Large', 'abbr': 'XL'},
                      {'value': '2XL', 'abbr': '2XL'},
                      {'value': '3XL', 'abbr': '3XL'},
                      {'value': '28 inch', 'abbr': '28'},
                      {'value': '30 inch', 'abbr': '30'},
                      {'value': '32 inch', 'abbr': '32'},
                      {'value': '35 inch', 'abbr': '35'},
                      {'value': '32B', 'abbr': '32B'},
                      {'value': 'Free Size', 'abbr': 'FS'},
                    ],
                    'Colour': [
                      {'value': 'Black', 'abbr': 'BLA'},
                      {'value': 'Blue', 'abbr': 'BLU'},
                    ],
                    'Quality': [
                      {'value': 'Standard', 'abbr': 'STD'},
                      {'value': 'Premium', 'abbr': 'PRM'},
                    ],
                  },
                  'size_profiles': mockSizeProfiles,
                  'category_profiles': mockCategoryProfiles,
                  'category_sizes': categorySizes,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // get_size_profiles
          if (uri.path.contains('get_size_profiles')) {
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'profiles': mockSizeProfiles,
                  'category_profiles': mockCategoryProfiles,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // get_category_sizes
          if (uri.path.contains('get_category_sizes')) {
            final cat = uri.queryParameters['category'] ?? '';
            final prof = mockCategoryProfiles[cat];
            final sizes = prof != null ? (mockSizeProfiles[prof] ?? []) : [];
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'category': cat,
                  'profile_name': prof,
                  'sizes': sizes,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // assign_category_size_profile
          if (uri.path.contains('assign_category_size_profile')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final cat = body['category']?.toString() ?? '';
            final prof = body['profile_name']?.toString() ?? '';
            mockCategoryProfiles[cat] = prof;
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'category': cat,
                  'profile_name': prof,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // add_size_to_category_profile
          if (uri.path.contains('add_size_to_category_profile')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final cat = body['category']?.toString() ?? '';
            final sizeVal = body['size_value']?.toString() ?? '';
            final prof = mockCategoryProfiles[cat] ?? '${cat} Profile';
            mockCategoryProfiles[cat] = prof;
            mockSizeProfiles.putIfAbsent(prof, () => []).add(sizeVal);
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'profile_name': prof,
                  'size': sizeVal,
                  'sizes': mockSizeProfiles[prof],
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // save_size_profile
          if (uri.path.contains('save_size_profile')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final prof = body['profile_name']?.toString() ?? '';
            final sizes = (body['sizes'] as List<dynamic>?)?.map((e) => e.toString()).toList() ?? [];
            mockSizeProfiles[prof] = sizes;
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'profile_name': prof,
                  'sizes': sizes,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // list_products (fallback for ProductsScreen)
          if (uri.path.contains('list_products')) {
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'products': [],
                  'total_count': 0,
                  'page': 1,
                  'total_pages': 1,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // get_item_groups
          if (uri.path.contains('get_item_groups')) {
            final groups = ['Pant', 'Bra', 'Kurti', 'Shirt', 'Saree', 'Unassigned Category'];
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'item_groups': groups,
                  'categories': groups.map((g) => {'name': g, 'label': g, 'parent': 'All Item Groups'}).toList(),
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          // stock_dashboard
          if (uri.path.contains('stock_dashboard')) {
            return http.Response(
              jsonEncode({
                'message': {
                  'success': true,
                  'total_items': 0,
                  'total_stock': 0,
                  'low_stock_count': 0,
                  'out_of_stock_count': 0,
                  'total_valuation': 0,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }

          return http.Response(jsonEncode({'success': true, 'data': {}}), 200);
        }),
      );
    });

    test('PosApiService methods for size profiles execute properly', () async {
      final profilesRes = await apiService.getSizeProfiles();
      expect(profilesRes['success'], isTrue);
      expect((profilesRes['profiles'] as Map).containsKey('Trousers / Pants'), isTrue);

      final pantSizesRes = await apiService.getCategorySizes('Pant');
      expect(pantSizesRes['success'], isTrue);
      expect(pantSizesRes['sizes'], contains('32 inch'));

      final assignRes = await apiService.assignCategorySizeProfile(
        category: 'Unassigned Category',
        profileName: 'Free Size Only',
      );
      expect(assignRes['success'], isTrue);
      expect(mockCategoryProfiles['Unassigned Category'], equals('Free Size Only'));

      final addSizeRes = await apiService.addSizeToCategoryProfile(
        category: 'Pant',
        sizeValue: '38 inch',
      );
      expect(addSizeRes['success'], isTrue);
      expect(mockSizeProfiles['Trousers / Pants'], contains('38 inch'));
    });

    testWidgets('ProductsScreen opens Add Product with category-specific sizes', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add Product Dialog
      final addBtn = find.text('Add Product');
      expect(addBtn, findsOneWidget);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      // Verify Add Product Dialog is shown
      expect(find.text('Add New Product'), findsOneWidget);

      // Select 'Pant' category
      final categoryDropdown = find.ancestor(
        of: find.text('Category / Type *'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(categoryDropdown, findsOneWidget);

      await tester.tap(categoryDropdown);
      await tester.pumpAndSettle();

      final pantOption = find.widgetWithText(DropdownMenuItem<String>, 'Pant').last;
      await tester.ensureVisible(pantOption);
      await tester.tap(pantOption, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify Size dropdown label reflects Pant
      expect(find.text('Size (Pant)'), findsOneWidget);

      // Open the Size dropdown
      final sizeDropdown = find.ancestor(
        of: find.text('Size (Pant)'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(sizeDropdown, findsOneWidget);
      await tester.tap(sizeDropdown);
      await tester.pumpAndSettle();

      // Verify trouser sizes are present and bra / kurti sizes are NOT present in dropdown
      expect(find.text('30 inch'), findsWidgets);
      expect(find.text('32 inch'), findsWidgets);
      expect(find.text('35 inch'), findsWidgets);
      expect(find.text('32B'), findsNothing);
      expect(find.text('Small'), findsNothing);
      expect(find.text('+ Add size to Pant...'), findsOneWidget);

      // Close dropdown by selecting 32 inch
      await tester.tap(find.text('32 inch').last);
      await tester.pumpAndSettle();

      // Now switch category to 'Bra'
      await tester.tap(categoryDropdown);
      await tester.pumpAndSettle();

      final braOption = find.widgetWithText(DropdownMenuItem<String>, 'Bra').last;
      await tester.ensureVisible(braOption);
      await tester.tap(braOption, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify Size label now reflects Bra
      expect(find.text('Size (Bra)'), findsOneWidget);

      // Open Size dropdown for Bra
      final braSizeDropdown = find.ancestor(
        of: find.text('Size (Bra)'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await tester.tap(braSizeDropdown);
      await tester.pumpAndSettle();

      // Verify bra sizes are present, but pant sizes are NOT
      expect(find.text('32B'), findsWidgets);
      expect(find.text('34C'), findsWidgets);
      expect(find.text('30 inch'), findsNothing);
      expect(find.text('35 inch'), findsNothing);
    });

    testWidgets('Unassigned category shows empty state and Configure button', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      // Ensure Unassigned Category has no profile
      mockCategoryProfiles.remove('Unassigned Category');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add Product Dialog
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      // Select 'Unassigned Category'
      final categoryDropdown = find.ancestor(
        of: find.text('Category / Type *'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await tester.tap(categoryDropdown);
      await tester.pumpAndSettle();

      final unassignedOption = find.widgetWithText(DropdownMenuItem<String>, 'Unassigned Category').last;
      await tester.ensureVisible(unassignedOption);
      await tester.tap(unassignedOption, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify empty state is displayed
      expect(find.text('Size (Unassigned Category)'), findsOneWidget);
      expect(find.text('No profile assigned'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Configure'), findsOneWidget);

      // Tap Configure button
      await tester.tap(find.widgetWithText(TextButton, 'Configure'));
      await tester.pumpAndSettle();

      // Verify Size Profile configuration dialog opens
      expect(find.text('Size Profile for Unassigned Category'), findsOneWidget);
      expect(find.text('SAVE & ASSIGN'), findsOneWidget);

      // Select 'Free Size Only' profile
      final profileDropdown = find.ancestor(
        of: find.text('Select Size Profile'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      await tester.tap(profileDropdown);
      await tester.pumpAndSettle();

      final freeSizeOption = find.widgetWithText(DropdownMenuItem<String>, 'Free Size Only').last;
      await tester.ensureVisible(freeSizeOption);
      await tester.tap(freeSizeOption, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Save
      await tester.tap(find.text('SAVE & ASSIGN'));
      await tester.pumpAndSettle();

      // Verify the size field now shows 'Free Size Only' profile options
      expect(find.text('Size (Unassigned Category)'), findsOneWidget);
      expect(find.text('Free Size'), findsWidgets);
    });

    testWidgets('Template / Family dialog isolates category sizes and allows profile config', (tester) async {
      tester.view.physicalSize = const Size(1366, 768);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Template / Family dialog
      final tmplBtn = find.text('Template / Family');
      expect(tmplBtn, findsOneWidget);
      await tester.tap(tmplBtn);
      await tester.pumpAndSettle();

      expect(find.text('Create Product Template & Variant Family'), findsOneWidget);

      // Select 'Pant' in Category dropdown
      final categoryDropdown = find.ancestor(
        of: find.text('Category / Item Group *'),
        matching: find.byType(DropdownButtonFormField<String>),
      );
      expect(categoryDropdown, findsOneWidget);

      await tester.tap(categoryDropdown);
      await tester.pumpAndSettle();

      final pantOption = find.widgetWithText(DropdownMenuItem<String>, 'Pant').last;
      await tester.ensureVisible(pantOption);
      await tester.tap(pantOption, warnIfMissed: false);
      await tester.pumpAndSettle();

      // Verify Sizes attribute section reflects Pant sizes
      expect(find.text('Sizes (Pant)'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '28 inch'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '32 inch'), findsOneWidget);
      expect(find.widgetWithText(FilterChip, '32B'), findsNothing);
      expect(find.widgetWithText(FilterChip, 'Small'), findsNothing);
      expect(find.widgetWithText(ActionChip, 'Add Size'), findsOneWidget);
    });
  });
}

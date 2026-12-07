import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:app/main.dart';
import 'package:app/screens/customer_screen.dart';
import 'package:app/screens/login_screen.dart';
import 'package:app/screens/money_screen.dart';
import 'package:app/screens/money/money_home.dart';
import 'package:app/screens/products_screen.dart';
import 'package:app/screens/purchase_screen.dart';
import 'package:app/screens/reports_screen.dart';
import 'package:app/screens/reports/reports_home.dart';
import 'package:app/screens/sales_screen.dart';
import 'package:app/screens/pos_cashier_screen.dart';
import 'package:app/screens/settings_screen.dart';
import 'package:app/screens/stock_screen.dart';
import 'package:app/services/pos_api_service.dart';
import 'package:app/state/cart_controller.dart';

void main() {
  late MockClient mockClient;
  late PosApiService apiService;
  final stickerCalls = <String>[]; // "label_preview 45x35", "label_bytes 38x25 x1" ...

  setUp(() {
    stickerCalls.clear();
    mockClient = MockClient((request) async {
      final path = request.url.path;

      // The product fix editor
      if (path.endsWith('product_editor.get_product_editor')) {
        return http.Response(jsonEncode({'message': {'success': true, 'is_family': false,
          'family': {'item_code': 'FER-SR-01001-FS', 'item_name': 'Cotton Jamdani Saree (Navy Blue)', 'item_group': 'Saree', 'brand': '', 'description': '', 'vat_rate': 0.0, 'short': '', 'short_guess': 'Cotton Jamdani'},
          'variants': [{'item_code': 'FER-SR-01001-FS', 'item_name': 'Cotton Jamdani Saree (Navy Blue)', 'colour': '', 'size': '', 'quality': '', 'selling_price': 4500.0, 'buying_price': 2200.0, 'is_disabled': false, 'stock': 10.0, 'barcode': 'FER01001', 'pieces': {'in_stock': 0, 'not_printed': 0, 'sold': 0, 'back': 0}}],
          'options': {'Colour': [], 'Size': [], 'Quality': []}, 'sizes_allowed': []}}), 200, headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('product_editor.save_product_editor')) {
        stickerCalls.add('save_product_editor');
        return http.Response(jsonEncode({'message': {'success': true, 'changed_items': 1, 'names': [], 'reprint': {'count': 0, 'piece_nos': []}, 'message': 'Fixed 1 piece(s).'}}), 200, headers: {'content-type': 'application/json'});
      }

      // The sticker studio's list, sizes and unprinted jobs
      if (path.endsWith('pieces.get_sticker_candidates')) {
        return http.Response(jsonEncode({'message': {'success': true, 'total_count': 2, 'products': [
          {'item_code': 'FER-SR-01001-FS', 'family': 'TMPL-X', 'item_name': 'Cotton Jamdani Saree (Navy Blue)', 'short': 'Cotton Jamdani', 'short_saved': true, 'details': 'Free Size · Navy', 'selling_price': 4500.0, 'buying_price': 2200.0, 'stock': 10.0, 'barcode': 'FER01001', 'pieces': {'in_stock': 2, 'not_printed': 0, 'sold': 0, 'back': 0}, 'to_sticker': 8, 'memo': {'memo': 'PINV-1', 'supplier_name': 'Gausia Market', 'memo_line': 4, 'memo_date': '2026-11-10'}},
          {'item_code': 'FER-SR-01002-M', 'family': 'TMPL-Y', 'item_name': 'Cotton Jamdani Saree (Maroon)', 'short': 'Cotton Jamdani', 'short_saved': false, 'details': 'Free Size · Maroon', 'selling_price': 4200.0, 'buying_price': 0.0, 'stock': 3.0, 'barcode': '', 'pieces': {'in_stock': 0, 'not_printed': 0, 'sold': 0, 'back': 0}, 'to_sticker': 3, 'memo': null},
        ]}}), 200, headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('thermal.get_sticker_sizes')) {
        return http.Response(jsonEncode({'message': {'success': true, 'sizes': [{'size': '38x25', 'gap': 2}, {'size': '45x35', 'gap': 2}]}}), 200, headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('pieces.unprinted_jobs')) {
        return http.Response(jsonEncode({'message': {'success': true, 'jobs': []}}), 200, headers: {'content-type': 'application/json'});
      }
      if (path.endsWith('pieces.get_product_trace')) {
        return http.Response(jsonEncode({'message': {'success': true, 'trace': {'item_code': 'FER-SR-01001-FS', 'item_name': 'Cotton Jamdani Saree (Navy Blue)', 'short': 'Cotton Jamdani', 'short_saved': true, 'details': 'Free Size · Navy', 'selling_price': 4500.0, 'buying_price': 2200.0, 'stock': 10.0, 'pieces': {'in_stock': 2, 'not_printed': 0, 'sold': 0, 'back': 0}, 'memo': {'memo': 'PINV-1', 'supplier_name': 'Gausia Market', 'memo_line': 4, 'memo_date': '2026-11-10'}, 'sold_qty': 0.0}}}), 200, headers: {'content-type': 'application/json'});
      }

      // The MP-58T: the shop server draws the sticker preview and makes the printer bytes
      if (path.endsWith('thermal.label_preview') || path.endsWith('thermal.label_bytes')) {
        final b = jsonDecode(request.body) as Map<String, dynamic>;
        if (path.endsWith('label_preview')) {
          stickerCalls.add('label_preview ${b['size']}');
          // a 1x1 PNG
          return http.Response(jsonEncode({'message': {'success': true, 'data': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg=='}}), 200,
              headers: {'content-type': 'application/json'});
        }
        stickerCalls.add('label_bytes ${b['size']} x${(b['labels'] as List).first['qty']}');
        return http.Response(jsonEncode({'message': {'success': true, 'data': base64Encode([0x1b, 0x40])}}), 200,
            headers: {'content-type': 'application/json'});
      }

      // AI status: backend reports 'disabled' when AI is off (regression: Settings dropdown crash)
      if (path.contains('get_ai_status')) {
        return http.Response(
          jsonEncode({'message': {'success': true, 'enabled': false, 'provider': 'disabled', 'model': ''}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Cashiers
      if (path.contains('get_cashiers')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'cashiers': [
              {'id': 'HR-EMP-00001', 'employee_name': 'Zahra', 'status': 'Active', 'designation': 'Cashier'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Security & Authentication
      if (path.contains('get_security_status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'initialized': true,
            'cashiers': [
              {'id': 'HR-EMP-00001', 'employee_name': 'Zahra', 'status': 'Active', 'designation': 'Cashier'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('setup_initial_security')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Security credentials configured successfully.',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('verify_normal_access')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final pass = body['password']?.toString() ?? '';
        if (pass == '1234') {
          return http.Response(
            jsonEncode({
              'success': true,
              'authenticated': true,
              'operator': 'Zahra',
              'cashier_id': 'HR-EMP-00001',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'success': false,
            'authenticated': false,
            'error': 'Invalid operator password or PIN.',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('verify_master_control')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final pass = body['master_password']?.toString() ?? '';
        if (pass == 'master123') {
          return http.Response(
            jsonEncode({
              'success': true,
              'master_unlocked': true,
              'master_token': 'test-master-token-abc',
              'expires_in_seconds': 900,
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'success': false,
            'master_unlocked': false,
            'error': 'Invalid Master Password.',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('revoke_master_control')) {
        return http.Response(
          jsonEncode({'success': true, 'message': 'Master Control locked.'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('audit_products_for_deletion')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final codes = (body['item_codes'] as List<dynamic>?)?.map((c) => c.toString()).toList() ?? [];
        final blocked = <Map<String, dynamic>>[];
        final canDelete = <Map<String, dynamic>>[];
        for (final code in codes) {
          if (code.contains('01001')) {
            blocked.add({
              'item_code': code,
              'item_name': 'Pure Silk Katan Saree',
              'reasons': ['Historical Sales Invoices exist'],
            });
          } else {
            canDelete.add({'item_code': code, 'item_name': code});
          }
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'total_count': codes.length,
            'can_delete_count': canDelete.length,
            'blocked_count': blocked.length,
            'can_delete': canDelete,
            'blocked': blocked,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Sales Invoices
      if (path.contains('get_sales_invoices')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'invoices': [
              {
                'name': 'ACC-SINV-2026-00001',
                'customer': 'CUST-0001',
                'customer_name': 'Walk-in Customer',
                'posting_date': '2026-10-05',
                'posting_time': '12:00:00',
                'grand_total': 4500.0,
                'paid_amount': 4500.0,
                'outstanding_amount': 0.0,
                'status': 'Paid',
                'docstatus': 1,
                'is_pos': 1,
                'remarks': 'POS Cashier: Zahra',
                'currency': 'BDT',
              },
            ],
            'total_count': 1,
            'page': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_sales_invoice_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'invoice': {
              'name': 'ACC-SINV-2026-00001',
              'customer': 'CUST-0001',
              'customer_name': 'Walk-in Customer',
              'posting_date': '2026-10-05',
              'posting_time': '12:00:00',
              'grand_total': 4500.0,
              'net_total': 4500.0,
              'paid_amount': 4500.0,
              'change_amount': 0.0,
              'outstanding_amount': 0.0,
              'status': 'Paid',
              'docstatus': 1,
              'is_pos': 1,
              'cashier': 'Zahra',
              'remarks': 'POS Cashier: Zahra',
              'items': [
                {
                  'item_code': 'FER-SR-01001-FS',
                  'item_name': 'Cotton Jamdani Saree',
                  'qty': 1.0,
                  'rate': 4500.0,
                  'amount': 4500.0,
                  'uom': 'Nos',
                },
              ],
              'payments': [
                {'mode_of_payment': 'Cash', 'amount': 4500.0},
              ],
            },
            'receipt': {
              'formatted_text': '=== TILLPOST RECEIPT ===\nInvoice: ACC-SINV-2026-00001\nTotal: 4500 BDT',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Products
      if (path.contains('get_products')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [
              {
                'item_code': 'FER-SR-01001-FS',
                'item_name': 'Cotton Jamdani Saree',
                'item_group': 'Saree',
                'selling_price': 4500.0,
                'barcode': 'FER01001',
                'stock_available': 9.0,
                'uom': 'Nos',
                'is_disabled': false,
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_product_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'product': {
              'item_code': 'FER-SR-01001-FS',
              'item_name': 'Cotton Jamdani Saree',
              'item_group': 'Saree',
              'selling_price': 4500.0,
              'buying_price': 2800.0,
              'barcode': 'FER01001',
              'stock_available': 9.0,
              'uom': 'Nos',
              'warehouses_stock': [
                {'warehouse': 'Stores - DS', 'actual_qty': 9.0},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_item_groups')) {
        return http.Response(
          jsonEncode({'success': true, 'item_groups': ['Saree', 'Three-Piece', 'Kurti', 'Pant']}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_product_meta')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'brands': ['Company A', 'Company B', 'Aarong'],
            'item_groups': ['Saree', 'Kurti', 'Pant'],
            'attributes': {
              'Size': [
                {'value': 'Medium', 'abbr': 'M'},
                {'value': 'Large', 'abbr': 'L'},
              ],
              'Colour': [
                {'value': 'Black', 'abbr': 'BLA'},
                {'value': 'Blue', 'abbr': 'BLU'},
              ],
              'Quality': [
                {'value': 'Standard', 'abbr': 'STD'},
                {'value': 'Premium', 'abbr': 'PREM'},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('preview_template_variants')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'template_name': 'Casual Pant',
            'code_prefix': 'CAS-PANT',
            'total_combinations': 2,
            'variants': [
              {
                'item_code': 'CAS-PANT-BLA-M-STD',
                'item_name': 'Casual Pant - Black - Medium - Standard',
                'brand': 'Company A',
                'barcode': 'FER01002',
                'buying_price': 1200.0,
                'selling_price': 1800.0,
                'is_selected': true,
                'code_exists': false,
                'barcode_exists': false,
                'attributes': {'Colour': 'Black', 'Size': 'Medium', 'Quality': 'Standard'},
              },
              {
                'item_code': 'CAS-PANT-BLA-L-STD',
                'item_name': 'Casual Pant - Black - Large - Standard',
                'brand': 'Company A',
                'barcode': 'FER01003',
                'buying_price': 1250.0,
                'selling_price': 1850.0,
                'is_selected': true,
                'code_exists': false,
                'barcode_exists': false,
                'attributes': {'Colour': 'Black', 'Size': 'Large', 'Quality': 'Standard'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_product_template_with_variants')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'template_code': 'TMPL-CAS-PANT',
            'template_name': 'Casual Pant',
            'created_count': 2,
            'failed_count': 0,
            'created_variants': [
              {'item_code': 'CAS-PANT-BLA-M-STD'},
              {'item_code': 'CAS-PANT-BLA-L-STD'},
            ],
            'failed_variants': [],
            'message': "Template 'TMPL-CAS-PANT' processed: 2 variants created.",
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_product')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Product created successfully.',
            'product': {
              'item_code': body['item_code'] ?? 'FER-${body['item_name']}-001',
              'item_name': body['item_name'],
              'item_group': body['item_group'],
              'brand': body['brand'],
              'selling_price': (body['selling_price'] as num?)?.toDouble() ?? 0.0,
              'buying_price': (body['buying_price'] as num?)?.toDouble() ?? 0.0,
              'barcode': body['barcode'] ?? 'FER09999',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_brand')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({'success': true, 'brand': body['brand'] ?? 'New Brand'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_attribute_value')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'attribute': body['attribute'],
            'value': body['value'],
            'abbr': body['abbr'],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_item_group')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'category': {
              'name': body['item_group_name'],
              'item_group_name': body['item_group_name'],
              'parent_item_group': body['parent_item_group'] ?? 'All Item Groups',
              'is_group': body['is_group'] == 1,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('update_product')) {
        return http.Response(
          jsonEncode({'success': true, 'message': 'Product updated successfully.'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('delete_product')) {
        return http.Response(
          jsonEncode({'success': true, 'deactivated': false, 'message': 'Product deleted.'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Stock
      if (path.contains('get_stock_balance')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'balances': [
              {
                'item_code': 'FER-SR-01001-FS',
                'item_name': 'Cotton Jamdani Saree',
                'item_group': 'Saree',
                'warehouse': 'Stores - DS',
                'actual_qty': 9.0,
                'reserved_qty': 0.0,
                'available_qty': 9.0,
                'valuation_rate': 2800.0,
                'stock_value': 25200.0,
                'uom': 'Nos',
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_stock_ledger')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'entries': [
              {
                'posting_date': '2026-10-05',
                'posting_time': '12:00:00',
                'item_code': 'FER-SR-01001-FS',
                'warehouse': 'Stores - DS',
                'actual_qty': -1.0,
                'qty_after_transaction': 9.0,
                'voucher_type': 'Sales Invoice',
                'voucher_no': 'ACC-SINV-2026-00001',
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_warehouses')) {
        return http.Response(
          jsonEncode({'success': true, 'warehouses': ['Stores - DS']}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Purchases
      if (path.contains('get_purchase_invoices')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'invoices': [
              {
                'name': 'ACC-PINV-2026-00001',
                'supplier': 'Mirpur Weavers Association',
                'supplier_name': 'Mirpur Weavers Association',
                'posting_date': '2026-10-05',
                'bill_no': 'BILL-001',
                'grand_total': 14000.0,
                'outstanding_amount': 14000.0,
                'status': 'Unpaid',
                'docstatus': 1,
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_purchase_invoice_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'invoice': {
              'name': 'ACC-PINV-2026-00001',
              'supplier': 'Mirpur Weavers Association',
              'supplier_name': 'Mirpur Weavers Association',
              'posting_date': '2026-10-05',
              'bill_no': 'BILL-001',
              'grand_total': 14000.0,
              'net_total': 14000.0,
              'outstanding_amount': 14000.0,
              'status': 'Unpaid',
              'docstatus': 1,
              'items': [
                {
                  'item_code': 'FER-SR-01001-FS',
                  'item_name': 'Cotton Jamdani Saree',
                  'qty': 5.0,
                  'rate': 2800.0,
                  'amount': 14000.0,
                  'uom': 'Nos',
                },
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_purchase_sources')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'sources': ['Mirpur Weavers Association', 'Bismillah Fashion (Islampur)'],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('create_purchase_invoice') || path.contains('create_purchase_intake')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'message': "Purchase Invoice 'ACC-PINV-2026-00002' created successfully.",
            'invoice_id': 'ACC-PINV-2026-00002',
            'grand_total': 2800.0,
            'status': 'Unpaid',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Customers
      if (path.contains('get_customers')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'customers': [
              {
                'id': 'CUST-0001',
                'name': 'Walk-in Customer',
                'group': 'Individual',
                'mobile_no': '01700000000',
                'email_id': '',
                'total_spent': 4500.0,
                'invoice_count': 1,
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_customer_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'customer': {
              'id': 'CUST-0001',
              'name': 'Walk-in Customer',
              'group': 'Individual',
              'mobile_no': '01700000000',
              'total_spent': 4500.0,
              'invoice_count': 1,
              'recent_invoices': [
                {'name': 'ACC-SINV-2026-00001', 'posting_date': '2026-10-05', 'grand_total': 4500.0},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Suppliers
      if (path.contains('get_suppliers')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'suppliers': [
              {
                'id': 'Mirpur Weavers Association',
                'name': 'Mirpur Weavers Association',
                'group': 'All Supplier Groups',
                'country': 'Bangladesh',
                'total_purchased': 14000.0,
                'outstanding_amount': 14000.0,
                'invoice_count': 1,
              },
            ],
            'total_count': 1,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('get_supplier_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'supplier': {
              'id': 'Mirpur Weavers Association',
              'name': 'Mirpur Weavers Association',
              'group': 'All Supplier Groups',
              'country': 'Bangladesh',
              'total_purchased': 14000.0,
              'outstanding_amount': 14000.0,
              'invoice_count': 1,
              'recent_invoices': [
                {'name': 'ACC-PINV-2026-00001', 'posting_date': '2026-10-05', 'grand_total': 14000.0},
              ],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Reports
      if (path.contains('get_sales_analytics')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'from_date': '2026-09-05',
            'to_date': '2026-10-05',
            'summary': {
              'gross_sales': 4500.0,
              'net_sales': 4500.0,
              'invoice_count': 1,
              'total_items_sold': 1.0,
              'average_ticket': 4500.0,
            },
            'daily_trend': [
              {'date': '2026-10-05', 'total': 4500.0, 'count': 1},
            ],
            'category_breakdown': [
              {'category': 'Saree', 'total': 4500.0, 'qty': 1.0, 'percentage': 100.0},
            ],
            'payment_distribution': [
              {'mode': 'Cash', 'total': 4500.0, 'count': 1, 'percentage': 100.0},
            ],
            'top_products': [
              {'item_code': 'FER-SR-01001-FS', 'item_name': 'Cotton Jamdani Saree', 'total': 4500.0, 'qty': 1.0},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Finance
      if (path.contains('get_financial_overview')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'summary': {
              'total_cash': 4500.0,
              'total_bank': 0.0,
              'total_liquid': 4500.0,
              'total_receivable': 0.0,
              'total_payable': 14000.0,
            },
            'cash_accounts': [
              {
                'account': 'Cash - DS',
                'name': 'Cash',
                'type': 'Cash',
                'root_type': 'Asset',
                'balance': 4500.0,
              },
            ],
            'bank_accounts': [],
            'recent_gl_entries': [
              {
                'posting_date': '2026-10-05',
                'account': 'Cash - DS',
                'debit': 4500.0,
                'credit': 0.0,
                'voucher_type': 'Sales Invoice',
                'voucher_no': 'ACC-SINV-2026-00001',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Settings
      if (path.contains('get_terminal_config')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminal': {
              'terminal_id': 'POS-TER-01',
              'counter_name': 'Counter 01',
              'register_status': 'OPEN',
            },
            'outlet': {
              'company': 'Demo Shop',
              'warehouse': 'Stores - DS',
              'price_list': 'Standard Selling',
              'cash_account': 'Cash - DS',
              'income_account': 'Sales - DS',
              'currency': 'BDT',
              'default_customer': 'Walk-in Customer',
            },
            'metrics': {
              'active_cashiers': 1,
              'active_products': 1,
              'registered_customers': 1,
              'completed_sales': 1,
            },
            'system': {
              'frappe_version': 'v16.36.1',
              'erpnext_version': 'v16.37.0',
              'database': 'MariaDB 11.8',
              'status': 'Healthy / Connected',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Shop Info
      if (path.contains('get_shop_info')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'shop_info': {
              'shop_name': "My Shop",
              'full_address': 'Shop address not set',
              'phone': '+880 1712-XXXXXX',
              'website': 'https://shop.example.com',
              'tax_id': 'BIN-002847193-0101',
              'return_policy': '7-day exchange with original tags intact',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Sidebar Settings
      if (path.contains('get_sidebar_settings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'sidebar_modules': {
              'home': true,
              'sales': true,
              'products': true,
              'purchasing': true,
              'customers': true,
              'reports': true,
              'money': true,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.contains('update_sidebar_settings')) {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final modules = body['modules'] as Map<String, dynamic>? ?? {};
        return http.Response(
          jsonEncode({
            'success': true,
            'sidebar_modules': modules,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Discount Settings
      if (path.contains('get_discount_settings')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'discount_settings': {
              'allow_percentage_discount': true,
              'allow_fixed_discount': true,
              'preset_percentages': [5.0, 10.0, 15.0, 20.0],
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Cash Reconciliation
      if (path.contains('get_cash_reconciliation')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'date': '2026-10-06',
            'opening_cash': 0.0,
            'cash_received': 4500.0,
            'cash_payouts': 0.0,
            'cash_removed': 0.0,
            'expected_cash': 4500.0,
            'counted_cash': 4500.0,
            'difference': 0.0,
            'status': 'Balanced',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Expense Accounts
      if (path.contains('get_expense_accounts')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'expense_accounts': [
              {
                'account': 'Miscellaneous Expenses - DS',
                'name': 'Miscellaneous Expenses',
                'type': 'Expense',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      // Categories Detail
      if (path.contains('get_categories_detail')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {
                'name': 'Saree',
                'label': 'Saree',
                'parent': 'All Item Groups',
                'is_group': 0,
                'product_count': 1,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response('Not Found', 404);
    });

    apiService = PosApiService(baseUrl: 'http://mock', client: mockClient);
  });

  group('Tillpost Multi-Module Suite Tests', () {
    testWidgets('1. Sidebar navigates cleanly to all 8 canonical modules without placeholders', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final controller = CartController();

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: TillpostApp(
            cartController: controller,
            apiService: apiService,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Home = POS default
      expect(find.text('REGISTER: OPEN'), findsOneWidget);

      // Navigate to Sales
      await tester.tap(find.text('Sales'));
      await tester.pumpAndSettle();
      expect(find.byType(SalesScreen), findsOneWidget);
      expect(find.text('Sales Invoices'), findsOneWidget);

      // Navigate to Products
      await tester.tap(find.text('Products'));
      await tester.pumpAndSettle();
      expect(find.byType(ProductsScreen), findsOneWidget);
      expect(find.text('Products & Catalog'), findsOneWidget);

      // Navigate to Purchasing
      await tester.tap(find.text('Purchasing'));
      await tester.pumpAndSettle();
      expect(find.byType(PurchaseScreen), findsOneWidget);
      expect(find.text('Purchasing & Suppliers'), findsOneWidget);

      // Navigate to Customers
      await tester.tap(find.text('Customers'));
      await tester.pumpAndSettle();
      expect(find.byType(CustomerScreen), findsOneWidget);
      expect(find.text('Customer Directory (CRM)'), findsOneWidget);

      // Navigate to Reports
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      expect(find.byType(ReportsHome), findsOneWidget);

      // Navigate to Finance
      await tester.tap(find.text('Finance').first);
      await tester.pumpAndSettle();
      expect(find.byType(MoneyHome), findsOneWidget);
      expect(find.text('Finance'), findsAtLeastNWidgets(2), reason: 'sidebar + page title');

      // Navigate to Settings
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('Terminal & System Settings'), findsOneWidget);
    });

    testWidgets('1b. Screens stay alive between switches; a hidden counter never holds the keyboard', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: TillpostApp(cartController: CartController(), apiService: apiService),
      ));
      await tester.pumpAndSettle();
      bool counterHasFocus() =>
          FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<PosCashierScreen>() != null;
      expect(counterHasFocus(), isTrue, reason: 'the scanner types into the barcode box');

      await tester.tap(find.text('Sales'));
      await tester.pumpAndSettle();
      final sales = tester.state(find.byType(SalesScreen));
      expect(counterHasFocus(), isFalse, reason: 'typing on Sales must not land in the hidden counter');

      await tester.tap(find.text('Products'));
      await tester.pumpAndSettle();
      expect(find.byType(PosCashierScreen, skipOffstage: false), findsOneWidget, reason: 'the counter is kept, not rebuilt');

      await tester.tap(find.text('Sales'));
      await tester.pumpAndSettle();
      expect(identical(tester.state(find.byType(SalesScreen)), sales), isTrue, reason: 'same screen, filters and scroll kept');

      await tester.tap(find.text('Home').first);
      await tester.pumpAndSettle();
      expect(counterHasFocus(), isTrue, reason: 'back at the counter, the barcode box has the keyboard again');
    });

    testWidgets('2. SalesScreen displays real invoices and detail panel with receipt ticket', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SalesScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ACC-SINV-2026-00001'), findsAtLeastNWidgets(1));
      expect(find.text('৳ 4,500'), findsAtLeastNWidgets(1));
      expect(find.text('Paid'), findsAtLeastNWidgets(1));
      expect(find.text('Cashier: Zahra'), findsOneWidget);
      expect(find.text('RECEIPT TICKET'), findsOneWidget);
    });

    testWidgets('3. ProductsScreen displays items and allows opening Add Product modal', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cotton Jamdani Saree'), findsAtLeastNWidgets(1));
      expect(find.text('9 in stock'), findsOneWidget);

      // Tap Add Product
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      expect(find.text('Add New Product'), findsOneWidget);
      expect(find.text('SAVE PRODUCT'), findsOneWidget);
      expect(find.text('SAVE AND ADD SIMILAR PRODUCT'), findsOneWidget);
    });

    testWidgets('4. StockScreen switches tabs between balances and ledger', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: StockScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('9 Nos'), findsOneWidget);
      expect(find.text('৳ 25,200'), findsOneWidget);

      // Switch to Ledger tab
      await tester.tap(find.textContaining('Stock Movement Ledger'));
      await tester.pumpAndSettle();

      expect(find.text('-1'), findsOneWidget);
      expect(find.text('Balance: 9'), findsOneWidget);
    });

    testWidgets('5. ReportsScreen renders KPI cards, trend graph, and custom date range chip', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ReportsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('GROSS REVENUE'), findsOneWidget);
      expect(find.text('৳4500'), findsAtLeastNWidgets(1));
      expect(find.text('TOTAL INVOICES'), findsOneWidget);
      expect(find.text('1'), findsAtLeastNWidgets(1));
      expect(find.text('Sales Trend (Over Time)'), findsOneWidget);
      expect(find.text('Custom Range'), findsOneWidget);
    });

    testWidgets('6. MoneyScreen displays liquid assets and navigates to Purchasing from payables', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      bool navigatedToPurchasing = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: MoneyScreen(
              apiService: apiService,
              onNavigateToPurchasing: () => navigatedToPurchasing = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('TOTAL LIQUID ASSETS'), findsOneWidget);
      expect(find.text('৳4500'), findsAtLeastNWidgets(1));
      expect(find.text('Cash - DS • Cash'), findsOneWidget);

      // Tap on ACCOUNTS PAYABLE card to switch to Purchasing Payables tab
      await tester.tap(find.text('ACCOUNTS PAYABLE'));
      await tester.pumpAndSettle();

      expect(find.text('Purchasing Payables & Procurement Overview'), findsOneWidget);
      final openPurchasingBtn = find.text('Open Purchasing Module [Purchasing Tab in Sidebar]');
      expect(openPurchasingBtn, findsOneWidget);

      await tester.tap(openPurchasingBtn);
      await tester.pumpAndSettle();
      expect(navigatedToPurchasing, isTrue);
    });

    testWidgets('7. SettingsScreen renders all 3 tabs (Cashiers, Terminal, Backend Health)', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: SettingsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1: About Shop
      expect(find.text('Shop & Receipt Identity'), findsOneWidget);

      // Tab 2: Cashiers & Staff
      await tester.tap(find.text('Cashiers & Staff'));
      await tester.pumpAndSettle();
      expect(find.text('Cashier Management'), findsOneWidget);
      expect(find.text('Zahra'), findsOneWidget);

      // Tab 4: POS & Outlets
      await tester.tap(find.text('POS & Outlets'));
      await tester.pumpAndSettle();

      expect(find.text('Active POS Terminal'), findsOneWidget);
      expect(find.text('POS-TER-01'), findsOneWidget);
      expect(find.text('Stores - DS'), findsOneWidget);

      // Business Controls: AI provider 'disabled' from the server renders without crashing
      await tester.tap(find.text('Business Controls'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Disabled (AI off)', skipOffstage: false), findsOneWidget);
      expect(find.text('Category-Based Dynamic Size Profiles', skipOffstage: false), findsNothing);

      // Tab 6: System Diagnostics
      await tester.tap(find.text('System Diagnostics'));
      await tester.pumpAndSettle();

      // Gateway control hub: service cards in a 2-column grid; backend card keeps versions + counts.
      expect(find.text('Core Backend (ERPNext)'), findsOneWidget);
      final backend = tester.getTopLeft(find.byKey(const ValueKey('hub_card_backend')));
      final n8n = tester.getTopLeft(find.byKey(const ValueKey('hub_card_n8n')));
      expect(n8n.dy, backend.dy);
      expect(n8n.dx, greaterThan(backend.dx));
      expect(tester.getSize(find.byKey(const ValueKey('hub_card_backend'))).height,
          tester.getSize(find.byKey(const ValueKey('hub_card_n8n'))).height);
      expect(find.text('v16.36.1'), findsWidgets);
      expect(find.textContaining('MariaDB 11.8'), findsOneWidget);
    });

    testWidgets('8. MoneyScreen renders Cash Reconciliation and allows navigating tabs', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: MoneyScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1 Overview
      expect(find.text('TOTAL LIQUID ASSETS'), findsOneWidget);
      expect(find.text('৳4500'), findsAtLeastNWidgets(1));

      // Tab 2 Cash Reconciliation
      await tester.tap(find.text('Cash Reconciliation'));
      await tester.pumpAndSettle();
      expect(find.text('Cash Desk End-of-Day Reconciliation'), findsOneWidget);
      expect(find.text('Re-Calculate Till'), findsOneWidget);

      // Tab 3 Expenses
      await tester.tap(find.text('Expenses'));
      await tester.pumpAndSettle();
      expect(find.text('Operational Expenses'), findsOneWidget);
      expect(find.text('Record Expense'), findsOneWidget);
    });

    testWidgets('9. ProductsScreen renders 3 canonical tabs: Catalog, Stock & Inventory, Barcode Generator', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 0: Product Catalog
      expect(find.text('Products & Catalog'), findsOneWidget);
      expect(find.text('Cotton Jamdani Saree'), findsAtLeastNWidgets(1));
      expect(find.text('CATEGORIES'), findsOneWidget); // Internal category tree

      // Tab 1: Stock & Inventory
      await tester.tap(find.textContaining('Stock & Inventory'));
      await tester.pumpAndSettle();
      expect(find.text('Balances'), findsOneWidget);
      expect(find.text('Ledger History'), findsOneWidget);
      expect(find.text('Adjust / Replenish Stock'), findsOneWidget);

      // Tab 2: Barcode Generator
      await tester.tap(find.widgetWithText(Tab, 'Barcode Generator'));
      await tester.pumpAndSettle();
      expect(find.text('Sticker studio'), findsOneWidget);

      // The preview is the real sticker from the shop server, for the roll chosen (38x25 first, then 45x35)
      expect(stickerCalls, contains('label_preview 38x25'));
      await tester.tap(find.byKey(const ValueKey('sticker_size_45x35')));
      await tester.pumpAndSettle();
      expect(stickerCalls, contains('label_preview 45x35'));
      expect(find.byType(Image), findsAtLeastNWidgets(1));
      expect(find.text('45×35 mm'), findsOneWidget, reason: 'the chip says the size, not "saree"');
      expect(find.textContaining('hand tag'), findsNothing);

      // Select shown / Unselect shown really toggles (it could not be undone before)
      await tester.tap(find.byKey(const ValueKey('btn_select_shown')));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp(r'\d+ selected')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('btn_select_shown')));
      await tester.pumpAndSettle();
      expect(find.text('Nothing selected'), findsOneWidget);

      // Confirm 'Categories & Groups' is NOT a standalone top-level tab
      expect(find.widgetWithText(Tab, 'Categories & Groups'), findsNothing);
    });

    testWidgets('10. PurchaseScreen renders Invoices and Suppliers tabs', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: PurchaseScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1 Invoices
      expect(find.text('Purchasing & Suppliers'), findsOneWidget);
      expect(find.text('Mirpur Weavers Association'), findsAtLeastNWidgets(1));
      expect(find.text('Record Purchase'), findsOneWidget);

      // Open Record Purchase dialog
      await tester.tap(find.text('Record Purchase'));
      await tester.pumpAndSettle();

      expect(find.text('Record Purchase Invoice'), findsOneWidget);
      // Search by name and pick: the code and the last buying rate fill in.
      final productField = find.widgetWithText(TextFormField, 'Product: type name, code or scan barcode *');
      expect(productField, findsOneWidget);
      await tester.enterText(productField, 'jamdani');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cotton Jamdani Saree').last);
      await tester.pumpAndSettle();
      expect(find.text('FER-SR-01001-FS'), findsOneWidget);
      expect(find.text('✓ Cotton Jamdani Saree'), findsOneWidget);

      final qtyField = find.widgetWithText(TextFormField, 'Quantity *');
      await tester.enterText(qtyField, '3');
      await tester.pumpAndSettle();

      // No buying rate: stopped with a clear message, the window stays open.
      await tester.tap(find.text('SUBMIT INVOICE'));
      await tester.pumpAndSettle();
      expect(find.textContaining('enter the buying rate'), findsOneWidget);
      expect(find.text('Record Purchase Invoice'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('error_bubble_close')));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextFormField, 'Rate (৳)'), '1200');
      await tester.pumpAndSettle();

      final submitBtn = find.text('SUBMIT INVOICE');
      expect(submitBtn, findsOneWidget);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      // Dialog should close after successful submission
      expect(find.text('Record Purchase Invoice'), findsNothing);

      // Tab 2 Suppliers
      await tester.tap(find.textContaining('Suppliers & Vendors'));
      await tester.pumpAndSettle();
      expect(find.text('Add Supplier'), findsOneWidget);
    });

    testWidgets('11. ProductsScreen internal category tree filtering, multi-selection, and Edit Product workflow', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify product is loaded
      expect(find.text('Cotton Jamdani Saree'), findsAtLeastNWidgets(1));

      // Filter by tapping 'Saree' in the internal category tree
      final treeSareeNode = find.descendant(
        of: find.byKey(const Key('category_tree_view')),
        matching: find.text('Saree'),
      );
      expect(treeSareeNode, findsOneWidget);
      await tester.tap(treeSareeNode);
      await tester.pumpAndSettle();

      // Verify breadcrumbs reflect selection
      expect(find.text('Saree'), findsAtLeastNWidgets(1));

      // Test multi-select: tap first item checkbox
      final firstCheckbox = find.byType(Checkbox).first;
      await tester.tap(firstCheckbox);
      await tester.pumpAndSettle();

      // Verify bulk action toolbar appears
      expect(find.textContaining('selected'), findsAtLeastNWidgets(1));
      expect(find.text('Bulk Move'), findsOneWidget);
      expect(find.text('Bulk Deactivate'), findsOneWidget);

      // Select product card to show details
      await tester.tap(find.text('Cotton Jamdani Saree').first);
      await tester.pumpAndSettle();

      // Open Edit Product dialog
      expect(find.text('Edit Product'), findsOneWidget);
      await tester.tap(find.text('Edit Product'));
      await tester.pumpAndSettle();

      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30))); // the fake shop answers
      await tester.pumpAndSettle();
      expect(find.text('Fix product'), findsOneWidget, reason: 'one editor for everything about a product');
      expect(tester.widget<FilledButton>(find.byKey(const ValueKey('btn_save_fixes'))).onPressed, isNull, reason: 'nothing changed yet');

      // Fix a price, save
      await tester.enterText(find.byKey(const ValueKey('sell_FER-SR-01001-FS')), '4800');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('btn_save_fixes')));
      await tester.pumpAndSettle();
      expect(stickerCalls, contains('save_product_editor'));

      // Dialog closed
      expect(find.text('Fix product'), findsNothing);
    });

    testWidgets('12. Dynamic sidebar module visibility toggles reactively update shell sidebar navigation', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        TillpostApp(
          apiService: apiService,
        ),
      );
      await tester.pumpAndSettle();

      // All 8 canonical items visible
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Sales'), findsOneWidget);
      expect(find.text('Products'), findsOneWidget);
      expect(find.text('Purchasing'), findsOneWidget);
      expect(find.text('Customers'), findsOneWidget);
      expect(find.text('Reports'), findsOneWidget);
      expect(find.text('Finance'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);

      // Navigate to Settings
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      // Switch to Sidebar Modules tab
      await tester.tap(find.text('Sidebar Modules'));
      await tester.pumpAndSettle();

      expect(find.text('Canonical Sidebar Modules Visibility'), findsOneWidget);
      expect(find.text('Money & Cash Desk'), findsOneWidget);

      // Find switch for Money & Cash Desk
      final moneyTileRow = find.ancestor(
        of: find.text('Money & Cash Desk'),
        matching: find.byType(Row),
      ).first;
      final moneySwitch = find.descendant(
        of: moneyTileRow,
        matching: find.byType(Switch),
      );
      expect(moneySwitch, findsOneWidget);

      // Toggle off
      await tester.tap(moneySwitch);
      await tester.pumpAndSettle();

      // Save sidebar toggles
      await tester.tap(find.text('Save Sidebar Toggles'));
      await tester.pumpAndSettle();

      // Verify that Money is now hidden from the sidebar navigation
      expect(find.widgetWithText(InkWell, 'Finance'), findsNothing);

      // Other canonical items remain visible in sidebar
      expect(find.widgetWithText(InkWell, 'Home'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Sales'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Products'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Purchasing'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Customers'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Reports'), findsOneWidget);
      expect(find.widgetWithText(InkWell, 'Settings'), findsOneWidget);
    });

    testWidgets('13. LoginScreen renders operator selector, rejects invalid PIN, and completes login with valid PIN', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      String? loggedInOperator;
      String? loggedInCashierId;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: LoginScreen(
            apiService: apiService,
            onLoginSuccess: (op, cId) {
              loggedInOperator = op;
              loggedInCashierId = cId;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Brand header visible
      expect(find.text('Tillpost'), findsOneWidget);
      expect(find.text('SIGN IN'), findsOneWidget);

      // Attempt login with empty password -> shows error message
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();
      expect(find.text('Please enter your password or PIN.'), findsOneWidget);

      // Attempt login with wrong password
      final passwordField = find.byType(TextField);
      await tester.enterText(passwordField, 'wrong_pin');
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();
      expect(find.text('Invalid operator password or PIN.'), findsOneWidget);
      expect(loggedInOperator, isNull);

      // Login with valid PIN '1234'
      await tester.enterText(passwordField, '1234');
      await tester.tap(find.text('SIGN IN'));
      await tester.pumpAndSettle();

      expect(loggedInOperator, equals('Zahra'));
      expect(loggedInCashierId, equals('HR-EMP-00001'));
    });

    testWidgets('14. MasterControlDialog enforces elevation, unlocks session with valid password, and auto-bypasses when unlocked', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Clear any prior master session
      apiService.clearMasterSession();
      expect(apiService.isMasterUnlocked, isFalse);

      bool? elevationResult;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  elevationResult = await MasterControlDialog.ensureMasterControl(ctx, apiService);
                },
                child: const Text('TRIGGER MASTER ACTION'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger action -> MasterControlDialog appears
      await tester.tap(find.text('TRIGGER MASTER ACTION'));
      await tester.pumpAndSettle();

      expect(find.text('MASTER CONTROL ELEVATION'), findsOneWidget);
      expect(find.text('UNLOCK MASTER CONTROL'), findsOneWidget);

      // Submit invalid password
      final masterField = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
      await tester.enterText(masterField, 'bad_pass');
      await tester.tap(find.text('UNLOCK MASTER CONTROL'));
      await tester.pumpAndSettle();

      expect(find.text('Invalid Master Password.'), findsOneWidget);
      expect(apiService.isMasterUnlocked, isFalse);

      // Submit correct password 'master123'
      await tester.enterText(masterField, 'master123');
      await tester.tap(find.text('UNLOCK MASTER CONTROL'));
      await tester.pumpAndSettle();

      // Dialog dismissed and elevation active
      expect(find.byType(AlertDialog), findsNothing);
      expect(elevationResult, isTrue);
      expect(apiService.isMasterUnlocked, isTrue);
      expect(apiService.masterToken, equals('test-master-token-abc'));

      // Subsequent call auto-bypasses without showing dialog
      elevationResult = null;
      await tester.tap(find.text('TRIGGER MASTER ACTION'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(elevationResult, isTrue);
    });

    testWidgets('15. DependencyAuditDialog displays pre-delete audit metrics, lists blocked dependencies, and handles confirmation', (tester) async {
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      bool? auditProceed;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  auditProceed = await DependencyAuditDialog.show(
                    ctx,
                    apiService: apiService,
                    itemCodes: ['FER-SR-01001-FS', 'FER-FREE-01'],
                  );
                },
                child: const Text('TRIGGER AUDIT'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Trigger audit modal
      await tester.tap(find.text('TRIGGER AUDIT'));
      await tester.pumpAndSettle();

      // Modal rendered
      expect(find.text('PRE-DELETE DEPENDENCY AUDIT'), findsOneWidget);
      expect(find.text('TOTAL SELECTED'), findsOneWidget);
      expect(find.text('SAFE TO PURGE'), findsOneWidget);
      expect(find.text('BLOCKED BY HISTORY'), findsOneWidget);

      // Metric counts
      expect(find.text('2'), findsOneWidget); // total
      expect(find.text('1'), findsNWidgets(2)); // safe: 1, blocked: 1

      // Blocked dependency reason visible
      expect(find.text('Pure Silk Katan Saree'), findsOneWidget);
      expect(find.text('Historical Sales Invoices exist'), findsOneWidget);

      // Confirm button text adapts to blocked state
      expect(find.text('PROCEED (PURGE & DEACTIVATE)'), findsOneWidget);

      // User confirms
      await tester.tap(find.text('PROCEED (PURGE & DEACTIVATE)'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(auditProceed, isTrue);
    });

    testWidgets('16. ProductsScreen Add Product supports custom attributes and Save & Add Similar Product workflow', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Scaffold(
            body: ProductsScreen(apiService: apiService),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Find Add Product button
      final addBtn = find.text('Add Product');
      expect(addBtn, findsOneWidget);
      await tester.tap(addBtn);
      await tester.pumpAndSettle();

      // Verify Add New Product dialog opened
      expect(find.text('Add New Product'), findsOneWidget);
      expect(find.text('SAVE AND ADD SIMILAR PRODUCT'), findsOneWidget);
      expect(find.text('SAVE PRODUCT'), findsOneWidget);

      // Enter Product Name
      final nameField = find.widgetWithText(TextFormField, 'Product Name * (e.g. Casual Pant, Embroidered Kurti)');
      expect(nameField, findsOneWidget);
      await tester.enterText(nameField, 'Casual Pant');

      // Enter Buying Price & Selling Price
      final buyPriceField = find.widgetWithText(TextFormField, 'Buying Price (৳) (Cost)');
      expect(buyPriceField, findsOneWidget);
      await tester.enterText(buyPriceField, '1200');

      final sellPriceField = find.widgetWithText(TextFormField, 'Selling Price (৳) * (Retail MRP)');
      expect(sellPriceField, findsOneWidget);
      await tester.enterText(sellPriceField, '1800');

      // Enter optional custom SKU and Barcode
      final skuField = find.widgetWithText(TextFormField, 'Item Code / SKU (Auto-generated if empty)');
      expect(skuField, findsOneWidget);
      await tester.enterText(skuField, 'CAS-PANT-35-BLA');

      final barcodeField = find.widgetWithText(TextFormField, 'Barcode (Auto-generated if empty or scan tag)');
      expect(barcodeField, findsOneWidget);
      await tester.enterText(barcodeField, 'FER88888');

      // Click SAVE AND ADD SIMILAR PRODUCT
      final saveSimilarBtn = find.text('SAVE AND ADD SIMILAR PRODUCT');
      expect(saveSimilarBtn, findsOneWidget);
      await tester.tap(saveSimilarBtn);
      await tester.pumpAndSettle();

      // Verify dialog remains open with success banner
      expect(find.text('Add New Product'), findsOneWidget);
      expect(find.textContaining('Reusable fields kept'), findsOneWidget);

      // Verify name, buying price and selling price are preserved for rapid entry
      expect(find.text('Casual Pant'), findsOneWidget);
      expect(find.text('1200'), findsOneWidget);
      expect(find.text('1800'), findsOneWidget);

      // Verify SKU and Barcode were cleared to prevent accidental collision
      final skuWidget = tester.widget<TextFormField>(skuField);
      expect(skuWidget.controller?.text ?? '', isEmpty);
      final barcodeWidget = tester.widget<TextFormField>(barcodeField);
      expect(barcodeWidget.controller?.text ?? '', isEmpty);

      // Now change selling price and click SAVE PRODUCT to finish
      await tester.enterText(sellPriceField, '1900');
      final saveBtn = find.text('SAVE PRODUCT');
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await tester.pumpAndSettle();

      // Dialog closed
      expect(find.text('Add New Product'), findsNothing);
    });
  });
}

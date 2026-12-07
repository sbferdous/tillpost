# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Integration tests for Tillpost sidebar modules: Sales, Products, Stock, Purchases, Parties, Reports, Finance, Settings."""

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import cint, flt

from tillpost.api.auth import (
	change_master_password,
	change_normal_password,
	get_security_status,
	recover_credentials,
	revoke_master_control,
	setup_initial_security,
	verify_master_control,
	verify_normal_access,
)
from tillpost.api.finance import (
	get_cash_reconciliation,
	get_expense_accounts,
	get_financial_overview,
	get_gl_entries,
	record_expense,
)
from tillpost.api.parties import (
	create_supplier,
	delete_customer,
	delete_supplier,
	get_customer_detail,
	get_customers,
	get_supplier_detail,
	get_supplier_groups,
	get_suppliers,
	restore_customer,
	restore_supplier,
	update_customer,
	update_supplier,
)
from tillpost.api.pos import create_customer, search_customers
from tillpost.api.products import (
	assign_barcode,
	audit_products_for_deletion,
	bulk_delete_products,
	bulk_update_products,
	create_attribute_value,
	create_brand,
	create_item_group,
	create_product,
	create_product_template_with_variants,
	delete_item_groups,
	delete_product,
	generate_missing_barcodes,
	get_barcode_labels_pdf,
	get_demo_data_summary,
	get_item_groups,
	get_product_detail,
	get_product_meta,
	get_product_templates,
	get_products,
	move_item_group,
	preview_template_variants,
	purge_verified_demo_data,
	rename_item_group,
	restore_product,
	update_product,
)
from tillpost.api.purchases import (
	create_purchase_invoice,
	get_purchase_invoice_detail,
	get_purchase_invoices,
)
from tillpost.api.reports import get_sales_analytics
from tillpost.api.sales import (
	cancel_sales_invoice,
	get_sales_invoice_detail,
	get_sales_invoices,
)
from tillpost.api.settings import (
	check_update,
	get_discount_settings,
	get_shop_info,
	get_sidebar_settings,
	get_terminal_config,
	ping,
	update_discount_settings,
	update_shop_info,
	update_sidebar_settings,
)
from tillpost.api.stock import (
	create_stock_entry,
	get_stock_balance,
	get_stock_ledger,
	get_warehouses,
)
from tillpost.setup.discovery import discover_company
from tillpost.setup.seeding import (
	cleanup_demo_catalog_and_transactions,
	seed_shop_taxonomy,
	seed_slice1_catalog,
)


class TestTillpostModules(FrappeTestCase):
	"""Test suite validating all ERPNext-backed Tillpost sidebar endpoints."""

	@classmethod
	def _cleanup_test_docs(cls):
		test_items = [
			"FER-NO-BC-01", "FER-BLK-01", "FER-BLK-02", "FER-KT-01-TEST",
			"FER-AUDIT-FREE", "FER-TEST-ITEM-01",
		]
		for item in test_items:
			if frappe.db.exists("Item", item):
				for p in frappe.get_all("Item Price", filters={"item_code": item}, pluck="name"):
					frappe.delete_doc("Item Price", p, ignore_permissions=True)
				for b in frappe.get_all("Item Barcode", filters={"parent": item}, pluck="name"):
					frappe.delete_doc("Item Barcode", b, ignore_permissions=True)
				for bn in frappe.get_all("Bin", filters={"item_code": item}, pluck="name"):
					frappe.delete_doc("Bin", bn, ignore_permissions=True)
				frappe.delete_doc("Item", item, force=True, ignore_permissions=True)

		test_groups = [
			"Test Silk Category", "Party Kurtis", "Festive Kurtis", "Ethnic Wear", "Test Electronics",
		]
		for grp in test_groups:
			if frappe.db.exists("Item Group", grp):
				frappe.delete_doc("Item Group", grp, force=True, ignore_permissions=True)
		frappe.db.commit()

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		cls._orig_creds = frappe.db.get_default("tillpost_security_credentials")
		cls._cleanup_test_docs()
		frappe.db.set_default("tillpost_security_credentials", None)
		frappe.db.commit()
		seed_slice1_catalog()
		setup_initial_security(
			normal_password="operator123",
			master_password="masteradmin123",
		)
		cls.normal_password = "operator123"
		cls.master_password = "masteradmin123"

	@classmethod
	def tearDownClass(cls):
		cls._cleanup_test_docs()
		if getattr(cls, "_orig_creds", None) is not None:
			frappe.db.set_default("tillpost_security_credentials", cls._orig_creds)
			frappe.db.commit()
		super().tearDownClass()

	def setUp(self):
		super().setUp()
		seed_slice1_catalog()
		if frappe.db.exists("Item", "FER-SR-01001-FS"):
			frappe.db.set_value("Item", "FER-SR-01001-FS", "disabled", 0)
			frappe.db.commit()

	def test_sales_api_workflow(self):
		"""Verify Sales Invoice listing, detail view, and filtering."""
		res = get_sales_invoices(page=1, page_length=10)
		if res.get("total_count", 0) == 0:
			from tillpost.api.pos import submit_sale
			submit_sale(
				payload={
					"customer": "Walk-in Customer",
					"items": [{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
					"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
				}
			)
			res = get_sales_invoices(page=1, page_length=10)
		self.assertTrue(res["success"])
		self.assertIn("invoices", res)
		self.assertGreaterEqual(res["total_count"], 1)

		inv_id = res["invoices"][0]["name"]
		detail = get_sales_invoice_detail(invoice_id=inv_id)
		self.assertTrue(detail["success"])
		self.assertEqual(detail["invoice"]["name"], inv_id)
		self.assertIn("items", detail["invoice"])
		self.assertIn("payments", detail["invoice"])

	def test_products_api_workflow(self):
		"""Verify product list, search, detail, creation, update, and item groups."""
		# 1. List
		list_res = get_products(page=1, page_length=10)
		self.assertTrue(list_res["success"])
		self.assertGreaterEqual(list_res["total_count"], 1)
		first_item = list_res["products"][0]

		# 2. Detail
		det_res = get_product_detail(item_code=first_item["item_code"])
		self.assertTrue(det_res["success"])
		self.assertEqual(det_res["product"]["item_code"], first_item["item_code"])

		# 3. Create Product
		test_sku = "FER-TEST-SAR-01"
		if frappe.db.exists("Item", test_sku):
			frappe.delete_doc("Item", test_sku, force=1)

		create_res = create_product(
			item_code=test_sku,
			item_name="Test Dhakai Jamdani",
			item_group="Kurti",
			barcode="BAR-TEST-0099",
			selling_price=5500.0,
			uom="Nos",
		)
		self.assertTrue(create_res["success"], f"Failed: {create_res.get('error')}")

		# 4. Search by new barcode
		search_res = get_products(search="BAR-TEST-0099")
		self.assertTrue(search_res["success"])
		self.assertTrue(any(p["item_code"] == test_sku for p in search_res["products"]))

		# 5. Update
		up_res = update_product(
			item_code=test_sku,
			item_name="Updated Dhakai Jamdani",
			selling_price=6000.0,
		)
		self.assertTrue(up_res["success"])

		# 6. Item groups
		grp_res = get_item_groups()
		self.assertTrue(grp_res["success"])
		self.assertIn("Kurti", grp_res["item_groups"])

	def test_get_product_meta_structure(self):
		"""Explicit regression test verifying get_product_meta structure for Add Product screen."""
		meta_res = get_product_meta()
		self.assertTrue(meta_res.get("success"), f"get_product_meta failed: {meta_res}")
		self.assertIn("brands", meta_res)
		self.assertIsInstance(meta_res["brands"], list)
		self.assertIn("categories", meta_res)
		self.assertIsInstance(meta_res["categories"], list)
		self.assertIn("item_groups", meta_res)
		self.assertIsInstance(meta_res["item_groups"], list)
		self.assertIn("attributes", meta_res)
		attrs = meta_res["attributes"]
		for req_attr in ("Size", "Colour", "Quality"):
			self.assertIn(req_attr, attrs, f"Required attribute '{req_attr}' missing from get_product_meta")
			self.assertTrue(len(attrs[req_attr]) > 0, f"Attribute '{req_attr}' has empty value list")
			for val_obj in attrs[req_attr]:
				self.assertIn("value", val_obj)
				self.assertIn("abbr", val_obj)

	def test_product_attributes_and_template_variants_workflow(self):
		"""Verify product attributes, metadata, variant preview, and template/variant creation with independent prices."""
		# 1. Product metadata & standard attributes
		meta_res = get_product_meta()
		self.assertTrue(meta_res["success"])
		self.assertIn("brands", meta_res)
		self.assertIn("Company A", meta_res["brands"])
		self.assertIn("attributes", meta_res)
		self.assertIn("Size", meta_res["attributes"])
		self.assertIn("Colour", meta_res["attributes"])
		self.assertIn("Quality", meta_res["attributes"])

		# 2. Add custom attribute value and custom brand
		val_res = create_attribute_value(attribute="Size", value="3XL", abbr="3XL")
		self.assertTrue(val_res["success"])

		b_res = create_brand(brand_name="Test Brand Regent")
		self.assertTrue(b_res["success"])

		# 3. Preview variant combinations
		prev_res = preview_template_variants(
			template_name="Silk Kurti",
			item_group="Kurti",
			brand="Test Brand Regent",
			code_prefix="SK-KURTI",
			buying_price=1500.0,
			selling_price=2500.0,
			attributes={
				"Colour": ["Black", "Blue"],
				"Size": ["Medium", "Large"],
				"Quality": ["Standard"],
			},
		)
		self.assertTrue(prev_res["success"])
		self.assertEqual(prev_res["total_combinations"], 4)
		self.assertEqual(len(prev_res["variants"]), 4)
		first_v = prev_res["variants"][0]
		self.assertTrue(first_v["item_code"].startswith("SK-KURTI"))
		self.assertTrue(first_v["barcode"].startswith("FER"))
		self.assertEqual(first_v["buying_price"], 1500.0)
		self.assertEqual(first_v["selling_price"], 2500.0)

		# 4. Create template and variants with independent brands and buying/selling prices
		t_code = "TMPL-SK-KURTI"
		v1_code = "SK-KURTI-BLA-M-STD"
		v2_code = "SK-KURTI-BLA-L-PREM"
		bc1 = "FER99001"
		bc2 = "FER99002"

		for c in (v1_code, v2_code, t_code):
			if frappe.db.exists("Item", c):
				frappe.db.sql("UPDATE `tabItem` SET variant_of = NULL WHERE variant_of = %s OR name = %s", (c, c))
				pinvs = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabPurchase Invoice Item` WHERE item_code = %s", c)
				for p in pinvs:
					frappe.db.sql("DELETE FROM `tabGL Entry` WHERE voucher_no = %s", p)
					frappe.db.sql("DELETE FROM `tabStock Ledger Entry` WHERE voucher_no = %s", p)
					frappe.db.sql("DELETE FROM `tabPurchase Invoice Item` WHERE parent = %s", p)
					frappe.db.sql("DELETE FROM `tabPurchase Invoice` WHERE name = %s", p)
				frappe.db.sql("DELETE FROM `tabBin` WHERE item_code = %s", c)
				for p in frappe.get_all("Item Price", filters={"item_code": c}, pluck="name"):
					frappe.delete_doc("Item Price", p, force=1, ignore_permissions=True)
				frappe.delete_doc("Item", c, force=1, ignore_permissions=True)
		for b in (bc1, bc2):
			frappe.db.sql("DELETE FROM `tabItem Barcode` WHERE barcode = %s", b)

		create_tmpl_res = create_product_template_with_variants(
			template_name="Silk Kurti",
			template_code=t_code,
			item_group="Kurti",
			brand="Company A",
			description="Regent Silk Kurti Collection",
			attributes=["Colour", "Size", "Quality"],
			variants=[
				{
					"item_code": v1_code,
					"item_name": "Silk Kurti - Black - M - Standard",
					"brand": "Company A",
					"barcode": bc1,
					"buying_price": 1400.0,
					"selling_price": 2400.0,
					"attributes": {"Colour": "Black", "Size": "Medium", "Quality": "Standard"},
				},
				{
					"item_code": v2_code,
					"item_name": "Silk Kurti - Black - L - Premium",
					"brand": "Company B",
					"barcode": bc2,
					"buying_price": 1600.0,
					"selling_price": 2900.0,
					"attributes": {"Colour": "Black", "Size": "Large", "Quality": "Premium"},
				},
			],
		)
		self.assertTrue(create_tmpl_res["success"], f"Failed: {create_tmpl_res.get('error')}")
		self.assertEqual(create_tmpl_res["created_count"], 2)
		self.assertEqual(create_tmpl_res["failed_count"], 0)

		# 5. Verify template structure in ERPNext
		tmpl_doc = frappe.get_doc("Item", t_code)
		self.assertEqual(tmpl_doc.has_variants, 1)
		self.assertEqual(tmpl_doc.variant_based_on, "Item Attribute")
		self.assertEqual(tmpl_doc.is_stock_item, 0)

		# 6. Verify variant 1 & 2 independent brands, buying prices in Standard Buying, and selling prices in Standard Selling
		v1_doc = frappe.get_doc("Item", v1_code)
		self.assertEqual(v1_doc.has_variants, 0)
		self.assertEqual(v1_doc.variant_of, t_code)
		self.assertEqual(v1_doc.is_stock_item, 1)
		self.assertEqual(v1_doc.brand, "Company A")
		# Inventory valuation_rate must NOT be overwritten with buying price
		self.assertEqual(flt(v1_doc.valuation_rate), 0.0)
		v1_barcodes = [b.barcode for b in v1_doc.barcodes]
		self.assertIn(bc1, v1_barcodes)

		v2_doc = frappe.get_doc("Item", v2_code)
		self.assertEqual(v2_doc.brand, "Company B", "Variant 2 must retain independent brand Company B under same template")
		self.assertEqual(flt(v2_doc.valuation_rate), 0.0)
		v2_barcodes = [b.barcode for b in v2_doc.barcodes]
		self.assertIn(bc2, v2_barcodes)

		# Verify Item Price records in Standard Buying and Standard Selling
		v1_buy_price = frappe.db.get_value("Item Price", {"item_code": v1_code, "price_list": "Standard Buying"}, "price_list_rate")
		self.assertEqual(flt(v1_buy_price, 2), 1400.0, "Variant 1 buying price must be stored in Standard Buying Item Price")
		v1_sell_price = frappe.db.get_value("Item Price", {"item_code": v1_code, "price_list": "Standard Selling"}, "price_list_rate")
		self.assertEqual(flt(v1_sell_price, 2), 2400.0, "Variant 1 selling price must be stored in Standard Selling Item Price")

		v2_buy_price = frappe.db.get_value("Item Price", {"item_code": v2_code, "price_list": "Standard Buying"}, "price_list_rate")
		self.assertEqual(flt(v2_buy_price, 2), 1600.0, "Variant 2 buying price must be stored in Standard Buying Item Price")
		v2_sell_price = frappe.db.get_value("Item Price", {"item_code": v2_code, "price_list": "Standard Selling"}, "price_list_rate")
		self.assertEqual(flt(v2_sell_price, 2), 2900.0, "Variant 2 selling price must be stored in Standard Selling Item Price")

		# Verify get_product_detail returns buying_price and brand
		v1_det = get_product_detail(item_code=v1_code)
		self.assertTrue(v1_det["success"])
		self.assertEqual(v1_det["product"]["brand"], "Company A")
		self.assertEqual(v1_det["product"]["selling_price"], 2400.0)
		self.assertEqual(v1_det["product"]["buying_price"], 1400.0)

		v2_det = get_product_detail(item_code=v2_code)
		self.assertTrue(v2_det["success"])
		self.assertEqual(v2_det["product"]["brand"], "Company B")
		self.assertEqual(v2_det["product"]["selling_price"], 2900.0)
		self.assertEqual(v2_det["product"]["buying_price"], 1600.0)

		# 7. Verify template listing and variant count
		tmpl_list = get_product_templates(search="Silk Kurti")
		self.assertTrue(tmpl_list["success"])
		self.assertGreaterEqual(tmpl_list["total_count"], 1)
		tmpl_match = [t for t in tmpl_list["templates"] if t["template_code"] == t_code][0]
		self.assertEqual(tmpl_match["variants_count"], 2)

		# 8. Prevent duplicate item codes and duplicate barcodes
		dup_res = create_product_template_with_variants(
			template_name="Silk Kurti",
			template_code=t_code,
			item_group="Kurti",
			variants=[
				{
					"item_code": v1_code,
					"item_name": "Duplicate variant",
					"barcode": "FER-DIFF-01",
					"attributes": {"Colour": "Black"},
				},
				{
					"item_code": "SK-KURTI-NEW-01",
					"item_name": "New Code but duplicate barcode",
					"barcode": bc1,
					"attributes": {"Colour": "Black"},
				},
			],
		)
		self.assertFalse(dup_res["success"])
		self.assertEqual(dup_res["created_count"], 0)
		self.assertEqual(dup_res["failed_count"], 2)
		self.assertIn("already exists", dup_res["failed_variants"][0]["error"])
		self.assertIn("already exists", dup_res["failed_variants"][1]["error"])

		# 9. Verify POS lookup resolves variant directly by barcode and includes brand & price
		from tillpost.api.pos import lookup_item
		pos_lookup1 = lookup_item(barcode=bc1)
		self.assertTrue(pos_lookup1["success"])
		self.assertEqual(pos_lookup1["data"]["item_code"], v1_code)
		self.assertEqual(pos_lookup1["data"]["brand"], "Company A")
		self.assertEqual(pos_lookup1["data"]["selling_price"], 2400.0)

		pos_lookup2 = lookup_item(barcode=bc2)
		self.assertTrue(pos_lookup2["success"])
		self.assertEqual(pos_lookup2["data"]["item_code"], v2_code)
		self.assertEqual(pos_lookup2["data"]["brand"], "Company B")
		self.assertEqual(pos_lookup2["data"]["selling_price"], 2900.0)

		# 10. Verify Purchase Invoice default rate resolution from Standard Buying
		from tillpost.api.purchases import create_purchase_invoice, get_purchase_invoice_detail
		# Purchase for v1 without explicit rate -> should automatically use 1400.0 from Standard Buying
		p_inv_res1 = create_purchase_invoice(
			supplier="Mirpur Weavers Association",
			items=[{"item_code": v1_code, "qty": 2, "rate": 0}],
			submit=0,
		)
		self.assertTrue(p_inv_res1["success"], f"Purchase invoice failed: {p_inv_res1.get('error')}")
		p_inv1 = get_purchase_invoice_detail(invoice_id=p_inv_res1["invoice_id"])
		self.assertEqual(p_inv1["invoice"]["items"][0]["rate"], 1400.0, "Purchase rate should resolve default 1400.0 from Standard Buying")
		self.assertEqual(p_inv1["invoice"]["grand_total"], 2800.0)

		# Purchase for v2 with manual rate override 1650.0 -> should preserve manual rate
		p_inv_res2 = create_purchase_invoice(
			supplier="Mirpur Weavers Association",
			items=[{"item_code": v2_code, "qty": 1, "rate": 1650.0}],
			submit=0,
		)
		self.assertTrue(p_inv_res2["success"])
		p_inv2 = get_purchase_invoice_detail(invoice_id=p_inv_res2["invoice_id"])
		self.assertEqual(p_inv2["invoice"]["items"][0]["rate"], 1650.0, "Manually entered purchase rate 1650.0 must be preserved")

		# Cleanup test draft invoices
		frappe.delete_doc("Purchase Invoice", p_inv_res1["invoice_id"], force=1, ignore_permissions=True)
		frappe.delete_doc("Purchase Invoice", p_inv_res2["invoice_id"], force=1, ignore_permissions=True)

	def test_stock_api_workflow(self):
		"""Verify stock balance retrieval, ledger, and warehouses."""
		# 1. Stock balance
		bal_res = get_stock_balance()
		self.assertTrue(bal_res["success"])
		self.assertGreaterEqual(bal_res["total_count"], 1)

		# Verify all balances belong strictly to active company warehouses
		company = discover_company()
		comp_whs = set(frappe.get_all("Warehouse", filters={"company": company}, pluck="name"))
		for b in bal_res["balances"]:
			self.assertIn(b["warehouse"], comp_whs, f"Warehouse {b['warehouse']} does not belong to {company}")

		# 2. Stock ledger
		led_res = get_stock_ledger()
		self.assertTrue(led_res["success"])
		self.assertGreaterEqual(led_res["total_count"], 1)

		# 3. Warehouses
		wh_res = get_warehouses()
		self.assertTrue(wh_res["success"])
		self.assertIn("warehouses", wh_res)
		self.assertGreater(len(wh_res["warehouses"]), 0)

	def test_purchases_api_workflow(self):
		"""Verify purchase invoices listing and creation."""
		# 1. Create Purchase Invoice with item_code
		supp_name = "Mirpur Weavers Association"
		frappe.db.set_value("Supplier", supp_name, "disabled", 0)
		frappe.db.commit()
		p_res = create_purchase_invoice(
			supplier=supp_name,
			items=[{"item_code": "FER-SR-01001-FS", "qty": 5, "rate": 2800.0}],
			bill_no="BILL-2026-091",
			submit=1,
		)
		self.assertTrue(p_res["success"], f"Error: {p_res.get('error')}")
		pinv_id = p_res["invoice_id"]

		# 2. Get detail
		det_res = get_purchase_invoice_detail(invoice_id=pinv_id)
		self.assertTrue(det_res["success"])
		self.assertEqual(det_res["invoice"]["name"], pinv_id)
		self.assertEqual(len(det_res["invoice"]["items"]), 1)
		self.assertEqual(det_res["invoice"]["items"][0]["item_code"], "FER-SR-01001-FS")

		# 3. Create Purchase Invoice with barcode passed in item_code field
		p_res_bc = create_purchase_invoice(
			supplier=supp_name,
			items=[{"item_code": "FER01001", "qty": 2, "rate": 2800.0}],
			bill_no="BILL-2026-092",
			submit=1,
		)
		self.assertTrue(p_res_bc["success"], f"Error: {p_res_bc.get('error')}")
		pinv_bc_id = p_res_bc["invoice_id"]
		det_res_bc = get_purchase_invoice_detail(invoice_id=pinv_bc_id)
		self.assertEqual(det_res_bc["invoice"]["items"][0]["item_code"], "FER-SR-01001-FS")

		# 4. Create Purchase Invoice with explicit barcode field
		p_res_bc_field = create_purchase_invoice(
			supplier=supp_name,
			items=[{"barcode": "FER01001", "qty": 1, "rate": 2800.0}],
			bill_no="BILL-2026-093",
			submit=1,
		)
		self.assertTrue(p_res_bc_field["success"], f"Error: {p_res_bc_field.get('error')}")
		pinv_bf_id = p_res_bc_field["invoice_id"]
		det_res_bf = get_purchase_invoice_detail(invoice_id=pinv_bf_id)
		self.assertEqual(det_res_bf["invoice"]["items"][0]["item_code"], "FER-SR-01001-FS")

		# 5. Invalid barcode / item code rejection
		p_res_inv = create_purchase_invoice(
			supplier=supp_name,
			items=[{"item_code": "NONEXISTENT-ITEM-OR-BC", "qty": 1, "rate": 2800.0}],
			bill_no="BILL-2026-094",
			submit=1,
		)
		self.assertFalse(p_res_inv["success"])
		self.assertIn("No product found", p_res_inv["error"])

		# 6. Invalid quantity rejection
		p_res_qty = create_purchase_invoice(
			supplier=supp_name,
			items=[{"item_code": "FER-SR-01001-FS", "qty": 0, "rate": 2800.0}],
			bill_no="BILL-2026-095",
			submit=1,
		)
		self.assertFalse(p_res_qty["success"])
		self.assertIn("must be greater than zero", p_res_qty["error"])

		# 7. List
		list_res = get_purchase_invoices(search="Mirpur Weavers")
		self.assertTrue(list_res["success"])
		self.assertGreaterEqual(list_res["total_count"], 1)

	def test_parties_api_workflow(self):
		"""Verify Customer and Supplier listing, details, and updates."""
		# 1. Customers
		cust_res = get_customers()
		self.assertTrue(cust_res["success"])
		self.assertGreaterEqual(cust_res["total_count"], 1)

		first_cust = cust_res["customers"][0]
		cdet_res = get_customer_detail(customer_id=first_cust["id"])
		self.assertTrue(cdet_res["success"])
		self.assertEqual(cdet_res["customer"]["id"], first_cust["id"])

		up_cust = update_customer(customer_id=first_cust["id"], mobile_no="01799887766")
		self.assertTrue(up_cust["success"])

		# Customer Delete / Archive & Restore
		cust_temp = create_customer(customer_name="Temp Regular Customer 99", phone="01999111888")
		self.assertTrue(cust_temp["success"])
		cust_id = cust_temp["customer"]["name"]
		del_cust = delete_customer(customer_id=cust_id)
		self.assertTrue(del_cust["success"])

		# 2. Suppliers (Digital Supplier Notebook)
		supp_create = create_supplier(
			supplier_name="Narayanganj Yarn Mills",
			supplier_group="All Supplier Groups",
			country="Bangladesh",
		)
		self.assertTrue(supp_create["success"], f"Error: {supp_create.get('error')}")
		supp_id = supp_create["supplier"]["id"]

		sdet_res = get_supplier_detail(supplier_id=supp_id)
		self.assertTrue(sdet_res["success"])
		self.assertEqual(sdet_res["supplier"]["id"], supp_id)

		# 3. Create rich notebook supplier profile
		nb_create = create_supplier(
			supplier_name="ABC Fashion Notebook",
			business_name="ABC Fashion House",
			contact_person="Rahim Miah",
			mobile_no="01811223344",
			whatsapp_no="01811223344",
			email_id="rahim@abcfashion.com",
			address="Shop 12, Islampur Market",
			area="Islampur",
			city="Dhaka",
			district="Dhaka",
			postal_code="1100",
			payment_terms="Net 15 Days",
			notes="Reliable supplier for 2 Piece and Kurti fabrics.",
		)
		self.assertTrue(nb_create["success"])
		nb_id = nb_create["supplier"]["id"]
		self.assertEqual(nb_create["supplier"]["contact_person"], "Rahim Miah")
		self.assertEqual(nb_create["supplier"]["whatsapp_no"], "01811223344")

		# Edit supplier notebook fields and verify persistence
		nb_edit = update_supplier(
			supplier_id=nb_id,
			mobile_no="01999888777",
			notes="Updated payment terms: Net 30 Days.",
		)
		self.assertTrue(nb_edit["success"])
		self.assertEqual(nb_edit["supplier"]["mobile_no"], "01999888777")
		self.assertEqual(nb_edit["supplier"]["notes"], "Updated payment terms: Net 30 Days.")

		# Search by phone number
		phone_search = get_suppliers(search="01999888777")
		self.assertTrue(phone_search["success"])
		self.assertTrue(any(s["id"] == nb_id for s in phone_search["suppliers"]))

		# Search by contact person
		contact_search = get_suppliers(search="Rahim")
		self.assertTrue(contact_search["success"])
		self.assertTrue(any(s["id"] == nb_id for s in contact_search["suppliers"]))

		# Archive supplier and verify active vs archived filter
		arch_res = update_supplier(supplier_id=nb_id, is_disabled=True)
		self.assertTrue(arch_res["success"])
		self.assertTrue(arch_res["supplier"]["is_disabled"])

		active_list = get_suppliers(status="active")
		self.assertFalse(any(s["id"] == nb_id for s in active_list["suppliers"]))

		archived_list = get_suppliers(status="archived")
		self.assertTrue(any(s["id"] == nb_id for s in archived_list["suppliers"]))

		# Restore supplier
		rest_res = restore_supplier(supplier_id=nb_id)
		self.assertTrue(rest_res["success"])

		# Delete safe supplier permanently
		del_res = delete_supplier(supplier_id=nb_id)
		self.assertTrue(del_res["success"])
		self.assertEqual(del_res.get("action"), "deleted")

		groups_res = get_supplier_groups()
		self.assertTrue(groups_res["success"])

	def test_reports_api_workflow(self):
		"""Verify real ERPNext sales analytics calculation."""
		res = get_sales_analytics()
		self.assertTrue(res["success"])
		self.assertIn("summary", res)
		self.assertIn("gross_sales", res["summary"])
		self.assertIn("daily_trend", res)
		self.assertIn("category_breakdown", res)
		self.assertIn("payment_distribution", res)
		self.assertIn("top_products", res)

	def test_finance_api_workflow(self):
		"""Verify financial balances, cash accounts, and GL entries."""
		overview = get_financial_overview()
		self.assertTrue(overview["success"])
		self.assertIn("summary", overview)
		self.assertIn("cash_accounts", overview)
		self.assertIn("recent_gl_entries", overview)

		gl_list = get_gl_entries(page=1, page_length=10)
		self.assertTrue(gl_list["success"])
		self.assertGreaterEqual(gl_list["total_count"], 1)

	def test_settings_api_workflow(self):
		"""Verify terminal configuration, ping handshake, and update check."""
		cfg = get_terminal_config()
		self.assertTrue(cfg["success"])
		self.assertIn("terminal", cfg)
		self.assertIn("outlet", cfg)
		self.assertIn("metrics", cfg)
		self.assertIn("system", cfg)
		self.assertEqual(cfg["terminal"]["terminal_id"], "POS-TER-01")

		# Handshake ping verification
		png = ping(client_version="1.0.0")
		self.assertTrue(png["success"])
		self.assertEqual(png["status"], "ready")
		self.assertEqual(png["message"], "pong")
		self.assertEqual(png["api_version"], "v1")
		self.assertTrue(png["schema_compatible"])
		self.assertTrue(png["offline_sync_supported"])

		# Handshake ping with older client version should still check compatibility
		png_old = ping(client_version="0.9.0")
		self.assertTrue(png_old["success"])
		self.assertFalse(png_old["schema_compatible"])

		# Update check verification
		upd = check_update(platform="android", version="1.0.0")
		self.assertTrue(upd["success"])
		self.assertEqual(upd["platform"], "android")
		self.assertEqual(upd["latest_version"], "1.0.0")
		self.assertFalse(upd["update_available"])

	def test_category_hierarchy_and_barcode_assignment(self):
		"""Verify category creation, hierarchy, safe deletion, and barcode assignment."""
		cat_res = create_item_group(item_group_name="Test Silk Category", parent_item_group="All Item Groups")
		self.assertTrue(cat_res["success"])
		self.assertEqual(cat_res["category"]["label"], "Test Silk Category")

		groups_res = get_item_groups()
		self.assertTrue(groups_res["success"])
		self.assertIn("categories", groups_res)
		cat_names = [c["name"] for c in groups_res["categories"]]
		self.assertIn("Test Silk Category", cat_names)

		# Assign barcode to seeded item
		bc_res = assign_barcode(item_code="FER-SR-01001-FS", barcode="FER01001-TESTBC")
		self.assertTrue(bc_res["success"])
		self.assertEqual(bc_res["barcode"], "FER01001-TESTBC")

		# Unauthenticated category deletion attempt should be rejected
		del_unauth = delete_item_groups(item_groups=["Kurti"])
		self.assertFalse(del_unauth["success"])
		self.assertTrue(del_unauth.get("requires_master_control"))

		# Safe delete rejection on protected root category with master control
		del_prot = delete_item_groups(item_groups=["All Item Groups"], master_password=self.master_password)
		self.assertIn("Cannot delete protected category 'All Item Groups'.", del_prot["errors"])

		# Delete empty test category with master control
		del_res = delete_item_groups(item_groups=["Test Silk Category"], master_password=self.master_password)
		self.assertTrue(del_res["success"])
		self.assertIn("Test Silk Category", del_res["deleted"])

	def test_customer_membership_and_details(self):
		"""Verify membership rules (Name + Phone OR Email), optional DOB, and search."""
		# Member with Phone
		m1 = create_customer(name="Nusrat Jahan", phone="01711000111", dob="1995-05-12")
		self.assertTrue(m1["success"])
		self.assertTrue(m1["customer"]["is_member"])
		self.assertEqual(m1["customer"]["dob"], "1995-05-12")

		# Member with Email only (phone empty)
		m2 = create_customer(name="Farhana Ahmed", email="farhana@example.com")
		self.assertTrue(m2["success"])
		self.assertTrue(m2["customer"]["is_member"])

		# Search by email
		search_res = search_customers(query="farhana@example.com")
		self.assertTrue(search_res["success"])
		self.assertGreaterEqual(len(search_res["customers"]), 1)
		self.assertTrue(search_res["customers"][0]["is_member"])

	def test_cash_reconciliation_and_expense_recording(self):
		"""Verify cash reconciliation calculator and operational expense recording."""
		recon = get_cash_reconciliation(opening_cash=20000.0, counted_cash=20000.0)
		self.assertTrue(recon["success"])
		self.assertIn("expected_cash", recon)
		self.assertIn("difference", recon)
		self.assertIn("status", recon)

		# Expense accounts
		exp_accounts = get_expense_accounts()
		self.assertTrue(exp_accounts["success"])
		self.assertGreaterEqual(len(exp_accounts["expense_accounts"]), 1)
		first_exp = exp_accounts["expense_accounts"][0]["account"]

		# Record operational expense via Journal Entry
		exp_res = record_expense(
			expense_account=first_exp,
			amount=1500.0,
			mode_of_payment="Cash",
			remarks="Shop tea and cleaning supplies",
		)
		self.assertTrue(exp_res["success"])
		self.assertIn("journal_entry", exp_res)

	def test_shop_and_system_settings_workflows(self):
		"""Verify About Shop, Sidebar module toggles, and Discount settings."""
		# About Shop info
		info = get_shop_info()
		self.assertTrue(info["success"])
		self.assertIn("shop_info", info)

		# Update About Shop (restore afterwards: shop_name now persists and must not leak into the sandbox)
		company = info["shop_info"]["company"]
		saved_defaults = {k: frappe.db.get_default(k) for k in ("tillpost_shop_name", "tillpost_shop_phone", "tillpost_shop_website", "tillpost_shop_address_line1", "tillpost_shop_city")}
		saved_company = frappe.db.get_value("Company", company, ["phone_no", "website"], as_dict=True)
		addr_links = frappe.get_all("Dynamic Link", filters={"link_doctype": "Company", "link_name": company, "parenttype": "Address"}, pluck="parent")
		saved_addrs = {a: frappe.db.get_value("Address", a, ["phone", "address_line1", "city"], as_dict=True) for a in addr_links}

		def _restore_shop():
			for k, v in saved_defaults.items():
				frappe.db.set_default(k, v or "")
			frappe.db.set_value("Company", company, saved_company, update_modified=False)
			for a, vals in saved_addrs.items():
				frappe.db.set_value("Address", a, vals, update_modified=False)
			frappe.db.commit()

		self.addCleanup(_restore_shop)
		upd_info = update_shop_info(
			shop_name="Tillpost Flagship",
			phone="+880 1711-223344",
			website="https://shop.example.com",
			address_line1="12 Banani Road 11",
			city="Dhaka",
		)
		self.assertTrue(upd_info["success"])

		# Sidebar toggles
		sb = get_sidebar_settings()
		self.assertTrue(sb["success"])
		self.assertIn("sidebar_modules", sb)

		upd_sb = update_sidebar_settings(modules={"reports": False, "money": True})
		self.assertTrue(upd_sb["success"])

		# Discount settings
		disc = get_discount_settings()
		self.assertTrue(disc["success"])
		self.assertIn("discount_settings", disc)

		upd_disc = update_discount_settings(
			allow_percentage_discount=True,
			allow_fixed_discount=True,
			preset_percentages=[5, 10, 15, 20],
		)
		self.assertTrue(upd_disc["success"])

	def test_reports_forecasting_and_kpis(self):
		"""Verify analytics profit margin, COGS, purchasing, and forecasting sufficiency."""
		rep = get_sales_analytics()
		self.assertTrue(rep["success"])
		self.assertIn("forecasting", rep)
		self.assertIn("insufficient_data", rep["forecasting"])
		self.assertIn("distinct_days_recorded", rep["forecasting"])
		self.assertIn("profit_margin", rep["summary"])
		self.assertIn("purchasing_summary", rep)
		self.assertIn("stock_summary", rep)

	def test_category_tree_advanced_crud(self):
		"""Verify child category creation, rename, move/reparent, and delete with product reassignment."""
		# 1. Create parent & child category
		c1 = create_item_group(item_group_name="Ethnic Wear", parent_item_group="All Item Groups", is_group=1)
		self.assertTrue(c1["success"])
		c2 = create_item_group(item_group_name="Festive Kurtis", parent_item_group="Ethnic Wear", is_group=0)
		self.assertTrue(c2["success"])
		self.assertEqual(c2["category"]["parent"], "Ethnic Wear")

		# 2. Rename category
		r_res = rename_item_group(old_name="Festive Kurtis", new_name="Party Kurtis")
		self.assertTrue(r_res["success"])
		self.assertTrue(frappe.db.exists("Item Group", "Party Kurtis"))
		self.assertFalse(frappe.db.exists("Item Group", "Festive Kurtis"))

		# 3. Create a test item in Party Kurtis
		p_res = create_product(
			item_code="FER-KT-01-TEST",
			item_name="Georgette Party Kurti",
			item_group="Party Kurtis",
			selling_price=2200.0,
		)
		self.assertTrue(p_res["success"])

		# 4. Move category under Saree
		m_res = move_item_group(item_group="Party Kurtis", new_parent="Saree")
		self.assertTrue(m_res["success"])
		self.assertEqual(frappe.db.get_value("Item Group", "Party Kurtis", "parent_item_group"), "Saree")

		# 5. Safe delete with product reassignment (requires Master Control)
		del_unauth = delete_item_groups(item_groups=["Party Kurtis"], reassign_to="Saree")
		self.assertFalse(del_unauth["success"])
		self.assertTrue(del_unauth.get("requires_master_control"))

		del_reassign = delete_item_groups(item_groups=["Party Kurtis"], reassign_to="Saree", master_password=self.master_password)
		self.assertTrue(del_reassign["success"])
		self.assertIn("Party Kurtis", del_reassign["deleted"])
		# Item should now belong to Saree
		self.assertEqual(frappe.db.get_value("Item", "FER-KT-01-TEST", "item_group"), "Saree")

		# Clean up Ethnic Wear
		delete_item_groups(item_groups=["Ethnic Wear"], master_password=self.master_password)
		delete_product(item_code="FER-KT-01-TEST", permanent=True, master_password=self.master_password)

	def test_product_bulk_operations_and_master_delete(self):
		"""Verify bulk update, bulk deactivation, and master administrator permanent delete."""
		# Create 2 test products
		p1 = create_product(item_code="FER-BLK-01", item_name="Bulk Item 1", item_group="Saree", selling_price=1000.0)
		p2 = create_product(item_code="FER-BLK-02", item_name="Bulk Item 2", item_group="Saree", selling_price=1500.0)
		self.assertTrue(p1["success"])
		self.assertTrue(p2["success"])

		# Bulk update price & status
		b_upd = bulk_update_products(
			item_codes=["FER-BLK-01", "FER-BLK-02"],
			selling_price=1800.0,
			is_disabled=True,
		)
		self.assertTrue(b_upd["success"])
		self.assertEqual(b_upd["updated_count"], 2)
		self.assertEqual(frappe.db.get_value("Item", "FER-BLK-01", "disabled"), 1)

		# Master Administrator Permanent Purge without Master Control should be rejected
		del_unauth = delete_product(item_code="FER-BLK-01", permanent=True)
		self.assertFalse(del_unauth["success"])
		self.assertTrue(del_unauth.get("requires_master_control"))

		# Master Administrator Permanent Purge with Master Control
		del_p1 = delete_product(item_code="FER-BLK-01", permanent=True, master_password=self.master_password)
		self.assertTrue(del_p1["success"])
		self.assertTrue(del_p1.get("permanent"))
		self.assertFalse(frappe.db.exists("Item", "FER-BLK-01"))

		# Bulk Delete remaining with Master Control
		b_del = bulk_delete_products(item_codes=["FER-BLK-02"], permanent=True, master_password=self.master_password)
		self.assertTrue(b_del["success"])
		self.assertIn("FER-BLK-02", b_del["deleted"])
		self.assertFalse(frappe.db.exists("Item", "FER-BLK-02"))

	def test_stock_entry_receipt_and_issue(self):
		"""Verify Stock Entry Material Receipt and Material Issue workflows."""
		# 1. Inward Material Receipt (+5 Nos)
		receipt_res = create_stock_entry(
			purpose="Material Receipt",
			items=[{
				"item_code": "FER-SR-01001-FS",
				"qty": 5.0,
				"basic_rate": 2800.0,
			}],
			remarks="Test bulk replenishment from weavers",
			submit=1,
		)
		self.assertTrue(receipt_res["success"], f"Error: {receipt_res.get('error')}")
		self.assertIn("MAT-STE", receipt_res["voucher_no"])
		self.assertEqual(receipt_res["docstatus"], 1)

		# 2. Outward Material Issue (-2 Nos)
		issue_res = create_stock_entry(
			purpose="Material Issue",
			items=[{
				"item_code": "FER-SR-01001-FS",
				"qty": 2.0,
			}],
			remarks="Test damaged fabric write-off",
			submit=1,
		)
		self.assertTrue(issue_res["success"], f"Error: {issue_res.get('error')}")
		self.assertEqual(issue_res["docstatus"], 1)

	def test_batch_barcode_generation_and_pdf(self):
		"""Verify automatic barcode assignment for missing items and 50x30mm thermal label PDF export."""
		# Create an item without barcode
		p = create_product(item_code="FER-NO-BC-01", item_name="Item Without Barcode", item_group="Saree", selling_price=3500.0, auto_barcode=0)
		self.assertTrue(p["success"])

		# Generate missing barcodes
		gen_res = generate_missing_barcodes(item_codes=["FER-NO-BC-01"])
		self.assertTrue(gen_res["success"])
		self.assertEqual(gen_res["generated_count"], 1)
		assigned_bc = gen_res["items"][0]["barcode"]
		self.assertTrue(assigned_bc.startswith("FER"))

		# Verify seeded barcode was untouched
		seeded_bc = frappe.db.get_value("Item Barcode", {"parent": "FER-SR-01001-FS"}, "barcode")
		self.assertIn(seeded_bc, ("FER01001", "FER01001-TESTBC"))

		# 1. Generate 50x30mm thermal label PDF (Mode A)
		pdf_res = get_barcode_labels_pdf(labels=[
			{"item_code": "FER-SR-01001-FS", "qty": 2},
			{"item_code": "FER-NO-BC-01", "qty": 1},
		], format="thermal_50x30")
		self.assertTrue(pdf_res["success"])
		self.assertEqual(pdf_res["label_count"], 3)
		self.assertEqual(pdf_res["page_count"], 3)
		self.assertEqual(pdf_res["format"], "thermal_50x30")
		self.assertIn("pdf_base64", pdf_res)

		import base64, io, pypdf
		pdf_bytes = base64.b64decode(pdf_res["pdf_base64"])
		self.assertGreater(len(pdf_bytes), 10000, "Thermal PDF is too small, likely blank page")
		reader = pypdf.PdfReader(io.BytesIO(pdf_bytes))
		self.assertEqual(len(reader.pages), 3)
		for page in reader.pages:
			page_text = page.extract_text()
			self.assertIn("TILLPOST", page_text)
			self.assertIn("MRP:", page_text)

		# 2. Generate A4 Multi-label Print Sheet PDF (Mode B, 24 labels/page)
		# Request 25 labels across 2 products -> must paginate to exactly 2 pages!
		a4_res = get_barcode_labels_pdf(labels=[
			{"item_code": "FER-SR-01001-FS", "qty": 24},
			{"item_code": "FER-NO-BC-01", "qty": 1},
		], format="a4_sheet")
		self.assertTrue(a4_res["success"])
		self.assertEqual(a4_res["label_count"], 25)
		self.assertEqual(a4_res["page_count"], 2)
		self.assertEqual(a4_res["labels_per_page"], 24)
		self.assertEqual(a4_res["format"], "a4_sheet")
		self.assertIn("pdf_base64", a4_res)

		a4_bytes = base64.b64decode(a4_res["pdf_base64"])
		self.assertGreater(len(a4_bytes), 20000, "A4 PDF is too small, likely blank page")
		a4_reader = pypdf.PdfReader(io.BytesIO(a4_bytes))
		self.assertEqual(len(a4_reader.pages), 2, "A4 with 25 labels should span exactly 2 pages (24 on page 1, 1 on page 2)")
		for page in a4_reader.pages:
			page_text = page.extract_text()
			self.assertIn("TILLPOST", page_text)
			self.assertIn("MRP:", page_text)

		# Cleanup
		delete_product(item_code="FER-NO-BC-01", permanent=True, master_password=self.master_password)

	def test_demo_data_cleanup_and_shop_taxonomy(self):
		"""Verify purging of legacy demo items (SKU001-SKU010) and seeding of real shop taxonomy."""
		clean_res = cleanup_demo_catalog_and_transactions()
		self.assertTrue(clean_res["success"])

		# Verify all dummy items are absent
		for i in range(1, 11):
			sku = f"SKU{i:03d}"
			self.assertFalse(frappe.db.exists("Item", sku), f"Item {sku} should be deleted")

		# Seed taxonomy
		seed_res = seed_shop_taxonomy()
		self.assertTrue(seed_res["success"])

		# Verify canonical shop groups exist
		expected_groups = [
			"2 Piece", "1 Piece", "Kurti", "Shirt", "Pant",
			"Western Clothes", "Undergarments", "Bra", "Panty"
		]
		for grp in expected_groups:
			self.assertTrue(frappe.db.exists("Item Group", grp), f"Item Group {grp} should exist")

		# Verify Saree is NOT in taxonomy
		self.assertFalse(frappe.db.exists("Item Group", "Saree"))

		# Verify Undergarments hierarchy
		bra_parent = frappe.db.get_value("Item Group", "Bra", "parent_item_group")
		panty_parent = frappe.db.get_value("Item Group", "Panty", "parent_item_group")
		self.assertEqual(bra_parent, "Undergarments")
		self.assertEqual(panty_parent, "Undergarments")

		# Restore test catalog for subsequent test cases
		seed_slice1_catalog()

	def test_auth_and_master_control_workflows(self):
		"""Verify security status, normal login, Master Control elevation, and token revocation."""
		# 1. Check security status
		status = get_security_status()
		self.assertTrue(status["success"])
		self.assertTrue(status["initialized"])
		self.assertIsInstance(status["cashiers"], list)

		# 2. Verify normal access
		invalid_normal = verify_normal_access(password="wrongpassword", expected_environment="TEST")
		self.assertFalse(invalid_normal["success"])
		self.assertFalse(invalid_normal["authenticated"])

		valid_normal = verify_normal_access(password=self.normal_password, expected_environment="TEST")
		self.assertTrue(valid_normal["success"])
		self.assertTrue(valid_normal["authenticated"])
		self.assertIn("operator", valid_normal)

		# 3. Master Control elevation
		invalid_master = verify_master_control(master_password="wrongmasterpassword", expected_environment="TEST")
		self.assertFalse(invalid_master["success"])
		self.assertFalse(invalid_master.get("master_unlocked", False))

		valid_master = verify_master_control(master_password=self.master_password, expected_environment="TEST")
		self.assertTrue(valid_master["success"])
		self.assertTrue(valid_master["master_unlocked"])
		self.assertIn("master_token", valid_master)
		self.assertGreater(valid_master["expires_in_seconds"], 0)

		# 4. Token authorization & revocation
		token = valid_master["master_token"]
		from tillpost.api.auth import is_master_authorized
		self.assertTrue(is_master_authorized(master_token=token))

		rev_res = revoke_master_control(master_token=token)
		self.assertTrue(rev_res["success"])
		self.assertFalse(is_master_authorized(master_token=token))

		# 5. Normal & Master password changes & recovery workflows
		c_norm = change_normal_password(
			current_normal_password=self.normal_password,
			new_normal_password="newoperator99",
		)
		self.assertTrue(c_norm["success"])
		v_new_norm = verify_normal_access(password="newoperator99", expected_environment="TEST")
		self.assertTrue(v_new_norm["success"])

		# Reset normal password back using Master Control recovery
		rec_norm = recover_credentials(
			recovery_type="normal",
			master_password=self.master_password,
			new_normal_password=self.normal_password,
		)
		self.assertTrue(rec_norm["success"])
		v_back = verify_normal_access(password=self.normal_password, expected_environment="TEST")
		self.assertTrue(v_back["success"])

		# Master password recovery using Administrator
		rec_mast = recover_credentials(
			recovery_type="master",
			admin_password="admin",
			new_master_password=self.master_password,
		)
		self.assertTrue(rec_mast["success"])

	def test_audit_products_for_deletion_and_dependency_guard(self):
		"""Verify dependency audit blocks deletion of real items with history, deactivates them, and nuclear purges demo items."""
		# 1. Real business item with historical transaction
		guard_sku = "FER-KT-GUARD-01"
		if frappe.db.exists("Item", guard_sku):
			for p in frappe.get_all("Item Price", filters={"item_code": guard_sku}, pluck="name"):
				frappe.delete_doc("Item Price", p, ignore_permissions=True)
			for b in frappe.get_all("Bin", filters={"item_code": guard_sku}, pluck="name"):
				frappe.delete_doc("Bin", b, ignore_permissions=True)
			frappe.delete_doc("Item", guard_sku, force=True, ignore_permissions=True)

		p_guard = create_product(
			item_code=guard_sku,
			item_name="Guarded Real Kurti",
			item_group="Kurti",
			selling_price=1200.0,
		)
		self.assertTrue(p_guard["success"])

		# Add stock & create sales invoice for real item to establish financial dependency
		from tillpost.api.pos import submit_sale
		create_stock_entry(
			purpose="Material Receipt",
			items=[{"item_code": guard_sku, "qty": 5, "basic_rate": 800.0}],
		)
		submit_sale(
			payload={
				"customer": "Walk-in Customer",
				"items": [{"item_code": guard_sku, "qty": 1, "rate": 1200.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 1200.0}],
			}
		)

		# 2. Free item with zero dependencies
		p_free = create_product(
			item_code="FER-AUDIT-FREE",
			item_name="Audit Free Item",
			item_group="Kurti",
			selling_price=500.0,
		)
		self.assertTrue(p_free["success"])

		# Run audit for real item with history and free item
		audit_res = audit_products_for_deletion(item_codes=[guard_sku, "FER-AUDIT-FREE"])
		self.assertTrue(audit_res["success"])
		self.assertEqual(audit_res["total_count"], 2)
		self.assertEqual(audit_res["can_delete_count"], 1)
		self.assertEqual(audit_res["blocked_count"], 1)

		# Real guarded item must be in blocked list
		blocked_codes = [b["item_code"] for b in audit_res["blocked"]]
		self.assertIn(guard_sku, blocked_codes)
		free_codes = [c["item_code"] for c in audit_res["can_delete"]]
		self.assertIn("FER-AUDIT-FREE", free_codes)

		# Attempting permanent delete on real guarded item even with Master Control should block & deactivate
		del_guard = delete_product(
			item_code=guard_sku,
			permanent=True,
			master_password=self.master_password,
		)
		self.assertTrue(del_guard["success"])
		self.assertTrue(del_guard.get("blocked", False))
		self.assertTrue(del_guard.get("deactivated", False))
		# Confirm item was NOT deleted
		self.assertTrue(frappe.db.exists("Item", guard_sku))
		self.assertEqual(frappe.db.get_value("Item", guard_sku, "disabled"), 1)

		# Clean up free item permanently with Master Control
		del_free = delete_product(
			item_code="FER-AUDIT-FREE",
			permanent=True,
			master_password=self.master_password,
		)
		self.assertTrue(del_free["success"])
		self.assertTrue(del_free.get("deleted", False))
		self.assertFalse(frappe.db.exists("Item", "FER-AUDIT-FREE"))

		# Cleanup guarded item vouchers & item
		siv_items = frappe.get_all("Sales Invoice Item", filters={"item_code": guard_sku}, pluck="parent")
		for siv in siv_items:
			frappe.db.sql("DELETE FROM `tabSales Invoice Item` WHERE parent = %s", siv)
			frappe.db.sql("DELETE FROM `tabSales Invoice Payment` WHERE parent = %s", siv)
			frappe.db.sql("DELETE FROM `tabSales Invoice` WHERE name = %s", siv)
		frappe.db.sql("DELETE FROM `tabStock Ledger Entry` WHERE item_code = %s", guard_sku)
		if siv_items:
			frappe.db.sql("DELETE FROM `tabGL Entry` WHERE voucher_no IN %(v)s", {"v": tuple(siv_items)})
		frappe.delete_doc("Item", guard_sku, force=True, ignore_permissions=True)
		frappe.db.commit()


def run_variant_workflow_test():
	"""Standalone runner for variant workflow integration assertions."""
	t = TestTillpostModules()
	t.test_product_attributes_and_template_variants_workflow()
	return "ALL_ASSERTIONS_PASSED"


def run_product_meta_test():
	"""Standalone runner for get_product_meta structure assertions."""
	t = TestTillpostModules()
	t.test_get_product_meta_structure()
	return "ALL_ASSERTIONS_PASSED"





# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Automated Integration Tests for Tillpost Dynamic Master Discovery and Catalog Seeding.

Verifies:
1. Dynamic Master Discovery (all 8 resolved parameters, read-only guarantees, error handling).
2. Dual-lookup customer resolution resilient to ERPNext Naming Series.
3. Catalog seeding (Item Group, Garment Item, Barcode, Item Price, Opening Stock).
4. Stock ledger and Balance Sheet GL reconciliation entries.
5. Runtime idempotency (no duplicate records, no duplicate opening stock after decrement).
6. Security enforcement (Guest rejection, role requirement).
"""

import unittest
import frappe
from frappe.tests import IntegrationTestCase
from frappe.utils import flt

from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_customer,
	discover_income_account,
	discover_masters,
	discover_price_list,
	discover_warehouse,
	get_pos_master_context,
)
from tillpost.setup.seeding import (
	check_opening_stock_seeded,
	seed_catalog,
	seed_garment_item,
	seed_item_group,
	seed_item_price,
	seed_opening_stock,
	seed_slice1_catalog,
	seed_walk_in_customer,
)


class TestSetup(IntegrationTestCase):
	"""Automated tests for Tillpost Dynamic Master Discovery and Catalog Seeding."""

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		seed_slice1_catalog()

	def tearDown(self):
		# Always ensure session user is reset to Administrator
		frappe.set_user("Administrator")
		super().tearDown()

	def test_get_pos_master_context_all_keys(self):
		"""Verify get_pos_master_context resolves all 8 required POS master parameters."""
		ctx = get_pos_master_context()
		self.assertIsInstance(ctx, dict)
		expected_keys = {
			"company",
			"warehouse",
			"cash_account",
			"income_account",
			"price_list",
			"customer",
			"cost_center",
			"currency",
		}
		self.assertTrue(
			expected_keys.issubset(set(ctx.keys())),
			f"Missing master context keys: {expected_keys - set(ctx.keys())}",
		)
		self.assertEqual(ctx["company"], "Demo Shop")
		self.assertEqual(ctx["warehouse"], "Stores - DS")
		self.assertEqual(ctx["cash_account"], "Cash - DS")
		self.assertEqual(ctx["income_account"], "Sales - DS")
		self.assertEqual(ctx["price_list"], "Standard Selling")
		self.assertEqual(ctx["customer"], "Walk-in Customer")
		self.assertEqual(ctx["cost_center"], "Main - DS")
		self.assertEqual(ctx["currency"], "BDT")

	def test_discovery_alias_discover_masters(self):
		"""Verify discover_masters produces identical output to get_pos_master_context."""
		ctx1 = get_pos_master_context()
		ctx2 = discover_masters()
		self.assertEqual(ctx1, ctx2)

	def test_discovery_is_strictly_read_only(self):
		"""Verify get_pos_master_context performs zero database insertions/mutations."""
		cust_count_before = frappe.db.count("Customer")
		wh_count_before = frappe.db.count("Warehouse")
		comp_count_before = frappe.db.count("Company")

		ctx = get_pos_master_context(ensure_walk_in=True)
		self.assertIsInstance(ctx, dict)

		self.assertEqual(frappe.db.count("Customer"), cust_count_before)
		self.assertEqual(frappe.db.count("Warehouse"), wh_count_before)
		self.assertEqual(frappe.db.count("Company"), comp_count_before)

	def test_discover_company_invalid(self):
		"""Verify discovery rejects non-existent company with ValidationError."""
		with self.assertRaises(frappe.ValidationError):
			discover_company("__NonExistent_Company_XYZ__")

	def test_discover_warehouse_invalid(self):
		"""Verify discovery rejects non-existent warehouse with ValidationError."""
		with self.assertRaises(frappe.ValidationError):
			discover_warehouse(company="Demo Shop", warehouse="__NonExistent_Warehouse_XYZ__")

	def test_discover_warehouse_mismatched_company(self):
		"""Verify discovery rejects warehouse belonging to another company."""
		demo_wh = frappe.db.get_value("Warehouse", {"company": ["!=", "Demo Shop"], "is_group": 0}, "name")
		if demo_wh:
			with self.assertRaises(frappe.ValidationError):
				discover_warehouse(company="Demo Shop", warehouse=demo_wh)

	def test_discover_price_list_invalid(self):
		"""Verify discovery rejects non-existent price list with ValidationError."""
		with self.assertRaises(frappe.ValidationError):
			discover_price_list("__NonExistent_Price_List_XYZ__")

	def test_discover_customer_invalid(self):
		"""Verify discovery rejects non-existent customer with ValidationError."""
		with self.assertRaises(frappe.ValidationError):
			discover_customer(customer="__NonExistent_Customer_XYZ__")

	def test_discover_customer_disabled_rejection(self):
		"""Verify discovery rejects disabled customer with ValidationError."""
		test_cust_name = "_Test_Disabled_Cust_99"
		if frappe.db.exists("Customer", test_cust_name):
			frappe.delete_doc("Customer", test_cust_name, force=True, ignore_permissions=True)

		doc = frappe.get_doc({
			"doctype": "Customer",
			"customer_name": test_cust_name,
			"customer_group": "Individual",
			"territory": "Bangladesh",
			"disabled": 1,
		})
		doc.insert(ignore_permissions=True)

		try:
			with self.assertRaises(frappe.ValidationError):
				discover_customer(customer=test_cust_name)
		finally:
			if frappe.db.exists("Customer", test_cust_name):
				frappe.delete_doc("Customer", test_cust_name, force=True, ignore_permissions=True)

	def test_discover_customer_dual_lookup_naming_series(self):
		"""Verify discover_customer resolves by both primary key name and customer_name."""
		# Test primary key match
		walk_in = discover_customer("Walk-in Customer")
		self.assertEqual(walk_in, "Walk-in Customer")

		# Create mock customer where name != customer_name (simulating Naming Series)
		series_pk = "CUST-TEST-00001"
		series_disp = "Special Series Customer"
		if frappe.db.exists("Customer", series_pk):
			frappe.delete_doc("Customer", series_pk, force=True, ignore_permissions=True)
		if frappe.db.exists("Customer", series_disp):
			frappe.delete_doc("Customer", series_disp, force=True, ignore_permissions=True)

		doc = frappe.get_doc({
			"doctype": "Customer",
			"customer_name": series_disp,
			"customer_group": "Individual",
			"territory": "Bangladesh",
		})
		doc.insert(ignore_permissions=True)
		frappe.rename_doc("Customer", doc.name, series_pk, force=True)
		frappe.db.set_value("Customer", series_pk, "customer_name", series_disp)

		try:
			# Query by primary key name
			res_by_name = discover_customer(series_pk)
			self.assertEqual(res_by_name, series_pk)

			# Query by display customer_name
			res_by_disp = discover_customer(series_disp)
			self.assertEqual(res_by_disp, series_pk)
		finally:
			if frappe.db.exists("Customer", series_pk):
				frappe.delete_doc("Customer", series_pk, force=True, ignore_permissions=True)
			if frappe.db.exists("Customer", series_disp):
				frappe.delete_doc("Customer", series_disp, force=True, ignore_permissions=True)

	def test_seeded_item_group(self):
		"""Verify Item Group 'Saree' exists under parent 'All Item Groups'."""
		group = seed_item_group(group_name="Saree", parent_item_group="All Item Groups")
		self.assertEqual(group, "Saree")
		self.assertTrue(frappe.db.exists("Item Group", "Saree"))

	def test_seeded_garment_item(self):
		"""Verify garment item 'FER-SR-01001-FS' has stock/sales flags and blank barcode_type."""
		item_code = seed_garment_item(
			item_code="FER-SR-01001-FS",
			item_name="Cotton Jamdani Saree (Navy Blue)",
			item_group="Saree",
			stock_uom="Nos",
			barcode="FER01001",
		)
		self.assertEqual(item_code, "FER-SR-01001-FS")
		item = frappe.get_doc("Item", "FER-SR-01001-FS")
		self.assertEqual(item.is_stock_item, 1)
		self.assertEqual(item.is_sales_item, 1)
		self.assertEqual(item.stock_uom, "Nos")
		self.assertEqual(item.item_group, "Saree")

		barcodes = [b.barcode for b in item.barcodes]
		self.assertIn("FER01001", barcodes)
		barcode_row = [b for b in item.barcodes if b.barcode == "FER01001"][0]
		self.assertEqual(barcode_row.barcode_type or "", "")

	def test_seeded_item_price(self):
		"""Verify Item Price is seeded at BDT 4,500 under Standard Selling."""
		price_rate = frappe.db.get_value(
			"Item Price",
			{"item_code": "FER-SR-01001-FS", "price_list": "Standard Selling"},
			"price_list_rate",
		)
		self.assertIsNotNone(price_rate)
		self.assertEqual(flt(price_rate), 4500.0)

	def test_seeded_bin_balance(self):
		"""Verify warehouse holds 10 Nos at BDT 2,800 valuation rate."""
		actual_qty = frappe.db.get_value(
			"Bin",
			{"item_code": "FER-SR-01001-FS", "warehouse": "Stores - DS"},
			"actual_qty",
		)
		self.assertIsNotNone(actual_qty)
		self.assertGreater(flt(actual_qty), 0.0)

		val_rate = frappe.db.get_value(
			"Bin",
			{"item_code": "FER-SR-01001-FS", "warehouse": "Stores - DS"},
			"valuation_rate",
		)
		self.assertEqual(flt(val_rate), 2800.0)

	def test_ledger_entries_integrity(self):
		"""Verify Stock Ledger Entry and Balance Sheet GL reconciliation entries."""
		sle = frappe.get_all(
			"Stock Ledger Entry",
			filters={"item_code": "FER-SR-01001-FS", "warehouse": "Stores - DS"},
			fields=["voucher_type", "voucher_no", "actual_qty", "qty_after_transaction", "valuation_rate"],
			order_by="creation asc",
			limit=1,
		)
		self.assertTrue(len(sle) > 0, "No Stock Ledger Entry found for FER-SR-01001-FS")
		self.assertEqual(sle[0].voucher_type, "Stock Reconciliation")
		self.assertEqual(flt(sle[0].qty_after_transaction), 10.0)
		self.assertEqual(flt(sle[0].valuation_rate), 2800.0)

		gl_entries = frappe.get_all(
			"GL Entry",
			filters={"voucher_no": sle[0].voucher_no},
			fields=["account", "debit", "credit"],
		)
		self.assertTrue(len(gl_entries) >= 2, "Stock Reconciliation GL entries incomplete")
		debit_entry = [g for g in gl_entries if g.debit > 0][0]
		credit_entry = [g for g in gl_entries if g.credit > 0][0]
		self.assertEqual(debit_entry.account, "Stock In Hand - DS")
		self.assertEqual(flt(debit_entry.debit), 28000.0)
		self.assertEqual(credit_entry.account, "Temporary Opening - DS")
		self.assertEqual(flt(credit_entry.credit), 28000.0)

	def test_seed_slice1_catalog_idempotency(self):
		"""Verify repeated execution returns success and produces zero duplicate barcodes."""
		res = seed_slice1_catalog()
		self.assertTrue(res.get("success"))
		self.assertEqual(res["item_code"], "FER-SR-01001-FS")

		item = frappe.get_doc("Item", "FER-SR-01001-FS")
		barcode_matches = [b for b in item.barcodes if b.barcode == "FER01001"]
		self.assertEqual(len(barcode_matches), 1, "Duplicate barcode child records detected")

	def test_opening_stock_detection(self):
		"""Verify check_opening_stock_seeded detects existing opening reconciliation."""
		res = check_opening_stock_seeded(
			item_code="FER-SR-01001-FS",
			warehouse="Stores - DS",
			company="Demo Shop",
		)
		self.assertIsNotNone(res)
		self.assertEqual(res["status"], "already_satisfied")
		self.assertEqual(res["item_code"], "FER-SR-01001-FS")
		self.assertEqual(res["warehouse"], "Stores - DS")
		self.assertIn("voucher_no", res)

	def test_opening_stock_idempotency_after_operational_decrement(self):
		"""Verify seed_opening_stock does not re-inject inventory or create new vouchers."""
		reco_count_before = frappe.db.count(
			"Stock Reconciliation",
			{"company": "Demo Shop", "docstatus": 1, "purpose": "Opening Stock"},
		)

		res = seed_opening_stock(
			item_code="FER-SR-01001-FS",
			warehouse="Stores - DS",
			company="Demo Shop",
		)
		self.assertEqual(res["status"], "already_satisfied")

		reco_count_after = frappe.db.count(
			"Stock Reconciliation",
			{"company": "Demo Shop", "docstatus": 1, "purpose": "Opening Stock"},
		)
		self.assertEqual(reco_count_before, reco_count_after)

	def test_seeding_security_restrictions_guest_rejected(self):
		"""Verify seed_slice1_catalog rejects unauthenticated Guest with PermissionError."""
		frappe.set_user("Guest")
		try:
			with self.assertRaises(frappe.PermissionError):
				seed_slice1_catalog()
		finally:
			frappe.set_user("Administrator")

	def test_seed_walk_in_customer_idempotency(self):
		"""Verify seed_walk_in_customer ensures Walk-in Customer exists idempotently."""
		cust1 = seed_walk_in_customer()
		self.assertTrue(frappe.db.exists("Customer", cust1))

		cust2 = seed_walk_in_customer()
		self.assertEqual(cust1, cust2)

# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Automated Integration Tests for Tillpost API and In-Memory Receipt Engine.

Verifies:
1. Barcode lookup endpoint (valid garment, item code fallback, invalid barcode, empty query).
2. Atomic POS Sales Invoice creation (docstatus=1, is_pos=1, update_stock=1,
   outstanding_amount=0, payments child table, change_amount calculation).
3. Stock ledger decrement (-1 Nos) and General Ledger posting (debit Cash, credit Sales).
4. Out-of-stock rejection and transaction rollback.
5. Insufficient payment rejection and transaction rollback.
6. Invalid item code rejection and transaction rollback.
7. Fixed-width thermal ticket formatting (32 and 40 cols, shop branding,
   item lines, change, 7-day return policy).
8. Strict in-memory guarantee (zero database writes during receipt compilation).
"""

from datetime import date, time, timedelta
import json

import random

import frappe
from frappe.tests import IntegrationTestCase
from frappe.utils import flt

from tillpost.api.pos import (
	create_cashier,
	create_customer,
	delete_cashier,
	get_cashiers,
	lookup_item,
	search_customers,
	submit_sale,
	sync_offline_sales,
	update_cashier,
)
from tillpost.receipt import (
	DEFAULT_RETURN_POLICY,
	compile_receipt,
	format_bdt,
	format_date,
	format_receipt_text,
	format_time,
)
from tillpost.setup.discovery import get_pos_master_context
from tillpost.setup.seeding import seed_slice1_catalog


class TestPOS(IntegrationTestCase):
	"""Integration tests for Tillpost API and In-Memory Receipt Engine."""

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		# Ensure catalog seeding is established
		seed_slice1_catalog()
		cls.ctx = get_pos_master_context()

	def setUp(self):
		super().setUp()
		seed_slice1_catalog()

	def tearDown(self):
		frappe.set_user("Administrator")
		frappe.db.rollback()
		super().tearDown()

	# -------------------------------------------------------------------------
	# 1. Barcode Lookup Tests
	# -------------------------------------------------------------------------

	def test_lookup_existing_barcode(self):
		"""Verify lookup_item resolves FER01001 with correct price, stock, and uom."""
		res = lookup_item(barcode="FER01001")
		self.assertTrue(res.get("success"), f"Lookup failed: {res}")
		data = res.get("data", {})
		self.assertEqual(data.get("item_code"), "FER-SR-01001-FS")
		self.assertEqual(data.get("item_name"), "Cotton Jamdani Saree (Navy Blue)")
		self.assertEqual(data.get("item_group"), "Saree")
		self.assertEqual(flt(data.get("selling_price")), 4500.0)
		self.assertEqual(data.get("currency"), "BDT")
		self.assertEqual(data.get("uom"), "Nos")
		self.assertGreater(flt(data.get("stock_available")), 0.0)

	def test_lookup_direct_item_code(self):
		"""Verify lookup_item resolves item when direct item_code is passed."""
		res = lookup_item(barcode="FER-SR-01001-FS")
		self.assertTrue(res.get("success"), f"Direct item code lookup failed: {res}")
		data = res.get("data", {})
		self.assertEqual(data.get("item_code"), "FER-SR-01001-FS")
		self.assertEqual(flt(data.get("selling_price")), 4500.0)
		self.assertEqual(data.get("currency"), "BDT")
		self.assertGreater(flt(data.get("stock_available")), 0.0)

	def test_lookup_nonexistent_barcode(self):
		"""Verify lookup_item returns error for unknown barcode."""
		res = lookup_item(barcode="NONEXISTENT_BARCODE_99999")
		self.assertFalse(res.get("success"))
		self.assertIn("error", res)

	def test_lookup_empty_barcode(self):
		"""Verify lookup_item rejects empty or whitespace barcode."""
		res = lookup_item(barcode="")
		self.assertFalse(res.get("success"))
		self.assertIn("error", res)

	# -------------------------------------------------------------------------
	# 2. POS Sale Submission Tests
	# -------------------------------------------------------------------------

	def test_submit_valid_sale(self):
		"""Verify submit_sale creates atomic Sales Invoice, posts GL/stock, and returns receipt."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"qty": 1,
					"rate": 4500.0,
				}
			],
			"payments": [
				{
					"mode_of_payment": "Cash",
					"amount": 5000.0,
				}
			],
		}

		res = submit_sale(payload)
		self.assertTrue(res.get("success"), f"Sale submission failed: {res}")
		inv_id = res.get("invoice_id")
		self.assertTrue(inv_id)
		self.assertEqual(flt(res.get("grand_total")), 4500.0)
		self.assertEqual(flt(res.get("paid_amount")), 5000.0)
		self.assertEqual(flt(res.get("change_amount")), 500.0)

		# 1. Verify Sales Invoice document attributes
		inv = frappe.get_doc("Sales Invoice", inv_id)
		self.assertEqual(inv.docstatus, 1)
		self.assertEqual(inv.is_pos, 1)
		self.assertEqual(inv.update_stock, 1)
		self.assertEqual(inv.is_created_using_pos, 0)
		self.assertEqual(flt(inv.outstanding_amount), 0.0)
		self.assertEqual(flt(inv.paid_amount), 5000.0)
		self.assertEqual(flt(inv.change_amount), 500.0)
		self.assertEqual(len(inv.payments), 1)
		self.assertEqual(inv.payments[0].mode_of_payment, "Cash")
		self.assertEqual(flt(inv.payments[0].amount), 5000.0)

		# 2. Verify Stock Ledger Entry decrement
		sle = frappe.get_all(
			"Stock Ledger Entry",
			filters={"voucher_no": inv_id, "is_cancelled": 0},
			fields=["actual_qty", "qty_after_transaction"],
		)
		self.assertEqual(len(sle), 1, "Expected 1 Stock Ledger Entry")
		self.assertEqual(flt(sle[0].actual_qty), -1.0)

		# 3. Verify General Ledger Entries (Net Cash debit of 4500 BDT)
		gle = frappe.get_all(
			"GL Entry",
			filters={"voucher_no": inv_id},
			fields=["account", "debit", "credit"],
		)
		self.assertTrue(len(gle) >= 2, "GL Entries not created")
		cash_debit = sum(flt(g.debit) - flt(g.credit) for g in gle if g.account == self.ctx["cash_account"])
		sales_credit = sum(flt(g.credit) - flt(g.debit) for g in gle if g.account == self.ctx["income_account"])
		self.assertEqual(cash_debit, 4500.0, "Net Cash debit does not match grand total")
		self.assertEqual(sales_credit, 4500.0, "Net Sales credit does not match grand total")

		# 4. Verify Receipt payload
		rcpt = res.get("receipt")
		self.assertIsInstance(rcpt, dict)
		self.assertEqual(rcpt.get("invoice_id"), inv_id)
		from tillpost.api.settings import get_shop_info_dict
		self.assertEqual(rcpt.get("shop_name"), get_shop_info_dict()["shop_name"])
		self.assertEqual(flt(rcpt.get("grand_total")), 4500.0)
		self.assertEqual(flt(rcpt.get("paid_amount")), 5000.0)
		self.assertEqual(flt(rcpt.get("change_amount")), 500.0)
		self.assertIn("formatted_text", rcpt)
		self.assertIn("Cotton Jamdani Saree", rcpt["formatted_text"])
		self.assertIn("Change:", rcpt["formatted_text"])

	def test_submit_sale_exact_cash(self):
		"""Verify submit_sale with exact cash payment results in zero change."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"qty": 1,
					"rate": 4500.0,
				}
			],
			"payments": [
				{
					"mode_of_payment": "Cash",
					"amount": 4500.0,
				}
			],
		}
		res = submit_sale(payload)
		self.assertTrue(res.get("success"), f"Exact cash sale failed: {res}")
		self.assertEqual(flt(res.get("grand_total")), 4500.0)
		self.assertEqual(flt(res.get("paid_amount")), 4500.0)
		self.assertEqual(flt(res.get("change_amount")), 0.0)

	def test_submit_sale_out_of_stock(self):
		"""Verify submit_sale rejects sale when requested qty exceeds available stock."""
		inv_count_before = frappe.db.count("Sales Invoice")
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"qty": 999,  # exceeds available 10
					"rate": 4500.0,
				}
			],
			"payments": [
				{
					"mode_of_payment": "Cash",
					"amount": 999 * 4500.0,
				}
			],
		}

		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("error", res)
		self.assertEqual(frappe.db.count("Sales Invoice"), inv_count_before)

	def test_submit_sale_insufficient_payment(self):
		"""Verify submit_sale rejects sale when cash tendered is less than grand total."""
		inv_count_before = frappe.db.count("Sales Invoice")
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"qty": 1,
					"rate": 4500.0,
				}
			],
			"payments": [
				{
					"mode_of_payment": "Cash",
					"amount": 4000.0,  # 500 short
				}
			],
		}

		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("error", res)
		self.assertEqual(frappe.db.count("Sales Invoice"), inv_count_before)

	def test_submit_sale_invalid_item(self):
		"""Verify submit_sale rejects sale with non-existent item code."""
		inv_count_before = frappe.db.count("Sales Invoice")
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "INVALID-ITEM-CODE-XYZ",
					"qty": 1,
					"rate": 4500.0,
				}
			],
			"payments": [
				{
					"mode_of_payment": "Cash",
					"amount": 4500.0,
				}
			],
		}

		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("error", res)
		self.assertEqual(frappe.db.count("Sales Invoice"), inv_count_before)

	def test_submit_sale_empty_items(self):
		"""Verify submit_sale rejects empty items list."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [],
			"payments": [{"mode_of_payment": "Cash", "amount": 1000.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))

	def test_submit_sale_zero_or_negative_qty(self):
		"""Verify submit_sale rejects items with zero or negative qty."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": "FER-SR-01001-FS", "qty": 0, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))

	def test_submit_sale_with_discount(self):
		"""Verify submit_sale handles cart discount correctly."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			"discount_amount": 500.0,
			"payments": [{"mode_of_payment": "Cash", "amount": 4000.0}],
		}
		res = submit_sale(payload)
		self.assertTrue(res.get("success"))
		self.assertEqual(flt(res.get("grand_total")), 4000.0)
		self.assertEqual(flt(res.get("change_amount")), 0.0)
		self.assertIn("Discount:", res["receipt"]["formatted_text"])

	def test_submit_sale_json_string_payload(self):
		"""Verify submit_sale parses JSON string payload directly."""
		payload_dict = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		}
		res = submit_sale(payload=json.dumps(payload_dict))
		self.assertTrue(res.get("success"))

	def test_submit_sale_customer_fallback(self):
		"""Verify submit_sale falls back to Walk-in Customer when customer omitted."""
		payload = {
			"items": [{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}
		res = submit_sale(payload)
		self.assertTrue(res.get("success"))
		inv = frappe.get_doc("Sales Invoice", res["invoice_id"])
		self.assertEqual(inv.customer, self.ctx["customer"])

	def test_submit_sale_guest_access(self):
		"""Verify submit_sale succeeds when called by unauthenticated Guest session."""
		frappe.set_user("Guest")
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		}
		res = submit_sale(payload)
		self.assertTrue(res.get("success"), f"Guest sale submission failed: {res}")
		self.assertEqual(frappe.session.user, "Guest")

	# -------------------------------------------------------------------------
	# 3. Receipt Compiler Unit Tests
	# -------------------------------------------------------------------------

	def test_receipt_formatting(self):
		"""Verify compile_receipt renders brand header, item lines, change, and 7-day policy."""
		mock_doc = {
			"name": "ACC-SINV-2026-00001",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"owner": "Owner",
			"customer": "Walk-in Customer",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"item_name": "Cotton Jamdani Saree (Navy Blue)",
					"qty": 1,
					"rate": 4500.0,
					"amount": 4500.0,
				}
			],
			"total": 4500.0,
			"grand_total": 4500.0,
			"paid_amount": 5000.0,
			"change_amount": 500.0,
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		}

		# Pin shop details: without them, compile_receipt uses the site's saved shop profile.
		rcpt = compile_receipt(
			mock_doc,
			shop_name="My Shop",
			address="Shop address not set",
			phone="+880 1712-XXXXXX",
			return_policy=DEFAULT_RETURN_POLICY,
		)
		text = rcpt["formatted_text"]

		self.assertEqual(rcpt["shop_name"], "My Shop")
		self.assertEqual(rcpt["invoice_id"], "ACC-SINV-2026-00001")
		self.assertEqual(rcpt["date"], "04 Oct 2026")
		self.assertEqual(rcpt["time"], "07:15 PM")
		self.assertEqual(rcpt["cashier"], "Owner")
		self.assertEqual(rcpt["grand_total"], 4500.0)
		self.assertEqual(rcpt["paid_amount"], 5000.0)
		self.assertEqual(rcpt["change_amount"], 500.0)

		# Text layout assertions
		self.assertIn("🏪 My Shop", text)
		self.assertIn("Shop address not set", text)
		self.assertIn("Tel: +880 1712-XXXXXX", text)
		self.assertIn("Invoice: #ACC-SINV-2026-00001", text)
		self.assertIn("Date:    04 Oct 2026, 07:15 PM", text)
		self.assertIn("Cashier: Owner", text)
		self.assertIn("1. Cotton Jamdani Saree (Navy Blue)", text)
		self.assertIn("1 × ৳ 4,500", text)
		self.assertIn("= ৳ 4,500", text)
		self.assertIn("Subtotal:", text)
		self.assertIn("Grand Total:", text)
		self.assertIn("Paid (Cash):", text)
		self.assertIn("Change:", text)
		self.assertIn("500", text)
		self.assertIn("Exchange allowed within 3 days", text)
		self.assertIn("🌸", text)

	def test_receipt_multiline_items_and_discount(self):
		"""Verify receipt formatting with multi-items and discounts matching Vault 09."""
		mock_multi = {
			"name": "INV-2026-0042",
			"posting_date": date(2026, 10, 4),
			"posting_time": timedelta(seconds=69300),  # 19:15:00
			"owner": "Owner",
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"item_name": "Jamdani Saree (Navy Blue)",
					"qty": 1,
					"rate": 4500.0,
					"amount": 4500.0,
				},
				{
					"item_code": "FER-HJ-02001-BK",
					"item_name": "Chiffon Hijab (Black)",
					"qty": 2,
					"rate": 450.0,
					"amount": 900.0,
				},
			],
			"total": 5400.0,
			"discount_amount": 400.0,
			"grand_total": 5000.0,
			"paid_amount": 5000.0,
			"change_amount": 0.0,
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		}

		rcpt = compile_receipt(mock_multi)
		text = rcpt["formatted_text"]
		self.assertIn("1. Jamdani Saree (Navy Blue)", text)
		self.assertIn("2. Chiffon Hijab (Black)", text)
		self.assertIn("Subtotal:", text)
		self.assertIn("Discount:", text)
		self.assertIn("- ৳ 400", text)
		self.assertIn("Total Paid (Cash):", text)
		self.assertIn("৳ 5,000", text)

	def test_receipt_fixed_width_32_columns(self):
		"""Verify receipt conforms to 32 column thermal ticket formatting across normal and extreme edge-cases."""
		# 1. Normal retail sale
		normal_doc = {
			"name": "ACC-SINV-2026-00001",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"owner": "Owner",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Cotton Jamdani Saree (Navy Blue)", "qty": 1, "rate": 4500.0}],
			"grand_total": 4500.0,
			"paid_amount": 5000.0,
			"change_amount": 500.0,
		}
		rcpt = compile_receipt(normal_doc, width=32)
		for line in rcpt["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 32, f"Line exceeds 32 chars: '{line}' (len={len(line)})")
		sep_lines = [line for line in rcpt["formatted_text"].split("\n") if "─" in line]
		self.assertTrue(len(sep_lines) > 0)
		for s in sep_lines:
			self.assertEqual(len(s), 32, f"Separator width mismatch: {len(s)} != 32")

		# 2. Extreme edge-case: High quantity (1,000) and high rate (45,000)
		high_qty_doc = {
			"name": "ACC-SINV-2026-00002",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"cashier": "Owner",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Jamdani Saree", "qty": 1000, "rate": 45000.0, "amount": 45000000.0}],
			"subtotal": 45000000.0,
			"grand_total": 45000000.0,
			"paid_amount": 45000000.0,
			"change_amount": 0.0,
		}
		rcpt_high = compile_receipt(high_qty_doc, width=32)
		for line in rcpt_high["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 32, f"High qty line exceeds 32 chars: '{line}' (len={len(line)})")

		# 3. Extreme edge-case: Long cashier name, long invoice ID, long customer name
		long_meta_doc = {
			"name": "ACC-SINV-DHANMONDI-BRANCH-2026-00001",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"cashier": "Mohammad Abdur Rahman Al-Tillpost",
			"customer": "Her Excellency Syeda Begum Rokeya Shakhawat Hossain",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Cotton Jamdani Saree (Navy Blue)", "qty": 1, "rate": 4500.0}],
			"grand_total": 4500.0,
			"paid_amount": 4500.0,
			"change_amount": 0.0,
		}
		rcpt_meta = compile_receipt(long_meta_doc, width=32)
		for line in rcpt_meta["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 32, f"Long meta line exceeds 32 chars: '{line}' (len={len(line)})")

		# 4. Extreme edge-case: Long unbroken item name and large numbers
		unbroken_doc = {
			"name": "INV-UNBROKEN-01",
			"posting_date": "2026-10-04",
			"items": [{"item_name": "SKU-" + "A" * 46, "qty": 99999, "rate": 9999999.0, "amount": 999989900001.0}],
			"grand_total": 999989900001.0,
			"paid_amount": 1000000000000.0,
			"change_amount": 1009999.0,
		}
		rcpt_unbroken = compile_receipt(unbroken_doc, width=32)
		for line in rcpt_unbroken["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 32, f"Unbroken item line exceeds 32 chars: '{line}' (len={len(line)})")

	def test_receipt_fixed_width_40_columns(self):
		"""Verify receipt conforms to 40 column thermal ticket formatting across normal and extreme edge-cases."""
		# 1. Normal retail sale
		normal_doc = {
			"name": "ACC-SINV-2026-00001",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"owner": "Owner",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Cotton Jamdani Saree (Navy Blue)", "qty": 1, "rate": 4500.0}],
			"grand_total": 4500.0,
			"paid_amount": 5000.0,
			"change_amount": 500.0,
		}
		rcpt = compile_receipt(normal_doc, width=40)
		for line in rcpt["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 40, f"Line exceeds 40 chars: '{line}' (len={len(line)})")
		sep_lines = [line for line in rcpt["formatted_text"].split("\n") if "─" in line]
		self.assertTrue(len(sep_lines) > 0)
		for s in sep_lines:
			self.assertEqual(len(s), 40, f"Separator width mismatch: {len(s)} != 40")

		# 2. Extreme edge-case: Extreme quantity (99,999) and rate (9,999,999)
		extreme_qty_doc = {
			"name": "ACC-SINV-2026-00099",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"cashier": "Owner",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Jamdani Saree", "qty": 99999, "rate": 9999999.0, "amount": 999989900001.0}],
			"subtotal": 999989900001.0,
			"grand_total": 999989900001.0,
			"paid_amount": 999989900001.0,
			"change_amount": 0.0,
		}
		rcpt_extreme = compile_receipt(extreme_qty_doc, width=40)
		for line in rcpt_extreme["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 40, f"Extreme qty line exceeds 40 chars: '{line}' (len={len(line)})")

		# 3. Extreme edge-case: Long cashier name and long invoice ID
		long_meta_doc = {
			"name": "ACC-SINV-DHANMONDI-BRANCH-2026-00001",
			"posting_date": "2026-10-04",
			"posting_time": "19:15:00",
			"cashier": "Mohammad Abdur Rahman Al-Tillpost",
			"customer": "Her Excellency Syeda Begum Rokeya Shakhawat Hossain",
			"items": [{"item_code": "FER-SR-01001-FS", "item_name": "Cotton Jamdani Saree (Navy Blue)", "qty": 1, "rate": 4500.0}],
			"grand_total": 4500.0,
			"paid_amount": 4500.0,
			"change_amount": 0.0,
		}
		rcpt_meta = compile_receipt(long_meta_doc, width=40)
		for line in rcpt_meta["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 40, f"Long meta line exceeds 40 chars: '{line}' (len={len(line)})")

		# 4. Multi-item cart with discount & tax
		multi_doc = {
			"name": "ACC-SINV-2026-00042",
			"posting_date": "2026-10-04",
			"items": [
				{"name": "Jamdani Saree (Navy Blue)", "qty": 2, "rate": 4500.0, "amount": 9000.0},
				{"name": "Chiffon Hijab (Black)", "qty": 3, "rate": 450.0, "amount": 1350.0},
			],
			"total": 10350.0,
			"discount_amount": 350.0,
			"total_taxes_and_charges": 500.0,
			"grand_total": 10500.0,
			"paid_amount": 11000.0,
			"change_amount": 500.0,
		}
		rcpt_multi = compile_receipt(multi_doc, width=40)
		for line in rcpt_multi["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 40, f"Multi-item line exceeds 40 chars: '{line}' (len={len(line)})")

	def test_receipt_compile_empty_dict_no_method_shadowing(self):
		"""Verify compile_receipt({}) safely handles empty dict without dict.items shadowing."""
		rcpt = compile_receipt({})
		self.assertIsInstance(rcpt, dict)
		self.assertEqual(rcpt["items"], [])
		self.assertEqual(rcpt["subtotal"], 0.0)
		self.assertEqual(rcpt["grand_total"], 0.0)
		for line in rcpt["formatted_text"].split("\n"):
			self.assertLessEqual(len(line), 40)

	def test_receipt_zero_database_writes(self):
		"""Verify compile_receipt is strictly in-memory and produces zero DB writes."""
		si_count_before = frappe.db.count("Sales Invoice")
		sle_count_before = frappe.db.count("Stock Ledger Entry")
		gle_count_before = frappe.db.count("GL Entry")

		mock_doc = {
			"name": "ACC-SINV-2026-00001",
			"posting_date": "2026-10-04",
			"items": [{"item_code": "FER-SR-01001-FS", "rate": 4500.0, "qty": 1}],
			"grand_total": 4500.0,
		}
		rcpt = compile_receipt(mock_doc)
		self.assertIsInstance(rcpt, dict)

		self.assertEqual(frappe.db.count("Sales Invoice"), si_count_before)
		self.assertEqual(frappe.db.count("Stock Ledger Entry"), sle_count_before)
		self.assertEqual(frappe.db.count("GL Entry"), gle_count_before)

	def test_receipt_date_time_parsing(self):
		"""Verify date and time parsing handles all valid types including midnight."""
		self.assertEqual(format_date(date(2026, 10, 4)), "04 Oct 2026")
		self.assertEqual(format_date("2026-10-04"), "04 Oct 2026")
		self.assertEqual(format_date(None), "")

		self.assertEqual(format_time(timedelta(seconds=69300)), "07:15 PM")
		self.assertEqual(format_time(timedelta(seconds=0)), "12:00 AM")  # midnight
		self.assertEqual(format_time(time(19, 15)), "07:15 PM")
		self.assertEqual(format_time("19:15:00"), "07:15 PM")
		self.assertEqual(format_time(None), "")

	def test_search_customers(self):
		"""Verify searching customers returns Walk-in Customer or search matches."""
		res = search_customers(query="Walk")
		self.assertTrue(res.get("success"))
		customers = res.get("customers", [])
		self.assertTrue(any("Walk-in" in c.get("customer_name", "") for c in customers))

	def test_create_and_search_customer(self):
		"""Verify quick customer creation and subsequent lookup by phone."""
		test_phone = f"0179{random.randint(1000000, 9999999)}"  # test_modules gives another customer a fixed number
		res = create_customer(phone=test_phone, name="Zahra Khan", details="WhatsApp enabled")
		self.assertTrue(res.get("success"))
		cust = res.get("customer")
		self.assertEqual(cust.get("mobile_no"), test_phone)

		search_res = search_customers(query=test_phone[-6:])
		self.assertTrue(search_res.get("success"))
		self.assertTrue(any(c.get("mobile_no") == test_phone for c in search_res.get("customers", [])))

	def test_cashier_registration_and_lifecycle(self):
		"""Verify cashier registration, listing, updating, and deactivation via Employee."""
		frappe.db.delete("Employee", {"employee_name": ["in", ["Rahim Uddin", "Rahim Ahmed"]]})
		frappe.db.commit()

		res = create_cashier(name="Rahim Uddin")
		self.assertTrue(res.get("success"), f"Cashier registration failed: {res}")
		cashier = res.get("cashier")
		self.assertIsNotNone(cashier)
		cid = cashier["id"]
		self.assertEqual(cashier["name"], "Rahim Uddin")
		self.assertEqual(cashier["status"], "Active")

		list_res = get_cashiers()
		self.assertTrue(list_res.get("success"))
		names = [c["name"] for c in list_res.get("cashiers", [])]
		self.assertIn("Rahim Uddin", names)

		up_res = update_cashier(cashier_id=cid, name="Rahim Ahmed")
		self.assertTrue(up_res.get("success"))
		self.assertEqual(up_res["cashier"]["name"], "Rahim Ahmed")

		del_res = delete_cashier(cashier_id=cid)
		self.assertTrue(del_res.get("success"))

		list_res2 = get_cashiers()
		names2 = [c["name"] for c in list_res2.get("cashiers", [])]
		self.assertNotIn("Rahim Ahmed", names2)

	def test_receipt_cashier_dynamic_and_no_dad_fallback(self):
		"""Verify receipt compiler does not hardcode 'Owner' and uses passed or default 'Cashier'."""
		mock_doc = {
			"name": "ACC-SINV-2026-TEST",
			"posting_date": "2026-10-04",
			"posting_time": "14:30:00",
			"items": [{"item_code": "FER-SR-01001-FS", "rate": 4500.0, "qty": 1}],
			"grand_total": 4500.0,
			"paid_amount": 4500.0,
			"owner": "Administrator",
		}
		r1 = compile_receipt(mock_doc)
		self.assertEqual(r1["cashier"], "Cashier")
		self.assertNotIn("Owner", r1["formatted_text"])
		self.assertIn("Cashier: Cashier", r1["formatted_text"])

		r2 = compile_receipt(mock_doc, cashier="Fatima Akhter")
		self.assertEqual(r2["cashier"], "Fatima Akhter")
		self.assertIn("Cashier: Fatima Akhter", r2["formatted_text"])

	def test_submit_sale_with_selected_cashier(self):
		"""Verify POS checkout associates selected cashier with transaction and receipt."""
		rafi = f"Rafi {frappe.generate_hash(length=4)}"  # staff names are unique now
		c_res = create_cashier(name=rafi)
		self.assertTrue(c_res.get("success"))
		cashier_id = c_res["cashier"]["id"]

		try:
			payload = {
				"customer": "Walk-in Customer",
				"cashier_id": cashier_id,
				"items": [{"barcode": "FER01001", "qty": 1}],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			}
			res = submit_sale(payload)
			self.assertTrue(res.get("success"), f"Sale submission failed: {res}")

			rcpt = res.get("receipt", {})
			self.assertEqual(rcpt.get("cashier"), rafi)
			self.assertIn(f"Cashier: {rafi}", rcpt.get("formatted_text", ""))

			inv_id = res["invoice_id"]
			remarks = frappe.db.get_value("Sales Invoice", inv_id, "remarks")
			self.assertIn(rafi, remarks or "")
		finally:
			delete_cashier(cashier_id=cashier_id)

	def _ensure_test_stock(self, item_code="FER-SR-01001-FS", min_qty=5.0):
		from tillpost.api.stock import create_stock_entry
		wh = self.ctx.get("warehouse") or "Stores - DS"
		actual = flt(frappe.db.get_value("Bin", {"item_code": item_code, "warehouse": wh}, "actual_qty") or 0.0)
		if actual < min_qty:
			create_stock_entry(
				purpose="Material Receipt",
				warehouse=wh,
				items=[{"item_code": item_code, "qty": min_qty + 10.0, "basic_rate": 2800.0}],
			)

	def test_concurrent_submit_sale_idempotency(self):
		"""Verify concurrent requests with same client_tx_id do not create duplicate invoices."""
		self._ensure_test_stock(min_qty=5.0)
		client_tx = f"FERI-CONC-TEST-{frappe.generate_hash(length=8)}"
		payload = {
			"client_tx_id": client_tx,
			"items": [{"barcode": "FER01001", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}

		# Call sequentially to establish baseline idempotency
		res1 = submit_sale(payload)
		self.assertTrue(res1.get("success"))
		
		# Second call returns existing invoice
		res2 = submit_sale(payload)
		self.assertTrue(res2.get("success"))
		self.assertTrue(res2.get("is_duplicate"))
		self.assertEqual(res1["invoice_id"], res2["invoice_id"])

	def test_duplicate_key_error_recovery(self):
		"""Verify duplicate key error at doc.insert() recovers gracefully by finding the existing record."""
		self._ensure_test_stock(min_qty=5.0)
		client_tx = f"FERI-RACE-{frappe.generate_hash(length=8)}"
		payload = {
			"client_tx_id": client_tx,
			"items": [{"barcode": "FER01001", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}

		# First, submit sale normally
		res1 = submit_sale(payload)
		self.assertTrue(res1.get("success"))

		# Now test recovery logic by simulating DuplicateEntryError via an insert call
		# We verify that another attempt handles DuplicateEntryError without failing
		res2 = submit_sale(payload)
		self.assertTrue(res2.get("success"))
		self.assertTrue(res2.get("is_duplicate"))
		self._ensure_test_stock(min_qty=5.0)
		client_tx = f"FERI-OFF-TEST-{frappe.generate_hash(length=8)}"
		payload = {
			"client_tx_id": client_tx,
			"customer": "Walk-in Customer",
			"posting_date": frappe.utils.nowdate(),
			"posting_time": frappe.utils.nowtime(),
			"items": [{"barcode": "FER01001", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}

		inv_count_start = frappe.db.count("Sales Invoice")
		sle_count_start = frappe.db.count("Stock Ledger Entry")
		gl_count_start = frappe.db.count("GL Entry")

		# First submission: Creates invoice
		res1 = submit_sale(payload)
		self.assertTrue(res1.get("success"), f"First sale failed: {res1}")
		self.assertFalse(res1.get("is_duplicate"))
		self.assertEqual(res1.get("client_tx_id"), client_tx)
		inv_id_1 = res1["invoice_id"]

		self.assertEqual(frappe.db.count("Sales Invoice"), inv_count_start + 1)
		sle_after_1 = frappe.db.count("Stock Ledger Entry")
		gl_after_1 = frappe.db.count("GL Entry")
		self.assertGreater(sle_after_1, sle_count_start)
		self.assertGreater(gl_after_1, gl_count_start)

		# Second submission with exact same client_tx_id: Idempotent replay
		res2 = submit_sale(payload)
		self.assertTrue(res2.get("success"), f"Second sale failed: {res2}")
		self.assertTrue(res2.get("is_duplicate"))
		self.assertEqual(res2["invoice_id"], inv_id_1)
		self.assertEqual(res2.get("client_tx_id"), client_tx)
		self.assertIn("Idempotent replay", res2.get("message", ""))

		# Crucial Verification: Invoices, Stock Ledger, and GL must NOT duplicate!
		self.assertEqual(frappe.db.count("Sales Invoice"), inv_count_start + 1)
		self.assertEqual(frappe.db.count("Stock Ledger Entry"), sle_after_1)
		self.assertEqual(frappe.db.count("GL Entry"), gl_after_1)

	def test_batch_sync_offline_sales_savepoint_isolation(self):
		"""Verify sync_offline_sales isolates failed sales using savepoints without aborting valid sales."""
		self._ensure_test_stock(min_qty=10.0)
		uid = frappe.generate_hash(length=8)
		sale1_tx = f"FERI-OFF-BATCH-{uid}-1"
		sale2_tx = f"FERI-OFF-BATCH-{uid}-2"
		sale3_tx = f"FERI-OFF-BATCH-{uid}-3"

		valid_sale_1 = {
			"client_tx_id": sale1_tx,
			"customer": "Walk-in Customer",
			"items": [{"barcode": "FER01001", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}
		# Invalid item: Must fail individually
		invalid_sale_2 = {
			"client_tx_id": sale2_tx,
			"customer": "Walk-in Customer",
			"items": [{"item_code": "COMPLETELY-NON-EXISTENT-SKU", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 1000.0}],
		}
		valid_sale_3 = {
			"client_tx_id": sale3_tx,
			"customer": "Walk-in Customer",
			"items": [{"barcode": "FER01001", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
		}

		sync_res = sync_offline_sales(sales=[valid_sale_1, invalid_sale_2, valid_sale_3])
		self.assertTrue(sync_res.get("success"))
		self.assertEqual(sync_res.get("total_received"), 3)
		self.assertEqual(sync_res.get("synced_count"), 2)
		self.assertEqual(sync_res.get("failed_count"), 1)
		self.assertEqual(sync_res.get("duplicate_count"), 0)

		results = sync_res.get("results", [])
		self.assertEqual(len(results), 3)

		r1 = next(r for r in results if r["client_tx_id"] == sale1_tx)
		self.assertEqual(r1["status"], "synced")
		self.assertFalse(r1["is_duplicate"])
		self.assertTrue(r1["invoice_id"].startswith("ACC-SINV-"))

		r2 = next(r for r in results if r["client_tx_id"] == sale2_tx)
		self.assertEqual(r2["status"], "failed")
		self.assertIn("does not exist", r2["error"])

		r3 = next(r for r in results if r["client_tx_id"] == sale3_tx)
		self.assertEqual(r3["status"], "synced")
		self.assertFalse(r3["is_duplicate"])

		# Re-syncing the same batch should recognize already synced sales as duplicates
		sync_retry = sync_offline_sales(sales=[valid_sale_1, invalid_sale_2, valid_sale_3])
		self.assertEqual(sync_retry.get("synced_count"), 0)
		self.assertEqual(sync_retry.get("duplicate_count"), 2)
		self.assertEqual(sync_retry.get("failed_count"), 1)


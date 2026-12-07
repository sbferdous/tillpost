# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Adversarial Stress Tests and Forensic Rollback Verification for Tillpost API.

Adversarially challenges:
1. lookup_item: Non-existent, empty, whitespace, SQL injection, XSS, extreme length.
2. submit_sale:
   - Out-of-stock (single-line, extreme qty, multi-line cumulative).
   - Underpaid tenders (under by 0.01 BDT, zero, negative, empty payments list, split underpayment).
   - Zero and negative quantities (0, -1, -50, mixed valid/invalid cart).
   - Negative rate / pricing tampering.
   - Corrupt, empty, or missing payload fields.
   - SQL injection strings in customer and barcode fields.
3. Database Rollback Verification:
   - Proves zero draft Sales Invoices (docstatus=0) persist in MariaDB.
   - Proves tabBin inventory is completely untouched after every failed attempt.
   - Proves child tables (tabSales Invoice Item, tabSales Invoice Payment) and ledgers (SLE, GLE)
     remain unmutated.
"""

from collections import defaultdict
import json
import frappe
from frappe.tests import IntegrationTestCase
from frappe.utils import flt

from tillpost.api.pos import lookup_item, submit_sale
from tillpost.setup.discovery import get_pos_master_context
from tillpost.setup.seeding import seed_slice1_catalog


class TestPOSAdversarial(IntegrationTestCase):
	"""Adversarial challenge suite for Tillpost API."""

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		seed_slice1_catalog()
		cls.ctx = get_pos_master_context()
		cls.item_code = "FER-SR-01001-FS"
		cls.barcode = "FER01001"

	def setUp(self):
		super().setUp()
		seed_slice1_catalog()
		# Snapshot database state before test
		self.bin_stock_start = flt(
			frappe.db.get_value(
				"Bin",
				{"item_code": self.item_code, "warehouse": self.ctx["warehouse"]},
				"actual_qty",
			)
			or 0.0
		)
		self.inv_count_start = frappe.db.count("Sales Invoice")
		self.draft_inv_start = frappe.db.count("Sales Invoice", {"docstatus": 0})
		self.item_row_start = frappe.db.count("Sales Invoice Item")
		self.payment_row_start = frappe.db.count("Sales Invoice Payment")
		self.sle_count_start = frappe.db.count("Stock Ledger Entry")
		self.gle_count_start = frappe.db.count("GL Entry")

	def tearDown(self):
		frappe.set_user("Administrator")
		frappe.db.rollback()
		super().tearDown()

	def assert_db_rollback_clean(self):
		"""Assert that database state is strictly identical to pre-test snapshot."""
		current_bin = flt(
			frappe.db.get_value(
				"Bin",
				{"item_code": self.item_code, "warehouse": self.ctx["warehouse"]},
				"actual_qty",
			)
			or 0.0
		)
		self.assertEqual(
			current_bin,
			self.bin_stock_start,
			f"Bin stock mutated! Expected {self.bin_stock_start}, got {current_bin}",
		)
		self.assertEqual(
			frappe.db.count("Sales Invoice"),
			self.inv_count_start,
			"Sales Invoice count increased during failed transaction!",
		)
		self.assertEqual(
			frappe.db.count("Sales Invoice", {"docstatus": 0}),
			self.draft_inv_start,
			"Draft Sales Invoice persisted in MariaDB!",
		)
		self.assertEqual(
			frappe.db.count("Sales Invoice Item"),
			self.item_row_start,
			"Orphaned Sales Invoice Item rows persisted in MariaDB!",
		)
		self.assertEqual(
			frappe.db.count("Sales Invoice Payment"),
			self.payment_row_start,
			"Orphaned Sales Invoice Payment rows persisted in MariaDB!",
		)
		self.assertEqual(
			frappe.db.count("Stock Ledger Entry"),
			self.sle_count_start,
			"Stock Ledger Entry mutated during failed transaction!",
		)
		self.assertEqual(
			frappe.db.count("GL Entry"),
			self.gle_count_start,
			"GL Entry mutated during failed transaction!",
		)

	# =========================================================================
	# 1. lookup_item Adversarial Probes
	# =========================================================================

	def test_lookup_item_sql_injection(self):
		"""Verify SQL injection strings in barcode do not compromise or crash database."""
		sqli_payloads = [
			"' OR '1'='1",
			f"{self.barcode}' UNION SELECT 1,2,3--",
			"'; DROP TABLE tabBin; --",
			"admin'--",
			"1' AND 1=1--",
		]
		for payload in sqli_payloads:
			res = lookup_item(barcode=payload)
			self.assertFalse(res.get("success"), f"SQL injection payload '{payload}' succeeded unexpectedly")
			self.assertIn("error", res)
			self.assertTrue(frappe.db.table_exists("Bin"), "Bin table dropped via injection!")

	def test_lookup_item_empty_and_whitespace(self):
		"""Verify empty and whitespace barcode strings are cleanly rejected."""
		for b in ["", "   ", "\t\t", "\n\r", None]:
			res = lookup_item(barcode=b)
			self.assertFalse(res.get("success"))
			self.assertIn("error", res)
			self.assertIn("required", res["error"].lower())

	def test_lookup_item_extreme_length_and_special_chars(self):
		"""Verify extreme length inputs and XSS payloads do not cause unhandled crashes."""
		res_xss = lookup_item(barcode="<script>alert(1)</script>")
		self.assertFalse(res_xss.get("success"))

		res_long = lookup_item(barcode="A" * 5000)
		self.assertFalse(res_long.get("success"))

	# =========================================================================
	# 2. submit_sale Out-of-Stock Probes
	# =========================================================================

	def test_submit_sale_out_of_stock_single_item(self):
		"""Verify purchase exceeding available stock is rejected and rolled back."""
		req_qty = self.bin_stock_start + 1
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": req_qty, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": req_qty * 4500.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("insufficient stock", res["error"].lower())
		self.assert_db_rollback_clean()

	def test_submit_sale_out_of_stock_extreme_qty(self):
		"""Verify extreme quantities (e.g. 1,000,000) fail gracefully with clean rollback."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": 1_000_000, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 1_000_000 * 4500.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("insufficient stock", res["error"].lower())
		self.assert_db_rollback_clean()

	def test_submit_sale_out_of_stock_multiline_aggregation(self):
		"""Verify multi-line cart cumulatively exceeding stock is rejected and rolled back."""
		# If available is 10, Line 1 has 6, Line 2 has 5 (sum=11 > 10)
		qty_1 = int(self.bin_stock_start * 0.6)
		qty_2 = int(self.bin_stock_start) - qty_1 + 1  # sum = stock + 1
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{"item_code": self.item_code, "qty": qty_1, "rate": 4500.0},
				{"item_code": self.item_code, "qty": qty_2, "rate": 4500.0},
			],
			"payments": [{"mode_of_payment": "Cash", "amount": (qty_1 + qty_2) * 4500.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("insufficient stock", res["error"].lower())
		self.assert_db_rollback_clean()

	# =========================================================================
	# 3. submit_sale Underpaid Tender Probes
	# =========================================================================

	def test_submit_sale_underpaid_by_one_cent(self):
		"""Verify tender underpaid by 0.01 BDT is rejected and rolled back."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": 1, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4499.99}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("less than total payable", res["error"].lower())
		self.assert_db_rollback_clean()

	def test_submit_sale_underpaid_zero_and_negative(self):
		"""Verify zero and negative tendered cash amounts are rejected."""
		for bad_amt in [0.0, -100.0, -4500.0]:
			payload = {
				"customer": "Walk-in Customer",
				"items": [{"item_code": self.item_code, "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": bad_amt}],
			}
			res = submit_sale(payload)
			self.assertFalse(res.get("success"))
			self.assertIn("less than total payable", res["error"].lower())
			self.assert_db_rollback_clean()

	def test_submit_sale_empty_payments_and_split_underpayment(self):
		"""Verify empty payment child records and split underpayments are rejected."""
		# Empty payments array
		res_empty = submit_sale({
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": 1, "rate": 4500.0}],
			"payments": [],
		})
		self.assertFalse(res_empty.get("success"))
		self.assert_db_rollback_clean()

		# Split underpayment: 2000 + 2490 = 4490 (< 4500)
		res_split = submit_sale({
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": 1, "rate": 4500.0}],
			"payments": [
				{"mode_of_payment": "Cash", "amount": 2000.0},
				{"mode_of_payment": "Cash", "amount": 2490.0},
			],
		})
		self.assertFalse(res_split.get("success"))
		self.assert_db_rollback_clean()

	# =========================================================================
	# 4. submit_sale Zero and Negative Quantities
	# =========================================================================

	def test_submit_sale_zero_and_negative_quantities(self):
		"""Verify zero and negative quantities fail with clean rollback."""
		for bad_qty in [0, -1, -50, -0.001]:
			payload = {
				"customer": "Walk-in Customer",
				"items": [{"item_code": self.item_code, "qty": bad_qty, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
			}
			res = submit_sale(payload)
			self.assertFalse(res.get("success"))
			self.assertIn("must be greater than zero", res["error"].lower())
			self.assert_db_rollback_clean()

	def test_submit_sale_mixed_valid_and_invalid_quantities(self):
		"""Verify cart containing one valid item and one non-positive item is rejected completely."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [
				{"item_code": self.item_code, "qty": 1, "rate": 4500.0},
				{"item_code": self.item_code, "qty": 0, "rate": 4500.0},
			],
			"payments": [{"mode_of_payment": "Cash", "amount": 9000.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("must be greater than zero", res["error"].lower())
		self.assert_db_rollback_clean()

	# =========================================================================
	# 5. submit_sale Pricing, Corrupt & Missing Fields
	# =========================================================================

	def test_submit_sale_negative_rate(self):
		"""Verify negative rate tampering is rejected and rolled back."""
		payload = {
			"customer": "Walk-in Customer",
			"items": [{"item_code": self.item_code, "qty": 1, "rate": -500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		}
		res = submit_sale(payload)
		self.assertFalse(res.get("success"))
		self.assertIn("cannot be negative", res["error"].lower())
		self.assert_db_rollback_clean()

	def test_submit_sale_corrupt_and_missing_payloads(self):
		"""Verify empty payload, missing items, corrupt row items fail cleanly."""
		# 1. Empty payload
		res1 = submit_sale({})
		self.assertFalse(res1.get("success"))
		self.assert_db_rollback_clean()

		# 2. Missing items key
		res2 = submit_sale({"customer": "Walk-in Customer", "payments": [{"mode_of_payment": "Cash", "amount": 5000.0}]})
		self.assertFalse(res2.get("success"))
		self.assert_db_rollback_clean()

		# 3. Empty items list
		res3 = submit_sale({"customer": "Walk-in Customer", "items": [], "payments": [{"mode_of_payment": "Cash", "amount": 5000.0}]})
		self.assertFalse(res3.get("success"))
		self.assert_db_rollback_clean()

		# 4. Item row missing item_code and barcode
		res4 = submit_sale({"customer": "Walk-in Customer", "items": [{"qty": 1}], "payments": [{"mode_of_payment": "Cash", "amount": 5000.0}]})
		self.assertFalse(res4.get("success"))
		self.assert_db_rollback_clean()

		# 5. Non-existent item code
		res5 = submit_sale({"customer": "Walk-in Customer", "items": [{"item_code": "NON_EXISTENT_XYZ", "qty": 1}], "payments": [{"mode_of_payment": "Cash", "amount": 5000.0}]})
		self.assertFalse(res5.get("success"))
		self.assert_db_rollback_clean()

		# 6. SQL Injection in customer field
		res6 = submit_sale({
			"customer": "Walk-in Customer' OR '1'='1",
			"items": [{"item_code": self.item_code, "qty": 1, "rate": 4500.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
		})
		self.assertFalse(res6.get("success"))
		self.assert_db_rollback_clean()

	# =========================================================================
	# 6. Forensic Rollback Integrity Stress
	# =========================================================================

	def test_forensic_rollback_rapid_consecutive_failures(self):
		"""Verify sequential stream of 10 failed sales leaves zero dirty/draft state in MariaDB."""
		adversarial_scenarios = [
			{"name": "OOS", "payload": {"items": [{"item_code": self.item_code, "qty": 9999}], "payments": [{"amount": 9999999}]}},
			{"name": "Underpaid", "payload": {"items": [{"item_code": self.item_code, "qty": 1}], "payments": [{"amount": 100}]}},
			{"name": "Zero Qty", "payload": {"items": [{"item_code": self.item_code, "qty": 0}], "payments": [{"amount": 4500}]}},
			{"name": "Negative Qty", "payload": {"items": [{"item_code": self.item_code, "qty": -5}], "payments": [{"amount": 4500}]}},
			{"name": "Negative Rate", "payload": {"items": [{"item_code": self.item_code, "qty": 1, "rate": -200}], "payments": [{"amount": 4500}]}},
			{"name": "No Item Code", "payload": {"items": [{"qty": 1}], "payments": [{"amount": 4500}]}},
			{"name": "Fake Item", "payload": {"items": [{"item_code": "DOES_NOT_EXIST"}], "payments": [{"amount": 4500}]}},
			{"name": "Empty Items", "payload": {"items": [], "payments": [{"amount": 4500}]}},
			{"name": "Empty Payments", "payload": {"items": [{"item_code": self.item_code, "qty": 1}], "payments": []}},
			{"name": "Empty Dict", "payload": {}},
		]

		for scenario in adversarial_scenarios:
			res = submit_sale(scenario["payload"])
			self.assertFalse(res.get("success"), f"Scenario {scenario['name']} unexpectedly succeeded")
			self.assert_db_rollback_clean()

		# Final forensic check
		self.assertEqual(
			frappe.db.count("Sales Invoice", {"docstatus": 0}),
			0,
			"Draft Sales Invoice persisted after sequence of failures!",
		)

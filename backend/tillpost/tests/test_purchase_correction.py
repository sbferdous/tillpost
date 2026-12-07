# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Purchase memo corrections, return posting-time buffer, root-group sizes, and code stems."""

from types import SimpleNamespace
from unittest.mock import patch

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import add_to_date, cint, flt, get_datetime, now_datetime

from tillpost.api.pos import submit_sale
from tillpost.api.purchases import correct_purchase_invoice, create_purchase_intake
from tillpost.api.size_profiles import get_sizes_for_category, validate_size_for_category
from tillpost.api.utils import code_stem, ensure_return_after_original

_APPROVED = patch("tillpost.api.auth.is_master_authorized", return_value=True)


def _memo(rate: float = 100000.0, qty: int = 2) -> dict:
	res = create_purchase_intake(
		supplier="QA Correction Supplier",
		bill_no="QA-CORR-1",
		items=[{"item_name": "QA Correction Lawn", "category": "Kameez", "is_pending": True, "qty": qty, "rate": rate}],
		payment_status="Paid",
		mode_of_payment="Cash",
	)
	assert res.get("success"), res
	return res


class TestPurchaseCorrection(FrappeTestCase):
	def test_requires_supervisor_approval(self):
		res = correct_purchase_invoice(invoice_id="ANY", action="void", reason="typo fix")
		self.assertFalse(res["success"])
		self.assertTrue(res.get("requires_master_control"))

	def test_amend_fixes_extra_zero_and_keeps_memo_paid(self):
		memo = _memo()
		row = frappe.get_doc("Purchase Invoice", memo["invoice_id"]).items[0]
		with _APPROVED:
			res = correct_purchase_invoice(
				invoice_id=memo["invoice_id"],
				action="amend",
				reason="Typed 100000 instead of 10000",
				items=[{"purchase_invoice_item": row.name, "qty": 2, "rate": 10000}],
			)
		self.assertTrue(res["success"], res)
		self.assertEqual(frappe.db.get_value("Purchase Invoice", memo["invoice_id"], "docstatus"), 2)
		amended = frappe.get_doc("Purchase Invoice", res["amended_invoice"])
		self.assertEqual(amended.docstatus, 1)
		self.assertEqual(amended.amended_from, memo["invoice_id"])
		self.assertEqual(flt(amended.items[0].rate), 10000)
		self.assertEqual(flt(amended.paid_amount), flt(amended.grand_total))
		self.assertEqual(flt(amended.outstanding_amount), 0)

		with _APPROVED:  # clean up: void the amended memo too
			self.assertTrue(correct_purchase_invoice(invoice_id=amended.name, action="void", reason="test cleanup")["success"])

	def test_amend_rejects_no_change_and_unknown_rows(self):
		memo = _memo(rate=500)
		row = frappe.get_doc("Purchase Invoice", memo["invoice_id"]).items[0]
		with _APPROVED:
			same = correct_purchase_invoice(
				invoice_id=memo["invoice_id"], action="amend", reason="no change",
				items=[{"purchase_invoice_item": row.name, "qty": 2, "rate": 500}],
			)
			bogus = correct_purchase_invoice(
				invoice_id=memo["invoice_id"], action="amend", reason="bad row",
				items=[{"purchase_invoice_item": "nope", "qty": 1, "rate": 1}],
			)
			self.assertFalse(same["success"])
			self.assertFalse(bogus["success"])
			self.assertEqual(frappe.db.get_value("Purchase Invoice", memo["invoice_id"], "docstatus"), 1)
			correct_purchase_invoice(invoice_id=memo["invoice_id"], action="void", reason="test cleanup")


	def test_sold_out_memo_is_locked_until_supervisor_override(self):
		code = "QA-CORR-SOLD-01"
		if not frappe.db.exists("Item", code):
			frappe.get_doc({
				"doctype": "Item", "item_code": code, "item_name": "QA Sold Out Hijab", "item_group": "All Item Groups",
				"stock_uom": "Nos", "is_stock_item": 1, "is_sales_item": 1, "is_purchase_item": 1,
			}).insert(ignore_permissions=True)
		memo = create_purchase_intake(
			supplier="QA Correction Supplier", bill_no="QA-CORR-2",
			items=[{"item_code": code, "qty": 1, "rate": 100000}], payment_status="Paid", mode_of_payment="Cash",
		)
		self.assertTrue(memo["success"], memo)
		stock = int(frappe.db.sql("select sum(actual_qty) from tabBin where item_code=%s", code)[0][0])
		sale = submit_sale({"customer": "Walk-in Customer", "items": [{"item_code": code, "qty": stock, "rate": 500}],
		                    "payments": [{"mode_of_payment": "Cash", "amount": 500 * stock}]})
		self.assertTrue(sale["success"], sale)
		row = frappe.get_doc("Purchase Invoice", memo["invoice_id"]).items[0].name
		fix = {"invoice_id": memo["invoice_id"], "action": "amend", "reason": "Typed 100000 instead of 10000",
		       "items": [{"purchase_invoice_item": row, "qty": 1, "rate": 10000}]}

		with _APPROVED:
			locked = correct_purchase_invoice(**fix)
			self.assertFalse(locked["success"])
			self.assertTrue(locked.get("locked"))
			self.assertNotIn("<a", locked["error"])
			self.assertEqual(frappe.db.get_value("Purchase Invoice", memo["invoice_id"], "docstatus"), 1)

			shrink = correct_purchase_invoice(**{**fix, "override_stock_lock": 1,
			                                    "items": [{"purchase_invoice_item": row, "qty": 0.5, "rate": 10000}]})
			self.assertFalse(shrink["success"])

			done = correct_purchase_invoice(**fix, override_stock_lock=1)
		self.assertTrue(done["success"], done)
		self.assertEqual(flt(frappe.db.get_value("Purchase Invoice", done["amended_invoice"], "grand_total")), 10000)
		self.assertEqual(frappe.db.sql("select count(*) from tabBin where item_code=%s and actual_qty<0", code)[0][0], 0)
		self.assertEqual(cint(frappe.db.get_single_value("Stock Settings", "allow_negative_stock")), 0)


class TestReturnPostingBuffer(FrappeTestCase):
	def test_return_is_pinned_after_a_future_dated_original(self):
		future = add_to_date(now_datetime(), minutes=5)
		orig = SimpleNamespace(posting_date=future.date(), posting_time=future.strftime("%H:%M:%S"))
		ret = SimpleNamespace()
		ensure_return_after_original(ret, orig)
		posted = get_datetime(f"{ret.posting_date} {ret.posting_time}")
		self.assertEqual(ret.set_posting_time, 1)
		self.assertGreaterEqual((posted - get_datetime(f"{orig.posting_date} {orig.posting_time}")).total_seconds(), 10)

	def test_return_uses_now_for_an_old_original(self):
		old = add_to_date(now_datetime(), days=-3)
		ret = SimpleNamespace()
		ensure_return_after_original(ret, SimpleNamespace(posting_date=old.date(), posting_time="09:00:00"))
		self.assertLess(abs((get_datetime(f"{ret.posting_date} {ret.posting_time}") - now_datetime()).total_seconds()), 5)


class TestFallbacks(FrappeTestCase):
	def test_root_group_falls_back_to_standard_apparel_sizes(self):
		sizes = [s["value"] for s in get_sizes_for_category("All Item Groups")]
		for s in ("Small", "Medium", "Large", "Extra Large"):
			self.assertIn(s, sizes)
		self.assertTrue(validate_size_for_category("All Item Groups", "Medium")[0])

	def test_code_stem_never_empty(self):
		self.assertEqual(code_stem("Cotton Lawn 3-Piece"), "COTTONLA")
		bengali = code_stem("শাড়ি")
		self.assertRegex(bengali, r"^X[0-9A-F]{5}$")
		self.assertEqual(bengali, code_stem("শাড়ি"), "stable for the same name")
		self.assertTrue(code_stem("***"))

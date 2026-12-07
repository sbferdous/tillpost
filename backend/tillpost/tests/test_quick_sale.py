# Copyright (c) 2026, Tillpost and contributors
"""A quick sale: something sold in a rush that is not in the POS yet; the typed name and price are kept on the sale."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.pos import submit_sale


class TestQuickSale(FrappeTestCase):
	def test_quick_sale_keeps_name_and_price_without_stock(self):
		tag = frappe.generate_hash(length=5)
		r = submit_sale(payload={
			"items": [{"item_code": "QUICK-SALE#1", "item_name": "Corset chondri", "qty": 2, "rate": 1500},
				{"item_code": "QUICK-SALE#2", "item_name": "Koti 3 piece", "qty": 1, "rate": 2000}],
			"payments": [{"mode_of_payment": "Cash", "amount": 5000}], "client_tx_id": f"QS-{tag}",
		})
		self.assertTrue(r["success"], r)
		rows = frappe.get_all("Sales Invoice Item", filters={"parent": r["invoice_id"]}, fields=["item_code", "item_name", "qty", "rate"], order_by="idx")
		self.assertEqual([(x.item_code, x.item_name, x.qty, x.rate) for x in rows],
			[("QUICK-SALE", "Corset chondri", 2, 1500), ("QUICK-SALE", "Koti 3 piece", 1, 2000)])
		self.assertEqual(frappe.db.get_value("Item", "QUICK-SALE", "is_stock_item"), 0)

	def test_quick_sale_needs_a_price(self):
		r = submit_sale(payload={"items": [{"item_code": "QUICK-SALE#1", "item_name": "x", "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 0}], "client_tx_id": f"QS0-{frappe.generate_hash(length=5)}"})
		self.assertFalse(r["success"])
		self.assertIn("needs its price", r.get("error", ""))

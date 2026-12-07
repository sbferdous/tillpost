# Copyright (c) 2026, Tillpost and contributors
"""A stock edit queued on a phone may be sent twice (the first reply was lost): it is booked once."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.stock import create_stock_entry


class TestStockEntryReplay(FrappeTestCase):
	def test_same_tx_id_books_once(self):
		code = frappe.get_all("Item", filters={"is_stock_item": 1, "disabled": 0, "has_variants": 0}, pluck="name", limit=1)[0]
		tx = f"phone-stock-test-{frappe.generate_hash(length=8)}"
		first = create_stock_entry(purpose="Material Receipt", items=[{"item_code": code, "qty": 1, "basic_rate": 10}], client_tx_id=tx)
		self.assertTrue(first["success"], first)
		self.addCleanup(lambda: (frappe.get_doc("Stock Entry", first["voucher_no"]).cancel(), frappe.db.commit()))
		again = create_stock_entry(purpose="Material Receipt", items=[{"item_code": code, "qty": 1, "basic_rate": 10}], client_tx_id=tx)
		self.assertTrue(again["duplicate"])
		self.assertEqual(again["voucher_no"], first["voucher_no"])
		self.assertEqual(frappe.db.count("Stock Entry", {"remarks": ["like", f"%[tx:{tx}]%"]}), 1)

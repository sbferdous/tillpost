# Copyright (c) 2026, Tillpost and contributors
"""A return gets its share of a whole-cart discount, not all of it."""

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt

from tillpost.api.customers import create_sales_return
from tillpost.api.listing import create_packet
from tillpost.api.pos import submit_sale


class TestReturnDiscount(FrappeTestCase):
	def test_partial_returns_share_the_cart_discount(self):
		tag = frappe.generate_hash(length=5)
		kurti = create_packet(name=f"Ret Kurti {tag}", item_group="All Item Groups", selling_price=1200, lines=[{"size": "", "colour": "Red", "qty": 2}])
		orna = create_packet(name=f"Ret Orna {tag}", item_group="All Item Groups", selling_price=900, lines=[{"size": "", "colour": "Red", "qty": 1}])
		k, o = kurti["packet"]["pieces"][0]["item_code"], orna["packet"]["pieces"][0]["item_code"]
		sale = submit_sale(payload={
			"items": [{"item_code": k, "qty": 2}, {"item_code": o, "qty": 1}], "discount_amount": 300,
			"payments": [{"mode_of_payment": "Cash", "amount": 3000}], "client_tx_id": f"RET-{tag}",
		})
		self.assertTrue(sale["success"], sale)
		self.assertEqual(flt(frappe.db.get_value("Sales Invoice", sale["invoice_id"], "grand_total")), 3000)

		one = create_sales_return(invoice_id=sale["invoice_id"], items=[{"item_code": k, "qty": 1}])
		self.assertTrue(one["success"], one)
		self.assertEqual(one["returned_amount"], 1091, "1,200 less its share of the 300 off (not 900)")

		rest = create_sales_return(invoice_id=sale["invoice_id"], items=[{"item_code": k, "qty": 1}, {"item_code": o, "qty": 1}])
		self.assertTrue(rest["success"], rest)
		self.assertEqual(one["returned_amount"] + rest["returned_amount"], 3000, "everything back = exactly what was paid")

	def test_refund_goes_back_the_way_it_was_paid(self):
		tag = frappe.generate_hash(length=5)
		kurti = create_packet(name=f"Split Kurti {tag}", item_group="All Item Groups", selling_price=1200, lines=[{"size": "", "colour": "Red", "qty": 1}])
		orna = create_packet(name=f"Split Orna {tag}", item_group="All Item Groups", selling_price=900, lines=[{"size": "", "colour": "Red", "qty": 1}])
		k, o = kurti["packet"]["pieces"][0]["item_code"], orna["packet"]["pieces"][0]["item_code"]
		# 2,100 paid with 1,500 cash (500 change back) + 1,100 bKash: cash really took in 1,000.
		sale = submit_sale(payload={
			"items": [{"item_code": k, "qty": 1}, {"item_code": o, "qty": 1}],
			"payments": [{"mode_of_payment": "Cash", "amount": 1500}, {"mode_of_payment": "bKash", "amount": 1100}],
			"client_tx_id": f"SPLIT-{tag}",
		})
		self.assertTrue(sale["success"], sale)

		one = create_sales_return(invoice_id=sale["invoice_id"], items=[{"item_code": k, "qty": 1}])
		self.assertTrue(one["success"], one)
		self.assertEqual(one["refunds"], [{"mode_of_payment": "Cash", "amount": 1000}, {"mode_of_payment": "bKash", "amount": 200}])
		two = create_sales_return(invoice_id=sale["invoice_id"], items=[{"item_code": o, "qty": 1}])
		self.assertTrue(two["success"], two)
		self.assertEqual(two["refunds"], [{"mode_of_payment": "bKash", "amount": 900}], "cash is used up; the rest goes back on bKash")
		self.assertEqual(two["credit_to_dues"], 0)

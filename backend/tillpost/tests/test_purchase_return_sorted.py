# Copyright (c) 2026, Tillpost and contributors
"""Returning rejected pieces to the supplier after the memo line was sorted into sizes/colours (was "Max return 0")."""

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt

from tillpost.api.purchases import (
	allocate_pending_product,
	create_purchase_exchange,
	create_purchase_intake,
	create_purchase_return,
	get_eligible_purchase_return_items,
	get_purchase_invoice_detail,
)
from tillpost.setup.discovery import discover_warehouse


class TestPurchaseReturnSorted(FrappeTestCase):
	def test_return_picks_the_sorted_pieces(self):
		wh = discover_warehouse()
		tag = frappe.generate_hash(length=5)
		r = create_purchase_intake(supplier=f"Return Test {tag}", bill_no=f"RT-{tag}", items=[
			{"item_name": f"Return Saree {tag}", "category": "Saree", "is_pending": True, "qty": 5, "rate": 1000.0}],
			expenses=[{"description": "Rickshaw fare", "amount": 200}], payment_status="Partial", amount_paid=1000, mode_of_payment="Cash")
		self.assertTrue(r["success"], r)
		self.assertEqual(r["grand_total"], 5000, "the rickshaw fare is not on the supplier's bill")
		self.assertEqual(r["outstanding_amount"], 4000)
		je = frappe.get_doc("Journal Entry", r["expense_entry"])
		self.assertEqual([(a.debit, a.credit) for a in je.accounts], [(200, 0), (0, 200)], "paid from Cash as an expense")
		inv, pnd = r["invoice_id"], r["items"][0]["item_code"]
		a = allocate_pending_product(pending_item_code=pnd, template_name=f"Return Saree {tag}", allocations=[
			{"size": "", "colour": "Red", "qty": 3, "selling_price": 1500, "buying_price": 1000},
			{"size": "", "colour": "Blue", "qty": 2, "selling_price": 1500, "buying_price": 1000}])
		self.assertTrue(a["success"], a)
		red = next(v["item_code"] for v in a["variants"] if "RED" in v["item_code"].upper())
		stock = lambda c: flt(frappe.db.get_value("Bin", {"item_code": c, "warehouse": wh}, "actual_qty"))

		line = get_eligible_purchase_return_items(invoice_id=inv)["items"][0]
		self.assertEqual(line["current_stock"], 0, "all sorted: nothing left on the memo line itself")
		self.assertEqual(line["max_returnable_qty"], 5, "the sorted pieces count")
		self.assertEqual({p["item_code"]: p["stock"] for p in line["pieces"]}[red], 3)

		too_many = create_purchase_return(invoice_id=inv, items=[{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 4,
																   "pieces": [{"item_code": red, "qty": 4}]}])
		self.assertFalse(too_many["success"])
		self.assertEqual(stock(red), 3, "a refused return changes nothing")

		ok = create_purchase_return(invoice_id=inv, remarks="rejected", items=[
			{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 2, "pieces": [{"item_code": red, "qty": 2}]}])
		self.assertTrue(ok["success"], ok)
		self.assertEqual(stock(red), 1, "the two Red pieces left the shop")
		self.assertEqual(stock(pnd), 0)
		self.assertEqual(ok["grand_total"], -2000.0, "credited against the memo at the memo's price, no rickshaw fare")
		ret = frappe.get_doc("Purchase Invoice", ok["return_invoice_id"])
		self.assertFalse(ret.is_paid, "not cash from the supplier")
		self.assertFalse(frappe.db.exists("GL Entry", {"voucher_no": ret.name, "account": ["like", "Cash%"], "is_cancelled": 0}))
		self.assertEqual(frappe.db.get_value("Purchase Invoice", inv, "outstanding_amount"), 2000, "4000 owed - 2000 returned")
		memo = get_purchase_invoice_detail(invoice_id=inv)["invoice"]
		self.assertEqual((memo["paid_amount"], memo["returned_amount"], memo["outstanding_amount"]), (1000, 2000, 2000), "5000 = paid + returned + owed")
		self.assertTrue(frappe.db.get_value("Item", pnd, "disabled"), "pending item asleep again")
		self.assertEqual(get_eligible_purchase_return_items(invoice_id=inv)["items"][0]["max_returnable_qty"], 3)

		# exchange: one Blue back, a replacement piece comes in
		blue = next(v["item_code"] for v in a["variants"] if "-BLU-" in v["item_code"].upper())
		line = get_eligible_purchase_return_items(invoice_id=inv)["items"][0]
		ex = create_purchase_exchange(return_invoice_id=inv, returned_items=[
			{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 1, "pieces": [{"item_code": blue, "qty": 1}]}],
			replacement_items=[{"item_code": red, "qty": 1, "rate": 1000}], settlement_mode="Credit")
		self.assertTrue(ex["success"], ex)
		self.assertEqual(stock(blue), 1, "the Blue piece went back")
		self.assertEqual(stock(red), 2, "the replacement came in")
		self.assertEqual(ex["net_difference"], 0)

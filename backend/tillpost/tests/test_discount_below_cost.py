# Copyright (c) 2026, Tillpost and contributors
"""Any discount down to the buying price goes through; below it needs the master password."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.listing import create_packet
from tillpost.api.pos import lookup_item, submit_sale


class TestDiscountBelowCost(FrappeTestCase):
	def test_discount_stops_at_the_buying_price(self):
		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Cost Kurti {tag}", item_group="All Item Groups", selling_price=1200, buying_price=1000, lines=[{"size": "", "colour": "Red", "qty": 3}])
		code = p["packet"]["pieces"][0]["item_code"]
		self.assertEqual(lookup_item(barcode=code)["data"]["buying_price"], 1000)

		def sell(discount):
			return submit_sale(payload={
				"items": [{"item_code": code, "qty": 1}], "discount_amount": discount,
				"payments": [{"mode_of_payment": "Cash", "amount": 1200 - discount}], "client_tx_id": f"COST-{tag}-{discount}",
			})

		self.assertTrue(sell(200)["success"], "1,200 less 200 = exactly the buying price: no password")
		below = sell(201)
		self.assertFalse(below["success"], below)
		self.assertIn("below buying price", below.get("error", ""))

	def test_offline_sale_approved_on_the_till_still_syncs(self):
		from tillpost.api.pos import sync_offline_sales

		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Offline Kurti {tag}", item_group="All Item Groups", selling_price=1200, buying_price=1000, lines=[{"size": "", "colour": "Red", "qty": 2}])
		code = p["packet"]["pieces"][0]["item_code"]
		sale = lambda tx, approved: {
			"items": [{"item_code": code, "qty": 1}], "discount_amount": 300, "payments": [{"mode_of_payment": "Cash", "amount": 900}],
			"client_tx_id": tx, **({"discount_approved": True} if approved else {}),
		}
		r = sync_offline_sales(sales=[sale(f"OFF-{tag}-1", True), sale(f"OFF-{tag}-2", False)])
		self.assertEqual([x["status"] for x in r["results"]], ["synced", "failed"], r)
		remarks = frappe.db.get_value("Sales Invoice", r["results"][0]["invoice_id"], "remarks")
		self.assertIn("approved with the password on the till", remarks)
		self.assertFalse(submit_sale(payload={**sale(f"OFF-{tag}-3", True)})["success"], "only the offline sync path trusts the till's mark")

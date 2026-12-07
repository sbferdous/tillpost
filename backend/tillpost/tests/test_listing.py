# Copyright (c) 2026, Tillpost and contributors
"""Fast listing: suggestions come from what the category already has; the cost share is one shop setting."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.listing import get_listing_hints, save_cost_estimate
from tillpost.api.products import create_product


class TestListing(FrappeTestCase):
	def test_hints_and_cost_share(self):
		tag = frappe.generate_hash(length=5)
		group = frappe.get_doc({"doctype": "Item Group", "item_group_name": f"Hint Cat {tag}", "parent_item_group": "All Item Groups"}).insert(ignore_permissions=True).name
		for name, price in [("Cotton Saree", 1500), ("Silk Saree", 2500), ("Cotton Saree", 1500)]:
			self.assertTrue(create_product(item_name=f"{name} {tag}", item_group=group, selling_price=price)["success"])
		h = get_listing_hints(item_group=group)
		self.assertEqual(sorted(h["names"]), sorted([f"Cotton Saree {tag}", f"Silk Saree {tag}"]), "each name once")
		self.assertEqual(h["prices"], [1500, 2500])
		self.assertEqual(get_listing_hints(item_group="")["names"], [])

		old = h["cost_pct"]
		self.assertFalse(save_cost_estimate(pct=0)["success"])
		self.assertEqual(save_cost_estimate(pct=62)["cost_pct"], 62)
		self.assertEqual(get_listing_hints(item_group=group)["cost_pct"], 62)
		if old:
			save_cost_estimate(pct=old)
		else:
			frappe.db.set_default("tillpost_cost_estimate_pct", "")
			frappe.db.commit()

	def test_packet_one_sticker_many_pieces(self):
		from tillpost.api.listing import create_packet
		from tillpost.api.pos import lookup_item

		tag = frappe.generate_hash(length=5)
		group = frappe.get_doc({"doctype": "Item Group", "item_group_name": f"Packet Cat {tag}", "parent_item_group": "All Item Groups"}).insert(ignore_permissions=True).name
		r = create_packet(name=f"Cotton Bra {tag}", item_group=group, selling_price=450, buying_price=0, lines=[
			{"type": "Push-up", "size": "", "colour": "Black", "qty": 3},
			{"type": "push-up", "size": "", "colour": "black", "qty": 2},  # same piece typed differently
			{"type": "", "size": "", "colour": "", "qty": 4},
		])
		self.assertTrue(r["success"], r)
		pieces = {(p["type"], p["colour"]): p for p in r["packet"]["pieces"]}
		self.assertEqual(set(pieces), {("Push-up", "Black"), ("", "")})
		self.assertEqual(pieces[("Push-up", "Black")]["stock"], 5)
		self.assertEqual(pieces[("", "")]["stock"], 4)
		self.assertEqual(pieces[("", "")]["price"], 450)

		scanned = lookup_item(barcode=r["barcode"])
		self.assertFalse(scanned["success"], "a sticker is not a piece")
		self.assertTrue(scanned["is_packet"])
		self.assertEqual(len(scanned["packet"]["pieces"]), 2)
		self.assertTrue(lookup_item(barcode=pieces[("", "")]["item_code"])["success"], "a piece itself sells normally")

		again = create_packet(name=f"Cotton Bra {tag}", item_group=group, selling_price=450, lines=[{"type": "Push-up", "colour": "Black", "qty": 1}])
		self.assertEqual(again["barcode"], r["barcode"], "same packet, same sticker")
		self.assertEqual({p["item_code"]: p["stock"] for p in again["packet"]["pieces"]}[pieces[("Push-up", "Black")]["item_code"]], 6)
		self.assertFalse(create_packet(name="x", item_group=group, selling_price=450, lines=[])["success"])

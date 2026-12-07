# Copyright (c) 2026, Tillpost and contributors
"""Fix a product in one place: a whole product saved as Standard that is Luxury, with its stickers reprinted."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.pieces import get_sticker_candidates
from tillpost.api.product_editor import get_product_editor, save_product_editor
from tillpost.api.purchases import allocate_pending_product, create_purchase_intake
from tillpost.thermal import label_bytes


def _product(colours=("White", "Pista green"), qty=2, quality="Standard"):
	"""A product sorted out of a memo line into colours, all saved with the wrong quality (the shop's real mistake)."""
	tag = frappe.generate_hash(length=4)
	name = f"{tag} MESI KHALI JAMDANI ROYAL GRACE-SL4"
	sup = frappe.get_all("Supplier", limit=1, pluck="name")[0]
	intake = create_purchase_intake(supplier=sup, payment_status="Unpaid", items=[{"item_name": name, "category": "Saree", "qty": qty * len(colours), "rate": 2200, "is_pending": True}])
	a = allocate_pending_product(pending_item_code=intake["items"][0]["item_code"], template_name=name, allocations=[
		{"size": "Free Size", "colour": c, "quality": quality, "qty": qty, "selling_price": 4500, "buying_price": 2200} for c in colours])
	assert a["success"], a
	return [v["item_code"] for v in a["variants"]], name


class TestProductEditor(FrappeTestCase):
	def test_fix_the_quality_of_a_whole_product(self):
		codes, _ = _product()
		ed = get_product_editor(item_code=codes[0])
		self.assertTrue(ed["success"], ed)
		self.assertEqual(sorted(v["quality"] for v in ed["variants"]), ["Standard", "Standard"])
		self.assertEqual(sorted(v["colour"] for v in ed["variants"]), ["Pista green", "White"])
		self.assertIn("Luxury", ed["options"]["Quality"] + ["Luxury"])
		label_bytes(labels=[{"item_code": c, "qty": 2} for c in codes], size="38x25")  # stickers already printed, saying Standard

		r = save_product_editor(item_code=codes[0], variants=[{"item_code": c, "quality": "Luxury"} for c in codes])
		self.assertTrue(r["success"], r)
		self.assertEqual(r["changed_items"], 2)
		for c in codes:
			self.assertEqual(frappe.db.get_value("Item Variant Attribute", {"parent": c, "attribute": "Quality"}, "attribute_value"), "Luxury")
			self.assertTrue(frappe.db.get_value("Item", c, "item_name").endswith(" - Luxury"), "the name follows the attribute")
			self.assertTrue(frappe.db.exists("Item", c), "item codes never change")
		self.assertTrue(frappe.db.exists("Item Attribute Value", {"parent": "Quality", "attribute_value": "Luxury"}), "a new quality is added to the list")
		self.assertEqual(r["reprint"]["count"], 4, "the four printed stickers say Standard: offered for reprint with their own numbers")
		self.assertEqual(len(r["names"]), 2)
		again = get_product_editor(item_code=codes[1])["variants"]
		self.assertEqual({v["quality"] for v in again}, {"Luxury"})
		self.assertIn("Quality: Standard → Luxury", frappe.get_all("Comment", filters={"reference_name": codes[0], "reference_doctype": "Item"}, pluck="content", order_by="creation desc")[0])
		# the sticker studio's list shows it too
		row = next(x for x in get_sticker_candidates(search=codes[0])["products"] if x["item_code"] == codes[0])
		self.assertIn("Luxury", row["details"])

	def test_one_piece_only_and_prices_and_active(self):
		codes, _ = _product()
		white = next(c for c in codes if "WHI" in c)
		r = save_product_editor(item_code=codes[0], variants=[{"item_code": white, "quality": "Luxury", "selling_price": 5200, "buying_price": 2500, "is_disabled": True}])
		self.assertTrue(r["success"], r)
		other = next(c for c in codes if c != white)
		eds = {v["item_code"]: v for v in get_product_editor(item_code=white)["variants"]}
		self.assertEqual((eds[white]["quality"], eds[white]["selling_price"], eds[white]["buying_price"], eds[white]["is_disabled"]), ("Luxury", 5200, 2500, True))
		self.assertEqual((eds[other]["quality"], eds[other]["selling_price"], eds[other]["is_disabled"]), ("Standard", 4500, False), "the other colour is untouched")

	def test_two_pieces_cannot_become_the_same_piece(self):
		codes, _ = _product(colours=("White", "Red"))
		red = next(c for c in codes if "RED" in c.upper())
		r = save_product_editor(item_code=codes[0], variants=[{"item_code": red, "colour": "White"}])  # White Standard twice
		self.assertFalse(r["success"], r)
		self.assertIn("would be the same piece", r["error"])
		self.assertEqual(frappe.db.get_value("Item Variant Attribute", {"parent": red, "attribute": "Colour"}, "attribute_value"), "Red", "a refused fix changes nothing")

	def test_barcode_is_replaced_but_never_taken_from_another_product(self):
		codes, _ = _product()
		other = _product(colours=("Red",))[0][0]
		taken = frappe.db.get_value("Item Barcode", {"parent": other}, "barcode") or "TAKEN-" + frappe.generate_hash(length=4)
		if not frappe.db.exists("Item Barcode", {"parent": other}):
			frappe.get_doc({"doctype": "Item Barcode", "parent": other, "parenttype": "Item", "parentfield": "barcodes", "barcode": taken}).insert(ignore_permissions=True)
		r = save_product_editor(item_code=codes[0], variants=[{"item_code": codes[0], "barcode": taken}])
		self.assertFalse(r["success"], r)
		self.assertIn("already belongs to", r["error"])
		new = "FIX" + frappe.generate_hash(length=6).upper()
		self.assertTrue(save_product_editor(item_code=codes[0], variants=[{"item_code": codes[0], "barcode": new}])["success"])
		self.assertEqual(frappe.get_all("Item Barcode", filters={"parent": codes[0]}, pluck="barcode"), [new], "the fix replaces the old barcode")

	def test_whole_product_fields_and_a_wrong_size(self):
		codes, name = _product()
		r = save_product_editor(item_code=codes[0], family={"item_name": f"{name} NEW", "short": "Royal Grace Luxe", "vat_rate": 5, "brand": "Aarong", "description": "Handwoven"})
		self.assertTrue(r["success"], r)
		ed = get_product_editor(item_code=codes[0])
		self.assertEqual((ed["family"]["short"], ed["family"]["vat_rate"], ed["family"]["brand"], ed["family"]["description"]), ("Royal Grace Luxe", 5.0, "Aarong", "Handwoven"))
		self.assertTrue(all(v["item_name"].startswith(f"{name} NEW - ") for v in ed["variants"]), "every piece follows the product's new name")
		bad = save_product_editor(item_code=codes[0], variants=[{"item_code": codes[0], "size": "Extra Small"}], family={"item_group": "Saree"})
		self.assertFalse(bad["success"])
		self.assertFalse(save_product_editor(item_code=codes[0], family={"vat_rate": 12})["success"], "only the shop's VAT rates")
		self.assertFalse(save_product_editor(item_code=codes[0], variants=[{"item_code": "NOT-MINE", "quality": "Luxury"}])["success"])

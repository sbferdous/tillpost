# Copyright (c) 2026, Tillpost and contributors
"""Shop-floor fixes: colour short-code clashes, re-categorising a mis-logged purchase, duplicate staff."""

import frappe
from frappe.utils import flt, nowdate
from frappe.tests.utils import FrappeTestCase

from tillpost.api.pos import create_cashier
from tillpost.api.products import fix_product_family, preview_template_variants
from tillpost.api.purchases import allocate_pending_product, create_purchase_intake


def _pending(name: str, qty: int, category: str = "Saree") -> str:
	sup = frappe.get_all("Supplier", limit=1, pluck="name")[0]
	create_purchase_intake(supplier=sup, payment_status="Unpaid", items=[{"item_name": name, "category": category, "qty": qty, "rate": 500, "is_pending": True}])
	return frappe.get_all("Item", filters={"item_name": ["like", f"%{name}%"], "name": ["like", "PND-%"], "disabled": 0}, pluck="name")[-1]


class TestProductFixes(FrappeTestCase):
	def test_colours_sharing_first_letters_get_their_own_items(self):
		n = "Clash " + frappe.generate_hash(length=5)
		r = allocate_pending_product(pending_item_code=_pending(n, 4, "Kurti"), template_name=n, allocations=[
			{"size": "M", "colour": c, "qty": 1} for c in ("Green", "Grey", "Tea", "Teal")])
		self.assertTrue(r["success"], r)
		codes = [v["item_code"] for v in r["variants"]]
		self.assertEqual(len(set(codes)), 4, codes)
		again = allocate_pending_product(pending_item_code=_pending(n, 1, "Kurti"), template_name=n, allocations=[{"size": "M", "colour": "Grey", "qty": 1}])
		self.assertEqual(again["variants"][0]["item_code"], codes[1], "more Grey lands on the Grey item")
		p = preview_template_variants(template_name=n + "x", item_group="Kurti", attributes={"Colour": ["Tea", "Teal", "Tea Rose"], "Size": ["M"]})
		pc = [v["item_code"] for v in p["variants"]]
		self.assertEqual(len(set(pc)), 3, pc)

	def test_colour_typed_in_another_case_joins_the_saved_colour(self):
		n = "Case Saree " + frappe.generate_hash(length=5)
		r = allocate_pending_product(pending_item_code=_pending(n, 3), template_name=n,
			allocations=[{"size": "Free Size", "colour": c, "qty": 1} for c in ("Red", "red ", "RED")])
		self.assertTrue(r["success"], r)
		codes = {v["item_code"] for v in r["variants"]}
		self.assertEqual(len(codes), 1, "all three are the same Red item")
		self.assertEqual(frappe.db.get_value("Item Variant Attribute", {"parent": codes.pop(), "attribute": "Colour"}, "attribute_value"), "Red")
		from tillpost.api.products import create_product
		made = create_product(item_name=n + " single", item_group="Saree", selling_price=900, attributes={"Size": "Free Size", "Colour": "red"})
		self.assertTrue(made["success"], made)

	def test_wrong_category_fixed_while_allocating_and_afterwards(self):
		n = "Tat Saree " + frappe.generate_hash(length=5)
		frappe.get_doc({"doctype": "Item Group", "item_group_name": "Three Piece", "parent_item_group": "All Item Groups"}).insert(ignore_if_duplicate=True, ignore_permissions=True)
		r = allocate_pending_product(pending_item_code=_pending(n, 1), template_name=n, item_group="Three Piece",
			allocations=[{"size": "M", "colour": "Red", "qty": 1}])
		self.assertTrue(r["success"], r)
		self.assertEqual(frappe.db.get_value("Item", r["variants"][0]["item_code"], "item_group"), "Three Piece")

		n2 = "Tat Saree " + frappe.generate_hash(length=5)
		r = allocate_pending_product(pending_item_code=_pending(n2, 2), template_name=n2,
			allocations=[{"size": "Free Size", "colour": c, "qty": 1} for c in ("Red", "Blue")])
		variant = r["variants"][0]["item_code"]
		info = fix_product_family(item_code=variant)
		self.assertEqual(info["items"], 3, "template + 2 variants")
		new = "Cotton 3 Piece " + frappe.generate_hash(length=4)
		self.assertTrue(fix_product_family(item_code=variant, item_name=new, item_group="Three Piece")["success"])
		for code in [info["item_code"]] + [v["item_code"] for v in r["variants"]]:
			name, group = frappe.db.get_value("Item", code, ["item_name", "item_group"])
			self.assertTrue(name.startswith(new), name)
			self.assertEqual(group, "Three Piece")

	def test_products_sharing_first_letters_stay_separate(self):
		tag = frappe.generate_hash(length=4)
		a = allocate_pending_product(pending_item_code=_pending(f"Cotton Lawn Floral {tag}", 1, "Kurti"), template_name=f"Cotton Lawn Floral {tag}",
			allocations=[{"size": "M", "colour": "Red", "qty": 1}])
		b = allocate_pending_product(pending_item_code=_pending(f"Cotton Lawn Plain {tag}", 1, "Kurti"), template_name=f"Cotton Lawn Plain {tag}",
			allocations=[{"size": "M", "colour": "Red", "qty": 1}])
		va, vb = a["variants"][0]["item_code"], b["variants"][0]["item_code"]
		self.assertNotEqual(va, vb)
		self.assertNotEqual(frappe.db.get_value("Item", va, "variant_of"), frappe.db.get_value("Item", vb, "variant_of"))
		self.assertIn("Plain", frappe.db.get_value("Item", vb, "item_name"))

	def test_same_person_cannot_be_added_twice(self):
		n = "Karima " + frappe.generate_hash(length=5)
		self.assertTrue(create_cashier(name=n, designation="Owner")["success"])
		dup = create_cashier(name=f"  {n.upper()} ", designation="Cashier")
		self.assertFalse(dup["success"])
		self.assertIn("already on the staff list", dup["error"])

	def test_vat_is_added_on_top_and_shown(self):
		from tillpost.api.pos import lookup_item, submit_sale
		from tillpost.api.products import create_product, get_barcode_labels_pdf
		from tillpost.api.stock import create_stock_entry
		from tillpost.api.vat import item_vat_rates, set_product_vat

		tag = frappe.generate_hash(length=5)
		vat_item = create_product(item_name=f"VAT Shirt {tag}", item_group="Kurti", selling_price=1000, buying_price=600, vat_rate=15)["product"]["item_code"]
		plain = create_product(item_name=f"Plain Shirt {tag}", item_group="Kurti", selling_price=500, buying_price=300)["product"]["item_code"]
		self.assertEqual(item_vat_rates([vat_item, plain]), {vat_item: 15.0})
		self.assertFalse(set_product_vat(item_code=plain, vat_rate=12)["success"], "only BD rates")
		self.assertEqual(lookup_item(item_code=vat_item)["data"]["vat_rate"], 15.0, "the POS learns the VAT when scanning")
		create_stock_entry(purpose="Material Receipt", items=[{"item_code": c, "qty": 2, "basic_rate": 100} for c in (vat_item, plain)])

		r = submit_sale(items=[{"item_code": vat_item, "qty": 1}, {"item_code": plain, "qty": 1}], payments=[{"mode_of_payment": "Cash", "amount": 1650}])
		self.assertTrue(r.get("success"), r)
		inv = frappe.get_doc("Sales Invoice", r["invoice_id"])
		self.assertEqual(flt(inv.total_taxes_and_charges), 150, "15% on the 1000 shirt only")
		self.assertEqual(flt(inv.rounded_total or inv.grand_total), 1650, "price + VAT")
		self.assertIn("VAT:", r["receipt"]["formatted_text"])

		# 10% discount comes off the goods first: VAT = 15% of 900 = 135; total = 1350 + 135
		r = submit_sale(items=[{"item_code": vat_item, "qty": 1}, {"item_code": plain, "qty": 1}], discount_percentage=10,
			payments=[{"mode_of_payment": "Cash", "amount": 1485}])
		self.assertTrue(r.get("success"), r)
		self.assertEqual(flt(frappe.db.get_value("Sales Invoice", r["invoice_id"], "rounded_total")), 1485)

		# Reports: the VAT report sees both sales' VAT (150 + 135), split under 15%.
		from tillpost.api.reports import get_vat_report
		vr = get_vat_report(from_date=nowdate(), to_date=nowdate())
		self.assertTrue(vr["success"])
		self.assertGreaterEqual(vr["total_vat"], 285)
		self.assertIn(15.0, [x["rate"] for x in vr["by_rate"]])

		from unittest.mock import patch
		with patch("pdfkit.from_string", return_value=b"%PDF") as pdf:
			get_barcode_labels_pdf(labels=[{"item_code": vat_item, "qty": 1}])
		html = pdf.call_args[0][0]
		self.assertIn("1,150", html, "label shows price + VAT")
		self.assertIn("incl. VAT 15%", html)

	def test_barcodes_for_every_new_product_and_generate_missing_survives_families(self):
		from tillpost.api.products import create_product, generate_missing_barcodes

		p = create_product(item_name="BC " + frappe.generate_hash(length=5), item_group="Kurti", selling_price=500)
		self.assertTrue(p["product"].get("barcode"), "new products are label-ready")
		n = "BC Family " + frappe.generate_hash(length=5)
		r = allocate_pending_product(pending_item_code=_pending(n, 1, "Kurti"), template_name=n, allocations=[{"size": "M", "colour": "Red", "qty": 1}])
		v = r["variants"][0]["item_code"]
		self.assertTrue(frappe.db.get_value("Item Barcode", {"parent": v}, "barcode"), "allocated variants get one too")
		frappe.db.delete("Item Barcode", {"parent": v})
		g = generate_missing_barcodes(all_missing=True)
		self.assertTrue(g["success"], g)
		self.assertTrue(frappe.db.get_value("Item Barcode", {"parent": v}, "barcode"))
		self.assertFalse(frappe.db.get_value("Item Barcode", {"parent": frappe.db.get_value("Item", v, "variant_of")}, "barcode"), "family records are skipped")

	def test_phone_lists_empty_folder_categories(self):
		from tillpost.api.products import create_item_group, get_product_meta

		tag = frappe.generate_hash(length=4)
		create_item_group(item_group_name=f"Shawl {tag}", is_group=1)  # made as a folder on the PC, nothing inside
		create_item_group(item_group_name=f"Under {tag}", is_group=1)
		create_item_group(item_group_name=f"Bra {tag}", parent_item_group=f"Under {tag}")
		groups = get_product_meta()["item_groups"]
		self.assertIn(f"Shawl {tag}", groups)
		self.assertIn(f"Bra {tag}", groups)
		self.assertNotIn(f"Under {tag}", groups, "a folder holding other categories is not itself a category")

	def test_product_list_has_no_empty_twin(self):
		from tillpost.api.products import get_products

		n = "Twin Shawl " + frappe.generate_hash(length=5)
		pnd = _pending(n, 2, "Kurti")
		r = allocate_pending_product(pending_item_code=pnd, template_name=n, allocations=[{"size": "M", "colour": "Red", "qty": 2}])
		self.assertTrue(r["success"], r)
		listed = [p["item_code"] for p in get_products(search=n)["products"]]
		self.assertEqual(listed, [r["variants"][0]["item_code"]], "only the real piece: no template, no used-up intake line")

	def test_stock_in_without_a_rate_is_not_valued_at_the_selling_price(self):
		from tillpost.api.listing import create_packet
		from tillpost.api.stock import create_stock_entry

		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Rate Kurti {tag}", item_group="All Item Groups", selling_price=2000, buying_price=800, lines=[{"size": "", "colour": "Red", "qty": 1}])
		code = p["packet"]["pieces"][0]["item_code"]
		r = create_stock_entry(purpose="Material Receipt", items=[{"item_code": code, "qty": 2}])
		self.assertTrue(r["success"], r)
		self.assertEqual(flt(frappe.db.get_value("Stock Entry Detail", {"parent": r["voucher_no"]}, "basic_rate")), 800, "what it cost, not 2,000")

		from tillpost.api.products import create_product
		bare = create_product(item_name=f"Bare Saree {tag}", item_group="Saree", selling_price=2000, attributes={"Size": "Free Size", "Colour": "Red"})
		bare_code = bare["product"]["item_code"]
		r = create_stock_entry(purpose="Material Receipt", items=[{"item_code": bare_code, "qty": 1}])
		self.assertTrue(r["success"], r)
		self.assertEqual(flt(frappe.db.get_value("Stock Entry Detail", {"parent": r["voucher_no"]}, "basic_rate")), 0, "cost unknown: 0, not the selling price")

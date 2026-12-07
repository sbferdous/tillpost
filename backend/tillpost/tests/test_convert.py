import unittest
import uuid

import frappe
from frappe.utils import flt


def _stock(code):
	return flt(frappe.db.sql("select sum(actual_qty) from tabBin where item_code=%s", code)[0][0])


def _value(code):
	return flt(frappe.db.sql("select sum(stock_value) from tabBin where item_code=%s", code)[0][0])


class TestConvertProduct(unittest.TestCase):
	def setUp(self):
		frappe.set_user("Administrator")
		frappe.db.savepoint("convert_test")

	def tearDown(self):
		frappe.db.rollback(save_point="convert_test")

	def test_saree_into_two_one_pieces_keeps_cost_supplier_and_retires_its_sticker(self):
		from tillpost.api.pieces import memo_of, new_pieces
		from tillpost.api.purchases import allocate_pending_product, create_purchase_intake

		tag = uuid.uuid4().hex[:5].upper()
		r = create_purchase_intake(
			supplier=f"Convert Test Supplier {tag}", bill_no=f"CV-{tag}", payment_status="Unpaid",
			items=[{"item_name": f"Test Jamdani {tag}", "category": "Saree", "qty": 1, "rate": 600, "is_pending": True}],
		)
		self.assertTrue(r["success"], r.get("error"))
		pnd = r["items"][0]["item_code"]
		a = allocate_pending_product(pending_item_code=pnd, template_name=f"Test Jamdani {tag}",
			allocations=[{"qty": 1, "colour": "Teal", "size": "Free Size", "selling_price": 1300}])
		self.assertTrue(a["success"], a.get("error"))
		saree = a["variants"][0]["item_code"]
		piece = new_pieces(saree, 1, frappe.db.get_value("Item Barcode", {"parent": saree}, "barcode") or "")[0]["piece_no"]
		before = _value(saree)

		c = allocate_pending_product(
			pending_item_code=saree, template_name=f"Test Jamdani 1P {tag}", item_group="1 Piece", convert=1,
			source_qty=1, reason="cut into two", allocations=[
				{"qty": 1, "colour": "Teal", "size": "Medium", "selling_price": 800},
				{"qty": 1, "colour": "Blue", "size": "Medium", "selling_price": 800},
			])
		self.assertTrue(c["success"], c.get("error"))
		outs = [v["item_code"] for v in c["variants"]]
		self.assertEqual(_stock(saree), 0)
		self.assertEqual([_stock(o) for o in outs], [1, 1])
		self.assertAlmostEqual(sum(_value(o) for o in outs), before, places=1)  # 600 -> 300 + 300
		self.assertEqual({v["rate"] for v in c["variants"]}, {300})
		self.assertEqual(frappe.db.get_value("Item", outs[0], "item_group"), "1 Piece")
		self.assertTrue(frappe.db.get_value("Item", saree, "disabled"))
		self.assertEqual(c["converted_pieces"], [piece])
		self.assertEqual(frappe.db.get_value("Tillpost Piece", piece, "status"), "Converted")
		m = memo_of(outs[1])
		self.assertEqual((m.get("supplier"), frappe.db.get_value("Purchase Invoice", m.get("memo"), "bill_no")),
			(f"Convert Test Supplier {tag}", f"CV-{tag}"))

	def test_cannot_convert_more_than_in_stock(self):
		from tillpost.api.purchases import allocate_pending_product

		code = frappe.get_all("Bin", filters={"actual_qty": [">", 0]}, pluck="item_code", limit=1)[0]
		have = _stock(code)
		c = allocate_pending_product(pending_item_code=code, convert=1, source_qty=have + 1,
			allocations=[{"qty": 1, "colour": "Red", "size": "Free Size"}])
		self.assertFalse(c["success"])
		self.assertIn("in stock", c["error"])

	def test_new_product_cannot_join_the_converted_products_own_family(self):
		from tillpost.api.purchases import allocate_pending_product, create_purchase_intake

		tag = uuid.uuid4().hex[:5].upper()
		r = create_purchase_intake(supplier=f"Convert Test Supplier {tag}", bill_no=f"CV-{tag}", payment_status="Unpaid",
			items=[{"item_name": f"Fam {tag}", "category": "Saree", "qty": 2, "rate": 600, "is_pending": True}])
		a = allocate_pending_product(pending_item_code=r["items"][0]["item_code"], template_name=f"Fam {tag}",
			allocations=[{"qty": 2, "colour": "Teal", "size": "Free Size"}])
		saree = a["variants"][0]["item_code"]
		c = allocate_pending_product(pending_item_code=saree, template_name=f"Fam {tag}", item_group="3 Piece", convert=1,
			source_qty=1, allocations=[{"qty": 1, "colour": "Red", "size": "2XL"}])
		self.assertFalse(c["success"])
		self.assertIn("its own name", c["error"])
		self.assertEqual(_stock(saree), 2)  # nothing moved


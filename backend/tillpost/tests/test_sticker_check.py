import unittest
import uuid

import frappe


class TestStickerCheck(unittest.TestCase):
	def setUp(self):
		frappe.set_user("Administrator")
		frappe.db.savepoint("sticker_check_test")

	def tearDown(self):
		frappe.db.rollback(save_point="sticker_check_test")

	def _product(self, tag, qty, colour, group="Saree"):
		from tillpost.api.purchases import allocate_pending_product, create_purchase_intake

		r = create_purchase_intake(supplier=f"Check Supplier {tag}", bill_no=f"CK-{tag}-{colour}", payment_status="Unpaid",
			items=[{"item_name": f"Check {tag}", "category": group, "qty": qty, "rate": 100, "is_pending": True}])
		self.assertTrue(r["success"], r.get("error"))
		a = allocate_pending_product(pending_item_code=r["items"][0]["item_code"], template_name=f"Check {tag}",
			allocations=[{"qty": qty, "colour": colour, "size": "Free Size" if group == "Saree" else "Medium", "selling_price": 500}], item_group=group)
		self.assertTrue(a["success"], a.get("error"))
		return a["variants"][0]["item_code"]

	def test_stock_without_a_scanned_sticker_is_listed_only_where_something_was_scanned(self):
		from tillpost.api.pieces import new_pieces, sticker_check

		tag = uuid.uuid4().hex[:5].upper()
		teal = self._product(tag, 3, "Teal")          # 3 in stock, 3 stickers: 2 get scanned
		pink = self._product(tag + "P", 2, "Pink")    # saree, never scanned: judged because the group was scanned
		other = self._product(tag + "K", 2, "Red", group="Kurti")  # a group nobody scanned: not judged
		stickers = [p["piece_no"] for p in new_pieces(teal, 3, "BC")]

		r = sticker_check(pieces=stickers[:2])
		self.assertTrue(r["success"])
		rows = {x["item_code"]: x for x in r["rows"]}
		self.assertEqual((rows[teal]["stock"], rows[teal]["seen"], rows[teal]["missing"]), (3, 2, 1))
		self.assertFalse(rows[teal]["never"])
		self.assertEqual((rows[pink]["missing"], rows[pink]["never"]), (2, True))  # no sticker was ever made for it
		self.assertNotIn(other, rows)
		self.assertEqual(r["checked"], 2)

		# all three scanned: nothing missing for it
		done = {x["item_code"] for x in sticker_check(pieces=stickers)["rows"]}
		self.assertNotIn(teal, done)

		# an old product sticker counts per scan
		self.assertEqual(next(x for x in sticker_check(products={pink: 1})["rows"] if x["item_code"] == pink)["missing"], 1)
		self.assertEqual(sticker_check()["rows"], [])  # nothing scanned, nothing to judge

	def test_a_sold_sticker_is_not_counted_and_a_big_stock_is_left_out(self):
		from tillpost.api.pieces import new_pieces, sticker_check

		tag = uuid.uuid4().hex[:5].upper()
		item = self._product(tag, 2, "Gold")
		piece = new_pieces(item, 1, "BC")[0]["piece_no"]
		frappe.db.set_value("Tillpost Piece", piece, "status", "Sold")
		self.assertEqual(sticker_check(pieces=[piece])["checked"], 0)  # only In stock stickers verify a garment
		big = self._product(tag + "B", 30, "Blue")
		r = sticker_check(products={item: 1})
		self.assertNotIn(big, {x["item_code"] for x in r["rows"]})
		self.assertGreaterEqual(r["skipped_big"], 1)

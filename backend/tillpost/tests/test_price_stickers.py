# Copyright (c) 2026, Tillpost and contributors
"""Price stickers: one ৳<price> sticker for a family that gets no sticker per piece; scanning it lists what to pick."""

import base64

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.catalog import get_catalog_snapshot
from tillpost.api.pos import lookup_item
from tillpost.api.price_stickers import get_price_sticker_prices, parse_code, price_sticker_bytes, set_price_sticker
from tillpost.tests.test_pieces import _memo_product


class TestPriceStickers(FrappeTestCase):
	def test_switch_scan_and_print(self):
		price = 4371  # a price nothing else in the sandbox uses
		code, _ = _memo_product(2, price=price)
		head = frappe.db.get_value("Item", code, "variant_of") or code
		self.assertEqual(parse_code("p4371"), 4371)
		self.assertIsNone(parse_code("2000000001"), "piece numbers are not price stickers")

		self.assertIsNone(lookup_item(barcode="P4371").get("packet"), "nothing on price stickers yet")
		r = set_price_sticker(item_code=code, on=1)  # a size's code switches its family
		self.assertEqual((r["item_code"], r["price_sticker"]), (head, True))
		item = next(i for i in get_catalog_snapshot()["items"] if i["item_code"] == code)
		self.assertTrue(item["price_sticker"])

		hit = lookup_item(barcode="P4371")
		self.assertTrue(hit["is_packet"], hit)
		self.assertEqual([p["item_code"] for p in hit["packet"]["pieces"]], [code])
		self.assertEqual(hit["packet"]["pieces"][0]["price"], price)

		row = next(p for p in get_price_sticker_prices()["prices"] if p["price"] == price)
		self.assertEqual((row["code"], row["products"], row["in_stock"]), ("P4371", 1, 2))

		b = price_sticker_bytes(price=price, qty=5, size="38x25")
		self.assertTrue(b["success"], b)
		self.assertIsNone(b["job"], "no pieces are made")
		self.assertEqual((b["count"], b["parts"][0]["qty"]), (5, 5))
		self.assertIn(b"PRINT 1,5", base64.b64decode(b["parts"][0]["data"]))
		self.assertFalse(price_sticker_bytes(price=0)["success"])

		set_price_sticker(item_code=head, on=0)
		self.assertIsNone(lookup_item(barcode="P4371").get("packet"), "switched back")

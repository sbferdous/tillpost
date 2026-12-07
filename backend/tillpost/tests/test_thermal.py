# Copyright (c) 2026, Tillpost and contributors
"""MP-58T thermal printing: stickers on whole dots, receipts at 58 mm, the bytes the till sends."""

import base64

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.listing import create_packet
from tillpost.api.pos import submit_sale
from tillpost.thermal import PAPER_DOTS, label_bytes, raster, receipt_bytes, test_bytes


def _rasters(data: bytes) -> list[tuple[int, int]]:
	"""(width bytes, rows) of every GS v 0 band in the stream."""
	out, i = [], 0
	while (i := data.find(b"\x1dv0\x00", i)) >= 0:
		wb, rows = data[i + 4] | data[i + 5] << 8, data[i + 6] | data[i + 7] << 8
		out.append((wb, rows))
		i += 8 + wb * rows
	return out


class TestThermal(FrappeTestCase):
	def test_raster_header_and_bits(self):
		from PIL import Image

		img = Image.new("L", (16, 2), 255)
		img.putpixel((0, 0), 0)
		self.assertEqual(raster(img), b"\x1dv0\x00\x02\x00\x02\x00" + bytes([0x80, 0, 0, 0]), "black dot = bit 1, MSB first")

	def test_stickers_and_receipt(self):
		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Thermal Kurti {tag}", item_group="All Item Groups", selling_price=1600, lines=[{"size": "", "colour": "Red", "qty": 2}])
		code = p["packet"]["pieces"][0]["item_code"]

		for size, (w, h) in {"38x25": (304, 200), "45x35": (360, 280)}.items():
			r = label_bytes(labels=[{"item_code": code, "qty": 2}], size=size)
			self.assertTrue(r["success"], r)
			data = base64.b64decode(r["data"])
			mm = size.replace("x", " mm,")
			self.assertTrue(data.startswith(f"SIZE {mm} mm\r\nGAP 2 mm,0 mm\r\n".encode()), data[:40])
			self.assertEqual(data.count(f"BITMAP 0,0,{w // 8},{h},0,".encode()), 2, "two stickers, each its own piece picture")
			self.assertEqual(data.count(b"\r\nPRINT 1,1\r\n"), 2, "each printed once; the printer stops at each gap")
			self.assertEqual(len(data.split(f",{h},0,".encode(), 1)[1].split(b"\r\nPRINT")[0]), w // 8 * h)
		self.assertTrue(test_bytes(size="38x25")["success"])
		self.assertFalse(label_bytes(labels=[{"item_code": code}], size="50x30")["success"])

		sale = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "payments": [{"mode_of_payment": "Cash", "amount": 1600}], "client_tx_id": f"THERM-{tag}"})
		self.assertTrue(sale["success"], sale)
		r = receipt_bytes(invoice_id=sale["invoice_id"])
		self.assertTrue(r["success"], r)
		self.assertEqual({wb for wb, _ in _rasters(base64.b64decode(r["data"]))}, {PAPER_DOTS // 8})
		self.assertFalse(receipt_bytes(invoice_id="NOPE-1")["success"])
		self.assertTrue(test_bytes()["success"])

	def test_preview_is_the_real_sticker_and_writes_nothing(self):
		from tillpost.thermal import label_preview

		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Preview Kurti {tag}", item_group="All Item Groups", selling_price=1600, lines=[{"size": "", "colour": "Red", "qty": 1}])
		code = p["packet"]["pieces"][0]["item_code"]
		before = frappe.db.count("Tillpost Piece")
		for size, (w, h) in {"38x25": (304, 200), "45x35": (360, 280)}.items():
			r = label_preview(item_code=code, size=size)
			self.assertTrue(r["success"], r)
			self.assertEqual((r["width"], r["height"]), (w, h))
			self.assertTrue(base64.b64decode(r["data"]).startswith(b"\x89PNG"))
		self.assertEqual(frappe.db.count("Tillpost Piece"), before, "a preview makes no piece")
		self.assertFalse(label_preview(item_code="NOPE", size="38x25")["success"])

	def test_a_batch_prints_every_product_with_its_own_copies(self):
		tag = frappe.generate_hash(length=5)
		codes = [create_packet(name=f"Batch Kurti {i} {tag}", item_group="All Item Groups", selling_price=900 + i, lines=[{"size": "", "colour": "Red", "qty": 1}])["packet"]["pieces"][0]["item_code"] for i in range(3)]
		r = label_bytes(labels=[{"item_code": codes[0], "qty": 1}, {"item_code": codes[1], "qty": 2}, {"item_code": codes[2], "qty": 3}], size="38x25")
		self.assertTrue(r["success"], r)
		data = base64.b64decode(r["data"])
		self.assertEqual((r["count"], data.count(b"BITMAP 0,0,"), data.count(b"PRINT 1,1")), (6, 6, 6), "1 + 2 + 3 stickers, each its own picture")
		pieces = frappe.get_all("Tillpost Piece", filters={"item_code": ["in", codes]}, pluck="item_code")
		self.assertEqual(sorted(pieces), sorted([codes[0]] + [codes[1]] * 2 + [codes[2]] * 3), "one piece per sticker")


class TestStickerSizes(FrappeTestCase):
	def test_any_size_within_the_roll_limits(self):
		from tillpost.thermal import get_sticker_sizes, label_preview, parse_size, save_sticker_sizes

		self.assertEqual((parse_size("38x25"), parse_size("38×25"), parse_size(" 30 X 20 ")), ((38, 25), (38, 25), (30, 20)))
		for bad in ("49x25", "19x25", "38x14", "38x101", "38", "axb", ""):
			self.assertIsNone(parse_size(bad), bad)
		self.assertEqual([s["size"] for s in get_sticker_sizes()["sizes"]][:2], ["38x25", "45x35"], "the two rolls are the defaults")
		r = save_sticker_sizes(sizes=[{"size": "38x25"}, {"size": "45x35"}, {"size": "30x20", "gap": 3}, {"size": "30×20"}])
		self.assertEqual(r["sizes"], [{"size": "38x25", "gap": 2}, {"size": "45x35", "gap": 2}, {"size": "30x20", "gap": 3}], "duplicates folded")
		self.assertFalse(save_sticker_sizes(sizes=[{"size": "60x40"}])["success"], "refused, not skipped")
		self.assertEqual(len(get_sticker_sizes()["sizes"]), 3, "a refused save changes nothing")

		tag = frappe.generate_hash(length=5)
		p = create_packet(name=f"Size Kurti {tag}", item_group="All Item Groups", selling_price=1600, lines=[{"size": "", "colour": "Red", "qty": 1}])
		code = p["packet"]["pieces"][0]["item_code"]
		for size, (w, h) in {"30x20": (240, 160), "20x15": (160, 120), "48x100": (384, 800), "38x25": (304, 200)}.items():
			pv = label_preview(item_code=code, size=size)
			self.assertTrue(pv["success"], pv)
			self.assertEqual((pv["width"], pv["height"]), (w, h), size)
		r = label_bytes(labels=[{"item_code": code, "qty": 1}], size="30x20")
		data = base64.b64decode(r["data"])
		self.assertTrue(data.startswith(b"SIZE 30 mm,20 mm\r\nGAP 3 mm,0 mm\r\n"), "the saved gap goes to the printer")
		self.assertIn(b"BITMAP 0,0,30,160,0,", data)
		self.assertFalse(label_bytes(labels=[{"item_code": code}], size="60x40")["success"])
		self.assertTrue(test_bytes(size="30x20")["success"])


class TestBoxSticker(FrappeTestCase):
	def test_box_sticker_uses_the_product_barcode_and_makes_no_pieces(self):
		from tillpost.api.pos import lookup_item
		from tillpost.thermal import label_bytes

		frappe.set_user("Administrator")
		code, barcode = frappe.db.sql("""SELECT b.parent, b.barcode FROM `tabItem Barcode` b JOIN tabItem i ON i.name = b.parent
			JOIN tabBin n ON n.item_code = i.name WHERE i.disabled = 0 AND i.has_variants = 0 AND n.actual_qty > 0 LIMIT 1""")[0]
		before = frappe.db.count("Tillpost Piece")
		r = label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25", track=1, box=1)
		self.assertTrue(r["success"], r.get("error"))
		self.assertEqual((r["count"], r["parts"][0]["piece_nos"]), (2, []))
		self.assertEqual(frappe.db.count("Tillpost Piece"), before)  # no piece numbers
		for _ in range(2):  # the same sticker scans as the product every time
			self.assertEqual(lookup_item(barcode=barcode)["data"]["item_code"], code)

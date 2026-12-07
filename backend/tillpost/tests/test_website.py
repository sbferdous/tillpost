# Copyright (c) 2026, Tillpost and contributors
"""Website: only switched-on products with public fields go out; a web order holds pieces until staff finish or cancel it."""

import base64
import io
from unittest.mock import patch

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt

from tillpost.api import website as web
from tillpost.api.listing import create_packet
from tillpost.api.products import get_products

KEY = "test-website-key"


class TestWebsite(FrappeTestCase):
	def setUp(self):
		frappe.conf["tillpost_website_api_key"] = KEY
		self.key = patch.object(web, "_presented_key", return_value=KEY)
		self.key.start()
		self.addCleanup(self.key.stop)
		self.addCleanup(lambda: frappe.conf.pop("tillpost_website_api_key", None))

		tag = self.tag = frappe.generate_hash(length=5)
		group = frappe.get_doc({"doctype": "Item Group", "item_group_name": f"Web Cat {tag}", "parent_item_group": "All Item Groups"}).insert(ignore_permissions=True).name
		r = create_packet(name=f"Web Kurti {tag}", item_group=group, selling_price=900, buying_price=500, lines=[
			{"size": "", "colour": "Red", "qty": 3}, {"size": "", "colour": "Blue", "qty": 1},
		])
		self.assertTrue(r["success"], r)
		self.family = r["packet"]["item_code"]
		# These tests commit (orders do); don't leave the product online in the sandbox afterwards.
		self.addCleanup(lambda: (frappe.db.set_value("Item", self.family, "tillpost_show_on_website", 0), frappe.db.commit()))
		self.addCleanup(self._cancel_open_orders)
		self.red, self.blue = (next(p["item_code"] for p in r["packet"]["pieces"] if p["colour"] == c) for c in ("Red", "Blue"))

	def _cancel_open_orders(self):
		for name in frappe.get_all("Sales Order", filters={"tillpost_web_order_id": ["like", f"W-{self.tag}%"], "tillpost_web_status": ["in", web._OPEN]}, pluck="name"):
			web.cancel_web_order(order=name, reason="test cleanup")

	def _mine(self):
		return next((p for p in web.get_catalog()["products"] if p["code"] == self.family), None)

	def _order(self, wid, lines, **extra):
		return web.create_order(payload={
			"web_order_id": wid, "customer": {"name": "Rina", "phone": "01712345678"},
			"address": "Demo Town Sadar", "lines": lines, **extra,
		})

	def test_key_switch_and_public_fields(self):
		self.key.stop()
		with patch.object(web, "_presented_key", return_value="wrong"):
			self.assertFalse(web.get_catalog()["success"])
			self.assertFalse(web.create_order(payload={})["success"])
		frappe.conf.pop("tillpost_website_api_key")
		with patch.object(web, "_presented_key", return_value=""):
			self.assertFalse(web.get_catalog()["success"], "no key configured = website off")
		frappe.conf["tillpost_website_api_key"] = KEY
		self.key.start()

		self.assertIsNone(self._mine(), "nothing is online until switched on")
		# The switch, description and photos are set through any piece of the product.
		self.assertTrue(web.save_product_web(item_code=self.red, show=1, description="Soft cotton", description_bn="নরম সুতি")["show"])
		p = self._mine()
		self.assertEqual((p["price"], p["description"], p["description_bn"]), (900, "Soft cotton", "নরম সুতি"))
		self.assertEqual({v["colour"]: v["available"] for v in p["variants"]}, {"Red": 3, "Blue": 1})
		self.assertNotIn("500", frappe.as_json(p), "the buying price never leaves the shop")

		from PIL import Image
		buf = io.BytesIO()
		Image.new("RGB", (4000, 3000), "red").save(buf, "PNG")
		up = web.upload_product_photo(item_code=self.blue, image_base64=base64.b64encode(buf.getvalue()).decode())
		self.assertTrue(up["success"], up)
		self.assertTrue(up["photos"][0]["cover"])
		f = frappe.get_doc("File", up["photos"][0]["id"])
		self.assertTrue(f.file_url.endswith(".jpg"))
		self.assertEqual(Image.open(f.get_full_path()).size, (1600, 1200), "shrunk")
		self.assertFalse(web.upload_product_photo(item_code=self.blue, image_base64="bm90IGFuIGltYWdl")["success"])
		buf2 = io.BytesIO()
		Image.new("RGB", (50, 50), "blue").save(buf2, "JPEG")
		two = web.upload_product_photo(item_code=self.family, image_base64=base64.b64encode(buf2.getvalue()).decode())["photos"]
		self.assertEqual(len(two), 2)
		self.assertTrue(web.set_cover_photo(item_code=self.red, photo_id=two[1]["id"])["photos"][0]["id"] == two[1]["id"])
		self.assertEqual(self._mine()["photos"][0], two[1]["url"], "cover first")
		left = web.delete_product_photo(item_code=self.red, photo_id=two[1]["id"])["photos"]
		self.assertEqual([(x["id"], x["cover"]) for x in left], [(two[0]["id"], True)], "the next photo becomes the cover")

		web.save_product_web(item_code=self.family, show=0)
		self.assertIsNone(self._mine())

	def test_order_holds_pieces_then_becomes_a_sale(self):
		web.save_product_web(item_code=self.family, show=1)
		wid = f"W-{self.tag}"
		self.assertFalse(self._order(wid, [{"item_code": self.blue, "qty": 2}])["success"], "only 1 blue")
		bad = self._order(wid, [{"item_code": self.red, "qty": 1, "rate": 1}], customer={"name": "x", "phone": "123"})
		self.assertFalse(bad["success"])

		r = self._order(wid, [{"item_code": self.red, "qty": 2, "rate": 1}], delivery_charge=80)
		self.assertTrue(r["success"], r)
		o = r["order"]
		self.assertEqual((o["status"], o["total"], o["delivery_charge"]), ("New", 1800, 80), "priced by the POS, not the website")
		again = self._order(wid, [{"item_code": self.red, "qty": 2}])
		self.assertTrue(again["is_duplicate"])
		self.assertEqual(again["order"]["order"], o["order"])

		self.assertEqual(web.get_stock(item_codes=[self.red, self.blue])["available"], {self.red: 1, self.blue: 1})
		counter = {p["item_code"]: p for p in get_products(search=f"Web Kurti {self.tag}")["products"]}
		self.assertEqual(flt(counter[self.red]["stock_available"]), 1, "the counter sees the held pieces as gone")
		self.assertFalse(self._order(f"{wid}-b", [{"item_code": self.red, "qty": 2}])["success"], "held pieces can't be ordered twice")

		inbox = web.get_web_orders()
		self.assertIn(o["order"], [x["order"] for x in inbox["orders"]])
		self.assertGreaterEqual(inbox["new_count"], 1)
		self.assertEqual(web.update_web_order(order=o["order"], status="Sent", note="Steadfast 123")["order"]["status"], "Sent")
		self.assertEqual(web.get_order_status(web_order_id=wid)["order"]["note"], "Steadfast 123")

		done = web.complete_web_order(order=o["order"], add_delivery=1)
		self.assertTrue(done["success"], done)
		dlv = frappe.db.get_value("Journal Entry", {"user_remark": ["like", f"%Delivery for web order {wid}%"], "docstatus": 1}, "total_debit")
		self.assertEqual(flt(dlv), 80, "the shop delivered: the charge is booked as income")
		inv = frappe.get_doc("Sales Invoice", done["invoice_id"])
		self.assertEqual((inv.docstatus, flt(inv.grand_total), flt(inv.paid_amount)), (1, 1800, 1800))
		self.assertEqual(done["order"]["status"], "Done")
		self.assertEqual(web.get_stock(item_codes=[self.red])["available"], {self.red: 1}, "sold 2 of 3, nothing held")
		self.assertFalse(web.complete_web_order(order=o["order"])["success"], "already done")

		# Cancelling gives the pieces back.
		c = self._order(f"{wid}-c", [{"item_code": self.blue, "qty": 1}])["order"]
		self.assertEqual(web.get_stock(item_codes=[self.blue])["available"], {self.blue: 0})
		self.assertEqual(web.cancel_web_order(order=c["order"], reason="fake")["order"]["status"], "Cancelled")
		self.assertEqual(web.get_stock(item_codes=[self.blue])["available"], {self.blue: 1})

		# One TrxID pays one order.
		trx = f"TX{self.tag}".upper()
		self.assertFalse(self._order(f"{wid}-d", [{"item_code": self.blue, "qty": 1}], payment={"method": "bKash"})["success"], "TrxID needed")
		self.assertTrue(self._order(f"{wid}-d", [{"item_code": self.blue, "qty": 1}], payment={"method": "bkash", "trx_id": trx})["success"])
		self.assertFalse(self._order(f"{wid}-e", [{"item_code": self.red, "qty": 1}], payment={"method": "bKash", "trx_id": trx})["success"])


class TestWebMessageTime(FrappeTestCase):
	def test_message_time_is_shop_time_not_utc(self):
		from frappe.utils import get_datetime
		from frappe.utils.data import convert_utc_to_system_timezone

		from tillpost.api.web_admin import _MESSAGE, store_message

		mid = "t-" + frappe.generate_hash(length=8)
		store_message({"id": mid, "created_at": "2026-11-18T09:00:00Z", "message": {"name": "Rina", "text": "Is the saree in stock?"}})
		want = convert_utc_to_system_timezone(get_datetime("2026-11-18 09:00:00")).replace(tzinfo=None)
		self.assertEqual(get_datetime(frappe.db.get_value(_MESSAGE, mid, "received_at")), want)

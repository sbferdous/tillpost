# Copyright (c) 2026, Tillpost and contributors
"""The shop's sync job against a fake website (the real one lives on Cloudflare)."""

import base64
import io
import json
from unittest.mock import patch

import frappe
from frappe.tests.utils import FrappeTestCase
from PIL import Image

from tillpost import website_sync as sync
from tillpost.api import web_admin
from tillpost.api import website as web
from tillpost.api.listing import create_packet


class FakeWebsite:
	"""Just enough of website/…/Sync API.md: photos, catalog, inbox, statuses."""

	def __init__(self):
		self.photos, self.catalog, self.inbox, self.acks, self.statuses, self.catalog_pushes = {}, None, [], [], [], 0
		self.export = {"success": True, "collections": [], "overrides": [], "products": [], "media": []}
		self.collections, self.collection_pushes = None, 0
		self.content, self.content_pushes, self.media, self.message_statuses = None, 0, {}, []
		self.defaults = {"success": True, "sections": [{"key": "shop", "title": "Shop details", "shared": True}, {"key": "home", "title": "Home page"}],
						 "defaults": {"*": {"shop": {"phone": "+880"}}, "en": {"home": {"h1": "Handwoven", "hero_img": {"src": "stock:f1", "alt": "A saree"}, "why": [{"title": "A"}]}},
									  "bn": {"home": {"h1": "হাতে বোনা", "hero_img": {"src": "stock:f1", "alt": "শাড়ি"}, "why": [{"title": "ক"}]}}},
						 "icons": ["spool"]}

	def __call__(self, method, path, body=None, raw=None):
		if path == "/photos/check":
			return {"success": True, "missing": [{"photo_id": i, "widths": [480, 960, 1600]} for i in body["photo_ids"] if i not in self.photos]}
		if method == "PUT" and path.startswith("/photos/"):
			_, _, pid, width = path.split("/")
			self.photos.setdefault(pid, {})[int(width)] = Image.open(io.BytesIO(raw))
			return {"success": True}
		if path == "/catalog":
			self.catalog, self.catalog_pushes = body, self.catalog_pushes + 1
			return {"success": True}
		if path.startswith("/inbox?"):
			return {"success": True, "items": list(self.inbox), "more": False}
		if path == "/inbox/ack":
			self.acks += body["results"]
			done = {r["id"] for r in body["results"]}
			self.inbox = [i for i in self.inbox if i["id"] not in done]
			return {"success": True}
		if path == "/export":
			return self.export
		if path == "/content/defaults":
			return self.defaults
		if path == "/content":
			self.content, self.content_pushes = body["overrides"], self.content_pushes + 1
			return {"success": True}
		if path == "/media/check":
			return {"success": True, "missing": [{"media_id": i, "widths": [480, 960, 1600]} for i in body["media_ids"] if i not in self.media]}
		if method == "PUT" and path.startswith("/media/"):
			_, _, mid, width = path.split("/")
			self.media.setdefault(mid, {})[int(width)] = Image.open(io.BytesIO(raw))
			return {"success": True}
		if path == "/messages/status":
			self.message_statuses += body["items"]
			return {"success": True}
		if path == "/collections":
			self.collections, self.collection_pushes = body["collections"], self.collection_pushes + 1
			return {"success": True}
		if path == "/orders/status":
			self.statuses += body["orders"]
			return {"success": True}
		raise AssertionError(f"unexpected call {method} {path}")


class TestWebsiteSync(FrappeTestCase):
	def setUp(self):
		tag = self.tag = frappe.generate_hash(length=5)
		r = create_packet(name=f"Sync Kurti {tag}", item_group="All Item Groups", selling_price=900, buying_price=517, lines=[
			{"size": "", "colour": "Red", "qty": 3}, {"size": "", "colour": "Blue", "qty": 1},
		])
		self.assertTrue(r["success"], r)
		self.family = r["packet"]["item_code"]
		self.red, self.blue = (next(p["item_code"] for p in r["packet"]["pieces"] if p["colour"] == c) for c in ("Red", "Blue"))
		self.site = FakeWebsite()
		p = patch.object(sync, "_call", self.site)
		p.start()
		self.addCleanup(p.stop)
		for d in (sync._D_CATALOG_AT, sync._D_CATALOG_HASH, sync._D_STATUS_AT, sync._D_COLLECTIONS_HASH, sync._D_CONTENT_HASH, sync._D_CONTENT_AT, sync._D_MEDIA_HASH,
				  web_admin._D_IMPORTED):
			self.addCleanup(frappe.db.set_default, d, None)
		self.addCleanup(lambda: (frappe.db.set_value("Item", self.family, "tillpost_show_on_website", 0), frappe.db.commit()))
		self.addCleanup(self._cancel_open_orders)

	def _cancel_open_orders(self):
		for name in frappe.get_all("Sales Order", filters={"tillpost_web_order_id": ["like", f"S-{self.tag}%"], "tillpost_web_status": ["in", web._OPEN]}, pluck="name"):
			web.cancel_web_order(order=name, reason="test cleanup")

	def test_idle_without_config(self):
		with patch.dict(frappe.conf, {"tillpost_sync_url": "", "tillpost_shop_key": ""}):
			sync.run()
		self.assertEqual(self.site.catalog_pushes, 0)

	def test_catalog_and_photos(self):
		web.save_product_web(item_code=self.family, show=1, name_bn="সুতি কুর্তি")
		buf = io.BytesIO()
		Image.new("RGB", (1200, 900), "red").save(buf, "JPEG")
		self.assertTrue(web.upload_product_photo(item_code=self.family, image_base64=base64.b64encode(buf.getvalue()).decode())["success"])

		self.assertTrue(sync.push_catalog())
		mine = next(p for p in self.site.catalog["products"] if p["code"] == self.family)
		self.assertEqual((mine["name_bn"], mine["category"]), ("সুতি কুর্তি", "Others"), "the root group is never a category")
		self.assertEqual({v["colour"]: v["stock"] for v in mine["variants"]}, {"Red": "in", "Blue": "few"})
		self.assertTrue(mine["modified"].endswith("Z"))
		text = json.dumps(self.site.catalog)
		for word in ('"available"', "valuation_rate", "supplier", "barcode", "517"):
			self.assertNotIn(word, text, "no counts, costs or suppliers leave the shop")

		ph = mine["photos"][0]
		self.assertEqual((ph["w"], ph["h"]), (1200, 900))
		sizes = {w: im.size for w, im in self.site.photos[ph["id"]].items()}
		self.assertEqual(sizes, {480: (480, 360), 960: (960, 720), 1600: (1200, 900)}, "never enlarged")
		self.assertEqual(self.site.photos[ph["id"]][480].format, "WEBP")

		self.assertFalse(sync.push_catalog(), "unchanged: not pushed again")
		web.save_product_web(item_code=self.family, description="Soft cotton")
		self.assertTrue(sync.push_catalog(), "changed: pushed")

	def test_orders_in_and_statuses_out(self):
		web.save_product_web(item_code=self.family, show=1)
		order = {"web_order_id": f"S-{self.tag}", "customer": {"name": "Rina", "phone": "01712345678"}, "address": "Demo Town",
			"lines": [{"item_code": self.red, "qty": 2}], "payment": {"method": "COD"}, "delivery_charge": 80}
		too_many = {**order, "web_order_id": f"S-{self.tag}-b", "lines": [{"item_code": self.blue, "qty": 5}]}
		self.site.inbox = [
			{"id": "E-1", "kind": "enquiry", "enquiry": {"name": "Buyer"}},
			{"id": f"M-{self.tag}", "kind": "message", "created_at": "2026-11-16T10:00:00Z",
			 "message": {"name": "Rina", "phone": "01712345678", "email": "", "text": "Is the red one there?", "product": "Kurti", "lang": "bn"}},
			{"id": order["web_order_id"], "kind": "order", "order": order},
			{"id": too_many["web_order_id"], "kind": "order", "order": too_many},
		]
		self.addCleanup(lambda: (frappe.delete_doc(web_admin._MESSAGE, f"M-{self.tag}", force=True, ignore_permissions=True), frappe.db.commit()))
		self.assertEqual(sync.pull_inbox(), 4)
		acks = {a["id"]: a for a in self.site.acks}
		self.assertEqual(acks["E-1"]["result"], "received")
		self.assertEqual(acks[f"M-{self.tag}"]["result"], "received")
		msg = next(m for m in web_admin.get_web_messages()["messages"] if m["msg_id"] == f"M-{self.tag}")
		self.assertEqual((msg["sender_name"], msg["message"], msg["status"]), ("Rina", "Is the red one there?", "new"))
		web_admin.set_web_message(payload={"msg_id": f"M-{self.tag}", "status": "answered"})
		self.assertEqual(sync.push_message_statuses(), 1)
		self.assertEqual(self.site.message_statuses, [{"id": f"M-{self.tag}", "status": "answered"}])
		self.assertEqual(sync.push_message_statuses(), 0, "sent once")
		self.assertEqual((acks[order["web_order_id"]]["result"], acks[order["web_order_id"]]["order"]["total"]), ("accepted", 1800))
		self.assertEqual(acks[too_many["web_order_id"]]["unavailable"], [{"item_code": self.blue, "stock": "few"}])
		self.assertEqual(web._available([self.red])[self.red], 1, "two pieces held")

		# The website sends the same order again (its ack got lost): still one order.
		self.site.inbox = [{"id": order["web_order_id"], "kind": "order", "order": order}]
		sync.pull_inbox()
		self.assertEqual(frappe.db.count("Sales Order", {"tillpost_web_order_id": order["web_order_id"]}), 1)

		sync.push_statuses()
		sent = {o["web_order_id"]: o for o in self.site.statuses}
		self.assertEqual(sent[order["web_order_id"]]["status"], "New")
		self.site.statuses = []
		sync.push_statuses()
		self.assertNotIn(order["web_order_id"], {o["web_order_id"] for o in self.site.statuses}, "only changed orders")
		name = web._find_order(order["web_order_id"])
		web.update_web_order(order=name, status="Confirmed")
		sync.push_statuses()
		self.assertEqual({o["web_order_id"]: o["status"] for o in self.site.statuses}[order["web_order_id"]], "Confirmed")

	def _drop_collections(self):
		for n in frappe.get_all(web._COLLECTION, pluck="name"):
			frappe.delete_doc(web._COLLECTION, n, force=True, ignore_permissions=True)
		frappe.db.set_value("Item", self.family, "tillpost_web_collection", "")
		frappe.db.commit()

	def test_collections_taken_over_once_then_pushed_only_when_changed(self):
		if frappe.db.count(web._COLLECTION):
			self.skipTest("the sandbox already has website collections")
		self.addCleanup(self._drop_collections)
		self.site.export["collections"] = [
			{"slug": "jamdani", "kind": "saree", "sort": 1, "visible": True, "name_en": "Jamdani", "name_bn": "জামদানি", "image": "stock:jamdani"},
			{"slug": "kurti", "kind": "clothing", "sort": 2, "visible": False, "name_en": "Kurti"},
		]
		self.assertTrue(sync.push_collections())
		self.assertEqual([c["slug"] for c in self.site.collections], ["jamdani", "kurti"])
		self.assertEqual(self.site.collections[0]["name_bn"], "জামদানি")
		self.assertEqual(self.site.collections[0]["image"], "stock:jamdani", "the website's picture reference is kept")
		self.assertFalse(self.site.collections[1]["visible"])
		self.assertFalse(sync.push_collections(), "unchanged: not sent again")
		self.site.export["collections"].append({"slug": "late", "name_en": "Late"})
		self.assertFalse(sync.push_collections(), "the website's list is taken over once, never again")

		web.save_web_collection(payload={"slug": "jamdani", "line_en": "Woven in Demo Town"})
		self.assertTrue(sync.push_collections())
		self.assertEqual(self.site.collections[0]["line_en"], "Woven in Demo Town")

		# a product in a collection: carried in the catalog; the collection can't be deleted while used
		web.save_product_web(item_code=self.red, payload=None, show=1, collection="jamdani", featured=1, show_price=0, sort=3, options_bn="লাল")
		self.assertFalse(web.save_web_collection(payload={"slug": "jamdani", "delete": True})["success"])
		self.assertFalse(web.save_product_web(item_code=self.red, collection="no-such")["success"])
		p = next(p for p in sync.build_catalog()["products"] if p["code"] == self.family)
		self.assertEqual((p["collection"], p["featured"], p["show_price"], p["sort"], p["options_bn"]), ("jamdani", True, False, 3, "লাল"))

	def _drop_content(self):
		for n in frappe.get_all(web_admin._CONTENT, pluck="name"):
			frappe.delete_doc(web_admin._CONTENT, n, force=True, ignore_permissions=True)
		for f in frappe.get_all("File", filters={"file_name": ["like", "web-%"], "attached_to_doctype": ["is", "not set"]}, pluck="name"):
			frappe.delete_doc("File", f, force=True, ignore_permissions=True)
		frappe.db.commit()

	def test_page_words_taken_over_edited_and_pushed_with_their_pictures(self):
		if frappe.db.count(web_admin._CONTENT):
			self.skipTest("the sandbox already has page words")
		self.addCleanup(self._drop_content)
		link = patch.dict(frappe.conf, {"tillpost_sync_url": "https://example.test/sync/v1", "tillpost_shop_key": "k"})
		link.start()
		self.addCleanup(link.stop)
		self.site.export["overrides"] = [{"lang": "en", "path": "home.h1", "value": "Sarees from Demo Town"}]
		self.assertTrue(sync.push_content())
		self.assertEqual(self.site.content, [{"lang": "en", "path": "home.h1", "value": "Sarees from Demo Town"}], "the website's own edit is kept")

		page = web_admin.get_web_content(section="home")
		self.assertEqual(page["en"]["h1"], "Sarees from Demo Town")
		self.assertEqual(page["bn"]["h1"], "হাতে বোনা")
		self.assertIn("stock:f1", page["previews"])

		# a new picture from the phone, the Bangla heading changed, one card added
		buf = io.BytesIO()
		Image.new("RGB", (800, 1000), (10, 120, 60)).save(buf, "JPEG")
		pic = web_admin.add_web_picture(payload={"image_base64": base64.b64encode(buf.getvalue()).decode()})
		self.assertTrue(pic["ref"].startswith("media:web-") and pic["ref"].endswith("@0.8"), pic)
		en, bn = page["en"], page["bn"]
		en["hero_img"]["src"] = bn["hero_img"]["src"] = pic["ref"]
		bn["h1"] = "টাঙ্গাইলের শাড়ি"
		en["why"].append({"title": "B"})
		bn["why"].append({"title": "খ"})
		self.assertTrue(web_admin.save_web_content(payload={"section": "home", "en": en, "bn": bn})["success"])
		self.assertFalse(web_admin.save_web_content(payload={"section": "nope", "en": {}, "bn": {}})["success"])

		self.assertEqual(sync.push_media(), 1)
		mid = pic["ref"][6:].split("@")[0]
		self.assertEqual(sorted(self.site.media[mid]), [480, 960, 1600])
		self.assertTrue(sync.push_content())
		pushed = {(r["lang"], r["path"]): r["value"] for r in self.site.content}
		self.assertEqual(set(pushed), {("en", "home"), ("bn", "home")}, "one row per language and page; the old home.h1 row folded in")
		self.assertEqual(pushed[("bn", "home")]["h1"], "টাঙ্গাইলের শাড়ি")
		self.assertEqual(pushed[("en", "home")]["h1"], "Sarees from Demo Town")
		self.assertEqual(len(pushed[("en", "home")]["why"]), 2)
		self.assertFalse(sync.push_content(), "unchanged: not sent again")

		# shared section (shop details): one value for both languages; saving the defaults removes the override
		shop = web_admin.get_web_content(section="shop")
		self.assertIsNone(shop["bn"])
		web_admin.save_web_content(payload={"section": "shop", "en": {"phone": "+8801700000000"}})
		self.assertIn(("*", "shop"), {(r["lang"], r["path"]) for r in web_admin.rows()})
		web_admin.save_web_content(payload={"section": "shop", "en": {"phone": "+880"}})
		self.assertNotIn(("*", "shop"), {(r["lang"], r["path"]) for r in web_admin.rows()})

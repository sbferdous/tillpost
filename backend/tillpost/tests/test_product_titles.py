# Copyright (c) 2026, Tillpost and contributors
"""Product titles: built from picked fields and the patterns in settings; suggestions only from the fabric list."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.app_config import KEY, save_app_config
from tillpost.api.catalog import get_catalog_snapshot
from tillpost.api.product_titles import get_title_review, render, save_product_titles, suggest
from tillpost.tests.test_pieces import _memo_product


class TestProductTitles(FrappeTestCase):
	def setUp(self):
		self._old = frappe.db.get_value("DefaultValue", {"parent": "__default", "defkey": KEY}, "defvalue")
		self.addCleanup(lambda: frappe.db.set_default(KEY, self._old or "{}"))
		frappe.db.set_default(KEY, "{}")

	def test_render_and_suggest(self):
		self.assertEqual(render("{fabric} {category}", "Jamdani", "Saree", ""), "Jamdani Saree")
		self.assertEqual(render("{fabric} {category}", "", "Saree", ""), "Saree", "an empty blank leaves no gap")
		self.assertEqual(render("{design} · {fabric}", "Silk", "Saree", ""), "Silk", "no dangling separator")
		fabrics = ["Silk", "Half Silk", "Jamdani"]
		self.assertEqual(suggest("MESI KHALI JAMDANI ROYAL GRACE-SL4 - White - Free Size", fabrics),
			{"fabric": "Jamdani", "design": "Mesi Khali"})
		self.assertEqual(suggest("a962 Mesi Khali Jamdani Royal Grace-SL4", fabrics)["design"], "Mesi Khali")
		self.assertEqual(suggest("RED HALF SILK", fabrics)["fabric"], "Half Silk", "the longer fabric wins")
		self.assertEqual(suggest("BLUE KURTI NEW", fabrics), {"fabric": "", "design": ""}, "no fabric word, no guess")

	def test_save_titles_reach_the_phone_copy_and_bad_rows_refuse_all(self):
		code, _ = _memo_product(1)
		head = frappe.db.get_value("Item", code, "variant_of") or code
		group = frappe.db.get_value("Item", head, "item_group")

		bad = save_product_titles(rows=[{"item_code": head, "fabric": "Jamdani", "design": "Mesi Khali"},
			{"item_code": head, "fabric": "Plastic"}])
		self.assertFalse(bad["success"])
		self.assertIn("not in the Fabrics list", bad["error"])
		self.assertFalse(frappe.db.get_value("Item", head, "tillpost_fabric"), "all or nothing")

		ok = save_product_titles(rows=[{"item_code": head, "fabric": "jamdani", "design": "  Mesi   Khali "}])
		self.assertTrue(ok["success"], ok)
		item = next(i for i in get_catalog_snapshot()["items"] if i["item_code"] == code)
		self.assertEqual((item["title"], item["subtitle"]), (f"Jamdani {group}", "Mesi Khali"))
		self.assertEqual(item["fabric"], "Jamdani", "stored as the list writes it")

		save_app_config(payload={"values": {"products.title_pattern": "{design} {fabric}"}})
		item = next(i for i in get_catalog_snapshot()["items"] if i["item_code"] == code)
		self.assertEqual(item["title"], "Mesi Khali Jamdani", "the pattern is a setting, not code")

		fam = next(f for f in get_title_review()["families"] if f["item_code"] == head)
		self.assertTrue(fam["named"])
		self.assertTrue(fam["supplier"], "supplier shown in the app from the memo")

	def test_pattern_and_list_settings_refuse_with_reasons(self):
		r = save_app_config(payload={"values": {"products.title_pattern": "{colour} {category}"}})
		self.assertFalse(r["success"])
		self.assertIn("{colour} is not known", r["error"])
		r = save_app_config(payload={"values": {"products.title_pattern": "Saree"}})
		self.assertIn("needs at least one", r["error"])
		r = save_app_config(payload={"values": {"products.fabrics": ["Silk", " silk ", "  Jamdani  ", ""]}})
		self.assertTrue(r["success"], r)
		self.assertEqual(r["values"]["products.fabrics"], ["Silk", "Jamdani"], "repeats and blanks dropped")

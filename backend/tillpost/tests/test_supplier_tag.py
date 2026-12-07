# Copyright (c) 2026, Tillpost and contributors
"""The supplier's short code: made from the name, unique, stamped on the pieces that came from them."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api import supplier_tag as st
from tillpost.api.listing import create_packet


class TestSupplierTag(FrappeTestCase):
	def test_codes_from_names(self):
		self.assertEqual(st._make_code("SOBUJ NAYON TEXTILE"), "SNT")
		self.assertEqual(st._make_code("Jaganeswar and co."), "JAG")
		self.assertEqual(st._make_code("Rahim"), "RAH")
		self.assertEqual(st._make_code("রহিম ক্লথ"), "S", "Bangla-only name: numbered fallback")

	def test_stamp_and_unique_codes(self):
		tag = frappe.generate_hash(length=4).upper()
		r = create_packet(name=f"Sup Kurti {tag}", item_group="All Item Groups", selling_price=900, lines=[{"size": "", "colour": "Red", "qty": 1}])
		piece = r["packet"]["pieces"][0]["item_code"]

		a = st.set_items_supplier(item_codes=[piece], supplier=f"Zeta Quilt {tag}")
		self.assertTrue(a["success"], a)
		self.assertEqual(frappe.db.get_value("Item", piece, "tillpost_supplier"), a["supplier"])
		self.assertTrue(a["code"].startswith("ZQ"), a["code"])
		self.assertEqual(st.supplier_code(a["supplier"]), a["code"])

		b = st.set_items_supplier(item_codes=[], supplier=f"Zeta Quill {tag}")
		self.assertNotEqual(a["code"], b["code"], "two suppliers never share a code")

		c = st.set_items_supplier(item_codes=[piece], supplier=f"Zeta Quill {tag}")
		self.assertEqual(frappe.db.get_value("Item", piece, "tillpost_supplier"), c["supplier"], "the latest batch's supplier")
		self.assertIn(c["code"], [s["code"] for s in st.get_supplier_choices()["suppliers"]])

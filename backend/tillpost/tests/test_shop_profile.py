# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Shop profile persistence: Settings -> About Shop saves, and receipts use the saved details."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.settings import get_shop_info_dict, update_shop_info
from tillpost.receipts.generator import compile_receipt

_KEYS = ("tillpost_shop_name", "tillpost_shop_full_address", "tillpost_shop_phone", "tillpost_shop_tax_id")


class TestShopProfile(FrappeTestCase):
	def setUp(self):
		self._saved = {k: frappe.db.get_default(k) for k in _KEYS}
		company = get_shop_info_dict()["company"]
		self._company = frappe.db.get_value("Company", company, ["phone_no", "tax_id"], as_dict=True)
		# update_shop_info also writes the linked shop Address; snapshot it so tests leave no trace.
		self._addresses = {
			a: frappe.db.get_value("Address", a, ["phone", "email_id"], as_dict=True)
			for a in frappe.get_all(
				"Dynamic Link", filters={"link_doctype": "Company", "link_name": company, "parenttype": "Address"}, pluck="parent"
			)
		}

	def tearDown(self):
		for k, v in self._saved.items():
			frappe.db.set_default(k, v or "")
		frappe.db.set_value("Company", get_shop_info_dict()["company"], self._company)
		for name, vals in self._addresses.items():
			frappe.db.set_value("Address", name, vals, update_modified=False)
		frappe.db.commit()

	def test_settings_payload_persists_name_address_phone_bin(self):
		# Exact payload shape sent by the Flutter Settings screen (no session token in sandbox mode)
		res = update_shop_info(
			shop_name="QA Boutique Demo Town",
			full_address="12 College Road, Demo Town",
			phone="01711111111",
			tax_id="BIN-QA-0001",
		)
		self.assertTrue(res["success"], res)

		info = get_shop_info_dict()
		self.assertEqual(info["shop_name"], "QA Boutique Demo Town")
		self.assertEqual(info["full_address"], "12 College Road, Demo Town")
		self.assertEqual(info["phone"], "01711111111")
		self.assertEqual(info["tax_id"], "BIN-QA-0001")

	def test_receipt_without_shop_args_uses_saved_profile(self):
		update_shop_info(shop_name="QA Boutique Demo Town", full_address="12 College Road, Demo Town", phone="01711111111")
		doc = {
			"name": "QA-RCPT-1",
			"posting_date": "2026-11-06",
			"posting_time": "12:00:00",
			"customer": "Walk-in Customer",
			"grand_total": 100,
			"paid_amount": 100,
			"change_amount": 0,
			"items": [{"item_name": "Test Hijab", "qty": 1, "rate": 100, "amount": 100}],
		}
		text = compile_receipt(doc)["formatted_text"]
		self.assertIn("QA Boutique Demo Town", text)
		self.assertIn("12 College Road, Demo Town", text)
		self.assertIn("01711111111", text)

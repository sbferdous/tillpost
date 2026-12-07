# Copyright (c) 2026, Tillpost and contributors
"""App settings: defaults, saving, refusals with reasons, and ERPNext-owned lists staying the truth."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.app_config import KEY, get_app_config, save_app_config


class TestAppConfig(FrappeTestCase):
	def setUp(self):
		# read the row itself: get_default can return a cached value, and the test's own save would then stick
		self._old = frappe.db.get_value("DefaultValue", {"parent": "__default", "defkey": KEY}, "defvalue")
		self.addCleanup(lambda: frappe.db.set_default(KEY, self._old or "{}"))
		frappe.db.set_default(KEY, "{}")
		for mop in ("Cash", "bKash"):
			if not frappe.db.exists("Mode of Payment", mop):
				frappe.get_doc({"doctype": "Mode of Payment", "mode_of_payment": mop, "type": "Cash" if mop == "Cash" else "Bank"}).insert()

	def test_defaults_schema_and_payment_modes_from_erpnext(self):
		r = get_app_config()
		self.assertTrue(r["success"])
		self.assertEqual(r["values"]["offline.catalog_refresh_hours"], 12)
		pm = next(s for s in r["schema"] if s["key"] == "sales.payment_modes")
		self.assertIn("Cash", pm["options"], "options are ERPNext's enabled Modes of Payment")
		self.assertTrue(set(r["values"]["sales.payment_modes"]) <= set(pm["options"]), "a default that isn't in ERPNext is dropped")
		self.assertIn("Cash", r["payment_accounts"])
		self.assertEqual(r["payment_types"]["Cash"], "Cash")

	def test_save_is_all_or_nothing_with_reasons(self):
		bad = save_app_config(payload={"values": {"offline.catalog_refresh_hours": 6, "offline.lookup_timeout_seconds": 999}})
		self.assertFalse(bad["success"])
		self.assertIn("between 2 and 30", bad["error"])
		self.assertEqual(get_app_config()["values"]["offline.catalog_refresh_hours"], 12, "nothing saved when one is wrong")

		for values, reason in [
			({"phone.menu": ["sales"]}, "must stay"),
			({"phone.menu": ["counter", "settings", "casino"]}, "not available"),
			({"sales.payment_modes": []}, "at least one"),
			({"sales.payment_modes": ["Gold coins"]}, "not available"),
			({"no.such": 1}, "Unknown setting"),
		]:
			r = save_app_config(payload={"values": values})
			self.assertFalse(r["success"], values)
			self.assertIn(reason, r["error"])

		ok = save_app_config(payload={"values": {"offline.catalog_refresh_hours": 6, "phone.menu": ["counter", "sales", "settings", "sales"],
			"sales.payment_modes": ["bKash", "Cash"]}, "by": "Owner"})
		self.assertTrue(ok["success"], ok)
		v = get_app_config()
		self.assertEqual(v["values"]["phone.menu"], ["counter", "sales", "settings"], "order kept, repeats dropped")
		self.assertEqual(v["values"]["sales.payment_modes"], ["bKash", "Cash"])
		self.assertTrue(v["updated"].endswith("Owner"))

	def test_a_payment_mode_switched_off_in_erpnext_disappears_from_the_till(self):
		save_app_config(payload={"values": {"sales.payment_modes": ["bKash", "Cash"]}})
		frappe.db.set_value("Mode of Payment", "bKash", "enabled", 0)
		self.addCleanup(lambda: frappe.db.set_value("Mode of Payment", "bKash", "enabled", 1))
		self.assertEqual(get_app_config()["values"]["sales.payment_modes"], ["Cash"])

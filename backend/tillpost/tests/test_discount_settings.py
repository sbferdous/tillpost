# Copyright (c) 2026, Tillpost and contributors
"""Saving part of the discount rules keeps the rest (special offers too) and understands the app's key names."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.settings import get_discount_settings, update_discount_settings


class TestDiscountSettings(FrappeTestCase):
	def setUp(self):
		before = frappe.db.get_default("tillpost_discount_settings")
		self.addCleanup(lambda: (frappe.db.set_default("tillpost_discount_settings", before), frappe.db.commit()))

	def test_partial_save_keeps_the_rest(self):
		offers = [{"name": "Eid", "percentage": 15, "active": True}]
		update_discount_settings(discount_settings={"special_offers": offers, "max_flat_discount": 700, "allow_fixed": True})
		update_discount_settings(discount_settings={"max_percentage_discount": 20, "allow_fixed_discount": False})
		d = get_discount_settings()["discount_settings"]
		self.assertEqual(d["special_offers"], offers, "offers survive a save that does not mention them")
		self.assertEqual((d["max_flat_discount"], d["max_percentage_discount"]), (700, 20))
		self.assertFalse(d["allow_fixed"], "the app's allow_fixed_discount is understood")

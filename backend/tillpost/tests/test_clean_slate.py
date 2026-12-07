# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Guards of the zero-data production reset. The purge itself is never run here: it would wipe the sandbox."""

from unittest.mock import patch

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.setup.clean_slate import CONFIRM_PHRASE, reset_to_clean_shop


class TestCleanSlateGuards(FrappeTestCase):
	def setUp(self):
		self.items_before = frappe.db.count("Item")

	def tearDown(self):
		self.assertEqual(frappe.db.count("Item"), self.items_before, "nothing may be deleted")

	def test_requires_exact_confirm_phrase(self):
		self.assertFalse(reset_to_clean_shop()["success"])
		self.assertFalse(reset_to_clean_shop(confirm="yes")["success"])

	def test_refuses_on_sandbox(self):
		res = reset_to_clean_shop(confirm=CONFIRM_PHRASE)
		self.assertFalse(res["success"])
		self.assertIn("production", res["error"])

	def test_refuses_second_run_on_production(self):
		conf = frappe._dict(frappe.conf, tillpost_environment="production", tillpost_clean_slate_done=1)
		with patch.object(frappe.local, "conf", conf):
			res = reset_to_clean_shop(confirm=CONFIRM_PHRASE)
		self.assertFalse(res["success"])
		self.assertIn("already", res["error"])

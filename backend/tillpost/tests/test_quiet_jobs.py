# Copyright (c) 2026, Tillpost and contributors
"""Unused ERPNext jobs are stopped after migrate; stock, accounts and our own jobs keep running."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.setup.quiet_jobs import QUIET, execute


class TestQuietJobs(FrappeTestCase):
	def test_unused_stopped_needed_running(self):
		execute()
		running = set(frappe.get_all("Scheduled Job Type", filters={"stopped": 0}, pluck="method"))
		self.assertFalse(running & set(QUIET), "no quiet job runs")
		for needed in ("erpnext.stock.doctype.repost_item_valuation.repost_item_valuation.repost_entries",
				"erpnext.accounts.doctype.fiscal_year.fiscal_year.auto_create_fiscal_year",
				"frappe.core.doctype.log_settings.log_settings.run_log_clean_up",
				"tillpost.website_sync.run"):
			if frappe.db.exists("Scheduled Job Type", {"method": needed}):
				self.assertIn(needed, running, needed)

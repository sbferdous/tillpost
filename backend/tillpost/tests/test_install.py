import frappe
from frappe.tests import IntegrationTestCase


class TestFreshInstall(IntegrationTestCase):
	def test_patch_fields_exist(self):
		# Fresh sites skip patches.txt; tillpost.install.after_install must have run them.
		self.assertTrue(frappe.db.has_column("Sales Invoice", "client_tx_id"))

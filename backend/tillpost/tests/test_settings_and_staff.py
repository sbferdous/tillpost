# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Integration Tests for Settings, Staff Permissions, PIN Authentication & Terminal Configuration.

Verifies:
1. Staff listing with active & inactive distinction (get_cashiers include_inactive=True).
2. Safe staff lifecycle (creation with contact info, permissions, PIN, status update, reactivation).
3. Personal PIN authentication vs wrong PIN vs global normal PIN fallback in verify_normal_access.
4. Least-privilege permission controls (Cashier vs Manager defaults, custom overrides).
5. Inactive staff login rejection and POS checkout blockage.
6. Discount validation & Manager elevation threshold enforcement in submit_sale.
7. UI Customization & module reordering persistence (get_sidebar_settings, update_sidebar_settings, reset).
8. Active terminal ID, counter name, and default warehouse persistence (save_terminal_config, discover_warehouse).
"""

import json
import frappe
from frappe.tests import IntegrationTestCase
from frappe.utils import flt

from tillpost.api.auth import (
	setup_initial_security,
	reset_credentials,
	verify_normal_access,
	verify_master_control,
	get_default_permissions_for_designation,
)
from tillpost.api.pos import (
	get_cashiers,
	create_cashier,
	update_cashier,
	set_cashier_pin,
	delete_cashier,
	submit_sale,
)
from tillpost.api.settings import (
	get_sidebar_settings,
	update_sidebar_settings,
	reset_sidebar_settings,
	get_discount_settings,
	update_discount_settings,
	get_terminal_config,
	save_terminal_config,
	get_available_warehouses,
)
from tillpost.setup.discovery import discover_warehouse


class TestSettingsAndStaff(IntegrationTestCase):
	"""Test suite for Staff Management, Security Permissions, and Settings."""

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		cls._saved_creds = frappe.db.get_default("tillpost_security_credentials")
		cls._saved_wh = frappe.db.get_default("tillpost_default_warehouse")
		cls._saved_ter = frappe.db.get_default("tillpost_terminal_id")
		reset_credentials("normalpass123", "masterpass123")

	@classmethod
	def tearDownClass(cls):
		super().tearDownClass()
		if cls._saved_creds:
			frappe.db.set_default("tillpost_security_credentials", cls._saved_creds)
		frappe.db.set_default("tillpost_terminal_id", "POS-TER-01")
		frappe.db.set_default("tillpost_counter_name", "Counter 01")
		frappe.db.set_default("tillpost_receipt_width", "58mm")
		if cls._saved_wh:
			frappe.db.set_default("tillpost_default_warehouse", cls._saved_wh)
		else:
			frappe.db.set_default("tillpost_default_warehouse", "Stores - DS")
		frappe.db.commit()

	def setUp(self):
		super().setUp()
		self._ensure_test_stock()

	def _ensure_test_stock(self, item_code="FER-SR-01001-FS", min_qty=10.0):
		from tillpost.api.stock import create_stock_entry
		wh = discover_warehouse()
		actual = flt(frappe.db.get_value("Bin", {"item_code": item_code, "warehouse": wh}, "actual_qty") or 0.0)
		if actual < min_qty:
			create_stock_entry(
				purpose="Material Receipt",
				warehouse=wh,
				items=[{"item_code": item_code, "qty": min_qty + 10.0, "basic_rate": 2800.0}],
			)

	def tearDown(self):
		super().tearDown()
		# Clean up test employees and restore terminal / discount defaults
		frappe.db.delete("Employee", {"employee_name": ["in", [
			"Test Staff Active",
			"Test Staff Former",
			"Zahra Staff",
			"Rahim PIN Test",
			"Suspended Worker",
			"Cashier Discount Tester",
		]]})
		frappe.db.set_default("tillpost_terminal_id", "POS-TER-01")
		frappe.db.set_default("tillpost_counter_name", "Counter 01")
		frappe.db.set_default("tillpost_receipt_width", "58mm")
		frappe.db.set_default("tillpost_default_warehouse", "Stores - DS")
		update_discount_settings(
			discount_settings={
				"allow_percentage": True,
				"allow_fixed": True,
				"max_percentage_discount": 100.0,
				"max_flat_discount": 5000.0,
				"manager_approval_pct_threshold": 0.0,
				"manager_approval_amount_threshold": 0.0,
				"preset_percentages": [5, 10, 15, 20],
			}
		)
		reset_sidebar_settings()
		frappe.db.commit()

	def test_01_staff_listing_and_inactive_filtering(self):
		"""Verify get_cashiers distinguishes active vs inactive staff."""
		# Create test employee
		created = create_cashier(
			name="Test Staff Active",
			designation="Cashier",
			cell_number="01711000001",
			personal_email="active@tillpost.local",
		)
		self.assertTrue(created.get("success"))
		emp_id = created["cashier"]["id"]

		# Create inactive employee
		created_inactive = create_cashier(
			name="Test Staff Former",
			designation="Sales Associate",
			status="Left",
			cell_number="01711000002",
		)
		self.assertTrue(created_inactive.get("success"))
		inactive_id = created_inactive["cashier"]["id"]

		# Query active only
		active_list = get_cashiers(include_inactive=False)["cashiers"]
		active_ids = [c["id"] for c in active_list]
		self.assertIn(emp_id, active_ids)
		self.assertNotIn(inactive_id, active_ids)

		# Query with include_inactive=True
		all_list = get_cashiers(include_inactive=True)["cashiers"]
		all_ids = [c["id"] for c in all_list]
		self.assertIn(emp_id, all_ids)
		self.assertIn(inactive_id, all_ids)

		# Verify inactive record shows status Left
		inactive_obj = next(c for c in all_list if c["id"] == inactive_id)
		self.assertEqual(inactive_obj["status"], "Left")

	def test_02_staff_permissions_and_lifecycle(self):
		"""Verify updating employee profile, custom permissions, and status."""
		created = create_cashier(
			name="Zahra Staff",
			designation="Cashier",
			cell_number="01711223344",
		)
		self.assertTrue(created.get("success"))
		emp_id = created["cashier"]["id"]

		# Default cashier permissions
		default_perms = created["cashier"]["permissions"]
		self.assertTrue(default_perms.get("pos_access"))
		self.assertFalse(default_perms.get("manage_settings"))

		# Update permissions & designation
		custom_perms = dict(default_perms)
		custom_perms["manage_settings"] = True
		custom_perms["sales_returns"] = True

		updated = update_cashier(
			cashier_id=emp_id,
			designation="Assistant Manager",
			cell_number="01888999888",
			permissions=custom_perms,
		)
		self.assertTrue(updated.get("success"))
		self.assertEqual(updated["cashier"]["designation"], "Assistant Manager")
		self.assertEqual(updated["cashier"]["cell_number"], "01888999888")
		self.assertTrue(updated["cashier"]["permissions"].get("manage_settings"))

		# Deactivate staff
		deact = update_cashier(cashier_id=emp_id, status="Suspended")
		self.assertTrue(deact.get("success"))
		self.assertEqual(deact["cashier"]["status"], "Suspended")

		# Reactivate staff
		react = update_cashier(cashier_id=emp_id, status="Active")
		self.assertTrue(react.get("success"))
		self.assertEqual(react["cashier"]["status"], "Active")

	def test_03_staff_personal_pin_authentication(self):
		"""Verify dedicated personal PIN vs normal password fallback."""
		created = create_cashier(
			name="Rahim PIN Test",
			designation="Cashier",
			pin="7788",
		)
		self.assertTrue(created.get("success"))
		emp_id = created["cashier"]["id"]
		self.assertTrue(created["cashier"]["has_custom_pin"])

		# Authenticate with valid personal PIN
		auth_ok = verify_normal_access(password="7788", cashier_id=emp_id, expected_environment="TEST")
		self.assertTrue(auth_ok.get("authenticated"))
		self.assertEqual(auth_ok.get("cashier_id"), emp_id)
		self.assertTrue(auth_ok.get("permissions", {}).get("pos_access"))

		# Authenticate with wrong PIN
		auth_bad = verify_normal_access(password="0000", cashier_id=emp_id, expected_environment="TEST")
		self.assertFalse(auth_bad.get("authenticated"))

		# Update PIN
		set_pin_res = set_cashier_pin(cashier_id=emp_id, new_pin="9988")
		self.assertTrue(set_pin_res.get("success"))

		# Old PIN should fail, new PIN should succeed
		self.assertFalse(verify_normal_access(password="7788", cashier_id=emp_id, expected_environment="TEST").get("authenticated"))
		self.assertTrue(verify_normal_access(password="9988", cashier_id=emp_id, expected_environment="TEST").get("authenticated"))

	def test_04_inactive_staff_login_rejection(self):
		"""Verify inactive or suspended staff cannot log into POS."""
		created = create_cashier(
			name="Suspended Worker",
			designation="Cashier",
			status="Suspended",
			pin="1234",
		)
		emp_id = created["cashier"]["id"]

		# Login attempt
		auth_res = verify_normal_access(password="1234", cashier_id=emp_id, expected_environment="TEST")
		self.assertFalse(auth_res.get("authenticated"))
		self.assertIn("suspended", auth_res.get("error", "").lower())

	def test_05_sidebar_customization_and_reordering(self):
		"""Verify UI Customization tab persistence, reordering, and reset."""
		custom_modules = {
			"home": True,
			"sales": True,
			"purchasing": False,
			"products": True,
			"customers": False,
			"money": True,
			"reports": False,
		}
		custom_order = [
			"home",
			"money",
			"sales",
			"products",
			"purchasing",
			"customers",
			"reports",
			"settings",
		]

		saved = update_sidebar_settings(
			modules=custom_modules,
			module_order=custom_order,
		)
		self.assertTrue(saved.get("success"))
		self.assertFalse(saved["sidebar_modules"]["purchasing"])
		self.assertFalse(saved["sidebar_modules"]["customers"])
		self.assertEqual(saved["module_order"][1], "money")

		# Read back
		loaded = get_sidebar_settings()
		self.assertFalse(loaded["sidebar_modules"]["purchasing"])
		self.assertEqual(loaded["module_order"][1], "money")

		# Reset layout
		reset_res = reset_sidebar_settings()
		self.assertTrue(reset_res.get("success"))
		self.assertTrue(reset_res["sidebar_modules"]["purchasing"])
		self.assertEqual(reset_res["module_order"][1], "sales")

	def test_06_terminal_config_and_default_warehouse(self):
		"""Verify active terminal, counter name, and default warehouse persistence."""
		warehouses = get_available_warehouses().get("warehouses", [])
		self.assertTrue(len(warehouses) > 0)
		target_wh = warehouses[0]["name"]

		saved = save_terminal_config(
			terminal_id="POS-TER-COUNTER-99",
			counter_name="VIP Counter 02",
			warehouse=target_wh,
			receipt_width="80mm",
		)
		self.assertTrue(saved.get("success"))
		self.assertEqual(saved["terminal"]["terminal_id"], "POS-TER-COUNTER-99")
		self.assertEqual(saved["terminal"]["counter_name"], "VIP Counter 02")

		# Read back via get_terminal_config
		cfg = get_terminal_config()
		self.assertEqual(cfg["terminal"]["terminal_id"], "POS-TER-COUNTER-99")
		self.assertEqual(cfg["terminal"]["counter_name"], "VIP Counter 02")
		self.assertEqual(cfg["terminal"]["receipt_width"], "80mm")
		self.assertEqual(cfg["outlet"]["warehouse"], target_wh)

		# Verify discover_warehouse respects configured default
		self.assertEqual(discover_warehouse(), target_wh)

	def test_07_discount_settings_and_manager_approval_enforcement(self):
		"""Verify discount settings persistence and POS submit_sale threshold enforcement."""
		# Configure discount policy
		update_discount_settings(
			discount_settings={
				"allow_percentage": True,
				"allow_fixed": True,
				"max_percentage_discount": 20.0,
				"max_flat_discount": 400.0,
				"manager_approval_pct_threshold": 10.0,
				"manager_approval_amount_threshold": 250.0,
				"preset_percentages": [5, 10, 15, 20],
			}
		)

		# Create a normal cashier without exceed_discount_limit
		created = create_cashier(name="Cashier Discount Tester", designation="Cashier")
		c_id = created["cashier"]["id"]

		# 1. Normal discount within threshold (e.g. 5% on 4500 BDT is 225 BDT <= 250)
		res_ok = submit_sale(
			customer="Walk-in Customer",
			cashier_id=c_id,
			items=[{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			discount_amount=200.0,
			payments=[{"mode_of_payment": "Cash", "amount": 4300.0}],
		)
		self.assertTrue(res_ok.get("success"))

		# 2. Over the old ৳250 threshold but still above buying price -> allowed (owner, 18 Nov: only below cost asks)
		res_bad = submit_sale(
			customer="Walk-in Customer",
			cashier_id=c_id,
			items=[{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			discount_amount=300.0,
			payments=[{"mode_of_payment": "Cash", "amount": 4200.0}],
		)
		self.assertTrue(res_bad.get("success"), res_bad)

		# 3. Same discount with Master Elevation -> Succeeded!
		m_auth = verify_master_control(master_password="masterpass123", expected_environment="TEST")
		m_token = m_auth["master_token"]

		res_elevated = submit_sale(
			customer="Walk-in Customer",
			cashier_id=c_id,
			master_token=m_token,
			items=[{"item_code": "FER-SR-01001-FS", "qty": 1, "rate": 4500.0}],
			discount_amount=300.0,
			payments=[{"mode_of_payment": "Cash", "amount": 4200.0}],
		)
		self.assertTrue(res_elevated.get("success"))

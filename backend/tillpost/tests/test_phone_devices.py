# Copyright (c) 2026, Tillpost and contributors
"""Phone sign-in: PIN once registers the phone; its device key gives fresh sessions until the PC revokes it."""

import frappe
from frappe.tests.utils import FrappeTestCase

import json
import secrets
import time

from tillpost.api.auth import _USER_SESSIONS_CACHE_KEY, get_authenticated_session, get_server_environment
from tillpost.api.phone_devices import list_phones, register_phone, resume_phone, revoke_phone


class TestPhoneDevices(FrappeTestCase):
	def setUp(self):
		from tillpost.api.pos import set_cashier_pin

		self.emp = frappe.get_doc({"doctype": "Employee", "first_name": "Phone", "last_name": f"Tester {frappe.generate_hash(length=4)}",
			"gender": "Female", "date_of_birth": "1990-01-01", "date_of_joining": "2024-01-01", "status": "Active",
			"company": frappe.db.get_single_value("Global Defaults", "default_company") or frappe.get_all("Company", pluck="name")[0]}).insert(ignore_permissions=True)
		set_cashier_pin(cashier_id=self.emp.name, new_pin="482913")
		self.addCleanup(self._tidy)  # set_cashier_pin commits: undo by hand so the sandbox staff list stays clean
		self.env = get_server_environment()["environment"]
		self.owner = self._session("Owner")

	def _session(self, role):
		info, now, token = get_server_environment(), time.time(), secrets.token_hex(32)
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps({"token": token, "role": role, "created_at": now, "expires_at": now + 3600,
			"last_activity": now, "environment": info["environment"], "server_instance_id": info["server_instance_id"]}), shared=True)
		return token

	def _tidy(self):
		frappe.db.set_value("Employee", self.emp.name, "status", "Left")
		frappe.db.sql("delete from tabDefaultValue where defkey = %s", f"tillpost_pin_{self.emp.name}")
		for r in list_phones(session_token=self.owner)["phones"]:
			if r["name"] == self.emp.employee_name:
				frappe.db.sql("delete from tabDefaultValue where defkey = %s", f"tillpost_phone_{r['device_id']}")
		frappe.db.commit()

	def test_register_resume_revoke(self):
		bad = register_phone(cashier_id=self.emp.name, pin="000000", expected_environment=self.env)
		self.assertFalse(bad["success"])
		self.assertNotIn("device_key", bad, "a wrong PIN registers nothing")

		r = register_phone(cashier_id=self.emp.name, pin="482913", expected_environment=self.env, device_name="Samsung A15")
		self.assertTrue(r["success"], r)
		self.assertEqual(len(r["device_key"]), 64)
		phone = next(p for p in list_phones(session_token=self.owner)["phones"] if p["device_id"] == r["device_id"])
		self.assertEqual((phone["device_name"], phone["revoked"]), ("Samsung A15", False))
		self.assertNotIn("key_hash", phone, "keys never leave the server")

		again = resume_phone(device_id=r["device_id"], device_key=r["device_key"])
		self.assertTrue(again["success"], again)
		self.assertNotEqual(again["session_token"], r["session_token"], "a fresh session")
		self.assertEqual(get_authenticated_session(again["session_token"])["cashier_id"], self.emp.name)

		self.assertFalse(resume_phone(device_id=r["device_id"], device_key="0" * 64)["success"], "wrong key")
		self.assertFalse(list_phones()["success"], "nobody signed in: no list")
		self.assertFalse(revoke_phone(device_id=r["device_id"], session_token=again["session_token"])["success"], "a cashier cannot remove phones")
		self.assertTrue(revoke_phone(device_id=r["device_id"], session_token=self.owner)["success"])
		cut = resume_phone(device_id=r["device_id"], device_key=r["device_key"])
		self.assertFalse(cut["success"])
		self.assertTrue(cut["signed_out"])

	def test_inactive_staff_is_signed_out(self):
		r = register_phone(cashier_id=self.emp.name, pin="482913", expected_environment=self.env)
		frappe.db.set_value("Employee", self.emp.name, "status", "Left")
		out = resume_phone(device_id=r["device_id"], device_key=r["device_key"])
		self.assertFalse(out["success"])
		self.assertIn("not active", out["error"])

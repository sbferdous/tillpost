# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Integration Tests for Role-Based Authentication, Setup Wizard & Bootstrap Protection.

Verifies against a DISPOSABLE DATABASE REPLICA (test_role_disposable_sandbox):
1. Disposable database proof and isolation from main TEST database.
2. One-time bootstrap secret generation and LAN hijacking defense.
3. First-time setup validation (environment check, password strength, 6-digit PIN rules).
4. Atomic creation of Owner User/Employee, Cashiers, and 10 one-time recovery codes.
5. Permanent initialization lock and bootstrap secret destruction.
6. Shop Owner & Administrator password authentication and role resolution.
7. Cashier 6-digit PIN authentication with session token issuance.
8. Progressive rate limiting and temporary lockout on failed PIN attempts.
9. One-time emergency recovery code redemption and single-use burning.
10. Session logout and elevation revocation.
11. Owner vs Admin vs Cashier role separation and permission enforcement.
12. Disabled user & employee immediate access revocation.
13. Prevention of client spoofing of cashier identity in POS sale submission.
14. Session lifecycle: idle timeout (30m) and absolute expiry (12h).
15. Bootstrap security: concurrency lock defense and expired token rejection.
16. Recovery code security: hashes only, immutable audit log, and no silent auto-session.
"""

from contextlib import contextmanager
import json
import os
import subprocess
import time
import frappe
from frappe.tests import IntegrationTestCase

from tillpost.api.auth import (
	get_or_create_bootstrap_secret,
	get_bootstrap_secret_path,
	get_security_status,
	get_environment_info,
	verify_master_control,
	is_master_authorized,
	setup_first_time,
	login_owner_or_admin,
	login_cashier_pin,
	logout_session,
	recover_with_code,
	get_authenticated_session,
	_CREDENTIALS_KEY,
	_RECOVERY_CODES_KEY,
	_BOOTSTRAP_SECRET_KEY,
	_PIN_FAILURES_KEY,
	_USER_SESSIONS_CACHE_KEY,
	_MASTER_TOKENS_CACHE_KEY,
	_RECOVERY_AUDIT_LOG_KEY,
	_RECOVERY_FAILURES_KEY,
	_hash_credential,
)
from tillpost.api.pos import (
	create_cashier,
	set_cashier_pin,
	submit_sale,
)
from tillpost.api.settings import update_shop_info


class TestRoleBasedAuth(IntegrationTestCase):
	"""Test suite for Phase 2 Role-Based Authentication and First-Time Setup Wizard."""

	_orig_db_name = None
	_disposable_db_name = "test_role_disposable_sandbox"

	@classmethod
	def setUpClass(cls):
		super().setUpClass()
		cls._orig_db_name = frappe.conf.db_name
		host = frappe.conf.db_host or "db"
		user = frappe.conf.db_name
		pwd = frappe.conf.db_password

		# 1. Clone main TEST database into disposable replica
		clone_cmd = (
			f"mariadb -h {host} -u {user} -p{pwd} -e 'CREATE DATABASE IF NOT EXISTS {cls._disposable_db_name};' && "
			f"mariadb-dump -h {host} -u {user} -p{pwd} {cls._orig_db_name} | mariadb -h {host} -u {user} -p{pwd} {cls._disposable_db_name}"
		)
		subprocess.run(clone_cmd, shell=True, check=True)

		# 2. Switch Frappe connection to disposable database replica
		frappe.conf.db_name = cls._disposable_db_name
		frappe.db._conn.select_db(cls._disposable_db_name)
		frappe.db.cur_db_name = cls._disposable_db_name

	@classmethod
	def tearDownClass(cls):
		try:
			# 1. Commit and switch back to original database
			frappe.db.commit()
			frappe.conf.db_name = cls._orig_db_name
			frappe.db._conn.select_db(cls._orig_db_name)
			frappe.db.cur_db_name = cls._orig_db_name

			# 2. Drop disposable database replica
			host = frappe.conf.db_host or "db"
			user = cls._orig_db_name
			pwd = frappe.conf.db_password
			drop_cmd = f"mariadb -h {host} -u {user} -p{pwd} -e 'DROP DATABASE IF EXISTS {cls._disposable_db_name};'"
			subprocess.run(drop_cmd, shell=True, check=True)
		finally:
			super().tearDownClass()

	def setUp(self):
		super().setUp()
		frappe.cache.delete_key(_RECOVERY_FAILURES_KEY)
		frappe.cache.delete_value(_RECOVERY_FAILURES_KEY, shared=True)
		# Enforce and log that every test is executing strictly on the disposable replica
		actual_db = frappe.db.sql("SELECT DATABASE()")[0][0]
		print(
			f"\n[DISPOSABLE DB EVIDENCE] {self._testMethodName}: "
			f"frappe.conf.db_name = {frappe.conf.db_name} | MariaDB SELECT DATABASE() = {actual_db}"
		)
		self.assertEqual(frappe.conf.db_name, self._disposable_db_name)
		self.assertEqual(actual_db, self._disposable_db_name)

	@contextmanager
	def _scoped_uninitialized_state(self):
		"""Context manager to simulate an uninitialized server state and restore afterwards."""
		saved_creds = frappe.db.get_default(_CREDENTIALS_KEY)
		saved_recovery = frappe.db.get_default(_RECOVERY_CODES_KEY)
		saved_bootstrap = frappe.cache.get_value(_BOOTSTRAP_SECRET_KEY)

		# Clear credentials and setup lock to simulate fresh install
		frappe.db.set_default(_CREDENTIALS_KEY, json.dumps({"initialized": False}))
		frappe.db.set_default(_RECOVERY_CODES_KEY, None)
		frappe.cache.delete_key(_BOOTSTRAP_SECRET_KEY)
		frappe.cache.delete("tillpost_setup_first_time_lock")
		frappe.db.commit()

		try:
			yield
		finally:
			frappe.db.set_default(_CREDENTIALS_KEY, saved_creds)
			frappe.db.set_default(_RECOVERY_CODES_KEY, saved_recovery)
			frappe.cache.delete("tillpost_setup_first_time_lock")
			if saved_bootstrap:
				frappe.cache.set_value(_BOOTSTRAP_SECRET_KEY, saved_bootstrap)
			else:
				frappe.cache.delete_key(_BOOTSTRAP_SECRET_KEY)
			frappe.db.commit()

	def test_01_bootstrap_secret_generation_for_uninitialized_site(self):
		"""Verify bootstrap secret generates a 64-char FERI-BOOT token when uninitialized."""
		with self._scoped_uninitialized_state():
			secret = get_or_create_bootstrap_secret()
			self.assertTrue(secret.startswith("FERI-BOOT-"))
			self.assertGreater(len(secret), 25)

			# Secret is cached in Redis
			cached = frappe.cache.get_value(_BOOTSTRAP_SECRET_KEY)
			self.assertEqual(secret, cached)

			# get_security_status signals first time setup is required
			status = get_security_status()
			self.assertFalse(status.get("initialized"))
			self.assertTrue(status.get("requires_first_time_setup"))

	def test_02_setup_first_time_rejects_invalid_bootstrap_secret(self):
		"""Verify setup rejects invalid bootstrap token, preventing unauthorized LAN initialization."""
		with self._scoped_uninitialized_state():
			res = setup_first_time(
				bootstrap_secret="FERI-BOOT-ATTACKER-INVALID-TOKEN",
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidPassword123!",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier One", "pin": "123456", "designation": "Cashier"}],
				expected_environment="TEST",
			)
			self.assertFalse(res.get("success"))
			self.assertIn("Invalid or expired Installation Bootstrap Secret", res.get("error", ""))

	def test_03_setup_first_time_rejects_weak_passwords(self):
		"""Verify setup validates password complexity for Owner and Master Control."""
		with self._scoped_uninitialized_state():
			valid_secret = get_or_create_bootstrap_secret()

			# Weak Owner password (too short)
			res_weak_owner = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="short",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier One", "pin": "123456"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_weak_owner.get("success"))
			self.assertIn("at least 8 characters", res_weak_owner.get("error", ""))

			# Master equals Owner
			res_same = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="MatchingPassword123!",
				master_password="MatchingPassword123!",
				cashiers=[{"name": "Cashier One", "pin": "123456"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_same.get("success"))
			self.assertIn("different from Shop Owner password", res_same.get("error", ""))

	def test_04_setup_first_time_enforces_six_digit_numeric_pins(self):
		"""Verify setup strictly enforces 6-digit numeric PINs and rejects duplicate PINs."""
		with self._scoped_uninitialized_state():
			valid_secret = get_or_create_bootstrap_secret()

			# 4-digit PIN rejected
			res_short_pin = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidOwner123!",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier 4D", "pin": "1234"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_short_pin.get("success"))
			self.assertIn("exactly 6 numeric digits", res_short_pin.get("error", ""))

			# Non-numeric PIN rejected
			res_alpha_pin = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidOwner123!",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier Alpha", "pin": "12A456"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_alpha_pin.get("success"))
			self.assertIn("exactly 6 numeric digits", res_alpha_pin.get("error", ""))

			# Duplicate PINs between two cashiers rejected
			res_dup_pin = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidOwner123!",
				master_password="ValidMaster123!",
				cashiers=[
					{"name": "Cashier A", "pin": "654321"},
					{"name": "Cashier B", "pin": "654321"},
				],
				expected_environment="TEST",
			)
			self.assertFalse(res_dup_pin.get("success"))
			self.assertIn("Duplicate PIN detected", res_dup_pin.get("error", ""))

	def test_05_successful_first_time_setup_execution(self):
		"""Verify atomic setup creates Owner, Cashiers, 10 Recovery Codes, and locks."""
		# Ensure clean uninitialized state for the permanent setup of disposable sandbox
		frappe.db.set_default(_CREDENTIALS_KEY, json.dumps({"initialized": False}))
		frappe.db.set_default(_RECOVERY_CODES_KEY, None)
		frappe.cache.delete_key(_BOOTSTRAP_SECRET_KEY)
		frappe.cache.delete("tillpost_setup_first_time_lock")
		frappe.db.commit()

		valid_secret = get_or_create_bootstrap_secret()

		res = setup_first_time(
			bootstrap_secret=valid_secret,
			owner_name="Farzana Rahman",
			owner_username="farzana_owner",
			owner_password="OwnerStrongPass2026!",
			master_password="MasterSupervisorPass2026!",
			cashiers=[
				{"name": "Arif Hasan", "pin": "112233", "designation": "Cashier"},
				{"name": "Sadia Islam", "pin": "445566", "designation": "Supervisor"},
			],
			expected_environment="TEST",
		)

		self.assertTrue(res.get("success"))
		self.assertEqual(res.get("owner_username"), "farzana_owner@tillpost.local")
		self.assertEqual(len(res.get("cashiers", [])), 2)

		# 10 Recovery codes generated
		codes = res.get("recovery_codes")
		self.assertIsInstance(codes, list)
		self.assertEqual(len(codes), 10)
		for code in codes:
			self.assertTrue(code.startswith("REC-"))

		# Server state is now initialized and locked
		status = get_security_status()
		self.assertTrue(status.get("initialized"))
		self.assertFalse(status.get("requires_first_time_setup"))

		# Bootstrap secret is permanently destroyed
		self.assertEqual(get_or_create_bootstrap_secret(), "")
		self.assertFalse(frappe.cache.get_value(_BOOTSTRAP_SECRET_KEY))

		# Re-attempting setup is blocked
		res_repeat = setup_first_time(
			bootstrap_secret="ANY",
			owner_name="Hacker",
			owner_username="hacker",
			owner_password="HackerPass123!",
			master_password="HackerMaster123!",
			cashiers=[{"name": "Hacker", "pin": "999999"}],
			expected_environment="TEST",
		)
		self.assertFalse(res_repeat.get("success"))

	def test_06_owner_login_authentication(self):
		"""Verify Shop Owner can log in with username/password and receive Owner session."""
		res_ok = login_owner_or_admin(
			username="farzana_owner@tillpost.local",
			password="OwnerStrongPass2026!",
			expected_environment="TEST",
		)
		if not res_ok.get("authenticated"):
			res_ok = login_owner_or_admin(
				username="farzana_owner",
				password="OwnerStrongPass2026!",
				expected_environment="TEST",
			)

		self.assertTrue(res_ok.get("authenticated"))
		self.assertEqual(res_ok.get("role"), "Owner")
		self.assertTrue(bool(res_ok.get("session_token")))

		# Wrong password fails
		res_bad = login_owner_or_admin(
			username="farzana_owner",
			password="WrongPassword123!",
			expected_environment="TEST",
		)
		self.assertFalse(res_bad.get("authenticated"))

	def test_07_cashier_six_digit_pin_authentication(self):
		"""Verify Cashier logs in with 6-digit numeric PIN and receives scoped session."""
		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		self.assertTrue(bool(cashier_emp))

		res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		self.assertTrue(res.get("authenticated"))
		self.assertEqual(res.get("operator"), "Arif Hasan")
		self.assertEqual(res.get("role"), "Cashier")
		token = res.get("session_token")
		self.assertTrue(bool(token))

		session = get_authenticated_session(token)
		self.assertIsNotNone(session)
		self.assertEqual(session.get("cashier_id"), cashier_emp)
		self.assertEqual(session.get("environment"), "TEST")

	def test_08_cashier_pin_rate_limiting_and_progressive_lockout(self):
		"""Verify progressive lockout on repeated incorrect PIN attempts."""
		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		lockout_key = f"{_PIN_FAILURES_KEY}:{cashier_emp}"
		frappe.cache.delete_key(lockout_key)

		for _ in range(4):
			res_fail = login_cashier_pin(
				cashier_id=cashier_emp,
				pin="000000",
				expected_environment="TEST",
			)
			self.assertFalse(res_fail.get("authenticated"))
			self.assertFalse(res_fail.get("locked", False))

		res_locked = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="000000",
			expected_environment="TEST",
		)
		self.assertFalse(res_locked.get("authenticated"))
		self.assertTrue(res_locked.get("locked"))
		self.assertGreater(res_locked.get("lockout_seconds", 0), 0)

		frappe.cache.delete_key(lockout_key)

	def test_09_one_time_emergency_recovery_code_redemption(self):
		"""Verify one-time recovery code resets credentials and is permanently burned."""
		test_code = "REC-AAAA-BBBB"
		recovery_records = [
			{
				"hash": _hash_credential(test_code),
				"used": False,
				"used_at": None,
				"index": 1,
			}
		]
		for i in range(2, 11):
			recovery_records.append({
				"hash": _hash_credential(f"REC-TEST-CODE{i}"),
				"used": False,
				"used_at": None,
				"index": i,
			})

		frappe.db.set_default(_RECOVERY_CODES_KEY, json.dumps(recovery_records))
		frappe.db.commit()

		res_rec = recover_with_code(
			recovery_code=test_code,
			new_owner_password="BrandNewOwnerPass999!",
			expected_environment="TEST",
		)
		self.assertTrue(res_rec.get("success"))
		self.assertEqual(res_rec.get("remaining_recovery_codes"), 9)

		# Attempting to reuse the exact same recovery code fails
		res_reuse = recover_with_code(
			recovery_code=test_code,
			new_owner_password="AnotherNewPass888!",
			expected_environment="TEST",
		)
		self.assertFalse(res_reuse.get("success"))
		self.assertIn("Invalid or already-used", res_reuse.get("error", ""))

	def test_10_session_logout(self):
		"""Verify logout_session revokes active session token."""
		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		login_res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		token = login_res.get("session_token")
		self.assertIsNotNone(get_authenticated_session(token))

		logout_res = logout_session(session_token=token)
		self.assertTrue(logout_res.get("success"))

		self.assertIsNone(get_authenticated_session(token))

	def test_11_role_separation_owner_vs_admin_vs_cashier(self):
		"""Verify server-side role separation: Owner operations, Admin limitations, Cashier restrictions."""
		# 1. Setup Admin user
		admin_email = "store_admin@tillpost.local"
		if not frappe.db.exists("User", admin_email):
			frappe.get_doc({
				"doctype": "User",
				"email": admin_email,
				"first_name": "Store Admin",
				"user_type": "System User",
				"send_welcome_email": 0,
				"new_password": "AdminStrongPassword2026!",
				"roles": [{"role": "System Manager"}],
			}).insert(ignore_permissions=True)
			frappe.db.commit()

		# Log in Owner, Admin, Cashier
		owner_login = login_owner_or_admin(
			username="farzana_owner@tillpost.local",
			password="BrandNewOwnerPass999!",
			expected_environment="TEST",
		)
		self.assertTrue(owner_login.get("authenticated"))
		owner_token = owner_login.get("session_token")

		admin_login = login_owner_or_admin(
			username=admin_email,
			password="AdminStrongPassword2026!",
			expected_environment="TEST",
		)
		self.assertTrue(admin_login.get("authenticated"))
		admin_token = admin_login.get("session_token")

		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		cashier_login = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		self.assertTrue(cashier_login.get("authenticated"))
		cashier_token = cashier_login.get("session_token")

		# Check 1: Owner can update shop info (Owner operation)
		owner_shop = update_shop_info(
			session_token=owner_token,
			phone="+8801700000000",
			return_policy="7-day easy exchange.",
		)
		self.assertTrue(owner_shop.get("success"))

		# Check 2: Admin CANNOT update shop info (Admin does not inherit Owner privileges)
		admin_shop = update_shop_info(
			session_token=admin_token,
			phone="+8801999999999",
		)
		self.assertFalse(admin_shop.get("success"))
		self.assertIn("Owner", admin_shop.get("error", ""))
		self.assertIn("Admin", admin_shop.get("error", ""))

		# Check 3: Cashier CANNOT access administrative endpoints (create_cashier)
		cashier_action = create_cashier(
			session_token=cashier_token,
			name="Unauthorized Staff By Cashier",
			pin="123456",
		)
		self.assertFalse(cashier_action.get("success"))
		self.assertIn("Access denied", cashier_action.get("error", ""))

		# Check 4: Admin CAN access authorized staff management
		admin_staff = create_cashier(
			session_token=admin_token,
			name="New Staff Added By Admin",
			pin="987654",
		)
		self.assertTrue(admin_staff.get("success"))

		# Check 5: Owner CAN access staff management
		owner_staff = create_cashier(
			session_token=owner_token,
			name="New Staff Added By Owner",
			pin="876543",
		)
		self.assertTrue(owner_staff.get("success"))

	def test_12_disabled_user_and_employee_immediate_revocation(self):
		"""Verify disabled employees/users cannot authenticate and existing sessions are immediately revoked."""
		# Create an active cashier
		c_user = frappe.get_doc({
			"doctype": "User",
			"email": "disabled_test_cashier@tillpost.local",
			"first_name": "Disabled Tester",
			"send_welcome_email": 0,
			"user_type": "System User",
			"new_password": "TempPassword123!",
			"roles": [{"role": "Sales User"}],
		}).insert(ignore_permissions=True)

		c_emp = frappe.get_doc({
			"doctype": "Employee",
			"first_name": "Disabled Tester",
			"employee_name": "Disabled Tester",
			"company": frappe.db.get_single_value("Global Defaults", "default_company") or "Tillpost",
			"gender": "Prefer not to say",
			"date_of_birth": "1995-01-01",
			"date_of_joining": frappe.utils.today(),
			"user_id": c_user.name,
			"designation": "Cashier",
			"status": "Active",
		}).insert(ignore_permissions=True)
		frappe.db.set_default(f"tillpost_pin_{c_emp.name}", _hash_credential("332211"))
		frappe.db.commit()

		# Log in while active
		res_active = login_cashier_pin(
			cashier_id=c_emp.name,
			pin="332211",
			expected_environment="TEST",
		)
		self.assertTrue(res_active.get("authenticated"))
		active_token = res_active.get("session_token")
		self.assertIsNotNone(get_authenticated_session(active_token))

		# Now disable Employee (status = "Left")
		frappe.db.set_value("Employee", c_emp.name, "status", "Left")
		frappe.db.commit()

		# Server session is immediately rejected and wiped
		self.assertIsNone(get_authenticated_session(active_token))

		# Subsequent login fails
		res_failed_emp = login_cashier_pin(
			cashier_id=c_emp.name,
			pin="332211",
			expected_environment="TEST",
		)
		self.assertFalse(res_failed_emp.get("authenticated"))
		self.assertIn("cannot log in", res_failed_emp.get("error", ""))

		# Test disabling User account (enabled = 0)
		frappe.db.set_value("Employee", c_emp.name, "status", "Active")
		frappe.db.set_value("User", c_user.name, "enabled", 0)
		frappe.db.commit()

		res_failed_user = login_cashier_pin(
			cashier_id=c_emp.name,
			pin="332211",
			expected_environment="TEST",
		)
		self.assertFalse(res_failed_user.get("authenticated"))
		self.assertIn("disabled", res_failed_user.get("error", "").lower())

	def test_13_client_spoofing_cashier_id_in_sale_submission(self):
		"""Verify client-supplied role or employee identity cannot override authenticated session identity."""
		emp_a = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		emp_b = frappe.db.get_value("Employee", {"employee_name": "Sadia Islam"}, "name")

		login_a = login_cashier_pin(
			cashier_id=emp_a,
			pin="112233",
			expected_environment="TEST",
		)
		token_a = login_a.get("session_token")

		# Submit sale pretending to be emp_b while holding emp_a's session token
		spoofed_sale = submit_sale(
			session_token=token_a,
			cashier_id=emp_b,
			items=[{"item_code": "NON-EXISTENT", "qty": 1}],
		)
		self.assertFalse(spoofed_sale.get("success"))
		self.assertIn("does not match authenticated session identity", spoofed_sale.get("error", ""))

	def test_14_session_lifecycle_idle_timeout_and_absolute_ttl(self):
		"""Verify server-side 30-minute idle timeout and 12-hour absolute TTL."""
		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		login_res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		token = login_res.get("session_token")
		raw_session = json.loads(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token))

		# 1. Simulate idle timeout (last_activity > 1800s ago)
		raw_session["last_activity"] = time.time() - 1850
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(raw_session), shared=True)
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(raw_session))

		self.assertIsNone(get_authenticated_session(token))
		self.assertIsNone(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token, shared=True))
		self.assertIsNone(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token))

		# 2. Simulate absolute TTL (created_at > 43200s ago)
		login_res2 = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		token2 = login_res2.get("session_token")
		raw_session2 = json.loads(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token2, shared=True) or frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token2))
		raw_session2["created_at"] = time.time() - 43500
		raw_session2["expires_at"] = time.time() - 100
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token2, json.dumps(raw_session2), shared=True)
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token2, json.dumps(raw_session2))

		self.assertIsNone(get_authenticated_session(token2))
		self.assertIsNone(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token2, shared=True))
		self.assertIsNone(frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, token2))

	def test_15_bootstrap_security_concurrency_lock_and_expiry(self):
		"""Verify concurrent setup rejection, expired bootstrap secret rejection, and setup lock."""
		with self._scoped_uninitialized_state():
			# 1. Concurrency lock
			frappe.cache.setnx("tillpost_setup_first_time_lock", "held_by_concurrent_worker")
			res_concurrent = setup_first_time(
				bootstrap_secret="FERI-BOOT-ANY",
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidOwner123!",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier", "pin": "123456"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_concurrent.get("success"))
			self.assertIn("in progress", res_concurrent.get("error", ""))
			frappe.cache.delete("tillpost_setup_first_time_lock")

			# 2. Expired bootstrap secret (> 24 hours old)
			valid_secret = get_or_create_bootstrap_secret()
			secret_path = get_bootstrap_secret_path()
			if os.path.exists(secret_path):
				with open(secret_path, "r", encoding="utf-8") as f:
					sdata = json.load(f)
				sdata["created_at"] = time.time() - 90000
				with open(secret_path, "w", encoding="utf-8") as f:
					json.dump(sdata, f)
				past_time = time.time() - 90000
				os.utime(secret_path, (past_time, past_time))

			res_expired = setup_first_time(
				bootstrap_secret=valid_secret,
				owner_name="Test Owner",
				owner_username="test_owner",
				owner_password="ValidOwner123!",
				master_password="ValidMaster123!",
				cashiers=[{"name": "Cashier", "pin": "123456"}],
				expected_environment="TEST",
			)
			self.assertFalse(res_expired.get("success"))
			self.assertIn("has expired", res_expired.get("error", ""))

	def test_16_recovery_code_security_audit_log_and_no_auto_owner_session(self):
		"""Verify recovery codes are stored as hashes only, log immutable audit events, and never auto-issue sessions."""
		# Verify stored recovery records are secure salted PBKDF2/SHA-256 hashes, not plaintext
		raw_codes = frappe.db.get_default(_RECOVERY_CODES_KEY)
		codes_data = json.loads(raw_codes)
		for rec in codes_data:
			self.assertNotIn("code", rec)
			self.assertIn("hash", rec)
			self.assertIn("$", rec["hash"])
			self.assertEqual(len(rec["hash"]), 97)

		# Redeem code and verify audit log
		test_code = "REC-AUDIT-TEST"
		codes_data[0]["hash"] = _hash_credential(test_code)
		codes_data[0]["used"] = False
		frappe.db.set_default(_RECOVERY_CODES_KEY, json.dumps(codes_data))
		frappe.db.commit()

		frappe.cache.delete_key(_RECOVERY_AUDIT_LOG_KEY)

		res = recover_with_code(
			recovery_code=test_code,
			new_owner_password="AuditedOwnerPass123!",
			expected_environment="TEST",
		)
		self.assertTrue(res.get("success"))
		# Crucial: recovery must NOT return a session token or log user in
		self.assertNotIn("session_token", res)

		# Verify immutable audit log in database
		audit_raw = frappe.db.get_default(_RECOVERY_AUDIT_LOG_KEY)
		self.assertIsNotNone(audit_raw)
		audit_entries = json.loads(audit_raw)
		self.assertGreater(len(audit_entries), 0)
		latest = audit_entries[-1]
		self.assertEqual(latest.get("code_index"), codes_data[0]["index"])
		self.assertEqual(latest.get("reset_target"), "Shop Owner")
		self.assertIn("tillpost", latest.get("site", ""))

	def test_17_recovery_rate_limiting_and_brute_force_lockout(self):
		"""Verify repeated invalid recovery code attempts trigger rate limiting lockout and audit log."""
		frappe.cache.delete_key(_RECOVERY_FAILURES_KEY)

		# 1st attempt: fail
		res1 = recover_with_code(
			recovery_code="REC-WRONG-ONE",
			new_owner_password="ValidPass123!",
			expected_environment="TEST",
		)
		self.assertFalse(res1.get("success"))
		self.assertFalse(res1.get("locked", False))

		# 2nd attempt: fail
		res2 = recover_with_code(
			recovery_code="REC-WRONG-TWO",
			new_owner_password="ValidPass123!",
			expected_environment="TEST",
		)
		self.assertFalse(res2.get("success"))
		self.assertFalse(res2.get("locked", False))

		# 3rd attempt: triggers lockout
		res3 = recover_with_code(
			recovery_code="REC-WRONG-THREE",
			new_owner_password="ValidPass123!",
			expected_environment="TEST",
		)
		self.assertFalse(res3.get("success"))
		self.assertTrue(res3.get("locked"))
		self.assertGreater(res3.get("lockout_seconds", 0), 0)

		# 4th attempt: immediately rejected while locked
		res4 = recover_with_code(
			recovery_code="REC-WRONG-FOUR",
			new_owner_password="ValidPass123!",
			expected_environment="TEST",
		)
		self.assertFalse(res4.get("success"))
		self.assertTrue(res4.get("locked"))

		# Verify audit log contains failed attempt events
		audit_raw = frappe.db.get_default(_RECOVERY_AUDIT_LOG_KEY)
		self.assertIsNotNone(audit_raw)
		self.assertIn("EMERGENCY_RECOVERY_FAILED_ATTEMPT", audit_raw)

		# Cleanup lockout
		frappe.cache.delete_key(_RECOVERY_FAILURES_KEY)

	def test_18_pin_change_revokes_affected_cashier_sessions(self):
		"""Verify changing a cashier PIN immediately revokes all active sessions for that cashier."""
		cashier_emp = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")

		# Log in cashier
		login_res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		token = login_res.get("session_token")
		self.assertIsNotNone(get_authenticated_session(token))

		# Owner updates Arif's PIN
		owner_login = login_owner_or_admin(
			username="farzana_owner@tillpost.local",
			password="AuditedOwnerPass123!",
			expected_environment="TEST",
		)
		if not owner_login.get("authenticated"):
			owner_login = login_owner_or_admin(
				username="farzana_owner",
				password="AuditedOwnerPass123!",
				expected_environment="TEST",
			)
		owner_token = owner_login.get("session_token")

		pin_update_res = set_cashier_pin(
			session_token=owner_token,
			cashier_id=cashier_emp,
			new_pin="998877",
		)
		self.assertTrue(pin_update_res.get("success"))

		# Arif's existing session token MUST now be revoked
		self.assertIsNone(get_authenticated_session(token))

		# Arif logging in with old PIN fails
		old_res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="112233",
			expected_environment="TEST",
		)
		self.assertFalse(old_res.get("authenticated"))

		# Arif logging in with new PIN succeeds
		new_res = login_cashier_pin(
			cashier_id=cashier_emp,
			pin="998877",
			expected_environment="TEST",
		)
		self.assertTrue(new_res.get("authenticated"))

		# Restore PIN back to 112233
		set_cashier_pin(
			session_token=owner_token,
			cashier_id=cashier_emp,
			new_pin="112233",
		)

	def test_19_cashier_switching_and_cross_token_reuse_prevention(self):
		"""Verify switching cashiers issues distinct tokens, and logging out one cashier does not affect others."""
		emp_a = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		emp_b = frappe.db.get_value("Employee", {"employee_name": "Sadia Islam"}, "name")

		login_a = login_cashier_pin(cashier_id=emp_a, pin="112233", expected_environment="TEST")
		login_b = login_cashier_pin(cashier_id=emp_b, pin="445566", expected_environment="TEST")

		token_a = login_a.get("session_token")
		token_b = login_b.get("session_token")

		self.assertNotEqual(token_a, token_b)
		self.assertIsNotNone(get_authenticated_session(token_a))
		self.assertIsNotNone(get_authenticated_session(token_b))

		# Cashier A logs out
		logout_session(session_token=token_a)

		# Token A is revoked, but Token B remains valid
		self.assertIsNone(get_authenticated_session(token_a))
		self.assertIsNotNone(get_authenticated_session(token_b))

		# Using revoked Token A to submit a sale is blocked
		sale_res = submit_sale(
			session_token=token_a,
			items=[{"item_code": "NON-EXISTENT", "qty": 1}],
		)
		# submit_sale requires active session or rejects unknown cashier
		self.assertFalse(sale_res.get("success"))

	def test_20_sales_invoice_attribution_uses_authenticated_identity(self):
		"""Verify sales invoice doc.owner and doc.remarks strictly record authenticated cashier identity."""
		emp_a = frappe.db.get_value("Employee", {"employee_name": "Arif Hasan"}, "name")
		login_a = login_cashier_pin(cashier_id=emp_a, pin="112233", expected_environment="TEST")
		token_a = login_a.get("session_token")
		session_data = get_authenticated_session(token_a)

		# Create a minimal item and stock in disposable database
		company = frappe.db.get_single_value("Global Defaults", "default_company") or "Tillpost"
		from tillpost.api.pos import discover_warehouse
		wh = discover_warehouse(company=company)

		item_code = "ITEM-AUDIT-TEST"
		item_group = frappe.db.get_value("Item Group", {"is_group": 0}, "name") or "All Item Groups"
		if not frappe.db.exists("Item", item_code):
			frappe.get_doc({
				"doctype": "Item",
				"item_code": item_code,
				"item_name": "Audit Test Item",
				"item_group": item_group,
				"stock_uom": "Nos",
				"is_stock_item": 1,
				"standard_rate": 100.0,
			}).insert(ignore_permissions=True)

		# Create Stock Entry so bin has actual_qty
		if not frappe.db.get_value("Bin", {"item_code": item_code, "warehouse": wh}, "actual_qty"):
			se = frappe.get_doc({
				"doctype": "Stock Entry",
				"stock_entry_type": "Material Receipt",
				"company": company,
				"items": [{
					"item_code": item_code,
					"qty": 10,
					"t_warehouse": wh,
					"basic_rate": 50.0,
				}],
			}).insert(ignore_permissions=True)
			se.submit()

		sale_res = submit_sale(
			session_token=token_a,
			items=[{"item_code": item_code, "qty": 1, "rate": 100.0}],
			payments=[{"mode_of_payment": "Cash", "amount": 100.0}],
		)
		self.assertTrue(sale_res.get("success"))
		inv_id = sale_res.get("invoice_id")
		inv_doc = frappe.get_doc("Sales Invoice", inv_id)

		# Attribution assertions:
		self.assertEqual(inv_doc.owner, session_data.get("user_id"))
		self.assertIn("Arif Hasan", inv_doc.remarks)

	def test_21_master_control_elevation_independent_expiry(self):
		"""Verify Master Control elevation expires independently from user session."""
		res_elevate = verify_master_control(
			master_password="MasterSupervisorPass2026!",
			expected_environment="TEST",
		)
		self.assertTrue(res_elevate.get("success"))
		self.assertTrue(res_elevate.get("master_unlocked"))
		m_token = res_elevate.get("master_token")
		self.assertTrue(bool(m_token))

		# Authorized while token is fresh
		self.assertTrue(is_master_authorized(master_token=m_token))

		# Simulate independent expiry: set expires_at in past
		token_raw = frappe.cache.hget(_MASTER_TOKENS_CACHE_KEY, m_token)
		token_dict = json.loads(token_raw)
		token_dict["expires_at"] = time.time() - 100
		frappe.cache.hset(_MASTER_TOKENS_CACHE_KEY, m_token, json.dumps(token_dict))

		# Master authorization is now revoked
		self.assertFalse(is_master_authorized(master_token=m_token))

	def test_22_bootstrap_secret_not_exposed_in_guest_apis(self):
		"""Verify bootstrap secret and password hashes are never exposed in guest or public API responses."""
		sec_status = get_security_status()
		self.assertNotIn("bootstrap_secret", sec_status)
		self.assertNotIn("master_hash", sec_status)
		self.assertNotIn("normal_hash", sec_status)

		env_info = get_environment_info()
		self.assertNotIn("bootstrap_secret", env_info)
		self.assertNotIn("master_hash", env_info)
		self.assertNotIn("normal_hash", env_info)

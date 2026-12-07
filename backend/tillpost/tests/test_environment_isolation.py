# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Integration Tests for Environment Separation, Fail-Closed Handshake, and Cross-Environment Isolation.

Verifies:
1. get_environment_info returns valid server identity, site name, instance id, and TEST marker.
2. Missing expected_environment is strictly rejected on normal access and Master Control.
3. verify_normal_access rejects requests with mismatched expected_environment.
4. verify_normal_access proceeds with authentication when expected_environment matches.
5. verify_master_control rejects elevation when expected_environment is mismatched.
6. Unknown environment configuration is classified as UNKNOWN and blocks authentication.
7. Contradictory environment markers are classified as CONFLICT and block authentication.
8. allow_tests=True alone cannot establish TEST identity without explicit tillpost_environment.
9. Cross-environment elevated tokens are rejected.
10. Cross-instance elevated tokens are rejected.
11. Explicit production configuration is accepted in an isolated mock fixture without contacting production.
"""

from contextlib import contextmanager
import json
import frappe
from frappe.tests import IntegrationTestCase

from tillpost.api.auth import (
	get_environment_info,
	get_server_environment,
	is_master_authorized,
	verify_normal_access,
	verify_master_control,
	_MASTER_TOKENS_CACHE_KEY,
)


class TestEnvironmentIsolation(IntegrationTestCase):
	"""Test suite for server-side environment identity handshake, fail-closed guards, and isolation."""

	@contextmanager
	def _scoped_conf(self, **overrides):
		saved = {}
		for k, v in overrides.items():
			saved[k] = frappe.conf.get(k)
			if v is None:
				frappe.conf.pop(k, None)
			else:
				frappe.conf[k] = v
		try:
			yield
		finally:
			for k, v in saved.items():
				if v is None:
					frappe.conf.pop(k, None)
				else:
					frappe.conf[k] = v

	def test_01_get_environment_info_sandbox_markers(self):
		"""Verify environment handshake returns valid server markers and TEST status."""
		res = get_environment_info()
		self.assertTrue(res.get("success"))
		self.assertEqual(res.get("environment"), "TEST")
		self.assertTrue(res.get("is_valid_environment"))
		self.assertTrue(res.get("is_test"))
		self.assertTrue(bool(res.get("server_instance_id")))
		self.assertEqual(res.get("site_name"), "tillpost.localhost")
		self.assertEqual(res.get("database_name"), str(frappe.conf.get("db_name") or ""))

	def test_02_missing_expected_environment_rejected(self):
		"""Verify that omitting mandatory expected_environment parameter is rejected."""
		res_norm = verify_normal_access(password="wrongpassword123")
		self.assertFalse(res_norm.get("success"))
		self.assertFalse(res_norm.get("authenticated"))
		self.assertIn("Mandatory security parameter 'expected_environment' is missing", res_norm.get("error", ""))

		res_mast = verify_master_control(master_password="wrongpassword123")
		self.assertFalse(res_mast.get("success"))
		self.assertFalse(res_mast.get("master_unlocked"))
		self.assertIn("Mandatory security parameter 'expected_environment' is missing", res_mast.get("error", ""))

	def test_03_verify_normal_access_cross_environment_rejection(self):
		"""Verify that a client declaring PRODUCTION against the TEST backend is strictly rejected."""
		res = verify_normal_access(password="wrong_or_right", expected_environment="PRODUCTION")
		self.assertFalse(res.get("success"))
		self.assertFalse(res.get("authenticated"))
		self.assertTrue(res.get("environment_mismatch"))
		self.assertIn("Environment mismatch", res.get("error", ""))
		self.assertIn("PRODUCTION", res.get("error", ""))
		self.assertIn("TEST", res.get("error", ""))

	def test_04_verify_normal_access_accepts_matching_environment(self):
		"""Verify that passing the matching expected_environment (TEST) proceeds past environment guard."""
		res = verify_normal_access(password="wrongpassword123", expected_environment="TEST")
		self.assertFalse(res.get("environment_mismatch", False))
		self.assertFalse(res.get("authenticated"))
		self.assertIn("Invalid", res.get("error", ""))

	def test_05_verify_master_control_cross_environment_rejection(self):
		"""Verify that Master Control elevation declaring PRODUCTION is blocked on TEST backend."""
		res = verify_master_control(master_password="anypassword", expected_environment="PRODUCTION")
		self.assertFalse(res.get("success"))
		self.assertFalse(res.get("master_unlocked"))
		self.assertTrue(res.get("environment_mismatch"))
		self.assertIn("Environment mismatch", res.get("error", ""))

	def test_06_unknown_configuration_rejected(self):
		"""Verify that missing tillpost_environment yields UNKNOWN and blocks authentication."""
		with self._scoped_conf(tillpost_environment=None):
			env_info = get_server_environment()
			self.assertEqual(env_info["environment"], "UNKNOWN")
			self.assertFalse(env_info["is_valid_environment"])

			res = verify_normal_access(password="test", expected_environment="TEST")
			self.assertFalse(res.get("success"))
			self.assertTrue(res.get("environment_invalid"))
			self.assertIn("UNKNOWN", res.get("error", ""))

	def test_07_contradictory_environment_markers_rejected(self):
		"""Verify contradictory configuration (sandbox with allow_tests=False) yields CONFLICT."""
		with self._scoped_conf(tillpost_environment="sandbox", allow_tests=False):
			env_info = get_server_environment()
			self.assertEqual(env_info["environment"], "CONFLICT")
			self.assertFalse(env_info["is_valid_environment"])

			res = verify_master_control(master_password="test", expected_environment="TEST")
			self.assertFalse(res.get("success"))
			self.assertTrue(res.get("environment_invalid"))
			self.assertIn("CONFLICT", res.get("error", ""))

	def test_08_allow_tests_alone_cannot_establish_test_identity(self):
		"""Verify that allow_tests=True alone without tillpost_environment='sandbox' does NOT produce TEST."""
		with self._scoped_conf(tillpost_environment=None, allow_tests=True):
			env_info = get_server_environment()
			self.assertNotEqual(env_info["environment"], "TEST")
			self.assertEqual(env_info["environment"], "UNKNOWN")
			self.assertFalse(env_info["is_valid_environment"])

	def test_09_cross_environment_elevated_token_rejected(self):
		"""Verify tokens issued in TEST environment are rejected when authorizing PRODUCTION."""
		server_info = get_server_environment()
		token = "test_tok_cross_env_check_1"
		token_payload = json.dumps({
			"expires_at": frappe.utils.now_datetime().timestamp() + 300,
			"approver": "Test Approver",
			"environment": "TEST",
			"server_instance_id": server_info["server_instance_id"],
		})
		frappe.cache.hset(_MASTER_TOKENS_CACHE_KEY, token, token_payload)

		try:
			self.assertTrue(is_master_authorized(master_token=token, expected_environment="TEST"))
			self.assertFalse(is_master_authorized(master_token=token, expected_environment="PRODUCTION"))
		finally:
			frappe.cache.hdel(_MASTER_TOKENS_CACHE_KEY, token)

	def test_10_cross_instance_elevated_token_rejected(self):
		"""Verify tokens issued with a mismatched server_instance_id are rejected."""
		token = "test_tok_cross_instance_check_2"
		token_payload = json.dumps({
			"expires_at": frappe.utils.now_datetime().timestamp() + 300,
			"approver": "Test Approver",
			"environment": "TEST",
			"server_instance_id": "different_instance_hash_999",
		})
		frappe.cache.hset(_MASTER_TOKENS_CACHE_KEY, token, token_payload)

		try:
			self.assertFalse(is_master_authorized(master_token=token, expected_environment="TEST"))
		finally:
			frappe.cache.hdel(_MASTER_TOKENS_CACHE_KEY, token)

	def test_11_explicit_production_configuration_accepted_in_isolated_fixture(self):
		"""Verify explicit production configuration is classified as PRODUCTION in isolated mock fixture."""
		# Test DB is _c37ff5dc... which has test markers. To test production classification in an isolated fixture
		# without touching production, we mock db_name to a production-format name and tillpost_environment='production'.
		with self._scoped_conf(tillpost_environment="production", allow_tests=False, db_name="tillpost_prod_db"):
			env_info = get_server_environment()
			self.assertEqual(env_info["environment"], "PRODUCTION")
			self.assertTrue(env_info["is_valid_environment"])
			self.assertFalse(env_info["is_test"])
			self.assertIsNone(env_info["error_reason"])

	def test_12_server_instance_uuid_persistence(self):
		"""Verify persistent installation UUID is stored in tabDefaultValue and preserved."""
		from tillpost.api.auth import get_server_instance_id, _SERVER_INSTANCE_UUID_KEY
		uuid1 = get_server_instance_id()
		self.assertTrue(bool(uuid1))
		self.assertGreater(len(uuid1), 10)

		# Second call should return the exact same UUID
		uuid2 = get_server_instance_id()
		self.assertEqual(uuid1, uuid2)

		# Stored in Frappe DefaultValue
		stored = frappe.db.get_default(_SERVER_INSTANCE_UUID_KEY)
		self.assertEqual(uuid1, stored)

	def test_13_server_instance_uuid_override(self):
		"""Verify explicit site_config override for server instance UUID is honored."""
		from tillpost.api.auth import get_server_instance_id
		custom_uuid = "custom-test-uuid-0000-1111"
		with self._scoped_conf(tillpost_server_instance_uuid=custom_uuid):
			self.assertEqual(get_server_instance_id(), custom_uuid)
			env_info = get_server_environment()
			self.assertEqual(env_info["server_instance_id"], custom_uuid)

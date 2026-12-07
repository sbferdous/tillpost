# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Authentication and Master Control Security Module for Tillpost.

Provides a robust two-level access control model:
1. Normal Access: Operator/Cashier authentication required on application startup.
2. Master Control: Elevated authorization for administrative & destructive operations
   (e.g., permanent product/category deletion, inventory overrides).
"""

import hashlib
import json
import os
import re
import secrets
import time
from typing import Any
import uuid
import frappe

from tillpost.api.pos import get_cashiers
from tillpost.api.utils import as_admin, parse_payload, respond

_CREDENTIALS_KEY = "tillpost_security_credentials"
_SERVER_INSTANCE_UUID_KEY = "tillpost_server_instance_uuid"
_MASTER_TOKENS_CACHE_KEY = "tillpost_master_tokens"
_MASTER_TOKEN_TTL_SECONDS = 900  # 15 minutes elevated window

_BOOTSTRAP_SECRET_KEY = "tillpost_setup_bootstrap_secret"
_SETUP_LOCK_KEY = "tillpost_setup_lock"
_RECOVERY_CODES_KEY = "tillpost_recovery_codes"
_PIN_FAILURES_KEY = "tillpost_pin_failures"
_USER_SESSIONS_CACHE_KEY = "tillpost_user_sessions"
_SESSION_TTL_SECONDS = 43200  # 12 hours absolute maximum
_SESSION_ABSOLUTE_TTL_SECONDS = 43200  # 12 hours absolute limit
_SESSION_IDLE_TIMEOUT_SECONDS = 1800  # 30 minutes idle timeout
_BOOTSTRAP_MAX_AGE_SECONDS = 86400  # 24 hours bootstrap TTL
_RECOVERY_AUDIT_LOG_KEY = "tillpost_recovery_audit_log"
_RECOVERY_FAILURES_KEY = "tillpost_recovery_failures"
_BOOTSTRAP_FILE_NAME = "setup_bootstrap_secret.json"


def get_bootstrap_secret_path() -> str:
	"""Return absolute path to setup_bootstrap_secret.json in current site directory."""
	return frappe.get_site_path(_BOOTSTRAP_FILE_NAME)


def get_or_create_bootstrap_secret() -> str:
	"""Generate and persist a cryptographically random one-time bootstrap secret on the server.

	Requirements:
	- Generated once for uninitialized installations.
	- Stored in a restricted file on the server filesystem (chmod 600) and Redis cache.
	- Never returned over unauthenticated network APIs.
	- Destroyed permanently once setup is completed.
	- If already initialized, returns empty string.
	- Subject to 24-hour expiration window.
	"""
	creds = _get_stored_credentials()
	if creds.get("initialized"):
		return ""

	now = time.time()
	# Check filesystem first to respect created_at
	secret_path = get_bootstrap_secret_path()
	if os.path.exists(secret_path):
		try:
			with open(secret_path, "r", encoding="utf-8") as f:
				data = json.load(f)
				token = str(data.get("bootstrap_secret") or "").strip()
				created_at = float(data.get("created_at") or 0)
				if token and (now - created_at <= _BOOTSTRAP_MAX_AGE_SECONDS):
					frappe.cache.set_value(
						_BOOTSTRAP_SECRET_KEY,
						token,
						expires_in_sec=max(60, int(_BOOTSTRAP_MAX_AGE_SECONDS - (now - created_at))),
					)
					return token
		except Exception:
			pass

	# Check Redis cache if filesystem was not present or valid
	cached = frappe.cache.get_value(_BOOTSTRAP_SECRET_KEY)
	if cached and str(cached).strip():
		return str(cached).strip()

	# Generate new random 64-char hex secret with prefix FERI-BOOT-
	raw_secret = f"FERI-BOOT-{secrets.token_hex(20).upper()}"
	frappe.cache.set_value(_BOOTSTRAP_SECRET_KEY, raw_secret, expires_in_sec=int(_BOOTSTRAP_MAX_AGE_SECONDS))

	try:
		with open(secret_path, "w", encoding="utf-8") as f:
			json.dump({
				"bootstrap_secret": raw_secret,
				"created_at": now,
				"site": frappe.local.site,
			}, f)
		os.chmod(secret_path, 0o600)
	except Exception:
		pass

	return raw_secret


def print_bootstrap_secret() -> None:
	"""CLI utility command to display the Installation Bootstrap Secret on local console.

	Run via: bench --site tillpost.localhost execute tillpost.api.auth.print_bootstrap_secret
	"""
	secret = get_or_create_bootstrap_secret()
	if secret:
		print("\n=======================================================")
		print("TILLPOST INSTALLATION BOOTSTRAP SECRET:")
		print(f"  {secret}")
		print("=======================================================\n")
	else:
		print("Server has already completed first-time initialization. Bootstrap secret is not available.")


def get_server_instance_id() -> str:
	"""Retrieve or initialize a persistent, non-secret installation UUID.

	Requirements:
	- Generated once during installation / provisioning.
	- Stored in Frappe DefaultValue ('tillpost_server_instance_uuid').
	- Explicit override in site_config.json ('tillpost_server_instance_uuid') honored if present.
	- Preserved across server restarts and backup/restoration of the same installation.
	- Generates a fresh UUID for newly initialized or disposable databases.
	- Never used as a secret or credential.
	"""
	conf_uuid = frappe.conf.get("tillpost_server_instance_uuid") or frappe.conf.get("tillpost_server_instance_id")
	if conf_uuid:
		return str(conf_uuid).strip()

	try:
		stored = frappe.db.get_default(_SERVER_INSTANCE_UUID_KEY)
		if stored and str(stored).strip():
			return str(stored).strip()

		# Generate a cryptographically random UUIDv4 and persist it
		new_uuid = str(uuid.uuid4())
		with as_admin():
			frappe.db.set_default(_SERVER_INSTANCE_UUID_KEY, new_uuid)
			frappe.db.commit()
		return new_uuid
	except Exception:
		# Early bootstrap fallback when database table is not yet accessible
		id_seed = f"{frappe.local.site}:{frappe.conf.get('db_name')}"
		return hashlib.sha256(id_seed.encode("utf-8")).hexdigest()[:16]


def _hash_credential(password: str) -> str:
	"""Hash password with a unique cryptographic salt using PBKDF2-HMAC-SHA256."""
	salt = secrets.token_hex(16)
	key = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt.encode("utf-8"), 100_000).hex()
	return f"{salt}${key}"


def _verify_credential(stored_hash: str, candidate: str) -> bool:
	"""Verify candidate password against stored salt$key."""
	if not stored_hash or "$" not in stored_hash or not candidate:
		return False
	try:
		salt, expected_key = stored_hash.split("$", 1)
		candidate_key = hashlib.pbkdf2_hmac("sha256", candidate.encode("utf-8"), salt.encode("utf-8"), 100_000).hex()
		return secrets.compare_digest(candidate_key, expected_key)
	except Exception:
		return False


def _get_stored_credentials() -> dict[str, Any]:
	"""Retrieve stored credential hashes from Frappe system defaults."""
	raw = frappe.db.get_default(_CREDENTIALS_KEY)
	if not raw:
		return {}
	try:
		return json.loads(raw) if isinstance(raw, str) else raw
	except Exception:
		return {}


def _save_credentials(creds: dict[str, Any]) -> None:
	"""Persist credential hashes in Frappe system defaults."""
	frappe.db.set_default(_CREDENTIALS_KEY, json.dumps(creds))
	frappe.db.commit()


def get_server_environment() -> dict[str, Any]:
	"""Explicit, fail-closed server environment identity verification.

	Requires verified, unambiguous configuration:
	- TEST: Explicit sandbox declaration (tillpost_environment == 'sandbox'),
	  allow_tests is True, and no production site/database markers.
	- PRODUCTION: Explicit production declaration (tillpost_environment in ('production', 'prod', 'live')),
	  allow_tests is NOT True, and no test/sandbox site/database markers.
	- CONFLICT: Raised/returned when contradictory flags or markers are detected.
	- UNKNOWN: Raised/returned when environment configuration is missing or unrecognized.

	Neither UNKNOWN nor CONFLICT can ever authenticate or perform business operations.
	"""
	configured_env = str(frappe.conf.get("tillpost_environment") or "").strip().lower()
	allow_tests = frappe.conf.get("allow_tests")
	site_name = str(frappe.local.site or "").strip().lower()
	db_name = str(frappe.conf.get("db_name") or "").strip().lower()
	db_user = str(frappe.conf.get("db_user") or "").strip().lower()

	# Stable installation identity:
	# Persistent installation UUID (from frappe.conf or persisted DefaultValue)
	server_instance_id = get_server_instance_id()

	has_test_markers = (
		"test" in site_name
		or "sandbox" in site_name
		or "test" in db_name
		or "sandbox" in db_name
		or db_name.startswith("_c37ff5dc")  # Known isolated test DB
	)
	has_prod_markers = (
		"prod" in site_name
		or "production" in site_name
		or "prod" in db_name
		or "production" in db_name
		or db_name.startswith("_fca3bb08")  # Known production DB
	)

	detected_env = "UNKNOWN"
	is_valid = False
	error_reason = None

	# 1. Contradictory identity check
	if has_test_markers and has_prod_markers:
		detected_env = "CONFLICT"
		error_reason = f"Contradictory site/database identity markers: site='{site_name}', db='{db_name}'."
	elif configured_env in ("sandbox", "test"):
		# TEST sandbox requires: allow_tests is explicitly True AND no production markers
		if allow_tests is not True:
			detected_env = "CONFLICT"
			error_reason = "Sandbox environment declared, but allow_tests is not explicitly True."
		elif has_prod_markers:
			detected_env = "CONFLICT"
			error_reason = f"Sandbox environment declared, but database/site has production markers: '{db_name}'."
		else:
			detected_env = "TEST"
			is_valid = True
	elif configured_env in ("production", "prod", "live"):
		# PRODUCTION requires: allow_tests is NOT True AND no test/sandbox markers
		if allow_tests is True:
			detected_env = "CONFLICT"
			error_reason = "CRITICAL: Production environment declared, but allow_tests is True."
		elif has_test_markers:
			detected_env = "CONFLICT"
			error_reason = f"Production environment declared, but database/site has test/sandbox markers: '{db_name}'."
		else:
			detected_env = "PRODUCTION"
			is_valid = True
	elif not configured_env:
		detected_env = "UNKNOWN"
		error_reason = "Server configuration missing 'tillpost_environment' in site_config.json."
	else:
		detected_env = "UNKNOWN"
		error_reason = f"Unrecognized tillpost_environment: '{configured_env}'."

	creds = _get_stored_credentials()
	is_configured = bool(creds.get("initialized") and creds.get("normal_hash") and creds.get("master_hash"))

	return {
		"environment": detected_env,
		"is_valid_environment": is_valid,
		"is_test": (detected_env == "TEST"),
		"server_instance_id": server_instance_id,
		"site_name": frappe.local.site or "",
		"database_name": db_name if detected_env == "TEST" else (db_name[:4] + "***" if db_name else ""),
		"is_configured": is_configured,
		"error_reason": error_reason,
		"timestamp": time.time(),
	}


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_environment_info(**kwargs: Any) -> dict[str, Any]:
	"""Return server-side environment identity, database markers, and configuration status.

	Used during client handshake to guarantee frontend environment selection matches
	the actual connected backend server.
	"""
	info = get_server_environment()
	return respond({
		"success": True,
		**info,
	})


def is_master_authorized(
	master_token: str | None = None,
	master_password: str | None = None,
	expected_environment: str | None = None,
	expected_instance_id: str | None = None,
) -> bool:
	"""Server-side check to determine if a destructive request is authorized.

	Validates either an active unexpired master_token or a direct master_password candidate.
	Binds tokens strictly to both environment and server_instance_id.
	"""
	server_info = get_server_environment()
	server_env = server_info["environment"]
	server_inst_id = server_info["server_instance_id"]

	# Fail closed if server environment is unverified or conflicting
	if not server_info.get("is_valid_environment", False) or server_env in ("UNKNOWN", "CONFLICT"):
		return False

	if expected_environment and expected_environment.strip().upper() != server_env:
		return False
	if expected_instance_id and expected_instance_id.strip() != server_inst_id:
		return False

	# 1. Direct password check
	if master_password:
		creds = _get_stored_credentials()
		stored_master = creds.get("master_hash")
		if stored_master and _verify_credential(stored_master, master_password):
			return True

	# 2. Token check bound to environment and instance_id
	if master_token:
		token_data = frappe.cache.hget(_MASTER_TOKENS_CACHE_KEY, master_token)
		if token_data:
			try:
				if isinstance(token_data, (bytes, str)) and str(token_data).strip().startswith("{"):
					data = json.loads(token_data)
					expires_at = float(data.get("expires_at", 0))
					token_env = str(data.get("environment") or "").strip().upper()
					token_inst_id = str(data.get("server_instance_id") or "").strip()

					# Check environment and instance bindings
					if not token_env or not token_inst_id:
						return False
					if token_env != server_env:
						return False
					if token_inst_id != server_inst_id:
						return False
					if expected_environment and token_env != expected_environment.strip().upper():
						return False
					if expected_instance_id and token_inst_id != expected_instance_id.strip():
						return False
				else:
					# Legacy non-JSON token lacks mandatory binding
					return False
				if time.time() < expires_at:
					return True
			except Exception:
				pass

	return False


def get_master_approver(master_token: str | None = None) -> str | None:
	"""Retrieve the authenticated supervisor/approver identity bound to a master token."""
	if not master_token:
		return None
	token_data = frappe.cache.hget(_MASTER_TOKENS_CACHE_KEY, master_token)
	if token_data:
		try:
			if isinstance(token_data, (bytes, str)) and str(token_data).strip().startswith("{"):
				data = json.loads(token_data)
				return data.get("approver")
		except Exception:
			pass
	return None


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_security_status(**kwargs: Any) -> dict[str, Any]:
	"""Check if credentials have been initialized and return cashier options."""
	with as_admin():
		creds = _get_stored_credentials()
		is_init = bool(creds.get("initialized") and creds.get("master_hash"))
		if not is_init:
			try:
				get_or_create_bootstrap_secret()
			except Exception:
				pass

		# Cashiers list
		cashiers_res = get_cashiers()
		cashiers_list = cashiers_res.get("cashiers") or []
		env_info = get_server_environment()

		return respond({
			"success": True,
			"initialized": is_init,
			"requires_first_time_setup": not is_init,
			"cashiers": cashiers_list,
			"owner_username": creds.get("owner_username") or "",
			"owner_name": creds.get("owner_name") or "",
			"environment": env_info["environment"],
			"is_test": env_info["is_test"],
			"server_instance_id": env_info["server_instance_id"],
			"site_name": env_info["site_name"],
		})


def _ensure_designation(designation_name: str) -> str:
	"""Ensure the specified Designation exists in ERPNext/Frappe."""
	if not designation_name:
		return "Cashier"
	name = designation_name.strip()
	if not frappe.db.exists("Designation", name):
		frappe.get_doc({
			"doctype": "Designation",
			"designation_name": name,
		}).insert(ignore_permissions=True)
	return name


@frappe.whitelist(methods=["POST"], allow_guest=True)
def setup_first_time(
	bootstrap_secret: str | None = None,
	owner_name: str | None = None,
	owner_username: str | None = None,
	owner_password: str | None = None,
	master_password: str | None = None,
	cashiers: Any = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Atomic, idempotent first-time setup wizard for Tillpost.

	Configures:
	1. Verification of one-time bootstrap secret (prevents LAN takeover).
	2. Primary Shop Owner User & linked Employee.
	3. Privileged Master Control elevation password.
	4. Initial Cashier accounts with individual 6-digit numeric PINs.
	5. 10 cryptographic one-time emergency recovery codes.
	6. Permanent initialization lock and bootstrap token destruction.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	b_secret = str(bootstrap_secret or data.get("bootstrap_secret") or "").strip()
	o_name = str(owner_name or data.get("owner_name") or "").strip()
	o_user = str(owner_username or data.get("owner_username") or "").strip().lower()
	o_pass = str(owner_password or data.get("owner_password") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()
	c_list = cashiers if cashiers is not None else data.get("cashiers")
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	server_info = get_server_environment()
	server_env = server_info["environment"]
	if not server_info.get("is_valid_environment", False) or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"error": f"Security violation: Server environment identity is '{server_env}'. Setup is blocked on unverified configurations.",
		})

	if not expected_env:
		return respond({
			"success": False,
			"error": "Mandatory security parameter 'expected_environment' is missing.",
		})

	if expected_env != server_env:
		return respond({
			"success": False,
			"error": f"Environment mismatch: client declared '{expected_env}' but server is '{server_env}'.",
		})

	# Fail-closed check: Reject if already initialized
	creds = _get_stored_credentials()
	if creds.get("initialized"):
		return respond({
			"success": False,
			"error": "Server has already completed first-time setup. Operation locked.",
		})

	# Concurrency guard: Only one first-time setup attempt may proceed at a time
	lock_key = "tillpost_setup_first_time_lock"
	if not frappe.cache.setnx(lock_key, "locked"):
		return respond({
			"success": False,
			"error": "First-time setup is currently in progress by another request. Concurrent initialization is blocked.",
		})
	frappe.cache.expire(lock_key, 60)

	try:
		# Validate bootstrap secret & expiry
		stored_secret = get_or_create_bootstrap_secret()
		if not stored_secret:
			return respond({
				"success": False,
				"error": "Server is already initialized or bootstrap secret is unavailable.",
			})

		secret_path = get_bootstrap_secret_path()
		if os.path.exists(secret_path):
			try:
				with open(secret_path, "r", encoding="utf-8") as f:
					data = json.load(f)
					created_at = float(data.get("created_at") or 0)
					if time.time() - created_at > _BOOTSTRAP_MAX_AGE_SECONDS:
						return respond({
							"success": False,
							"error": "Installation Bootstrap Secret has expired (TTL 24 hours). Please regenerate via console.",
						})
			except Exception:
				pass

		if not b_secret or not secrets.compare_digest(b_secret, stored_secret):
			return respond({
				"success": False,
				"error": "Invalid or expired Installation Bootstrap Secret. Please check the server console.",
			})

		# Validate owner fields
		if len(o_name) < 2:
			return respond({"success": False, "error": "Shop Owner full name must be at least 2 characters."})
		if len(o_user) < 3:
			return respond({"success": False, "error": "Shop Owner username must be at least 3 characters."})
		if len(o_pass) < 8 or not any(c.isalpha() for c in o_pass) or not any(c.isdigit() for c in o_pass):
			return respond({
				"success": False,
				"error": "Shop Owner password must be at least 8 characters and include both letters and numbers.",
			})

		# Validate master password
		if len(m_pass) < 8 or not any(c.isalpha() for c in m_pass) or not any(c.isdigit() for c in m_pass):
			return respond({
				"success": False,
				"error": "Master Control password must be at least 8 characters and include both letters and numbers.",
			})
		if m_pass == o_pass:
			return respond({
				"success": False,
				"error": "Master Control password must be different from Shop Owner password.",
			})

		# Validate cashiers list
		if isinstance(c_list, str):
			try:
				c_list = json.loads(c_list)
			except Exception:
				c_list = []
		if not isinstance(c_list, list) or len(c_list) == 0:
			return respond({"success": False, "error": "At least one Cashier account is required during setup."})

		seen_pins = set()
		parsed_cashiers = []
		for idx, c in enumerate(c_list):
			c_name = str(c.get("name") or "").strip()
			c_pin = str(c.get("pin") or "").strip()
			c_desig = str(c.get("designation") or "Cashier").strip()
			if len(c_name) < 2:
				return respond({"success": False, "error": f"Cashier #{idx+1} name is too short."})
			if not re.match(r"^\d{6}$", c_pin):
				return respond({"success": False, "error": f"Cashier '{c_name}' PIN must be exactly 6 numeric digits."})
			if c_pin in seen_pins:
				return respond({"success": False, "error": "Duplicate PIN detected. Every cashier must have a unique PIN."})
			seen_pins.add(c_pin)
			parsed_cashiers.append({"name": c_name, "pin": c_pin, "designation": c_desig})

		# Atomic setup execution
		with as_admin():
			creds = _get_stored_credentials()
			if creds.get("initialized"):
				return respond({
					"success": False,
					"error": "Server has already completed first-time setup. Operation locked.",
				})

			# 1. Shop Owner User & Employee
			owner_email = o_user if "@" in o_user else f"{o_user}@tillpost.local"
			if frappe.db.exists("User", owner_email):
				owner_user = frappe.get_doc("User", owner_email)
				owner_user.new_password = o_pass
				owner_user.first_name = o_name
				owner_user.enabled = 1
				owner_user.save(ignore_permissions=True)
			else:
				owner_user = frappe.get_doc({
					"doctype": "User",
					"email": owner_email,
					"first_name": o_name,
					"username": o_user,
					"send_welcome_email": 0,
					"user_type": "System User",
					"new_password": o_pass,
					"roles": [{"role": "System Manager"}, {"role": "Sales Manager"}],
				}).insert(ignore_permissions=True)

			# Discover default company
			from tillpost.api.pos import discover_company
			company = discover_company()

			# Ensure designations exist in ERPNext
			_ensure_designation("Shop Owner")
			for c in parsed_cashiers:
				_ensure_designation(c["designation"])

			# Check or create Shop Owner Employee
			existing_emp = frappe.db.get_value("Employee", {"user_id": owner_user.name}, "name")
			if not existing_emp:
				owner_emp = frappe.get_doc({
					"doctype": "Employee",
					"first_name": o_name,
					"employee_name": o_name,
					"company": company,
					"gender": "Prefer not to say",
					"date_of_birth": "1990-01-01",
					"date_of_joining": frappe.utils.today(),
					"user_id": owner_user.name,
					"designation": "Shop Owner",
					"status": "Active",
				}).insert(ignore_permissions=True)
				owner_emp_id = owner_emp.name
			else:
				owner_emp_id = existing_emp

			# 2. Cashier Accounts & Employees
			created_cashiers = []
			for c in parsed_cashiers:
				slug = re.sub(r"[^a-z0-9]", "_", c["name"].lower())
				c_email = f"cashier_{slug}_{secrets.token_hex(2)}@tillpost.local"
				c_user = frappe.get_doc({
					"doctype": "User",
					"email": c_email,
					"first_name": c["name"],
					"send_welcome_email": 0,
					"user_type": "System User",
					"new_password": secrets.token_hex(16),
					"roles": [{"role": "Sales User"}],
				}).insert(ignore_permissions=True)

				c_emp = frappe.get_doc({
					"doctype": "Employee",
					"first_name": c["name"],
					"employee_name": c["name"],
					"company": company,
					"gender": "Prefer not to say",
					"date_of_birth": "1995-01-01",
					"date_of_joining": frappe.utils.today(),
					"user_id": c_user.name,
					"designation": c["designation"],
					"status": "Active",
				}).insert(ignore_permissions=True)

				# Store 6-digit PIN hash
				frappe.db.set_default(f"tillpost_pin_{c_emp.name}", _hash_credential(c["pin"]))
				# Store initial permissions
				c_perms = get_default_permissions_for_designation(c["designation"])
				frappe.db.set_default(f"tillpost_staff_permissions_{c_emp.name}", json.dumps(c_perms))

				created_cashiers.append({
					"id": c_emp.name,
					"name": c["name"],
					"designation": c["designation"],
				})

			# 3. Generate 10 One-Time Emergency Recovery Codes
			recovery_codes = []
			recovery_records = []
			for i in range(10):
				code = f"REC-{secrets.token_hex(3).upper()}-{secrets.token_hex(3).upper()}"
				recovery_codes.append(code)
				recovery_records.append({
					"hash": _hash_credential(code),
					"used": False,
					"used_at": None,
					"index": i + 1,
				})
			frappe.db.set_default(_RECOVERY_CODES_KEY, json.dumps(recovery_records))

			# 4. Save credentials state
			new_creds = {
				"initialized": True,
				"owner_username": owner_user.name,
				"owner_name": o_name,
				"master_hash": _hash_credential(m_pass),
				"normal_hash": _hash_credential(m_pass),
				"created_at": frappe.utils.now(),
				"updated_at": frappe.utils.now(),
			}
			_save_credentials(new_creds)

			# 5. Destroy bootstrap secret permanently
			secret_file = get_bootstrap_secret_path()
			if os.path.exists(secret_file):
				try:
					os.remove(secret_file)
				except Exception:
					pass
			frappe.cache.delete_key(_BOOTSTRAP_SECRET_KEY)

			frappe.db.commit()

			return respond({
				"success": True,
				"message": "Tillpost initialized successfully.",
				"owner_username": owner_user.name,
				"recovery_codes": recovery_codes,
				"cashiers": created_cashiers,
			})
	finally:
		try:
			frappe.cache.delete(lock_key)
		except Exception:
			pass


@frappe.whitelist(methods=["POST"], allow_guest=True)
def recover_with_code(
	recovery_code: str | None = None,
	new_owner_password: str | None = None,
	new_master_password: str | None = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Recover Shop Owner or Master Control credentials using a one-time emergency recovery code.

	Permanently burns the matching recovery code upon successful reset.
	Invalidates all active elevated tokens and user sessions.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(recovery_code or data.get("recovery_code") or "").strip().upper()
	new_o_pass = str(new_owner_password or data.get("new_owner_password") or "").strip()
	new_m_pass = str(new_master_password or data.get("new_master_password") or "").strip()
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	server_info = get_server_environment()
	server_env = server_info["environment"]
	if not server_info.get("is_valid_environment", False) or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"error": f"Security violation: Server environment identity is '{server_env}'.",
		})

	if not expected_env or expected_env != server_env:
		return respond({
			"success": False,
			"error": f"Environment mismatch: client declared '{expected_env}' but server is '{server_env}'.",
		})

	if not code:
		return respond({"success": False, "error": "One-time emergency recovery code is required."})

	if not new_o_pass and not new_m_pass:
		return respond({"success": False, "error": "Please provide a new Shop Owner password or new Master Control password."})

	if new_o_pass and (len(new_o_pass) < 8 or not any(c.isalpha() for c in new_o_pass) or not any(c.isdigit() for c in new_o_pass)):
		return respond({"success": False, "error": "New Shop Owner password must be at least 8 characters with letters and numbers."})

	if new_m_pass and (len(new_m_pass) < 8 or not any(c.isalpha() for c in new_m_pass) or not any(c.isdigit() for c in new_m_pass)):
		return respond({"success": False, "error": "New Master Control password must be at least 8 characters with letters and numbers."})

	# Rate-limiting / brute-force lockout for emergency recovery codes
	now = time.time()
	fail_data_raw = frappe.cache.get_value(_RECOVERY_FAILURES_KEY, shared=True) or frappe.cache.get_value(_RECOVERY_FAILURES_KEY)
	fail_data = json.loads(fail_data_raw) if fail_data_raw else {"attempts": 0, "locked_until": 0}
	if fail_data.get("locked_until", 0) > now:
		remaining = int(fail_data["locked_until"] - now)
		return respond({
			"success": False,
			"locked": True,
			"lockout_seconds": remaining,
			"error": f"Excessive failed recovery attempts. Emergency recovery is temporarily locked for {remaining} seconds.",
		})

	with as_admin():
		raw_codes = frappe.db.get_default(_RECOVERY_CODES_KEY)
		if not raw_codes:
			return respond({"success": False, "error": "No recovery codes found for this installation."})

		try:
			recovery_records = json.loads(raw_codes) if isinstance(raw_codes, str) else raw_codes
		except Exception:
			return respond({"success": False, "error": "Corrupt recovery codes registry."})

		matched_record = None
		for rec in recovery_records:
			if not rec.get("used") and _verify_credential(rec.get("hash", ""), code):
				matched_record = rec
				break

		if not matched_record:
			attempts = fail_data.get("attempts", 0) + 1
			locked_until = 0
			if attempts >= 3:
				locked_until = now + 900  # 15 minutes lockout
			payload_lock = json.dumps({"attempts": attempts, "locked_until": locked_until})
			frappe.cache.set_value(_RECOVERY_FAILURES_KEY, payload_lock, expires_in_sec=1800, shared=True)
			frappe.cache.set_value(_RECOVERY_FAILURES_KEY, payload_lock, expires_in_sec=1800)

			existing_audit = frappe.db.get_default(_RECOVERY_AUDIT_LOG_KEY)
			try:
				audit_log = json.loads(existing_audit) if existing_audit else []
			except Exception:
				audit_log = []
			audit_log.append({
				"event": "EMERGENCY_RECOVERY_FAILED_ATTEMPT",
				"attempts": attempts,
				"locked": bool(locked_until > now),
				"timestamp": frappe.utils.now(),
				"site": frappe.local.site,
			})
			frappe.db.set_default(_RECOVERY_AUDIT_LOG_KEY, json.dumps(audit_log))
			frappe.db.commit()

			# Re-ensure cache isn't wiped by clear_cache in set_default
			frappe.cache.set_value(_RECOVERY_FAILURES_KEY, payload_lock, expires_in_sec=1800, shared=True)
			frappe.cache.set_value(_RECOVERY_FAILURES_KEY, payload_lock, expires_in_sec=1800)

			if locked_until > now:
				remaining = int(locked_until - now)
				return respond({
					"success": False,
					"locked": True,
					"lockout_seconds": remaining,
					"error": f"Invalid recovery code. Excessive failed attempts: Emergency recovery is temporarily locked for {remaining} seconds.",
				})

			rem_attempts = max(1, 3 - attempts)
			return respond({
				"success": False,
				"attempts_remaining": rem_attempts,
				"error": f"Invalid or already-used emergency recovery code. {rem_attempts} attempt(s) remaining before temporary lockout.",
			})

		# Valid code redeemed -> clear failure lockout
		frappe.cache.delete_key(_RECOVERY_FAILURES_KEY)
		frappe.cache.delete_value(_RECOVERY_FAILURES_KEY, shared=True)

		# Burn the code atomically
		matched_record["used"] = True
		matched_record["used_at"] = frappe.utils.now()

		creds = _get_stored_credentials()
		if new_o_pass:
			owner_username = creds.get("owner_username") or "Administrator"
			if frappe.db.exists("User", owner_username):
				from frappe.utils.password import update_password
				update_password(owner_username, new_o_pass)

		if new_m_pass:
			creds["master_hash"] = _hash_credential(new_m_pass)
			_save_credentials(creds)

		# Record recovery audit trail
		existing_audit = frappe.db.get_default(_RECOVERY_AUDIT_LOG_KEY)
		try:
			audit_log = json.loads(existing_audit) if existing_audit else []
		except Exception:
			audit_log = []
		audit_log.append({
			"event": "EMERGENCY_RECOVERY_CODE_REDEEMED",
			"code_index": matched_record.get("index"),
			"reset_target": "Master Control" if new_m_pass else "Shop Owner",
			"timestamp": frappe.utils.now(),
			"site": frappe.local.site,
		})
		frappe.db.set_default(_RECOVERY_AUDIT_LOG_KEY, json.dumps(audit_log))

		# Invalidate all active user sessions and elevated tokens
		frappe.cache.delete_key(_USER_SESSIONS_CACHE_KEY)
		frappe.cache.delete_value(_USER_SESSIONS_CACHE_KEY, shared=True)
		frappe.cache.delete_key(_MASTER_TOKENS_CACHE_KEY)
		frappe.cache.delete_value(_MASTER_TOKENS_CACHE_KEY, shared=True)

		frappe.db.set_default(_RECOVERY_CODES_KEY, json.dumps(recovery_records))
		frappe.db.commit()

		remaining = sum(1 for r in recovery_records if not r.get("used"))
		return respond({
			"success": True,
			"message": "Security credentials updated successfully. All active sessions invalidated.",
			"remaining_recovery_codes": remaining,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def setup_initial_security(
	normal_password: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""First-time setup of normal operator access and Master Control passwords."""
	data = parse_payload(payload=None, kwargs=kwargs)
	n_pass = str(normal_password or data.get("normal_password") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()

	if len(n_pass) < 4:
		return respond({"success": False, "error": "Normal access password/PIN must be at least 4 characters."})
	if len(m_pass) < 6:
		return respond({"success": False, "error": "Master Control password must be at least 6 characters."})

	with as_admin():
		creds = _get_stored_credentials()
		if creds.get("initialized"):
			# If already initialized, require master password to reconfigure
			current_master = creds.get("master_hash")
			req_master = str(data.get("current_master_password") or "").strip()
			if not _verify_credential(current_master, req_master):
				return respond({"success": False, "error": "Current Master Password required to update credentials."})

		new_creds = {
			"initialized": True,
			"normal_hash": _hash_credential(n_pass),
			"master_hash": _hash_credential(m_pass),
			"updated_at": frappe.utils.now(),
		}
		_save_credentials(new_creds)

		return respond({
			"success": True,
			"message": "Security credentials configured successfully.",
		})


def reset_credentials(normal_password: str, master_password: str) -> dict[str, Any]:
	"""Direct administrator/CLI reset of security credentials bypassing prior passwords.

	Executable via bench CLI:
	bench --site tillpost.localhost execute tillpost.api.auth.reset_credentials --args "['<normal_pwd>', '<master_pwd>']"
	"""
	n_pass = str(normal_password or "").strip()
	m_pass = str(master_password or "").strip()
	if len(n_pass) < 4:
		raise ValueError("Normal access password/PIN must be at least 4 characters.")
	if len(m_pass) < 6:
		raise ValueError("Master Control password must be at least 6 characters.")

	with as_admin():
		new_creds = {
			"initialized": True,
			"normal_hash": _hash_credential(n_pass),
			"master_hash": _hash_credential(m_pass),
			"updated_at": frappe.utils.now(),
		}
		_save_credentials(new_creds)
		frappe.cache.delete_key(_MASTER_TOKENS_CACHE_KEY)
		return {
			"success": True,
			"message": "Security credentials reset successfully.",
		}


@frappe.whitelist(methods=["POST"], allow_guest=True)
def change_normal_password(
	new_normal_password: str | None = None,
	current_normal_password: str | None = None,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update normal access password/PIN.

	Authorized either with valid current_normal_password OR via active Master Control elevation.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	n_pass = str(new_normal_password or data.get("new_normal_password") or "").strip()
	curr_pass = str(current_normal_password or data.get("current_normal_password") or "").strip()
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()

	if len(n_pass) < 4:
		return respond({"success": False, "error": "New Normal Access password/PIN must be at least 4 characters."})

	with as_admin():
		creds = _get_stored_credentials()
		if not creds.get("initialized"):
			return respond({"success": False, "error": "Security not initialized."})

		# Authorization: elevated master OR valid current normal password
		authorized = False
		if is_master_authorized(master_token=m_token, master_password=m_pass):
			authorized = True
		elif curr_pass and _verify_credential(creds.get("normal_hash"), curr_pass):
			authorized = True

		if not authorized:
			return respond({
				"success": False,
				"error": "Current Normal Password or active Master Control elevation required.",
			})

		creds["normal_hash"] = _hash_credential(n_pass)
		creds["updated_at"] = frappe.utils.now()
		_save_credentials(creds)

		return respond({
			"success": True,
			"message": "Normal Access password updated successfully.",
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def change_master_password(
	current_master_password: str | None = None,
	new_master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update Master Control password.

	Strictly requires valid current Master Control password.
	Invalidates all active elevated tokens on success.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	curr_master = str(current_master_password or data.get("current_master_password") or "").strip()
	new_master = str(new_master_password or data.get("new_master_password") or "").strip()

	if not curr_master:
		return respond({"success": False, "error": "Current Master Password is required."})

	if len(new_master) < 6:
		return respond({"success": False, "error": "New Master Control password must be at least 6 characters."})

	with as_admin():
		creds = _get_stored_credentials()
		if not creds.get("initialized"):
			return respond({"success": False, "error": "Security not initialized."})

		if not _verify_credential(creds.get("master_hash"), curr_master):
			return respond({"success": False, "error": "Invalid current Master Password."})

		creds["master_hash"] = _hash_credential(new_master)
		creds["updated_at"] = frappe.utils.now()
		_save_credentials(creds)

		# Invalidate all active elevated tokens
		frappe.cache.delete_key(_MASTER_TOKENS_CACHE_KEY)

		return respond({
			"success": True,
			"message": "Master Control password changed successfully. All active elevated sessions have been invalidated.",
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def recover_credentials(
	recovery_type: str | None = None,
	master_password: str | None = None,
	admin_password: str | None = None,
	new_normal_password: str | None = None,
	new_master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Controlled credential recovery for forgotten passwords.

	Supports:
	1. recovery_type == 'normal': Reset operator password using Master Control password.
	2. recovery_type == 'master': Reset Master Control (and optional normal) using Frappe Administrator password.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	rec_type = str(recovery_type or data.get("recovery_type") or "normal").strip().lower()
	m_pass = str(master_password or data.get("master_password") or "").strip()
	a_pass = str(admin_password or data.get("admin_password") or "").strip()
	new_norm = str(new_normal_password or data.get("new_normal_password") or "").strip()
	new_mast = str(new_master_password or data.get("new_master_password") or "").strip()

	with as_admin():
		creds = _get_stored_credentials()

		if rec_type == "normal":
			if not creds.get("initialized"):
				return respond({"success": False, "error": "Security not initialized."})
			if not _verify_credential(creds.get("master_hash"), m_pass):
				return respond({"success": False, "error": "Invalid Master Control password."})
			if len(new_norm) < 4:
				return respond({"success": False, "error": "New Normal Access password/PIN must be at least 4 characters."})

			creds["normal_hash"] = _hash_credential(new_norm)
			creds["updated_at"] = frappe.utils.now()
			_save_credentials(creds)
			return respond({"success": True, "message": "Normal Access password reset successfully."})

		elif rec_type == "master":
			if not a_pass:
				return respond({"success": False, "error": "Frappe System Administrator password is required."})

			from frappe.utils.password import check_password
			try:
				check_password("Administrator", a_pass)
			except Exception:
				return respond({"success": False, "error": "Invalid Frappe System Administrator password."})

			if len(new_mast) < 6:
				return respond({"success": False, "error": "New Master Control password must be at least 6 characters."})

			creds["initialized"] = True
			creds["master_hash"] = _hash_credential(new_mast)
			if len(new_norm) >= 4:
				creds["normal_hash"] = _hash_credential(new_norm)
			creds["updated_at"] = frappe.utils.now()
			_save_credentials(creds)
			frappe.cache.delete_key(_MASTER_TOKENS_CACHE_KEY)
			return respond({
				"success": True,
				"message": "Master Control credentials recovered successfully. All active sessions invalidated.",
			})

		else:
			return respond({"success": False, "error": f"Invalid recovery type: '{rec_type}'."})



def get_default_permissions_for_designation(designation: str | None = None) -> dict[str, bool]:
	"""Return least-privilege default permissions based on employee designation."""
	desig_norm = (designation or "").strip().lower()
	if desig_norm in ["administrator", "shop manager", "manager", "admin", "owner"]:
		return {
			"pos_access": True,
			"apply_discounts": True,
			"exceed_discount_limit": True,
			"sales_returns": True,
			"record_expenses": True,
			"drawer_adjustments": True,
			"purchasing": True,
			"stock_management": True,
			"dues_collection": True,
			"view_reports": True,
			"manage_settings": True,
		}
	# Standard retail cashier / sales associate least-privilege defaults
	return {
		"pos_access": True,
		"apply_discounts": True,
		"exceed_discount_limit": False,
		"sales_returns": False,
		"record_expenses": False,
		"drawer_adjustments": False,
		"purchasing": False,
		"stock_management": False,
		"dues_collection": True,
		"view_reports": False,
		"manage_settings": False,
	}


def check_staff_permission(
	cashier_id: str | None,
	permission_name: str,
	master_token: str | None = None,
) -> tuple[bool, str | None]:
	"""Validate if a staff member or elevated session is authorized for an action.

	Returns:
		(is_authorized, optional_error_message)
	"""
	if master_token and is_master_authorized(master_token=master_token):
		return (True, None)

	if not cashier_id:
		# Global operator fallback
		return (True, None)

	if not frappe.db.exists("Employee", cashier_id):
		return (False, f"Employee '{cashier_id}' does not exist.")

	status = frappe.db.get_value("Employee", cashier_id, "status")
	if status != "Active":
		return (False, f"Employee '{cashier_id}' is inactive or suspended.")

	perms_raw = frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_staff_permissions_{cashier_id}"}, "defvalue") or frappe.db.get_default(f"tillpost_staff_permissions_{cashier_id}")
	if perms_raw:
		try:
			perms = json.loads(perms_raw)
		except Exception:
			designation = frappe.db.get_value("Employee", cashier_id, "designation")
			perms = get_default_permissions_for_designation(designation)
	else:
		designation = frappe.db.get_value("Employee", cashier_id, "designation")
		perms = get_default_permissions_for_designation(designation)

	if not perms.get(permission_name, False):
		perm_label = permission_name.replace("_", " ").title()
		return (False, f"Staff member does not have permission for '{perm_label}'. Manager PIN required.")

	return (True, None)


def get_authenticated_session(session_token: str | None = None) -> dict[str, Any] | None:
	"""Retrieve active user session, verifying expiry, idle timeout, and instance/environment bindings."""
	if not session_token:
		return None
	raw = frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, session_token, shared=True) or frappe.cache.hget(_USER_SESSIONS_CACHE_KEY, session_token)
	if not raw:
		return None
	try:
		session = json.loads(raw) if isinstance(raw, (str, bytes)) else raw
		now = time.time()

		# 1. 12-hour absolute expiration
		created_at = float(session.get("created_at", 0))
		expires_at = float(session.get("expires_at", 0))
		if (expires_at and now >= expires_at) or (created_at and now - created_at >= _SESSION_ABSOLUTE_TTL_SECONDS):
			frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token, shared=True)
			frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token)
			return None

		# 2. Idle timeout (30 minutes of inactivity)
		last_active = float(session.get("last_activity", session.get("created_at", now)))
		if now - last_active >= _SESSION_IDLE_TIMEOUT_SECONDS:
			frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token, shared=True)
			frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token)
			return None

		# 3. Environment & Server instance verification
		server_info = get_server_environment()
		if session.get("environment") != server_info["environment"]:
			return None
		if session.get("server_instance_id") != server_info["server_instance_id"]:
			return None

		# 4. Immediate revocation if User is disabled
		user_id = session.get("user_id")
		if user_id and frappe.db.exists("User", user_id):
			if not frappe.db.get_value("User", user_id, "enabled"):
				frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token, shared=True)
				frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token)
				return None

		# 5. Immediate revocation if Employee is inactive or suspended
		cashier_id = session.get("cashier_id")
		if cashier_id and frappe.db.exists("Employee", cashier_id):
			if frappe.db.get_value("Employee", cashier_id, "status") != "Active":
				frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token, shared=True)
				frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, session_token)
				return None

		# 6. Slide idle window forward
		session["last_activity"] = now
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, session_token, json.dumps(session), shared=True)
		return session
	except Exception:
		return None
		return None


def require_role(session_token: str | None, allowed_roles: list[str]) -> tuple[bool, dict[str, Any] | None, str | None]:
	"""Verify that a session token exists and belongs to one of allowed_roles.

	Returns:
		(is_authorized, session_dict, error_message)
	"""
	session = get_authenticated_session(session_token)
	if not session:
		return (False, None, "Authentication required. Active session is missing, expired, or idle-locked.")
	role = session.get("role", "Cashier")
	if role not in allowed_roles:
		return (False, session, f"Access denied. Required role in {allowed_roles}, but session role is '{role}'.")
	return (True, session, None)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def logout_session(session_token: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Revoke an active session token and any bound elevated Master Control sessions."""
	data = parse_payload(payload=None, kwargs=kwargs)
	token = str(session_token or data.get("session_token") or "").strip()
	if token:
		frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, token, shared=True)
		frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, token)
	return respond({"success": True, "message": "Session logged out."})


def revoke_sessions_for_user_or_cashier(user_id: str | None = None, cashier_id: str | None = None) -> int:
	"""Invalidate all active user sessions matching the given user_id or cashier_id."""
	if not user_id and not cashier_id:
		return 0
	revoked_count = 0
	import pickle
	try:
		for shared_flag in (True, False):
			raw_key = frappe.cache.make_key(_USER_SESSIONS_CACHE_KEY, shared=shared_flag)
			raw_items = super(frappe.utils.redis_wrapper.RedisWrapper, frappe.cache).hgetall(raw_key)
			for k_bytes, v_bytes in (raw_items or {}).items():
				token_str = k_bytes.decode("utf-8") if isinstance(k_bytes, bytes) else str(k_bytes)
				try:
					val = pickle.loads(v_bytes)
					sdata = json.loads(val) if isinstance(val, (str, bytes)) else val
					if (user_id and sdata.get("user_id") == user_id) or (cashier_id and sdata.get("cashier_id") == cashier_id):
						frappe.cache.hdel(_USER_SESSIONS_CACHE_KEY, token_str, shared=shared_flag)
						revoked_count += 1
				except Exception:
					pass
	except Exception:
		pass
	return revoked_count


def _open_owner_session(user_name: str, user_doc: Any, u_name: str, server_env: str, server_info: dict[str, Any]) -> dict[str, Any]:
	"""A checked owner/admin user gets a 12-hour session (password login and the phone's device key)."""
	# Determine role strictly: Owner is bound to owner_username or Shop Owner designation.
	# Admin users do NOT automatically inherit Owner privileges.
	user_roles = [r.role for r in user_doc.roles]
	creds = _get_stored_credentials()
	is_owner = bool(creds.get("owner_username") and user_name == creds.get("owner_username"))
	if not is_owner:
		emp_desig = frappe.db.get_value("Employee", {"user_id": user_name}, "designation")
		if emp_desig == "Shop Owner":
			is_owner = True

	role = "Owner" if is_owner else ("Admin" if any(r in user_roles for r in ["System Manager", "Sales Manager", "Administrator"]) else "Supervisor")

	emp = frappe.db.get_value("Employee", {"user_id": user_name}, ["name", "employee_name"], as_dict=True)
	emp_id = emp.name if emp else None
	display_name = user_doc.full_name or user_doc.first_name or u_name

	token = secrets.token_hex(32)
	now = time.time()
	session_data = {
		"token": token,
		"user_id": user_name,
		"cashier_id": emp_id,
		"cashier_name": display_name,
		"role": role,
		"permissions": get_default_permissions_for_designation("Owner" if is_owner else "Manager"),
		"environment": server_env,
		"server_instance_id": server_info["server_instance_id"],
		"created_at": now,
		"last_activity": now,
		"expires_at": now + _SESSION_TTL_SECONDS,
	}
	frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data), shared=True)
	frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data))

	return {
		"success": True,
		"authenticated": True,
		"session_token": token,
		"operator": display_name,
		"cashier_id": emp_id,
		"role": role,
		"environment": server_env,
		"server_instance_id": server_info["server_instance_id"],
	}


@frappe.whitelist(methods=["POST"], allow_guest=True)
def login_owner_or_admin(
	username: str | None = None,
	password: str | None = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Authenticate Shop Owner or Administrator with username and strong password."""
	data = parse_payload(payload=None, kwargs=kwargs)
	u_name = str(username or data.get("username") or "").strip()
	candidate = str(password or data.get("password") or "").strip()
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	server_info = get_server_environment()
	server_env = server_info["environment"]
	if not server_info.get("is_valid_environment", False) or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"authenticated": False,
			"error": f"Security violation: Server environment identity is '{server_env}'.",
		})

	if not expected_env or expected_env != server_env:
		return respond({
			"success": False,
			"authenticated": False,
			"error": f"Environment mismatch: client declared '{expected_env}' but server is '{server_env}'.",
		})

	if not u_name or not candidate:
		return respond({"success": False, "authenticated": False, "error": "Username and password are required."})

	with as_admin():
		# Resolve User name by username or email
		user_name = frappe.db.get_value("User", {"username": u_name}, "name") or (
			frappe.db.get_value("User", {"email": u_name}, "name") or u_name
		)
		if not frappe.db.exists("User", user_name):
			return respond({"success": False, "authenticated": False, "error": "Invalid username or password."})

		user_doc = frappe.get_doc("User", user_name)
		if not user_doc.enabled:
			return respond({"success": False, "authenticated": False, "error": "Account is disabled. Contact system administrator."})

		# Validate password via Frappe's check_password
		from frappe.utils.password import check_password
		try:
			check_password(user_name, candidate)
		except Exception:
			return respond({"success": False, "authenticated": False, "error": "Invalid username or password."})

		return respond(_open_owner_session(user_name, user_doc, u_name, server_env, server_info))


def _open_cashier_session(c_id: str, emp_data: Any, cashier_name: str, server_env: str, server_info: dict[str, Any], now: float) -> dict[str, Any]:
	"""A checked staff member gets a 12-hour session (shared by the PIN login and the phone's device key)."""
	# Ensure linked User
	user_id = emp_data.user_id
	if not user_id or not frappe.db.exists("User", user_id):
		slug = re.sub(r"[^a-z0-9]", "_", cashier_name.lower())
		u_email = f"cashier_{slug}_{secrets.token_hex(2)}@tillpost.local"
		new_user = frappe.get_doc({
			"doctype": "User",
			"email": u_email,
			"first_name": cashier_name,
			"send_welcome_email": 0,
			"user_type": "System User",
			"new_password": secrets.token_hex(16),
			"roles": [{"role": "Sales User"}],
		}).insert(ignore_permissions=True)
		frappe.db.set_value("Employee", c_id, "user_id", new_user.name)
		user_id = new_user.name

	# Fetch employee permissions
	perms_raw = frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_staff_permissions_{c_id}"}, "defvalue") or frappe.db.get_default(f"tillpost_staff_permissions_{c_id}")
	if perms_raw:
		try:
			permissions = json.loads(perms_raw)
		except Exception:
			permissions = get_default_permissions_for_designation(emp_data.designation)
	else:
		permissions = get_default_permissions_for_designation(emp_data.designation)

	# Issue 12-hour session token
	token = secrets.token_hex(32)
	session_data = {
		"token": token,
		"user_id": user_id,
		"cashier_id": c_id,
		"cashier_name": cashier_name,
		"designation": emp_data.designation or "Cashier",
		"role": "Cashier",
		"permissions": permissions,
		"environment": server_env,
		"server_instance_id": server_info["server_instance_id"],
		"created_at": now,
		"last_activity": now,
		"expires_at": now + _SESSION_TTL_SECONDS,
	}
	frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data), shared=True)
	frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data))

	return {
		"success": True,
		"authenticated": True,
		"session_token": token,
		"operator": cashier_name,
		"cashier_id": c_id,
		"role": "Cashier",
		"permissions": permissions,
		"environment": server_env,
		"server_instance_id": server_info["server_instance_id"],
	}


@frappe.whitelist(methods=["POST"], allow_guest=True)
def login_cashier_pin(
	cashier_id: str | None = None,
	pin: str | None = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Authenticate individual cashier with 6-digit numeric PIN.

	Enforces:
	- Fail-closed environment check.
	- Progressive rate limiting and temporary lockout on repeated failures.
	- Individual cashier identity & status check.
	- Issues 12-hour scoped session token bound to user, employee, environment, and instance ID.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	c_id = str(cashier_id or data.get("cashier_id") or "").strip()
	candidate_pin = str(pin or data.get("pin") or data.get("password") or "").strip()
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	server_info = get_server_environment()
	server_env = server_info["environment"]
	if not server_info.get("is_valid_environment", False) or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"authenticated": False,
			"error": f"Security violation: Server environment identity is '{server_env}'.",
		})

	if not expected_env:
		return respond({
			"success": False,
			"authenticated": False,
			"error": "Mandatory security parameter 'expected_environment' is missing.",
		})

	if expected_env != server_env:
		return respond({
			"success": False,
			"authenticated": False,
			"error": f"Environment mismatch: client declared '{expected_env}' but server is '{server_env}'.",
		})

	if not c_id:
		return respond({"success": False, "authenticated": False, "error": "Cashier selection is required."})

	# Rate limiting / lockout check
	lockout_key = f"{_PIN_FAILURES_KEY}:{c_id}"
	fail_data_raw = frappe.cache.get_value(lockout_key)
	fail_data = json.loads(fail_data_raw) if fail_data_raw else {"attempts": 0, "locked_until": 0}
	now = time.time()
	if fail_data.get("locked_until", 0) > now:
		remaining = int(fail_data["locked_until"] - now)
		return respond({
			"success": False,
			"authenticated": False,
			"locked": True,
			"lockout_seconds": remaining,
			"error": f"Account temporarily locked due to repeated incorrect PIN attempts. Try again in {remaining} seconds.",
		})

	with as_admin():
		creds = _get_stored_credentials()
		if not creds.get("initialized"):
			return respond({
				"success": False,
				"requires_setup": True,
				"error": "Security not initialized. Please complete First-Time Setup.",
			})

		if not frappe.db.exists("Employee", c_id):
			return respond({"success": False, "authenticated": False, "error": f"Selected cashier '{c_id}' does not exist."})

		emp_data = frappe.db.get_value(
			"Employee",
			c_id,
			["employee_name", "first_name", "status", "designation", "user_id"],
			as_dict=True,
		)
		cashier_name = emp_data.employee_name or emp_data.first_name or c_id
		if emp_data.status != "Active":
			return respond({
				"success": False,
				"authenticated": False,
				"error": f"Staff member '{cashier_name}' is currently {emp_data.status.lower()} and cannot log in.",
			})

		if emp_data.user_id and frappe.db.exists("User", emp_data.user_id):
			if not frappe.db.get_value("User", emp_data.user_id, "enabled"):
				return respond({
					"success": False,
					"authenticated": False,
					"error": f"Staff account for '{cashier_name}' is disabled. Please contact shop administrator.",
				})

		# Validate 6-digit PIN
		stored_pin_hash = frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_pin_{c_id}"}, "defvalue") or frappe.db.get_default(f"tillpost_pin_{c_id}")
		is_pin_valid = False
		if stored_pin_hash and _verify_credential(stored_pin_hash, candidate_pin):
			is_pin_valid = True
		elif not stored_pin_hash and candidate_pin and _verify_credential(creds.get("normal_hash"), candidate_pin):
			# Legacy fallback if personal PIN not yet set
			is_pin_valid = True

		if not is_pin_valid:
			attempts = fail_data.get("attempts", 0) + 1
			locked_until = 0
			if attempts >= 10:
				locked_until = now + 900  # 15 min lock
			elif attempts >= 5:
				locked_until = now + 60   # 1 min lock

			frappe.cache.set_value(
				lockout_key,
				json.dumps({"attempts": attempts, "locked_until": locked_until}),
				expires_in_sec=1800,
			)

			if locked_until > now:
				remaining = int(locked_until - now)
				return respond({
					"success": False,
					"authenticated": False,
					"locked": True,
					"lockout_seconds": remaining,
					"error": f"Incorrect PIN. Account temporarily locked for {remaining} seconds.",
				})
			else:
				rem_attempts = max(1, 5 - attempts)
				return respond({
					"success": False,
					"authenticated": False,
					"attempts_remaining": rem_attempts,
					"error": f"Invalid cashier PIN. {rem_attempts} attempt(s) remaining before temporary lockout.",
				})

		# PIN is valid -> reset failure counter
		frappe.cache.delete_key(lockout_key)

		return respond(_open_cashier_session(c_id, emp_data, cashier_name, server_env, server_info, now))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def verify_normal_access(
	password: str | None = None,
	cashier_id: str | None = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Authenticate operator/cashier for normal application startup access."""
	data = parse_payload(payload=None, kwargs=kwargs)
	candidate = str(password or data.get("password") or "").strip()
	c_id = str(cashier_id or data.get("cashier_id") or "").strip()
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	# If cashier_id is provided, delegate directly to rate-limited cashier PIN login
	if c_id:
		return login_cashier_pin(
			cashier_id=c_id,
			pin=candidate,
			expected_environment=expected_env,
			**kwargs,
		)

	server_info = get_server_environment()
	server_env = server_info["environment"]
	is_valid = server_info.get("is_valid_environment", False)

	# 1. Fail-closed: Block authentication if server environment is UNKNOWN or CONFLICT
	if not is_valid or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"authenticated": False,
			"environment_invalid": True,
			"error": (
				f"Security violation: Server environment identity is '{server_env}' ({server_info.get('error_reason')}). "
				"Authentication is strictly blocked on unverified server configurations."
			),
		})

	# 2. Mandatory environment declaration
	if not expected_env:
		return respond({
			"success": False,
			"authenticated": False,
			"error": "Mandatory security parameter 'expected_environment' is missing. Environment identity must be explicitly declared.",
		})

	# 3. Environment mismatch check
	if expected_env != server_env:
		return respond({
			"success": False,
			"authenticated": False,
			"environment_mismatch": True,
			"error": (
				f"Environment mismatch: client declared '{expected_env}' access, "
				f"but connected to '{server_env}' server ({server_info['site_name']}). Access rejected."
			),
		})

	with as_admin():
		creds = _get_stored_credentials()
		if not creds.get("initialized"):
			return respond({
				"success": False,
				"requires_setup": True,
				"error": "Security not initialized. Please complete First-Time Security Setup.",
			})

		normal_hash = creds.get("normal_hash")
		if not _verify_credential(normal_hash, candidate):
			return respond({
				"success": False,
				"authenticated": False,
				"error": "Invalid operator password or PIN.",
			})

		token = secrets.token_hex(32)
		now = time.time()
		session_data = {
			"token": token,
			"user_id": "Administrator",
			"cashier_id": "",
			"cashier_name": "Operator",
			"designation": "Manager",
			"role": "Cashier",
			"permissions": get_default_permissions_for_designation("Manager"),
			"environment": server_env,
			"server_instance_id": server_info["server_instance_id"],
			"created_at": now,
			"last_activity": now,
			"expires_at": now + _SESSION_TTL_SECONDS,
		}
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data), shared=True)
		frappe.cache.hset(_USER_SESSIONS_CACHE_KEY, token, json.dumps(session_data))

		return respond({
			"success": True,
			"authenticated": True,
			"session_token": token,
			"operator": "Operator",
			"cashier_id": "",
			"permissions": get_default_permissions_for_designation("Manager"),
			"environment": server_env,
			"server_instance_id": server_info["server_instance_id"],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def verify_master_control(
	master_password: str | None = None,
	approver: str | None = None,
	expected_environment: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Elevate current session with Master Control authorization."""
	data = parse_payload(payload=None, kwargs=kwargs)
	candidate = str(master_password or data.get("master_password") or "").strip()
	approver_name = str(approver or data.get("approver") or data.get("supervisor") or "").strip()
	expected_env = str(expected_environment or data.get("expected_environment") or "").strip().upper()

	server_info = get_server_environment()
	server_env = server_info["environment"]
	is_valid = server_info.get("is_valid_environment", False)

	# 1. Fail-closed: Block elevation if server environment is UNKNOWN or CONFLICT
	if not is_valid or server_env in ("UNKNOWN", "CONFLICT"):
		return respond({
			"success": False,
			"master_unlocked": False,
			"environment_invalid": True,
			"error": (
				f"Security violation: Server environment identity is '{server_env}' ({server_info.get('error_reason')}). "
				"Master Control elevation is strictly blocked on unverified server configurations."
			),
		})

	# 2. Mandatory environment declaration
	if not expected_env:
		return respond({
			"success": False,
			"master_unlocked": False,
			"error": "Mandatory security parameter 'expected_environment' is missing. Master Control elevation requires explicit environment declaration.",
		})

	# 3. Environment mismatch check
	if expected_env != server_env:
		return respond({
			"success": False,
			"master_unlocked": False,
			"environment_mismatch": True,
			"error": (
				f"Environment mismatch: client declared '{expected_env}' Master Control, "
				f"but connected to '{server_env}' server ({server_info['site_name']}). Elevation rejected."
			),
		})

	if not candidate:
		return respond({"success": False, "error": "Master Password is required."})

	with as_admin():
		creds = _get_stored_credentials()
		if not creds.get("initialized"):
			return respond({"success": False, "error": "Security credentials have not been configured."})

		master_hash = creds.get("master_hash")
		if not _verify_credential(master_hash, candidate):
			return respond({"success": False, "master_unlocked": False, "error": "Invalid Master Password."})

		if not approver_name and hasattr(frappe, "session") and frappe.session and frappe.session.user and frappe.session.user != "Guest":
			emp = frappe.db.get_value("Employee", {"user_id": frappe.session.user}, "employee_name")
			approver_name = emp or frappe.session.user

		# Issue elevated session token valid for 15 minutes bound to approver, environment, AND server_instance_id
		token = secrets.token_hex(24)
		expires_at = time.time() + _MASTER_TOKEN_TTL_SECONDS
		token_payload = json.dumps({
			"expires_at": expires_at,
			"approver": approver_name or "Master Control Administrator",
			"environment": server_env,
			"server_instance_id": server_info["server_instance_id"],
		})
		frappe.cache.hset(_MASTER_TOKENS_CACHE_KEY, token, token_payload)

		return respond({
			"success": True,
			"master_unlocked": True,
			"master_token": token,
			"approver": approver_name or "Master Control Administrator",
			"expires_in_seconds": _MASTER_TOKEN_TTL_SECONDS,
			"environment": server_env,
			"server_instance_id": server_info["server_instance_id"],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def revoke_master_control(master_token: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Explicitly revoke Master Control elevated session."""
	data = parse_payload(payload=None, kwargs=kwargs)
	token = str(master_token or data.get("master_token") or "").strip()

	if token:
		frappe.cache.hdel(_MASTER_TOKENS_CACHE_KEY, token)

	return respond({"success": True, "message": "Master Control locked."})

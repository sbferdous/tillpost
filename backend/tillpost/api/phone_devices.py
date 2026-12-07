# Copyright (c) 2026, Tillpost and contributors
"""Phone sign-in (owner, 3 Dec 2026): each phone belongs to one staff member registered on the PC.

First time: the phone lists the staff, the person types their PIN (owner: password) once; that login also registers
the phone and gives it a device key (shown once, kept on the phone). After that the phone unlocks with the phone's
own fingerprint/face (or the PIN) and trades its device key for a fresh 12-hour session, so nobody types the PIN
every morning. A lost phone is cut off on the PC (revoke), which kills its key and its open sessions.

The key is stored only as a SHA-256 hash (it is 32 random bytes, so a plain hash is enough).
"""

from __future__ import annotations

import hashlib
import json
import secrets
import time
from typing import Any

import frappe

from tillpost.api.utils import as_admin, parse_payload, respond

_PREFIX = "tillpost_phone_"


def _hash(key: str) -> str:
	return hashlib.sha256(key.encode()).hexdigest()


def _load(device_id: str) -> dict[str, Any] | None:
	raw = frappe.db.get_value("DefaultValue", {"parent": "__default", "defkey": _PREFIX + device_id}, "defvalue")
	try:
		return json.loads(raw) if raw else None
	except ValueError:
		return None


def _save(device_id: str, rec: dict[str, Any]) -> None:
	frappe.db.set_default(_PREFIX + device_id, json.dumps(rec))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def register_phone(cashier_id: str | None = None, pin: str | None = None, username: str | None = None, password: str | None = None,
		expected_environment: str | None = None, device_name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Log in once with the PIN (staff) or the password (owner: username + password) and register this phone.
	Returns the normal login answer plus device_id and device_key (keep the key on the phone; it is not shown again)."""
	from tillpost.api.auth import login_cashier_pin, login_owner_or_admin

	data = parse_payload(payload=None, kwargs=kwargs)
	user = str(username or data.get("username") or "").strip()
	env = expected_environment or data.get("expected_environment")
	if user:
		r = login_owner_or_admin(username=user, password=password or data.get("password"), expected_environment=env)
	else:
		r = login_cashier_pin(cashier_id=cashier_id or data.get("cashier_id"), pin=pin or data.get("pin"), expected_environment=env)
	if not r.get("success"):
		return r
	device_id, key = secrets.token_hex(8), secrets.token_hex(32)
	with as_admin():
		_save(device_id, {
			"key_hash": _hash(key), "kind": "owner" if user else "staff", "username": user,
			"cashier_id": r.get("cashier_id") or "", "name": r.get("operator") or "",
			"device_name": str(device_name or data.get("device_name") or "Phone")[:60],
			"created": time.time(), "last_seen": time.time(), "revoked": False,
		})
	return respond({**r, "device_id": device_id, "device_key": key})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def resume_phone(device_id: str | None = None, device_key: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""A registered phone (unlocked by its owner's fingerprint or PIN on the phone) gets a fresh session."""
	from tillpost.api.auth import _open_cashier_session, _open_owner_session, get_server_environment

	data = parse_payload(payload=None, kwargs=kwargs)
	did = str(device_id or data.get("device_id") or "").strip()
	key = str(device_key or data.get("device_key") or "")
	with as_admin():
		rec = _load(did) if did else None
		if not rec or not key or not secrets.compare_digest(rec.get("key_hash", ""), _hash(key)):
			return respond({"success": False, "signed_out": True, "error": "This phone is not registered: sign in with your PIN."})
		if rec.get("revoked"):
			return respond({"success": False, "signed_out": True, "error": "This phone was removed on the PC: sign in again with your PIN."})
		info = get_server_environment()
		env = info["environment"]
		if rec["kind"] == "owner":
			u = rec["username"]  # as typed at sign-in: username, email or the user's name
			user = frappe.db.get_value("User", {"username": u}, "name") or frappe.db.get_value("User", {"email": u}, "name") or u
			if not frappe.db.exists("User", user) or not frappe.db.get_value("User", user, "enabled"):
				return respond({"success": False, "signed_out": True, "error": "This account is disabled on the PC."})
			out = _open_owner_session(user, frappe.get_doc("User", user), rec["username"], env, info)
		else:
			c_id = rec["cashier_id"]
			emp = frappe.db.get_value("Employee", c_id, ["employee_name", "first_name", "status", "designation", "user_id"], as_dict=True)
			if not emp or emp.status != "Active":
				return respond({"success": False, "signed_out": True, "error": f"{rec.get('name') or c_id} is not active staff any more."})
			out = _open_cashier_session(c_id, emp, emp.employee_name or emp.first_name or c_id, env, info, time.time())
		rec["last_seen"] = time.time()
		_save(did, rec)
		return respond(out)


def _manager_error(data: dict[str, Any]) -> str | None:
	"""Only someone signed in who may change settings sees or removes phones (owner, 3 Dec 2026)."""
	from tillpost.api.auth import check_staff_permission, get_authenticated_session, is_master_authorized

	req = getattr(frappe, "request", None)
	header = (lambda k: (req.headers.get(k) if req else None) or "")
	master = str(data.get("master_token") or header("X-Master-Token")).strip()
	if master and is_master_authorized(master_token=master):
		return None
	session = get_authenticated_session(str(data.get("session_token") or header("X-Tillpost-Session")).strip() or None)
	if not session:
		return "Sign in on this device first (your sign-in may have timed out)."
	if session.get("role") in ("Owner", "Admin", "Supervisor"):
		return None
	ok, err = check_staff_permission(session.get("cashier_id"), "manage_settings")
	return None if ok and session.get("cashier_id") else (err or "Only the owner or a manager can manage phones.")


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def list_phones(**kwargs: Any) -> dict[str, Any]:
	"""Registered phones (no keys): who, which phone, when last used."""
	data = parse_payload(payload=None, kwargs=kwargs)
	if err := _manager_error(data):
		return respond({"success": False, "error": err})
	with as_admin():
		rows = frappe.get_all("DefaultValue", filters={"parent": "__default", "defkey": ["like", _PREFIX + "%"]}, fields=["defkey", "defvalue"])
		out = []
		for r in rows:
			try:
				rec = json.loads(r.defvalue)
			except ValueError:
				continue
			out.append({"device_id": r.defkey[len(_PREFIX):], "name": rec.get("name"), "device_name": rec.get("device_name"),
				"kind": rec.get("kind"), "last_seen": rec.get("last_seen"), "revoked": bool(rec.get("revoked"))})
		out.sort(key=lambda d: -(d["last_seen"] or 0))
		return respond({"success": True, "phones": out})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def revoke_phone(device_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Cut a phone off (lost, changed hands): its key stops working; it must sign in with a PIN again."""
	data = parse_payload(payload=None, kwargs=kwargs)
	did = str(device_id or data.get("device_id") or "").strip()
	if err := _manager_error(data):
		return respond({"success": False, "error": err})
	with as_admin():
		rec = _load(did)
		if not rec:
			return respond({"success": False, "error": "No such phone."})
		rec["revoked"] = True
		_save(did, rec)
		return respond({"success": True})

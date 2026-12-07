# Copyright (c) 2026, Tillpost and contributors
"""App settings (v2): every option the apps use, described here once, changed from a settings screen.

The app draws its settings screen from SCHEMA (no screen code per option) and keeps the answer for offline use.
A new option = one SCHEMA entry here + the code that reads it. Values are saved in one Frappe default.
Lists that ERPNext already owns (payment modes, item groups...) are never copied: `options_from` names the DocType.
"""

from __future__ import annotations

import json
from typing import Any

import frappe
from frappe.utils import now_datetime

from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.setup.discovery import discover_company, discover_payment_account

KEY = "tillpost_app_config"

# Phone menu pages (ids the app knows). Adding a page to the app = add its id here so it can be ordered/hidden.
PHONE_PAGES = ["counter", "sales", "suppliers", "products", "money", "reports", "settings", "studio", "website"]
PHONE_MENU_DEFAULT = ["counter", "sales", "suppliers", "products", "money", "reports", "settings"]  # Studios/Website: later

# type: bool | int | choice | multi_order (ordered subset of options) | text | list (words the shop types, e.g. fabrics)
#       | pattern (text with {blanks}, only the listed `placeholders`)
FABRICS_DEFAULT = ["Jamdani", "Muslin", "Katan", "Half Silk", "Silk", "Cotton", "Tant", "Lawn", "Linen", "Georgette",
	"Chiffon", "Khadi", "Banarasi", "Tissue", "Organza", "Net", "Velvet"]
SCHEMA: list[dict[str, Any]] = [
	{"key": "sales.payment_modes", "group": "Selling", "label": "Payment methods at the till", "type": "multi_order",
		"options_from": "Mode of Payment", "default": ["Cash", "Card", "bKash", "Nagad"],
		"help": "Tick and order the buttons the till shows. The list comes from ERPNext (Accounts > Mode of Payment)."},
	{"key": "phone.menu", "group": "Phone", "label": "Phone menu", "type": "multi_order", "options": PHONE_PAGES,
		"option_labels": {"counter": "Counter", "products": "Products", "studio": "Tillpost Studios", "website": "Website",
			"sales": "Sales", "suppliers": "Suppliers", "money": "Finance", "reports": "Reports", "settings": "Settings"},
		"default": PHONE_MENU_DEFAULT, "required": ["counter", "settings"],
		"help": "Tick the pages the phones show, in this order. Counter and Settings always stay."},
	{"key": "phone.lock_minutes", "group": "Phone", "label": "Lock the phone after (minutes away)", "type": "int",
		"min": 1, "max": 120, "default": 5,
		"help": "When the app has been in the background this long, it asks for the fingerprint or PIN again."},
	{"key": "products.fabrics", "group": "Product names", "label": "Fabrics", "type": "list", "default": FABRICS_DEFAULT,
		"help": "The fabric picked for each product. Add the ones you sell; product titles are built from these."},
	{"key": "products.title_pattern", "group": "Product names", "label": "Product title", "type": "pattern",
		"placeholders": ["fabric", "category", "design"], "default": "{fabric} {category}",
		"help": "Built from what is picked on each product: {fabric}, {category}, {design}. Example: Jamdani Saree."},
	{"key": "products.subtitle_pattern", "group": "Product names", "label": "Second line", "type": "pattern",
		"placeholders": ["fabric", "category", "design"], "default": "{design}",
		"help": "Shown under the title. Example: Mesi Khali."},
	{"key": "offline.catalog_refresh_hours", "group": "Offline", "label": "Refresh the phone's product copy every (hours)",
		"type": "int", "min": 1, "max": 72, "default": 12},
	{"key": "offline.lookup_timeout_seconds", "group": "Offline", "label": "Wait for the shop before using the phone's copy (seconds)",
		"type": "int", "min": 2, "max": 30, "default": 6},
	{"key": "offline.sold_memory_days", "group": "Offline", "label": "Remember pieces sold on a phone for (days)",
		"type": "int", "min": 1, "max": 14, "default": 3,
		"help": "A sold piece stays off that phone this long, even if an old product copy still lists it."},
]
_BY_KEY = {s["key"]: s for s in SCHEMA}


def _options(s: dict[str, Any]) -> list[str]:
	if s.get("options_from") == "Mode of Payment":
		return frappe.get_all("Mode of Payment", filters={"enabled": 1}, pluck="name", order_by="name asc")
	return list(s.get("options") or [])


def _stored() -> dict[str, Any]:
	try:
		# straight from the table, not the defaults cache: a just-saved change must be what the next read sees
		raw = frappe.db.get_value("DefaultValue", {"parent": "__default", "defkey": KEY}, "defvalue")
		v = json.loads(raw or "{}")
		return v if isinstance(v, dict) else {}
	except ValueError:
		return {}


def _clean(s: dict[str, Any], value: Any) -> Any:
	"""The value as saved, or ValueError with a reason a person can act on."""
	t, label = s["type"], s["label"]
	if t == "bool":
		if not isinstance(value, bool):
			raise ValueError(f"{label}: on or off.")
		return value
	if t == "int":
		if isinstance(value, bool) or not isinstance(value, (int, float)) or int(value) != value:
			raise ValueError(f"{label}: a whole number.")
		if not s.get("min", value) <= value <= s.get("max", value):
			raise ValueError(f"{label}: between {s['min']} and {s['max']}.")
		return int(value)
	if t == "choice":
		if value not in _options(s):
			raise ValueError(f"{label}: one of {', '.join(_options(s))}.")
		return value
	if t == "multi_order":
		if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
			raise ValueError(f"{label}: a list.")
		allowed, out = set(_options(s)), []
		for v in value:
			if v not in allowed:
				raise ValueError(f"{label}: '{v}' is not available (switched off or missing in ERPNext).")
			if v not in out:
				out.append(v)
		if not out:
			raise ValueError(f"{label}: choose at least one.")
		missing = [r for r in s.get("required", []) if r not in out]
		if missing:
			raise ValueError(f"{label}: {', '.join(missing)} must stay.")
		return out
	if t == "text":
		return str(value or "").strip()
	if t == "list":
		if not isinstance(value, list) or not all(isinstance(v, str) for v in value):
			raise ValueError(f"{label}: a list.")
		out, seen = [], set()
		for v in (" ".join(v.split()) for v in value):
			if len(v) > 40:
				raise ValueError(f"{label}: '{v[:20]}…' is too long (40 letters at most).")
			if v and v.lower() not in seen:
				seen.add(v.lower())
				out.append(v)
		return out
	if t == "pattern":
		import re
		text = " ".join(str(value or "").split())
		used = re.findall(r"\{(\w*)\}", text)
		bad = [u for u in used if u not in s["placeholders"]]
		if bad:
			raise ValueError(f"{label}: {{{bad[0]}}} is not known; use " + ", ".join("{" + p + "}" for p in s["placeholders"]) + ".")
		if not used:
			raise ValueError(f"{label}: needs at least one of " + ", ".join("{" + p + "}" for p in s["placeholders"]) + ".")
		if "{" in re.sub(r"\{\w*\}", "", text) or "}" in re.sub(r"\{\w*\}", "", text):
			raise ValueError(f"{label}: a {{ or }} is not closed.")
		return text
	raise ValueError(f"{label}: unknown setting type {t}.")


def config_values() -> dict[str, Any]:
	"""Every setting's value: saved, else default. A saved value that no longer fits (a payment mode switched off
	in ERPNext...) is cleaned the same way a save is; if it can't be, the default is used."""
	stored, out = _stored(), {}
	for s in SCHEMA:
		v = stored.get(s["key"], s["default"])
		try:
			out[s["key"]] = _clean(s, v)
		except ValueError:
			if s["type"] == "multi_order" and isinstance(v, list):  # drop what went missing, keep the rest
				left = [x for x in v if x in set(_options(s))]
				try:
					out[s["key"]] = _clean(s, left)
					continue
				except ValueError:
					pass
			out[s["key"]] = s["default"]
	return out


def _payment_accounts() -> dict[str, str]:
	"""Where each enabled payment mode's money goes (so the settings screen can show it before it's used)."""
	company = discover_company(None)
	out = {}
	for mop in frappe.get_all("Mode of Payment", filters={"enabled": 1}, pluck="name"):
		try:
			out[mop] = discover_payment_account(mop, company)
		except Exception:
			out[mop] = ""
	return out


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_app_config(**kwargs: Any) -> dict[str, Any]:
	"""Schema (with today's choices filled in from ERPNext) + values. The app caches the whole answer for offline."""
	with as_admin():
		schema = [{**s, "options": _options(s)} for s in SCHEMA]
		return respond({"success": True, "schema": schema, "values": config_values(),
			"payment_accounts": _payment_accounts(),
			# ERPNext's own type per mode: the till gives change and counts the drawer only for type "Cash"
			"payment_types": dict(frappe.get_all("Mode of Payment", filters={"enabled": 1}, fields=["name", "type"], as_list=True)),
			"updated": frappe.db.get_default(KEY + "_updated") or ""})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_app_config(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Change some settings: {values: {key: value}, by}. All or nothing; each refusal says why."""
	data = parse_payload(payload=payload, kwargs=kwargs)
	changes = data.get("values") or {}
	with as_admin():
		if not isinstance(changes, dict) or not changes:
			return respond({"success": False, "error": "Nothing to save."})
		stored, errors = _stored(), []
		for key, value in changes.items():
			s = _BY_KEY.get(key)
			if not s:
				errors.append(f"Unknown setting '{key}' (update the shop server?).")
				continue
			try:
				stored[key] = _clean(s, value)
			except ValueError as e:
				errors.append(str(e))
		if errors:
			return respond({"success": False, "error": " ".join(errors)})
		frappe.db.set_default(KEY, json.dumps(stored))
		frappe.db.set_default(KEY + "_updated", f"{now_datetime():%Y-%m-%d %H:%M} {str(data.get('by') or '').strip()}".strip())
		return respond({"success": True, "values": config_values()})  # POST: Frappe commits after the request

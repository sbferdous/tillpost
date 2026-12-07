# Copyright (c) 2026, Tillpost and contributors
"""Which supplier a piece came from, printed small on its tag (Owner, 14 Nov 2026: for returns and exchanges).

Each supplier gets a short code ("SOBUJ NAYON TEXTILE" → SNT, "Jaganeswar and co." → JAG), made once and kept
on the Supplier. A product remembers the supplier of its latest batch (Item.tillpost_supplier); the label prints
that code next to the SKU. Tags are printed per batch, so older tags keep their own code."""

import re
from typing import Any

import frappe

from tillpost.api.utils import as_admin, parse_payload, respond

_FILLER = {"and", "&", "co", "co.", "ltd", "ltd.", "the", "store", "shop"}


def _make_code(name: str) -> str:
	words = [w for w in re.split(r"[\s\-_/]+", name or "") if w and w.lower() not in _FILLER]
	letters = [re.sub(r"[^A-Za-z]", "", w) for w in words]
	letters = [w for w in letters if w]
	if len(letters) >= 2:
		code = "".join(w[0] for w in letters[:3])
	elif letters:
		code = letters[0][:3]
	else:
		code = "S"  # a name with no Latin letters (Bangla): a numbered code below
	return code.upper()


def supplier_code(supplier: str | None) -> str:
	"""The supplier's short code, made and saved the first time it's needed. Empty for no supplier."""
	if not supplier or not frappe.db.exists("Supplier", supplier):
		return ""
	code = frappe.db.get_value("Supplier", supplier, "tillpost_short_code")
	if code:
		return code
	base = _make_code(frappe.db.get_value("Supplier", supplier, "supplier_name") or supplier)
	code, n = base, 1
	while frappe.db.exists("Supplier", {"tillpost_short_code": code, "name": ["!=", supplier]}):
		n += 1
		code = f"{base[:2]}{n}"
	frappe.db.set_value("Supplier", supplier, "tillpost_short_code", code, update_modified=False)
	return code


def stamp_supplier(item_codes: list[str], supplier: str | None) -> None:
	"""These pieces came from this supplier (their latest batch)."""
	if not supplier:
		return
	for code in item_codes:
		if code and frappe.db.exists("Item", code):
			frappe.db.set_value("Item", code, "tillpost_supplier", supplier, update_modified=False)
	supplier_code(supplier)


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_supplier_choices(**kwargs: Any) -> dict[str, Any]:
	"""Suppliers for the phone's picker, most recently used first, each with its code."""
	with as_admin():
		names = frappe.get_all("Supplier", filters={"disabled": 0}, fields=["name", "supplier_name"], order_by="modified desc", limit=60)
		return respond({"success": True, "suppliers": [{"name": s.name, "label": s.supplier_name, "code": supplier_code(s.name)} for s in names]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_items_supplier(item_codes: Any = None, supplier: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""The phone saved pieces from this supplier (typed name: created if new). Returns the supplier's code."""
	from tillpost.api.purchases import _ensure_supplier

	data = parse_payload(payload=None, kwargs=kwargs)
	codes = item_codes if item_codes is not None else data.get("item_codes")
	if isinstance(codes, str):
		codes = frappe.parse_json(codes) if codes.strip().startswith("[") else [codes]
	name = str(supplier or data.get("supplier") or "").strip()[:140]
	if not name:
		return respond({"success": False, "error": "Supplier name is required."})
	with as_admin():
		sup = _ensure_supplier(name)
		stamp_supplier([str(c).strip() for c in codes or []], sup)
		frappe.db.commit()
		return respond({"success": True, "supplier": sup, "code": supplier_code(sup)})

# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Shared API utilities and helper functions for Tillpost."""

from contextlib import contextmanager
import json
from typing import Any
import frappe


def parse_payload(payload: Any = None, kwargs: dict | None = None) -> dict[str, Any]:
	"""Robust payload parser supporting raw dicts, JSON strings, kwargs, and form_dict."""
	if payload is not None:
		if isinstance(payload, str):
			try:
				return json.loads(payload)
			except Exception:
				return frappe.parse_json(payload)
		if isinstance(payload, dict):
			if "payload" in payload:
				inner = payload["payload"]
				if isinstance(inner, str):
					try:
						return json.loads(inner)
					except Exception:
						return frappe.parse_json(inner)
				if isinstance(inner, dict):
					return inner
			return payload

	if kwargs:
		data = dict(kwargs)
		for k, v in list(data.items()):
			if isinstance(v, str) and (v.startswith("{") or v.startswith("[")):
				try:
					data[k] = json.loads(v)
				except Exception:
					pass
		return data

	if hasattr(frappe, "request") and frappe.request:
		try:
			raw = frappe.request.get_data(as_text=True)
			if raw:
				parsed = json.loads(raw)
				if isinstance(parsed, dict):
					return parsed
		except Exception:
			pass

	if hasattr(frappe, "form_dict") and frappe.form_dict:
		form_data = dict(frappe.form_dict)
		form_data.pop("cmd", None)
		for k, v in list(form_data.items()):
			if isinstance(v, str) and (v.startswith("{") or v.startswith("[")):
				try:
					form_data[k] = json.loads(v)
				except Exception:
					pass
		return form_data

	return {}


@contextmanager
def as_admin():
	"""Context manager elevating guest requests to Administrator safely."""
	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")
	try:
		yield
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


def respond(res: dict[str, Any]) -> dict[str, Any]:
	"""Ensure response is returned and local response is updated."""
	if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
		frappe.local.response.update(res)
	return res


def code_stem(name: str | None, length: int = 8) -> str:
	"""ASCII stem for item codes / SKU prefixes. Names with no Latin letters or digits (e.g. Bengali)
	get a stable hash stem instead of an empty prefix like "FER--RED-M"."""
	import hashlib

	stem = "".join(c for c in (name or "").upper() if c.isascii() and c.isalnum())[:length]
	return stem or "X" + hashlib.md5((name or "").encode()).hexdigest()[:5].upper()


def ensure_return_after_original(ret_doc: Any, orig_doc: Any, buffer_seconds: int = 10) -> None:
	"""Post a return at least `buffer_seconds` after its original invoice.

	ERPNext rejects returns timed before the original ("Posting timestamp must be after ...").
	make_return_doc copies the original's posting time, and POS/offline-synced originals can carry a
	client clock ahead of the server, so pin the return to max(now, original + buffer)."""
	from frappe.utils import add_to_date, get_datetime, now_datetime

	original = get_datetime(f"{orig_doc.posting_date} {orig_doc.posting_time}")
	target = max(now_datetime(), add_to_date(original, seconds=buffer_seconds))
	ret_doc.set_posting_time = 1
	ret_doc.posting_date = target.date()
	ret_doc.posting_time = target.strftime("%H:%M:%S")


def prorate_return_discount(ret_doc: Any, orig_doc: Any) -> None:
	"""Give a return its share of a fixed whole-cart discount. make_return_doc copies the full discount, so
	returning one piece of a discounted cart refunded too little (1,200 + 1,200 + 900 with 300 off: one 1,200
	piece back refunded 900, not 1,091). A percentage discount already scales with the returned pieces."""
	from frappe.utils import flt

	import frappe

	total, discount = flt(orig_doc.total), flt(orig_doc.discount_amount)
	if flt(orig_doc.additional_discount_percentage) or not discount or total <= 0:
		return
	# Whole taka, counted over all returns of this sale, so everything returned = exactly what was paid.
	before = frappe.get_all("Sales Invoice", filters={"return_against": orig_doc.name, "is_return": 1, "docstatus": 1}, fields=["total", "discount_amount"])
	gross_before = sum(abs(flt(r.total)) for r in before)
	discount_before = sum(abs(flt(r.discount_amount)) for r in before)
	gross = gross_before + sum(abs(flt(i.qty) * flt(i.rate)) for i in ret_doc.items)
	share = round(discount * min(gross, total) / total) - discount_before
	ret_doc.discount_amount = -max(0.0, flt(share))


def refund_split(orig_doc: Any, amount: float) -> list[tuple[str, float]]:
	"""Refund goes back the way the customer paid: each mode up to what it took in (cash net of change) less
	earlier refunds. Whatever is left (a credit sale) is not paid out; it lowers the customer's dues."""
	from frappe.utils import flt

	room: dict[str, float] = {}
	for p in orig_doc.payments:
		room[p.mode_of_payment] = room.get(p.mode_of_payment, 0.0) + flt(p.amount)
	change = flt(orig_doc.change_amount)
	if change:
		cash = next((m for m in room if m == "Cash" or frappe.db.get_value("Mode of Payment", m, "type") == "Cash"), None)
		if cash:
			room[cash] -= change
	for r in frappe.db.sql(
		"""SELECT p.mode_of_payment AS mode, SUM(-p.amount) AS amt FROM `tabSales Invoice Payment` p
		JOIN `tabSales Invoice` si ON p.parent = si.name
		WHERE si.docstatus = 1 AND si.is_return = 1 AND si.return_against = %s GROUP BY p.mode_of_payment""",
		orig_doc.name, as_dict=True,
	):
		if r.mode in room:
			room[r.mode] -= flt(r.amt)
	out, left = [], flt(amount, 2)
	for mode, avail in room.items():
		take = flt(min(max(avail, 0.0), left), 2)
		if take > 0:
			out.append((mode, take))
			left -= take
	return out


def count_records(doctype: str, filters: Any = None, or_filters: Any = None) -> int:
	"""Count records supporting both standard filters and or_filters."""
	if or_filters:
		return len(frappe.get_all(doctype, filters=filters, or_filters=or_filters, pluck="name"))
	return frappe.db.count(doctype, filters=filters)


def stored_attribute_value(attribute: str, value: str | None) -> str:
	"""The value as the shop already saved it ("Red" for a typed "red "). The lookup ignores case, but ERPNext
	rejects a variant whose value differs only in case, which failed whole allocations from the PC."""
	value = (value or "").strip()
	if not value:
		return value
	return frappe.db.get_value("Item Attribute Value", {"parent": attribute, "attribute_value": value}, "attribute_value") or value

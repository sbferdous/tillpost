# Copyright (c) 2026, Tillpost and contributors
"""VAT per product, added on top of the selling price: a ৳1,000 item with 15% VAT costs ৳1,150. The VAT is booked
to the VAT account and shown on the receipt and the price label. Built on ERPNext Item Tax Templates + one VAT tax row."""

import json
from typing import Any

import frappe
from frappe.utils import flt

from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.setup.discovery import discover_company

VAT_RATES = (0.0, 5.0, 7.5, 10.0, 15.0)


def _abbr(company: str) -> str:
	return frappe.db.get_value("Company", company, "abbr") or "DS"


def vat_account(company: str) -> str:
	"""The VAT payable account; created under Duties and Taxes the first time."""
	acc = frappe.db.get_value("Account", {"company": company, "account_name": "VAT", "is_group": 0})
	if acc:
		return acc
	parent = frappe.db.get_value("Account", {"company": company, "account_name": "Duties and Taxes", "is_group": 1}) \
		or frappe.db.get_value("Account", {"company": company, "root_type": "Liability", "is_group": 1, "parent_account": ["is", "set"]})
	return frappe.get_doc({
		"doctype": "Account", "account_name": "VAT", "parent_account": parent, "company": company,
		"account_type": "Tax", "is_group": 0,
	}).insert(ignore_permissions=True).name


def _label(rate: float) -> str:
	return f"VAT {rate:g}%"


def vat_template(rate: float, company: str) -> str:
	name = frappe.db.get_value("Item Tax Template", {"title": _label(rate), "company": company})
	if name:
		return name
	return frappe.get_doc({
		"doctype": "Item Tax Template", "title": _label(rate), "company": company,
		"taxes": [{"tax_type": vat_account(company), "tax_rate": rate}],
	}).insert(ignore_permissions=True).name


def item_vat_rates(item_codes: list[str]) -> dict[str, float]:
	"""{item_code: VAT %} for items that have VAT."""
	if not item_codes:
		return {}
	rows = frappe.db.sql(
		"""select it.parent, itt.title from `tabItem Tax` it
		join `tabItem Tax Template` itt on itt.name = it.item_tax_template
		where it.parenttype = 'Item' and it.parent in %s and itt.title like 'VAT %%'""",
		(tuple(item_codes),),
	)
	out = {}
	for parent, title in rows:
		try:
			out[parent] = flt(title.removeprefix("VAT ").rstrip("%"))
		except ValueError:
			pass
	return out


def set_item_vat(item_code: str, rate: float) -> int:
	"""Set VAT on a product and, if it has sizes/colours, the whole family. Returns how many items changed.
	Writes the Item Tax rows directly: re-saving a template makes ERPNext re-copy its settings onto stocked variants."""
	company = discover_company()
	head = frappe.db.get_value("Item", item_code, "variant_of") or item_code
	members = [head] + frappe.get_all("Item", filters={"variant_of": head}, pluck="name")
	tpl = vat_template(rate, company) if rate > 0 else None
	for m in members:
		frappe.db.delete("Item Tax", {"parent": m, "parenttype": "Item"})
		if tpl:
			frappe.get_doc({
				"doctype": "Item Tax", "parent": m, "parenttype": "Item", "parentfield": "taxes",
				"idx": 1, "item_tax_template": tpl,
			}).db_insert()
	return len(members)


def apply_vat(invoice: Any) -> None:
	"""Before totals: give each sold item its VAT rate and add one VAT row; items without VAT get 0%."""
	codes = [r.item_code for r in invoice.items]
	rates = item_vat_rates(codes)
	if not any(rates.get(c) for c in codes):
		return
	company = invoice.company
	acc = vat_account(company)
	for r in invoice.items:
		rate = rates.get(r.item_code, 0.0)
		r.item_tax_template = vat_template(rate, company) if rate else None
		r.item_tax_rate = json.dumps({acc: rate})
	if not any(t.account_head == acc for t in invoice.get("taxes") or []):
		invoice.append("taxes", {
			"charge_type": "On Net Total", "account_head": acc, "description": "VAT",
			"rate": 0, "included_in_print_rate": 0,
			"cost_center": invoice.items[0].cost_center if invoice.items else None,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_product_vat(item_code: str | None = None, vat_rate: float | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Choose a product's VAT (0, 5, 7.5, 10 or 15 %); applies to all its sizes and colours."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	rate = flt(vat_rate if vat_rate is not None else data.get("vat_rate"))
	if rate not in VAT_RATES:
		return respond({"success": False, "error": "VAT must be 0, 5, 7.5, 10 or 15%."})
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": "Product not found."})
		n = set_item_vat(code, rate)
		frappe.db.commit()
		return respond({"success": True, "items": n, "message": f"VAT {rate:g}% set on {n} item(s)." if rate else f"VAT removed from {n} item(s)."})

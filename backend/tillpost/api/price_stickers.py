# Copyright (c) 2026, Tillpost and contributors
"""Price stickers (owner, 3 Dec 2026): undergarments and anything that doesn't need a sticker per piece carry one
universal sticker for its price ("৳ 350", barcode P350). Scanning it lists every price-sticker product at that price
that is in stock, and the cashier taps the one the customer took: the packet picker the counter already has.

A family is switched with Item.tillpost_price_sticker (on the template, or the product itself). No pieces are made
for these products, so nothing is tracked per piece: stock still goes down with each sale.
"""

from __future__ import annotations

import re
from typing import Any

import frappe
from frappe.utils import cint, flt

from tillpost.api.utils import as_admin, parse_payload, respond

_CODE = re.compile(r"^P(\d{1,7})$", re.IGNORECASE)


def price_code(price: float) -> str:
	return f"P{int(round(flt(price)))}"


def parse_code(code: str) -> int | None:
	m = _CODE.match((code or "").strip())
	return int(m[1]) if m else None


def flagged_heads() -> set[str]:
	return set(frappe.get_all("Item", filters={"tillpost_price_sticker": 1}, pluck="name"))


def flagged(codes: list[str]) -> dict[str, bool]:
	"""item_code -> its family is on price stickers."""
	heads = flagged_heads()
	if not codes or not heads:
		return {c: False for c in codes}
	parent = dict(frappe.get_all("Item", filters={"name": ["in", codes]}, fields=["name", "variant_of"], as_list=True))
	return {c: (c in heads or (parent.get(c) or "") in heads) for c in codes}


def _sellable_at(price: int | None = None) -> list[dict[str, Any]]:
	"""Price-sticker products that can be sold (not a template, not off), with price and stock."""
	from tillpost.setup.discovery import discover_price_list

	heads = flagged_heads()
	if not heads:
		return []
	items = frappe.get_all("Item", filters={"disabled": 0, "has_variants": 0}, or_filters={"name": ["in", list(heads)], "variant_of": ["in", list(heads)]},
		fields=["name", "item_name"], limit_page_length=0)
	codes = [i.name for i in items]
	if not codes:
		return []
	prices = {r.item_code: flt(r.price_list_rate) for r in frappe.get_all("Item Price",
		filters={"item_code": ["in", codes], "price_list": discover_price_list(), "selling": 1}, fields=["item_code", "price_list_rate"])}
	stock: dict[str, float] = {}
	for b in frappe.get_all("Bin", filters={"item_code": ["in", codes]}, fields=["item_code", "actual_qty", "reserved_qty"]):
		stock[b.item_code] = stock.get(b.item_code, 0.0) + flt(b.actual_qty) - flt(b.reserved_qty)
	out = [{"item_code": i.name, "item_name": i.item_name, "price": prices.get(i.name, 0.0), "stock": stock.get(i.name, 0.0)} for i in items]
	return [r for r in out if price is None or int(round(r["price"])) == price]


def scanned(code: str) -> dict[str, Any] | None:
	"""What a price sticker opens at the counter (the packet shape: item_code, item_name, pieces[...]); None if the code
	is not a price sticker."""
	price = parse_code(code)
	if price is None:
		return None
	from tillpost.api.product_titles import titles_for

	rows = [r for r in _sellable_at(price) if r["stock"] > 0]
	titles = titles_for([r["item_code"] for r in rows])
	attrs: dict[str, dict[str, str]] = {}
	for a in frappe.get_all("Item Variant Attribute", filters={"parent": ["in", [r["item_code"] for r in rows] or ["__none__"]]},
			fields=["parent", "attribute", "attribute_value"]):
		attrs.setdefault(a.parent, {})[a.attribute] = a.attribute_value or ""
	pieces = []
	for r in sorted(rows, key=lambda r: r["item_name"]):
		a, t = attrs.get(r["item_code"], {}), titles.get(r["item_code"], {})
		pieces.append({
			"item_code": r["item_code"], "item_name": t.get("title") or r["item_name"],
			# different products share one price sticker: the picker shows each one's name (title · second line)
			"type": " · ".join(x for x in (t.get("title") or r["item_name"].split(" - ")[0], t.get("subtitle")) if x),
			"size": "" if a.get("Size") in (None, "Free Size") else a["Size"],
			"colour": "" if a.get("Colour") in (None, "Standard") else a["Colour"],
			"stock": r["stock"], "price": r["price"],
		})
	return {"item_code": price_code(price), "item_name": f"Price sticker ৳{price:,}", "price_sticker": True, "pieces": pieces}


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_price_sticker_prices(**kwargs: Any) -> dict[str, Any]:
	"""Every price used by price-sticker products: how many products and pieces in stock at each (for printing)."""
	with as_admin():
		by: dict[int, dict[str, Any]] = {}
		for r in _sellable_at():
			p = int(round(r["price"]))
			if p <= 0:
				continue
			row = by.setdefault(p, {"price": p, "code": price_code(p), "products": 0, "in_stock": 0.0})
			row["products"] += 1
			row["in_stock"] += max(0.0, r["stock"])
		return respond({"success": True, "prices": [by[p] for p in sorted(by)]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_price_sticker(item_code: str | None = None, on: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Switch a product family (a size/colour's code switches its family) to price stickers, or back to one per piece."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	value = 1 if str(on if on is not None else data.get("on")).lower() in ("1", "true") else 0
	with as_admin():
		if not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"'{code}' is not a product."})
		head = frappe.db.get_value("Item", code, "variant_of") or code
		frappe.db.set_value("Item", head, "tillpost_price_sticker", value)
		return respond({"success": True, "item_code": head, "price_sticker": bool(value)})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def price_sticker_bytes(price: Any = None, qty: Any = None, size: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Printer bytes for `qty` price stickers of one price, in the print-job shape the apps already send (no job: no
	pieces are made, nothing to confirm)."""
	from tillpost.thermal import norm_size, parse_size, price_sticker_image, size_error, size_gap, tspl_sticker, _b64

	data = parse_payload(payload=None, kwargs=kwargs)
	p = cint(price if price is not None else data.get("price"))
	n = max(1, min(200, cint(qty if qty is not None else data.get("qty")) or 1))
	if p <= 0:
		return respond({"success": False, "error": "Give the price for the sticker."})
	size = norm_size(size or data.get("size") or "38x25")
	if not size:
		return respond({"success": False, "error": size_error()})
	w, h = parse_size(size)
	blob = tspl_sticker(price_sticker_image(p, size), w, h, n, size_gap(size))
	code = price_code(p)
	return respond({"success": True, "job": None, "size": size, "count": n, "parts": [{
		"item_code": code, "name": f"Price sticker ৳{p:,}", "short": f"৳{p:,}", "details": "price sticker", "qty": n,
		"piece_nos": [], "data": _b64(blob), "barcode": code}]})

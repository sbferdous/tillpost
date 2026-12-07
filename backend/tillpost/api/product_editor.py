# Copyright (c) 2026, Tillpost and contributors
"""Fix a product in one place (owner, 19 Nov 2026): while labelling, a whole product was found saved as "Standard"
when it is "Luxury", and nothing could correct a size/colour/quality. This edits a product family as the shop sees it:
the whole product (name, category, sticker name, brand, VAT, description) and every size/colour/quality piece (its
attributes, prices, active).

Item codes never change: stock, sales, memos and barcodes hang on them. Attributes and names are written directly
(the way fix_product_family does): saving a variant through ERPNext re-validates it against its template and refuses
changes on pieces that already have stock. So the checks ERPNext would make are made here: no two pieces of a product
may share a size + colour + quality, and a size must belong to the category's size list.
"""

from typing import Any

import frappe
from frappe.utils import flt, now_datetime

from tillpost.api.utils import as_admin, parse_payload, respond

ATTRS = ("Colour", "Size", "Quality")  # the order the shop names pieces: "Name - Colour - Size - Quality"


def _members(code: str) -> tuple[str, bool, list[str]]:
	"""(head, is_family, the pieces to edit): a template's variants, or the product itself when it has none."""
	item = frappe.db.get_value("Item", code, ["variant_of", "has_variants"], as_dict=True)
	head = item.variant_of or code
	if item.variant_of or item.has_variants:
		return head, True, frappe.get_all("Item", filters={"variant_of": head}, pluck="name", order_by="name asc")
	return head, False, [code]


def _attrs_of(codes: list[str]) -> dict[str, dict[str, str]]:
	out: dict[str, dict[str, str]] = {c: {} for c in codes}
	if codes:
		for r in frappe.get_all("Item Variant Attribute", filters={"parent": ["in", codes]}, fields=["parent", "attribute", "attribute_value"]):
			out[r.parent][r.attribute] = r.attribute_value
	return out


def _price(code: str, buying: bool) -> float:
	from tillpost.setup.discovery import discover_buying_price_list, discover_price_list

	pl = discover_buying_price_list() if buying else discover_price_list()
	return flt(frappe.db.get_value("Item Price", {"item_code": code, "price_list": pl}, "price_list_rate")) if pl else 0.0


def _set_price(code: str, rate: float, buying: bool) -> None:
	from tillpost.setup.discovery import discover_buying_price_list, discover_price_list

	pl = discover_buying_price_list() if buying else discover_price_list()
	if not pl:
		return
	name = frappe.db.get_value("Item Price", {"item_code": code, "price_list": pl}, "name")
	if name:
		frappe.db.set_value("Item Price", name, "price_list_rate", flt(rate, 2))
	elif flt(rate) > 0:
		frappe.get_doc({"doctype": "Item Price", "item_code": code, "price_list": pl, "price_list_rate": flt(rate, 2), "currency": "BDT"}).insert(ignore_permissions=True)


def _options() -> dict[str, list[str]]:
	return {a: frappe.get_all("Item Attribute Value", filters={"parent": a}, pluck="attribute_value", order_by="idx asc") for a in ATTRS}


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_product_editor(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""A product family for the fix editor: the whole-product fields and one row per size/colour/quality piece."""
	code = str(item_code or parse_payload(payload=None, kwargs=kwargs).get("item_code") or "").strip()
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": "Product not found."})
		from tillpost.api.pieces import candidate_rows
		from tillpost.thermal import default_tag_name
		from tillpost.api.size_profiles import get_sizes_for_category
		from tillpost.api.vat import item_vat_rates

		head, is_family, codes = _members(code)
		h = frappe.db.get_value("Item", head, ["item_name", "item_group", "brand", "description", "tillpost_tag_name"], as_dict=True)
		attrs = _attrs_of(codes)
		rows = {r["item_code"]: r for r in candidate_rows(codes)}
		variants = []
		for c in codes:
			r = rows.get(c)
			if not r:
				continue
			a = attrs[c]
			variants.append({
				"item_code": c, "item_name": r["item_name"], "colour": a.get("Colour", ""), "size": a.get("Size", ""), "quality": a.get("Quality", ""),
				"selling_price": _price(c, False), "buying_price": _price(c, True), "is_disabled": bool(frappe.db.get_value("Item", c, "disabled")),
				"stock": r["stock"], "barcode": r["barcode"], "pieces": r["pieces"],
			})
		return respond({
			"success": True, "is_family": is_family,
			"family": {"item_code": head, "item_name": h.item_name, "item_group": h.item_group, "brand": h.brand or "", "description": h.description or "",
				"vat_rate": item_vat_rates([head]).get(head, 0.0), "short": h.tillpost_tag_name or "", "short_guess": default_tag_name(head, h.item_name)},
			"variants": variants, "options": _options(),
			"sizes_allowed": [s.get("value") for s in get_sizes_for_category(h.item_group)] if h.item_group else [],
		})


def _swap_segment(name: str, old: str, new: str) -> str:
	"""'Base - White - Free Size - Standard': change the piece's old value to the new one (only a whole ' - ' part)."""
	parts = name.split(" - ")
	for i in range(1, len(parts)):  # never the product name itself
		if parts[i].strip().lower() == (old or "").strip().lower() and old:
			parts[i] = new
			return " - ".join(parts)
	return name


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_product_editor(item_code: str | None = None, family: Any = None, variants: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Apply the fixes. family: {item_name, item_group, brand, description, vat_rate, short}; variants: [{item_code, colour,
	size, quality, selling_price, buying_price, barcode, is_disabled}]: only what is sent changes. All or nothing."""
	import json

	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	fam = family if family is not None else data.get("family") or {}
	rows = variants if variants is not None else data.get("variants") or []
	fam = json.loads(fam) if isinstance(fam, str) else fam
	rows = json.loads(rows) if isinstance(rows, str) else rows
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": "Product not found."})
		from tillpost.api.listing import _attr_value
		from tillpost.api.size_profiles import canonicalize_size, ensure_size_attribute_value_in_db, validate_size_for_category
		from tillpost.api.vat import VAT_RATES, item_vat_rates, set_item_vat

		head, is_family, codes = _members(code)
		members = codes + ([head] if is_family else [])
		cur_group = frappe.db.get_value("Item", head, "item_group")
		new_group = str(fam.get("item_group") or "").strip() or cur_group
		current = _attrs_of(codes)
		desired = {c: dict(a) for c, a in current.items()}
		by_code = {}
		for r in rows:
			c = str(r.get("item_code") or "").strip()
			if c not in codes:
				return respond({"success": False, "error": f"'{c}' is not a piece of this product."})
			by_code[c] = r

		# ---- the checks (nothing is written yet)
		for c, r in by_code.items():
			for attr, key in (("Colour", "colour"), ("Size", "size"), ("Quality", "quality")):
				if key not in r or r[key] is None:
					continue
				v = str(r[key]).strip()
				if attr == "Size" and v:
					v = canonicalize_size(v) or v
					ok, err = validate_size_for_category(new_group, v)
					if not ok and v != current[c].get("Size"):
						return respond({"success": False, "error": err or f"Size '{v}' does not belong to {new_group}."})
				desired[c][attr] = v
		seen: dict[tuple, str] = {}
		for c in codes:
			key = tuple((desired[c].get(a) or "").strip().lower() for a in ATTRS)
			if any(key) and key in seen:
				nm = lambda x: frappe.db.get_value("Item", x, "item_name")
				return respond({"success": False, "error": f"'{nm(c)}' and '{nm(seen[key])}' would be the same piece ({' · '.join(v for v in (desired[c].get(a) for a in ATTRS) if v)}). Change one of them, or deactivate the extra one."})
			seen[key] = c
		for c, r in by_code.items():
			bc = str(r.get("barcode") or "").strip()
			owner = frappe.db.get_value("Item Barcode", {"barcode": bc}, "parent") if bc else None
			if owner and owner != c:
				return respond({"success": False, "error": f"Barcode '{bc}' already belongs to {frappe.db.get_value('Item', owner, 'item_name')} ({owner})."})
		vat = fam.get("vat_rate")
		if vat is not None and flt(vat) not in VAT_RATES:
			return respond({"success": False, "error": f"VAT must be one of {', '.join(f'{v:g}%' for v in VAT_RATES)}."})

		# ---- apply, all or nothing
		sp = "save_product_editor"
		frappe.db.savepoint(sp)
		try:
			touched: dict[str, list[str]] = {}  # item -> what changed (for the audit note and the sticker reprint)
			names_changed: list[dict[str, str]] = []

			def note(c: str, text: str) -> None:
				touched.setdefault(c, []).append(text)

			for c in codes:
				for attr in ATTRS:
					old, new = current[c].get(attr, ""), desired[c].get(attr, "")
					if old == new:
						continue
					if attr == "Size":
						ensure_size_attribute_value_in_db(new)
					else:
						new = _attr_value(attr, new, "")
					desired[c][attr] = new
					row = frappe.db.get_value("Item Variant Attribute", {"parent": c, "attribute": attr}, "name")
					if row:
						frappe.db.set_value("Item Variant Attribute", row, "attribute_value", new)
					elif new:
						frappe.get_doc({"doctype": "Item Variant Attribute", "parent": c, "parenttype": "Item", "parentfield": "attributes", "attribute": attr, "attribute_value": new}).insert(ignore_permissions=True)
					cur = frappe.db.get_value("Item", c, "item_name") or ""
					swapped = _swap_segment(cur, old, new)
					if swapped != cur:
						frappe.db.set_value("Item", c, "item_name", swapped)
						names_changed.append({"item_code": c, "old": cur, "new": swapped})
					note(c, f"{attr}: {old or '—'} → {new or '—'}")

			# whole-product fields
			old_name = frappe.db.get_value("Item", head, "item_name") or ""
			new_name = str(fam.get("item_name") or "").strip()[:140]
			if new_group and new_group != cur_group:
				if not frappe.db.exists("Item Group", new_group):
					frappe.get_doc({"doctype": "Item Group", "item_group_name": new_group, "parent_item_group": "All Item Groups", "is_group": 0}).insert(ignore_permissions=True)
				for m in members:
					frappe.db.set_value("Item", m, "item_group", new_group)
					note(m, f"Category: {cur_group} → {new_group}")
			if new_name and new_name != old_name:
				for m in members:
					cur = frappe.db.get_value("Item", m, "item_name") or ""
					nn = new_name if m == head else (new_name + cur[len(old_name):] if cur.startswith(old_name) else cur)
					if nn != cur:
						frappe.db.set_value("Item", m, "item_name", nn)
						names_changed.append({"item_code": m, "old": cur, "new": nn})
						note(m, f"Name: {cur} → {nn}")
			for key, field in (("description", "description"), ("brand", "brand")):
				if key in fam and fam[key] is not None:
					val = str(fam[key]).strip()
					if key == "brand" and val and not frappe.db.exists("Brand", val):
						frappe.get_doc({"doctype": "Brand", "brand": val}).insert(ignore_permissions=True)
					if (frappe.db.get_value("Item", head, field) or "") != val:
						for m in members:
							frappe.db.set_value("Item", m, field, val)
			if "short" in fam and fam["short"] is not None:
				val = str(fam["short"]).strip()[:60]
				if (frappe.db.get_value("Item", head, "tillpost_tag_name") or "") != val:
					frappe.db.set_value("Item", head, "tillpost_tag_name", val)
					for m in codes:
						note(m, f"Sticker name: {val or 'guess'}")
			if vat is not None:
				was = item_vat_rates([head]).get(head, 0.0)
				if flt(vat) != was:
					set_item_vat(head, flt(vat))
					for m in codes:
						note(m, f"VAT: {was:g}% → {flt(vat):g}%")  # the sticker's price includes VAT

			# each piece: prices, active
			for c, r in by_code.items():
				if r.get("selling_price") is not None and flt(r["selling_price"]) != _price(c, False):
					note(c, f"Selling price: {_price(c, False):g} → {flt(r['selling_price']):g}")
					_set_price(c, flt(r["selling_price"]), False)
				if r.get("buying_price") is not None and flt(r["buying_price"]) != _price(c, True):
					_set_price(c, flt(r["buying_price"]), True)
				bc = str(r.get("barcode") or "").strip()
				old_bc = frappe.db.get_value("Item Barcode", {"parent": c}, "barcode", order_by="idx asc") or ""
				if bc and bc != old_bc:  # a fix replaces the barcode (older stickers with the old one stop scanning)
					frappe.db.sql("DELETE FROM `tabItem Barcode` WHERE parent = %s", c)
					frappe.get_doc({"doctype": "Item Barcode", "parent": c, "parenttype": "Item", "parentfield": "barcodes", "barcode": bc}).insert(ignore_permissions=True)
					note(c, f"Barcode: {old_bc or '—'} → {bc}")
				if r.get("is_disabled") is not None and bool(frappe.db.get_value("Item", c, "disabled")) != bool(r["is_disabled"]):
					frappe.db.set_value("Item", c, "disabled", 1 if r["is_disabled"] else 0)
					note(c, "Deactivated" if r["is_disabled"] else "Activated")

			for c, notes in touched.items():  # a line in each product's history: who fixed what
				frappe.get_doc({"doctype": "Comment", "comment_type": "Info", "reference_doctype": "Item", "reference_name": c,
					"content": f"Fixed {now_datetime():%d %b %Y %H:%M}: " + "; ".join(notes)}).insert(ignore_permissions=True)
		except Exception as e:
			frappe.db.rollback(save_point=sp)
			return respond({"success": False, "error": f"Nothing was changed: {e}"})
		frappe.db.commit()

		# stickers already printed carry the old text: which ones to print again (same numbers)
		changed_items = [c for c, n in touched.items() if any(not t.startswith("Deactivated") and not t.startswith("Activated") for t in n)]
		pieces = frappe.get_all("Tillpost Piece", filters={"item_code": ["in", changed_items or ["__none__"]], "status": ["in", ["In stock", "Not printed"]]}, pluck="name", order_by="name asc", limit=500)
		return respond({
			"success": True, "changed_items": len(touched), "names": names_changed,
			"reprint": {"count": len(pieces), "piece_nos": pieces},
			"message": f"Fixed {len(touched)} piece(s)." if touched else "Nothing to change.",
		})


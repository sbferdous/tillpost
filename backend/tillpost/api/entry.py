# Copyright (c) 2026, Tillpost and contributors
"""Shop re-entry (owner, 5 Dec 2026): every product entered once, the strict way, from the phone.

A product is one family (an ERPNext template) inside a type (a leaf Item Group, e.g. Pants > Plazo Jeans), named by
the title rule: "{fabric} {type}" and the design on the second line. Its pieces are colour x size variants. Entering
the same design name (with the same type + fabric + supplier) again adds pieces to that family instead of making a
second product; without a design name every save is a new product.
Only the selling price is required (owner, 5 Dec 2026: "if we skip anything we have our reason"). No type = the top
of the tree; no colour = Standard; no size = Free Size; no pieces counted = the product with 0 in stock.
"""

from __future__ import annotations

import json
import os
from typing import Any

import frappe
from frappe.utils import cint, flt

from tillpost.api.utils import as_admin, code_stem, parse_payload, respond

ATTRS = ("Size", "Colour", "Quality")


def _family(group: str, fabric: str, design: str, supplier: str) -> str | None:
	for r in frappe.get_all("Item", filters={"has_variants": 1, "disabled": 0, "item_group": group},
			fields=["name", "tillpost_fabric", "tillpost_design", "tillpost_supplier"], order_by="creation asc"):
		if ((r.tillpost_fabric or "").lower(), (r.tillpost_design or "").lower(), r.tillpost_supplier or "") == (fabric.lower(), design.lower(), supplier):
			return r.name
	return None


def _piece(family: str, want: dict[str, str]) -> str | None:
	"""The family's piece with exactly these size/colour/quality, if it has one."""
	have: dict[str, dict[str, str]] = {}
	for r in frappe.get_all("Item Variant Attribute", filters={"parent": ["in", frappe.get_all("Item", filters={"variant_of": family}, pluck="name") or ["__none__"]]},
			fields=["parent", "attribute", "attribute_value"]):
		have.setdefault(r.parent, {})[r.attribute] = (r.attribute_value or "").lower()
	low = {k: v.lower() for k, v in want.items()}
	return next((c for c, a in have.items() if all(a.get(k, "") == low[k] for k in ATTRS)), None)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def add_product(**kwargs: Any) -> dict[str, Any]:
	"""item_group, fabric, design, supplier, buying_price, selling_price, quality, entry_id (same id = stock added once),
	pieces: [{colour, size, qty}]. -> {item_code (the family), title, pieces: [{item_code, qty, new}], labels: [...]}"""
	from tillpost.api.app_config import config_values
	from tillpost.api.listing import _attr_value
	from tillpost.api.product_editor import _set_price
	from tillpost.api.product_titles import titles_for
	from tillpost.api.products import next_free_barcode
	from tillpost.api.purchases import _ensure_supplier
	from tillpost.api.size_profiles import canonicalize_size, ensure_size_attribute_value_in_db
	from tillpost.api.stock import create_stock_entry
	from tillpost.api.supplier_tag import stamp_supplier

	d = parse_payload(payload=None, kwargs=kwargs)
	group = str(d.get("item_group") or "").strip()
	fabric_in = " ".join(str(d.get("fabric") or "").split())
	design = " ".join(str(d.get("design") or "").split())[:80]
	sup_in = str(d.get("supplier") or "").strip()[:140]
	buy, sell = flt(d.get("buying_price"), 2), flt(d.get("selling_price"), 2)
	quality = str(d.get("quality") or "").strip() or "Standard"
	entry_id = str(d.get("entry_id") or "").strip()[:40]
	rows = d.get("pieces") or []
	rows = json.loads(rows) if isinstance(rows, str) else rows

	with as_admin():
		# ---- the checks: one sentence each, nothing written yet
		if sell <= 0:
			return respond({"success": False, "error": "Type the selling price."})
		if group and not frappe.db.exists("Item Group", group):
			return respond({"success": False, "error": f"Category '{group}' does not exist."})
		group = group or "All Item Groups"
		fabric = ""
		if fabric_in:
			fabric = {f.lower(): f for f in config_values()["products.fabrics"]}.get(fabric_in.lower()) or ""
			if not fabric:
				return respond({"success": False, "error": f"'{fabric_in}' is not in the fabric list."})
		pieces: list[dict[str, Any]] = []
		for r in rows if isinstance(rows, list) else []:
			qty = max(0, cint(r.get("qty")))
			colour = " ".join(str(r.get("colour") or "").split()) or "Standard"
			size = canonicalize_size(str(r.get("size") or "").strip() or "Free Size") or "Free Size"
			pieces.append({"Size": size, "Colour": colour, "Quality": quality, "qty": qty})
		counted = [p for p in pieces if p["qty"] > 0]
		# nothing counted: the product itself, with 0 in stock (its first colour/size, or Standard / Free Size)
		pieces = counted or [pieces[0] if pieces else {"Size": "Free Size", "Colour": "Standard", "Quality": quality, "qty": 0}]
		if len({(p["Size"].lower(), p["Colour"].lower()) for p in pieces}) != len(pieces):
			return respond({"success": False, "error": "The same colour and size is counted twice."})

		# ---- write, all or nothing (the stock entry commits; everything before it rolls back with it on failure)
		sp = "entry_add_product"
		frappe.db.savepoint(sp)
		try:
			supplier = _ensure_supplier(sup_in) if sup_in else ""
			# joins an existing product only by its design name (+ type, fabric, supplier): with no design, two saves
			# can be different garments, and joining would move stock and prices onto the wrong one
			fam = _family(group, fabric, design, supplier) if design else None
			if not fam:
				name = " ".join(x for x in (fabric, "" if group == "All Item Groups" else group, design) if x) or "New product"
				base = fam = f"TMPL-{code_stem(name)}"
				n = 2
				while frappe.db.exists("Item", fam):
					fam, n = f"{base}-{n}", n + 1
				frappe.get_doc({"doctype": "Item", "item_code": fam, "item_name": name, "item_group": group, "stock_uom": "Nos",
					"is_stock_item": 0, "has_variants": 1, "variant_based_on": "Item Attribute", "tillpost_fabric": fabric,
					"tillpost_design": design, "tillpost_supplier": supplier or None, "attributes": [{"attribute": a} for a in ATTRS]}).insert(ignore_permissions=True)
			fam_name = frappe.db.get_value("Item", fam, "item_name")
			stem = fam[len("TMPL-"):]
			out, receipt = [], []
			for p in pieces:
				vals = {"Size": p["Size"], "Colour": _attr_value("Colour", p["Colour"], "Standard"), "Quality": _attr_value("Quality", p["Quality"], "Standard")}
				ensure_size_attribute_value_in_db(vals["Size"])
				code = _piece(fam, vals)
				new = not code
				if new:
					ab = {k: (frappe.db.get_value("Item Attribute Value", {"parent": k, "attribute_value": v}, "abbr") or v[:3]).replace(" ", "").upper() for k, v in vals.items()}
					code = base_code = f"{stem}-{ab['Colour']}-{ab['Size']}-{ab['Quality']}"
					n = 2
					while frappe.db.exists("Item", code):
						code, n = f"{base_code}-{n}", n + 1
					frappe.get_doc({"doctype": "Item", "item_code": code, "item_name": " - ".join([fam_name, vals["Colour"], vals["Size"], vals["Quality"]]),
						"item_group": group, "stock_uom": "Nos", "is_stock_item": 1, "is_sales_item": 1, "is_purchase_item": 1,
						"variant_of": fam, "variant_based_on": "Item Attribute",
						"attributes": [{"attribute": a, "attribute_value": vals[a]} for a in ATTRS],
						"barcodes": [{"barcode": next_free_barcode()}]}).insert(ignore_permissions=True)
				_set_price(code, sell, False)
				if buy > 0:
					_set_price(code, buy, True)
				if p["qty"] > 0:
					receipt.append({"item_code": code, "qty": p["qty"], "basic_rate": buy})
				out.append({"item_code": code, "qty": p["qty"], "new": new, "colour": vals["Colour"], "size": vals["Size"]})
			if supplier:
				stamp_supplier([fam] + [o["item_code"] for o in out], supplier)
		except Exception as e:
			frappe.db.rollback(save_point=sp)
			return respond({"success": False, "error": f"Nothing was saved: {e}"})
		res = create_stock_entry(purpose="Material Receipt", items=receipt, remarks=f"Shop count: {fam_name}", client_tx_id=entry_id or None) \
			if receipt else {"success": True}
		if not res.get("success"):
			frappe.db.rollback()
			return respond({"success": False, "error": f"Nothing was saved: {res.get('error')}"})
		frappe.db.commit()
		t = titles_for([fam]).get(fam, {})
		return respond({"success": True, "item_code": fam, "title": t.get("title") or fam_name, "subtitle": t.get("subtitle") or "",
			"pieces": out, "labels": [{"item_code": o["item_code"], "qty": o["qty"]} for o in out if o["qty"] > 0],
			"message": f"Saved {t.get('title') or fam_name}: {sum(o['qty'] for o in out)} pieces."})


# --------------------------------------------------------------------------------------------------------------
# Archive day: everything entered before the re-count leaves the shop's lists. Run by hand on the server, never
# from an app button (owner's go, after a database backup):
#   bench --site <site> execute tillpost.api.entry.archive_old_products --kwargs '{"dry_run": 1}'
#   bench --site <site> execute tillpost.api.entry.archive_old_products --kwargs '{"dry_run": 0}'
# Stock goes to 0 with one Stock Reconciliation, then the products are switched off. Sales, cash, memos and
# supplier dues are not touched. The list is saved, so undo_archive (with the file it names) puts it all back.
# --------------------------------------------------------------------------------------------------------------

def archive_old_products(dry_run: Any = 1, before: str | None = None) -> dict[str, Any]:
	from frappe.utils import now_datetime

	from tillpost.setup.discovery import discover_company

	cutoff = before or str(now_datetime())
	items = frappe.get_all("Item", filters={"disabled": 0, "creation": ["<", cutoff], "name": ["!=", "QUICK-SALE"]}, pluck="name", limit_page_length=0)
	bins = frappe.db.sql("""SELECT b.item_code, b.warehouse, b.actual_qty, b.valuation_rate FROM `tabBin` b
		JOIN `tabItem` i ON i.name = b.item_code WHERE i.disabled = 0 AND i.creation < %s AND b.actual_qty != 0""", cutoff, as_dict=True)
	summary = {"products": len(items), "stock_rows": len(bins), "pieces_in_stock": sum(flt(b.actual_qty) for b in bins if b.actual_qty > 0),
		"negative_rows": sum(1 for b in bins if b.actual_qty < 0), "cutoff": cutoff}
	if cint(dry_run):
		print("DRY RUN", summary)
		return summary

	recon = None
	if bins:
		doc = frappe.get_doc({"doctype": "Stock Reconciliation", "company": discover_company(), "purpose": "Stock Reconciliation",
			"remarks": f"Shop re-count: old stock archived (before {cutoff})",
			"items": [{"item_code": b.item_code, "warehouse": b.warehouse, "qty": 0, "valuation_rate": flt(b.valuation_rate) or 0,
				"allow_zero_valuation_rate": 1} for b in bins]})
		doc.insert(ignore_permissions=True)
		doc.submit()
		recon = doc.name
	frappe.db.sql(f"UPDATE `tabItem` SET disabled = 1 WHERE name IN ({', '.join(['%s'] * len(items))})", items) if items else None
	frappe.db.commit()

	path = os.path.abspath(frappe.get_site_path("private", "files", f"archive-{now_datetime():%Y%m%d-%H%M%S}.json"))
	with open(path, "w") as f:
		json.dump({"items": items, "reconciliation": recon, **summary}, f)
	summary.update({"reconciliation": recon, "undo_file": path})
	print("ARCHIVED", summary)
	return summary


def undo_archive(file: str) -> dict[str, Any]:
	"""Put an archive back: switch the products on again and cancel its stock reconciliation (stock returns)."""
	with open(file) as f:
		saved = json.load(f)
	items = saved["items"]
	if items:
		frappe.db.sql(f"UPDATE `tabItem` SET disabled = 0 WHERE name IN ({', '.join(['%s'] * len(items))})", items)
	if saved.get("reconciliation"):
		frappe.get_doc("Stock Reconciliation", saved["reconciliation"]).cancel()
	frappe.db.commit()
	print("UNDONE", len(items), "products, reconciliation", saved.get("reconciliation"), "cancelled")
	return {"products": len(items)}

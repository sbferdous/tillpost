# Copyright (c) 2026, Tillpost and contributors
"""Product titles built from picked fields, never guessed (owner, 3 Dec 2026).

A product family (the template, or a product without sizes) holds: Fabric (picked from setting products.fabrics),
Category (its ERPNext Item Group) and Design name (typed, e.g. "Mesi Khali"). The title and second line come from
the patterns in settings ("{fabric} {category}" -> "Jamdani Saree", "{design}" -> "Mesi Khali"). The supplier is
shown inside the app from the memo, never put in the title (stickers, receipts and the website don't show it).
A family with no fabric and no design has no title yet: the app shows its ERPNext name and lists it to tidy.
The ERPNext item name and item code are never changed here.
"""

from __future__ import annotations

import json
import re
from typing import Any

import frappe

from tillpost.api.app_config import config_values
from tillpost.api.utils import as_admin, parse_payload, respond

_SL = re.compile(r"-\s*SL\s*\d+", re.IGNORECASE)


def render(pattern: str, fabric: str, category: str, design: str) -> str:
	"""Fill the pattern; a blank left empty takes its space with it ("{fabric} {category}" with no fabric -> "Saree")."""
	text = pattern.replace("{fabric}", fabric or "").replace("{category}", category or "").replace("{design}", design or "")
	text = re.sub(r"\s+", " ", text).strip()
	return re.sub(r"^[\s·,\-–|/]+|[\s·,\-–|/]+$", "", text)  # no dangling separator when a blank was empty


def _heads(codes: list[str]) -> dict[str, str]:
	"""item_code -> its family head (template for a variant, else itself)."""
	out = {c: c for c in codes}
	for r in frappe.get_all("Item", filters={"name": ["in", codes or ["__none__"]], "variant_of": ["is", "set"]},
			fields=["name", "variant_of"], limit_page_length=0):
		out[r.name] = r.variant_of
	return out


def titles_for(codes: list[str]) -> dict[str, dict[str, str]]:
	"""item_code -> {title, subtitle, fabric, design}; title "" = not named yet."""
	if not codes:
		return {}
	cfg = config_values()
	tp, sp = cfg["products.title_pattern"], cfg["products.subtitle_pattern"]
	heads = _heads(codes)
	fields = {r.name: r for r in frappe.get_all("Item", filters={"name": ["in", list(set(heads.values()))]},
		fields=["name", "item_group", "tillpost_fabric", "tillpost_design"], limit_page_length=0)}
	out = {}
	for c in codes:
		h = fields.get(heads[c])
		fab, des = ((h.tillpost_fabric or "").strip(), (h.tillpost_design or "").strip()) if h else ("", "")
		named = bool(fab or des)
		cat = "" if not h or h.item_group == "All Item Groups" else h.item_group  # no category picked: no word for it
		out[c] = {"fabric": fab, "design": des,
			"title": render(tp, fab, cat, des) if named else "",
			"subtitle": render(sp, fab, cat, des) if named else ""}
	return out


def suggest(item_name: str, fabrics: list[str]) -> dict[str, str]:
	"""Read the memo text against the shop's own fabric list (a lookup, not a guess): the fabric word if the name has
	one, and the words before it as the design ("MESI KHALI JAMDANI ROYAL GRACE-SL4" -> Jamdani / Mesi Khali).
	Nothing found -> nothing suggested. A person accepts or changes every suggestion."""
	words = _SL.sub(" ", (item_name or "").split(" - ")[0]).split()
	low = [w.lower() for w in words]
	for fab in sorted(fabrics, key=lambda f: -len(f.split())):  # "Half Silk" before "Silk"
		fw = fab.lower().split()
		for i in range(len(low) - len(fw) + 1):
			if low[i:i + len(fw)] == fw:
				before = [w for w in words[:i] if not re.fullmatch(r"[0-9a-f]{4}", w.lower())]  # test-batch prefixes
				return {"fabric": fab, "design": " ".join(before).title()}
	return {"fabric": "", "design": ""}


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_title_review(**kwargs: Any) -> dict[str, Any]:
	"""Every product family to name: current fields, category, supplier, a suggestion read from its name, and the
	title it would get. Families without a title come first."""
	from tillpost.api.pieces import memos_for

	with as_admin():
		cfg = config_values()
		fabrics = cfg["products.fabrics"]
		rows = frappe.get_all("Item",
			filters=[["disabled", "=", 0], ["name", "not like", "PND-%"], ["variant_of", "in", ["", None]]],
			fields=["name", "item_name", "item_group", "has_variants", "tillpost_fabric", "tillpost_design"],
			order_by="creation desc", limit_page_length=0)
		# supplier: memos are on the sizes/colours of a family, so read one member of each template
		member = {r.variant_of: r.name for r in frappe.get_all("Item", filters={"variant_of": ["in", [r.name for r in rows if r.has_variants] or ["__none__"]]},
			fields=["name", "variant_of"], limit_page_length=0)}
		memos = memos_for([member.get(r.name, r.name) for r in rows])
		sup_names = dict(frappe.get_all("Supplier", fields=["name", "supplier_name"], as_list=True, limit_page_length=0))
		out = []
		for r in rows:
			memo = memos.get(member.get(r.name, r.name)) or {}
			fab, des = (r.tillpost_fabric or "").strip(), (r.tillpost_design or "").strip()
			out.append({
				"item_code": r.name, "item_name": r.item_name, "category": r.item_group,
				"fabric": fab, "design": des, "named": bool(fab or des),
				"supplier": sup_names.get(memo.get("supplier") or "", ""), "memo": memo.get("memo") or "",
				"suggest": suggest(r.item_name, fabrics),
			})
		out.sort(key=lambda r: r["named"])
		return respond({"success": True, "families": out, "fabrics": fabrics,
			"categories": frappe.get_all("Item Group", filters={"is_group": 0}, pluck="name", order_by="name asc"),
			"title_pattern": cfg["products.title_pattern"], "subtitle_pattern": cfg["products.subtitle_pattern"]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_product_titles(rows: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""rows: [{item_code, fabric, design, category?}]; a size/colour's code names its family. All or nothing: any bad row refuses the lot,
	with the reason. Category moves the whole family (its sizes/colours too) to that Item Group."""
	raw = rows if rows is not None else parse_payload(payload=None, kwargs=kwargs).get("rows") or []
	raw = json.loads(raw) if isinstance(raw, str) else raw
	with as_admin():
		fabrics = {f.lower(): f for f in config_values()["products.fabrics"]}
		groups = set(frappe.get_all("Item Group", filters={"is_group": 0}, pluck="name"))
		clean, errors = [], []
		for r in raw if isinstance(raw, list) else []:
			code = str(r.get("item_code") or "").strip()
			fab = " ".join(str(r.get("fabric") or "").split())
			des = " ".join(str(r.get("design") or "").split())[:80]
			cat = str(r.get("category") or "").strip()
			if not frappe.db.exists("Item", code):
				errors.append(f"'{code}' is not a product.")
				continue
			code = frappe.db.get_value("Item", code, "variant_of") or code  # a size/colour names its whole family
			if fab and fab.lower() not in fabrics:
				errors.append(f"{code}: '{fab}' is not in the Fabrics list (Settings > Product names).")
				continue
			if cat and cat not in groups:
				errors.append(f"{code}: category '{cat}' does not exist.")
				continue
			clean.append((code, fabrics.get(fab.lower(), ""), des, cat))
		if errors or not clean:
			return respond({"success": False, "error": " ".join(errors) or "Nothing to save."})
		for code, fab, des, cat in clean:
			frappe.db.set_value("Item", code, {"tillpost_fabric": fab, "tillpost_design": des})
			if cat and cat != frappe.db.get_value("Item", code, "item_group"):
				for m in [code, *frappe.get_all("Item", filters={"variant_of": code}, pluck="name")]:
					frappe.db.set_value("Item", m, "item_group", cat)
		got = titles_for([c for c, *_ in clean])
		return respond({"success": True, "saved": len(clean), "titles": got})

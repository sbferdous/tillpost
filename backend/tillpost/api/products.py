# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Products / Item API Endpoints for Tillpost."""

import base64
import json
from typing import Any
import frappe
from frappe.utils import cint, flt

from tillpost.api.utils import as_admin, count_records, parse_payload, respond
from tillpost.setup.discovery import (
	discover_buying_price_list,
	discover_price_list,
	discover_warehouse,
)

# 107 Code 128-B bar/space width patterns
CODE_128_PATTERNS = (
	"212222", "222122", "222221", "121223", "121322", "131222", "122213", "122312", "132212", "221213",
	"221312", "231212", "112232", "122132", "122231", "113222", "123122", "123221", "223211", "221132",
	"221231", "213212", "223112", "312131", "311222", "321122", "321221", "312212", "322112", "322211",
	"212123", "212321", "232121", "111323", "131123", "131321", "112313", "132113", "132311", "211313",
	"231113", "231311", "112133", "112331", "132131", "113123", "113321", "133121", "313121", "211331",
	"231131", "213113", "213311", "213131", "311123", "311321", "331121", "312113", "312311", "332111",
	"314111", "221411", "431111", "111224", "111422", "121124", "121421", "141122", "141221", "112214",
	"112412", "122114", "122411", "142112", "142211", "241211", "221114", "413111", "241112", "134111",
	"111242", "121142", "121241", "114212", "124112", "124211", "411212", "421112", "421211", "212141",
	"214121", "412121", "111143", "111341", "131141", "114113", "114311", "411113", "411311", "113141",
	"114131", "311141", "411131", "211412", "211214", "211232", "2331112",
)


def code128_pattern(text: str) -> str:
	"""Code 128-B as bar/space widths in modules, starting with a bar ("2112..." = 2 bar, 1 space, 1 bar...)."""
	clean_text = "".join(c for c in str(text or "") if 32 <= ord(c) <= 126) or "FER00000"
	if clean_text.isdigit() and len(clean_text) % 2 == 0:  # digits go in pairs (Code C): half as wide
		vals, start = [int(clean_text[i:i + 2]) for i in range(0, len(clean_text), 2)], 105
	else:
		vals, start = [ord(c) - 32 for c in clean_text], 104  # Code B
	codes = [start, *vals]
	chk = (start + sum((i + 1) * v for i, v in enumerate(vals))) % 103
	codes.append(chk)
	codes.append(106)  # Stop
	return "".join(CODE_128_PATTERNS[c] for c in codes)


def encode_code128_svg(text: str, height: int = 34, width: int = 170) -> str:
	"""Render a pure vector SVG barcode (Code 128-B) with zero external C/Python dependencies."""
	pattern_str = code128_pattern(text)
	total_modules = sum(int(d) for d in pattern_str)

	rects = []
	x = 0
	is_bar = True
	for d in pattern_str:
		w = int(d)
		if is_bar:
			rects.append(f'<rect x="{x}" y="0" width="{w}" height="{height}" fill="black"/>')
		x += w
		is_bar = not is_bar

	return (
		f'<svg viewBox="0 0 {total_modules} {height}" width="{width}" height="{height}" '
		f'xmlns="http://www.w3.org/2000/svg" preserveAspectRatio="none">{"".join(rects)}</svg>'
	)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_products(
	search: str | None = None,
	item_group: str | None = None,
	is_enabled: Any = None,
	has_barcode: Any = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Products/Items from ERPNext with prices, stock balances, and recursive category filtering."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_group = str(item_group or data.get("item_group") or "").strip()
	q_enabled = is_enabled if is_enabled is not None else data.get("is_enabled")
	q_barcode = has_barcode if has_barcode is not None else data.get("has_barcode")
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {}

		# Recursive Item Group filtering via ERPNext NestedSet
		if q_group and q_group not in ("All", "All Item Groups"):
			try:
				from erpnext.setup.doctype.item_group.item_group import get_child_item_groups
				children = get_child_item_groups(q_group)
				if children:
					filters["item_group"] = ["in", children]
				else:
					filters["item_group"] = q_group
			except Exception:
				filters["item_group"] = q_group

		if q_enabled is not None:
			if str(q_enabled).lower() in ("true", "1"):
				filters["disabled"] = 0
			elif str(q_enabled).lower() in ("false", "0"):
				filters["disabled"] = 1

		# Barcode presence filter
		if q_barcode is not None:
			assigned_parents = frappe.get_all("Item Barcode", pluck="parent", distinct=True)
			if str(q_barcode).lower() in ("false", "0"):
				if assigned_parents:
					filters["name"] = ["not in", assigned_parents]
			elif str(q_barcode).lower() in ("true", "1"):
				if assigned_parents:
					filters["name"] = ["in", assigned_parents]
				else:
					filters["name"] = "__no_such_item__"

		# A template only holds its sizes/colours, and a turned-off PND- piece is a pending intake already made into a
		# product: listing either showed an empty twin of the real product (owner, 18 Nov).
		filters = [[k, *(v if isinstance(v, list) else ["=", v])] for k, v in filters.items()]
		filters.append(["has_variants", "=", 0])
		used_up = frappe.get_all("Item", filters={"name": ["like", "PND-%"], "disabled": 1}, pluck="name")
		if used_up:
			filters.append(["name", "not in", used_up])

		or_filters = None
		barcode_matched_items = set()
		if q_search:
			matched_barcodes = frappe.get_all(
				"Item Barcode",
				filters={"barcode": ["like", f"%{q_search}%"]},
				fields=["parent"],
			)
			for b in matched_barcodes:
				barcode_matched_items.add(b.parent)

			or_filters = [
				["Item", "name", "like", f"%{q_search}%"],
				["Item", "item_name", "like", f"%{q_search}%"],
				["Item", "description", "like", f"%{q_search}%"],
			]
			if barcode_matched_items:
				or_filters.append(["Item", "name", "in", list(barcode_matched_items)])

		total_count = count_records("Item", filters=filters, or_filters=or_filters)

		items = frappe.get_all(
			"Item",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"item_name",
				"item_group",
				"brand",
				"stock_uom",
				"disabled",
				"has_variants",
				"variant_of",
				"description",
				"standard_rate",
			],
			order_by="creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		if not items:
			return respond({
				"success": True,
				"products": [],
				"total_count": 0,
				"page": p,
				"page_length": pl,
			})

		item_codes = [i.name for i in items]
		price_list = discover_price_list()
		buying_price_list = discover_buying_price_list()

		prices_map: dict[str, float] = {}
		if item_codes:
			price_records = frappe.get_all(
				"Item Price",
				filters={"item_code": ["in", item_codes], "price_list": price_list},
				fields=["item_code", "price_list_rate"],
			)
			for pr in price_records:
				prices_map[pr.item_code] = flt(pr.price_list_rate, 2)

		buying_prices_map: dict[str, float] = {}
		if item_codes:
			buying_records = frappe.get_all(
				"Item Price",
				filters={"item_code": ["in", item_codes], "price_list": buying_price_list},
				fields=["item_code", "price_list_rate"],
			)
			for bpr in buying_records:
				buying_prices_map[bpr.item_code] = flt(bpr.price_list_rate, 2)

		barcodes_map: dict[str, list[str]] = {}
		if item_codes:
			bc_records = frappe.get_all(
				"Item Barcode",
				filters={"parent": ["in", item_codes]},
				fields=["parent", "barcode"],
			)
			for bc in bc_records:
				barcodes_map.setdefault(bc.parent, []).append(bc.barcode)

		stock_map: dict[str, float] = {}
		if item_codes:
			bins = frappe.get_all(
				"Bin",
				filters={"item_code": ["in", item_codes]},
				fields=["item_code", "actual_qty", "reserved_qty"],
			)
			for bin_doc in bins:
				# Pieces held for a website order are not the counter's to sell.
				stock_map[bin_doc.item_code] = stock_map.get(bin_doc.item_code, 0.0) + flt(bin_doc.actual_qty) - flt(bin_doc.reserved_qty)

		# Variant attribute values (e.g. "Size: M · Colour: Navy") so the POS search can tell variants apart.
		variant_map: dict[str, list[str]] = {}
		if item_codes:
			for a in frappe.get_all(
				"Item Variant Attribute",
				filters={"parent": ["in", item_codes], "parenttype": "Item"},
				fields=["parent", "attribute", "attribute_value"],
				order_by="idx asc",
			):
				if a.attribute_value:  # templates list attributes without values
					variant_map.setdefault(a.parent, []).append(f"{a.attribute}: {a.attribute_value}")

		from tillpost.api.vat import item_vat_rates
		vat_map = item_vat_rates([i.name for i in items])
		# who gave it to us, and on which memo (one batch lookup for the page; templates have none)
		from tillpost.api.pieces import memos_for
		memo_map = memos_for([i.name for i in items if not getattr(i, "has_variants", 0)])
		supplier_names = {r.name: r.supplier_name for r in frappe.get_all("Supplier", filters={"name": ["in", list({m["supplier"] for m in memo_map.values() if m.get("supplier")}) or ["__none__"]]}, fields=["name", "supplier_name"])}
		product_list = []
		for item in items:
			selling_rate = prices_map.get(item.name, flt(item.standard_rate, 2))
			bcs = barcodes_map.get(item.name, [])
			actual_stock = stock_map.get(item.name, 0.0)

			product_list.append({
				"item_code": item.name,
				"item_name": item.item_name,
				"item_group": item.item_group,
				"brand": getattr(item, "brand", "") or "",
				"has_variants": bool(getattr(item, "has_variants", 0)),
				"variant_of": getattr(item, "variant_of", "") or "",
				"variant": " · ".join(variant_map.get(item.name, [])),
				"supplier_name": supplier_names.get((memo_map.get(item.name) or {}).get("supplier") or "", ""),
				"memo_no": (memo_map.get(item.name) or {}).get("memo") or "",
				"uom": item.stock_uom or "Nos",
				"selling_price": selling_rate,
				"vat_rate": vat_map.get(item.name, 0.0),
				"buying_price": buying_prices_map.get(item.name, 0.0),
				"barcode": bcs[0] if bcs else "",
				"barcodes": bcs,
				"stock_available": actual_stock,
				"is_disabled": bool(item.disabled),
				"description": item.description or "",
			})

		return respond({
			"success": True,
			"products": product_list,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_product_detail(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve single product detail with all barcodes, prices, and stock by warehouse."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or data.get("name") or "").strip()

	if not code:
		return respond({"success": False, "error": "Item code is required."})

	with as_admin():
		if not frappe.db.exists("Item", code):
			barcode_parent = frappe.db.get_value("Item Barcode", {"barcode": code}, "parent")
			if barcode_parent:
				code = barcode_parent
			else:
				return respond({"success": False, "error": f"Item '{code}' not found."})

		doc = frappe.get_doc("Item", code)
		price_list = discover_price_list()
		buying_price_list = discover_buying_price_list()

		selling_rate = flt(doc.standard_rate, 2)
		price_doc = frappe.db.get_value(
			"Item Price",
			{"item_code": code, "price_list": price_list},
			"price_list_rate",
		)
		if price_doc is not None:
			selling_rate = flt(price_doc, 2)

		buying_rate = 0.0
		buying_doc = frappe.db.get_value(
			"Item Price",
			{"item_code": code, "price_list": buying_price_list},
			"price_list_rate",
		)
		if buying_doc is not None:
			buying_rate = flt(buying_doc, 2)

		barcodes = [b.barcode for b in doc.barcodes if getattr(b, "barcode", None)]

		bins = frappe.get_all(
			"Bin",
			filters={"item_code": code},
			fields=["warehouse", "actual_qty", "reserved_qty", "ordered_qty", "valuation_rate"],
		)
		warehouses_stock = [
			{
				"warehouse": b.warehouse,
				"actual_qty": flt(b.actual_qty),
				"reserved_qty": flt(b.reserved_qty),
				"ordered_qty": flt(b.ordered_qty),
				"valuation_rate": flt(b.valuation_rate, 2),
			}
			for b in bins
		]
		total_stock = sum(w["actual_qty"] for w in warehouses_stock)

		attrs = [
			{"attribute": a.attribute, "attribute_value": a.attribute_value}
			for a in getattr(doc, "attributes", [])
			if getattr(a, "attribute", None)
		]

		return respond({
			"success": True,
			"product": {
				"item_code": doc.name,
				"item_name": doc.item_name,
				"item_group": doc.item_group,
				"brand": getattr(doc, "brand", "") or "",
				"has_variants": bool(getattr(doc, "has_variants", 0)),
				"variant_of": getattr(doc, "variant_of", "") or "",
				"attributes": attrs,
				"uom": doc.stock_uom or "Nos",
				"selling_price": selling_rate,
				"buying_price": buying_rate,
				"barcode": barcodes[0] if barcodes else "",
				"barcodes": barcodes,
				"stock_available": total_stock,
				"is_disabled": bool(doc.disabled),
				"description": doc.description or "",
				"valuation_rate": flt(getattr(doc, "valuation_rate", 0.0), 2),
				"warehouses_stock": warehouses_stock,
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_product(
	item_name: str | None = None,
	item_code: str | None = None,
	item_group: str | None = None,
	barcode: str | None = None,
	selling_price: float | None = None,
	uom: str | None = None,
	description: str | None = None,
	brand: str | None = None,
	valuation_rate: float | None = None,
	attributes: Any = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create a new Item in ERPNext with selling price, brand, attributes, and optional barcode."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(item_name or data.get("item_name") or "").strip()
	code = str(item_code or data.get("item_code") or "").strip()
	group = str(item_group or data.get("item_group") or "Saree").strip()
	bcode = str(barcode or data.get("barcode") or "").strip()
	rate = flt(selling_price or data.get("selling_price") or 0.0, 2)
	unit = str(uom or data.get("uom") or "Nos").strip()
	desc = str(description or data.get("description") or "").strip()
	b_brand = str(brand or data.get("brand") or "").strip()
	val_rate = flt(valuation_rate or data.get("valuation_rate") or 0.0, 2)
	buy_rate = flt(data.get("buying_price") or 0.0, 2)
	raw_attrs = attributes if attributes is not None else data.get("attributes")

	if not name:
		return respond({"success": False, "error": "Item name is required."})

	if not code:
		prefix = "FER-" + "".join(e for e in name.upper() if e.isalnum())[:8]
		code = frappe.model.naming.make_autoname(f"{prefix}-.#####")

	with as_admin():
		if frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Item code '{code}' already exists."})

		if bcode and frappe.db.exists("Item Barcode", {"barcode": bcode}):
			return respond({"success": False, "error": f"Barcode '{bcode}' already exists."})

		if group and not frappe.db.exists("Item Group", group):
			try:
				g_doc = frappe.new_doc("Item Group")
				g_doc.item_group_name = group
				g_doc.parent_item_group = "All Item Groups"
				g_doc.is_group = 0
				g_doc.insert(ignore_permissions=True)
			except Exception:
				group = "All Item Groups"

		if b_brand and not frappe.db.exists("Brand", b_brand):
			try:
				b_doc = frappe.new_doc("Brand")
				b_doc.brand = b_brand
				b_doc.insert(ignore_permissions=True)
			except Exception:
				pass

		save_point = "create_product"
		frappe.db.savepoint(save_point)
		try:
			doc = frappe.new_doc("Item")
			doc.item_code = code
			doc.item_name = name
			doc.item_group = group
			doc.stock_uom = unit
			doc.is_stock_item = 1
			doc.is_sales_item = 1
			doc.is_purchase_item = 1
			doc.description = desc
			doc.disabled = 0
			if b_brand:
				doc.brand = b_brand
			if val_rate > 0:
				doc.valuation_rate = val_rate

			if raw_attrs:
				attr_pairs = []
				if isinstance(raw_attrs, dict):
					attr_pairs = [(k, str(v).strip()) for k, v in raw_attrs.items() if k and str(v).strip()]
				elif isinstance(raw_attrs, list):
					for a in raw_attrs:
						if isinstance(a, dict) and a.get("attribute") and a.get("attribute_value"):
							attr_pairs.append((a["attribute"], str(a["attribute_value"]).strip()))

				from tillpost.api.size_profiles import validate_size_for_category, canonicalize_size, get_canonical_abbr
				validated_pairs = []
				for ak, av in attr_pairs:
					if ak == "Size" and av:
						is_valid, err_msg = validate_size_for_category(group, av)
						if not is_valid:
							frappe.db.rollback(save_point=save_point)
							return respond({"success": False, "error": err_msg})
						av = canonicalize_size(av)
					elif av:
						from tillpost.api.utils import stored_attribute_value
						av = stored_attribute_value(ak, av)  # typed "red" joins the saved "Red"; ERPNext rejects case-only differences
					validated_pairs.append((ak, av))

				for ak, av in validated_pairs:
					if not frappe.db.exists("Item Attribute", ak):
						try:
							attr_doc = frappe.new_doc("Item Attribute")
							attr_doc.attribute_name = ak
							u_abbr = get_canonical_abbr(av) if ak == "Size" else _get_unique_abbr(attr_doc, av)
							attr_doc.append("item_attribute_values", {"attribute_value": av, "abbr": u_abbr})
							attr_doc.insert(ignore_permissions=True)
						except Exception:
							pass
					else:
						exists_val = frappe.db.exists(
							"Item Attribute Value",
							{"parent": ak, "attribute_value": av},
						)
						if not exists_val:
							try:
								a_doc = frappe.get_doc("Item Attribute", ak)
								u_abbr = get_canonical_abbr(av) if ak == "Size" else _get_unique_abbr(a_doc, av)
								a_doc.append("item_attribute_values", {"attribute_value": av, "abbr": u_abbr})
								a_doc.save(ignore_permissions=True)
							except Exception:
								pass
					doc.append("attributes", {"attribute": ak, "attribute_value": av})

			# Every sellable product gets a barcode unless the caller says not to (labels need one).
			auto_gen_bc = str(data.get("auto_barcode", kwargs.get("auto_barcode", True))).lower() not in ("0", "false", "no", "")
			if not bcode and auto_gen_bc:
				bcode = next_free_barcode()

			if bcode:
				doc.append("barcodes", {"barcode": bcode})

			doc.insert(ignore_permissions=True)

			price_list = discover_price_list()
			if rate > 0 and price_list:
				p_doc = frappe.new_doc("Item Price")
				p_doc.item_code = doc.name
				p_doc.price_list = price_list
				p_doc.price_list_rate = rate
				p_doc.currency = "BDT"
				p_doc.insert(ignore_permissions=True)

			buying_price_list = discover_buying_price_list()
			if buy_rate > 0 and buying_price_list:
				bp_doc = frappe.new_doc("Item Price")
				bp_doc.item_code = doc.name
				bp_doc.price_list = buying_price_list
				bp_doc.price_list_rate = buy_rate
				bp_doc.currency = "BDT"
				bp_doc.insert(ignore_permissions=True)

			if flt(data.get("vat_rate")) > 0:
				from tillpost.api.vat import VAT_RATES, set_item_vat
				if flt(data.get("vat_rate")) in VAT_RATES:
					set_item_vat(doc.name, flt(data.get("vat_rate")))

			return respond({
				"success": True,
				"message": f"Product '{name}' created successfully.",
				"product": {
					"item_code": doc.name,
					"item_name": doc.item_name,
					"item_group": doc.item_group,
					"brand": b_brand,
					"uom": doc.stock_uom,
					"selling_price": rate,
					"buying_price": buy_rate,
					"valuation_rate": val_rate,
					"barcode": bcode,
					"stock_available": 0.0,
					"is_disabled": False,
				},
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to create product: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_product(
	item_code: str | None = None,
	item_name: str | None = None,
	item_group: str | None = None,
	barcode: str | None = None,
	selling_price: float | None = None,
	is_disabled: Any = None,
	description: str | None = None,
	brand: str | None = None,
	valuation_rate: float | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update an existing Item in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or data.get("name") or "").strip()
	name = str(item_name or data.get("item_name") or "").strip()
	group = str(item_group or data.get("item_group") or "").strip()
	bcode = str(barcode or data.get("barcode") or "").strip()
	rate = data.get("selling_price") if "selling_price" in data else selling_price
	disabled_val = data.get("is_disabled") if "is_disabled" in data else is_disabled
	desc = str(description or data.get("description") or "").strip()
	b_brand = data.get("brand") if "brand" in data else brand
	val_rate = data.get("valuation_rate") if "valuation_rate" in data else valuation_rate

	if not code:
		return respond({"success": False, "error": "Item code is required."})

	with as_admin():
		if not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Item '{code}' not found."})

		doc = frappe.get_doc("Item", code)
		if name:
			doc.item_name = name
		if group and frappe.db.exists("Item Group", group):
			doc.item_group = group
		if disabled_val is not None:
			doc.disabled = 1 if str(disabled_val).lower() in ("true", "1") else 0
		if desc:
			doc.description = desc
		if b_brand is not None:
			b_str = str(b_brand).strip()
			if b_str and not frappe.db.exists("Brand", b_str):
				try:
					b_doc = frappe.new_doc("Brand")
					b_doc.brand = b_str
					b_doc.insert(ignore_permissions=True)
				except Exception:
					pass
			doc.brand = b_str
		if val_rate is not None:
			doc.valuation_rate = flt(val_rate, 2)

		if bcode:
			existing_bc = frappe.db.get_value("Item Barcode", {"barcode": bcode}, "parent")
			if existing_bc and existing_bc != code:
				return respond({"success": False, "error": f"Barcode '{bcode}' already assigned to {existing_bc}."})
			if not any(b.barcode == bcode for b in doc.barcodes):
				doc.append("barcodes", {"barcode": bcode})

		doc.save(ignore_permissions=True)

		price_list = discover_price_list()
		if rate is not None and price_list:
			rate_flt = flt(rate, 2)
			existing_price = frappe.db.get_value(
				"Item Price",
				{"item_code": code, "price_list": price_list},
				"name",
			)
			if existing_price:
				p_doc = frappe.get_doc("Item Price", existing_price)
				p_doc.price_list_rate = rate_flt
				p_doc.save(ignore_permissions=True)
			else:
				p_doc = frappe.new_doc("Item Price")
				p_doc.item_code = code
				p_doc.price_list = price_list
				p_doc.price_list_rate = rate_flt
				p_doc.currency = "BDT"
				p_doc.insert(ignore_permissions=True)

		buying_rate = data.get("buying_price")
		buying_price_list = discover_buying_price_list()
		if buying_rate is not None and buying_price_list:
			b_rate_flt = flt(buying_rate, 2)
			existing_bprice = frappe.db.get_value(
				"Item Price",
				{"item_code": code, "price_list": buying_price_list},
				"name",
			)
			if existing_bprice:
				bp_doc = frappe.get_doc("Item Price", existing_bprice)
				bp_doc.price_list_rate = b_rate_flt
				bp_doc.save(ignore_permissions=True)
			elif b_rate_flt > 0:
				bp_doc = frappe.new_doc("Item Price")
				bp_doc.item_code = code
				bp_doc.price_list = buying_price_list
				bp_doc.price_list_rate = b_rate_flt
				bp_doc.currency = "BDT"
				bp_doc.insert(ignore_permissions=True)

		if data.get("vat_rate") is not None:
			from tillpost.api.vat import VAT_RATES, set_item_vat
			if flt(data.get("vat_rate")) in VAT_RATES:
				set_item_vat(code, flt(data.get("vat_rate")))

		return respond({"success": True, "message": f"Product '{code}' updated successfully."})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def fix_product_family(item_code: str | None = None, item_name: str | None = None, item_group: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Rename a product and/or move it to another category: its template and every size/colour variant together.
	With no new name or category it only describes the family (for the "Fix whole product" dialog).
	Item codes, barcodes, stock and sales history stay as they are."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	new_name = str(item_name or data.get("item_name") or "").strip()[:140]
	new_group = str(item_group or data.get("item_group") or "").strip()
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": "Product not found."})
		item = frappe.db.get_value("Item", code, ["variant_of", "has_variants"], as_dict=True)
		head = item.variant_of or code
		members = [head] + (frappe.get_all("Item", filters={"variant_of": head}, pluck="name") if (item.variant_of or item.has_variants) else [])
		old_name, old_group = frappe.db.get_value("Item", head, ["item_name", "item_group"])
		if not new_name and not new_group:
			return respond({"success": True, "item_code": head, "item_name": old_name, "item_group": old_group, "items": len(members)})

		if new_group and not frappe.db.exists("Item Group", new_group):
			frappe.get_doc({"doctype": "Item Group", "item_group_name": new_group, "parent_item_group": "All Item Groups", "is_group": 0}).insert(ignore_permissions=True)
		# Only name and category change, so set them directly: saving the template would make ERPNext re-copy its
		# settings onto variants that already have stock ("cannot change Maintain Stock").
		for m in members:
			changes = {"item_group": new_group} if new_group else {}
			if new_name:
				cur = frappe.db.get_value("Item", m, "item_name") or ""
				# Variants are named "<product> - Red - M": swap only the product part.
				changes["item_name"] = new_name if m == head else (new_name + cur[len(old_name):] if cur.startswith(old_name) else cur)
			frappe.db.set_value("Item", m, changes)
		frappe.db.commit()
		return respond({"success": True, "item_code": head, "items": len(members), "message": f"Updated {len(members)} item(s)."})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def bulk_update_products(
	item_codes: list[str] | None = None,
	item_group: str | None = None,
	is_disabled: Any = None,
	selling_price: float | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Bulk update category, status, and/or price across multiple items."""
	data = parse_payload(payload=None, kwargs=kwargs)
	codes = item_codes if item_codes is not None else data.get("item_codes") or []
	if isinstance(codes, str):
		codes = [c.strip() for c in codes.split(",") if c.strip()]
	group = str(item_group or data.get("item_group") or "").strip()
	disabled_val = is_disabled if is_disabled is not None else data.get("is_disabled")
	rate = selling_price if selling_price is not None else data.get("selling_price")

	if not codes or not isinstance(codes, list):
		return respond({"success": False, "error": "No products specified."})

	with as_admin():
		updated = []
		price_list = discover_price_list()
		for code in codes:
			if not frappe.db.exists("Item", code):
				continue
			doc = frappe.get_doc("Item", code)
			modified = False
			if group and frappe.db.exists("Item Group", group):
				doc.item_group = group
				modified = True
			if disabled_val is not None:
				doc.disabled = 1 if str(disabled_val).lower() in ("true", "1") else 0
				modified = True
			if modified:
				doc.save(ignore_permissions=True)

			if rate is not None and price_list:
				rate_flt = flt(rate, 2)
				existing_p = frappe.db.get_value("Item Price", {"item_code": code, "price_list": price_list}, "name")
				if existing_p:
					p_doc = frappe.get_doc("Item Price", existing_p)
					p_doc.price_list_rate = rate_flt
					p_doc.save(ignore_permissions=True)
				else:
					p_doc = frappe.new_doc("Item Price")
					p_doc.item_code = code
					p_doc.price_list = price_list
					p_doc.price_list_rate = rate_flt
					p_doc.currency = "BDT"
					p_doc.insert(ignore_permissions=True)
			updated.append(code)

		frappe.db.commit()
		return respond({
			"success": True,
			"message": f"Successfully updated {len(updated)} product(s).",
			"updated_count": len(updated),
			"updated": updated,
		})


VERIFIED_DEMO_EXACT_CODES = {"FER-SR-01001-FS"}
VERIFIED_DEMO_PREFIXES = ("TEST-", "DEMO-", "DUMMY-", "BAR-TEST-")
# Only test groups: "Saree" and "3 Piece" are real shop categories (a demo match purges every sale with the item).
VERIFIED_DEMO_GROUPS = {"aaa", "a2", "A3", "Demo Item Group"}


def is_verified_demo_item(item_code: str) -> bool:
	"""Determine if an item is positively identified as false demo / development test data."""
	if not item_code:
		return False
	code = str(item_code).strip()
	u_code = code.upper()
	if code in VERIFIED_DEMO_EXACT_CODES or u_code in VERIFIED_DEMO_EXACT_CODES:
		return True
	if u_code.startswith("SKU") and len(u_code) == 6 and u_code[3:].isdigit():
		return True
	if any(u_code.startswith(p) for p in VERIFIED_DEMO_PREFIXES):
		return True
	try:
		grp = frappe.db.get_value("Item", code, "item_group")
		if grp and grp in VERIFIED_DEMO_GROUPS:
			return True
	except Exception:
		pass
	return False


def is_verified_demo_item_group(group_name: str) -> bool:
	"""Determine if an Item Group is part of the false demo / test taxonomy."""
	if not group_name:
		return False
	name = str(group_name).strip()
	if name in VERIFIED_DEMO_GROUPS or name.lower() in {g.lower() for g in VERIFIED_DEMO_GROUPS}:
		return True
	return False


def purge_item_nuclear(code: str) -> dict[str, Any]:
	"""Permanently purge a verified demo item and all its associated demo vouchers and ledger entries."""
	if not is_verified_demo_item(code):
		raise ValueError(f"Product '{code}' is not verified demo/test data. Nuclear purge blocked.")

	# 1. Discover all linked vouchers containing this demo item
	sinvs = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabSales Invoice Item` WHERE item_code = %s", code)
	pinvs = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabPurchase Invoice Item` WHERE item_code = %s", code)
	stes = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabStock Entry Detail` WHERE item_code = %s", code)
	recos = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabStock Reconciliation Item` WHERE item_code = %s", code)
	dns = frappe.db.sql_list("SELECT DISTINCT parent FROM `tabDelivery Note Item` WHERE item_code = %s", code)

	all_vouchers = list(set(sinvs + pinvs + stes + recos + dns))

	# 2. Delete GL Entries linked to these vouchers
	if all_vouchers:
		frappe.db.sql("""
			DELETE FROM `tabGL Entry`
			WHERE voucher_no IN %(vouchers)s
		""", {"vouchers": tuple(all_vouchers)})

	# 3. Delete Stock Ledger Entries for these vouchers or this item
	frappe.db.sql("""
		DELETE FROM `tabStock Ledger Entry`
		WHERE item_code = %(item)s
		   OR voucher_no IN %(vouchers)s
	""", {"item": code, "vouchers": tuple(all_vouchers or ["__dummy__"])})

	# 4. Delete voucher documents and children
	if sinvs:
		frappe.db.sql("DELETE FROM `tabSales Invoice Item` WHERE parent IN %(v)s", {"v": tuple(sinvs)})
		frappe.db.sql("DELETE FROM `tabSales Invoice Payment` WHERE parent IN %(v)s", {"v": tuple(sinvs)})
		frappe.db.sql("DELETE FROM `tabSales Taxes and Charges` WHERE parent IN %(v)s", {"v": tuple(sinvs)})
		frappe.db.sql("DELETE FROM `tabSales Invoice` WHERE name IN %(v)s", {"v": tuple(sinvs)})

	if pinvs:
		frappe.db.sql("DELETE FROM `tabPurchase Invoice Item` WHERE parent IN %(v)s", {"v": tuple(pinvs)})
		frappe.db.sql("DELETE FROM `tabPurchase Taxes and Charges` WHERE parent IN %(v)s", {"v": tuple(pinvs)})
		frappe.db.sql("DELETE FROM `tabPurchase Invoice` WHERE name IN %(v)s", {"v": tuple(pinvs)})

	if stes:
		frappe.db.sql("DELETE FROM `tabStock Entry Detail` WHERE parent IN %(v)s", {"v": tuple(stes)})
		frappe.db.sql("DELETE FROM `tabStock Entry` WHERE name IN %(v)s", {"v": tuple(stes)})

	if recos:
		frappe.db.sql("DELETE FROM `tabStock Reconciliation Item` WHERE parent IN %(v)s", {"v": tuple(recos)})
		frappe.db.sql("DELETE FROM `tabStock Reconciliation` WHERE name IN %(v)s", {"v": tuple(recos)})

	if dns:
		frappe.db.sql("DELETE FROM `tabDelivery Note Item` WHERE parent IN %(v)s", {"v": tuple(dns)})
		frappe.db.sql("DELETE FROM `tabDelivery Note` WHERE name IN %(v)s", {"v": tuple(dns)})

	# 5. Delete Item master and inventory children
	frappe.db.sql("DELETE FROM `tabBin` WHERE item_code = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Price` WHERE item_code = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Barcode` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabUOM Conversion Detail` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Reorder` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Supplier` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Customer Detail` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabItem Default` WHERE parent = %s", code)
	frappe.db.sql("DELETE FROM `tabItem` WHERE name = %s", code)

	return {
		"item_code": code,
		"vouchers_purged": len(all_vouchers),
	}


def check_item_dependencies(code: str, allow_demo_purge: bool = False) -> list[str]:
	"""Check if an Item has historical financial/inventory dependencies preventing deletion.
	If allow_demo_purge is True and the item is verified demo data, dependencies are waived.
	"""
	if allow_demo_purge and is_verified_demo_item(code):
		return []

	reasons = []
	if frappe.db.exists("Sales Invoice Item", {"item_code": code}):
		reasons.append("Historical Sales Invoices exist")
	if frappe.db.exists("Purchase Invoice Item", {"item_code": code}):
		reasons.append("Historical Purchase Invoices exist")
	if frappe.db.exists("Stock Ledger Entry", {"item_code": code}):
		reasons.append("Historical Stock Ledger movements exist")
	if frappe.db.exists("Delivery Note Item", {"item_code": code}):
		reasons.append("Historical Delivery Notes exist")
	if frappe.db.exists("Stock Entry Detail", {"item_code": code}):
		reasons.append("Historical Stock Entries exist")
	if frappe.db.exists("Stock Reconciliation Item", {"item_code": code}):
		reasons.append("Historical Stock Reconciliations exist")
	return reasons


@frappe.whitelist(methods=["POST"], allow_guest=True)
def audit_products_for_deletion(
	item_codes: list[str] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Pre-delete dependency audit reporting which selected items can be permanently deleted vs blocked."""
	data = parse_payload(payload=None, kwargs=kwargs)
	codes = item_codes if item_codes is not None else data.get("item_codes") or []
	if isinstance(codes, str):
		codes = [c.strip() for c in codes.split(",") if c.strip()]

	if not codes or not isinstance(codes, list):
		return respond({"success": False, "error": "No products specified for audit."})

	with as_admin():
		can_delete = []
		blocked = []
		demo_items = []
		for code in codes:
			if not frappe.db.exists("Item", code):
				continue
			item_name = frappe.db.get_value("Item", code, "item_name") or code
			is_demo = is_verified_demo_item(code)
			reasons = check_item_dependencies(code)

			if is_demo:
				demo_items.append(code)
				can_delete.append({
					"item_code": code,
					"item_name": item_name,
					"is_demo": True,
					"historical_links": len(reasons),
					"reasons": reasons,
					"action": "NUCLEAR_PURGE" if reasons else "DIRECT_DELETE",
					"note": "Verified demo/test record. Associated demo history will be permanently purged under Master Control.",
				})
			elif reasons:
				blocked.append({
					"item_code": code,
					"item_name": item_name,
					"is_demo": False,
					"historical_links": len(reasons),
					"reasons": reasons,
					"action": "SAFE_DEACTIVATE",
					"note": "Historical data detected. This record cannot be automatically identified as demo data. Will be safely deactivated instead of deleted.",
				})
			else:
				can_delete.append({
					"item_code": code,
					"item_name": item_name,
					"is_demo": False,
					"historical_links": 0,
					"action": "DIRECT_DELETE",
				})

		return respond({
			"success": True,
			"total_count": len(can_delete) + len(blocked),
			"can_delete_count": len(can_delete),
			"demo_count": len(demo_items),
			"blocked_count": len(blocked),
			"can_delete": can_delete,
			"blocked": blocked,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def bulk_delete_products(
	item_codes: list[str] | None = None,
	permanent: Any = False,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Bulk delete products (safe deactivation, or Master Control permanent purge with dependency audit)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	codes = item_codes if item_codes is not None else data.get("item_codes") or []
	if isinstance(codes, str):
		codes = [c.strip() for c in codes.split(",") if c.strip()]
	is_perm = bool(permanent or data.get("permanent"))
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()

	if is_perm:
		from tillpost.api.auth import is_master_authorized
		if not is_master_authorized(m_token, m_pass):
			return respond({
				"success": False,
				"requires_master_control": True,
				"error": "Master Control authorization required for permanent deletion.",
			})

	if not codes or not isinstance(codes, list):
		return respond({"success": False, "error": "No products specified for deletion."})

	deleted = []
	deactivated = []
	blocked = []
	errors = []

	with as_admin():
		for code in codes:
			if not frappe.db.exists("Item", code):
				continue
			if is_perm:
				# If verified demo item, execute nuclear purge (purge item and all demo vouchers)
				if is_verified_demo_item(code):
					try:
						purge_item_nuclear(code)
						deleted.append(code)
					except Exception as e:
						errors.append(f"{code}: {str(e)}")
					continue

				# Real business item: protect accounting integrity
				reasons = check_item_dependencies(code)
				if reasons:
					frappe.db.set_value("Item", code, "disabled", 1)
					blocked.append({"item_code": code, "reasons": reasons})
					continue

				try:
					for p in frappe.get_all("Item Price", filters={"item_code": code}, pluck="name"):
						frappe.delete_doc("Item Price", p, ignore_permissions=True)
					for b in frappe.get_all("Item Barcode", filters={"parent": code}, pluck="name"):
						frappe.delete_doc("Item Barcode", b, ignore_permissions=True)
					for bn in frappe.get_all("Bin", filters={"item_code": code}, pluck="name"):
						frappe.delete_doc("Bin", bn, ignore_permissions=True)
					frappe.delete_doc("Item", code, force=True, ignore_permissions=True)
					deleted.append(code)
				except Exception as e:
					errors.append(f"{code}: {str(e)}")
			else:
				frappe.db.savepoint("bulk_delete_item")
				try:
					for p in frappe.get_all("Item Price", filters={"item_code": code}, pluck="name"):
						frappe.delete_doc("Item Price", p, ignore_permissions=True)
					frappe.delete_doc("Item", code, ignore_permissions=True)
					deleted.append(code)
				except frappe.LinkExistsError:
					frappe.db.rollback(save_point="bulk_delete_item")  # only this item; earlier deletions stay
					frappe.db.set_value("Item", code, "disabled", 1)
					deactivated.append(code)
				except Exception as e:
					errors.append(f"{code}: {str(e)}")

		frappe.db.commit()
		msg = (
			f"Permanently deleted {len(deleted)}, blocked real history {len(blocked)}."
			if is_perm
			else f"Deleted {len(deleted)}, deactivated {len(deactivated)}."
		)
		return respond({
			"success": True,
			"deleted": deleted,
			"deactivated": deactivated,
			"blocked": blocked,
			"errors": errors,
			"message": msg,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_item_groups(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve complete list and nested hierarchy of Item Groups with product counts."""
	with as_admin():
		groups = frappe.get_all(
			"Item Group",
			fields=["name", "item_group_name", "parent_item_group", "is_group"],
			order_by="parent_item_group asc, name asc",
		)
		item_counts = {}
		counts_res = frappe.db.sql(
			# live products only, a size/colour family once (archived ones would hide what is left to enter)
			"SELECT item_group, COUNT(*) as cnt FROM `tabItem` WHERE disabled = 0 AND IFNULL(variant_of, '') = '' GROUP BY item_group",
			as_dict=True,
		)
		for r in counts_res:
			item_counts[r["item_group"]] = r["cnt"]

		categories = []
		for g in groups:
			if g.name == "All Item Groups":
				continue
			categories.append({
				"name": g.name,
				"label": g.item_group_name or g.name,
				"parent": g.parent_item_group or "All Item Groups",
				"is_group": bool(g.is_group),
				"product_count": item_counts.get(g.name, 0),
			})

		return respond({
			"success": True,
			"item_groups": [g.name for g in groups if not g.is_group or g.name != "All Item Groups"] or ["Saree"],
			"categories": categories,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_item_group(
	item_group_name: str | None = None,
	parent_item_group: str | None = None,
	is_group: Any = 0,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create a new Item Group in ERPNext nested hierarchy."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(item_group_name or data.get("item_group_name") or data.get("name") or "").strip()
	parent = str(parent_item_group or data.get("parent_item_group") or data.get("parent") or "All Item Groups").strip()
	is_grp = 1 if str(is_group if is_group is not None else data.get("is_group", 0)).lower() in ("true", "1") else 0

	if not name:
		return respond({"success": False, "error": "Item Group name is required."})

	with as_admin():
		if frappe.db.exists("Item Group", name):
			return respond({"success": False, "error": f"Item Group '{name}' already exists."})

		if not frappe.db.exists("Item Group", parent):
			parent = "All Item Groups"

		# Ensure parent has is_group = 1
		if parent != "All Item Groups" and not frappe.db.get_value("Item Group", parent, "is_group"):
			frappe.db.set_value("Item Group", parent, "is_group", 1)

		doc = frappe.new_doc("Item Group")
		doc.item_group_name = name
		doc.parent_item_group = parent
		doc.is_group = is_grp
		doc.insert(ignore_permissions=True)

		return respond({
			"success": True,
			"message": f"Category '{name}' created successfully.",
			"category": {
				"name": doc.name,
				"label": doc.item_group_name,
				"parent": doc.parent_item_group,
				"is_group": bool(doc.is_group),
				"product_count": 0,
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def rename_item_group(
	old_name: str | None = None,
	new_name: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Atomically rename an Item Group in ERPNext cascading across items and child categories."""
	data = parse_payload(payload=None, kwargs=kwargs)
	old = str(old_name or data.get("old_name") or data.get("old") or "").strip()
	new = str(new_name or data.get("new_name") or data.get("new") or "").strip()

	if not old or not new:
		return respond({"success": False, "error": "Both current and new category names are required."})

	if old in ("All Item Groups", "Saree"):
		return respond({"success": False, "error": f"Cannot rename protected system category '{old}'."})

	with as_admin():
		if not frappe.db.exists("Item Group", old):
			return respond({"success": False, "error": f"Category '{old}' does not exist."})
		if frappe.db.exists("Item Group", new):
			return respond({"success": False, "error": f"Category '{new}' already exists."})

		try:
			frappe.rename_doc("Item Group", old, new, merge=False)
			frappe.db.commit()
			return respond({
				"success": True,
				"message": f"Category successfully renamed from '{old}' to '{new}'.",
				"old_name": old,
				"new_name": new,
			})
		except Exception as e:
			frappe.db.rollback()
			return respond({"success": False, "error": f"Failed to rename category: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def move_item_group(
	item_group: str | None = None,
	new_parent: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Reparent / move an Item Group under a new parent node in the hierarchy."""
	data = parse_payload(payload=None, kwargs=kwargs)
	grp = str(item_group or data.get("item_group") or data.get("name") or "").strip()
	parent = str(new_parent or data.get("new_parent") or data.get("parent") or "All Item Groups").strip()

	if not grp:
		return respond({"success": False, "error": "Category name is required."})

	if grp in ("All Item Groups", "Saree"):
		return respond({"success": False, "error": f"Cannot move protected category '{grp}'."})

	if grp == parent:
		return respond({"success": False, "error": "A category cannot be its own parent."})

	with as_admin():
		if not frappe.db.exists("Item Group", grp):
			return respond({"success": False, "error": f"Category '{grp}' does not exist."})
		if not frappe.db.exists("Item Group", parent):
			return respond({"success": False, "error": f"Target parent category '{parent}' does not exist."})

		# Acyclicity check: parent cannot be a descendant of grp
		try:
			from erpnext.setup.doctype.item_group.item_group import get_child_item_groups
			descendants = get_child_item_groups(grp)
			if parent in descendants:
				return respond({"success": False, "error": f"Cannot move '{grp}' inside its own subcategory '{parent}'."})
		except Exception:
			pass

		# Ensure parent has is_group = 1
		if parent != "All Item Groups" and not frappe.db.get_value("Item Group", parent, "is_group"):
			frappe.db.set_value("Item Group", parent, "is_group", 1)

		doc = frappe.get_doc("Item Group", grp)
		doc.parent_item_group = parent
		doc.save(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Successfully moved '{grp}' under '{parent}'.",
			"name": grp,
			"parent": parent,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_item_groups(
	item_groups: list[str] | None = None,
	reassign_to: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Safely delete selected Item Groups with optional reassignment of products and child categories."""
	data = parse_payload(payload=None, kwargs=kwargs)
	raw_groups = item_groups if item_groups is not None else data.get("item_groups") or data.get("names")
	if isinstance(raw_groups, str):
		raw_groups = [g.strip() for g in raw_groups.split(",") if g.strip()]
	reassign = str(reassign_to or data.get("reassign_to") or "").strip()

	m_token = str(kwargs.get("master_token") or data.get("master_token") or "").strip()
	m_pass = str(kwargs.get("master_password") or data.get("master_password") or "").strip()
	from tillpost.api.auth import is_master_authorized
	if not is_master_authorized(m_token, m_pass):
		return respond({
			"success": False,
			"requires_master_control": True,
			"error": "Master Control authorization required to delete categories.",
		})

	if not raw_groups or not isinstance(raw_groups, list):
		return respond({"success": False, "error": "No categories selected for deletion."})

	with as_admin():
		if reassign and not frappe.db.exists("Item Group", reassign):
			return respond({"success": False, "error": f"Reassignment target category '{reassign}' does not exist."})

		deleted = []
		errors = []
		for grp in raw_groups:
			if grp in ("All Item Groups", "All"):
				errors.append(f"Cannot delete protected category '{grp}'.")
				continue

			if not frappe.db.exists("Item Group", grp):
				errors.append(f"Category '{grp}' does not exist.")
				continue

			# Check items belonging to this group
			cnt = frappe.db.count("Item", {"item_group": grp})
			if cnt > 0:
				if reassign:
					frappe.db.set_value("Item", {"item_group": grp}, "item_group", reassign)
				else:
					errors.append(f"Cannot delete '{grp}': contains {cnt} item(s). Reassign them first.")
					continue

			# Check child groups
			children = frappe.get_all("Item Group", filters={"parent_item_group": grp}, pluck="name")
			if children:
				if reassign:
					for child in children:
						doc_child = frappe.get_doc("Item Group", child)
						doc_child.parent_item_group = reassign
						doc_child.save(ignore_permissions=True)
				else:
					errors.append(f"Cannot delete '{grp}': contains {len(children)} child category(ies).")
					continue

			try:
				frappe.delete_doc("Item Group", grp, ignore_permissions=True)
				deleted.append(grp)
			except Exception as e:
				errors.append(f"Failed to delete '{grp}': {str(e)}")

		frappe.db.commit()
		return respond({
			"success": len(deleted) > 0 or len(errors) == 0,
			"deleted": deleted,
			"errors": errors,
			"message": f"Deleted {len(deleted)} category(ies)." + (f" {len(errors)} error(s)." if errors else ""),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def assign_barcode(
	item_code: str | None = None,
	barcode: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Assign a custom or scanned barcode to an Item in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	bcode = str(barcode or data.get("barcode") or "").strip()

	if not code or not bcode:
		return respond({"success": False, "error": "Item code and barcode are required."})

	with as_admin():
		if not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Item '{code}' not found."})

		existing_owner = frappe.db.get_value("Item Barcode", {"barcode": bcode}, "parent")
		if existing_owner and existing_owner != code:
			return respond({"success": False, "error": f"Barcode '{bcode}' already assigned to item '{existing_owner}'."})

		doc = frappe.get_doc("Item", code)
		if not any(b.barcode == bcode for b in doc.barcodes):
			doc.append("barcodes", {"barcode": bcode})
			doc.save(ignore_permissions=True)

		return respond({
			"success": True,
			"message": f"Barcode '{bcode}' assigned to '{code}'.",
			"item_code": code,
			"barcode": bcode,
		})



def next_free_barcode() -> str:
	"""Next unused internal barcode, FER01000 upwards."""
	n = count_records("Item Barcode") + 1000
	while frappe.db.exists("Item Barcode", {"barcode": f"FER{n:05d}"}):
		n += 1
	return f"FER{n:05d}"


def assign_barcode_row(item_code: str, barcode: str) -> None:
	"""Add a barcode to an item without re-saving the item (re-saving a stocked variant or template can be refused)."""
	idx = (frappe.db.count("Item Barcode", {"parent": item_code, "parenttype": "Item"}) or 0) + 1
	frappe.get_doc({
		"doctype": "Item Barcode", "parent": item_code, "parenttype": "Item", "parentfield": "barcodes",
		"idx": idx, "barcode": barcode,
	}).db_insert()

@frappe.whitelist(methods=["POST"], allow_guest=True)
def generate_missing_barcodes(
	item_codes: list[str] | None = None,
	item_group: str | None = None,
	all_missing: Any = False,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Automatically generate and assign barcodes to items lacking them.
	Strictly preserves existing barcodes.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	codes = item_codes if item_codes is not None else data.get("item_codes") or []
	if isinstance(codes, str):
		codes = [c.strip() for c in codes.split(",") if c.strip()]
	group = str(item_group or data.get("item_group") or "").strip()
	do_all = bool(all_missing or data.get("all_missing"))

	with as_admin():
		assigned_items = set(frappe.get_all("Item Barcode", pluck="parent", distinct=True))

		# Product family records (templates) are never sold and re-saving them fails once variants have stock.
		filters: dict[str, Any] = {"disabled": 0, "has_variants": 0}
		if codes:
			filters["name"] = ["in", codes]
		elif group and group not in ("All", "All Item Groups"):
			try:
				from erpnext.setup.doctype.item_group.item_group import get_child_item_groups
				children = get_child_item_groups(group)
				filters["item_group"] = ["in", children] if children else group
			except Exception:
				filters["item_group"] = group
		elif not do_all:
			return respond({"success": False, "error": "No items or category selected, and all_missing is false."})

		candidate_items = frappe.get_all("Item", filters=filters, fields=["name", "item_name"], order_by="creation asc")
		unassigned = [i for i in candidate_items if i.name not in assigned_items]

		if not unassigned:
			return respond({
				"success": True,
				"message": "All selected items already have barcodes. None generated.",
				"generated_count": 0,
				"items": [],
			})

		existing_barcodes = set(frappe.get_all("Item Barcode", pluck="barcode"))
		generated = []
		base_counter = 10001
		for item in unassigned:
			while True:
				candidate_code = f"FER{base_counter:05d}"
				if candidate_code not in existing_barcodes:
					existing_barcodes.add(candidate_code)
					break
				base_counter += 1

			assign_barcode_row(item.name, candidate_code)
			generated.append({
				"item_code": item.name,
				"item_name": item.item_name,
				"barcode": candidate_code,
			})
			base_counter += 1

		frappe.db.commit()
		return respond({
			"success": True,
			"message": f"Successfully generated barcodes for {len(generated)} product(s).",
			"generated_count": len(generated),
			"items": generated,
		})


# The ৳ sign drawn as a tiny vector, like the barcode: the label printer's fonts have no ৳ and it printed
# a black box. Outline taken from Noto Sans Bengali (OFL), U+09F3.
_TAKA_SVG = (
	'<svg viewBox="40 -800 520 820" style="height:0.82em;width:0.55em;vertical-align:-0.06em">'
	'<path fill="currentColor" transform="scale(1,-1)" d="M276 0Q208 0 173.5 42.0Q139 84 139 171V707H190Q190 683 174.5 664.0Q159 645 133 645Q102 645 86.0 664.0Q70 683 70 708Q70 737 89.5 755.0Q109 773 140 773Q175 773 195.5 750.5Q216 728 216 687V163Q216 118 230.0 95.0Q244 72 281 72Q315 72 344.5 90.0Q374 108 396.5 137.5Q419 167 431.5 203.0Q444 239 444 275Q444 307 430.5 323.5Q417 340 380 340L387 400Q421 400 438.5 383.0Q456 366 456 341Q456 313 440.5 290.5Q425 268 389 268Q359 268 338.0 287.0Q317 306 317 339Q317 377 342.5 396.0Q368 415 405 415Q439 415 465.5 398.5Q492 382 507.0 351.5Q522 321 522 277Q522 228 504.0 179.0Q486 130 453.0 89.5Q420 49 375.0 24.5Q330 0 276 0ZM64 486V557H478V486Z"/></svg>'
)


def label_fields(code: str, price_list: str | None) -> tuple[Any, str, float, float, str]:
	"""What a sticker shows: the item, its barcode, MRP (price + the product's VAT), VAT %, supplier code."""
	from tillpost.api.supplier_tag import supplier_code
	from tillpost.api.vat import item_vat_rates

	item_doc = frappe.get_doc("Item", code)
	bcs = [b.barcode for b in item_doc.barcodes if getattr(b, "barcode", None)]
	selling_rate = flt(item_doc.standard_rate, 2)
	if price_list:
		pr = frappe.db.get_value("Item Price", {"item_code": code, "price_list": price_list}, "price_list_rate")
		if pr is not None:
			selling_rate = flt(pr, 2)
	vat = item_vat_rates([code]).get(code, 0.0)
	# Small supplier code after the SKU (which supplier this batch came from, for returns/exchanges).
	return item_doc, bcs[0] if bcs else code, selling_rate * (1 + vat / 100), vat, supplier_code(item_doc.get("tillpost_supplier"))


@frappe.whitelist(methods=["POST", "GET"], allow_guest=True)
def get_barcode_labels_pdf(
	labels: list[dict[str, Any]] | None = None,
	format: str | None = None,
	label_format: str | None = None,
	label_width_mm: float | int | None = 50,
	label_height_mm: float | int | None = 30,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Generate a print-ready barcode sticker sheet/PDF.

	Supported Modes:
	- 'thermal_50x30' (default): Continuous roll or individual sticker feed for dedicated
	  thermal label printers (50mm x 30mm per page).
	- 'a4_sheet': Standard ISO A4 sheet (210mm x 297mm) formatted in 3 columns x 8 rows
	  = 24 labels per sheet with dashed cut borders for ordinary print shops.

	Accepts labels: [{"item_code": "...", "qty": 1}, ...]
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	raw_labels = labels if labels is not None else data.get("labels") or []
	if isinstance(raw_labels, str):
		try:
			raw_labels = json.loads(raw_labels)
		except Exception:
			raw_labels = []

	if not raw_labels or not isinstance(raw_labels, list):
		return respond({"success": False, "error": "No labels provided for generation."})

	output_format = str(format or label_format or data.get("format") or data.get("label_format") or "thermal_50x30").strip().lower()
	is_a4 = output_format in ("a4", "a4_sheet", "a4_grid", "sheet")
	w_mm = cint(label_width_mm or data.get("label_width_mm") or 50)
	h_mm = cint(label_height_mm or data.get("label_height_mm") or 30)

	with as_admin():
		price_list = discover_price_list()
		item_cards = []
		total_labels = 0

		for entry in raw_labels:
			code = str(entry.get("item_code") or "").strip()
			qty = max(1, cint(entry.get("qty") or 1))
			if not code or not frappe.db.exists("Item", code):
				continue

			item_doc, barcode_val, mrp, vat, sup = label_fields(code, price_list)
			price_html = f"MRP: {_TAKA_SVG} {mrp:,.0f}" + (f" <span class='vat'>(incl. VAT {vat:g}%)</span>" if vat else "")
			sku_html = f"SKU: {frappe.utils.escape_html(item_doc.name)}" + (f" &middot; {frappe.utils.escape_html(sup)}" if sup else "")

			if is_a4:
				svg_barcode = encode_code128_svg(barcode_val, height=32, width=160)
				card_template = f"""
				<div class="a4-label">
					<div class="shop-name">TILLPOST</div>
					<div class="item-name">{frappe.utils.escape_html(item_doc.item_name)}</div>
					<div class="sku-text">{sku_html}</div>
					<div class="barcode-container">{svg_barcode}</div>
					<div class="code-text">*{frappe.utils.escape_html(barcode_val)}*</div>
					<div class="price-tag">{price_html}</div>
				</div>
				"""
			else:
				svg_barcode = encode_code128_svg(barcode_val, height=34, width=170)
				card_template = f"""
				<div class="label-page">
					<div class="shop-name">TILLPOST</div>
					<div class="item-name">{frappe.utils.escape_html(item_doc.item_name)}</div>
					<div class="sku-text">{sku_html}</div>
					<div class="barcode-container">{svg_barcode}</div>
					<div class="code-text">*{frappe.utils.escape_html(barcode_val)}*</div>
					<div class="price-tag">{price_html}</div>
				</div>
				"""

			for _ in range(qty):
				total_labels += 1
				item_cards.append(card_template)

		if not item_cards:
			return respond({"success": False, "error": "No valid products found to generate labels."})

		import pdfkit

		if is_a4:
			PAGE_SIZE = 24
			pages_html = []
			for i in range(0, len(item_cards), PAGE_SIZE):
				chunk = item_cards[i:i + PAGE_SIZE]
				pages_html.append(f'<div class="a4-page">{"".join(chunk)}</div>')

			html = f"""<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
  @page {{
    size: A4 portrait;
    margin: 0;
  }}
  * {{
    box-sizing: border-box;
    margin: 0;
    padding: 0;
  }}
  body {{
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
    color: #000;
    background: #fff;
    text-align: center;
    -webkit-print-color-adjust: exact;
  }}
  .a4-page {{
    width: 210mm;
    height: 297mm;
    padding: 8.5mm 8mm;
    box-sizing: border-box;
    page-break-after: always;
    overflow: hidden;
  }}
  .a4-page:last-of-type {{
    page-break-after: avoid;
  }}
  .a4-label {{
    float: left;
    width: 62mm;
    height: 33mm;
    margin: 1mm 1.33mm;
    padding: 1.2mm 1.5mm;
    box-sizing: border-box;
    border: 0.5pt dashed #bbb;
    border-radius: 1mm;
    text-align: center;
    overflow: hidden;
    page-break-inside: avoid;
  }}
  .shop-name {{
    font-size: 7.5pt;
    font-weight: 900;
    letter-spacing: 1.2px;
    color: #E11D48;
    line-height: 1;
  }}
  .item-name {{
    font-size: 6.5pt;
    font-weight: bold;
    color: #111;
    line-height: 1.1;
    max-height: 3.8mm;
    overflow: hidden;
    white-space: nowrap;
    text-overflow: ellipsis;
    margin-top: 0.5mm;
  }}
  .sku-text {{
    font-size: 5.5pt;
    color: #555;
    line-height: 1;
  }}
  .barcode-container {{
    margin: 0.5mm auto;
    line-height: 0;
    text-align: center;
  }}
  .barcode-container svg {{
    display: inline-block;
    max-width: 48mm;
    height: 8mm;
  }}
  .code-text {{
    font-family: monospace;
    font-size: 5.5pt;
    letter-spacing: 0.8px;
    font-weight: bold;
    color: #222;
    line-height: 1;
  }}
  .price-tag {{
    font-size: 7.5pt;
    font-weight: 900;
    color: #000;
    border-top: 0.5px solid #222;
    padding-top: 0.5mm;
    margin: 0.5mm auto 0;
    width: 85%;
    line-height: 1;
  }}
</style>
</head>
<body>
{"".join(pages_html)}
</body>
</html>"""

			pdf_options = {
				"page-size": "A4",
				"orientation": "Portrait",
				"margin-top": "0mm",
				"margin-bottom": "0mm",
				"margin-left": "0mm",
				"margin-right": "0mm",
				"encoding": "UTF-8",
				"quiet": None,
			}
			page_count = len(pages_html)
		else:
			html = f"""<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<style>
  @page {{
    size: {w_mm}mm {h_mm}mm;
    margin: 0;
  }}
  * {{
    box-sizing: border-box;
    margin: 0;
    padding: 0;
  }}
  body {{
    font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
    color: #000;
    background: #fff;
    text-align: center;
    -webkit-print-color-adjust: exact;
  }}
  .label-page {{
    width: {w_mm - 2}mm;
    height: {h_mm - 2}mm;
    margin: 0 auto;
    padding: 0.5mm 1mm;
    page-break-after: always;
    page-break-inside: avoid;
    overflow: hidden;
  }}
  .shop-name {{
    font-size: 7.5pt;
    font-weight: 900;
    letter-spacing: 1.5px;
    color: #E11D48;
    line-height: 1.1;
  }}
  .item-name {{
    font-size: 6.5pt;
    font-weight: bold;
    color: #111;
    line-height: 1.1;
    max-height: 3.5mm;
    overflow: hidden;
    white-space: nowrap;
    text-overflow: ellipsis;
    margin-top: 0.5mm;
  }}
  .sku-text {{
    font-size: 5.5pt;
    color: #555;
    line-height: 1.1;
  }}
  .barcode-container {{
    margin: 0.5mm auto;
    line-height: 0;
    text-align: center;
  }}
  .barcode-container svg {{
    display: inline-block;
    max-width: {w_mm - 6}mm;
    height: 9mm;
  }}
  .code-text {{
    font-family: monospace;
    font-size: 5.5pt;
    letter-spacing: 1px;
    font-weight: bold;
    color: #222;
    line-height: 1;
  }}
  .price-tag {{
    font-size: 7.5pt;
    font-weight: 900;
    color: #000;
    border-top: 0.5px solid #222;
    padding-top: 0.5mm;
    margin: 0.5mm auto 0;
    width: 85%;
    line-height: 1.1;
  }}
</style>
</head>
<body>
{"".join(item_cards)}
</body>
</html>"""

			pdf_options = {
				"page-width": f"{w_mm}mm",
				"page-height": f"{h_mm}mm",
				"margin-top": "1mm",
				"margin-bottom": "1mm",
				"margin-left": "1mm",
				"margin-right": "1mm",
				"encoding": "UTF-8",
				"quiet": None,
			}
			page_count = total_labels

		pdf_bytes = pdfkit.from_string(html, False, options=pdf_options)
		b64_pdf = base64.b64encode(pdf_bytes).decode("utf-8")

		return respond({
			"success": True,
			"format": "a4_sheet" if is_a4 else "thermal_50x30",
			"label_count": total_labels,
			"page_count": page_count,
			"labels_per_page": 24 if is_a4 else 1,
			"pdf_base64": b64_pdf,
			"message": (
				f"Generated {total_labels} label(s) across {page_count} A4 sheet(s) (24 labels/sheet)."
				if is_a4
				else f"Generated {total_labels} label(s) across {w_mm}x{h_mm}mm thermal label format."
			),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_product(
	item_code: str | None = None,
	permanent: Any = False,
	force_deactivate: Any = False,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Safely delete an Item in ERPNext or deactivate it if transactions/links exist, with master purge support."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	is_perm = bool(permanent or data.get("permanent"))
	deact = bool(force_deactivate or data.get("force_deactivate"))
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()

	if not code:
		return respond({"success": False, "error": "Item code is required."})

	with as_admin():
		if not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Item '{code}' not found."})

		# If explicit deactivate requested
		if deact:
			frappe.db.set_value("Item", code, "disabled", 1)
			frappe.db.commit()
			return respond({
				"success": True,
				"deactivated": True,
				"message": f"Product '{code}' has been disabled/deactivated.",
			})

		# Master Administrator Permanent Purge
		if is_perm:
			from tillpost.api.auth import is_master_authorized
			if not is_master_authorized(m_token, m_pass):
				return respond({
					"success": False,
					"requires_master_control": True,
					"error": "Master Control authorization required for permanent deletion.",
				})

			# If verified demo item, execute nuclear purge
			if is_verified_demo_item(code):
				res = purge_item_nuclear(code)
				frappe.db.commit()
				return respond({
					"success": True,
					"deleted": True,
					"permanent": True,
					"is_demo": True,
					"message": f"Demo product '{code}' and all {res['vouchers_purged']} linked demo vouchers permanently purged.",
				})

			reasons = check_item_dependencies(code)
			if reasons:
				frappe.db.set_value("Item", code, "disabled", 1)
				frappe.db.commit()
				return respond({
					"success": True,
					"deactivated": True,
					"blocked": True,
					"reasons": reasons,
					"message": f"Historical data detected on real product '{code}'. It has been safely deactivated instead of deleted to protect accounting integrity.",
				})

			try:
				prices = frappe.get_all("Item Price", filters={"item_code": code}, pluck="name")
				for p in prices:
					frappe.delete_doc("Item Price", p, ignore_permissions=True)

				barcodes = frappe.get_all("Item Barcode", filters={"parent": code}, pluck="name")
				for b in barcodes:
					frappe.delete_doc("Item Barcode", b, ignore_permissions=True)

				bins = frappe.get_all("Bin", filters={"item_code": code}, pluck="name")
				for bn in bins:
					frappe.delete_doc("Bin", bn, ignore_permissions=True)

				frappe.delete_doc("Item", code, force=True, ignore_permissions=True)
				frappe.db.commit()
				return respond({
					"success": True,
					"deleted": True,
					"permanent": True,
					"message": f"Product '{code}' has been permanently deleted from ERPNext master database.",
				})
			except Exception as e:
				frappe.db.rollback()
				return respond({"success": False, "error": f"Failed to permanently purge product: {str(e)}"})

		# Normal safe deletion, fallback to deactivation if linked
		try:
			prices = frappe.get_all("Item Price", filters={"item_code": code}, pluck="name")
			for p in prices:
				frappe.delete_doc("Item Price", p, ignore_permissions=True)

			frappe.delete_doc("Item", code, ignore_permissions=True)
			frappe.db.commit()
			return respond({
				"success": True,
				"deleted": True,
				"message": f"Product '{code}' permanently deleted.",
			})
		except frappe.LinkExistsError:
			frappe.db.rollback()
			frappe.db.set_value("Item", code, "disabled", 1)
			frappe.db.commit()
			return respond({
				"success": True,
				"deactivated": True,
				"message": f"Product '{code}' has historical transactions or links. It has been safely deactivated instead of deleted to protect accounting integrity.",
			})
		except Exception as e:
			frappe.db.rollback()
			return respond({"success": False, "error": f"Failed to delete product: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def restore_product(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Reactivate an archived/disabled product in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or data.get("id") or "").strip()
	if not code:
		return respond({"success": False, "error": "Item code is required."})

	with as_admin():
		if not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Product '{code}' not found."})
		frappe.db.set_value("Item", code, "disabled", 0)
		frappe.db.commit()
		return respond({
			"success": True,
			"message": f"Product '{code}' has been reactivated and restored to active catalog.",
		})


def assert_test_sandbox_environment() -> None:
	"""Triple-lock server-side environment guard to ensure Factory Reset can ONLY execute
	on an explicitly designated TEST sandbox site. Never on production."""
	env = frappe.conf.get("tillpost_environment")
	if env != "sandbox":
		frappe.throw(
			f"CRITICAL SAFETY VIOLATION: Factory Reset is strictly restricted to designated TEST sandbox environments. Server environment is: '{env}'.",
			exc=frappe.PermissionError,
		)
	if not frappe.conf.get("allow_tests"):
		frappe.throw(
			"CRITICAL SAFETY VIOLATION: Factory Reset requires 'allow_tests': true in site_config.json.",
			exc=frappe.PermissionError,
		)
	site_name = (frappe.local.site or "").lower()
	db_name = (frappe.conf.get("db_name") or "").lower()
	if "prod" in site_name or "prod" in db_name:
		frappe.throw(
			f"CRITICAL SAFETY VIOLATION: Factory Reset blocked on production site '{site_name}' / database '{db_name}'.",
			exc=frappe.PermissionError,
		)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_demo_data_summary(**kwargs: Any) -> dict[str, Any]:
	"""Audit and return summary count of synthetic test items, groups, transactions, customers, suppliers, and staff in TEST sandbox."""
	assert_test_sandbox_environment()

	CANONICAL_GROUPS = {
		"All Item Groups", "1 Piece", "2 Piece", "Kameez", "Kurti", "Pant",
		"Shirt", "Skirt", "Undergarments", "Bra", "Panty", "Western Clothes"
	}

	with as_admin():
		all_items = frappe.get_all("Item", fields=["name", "item_name", "item_group"])
		all_groups = frappe.get_all("Item Group", pluck="name")
		non_canonical_groups = [g for g in all_groups if g not in CANONICAL_GROUPS]

		sinv_count = frappe.db.sql("SELECT COUNT(*) FROM `tabSales Invoice`")[0][0]
		pinv_count = frappe.db.sql("SELECT COUNT(*) FROM `tabPurchase Invoice`")[0][0]
		pe_count = frappe.db.sql("SELECT COUNT(*) FROM `tabPayment Entry`")[0][0]
		jv_count = frappe.db.sql("SELECT COUNT(*) FROM `tabJournal Entry`")[0][0]
		ste_count = frappe.db.sql("SELECT COUNT(*) FROM `tabStock Entry`")[0][0]
		reco_count = frappe.db.sql("SELECT COUNT(*) FROM `tabStock Reconciliation`")[0][0]
		sle_count = frappe.db.sql("SELECT COUNT(*) FROM `tabStock Ledger Entry`")[0][0]
		gl_count = frappe.db.sql("SELECT COUNT(*) FROM `tabGL Entry`")[0][0]
		cash_session_count = frappe.db.sql("SELECT COUNT(*) FROM `tabTillpost Cash Session`")[0][0]

		test_customers_count = frappe.db.sql("SELECT COUNT(*) FROM `tabCustomer` WHERE name != 'Walk-in Customer'")[0][0]
		test_suppliers_count = frappe.db.sql("SELECT COUNT(*) FROM `tabSupplier`")[0][0]
		test_employees_count = frappe.db.sql("SELECT COUNT(*) FROM `tabEmployee` WHERE name NOT IN ('HR-EMP-00002', 'HR-EMP-00003')")[0][0]

		pins_count = frappe.db.sql("""
			SELECT COUNT(*) FROM `tabDefaultValue`
			WHERE (defkey LIKE 'tillpost_pin_%' OR defkey LIKE 'tillpost_staff_permissions_%')
			  AND defkey NOT LIKE '%HR-EMP-00002%'
			  AND defkey NOT LIKE '%HR-EMP-00003%'
		""")[0][0]

		has_demo = bool(
			all_items or non_canonical_groups or sinv_count or pinv_count or pe_count or jv_count
			or ste_count or reco_count or cash_session_count or test_customers_count
			or test_suppliers_count or test_employees_count
		)

		return respond({
			"success": True,
			"has_demo_data": has_demo,
			"summary": {
				"demo_items_count": len(all_items),
				"demo_items": all_items,
				"demo_item_groups_count": len(non_canonical_groups),
				"demo_item_groups": non_canonical_groups,
				"sales_invoices_count": sinv_count,
				"purchase_invoices_count": pinv_count,
				"payment_entries_count": pe_count,
				"journal_entries_count": jv_count,
				"stock_entries_count": ste_count,
				"stock_reconciliations_count": reco_count,
				"cash_sessions_count": cash_session_count,
				"stock_ledger_entries_count": sle_count,
				"gl_entries_count": gl_count,
				"test_customers_count": test_customers_count,
				"test_suppliers_count": test_suppliers_count,
				"test_employees_count": test_employees_count,
				"orphaned_pins_count": pins_count,
				"preserved_records": {
					"company": "Demo Shop",
					"default_warehouse": "Stores - DS",
					"default_customer": "Walk-in Customer",
					"preserved_cashiers": ["Cashier One (HR-EMP-00002)", "Cashier Two (HR-EMP-00003)"],
					"canonical_groups_count": len(CANONICAL_GROUPS),
				},
			},
			"message": (
				f"Found {len(all_items)} test items, {len(non_canonical_groups)} test groups, "
				f"{sinv_count + pinv_count + pe_count + jv_count + ste_count + reco_count} transactions, "
				f"{cash_session_count} cash sessions, {test_customers_count} test customers, "
				f"{test_suppliers_count} test suppliers, and {test_employees_count} test employees."
			),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def purge_verified_demo_data(
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Master Control administrative endpoint to permanently execute Factory Reset of the TEST Sandbox.
	Clears all synthetic test items, transactions, cash sessions, test customers, and duplicate staff
	while strictly preserving company structure, chart of accounts, default warehouse, and canonical cashiers."""
	assert_test_sandbox_environment()

	data = parse_payload(payload=None, kwargs=kwargs)
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()

	from tillpost.api.auth import is_master_authorized
	if not is_master_authorized(m_token, m_pass):
		return respond({
			"success": False,
			"requires_master_control": True,
			"error": "Master Control authorization required to execute Factory Reset of TEST Sandbox.",
		})

	with as_admin():
		# Step 1: Cancellation (set docstatus = 2)
		vouchers = [
			"Payment Entry", "Sales Invoice", "Purchase Invoice",
			"Journal Entry", "Stock Entry", "Stock Reconciliation", "Delivery Note"
		]
		for v in vouchers:
			frappe.db.sql(f"UPDATE `tab{v}` SET docstatus = 2 WHERE docstatus = 1")

		# Step 2: Clear transaction child & parent tables in reverse dependency order
		tables_to_clear = [
			"tabPayment Entry Reference", "tabPayment Entry",
			"tabJournal Entry Account", "tabJournal Entry",
			"tabSales Invoice Item", "tabSales Invoice Payment", "tabSales Taxes and Charges", "tabSales Invoice",
			"tabPurchase Invoice Item", "tabPurchase Taxes and Charges", "tabPurchase Invoice",
			"tabStock Entry Detail", "tabStock Entry",
			"tabStock Reconciliation Item", "tabStock Reconciliation",
			"tabDelivery Note Item", "tabDelivery Note",
			"tabGL Entry", "tabStock Ledger Entry", "tabBin",
			"tabTillpost Cash Session",
			"tabItem Price", "tabItem Barcode", "tabItem"
		]
		deleted_counts = {}
		for t in tables_to_clear:
			cnt = frappe.db.sql(f"SELECT count(*) FROM `{t}`")[0][0]
			frappe.db.sql(f"DELETE FROM `{t}`")
			deleted_counts[t] = cnt

		# Step 3: Canonical Item Groups
		CANONICAL_GROUPS = {
			"All Item Groups", "1 Piece", "2 Piece", "Kameez", "Kurti", "Pant",
			"Shirt", "Skirt", "Undergarments", "Bra", "Panty", "Western Clothes"
		}
		purged_grps = []
		for grp in frappe.db.sql_list("SELECT name FROM `tabItem Group`"):
			if grp not in CANONICAL_GROUPS:
				frappe.db.sql("DELETE FROM `tabItem Group` WHERE name = %s", grp)
				purged_grps.append(grp)

		from tillpost.setup.seeding import seed_shop_taxonomy
		seed_shop_taxonomy()

		# Step 4: Test Customers (preserve 'Walk-in Customer')
		test_custs = frappe.db.sql_list("SELECT name FROM `tabCustomer` WHERE name != 'Walk-in Customer'")
		if test_custs:
			frappe.db.sql("DELETE FROM `tabDynamic Link` WHERE link_doctype = 'Customer' AND link_name IN %(custs)s", {"custs": tuple(test_custs)})
			frappe.db.sql("DELETE FROM `tabCustomer` WHERE name != 'Walk-in Customer'")

		# Step 5: Test Suppliers
		frappe.db.sql("DELETE FROM `tabDynamic Link` WHERE link_doctype = 'Supplier'")
		frappe.db.sql("DELETE FROM `tabSupplier`")

		# Step 6: Test Employees (preserve HR-EMP-00002, HR-EMP-00003)
		test_emps = frappe.db.sql_list("SELECT name FROM `tabEmployee` WHERE name NOT IN ('HR-EMP-00002', 'HR-EMP-00003')")
		if test_emps:
			frappe.db.sql("DELETE FROM `tabDynamic Link` WHERE link_doctype = 'Employee' AND link_name IN %(emps)s", {"emps": tuple(test_emps)})
			frappe.db.sql("DELETE FROM `tabEmployee` WHERE name NOT IN ('HR-EMP-00002', 'HR-EMP-00003')")

		# Step 7: Clean Staff PINs and permissions in tabDefaultValue
		frappe.db.sql("""
			DELETE FROM `tabDefaultValue`
			WHERE (defkey LIKE 'tillpost_pin_%' OR defkey LIKE 'tillpost_staff_permissions_%')
			  AND defkey NOT LIKE '%HR-EMP-00002%'
			  AND defkey NOT LIKE '%HR-EMP-00003%'
		""")

		# Step 8: Reset test naming series
		TEST_SERIES_RESET_ZERO = [
			"ACC-SINV-2026-", "ACC-PINV-2026-", "ACC-PAY-2026-", "ACC-JV-2026-",
			"ACC-GLE-2026-", "MAT-STE-2026-", "MAT-RECO-2026-", "MAT-SLE-2026-",
			"PUR-ORD-2026-", "SAL-ORD-2026-",
			"FER-TESTKURT-", "FER-TESTPANT-", "FER-CASUALDE-", "FER-AAAAA-"
		]
		for s in TEST_SERIES_RESET_ZERO:
			frappe.db.sql("UPDATE `tabSeries` SET current = 0 WHERE name = %s", s)
		frappe.db.sql("UPDATE `tabSeries` SET current = 3 WHERE name = 'HR-EMP-'")

		frappe.db.commit()

		total_tx = (
			deleted_counts.get("tabSales Invoice", 0)
			+ deleted_counts.get("tabPurchase Invoice", 0)
			+ deleted_counts.get("tabPayment Entry", 0)
			+ deleted_counts.get("tabJournal Entry", 0)
			+ deleted_counts.get("tabStock Entry", 0)
		)

		return respond({
			"success": True,
			"deleted_counts": deleted_counts,
			"purged_groups": purged_grps,
			"purged_customers_count": len(test_custs),
			"purged_suppliers_count": len(frappe.db.sql_list("SELECT name FROM `tabSupplier`")),
			"purged_employees_count": len(test_emps),
			"message": (
				f"Successfully executed Factory Reset on TEST Sandbox: "
				f"purged {deleted_counts.get('tabItem', 0)} items, "
				f"{total_tx} transactions, "
				f"{deleted_counts.get('tabTillpost Cash Session', 0)} cash sessions, "
				f"{len(test_custs)} customers, and {len(test_emps)} staff."
			),
		})


# Alias for explicit naming
factory_reset_test_sandbox = purge_verified_demo_data
get_sandbox_reset_summary = get_demo_data_summary


# =============================================================================
# PRODUCT ATTRIBUTES & TEMPLATE / VARIANT MANAGEMENT
# =============================================================================

def ensure_standard_attributes() -> None:
	"""Ensure standard attributes (Size, Colour, Quality) and default Brands exist in ERPNext."""
	with as_admin():
		# 1. Standard Brands
		standard_brands = ["Company A", "Company B", "Aarong", "Tillpost Standard"]
		for b_name in standard_brands:
			if not frappe.db.exists("Brand", b_name):
				try:
					b_doc = frappe.new_doc("Brand")
					b_doc.brand = b_name
					b_doc.insert(ignore_permissions=True)
				except Exception:
					pass

		# 2. Item Attributes
		standard_attrs = {
			"Size": [
				("Extra Small", "XS"),
				("Small", "S"),
				("Medium", "M"),
				("Large", "L"),
				("Extra Large", "XL"),
				("2XL", "XXL"),
				("Free Size", "FS"),
			],
			"Colour": [
				("Black", "BLK"),
				("Blue", "BLU"),
				("Green", "GRE"),
				("Red", "RED"),
				("White", "WHI"),
				("Maroon", "MRN"),
				("Navy", "NAV"),
				("Pink", "PNK"),
				("Yellow", "YEL"),
			],
			"Quality": [
				("Standard", "STD"),
				("Premium", "PREM"),
				("Luxury", "LUX"),
			],
		}

		for attr_name, vals in standard_attrs.items():
			if not frappe.db.exists("Item Attribute", attr_name):
				try:
					attr_doc = frappe.new_doc("Item Attribute")
					attr_doc.attribute_name = attr_name
					for val, abbr in vals:
						attr_doc.append("item_attribute_values", {"attribute_value": val, "abbr": abbr})
					attr_doc.insert(ignore_permissions=True)
				except Exception:
					pass
			else:
				# Ensure individual values exist
				existing_vals = frappe.get_all(
					"Item Attribute Value",
					filters={"parent": attr_name},
					pluck="attribute_value",
				)
				missing_vals = [v for v in vals if v[0] not in existing_vals]
				if missing_vals:
					attr_doc = frappe.get_doc("Item Attribute", attr_name)
					for val, abbr in missing_vals:
						attr_doc.append("item_attribute_values", {"attribute_value": val, "abbr": abbr})
					attr_doc.save(ignore_permissions=True)

		frappe.db.commit()


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_product_meta(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve available Brands, Item Groups, and Item Attributes with their values."""
	try:
		ensure_standard_attributes()
	except Exception:
		pass

	with as_admin():
		brands = frappe.get_all("Brand", pluck="name", order_by="name asc")

		# Item Groups (leaf categories preferred)
		from tillpost.api.size_profiles import sellable_item_groups
		item_groups = sellable_item_groups()

		attributes: dict[str, list[dict[str, str]]] = {}
		attr_docs = frappe.get_all("Item Attribute", fields=["name"], order_by="name asc")

		from tillpost.api.size_profiles import (
			canonicalize_size,
			get_canonical_abbr,
			get_size_profiles_config,
			get_sizes_for_category,
		)

		for ad in attr_docs:
			vals = frappe.get_all(
				"Item Attribute Value",
				filters={"parent": ad.name},
				fields=["attribute_value", "abbr"],
				order_by="idx asc",
			)
			if ad.name == "Size":
				seen_canons: set[str] = set()
				size_list: list[dict[str, str]] = []
				for v in vals:
					canon = canonicalize_size(v.attribute_value)
					if canon and canon not in seen_canons:
						seen_canons.add(canon)
						size_list.append({
							"value": canon,
							"abbr": v.abbr or get_canonical_abbr(canon),
						})
				attributes[ad.name] = size_list
			else:
				attributes[ad.name] = [
					{"value": v.attribute_value, "abbr": v.abbr or v.attribute_value[:3].upper()}
					for v in vals
				]

		sp_config = get_size_profiles_config()
		profiles = sp_config.get("profiles", {})
		category_profiles = sp_config.get("category_profiles", {})

		all_categories = list(set(item_groups) | set(category_profiles.keys()))
		all_categories.sort()

		category_sizes: dict[str, list[dict[str, str]]] = {
			cat: get_sizes_for_category(cat)
			for cat in all_categories
		}

		formatted_profiles: dict[str, list[dict[str, str]]] = {
			p_name: [
				{"value": canonicalize_size(str(s)), "abbr": get_canonical_abbr(str(s))}
				for s in sizes
			]
			for p_name, sizes in profiles.items()
		}

		return respond({
			"success": True,
			"brands": brands,
			"item_groups": item_groups,
			"categories": item_groups,
			"attributes": attributes,
			"size_profiles": formatted_profiles,
			"category_profiles": category_profiles,
			"category_sizes": category_sizes,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_brand(brand_name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Create a new Brand in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	b_name = str(brand_name or data.get("brand_name") or data.get("brand") or "").strip()
	if not b_name:
		return respond({"success": False, "error": "Brand name is required."})

	with as_admin():
		if frappe.db.exists("Brand", b_name):
			return respond({"success": True, "brand": b_name, "message": f"Brand '{b_name}' already exists."})

		b_doc = frappe.new_doc("Brand")
		b_doc.brand = b_name
		b_doc.insert(ignore_permissions=True)
		return respond({"success": True, "brand": b_name, "message": f"Brand '{b_name}' created successfully."})


def _unique_code(val_str: str, taken: set[str], requested_abbr: str | None = None) -> str:
	"""Short code for an attribute value: first 3 letters, or XX1, XX2… when another value already has them."""
	base = "".join(ch for ch in (requested_abbr or val_str[:3]) if ch.isalnum()).upper() or "VAL"
	cand, idx = base, 1
	while cand in taken:
		cand = f"{base[:2]}{idx}"
		idx += 1
	return cand


def _get_unique_abbr(attr_doc, val_str: str, requested_abbr: str | None = None) -> str:
	existing_abbrs = {str(getattr(row, "abbr", "")).upper() for row in getattr(attr_doc, "item_attribute_values", []) if getattr(row, "abbr", None)}
	return _unique_code(val_str, existing_abbrs, requested_abbr)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_attribute_value(
	attribute: str | None = None,
	value: str | None = None,
	abbr: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Add a new value to an existing Item Attribute."""
	data = parse_payload(payload=None, kwargs=kwargs)
	attr_name = str(attribute or data.get("attribute") or "").strip()
	val_str = str(value or data.get("value") or "").strip()
	req_abbr = str(abbr or data.get("abbr") or "").strip() or None

	if not attr_name:
		return respond({"success": False, "error": "Attribute name is required."})
	if not val_str:
		return respond({"success": False, "error": "Attribute value is required."})

	with as_admin():
		if not frappe.db.exists("Item Attribute", attr_name):
			try:
				attr_doc = frappe.new_doc("Item Attribute")
				attr_doc.attribute_name = attr_name
				abbr_str = _get_unique_abbr(attr_doc, val_str, req_abbr)
				attr_doc.append("item_attribute_values", {"attribute_value": val_str, "abbr": abbr_str})
				attr_doc.insert(ignore_permissions=True)
				return respond({
					"success": True,
					"attribute": attr_name,
					"value": val_str,
					"abbr": abbr_str,
					"message": f"Created '{attr_name}' with value '{val_str}'.",
				})
			except Exception as e:
				return respond({"success": False, "error": str(e)})

		existing = frappe.db.get_value(
			"Item Attribute Value",
			{"parent": attr_name, "attribute_value": val_str},
			["name", "abbr"],
			as_dict=True,
		)
		if existing:
			return respond({"success": True, "attribute": attr_name, "value": val_str, "abbr": existing.get("abbr", ""), "message": "Value already exists."})

		doc = frappe.get_doc("Item Attribute", attr_name)
		abbr_str = _get_unique_abbr(doc, val_str, req_abbr)
		doc.append("item_attribute_values", {"attribute_value": val_str, "abbr": abbr_str})
		doc.save(ignore_permissions=True)

		return respond({
			"success": True,
			"attribute": attr_name,
			"value": val_str,
			"abbr": abbr_str,
			"message": f"Added '{val_str}' ({abbr_str}) to '{attr_name}'.",
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_product_templates(
	search: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Product Templates (has_variants = 1) with variant counts."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {"has_variants": 1}
		or_filters = None
		if q_search:
			or_filters = [
				["Item", "name", "like", f"%{q_search}%"],
				["Item", "item_name", "like", f"%{q_search}%"],
			]

		total_count = count_records("Item", filters=filters, or_filters=or_filters)
		items = frappe.get_all(
			"Item",
			filters=filters,
			or_filters=or_filters,
			fields=["name", "item_name", "item_group", "brand", "description"],
			order_by="creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		templates = []
		for t in items:
			variant_count = frappe.db.count("Item", filters={"variant_of": t.name})
			t_attrs = frappe.get_all(
				"Item Variant Attribute",
				filters={"parent": t.name},
				pluck="attribute",
			)
			templates.append({
				"template_code": t.name,
				"template_name": t.item_name,
				"item_group": t.item_group,
				"brand": t.brand or "",
				"description": t.description or "",
				"attributes": t_attrs,
				"variants_count": variant_count,
			})

		return respond({
			"success": True,
			"templates": templates,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def preview_template_variants(
	template_name: str | None = None,
	item_group: str | None = None,
	brand: str | None = None,
	attributes: Any = None,
	buying_price: float | None = None,
	selling_price: float | None = None,
	code_prefix: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Generate a preview list of variant combinations from selected attribute values."""
	data = parse_payload(payload=None, kwargs=kwargs)
	t_name = str(template_name or data.get("template_name") or "").strip()
	group = str(item_group or data.get("item_group") or "Saree").strip()
	b_brand = str(brand or data.get("brand") or "").strip()
	raw_attrs = attributes if attributes is not None else data.get("attributes", {})
	b_price = flt(buying_price or data.get("buying_price") or 0.0, 2)
	s_price = flt(selling_price or data.get("selling_price") or 0.0, 2)
	prefix = str(code_prefix or data.get("code_prefix") or "").strip()

	if isinstance(raw_attrs, str):
		try:
			raw_attrs = json.loads(raw_attrs)
		except Exception:
			raw_attrs = {}

	if not t_name:
		return respond({"success": False, "error": "Template name is required."})

	from tillpost.api.utils import code_stem
	prefix = "".join(c for c in prefix.upper() if c.isascii() and (c.isalnum() or c == "-")).strip("-")
	if not prefix or prefix == "FER":
		prefix = f"FER-{code_stem(t_name)}"

	with as_admin():
		active_attrs = {k: v for k, v in raw_attrs.items() if v and isinstance(v, list)}
		if not active_attrs:
			return respond({"success": False, "error": "Please select at least one attribute value to generate variants."})

		from tillpost.api.size_profiles import validate_size_for_category, canonicalize_size
		if "Size" in active_attrs:
			canon_sizes = []
			for s in active_attrs["Size"]:
				is_valid, err_msg = validate_size_for_category(group, str(s))
				if not is_valid:
					return respond({"success": False, "error": err_msg})
				canon_sizes.append(canonicalize_size(str(s)))
			active_attrs["Size"] = canon_sizes

		abbr_map: dict[str, dict[str, str]] = {}
		for attr_name in active_attrs:
			abbr_records = frappe.get_all(
				"Item Attribute Value",
				filters={"parent": attr_name},
				fields=["attribute_value", "abbr"],
			)
			abbr_map[attr_name] = {
				r.attribute_value: r.abbr or r.attribute_value[:3].upper()
				for r in abbr_records
			}
			# Values new to the shop get a short code no other value uses (Tea + Teal must not share "TEA").
			for val in active_attrs[attr_name]:
				if val not in abbr_map[attr_name]:
					taken = {a.upper() for a in abbr_map[attr_name].values()}
					abbr_map[attr_name][val] = _unique_code(val, taken)

		keys = list(active_attrs.keys())
		lists = [active_attrs[k] for k in keys]
		import itertools
		combinations = list(itertools.product(*lists))

		existing_bc_count = count_records("Item Barcode")
		base_seq = 1000 + existing_bc_count

		variants_preview = []
		for idx, combo in enumerate(combinations):
			combo_dict = {keys[i]: combo[i] for i in range(len(keys))}
			abbrs = []
			for k in keys:
				val = combo_dict[k]
				abbrs.append(abbr_map.get(k, {}).get(val, val[:3].upper()))

			sku_suffix = "-".join(abbrs)
			variant_code = f"{prefix}-{sku_suffix}".upper()
			variant_name = f"{t_name} - " + " - ".join(f"{combo_dict[k]}" for k in keys)
			if b_brand:
				variant_name = f"{t_name} ({b_brand}) - " + " - ".join(f"{combo_dict[k]}" for k in keys)

			# Skip barcodes already in use instead of suggesting a duplicate the save would reject.
			while frappe.db.exists("Item Barcode", {"barcode": f"FER{base_seq + idx:05d}"}):
				base_seq += 1
			suggested_bc = f"FER{base_seq + idx:05d}"
			code_exists = frappe.db.exists("Item", variant_code) is not None
			bc_exists = frappe.db.exists("Item Barcode", {"barcode": suggested_bc}) is not None

			variants_preview.append({
				"item_code": variant_code,
				"item_name": variant_name,
				"brand": b_brand,
				"attributes": combo_dict,
				"barcode": suggested_bc,
				"buying_price": b_price,
				"selling_price": s_price,
				"is_selected": not code_exists,
				"code_exists": code_exists,
				"barcode_exists": bc_exists,
			})

		return respond({
			"success": True,
			"template_name": t_name,
			"code_prefix": prefix,
			"item_group": group,
			"brand": b_brand,
			"total_combinations": len(variants_preview),
			"variants": variants_preview,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_product_template_with_variants(
	template_name: str | None = None,
	template_code: str | None = None,
	item_group: str | None = None,
	brand: str | None = None,
	description: str | None = None,
	attributes: list[str] | None = None,
	variants: list[dict[str, Any]] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create or update a Product Template (has_variants = 1) and create selected variants in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	t_name = str(template_name or data.get("template_name") or "").strip()
	t_code = str(template_code or data.get("template_code") or "").strip()
	group = str(item_group or data.get("item_group") or "Saree").strip()
	t_brand = str(brand or data.get("brand") or "").strip()
	desc = str(description or data.get("description") or "").strip()
	raw_attrs = attributes if attributes is not None else data.get("attributes", [])
	raw_variants = variants if variants is not None else data.get("variants", [])

	if not t_name:
		return respond({"success": False, "error": "Template name is required."})

	if not raw_variants or not isinstance(raw_variants, list):
		return respond({"success": False, "error": "At least one variant must be selected for creation."})

	if not t_code:
		clean_name = "".join(c for c in t_name.upper() if c.isalnum())[:8]
		t_code = f"TMPL-{clean_name}"

	ensure_standard_attributes()

	with as_admin():
		if not frappe.db.exists("Item Group", group):
			group = "All Item Groups"

		if t_brand and not frappe.db.exists("Brand", t_brand):
			try:
				b_doc = frappe.new_doc("Brand")
				b_doc.brand = t_brand
				b_doc.insert(ignore_permissions=True)
			except Exception:
				pass

		from tillpost.api.size_profiles import validate_size_for_category, canonicalize_size
		for v in raw_variants:
			v_attrs = v.get("attributes", {})
			if isinstance(v_attrs, dict) and "Size" in v_attrs and v_attrs["Size"]:
				is_valid, err_msg = validate_size_for_category(group, str(v_attrs["Size"]))
				if not is_valid:
					return respond({"success": False, "error": err_msg})
				v_attrs["Size"] = canonicalize_size(str(v_attrs["Size"]))

		# Ensure all attributes and values referenced exist
		for v in raw_variants:
			v_attrs = v.get("attributes", {})
			if isinstance(v_attrs, dict):
				for attr_k, attr_v in v_attrs.items():
					if attr_k and attr_v:
						if not frappe.db.exists("Item Attribute", attr_k):
							try:
								new_attr = frappe.new_doc("Item Attribute")
								new_attr.attribute_name = attr_k
								new_attr.append("item_attribute_values", {
									"attribute_value": str(attr_v),
									"abbr": str(attr_v)[:3].upper(),
								})
								new_attr.insert(ignore_permissions=True)
							except Exception:
								pass
						else:
							# Ensure value exists
							if not frappe.db.exists("Item Attribute Value", {"parent": attr_k, "attribute_value": str(attr_v)}):
								try:
									a_doc = frappe.get_doc("Item Attribute", attr_k)
									a_doc.append("item_attribute_values", {
										"attribute_value": str(attr_v),
										"abbr": _get_unique_abbr(a_doc, str(attr_v)),
									})
									a_doc.save(ignore_permissions=True)
								except Exception:
									pass

		price_list = discover_price_list()
		buying_price_list = discover_buying_price_list()
		save_point = "create_template_with_variants"
		frappe.db.savepoint(save_point)

		try:
			# 1. Create or fetch Template Item
			if frappe.db.exists("Item", t_code):
				tmpl_doc = frappe.get_doc("Item", t_code)
				if not tmpl_doc.has_variants:
					frappe.throw(f"Item '{t_code}' already exists but is not a variant template.")
			else:
				tmpl_doc = frappe.new_doc("Item")
				tmpl_doc.item_code = t_code
				tmpl_doc.item_name = t_name
				tmpl_doc.item_group = group
				tmpl_doc.stock_uom = "Nos"
				tmpl_doc.is_stock_item = 0
				tmpl_doc.has_variants = 1
				tmpl_doc.variant_based_on = "Item Attribute"
				tmpl_doc.disabled = 0
				if t_brand:
					tmpl_doc.brand = t_brand
				if desc:
					tmpl_doc.description = desc

				if isinstance(raw_attrs, list):
					for a_name in raw_attrs:
						if a_name and frappe.db.exists("Item Attribute", a_name):
							tmpl_doc.append("attributes", {"attribute": a_name})

				tmpl_doc.insert(ignore_permissions=True)

			# Ensure template attributes table contains all attributes used by variants
			existing_tmpl_attrs = {row.attribute for row in tmpl_doc.attributes}
			needed_attrs = set()
			for v in raw_variants:
				v_attrs = v.get("attributes", {})
				if isinstance(v_attrs, dict):
					needed_attrs.update(v_attrs.keys())

			updated_tmpl = False
			for na in needed_attrs:
				if na and na not in existing_tmpl_attrs and frappe.db.exists("Item Attribute", na):
					tmpl_doc.append("attributes", {"attribute": na})
					existing_tmpl_attrs.add(na)
					updated_tmpl = True
			if updated_tmpl:
				tmpl_doc.save(ignore_permissions=True)

			# 2. Process variants
			created_variants = []
			failed_variants = []
			seen_codes_in_batch = set()
			seen_barcodes_in_batch = set()

			for v in raw_variants:
				v_code = str(v.get("item_code") or "").strip()
				v_name = str(v.get("item_name") or "").strip()
				v_brand = str(v.get("brand") or t_brand or "").strip()
				v_bc = str(v.get("barcode") or "").strip()
				v_buy_rate = flt(v.get("buying_price") or 0.0, 2)
				v_sell_rate = flt(v.get("selling_price") or 0.0, 2)
				v_attrs = v.get("attributes", {})

				if not v_code:
					failed_variants.append({"item_code": v_code, "error": "Item code is required."})
					continue

				if v_code in seen_codes_in_batch:
					failed_variants.append({"item_code": v_code, "error": "Duplicate item code within batch."})
					continue

				if frappe.db.exists("Item", v_code):
					failed_variants.append({"item_code": v_code, "error": f"Item code '{v_code}' already exists."})
					continue

				if v_bc:
					if v_bc in seen_barcodes_in_batch:
						failed_variants.append({"item_code": v_code, "barcode": v_bc, "error": f"Duplicate barcode '{v_bc}' within batch."})
						continue
					if frappe.db.exists("Item Barcode", {"barcode": v_bc}):
						failed_variants.append({"item_code": v_code, "barcode": v_bc, "error": f"Barcode '{v_bc}' already exists in database."})
						continue

				if v_brand and not frappe.db.exists("Brand", v_brand):
					try:
						b_doc = frappe.new_doc("Brand")
						b_doc.brand = v_brand
						b_doc.insert(ignore_permissions=True)
					except Exception:
						pass

				# Create Variant Item Doc
				v_doc = frappe.new_doc("Item")
				v_doc.item_code = v_code
				v_doc.item_name = v_name or f"{t_name} {v_code}"
				v_doc.item_group = group
				v_doc.stock_uom = "Nos"
				v_doc.is_stock_item = 1
				v_doc.is_sales_item = 1
				v_doc.is_purchase_item = 1
				v_doc.has_variants = 0
				v_doc.variant_of = tmpl_doc.name
				v_doc.variant_based_on = "Item Attribute"
				v_doc.disabled = 0
				if v_brand:
					v_doc.brand = v_brand

				# Append attributes
				if isinstance(v_attrs, dict):
					for attr_k, attr_v in v_attrs.items():
						if attr_k and attr_v:
							v_doc.append("attributes", {
								"attribute": attr_k,
								"attribute_value": str(attr_v),
							})

				# Append barcode
				if v_bc:
					v_doc.append("barcodes", {"barcode": v_bc})

				v_doc.insert(ignore_permissions=True)

				# Create Item Price for Selling Price List
				if v_sell_rate > 0 and price_list:
					existing_sp = frappe.db.get_value(
						"Item Price",
						{"item_code": v_doc.name, "price_list": price_list},
						"name",
					)
					if existing_sp:
						p_doc = frappe.get_doc("Item Price", existing_sp)
						p_doc.price_list_rate = v_sell_rate
						p_doc.save(ignore_permissions=True)
					else:
						p_doc = frappe.new_doc("Item Price")
						p_doc.item_code = v_doc.name
						p_doc.price_list = price_list
						p_doc.price_list_rate = v_sell_rate
						p_doc.currency = "BDT"
						p_doc.insert(ignore_permissions=True)

				# Create Item Price for Buying Price List
				if v_buy_rate > 0 and buying_price_list:
					existing_bp = frappe.db.get_value(
						"Item Price",
						{"item_code": v_doc.name, "price_list": buying_price_list},
						"name",
					)
					if existing_bp:
						bp_doc = frappe.get_doc("Item Price", existing_bp)
						bp_doc.price_list_rate = v_buy_rate
						bp_doc.save(ignore_permissions=True)
					else:
						bp_doc = frappe.new_doc("Item Price")
						bp_doc.item_code = v_doc.name
						bp_doc.price_list = buying_price_list
						bp_doc.price_list_rate = v_buy_rate
						bp_doc.currency = "BDT"
						bp_doc.insert(ignore_permissions=True)

				seen_codes_in_batch.add(v_code)
				if v_bc:
					seen_barcodes_in_batch.add(v_bc)

				created_variants.append({
					"item_code": v_doc.name,
					"item_name": v_doc.item_name,
					"brand": getattr(v_doc, "brand", "") or "",
					"barcode": v_bc,
					"buying_price": v_buy_rate,
					"selling_price": v_sell_rate,
					"attributes": v_attrs,
				})

			return respond({
				"success": len(created_variants) > 0,
				"template_code": tmpl_doc.name,
				"template_name": tmpl_doc.item_name,
				"created_count": len(created_variants),
				"failed_count": len(failed_variants),
				"created_variants": created_variants,
				"failed_variants": failed_variants,
				"message": f"Template '{tmpl_doc.name}' processed: {len(created_variants)} variants created, {len(failed_variants)} failed/skipped.",
			})

		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to create template and variants: {str(e)}"})



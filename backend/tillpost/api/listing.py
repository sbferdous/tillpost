# Copyright (c) 2026, Tillpost and contributors
"""Fast stock listing from the phone: suggestions per category and the shop's cost estimate.

The shop has years of stock with no supplier invoices. Listing it should be: pick a category once,
tap a suggested name and price, count, next. When the buying price is unknown, cost is estimated as a
share of the selling price; the owners set that share in the app (one value for every device)."""

from typing import Any

import frappe
from frappe.utils import cint, flt

from tillpost.api.utils import as_admin, parse_payload, respond

_COST_PCT_KEY = "tillpost_cost_estimate_pct"


def cost_estimate_pct() -> float | None:
	"""Share of the selling price used as cost when the buying price is unknown; None until the owners set it."""
	v = frappe.db.get_default(_COST_PCT_KEY)
	return flt(v) if v else None


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_listing_hints(item_group: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Names already used in a category (newest first) and its most common selling prices."""
	data = parse_payload(payload=None, kwargs=kwargs)
	group = str(item_group or data.get("item_group") or "").strip()
	with as_admin():
		names, prices = [], []
		if group:
			# A size/colour of a product carries the product's name; pending memo pieces aren't products yet.
			names = [r[0] for r in frappe.db.sql(
				"""select coalesce(t.item_name, i.item_name) as base, max(i.creation) as last
				from `tabItem` i left join `tabItem` t on t.name = i.variant_of
				where i.item_group = %s and i.disabled = 0 and i.has_variants = 0 and i.name not like 'PND-%%'
				group by base order by last desc limit 40""",
				group,
			) if r[0]]
			prices = [flt(r[0]) for r in frappe.db.sql(
				"""select ip.price_list_rate, count(*) as n
				from `tabItem Price` ip join `tabItem` i on i.name = ip.item_code
				where ip.selling = 1 and i.item_group = %s and i.disabled = 0 and ip.price_list_rate > 0
				group by ip.price_list_rate order by n desc, ip.price_list_rate limit 6""",
				group,
			)]
		return respond({"success": True, "names": names, "prices": sorted(prices), "cost_pct": cost_estimate_pct()})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_cost_estimate(pct: float | None = None, **kwargs: Any) -> dict[str, Any]:
	data = parse_payload(payload=None, kwargs=kwargs)
	value = flt(pct if pct is not None else data.get("pct"))
	if not 5 <= value <= 100:
		return respond({"success": False, "error": "Pick a share between 5% and 100% of the selling price."})
	with as_admin():
		frappe.db.set_default(_COST_PCT_KEY, str(cint(value) if value == cint(value) else value))
		frappe.db.commit()
	return respond({"success": True, "cost_pct": cost_estimate_pct()})


# ------------------------------------------------------------------------------------------------
# Packets (undergarments): thousands of pieces can't each get a tag, so a packet gets ONE sticker.
# A packet is a product family: the sticker's barcode sits on the family (template); every
# type × size × colour inside is its own item with its own stock. Scanning the sticker at the counter
# answers "this is a packet" with its contents, and the cashier picks the piece the customer took.
# Type (push-up, T-shirt…) is stored in the Quality attribute; empty size/colour/type = "Free Size"/"Standard".
# ------------------------------------------------------------------------------------------------


def packet_contents(template: str) -> dict[str, Any]:
	"""What a packet sticker opens at the counter: every piece in it with what's left and its price."""
	from tillpost.setup.discovery import discover_price_list

	price_list = discover_price_list()
	pieces = []
	for v in frappe.get_all("Item", filters={"variant_of": template, "disabled": 0}, fields=["name", "item_name"], order_by="name"):
		attrs = dict(frappe.get_all("Item Variant Attribute", filters={"parent": v.name}, fields=["attribute", "attribute_value"], as_list=True))
		pieces.append({
			"item_code": v.name,
			"item_name": v.item_name,
			"type": "" if attrs.get("Quality") in (None, "Standard") else attrs["Quality"],
			"size": "" if attrs.get("Size") in (None, "Free Size") else attrs["Size"],
			"colour": "" if attrs.get("Colour") in (None, "Standard") else attrs["Colour"],
			"stock": flt(frappe.db.sql("select sum(actual_qty) from `tabBin` where item_code = %s", v.name)[0][0]),
			"price": flt(frappe.db.get_value("Item Price", {"item_code": v.name, "price_list": price_list, "selling": 1}, "price_list_rate")),
		})
	return {"item_code": template, "item_name": frappe.db.get_value("Item", template, "item_name"), "pieces": pieces}


def _attr_value(attribute: str, value: str, default: str) -> str:
	"""The saved spelling of a value, adding it to the attribute the first time (with a unique short code)."""
	from tillpost.api.products import _get_unique_abbr
	from tillpost.api.utils import stored_attribute_value

	value = stored_attribute_value(attribute, value or default)
	if not frappe.db.exists("Item Attribute Value", {"parent": attribute, "attribute_value": value}):
		doc = frappe.get_doc("Item Attribute", attribute)
		doc.append("item_attribute_values", {"attribute_value": value, "abbr": _get_unique_abbr(doc, value)})
		doc.save(ignore_permissions=True)
	return value


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_packet(
	name: str | None = None,
	item_group: str | None = None,
	selling_price: float | None = None,
	buying_price: float | None = None,
	lines: Any = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""A packet with one sticker barcode. lines: [{type, size, colour, qty}] — type/size/colour optional.
	Saving the same packet name again adds to it (same pieces get more stock)."""
	import json

	from tillpost.api.products import next_free_barcode
	from tillpost.api.purchases import _update_or_create_item_price
	from tillpost.api.size_profiles import canonicalize_size, validate_size_for_category
	from tillpost.api.stock import create_stock_entry
	from tillpost.api.utils import code_stem
	from tillpost.setup.discovery import discover_buying_price_list, discover_price_list

	data = parse_payload(payload=None, kwargs=kwargs)
	pname = str(name or data.get("name") or "").strip()
	group = str(item_group or data.get("item_group") or "").strip()
	sell = flt(selling_price if selling_price is not None else data.get("selling_price"))
	buy = flt(buying_price if buying_price is not None else data.get("buying_price"))
	raw = lines if lines is not None else data.get("lines")
	if isinstance(raw, str):
		raw = json.loads(raw or "[]")
	rows = [r for r in (raw or []) if isinstance(r, dict) and flt(r.get("qty")) > 0]
	if not pname or not group or sell <= 0:
		return respond({"success": False, "error": "Give the packet a name, a category and a selling price."})
	if not rows:
		return respond({"success": False, "error": "Add at least one piece to the packet."})
	if not frappe.db.exists("Item Group", group):
		return respond({"success": False, "error": f"Category '{group}' does not exist."})

	with as_admin():
		frappe.db.savepoint("create_packet")
		try:
			template = frappe.db.get_value("Item", {"has_variants": 1, "item_name": pname, "item_code": ["like", "TMPL-%"]}, "name")
			if not template:
				base = template = f"TMPL-{code_stem(pname)}"
				n = 2
				while frappe.db.exists("Item", template):
					template = f"{base}-{n}"
					n += 1
				frappe.get_doc({
					"doctype": "Item", "item_code": template, "item_name": pname, "item_group": group, "stock_uom": "Nos",
					"is_stock_item": 0, "has_variants": 1, "variant_based_on": "Item Attribute",
					"attributes": [{"attribute": a} for a in ("Size", "Colour", "Quality")],
					"barcodes": [{"barcode": next_free_barcode()}],  # the packet sticker
				}).insert(ignore_permissions=True)
			clean = template[len("TMPL-"):]
			selling_pl, buying_pl = discover_price_list(), discover_buying_price_list()

			receipt = []
			for r in rows:
				size = str(r.get("size") or "").strip()
				if size:
					ok, err = validate_size_for_category(group, size)
					if not ok:
						frappe.throw(err)
					size = canonicalize_size(size)
				wanted = {
					"Size": _attr_value("Size", size, "Free Size"),
					"Colour": _attr_value("Colour", str(r.get("colour") or "").strip(), "Standard"),
					"Quality": _attr_value("Quality", str(r.get("type") or "").strip(), "Standard"),
				}
				code = next(
					(v for v in frappe.get_all("Item", filters={"variant_of": template}, pluck="name")
						if dict(frappe.get_all("Item Variant Attribute", filters={"parent": v}, fields=["attribute", "attribute_value"], as_list=True)) == wanted),
					None,
				)
				if not code:
					ab = {k: frappe.db.get_value("Item Attribute Value", {"parent": k, "attribute_value": v}, "abbr") or v[:3].upper() for k, v in wanted.items()}
					code = base_code = f"{clean}-{ab['Quality']}-{ab['Colour']}-{ab['Size']}"
					n = 2
					while frappe.db.exists("Item", code):
						code = f"{base_code}-{n}"
						n += 1
					label = " - ".join(v for k, v in wanted.items() if v not in ("Standard", "Free Size"))
					frappe.get_doc({
						"doctype": "Item", "item_code": code, "item_name": f"{pname} - {label}" if label else pname,
						"item_group": group, "stock_uom": "Nos", "is_stock_item": 1, "is_sales_item": 1, "is_purchase_item": 1,
						"variant_of": template, "variant_based_on": "Item Attribute",
						"attributes": [{"attribute": k, "attribute_value": v} for k, v in wanted.items()],
						"barcodes": [{"barcode": next_free_barcode()}],
					}).insert(ignore_permissions=True)
				_update_or_create_item_price(code, selling_pl, sell, selling=1)
				if buy > 0:
					_update_or_create_item_price(code, buying_pl, buy, buying=1)
				receipt.append({"item_code": code, "qty": flt(r.get("qty")), "basic_rate": buy})

			st = create_stock_entry(purpose="Material Receipt", items=receipt, remarks=f"Packet counted: {pname}")
			if not st.get("success"):
				frappe.throw(st.get("error") or "Could not put the pieces into stock.")
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point="create_packet")
			return respond({"success": False, "error": f"Could not save the packet: {e}"})
		barcode = frappe.db.get_value("Item Barcode", {"parent": template}, "barcode")
		return respond({"success": True, "barcode": barcode, "packet": packet_contents(template)})

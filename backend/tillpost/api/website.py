# Copyright (c) 2026, Tillpost and contributors
"""The POS side of the website. Contract for the website session: pos/docs/WEBSITE_API.md.

The website keeps its own copy of the catalog and sends orders here. It gets four endpoints, guarded by a
key from site_config (`tillpost_website_api_key`): get_catalog, get_stock, create_order, get_order_status.
A web order is a submitted Sales Order: ERPNext holds its pieces (Bin.reserved_qty) until staff complete it
(a normal POS sale) or cancel it. The rest of this file is for the POS app (photos, the switch, the inbox)."""

import base64
import hmac
import io
import re
from typing import Any

import frappe
from frappe.utils import add_days, cint, flt, now_datetime, today

from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.setup.discovery import discover_company, discover_price_list, discover_warehouse

_KEY_CONF = "tillpost_website_api_key"
_MAX_PHOTOS = 8
_PHOTO_PX = 1600
_OPEN = ("New", "Confirmed", "Sent")
_COLLECTION = "Tillpost Web Collection"
_COLLECTION_FIELDS = ("slug", "kind", "sort", "visible", "name_en", "name_bn", "line_en", "line_bn", "specs_en", "specs_bn", "image", "alt_en", "alt_bn")


def _presented_key() -> str:
	return str(frappe.request.headers.get("X-Tillpost-Website-Key") or "") if getattr(frappe, "request", None) else ""


def _refuse_without_key() -> dict[str, Any] | None:
	"""None when the caller holds the website key. No key configured = the website is switched off."""
	want = str(frappe.conf.get(_KEY_CONF) or "")
	if want and hmac.compare_digest(want.encode(), _presented_key().encode()):
		return None
	frappe.local.response["http_status_code"] = 403
	return respond({"success": False, "error": "Website key missing or wrong."})


def _family(item_code: str) -> str:
	"""Photos, the switch and the description live on the product, not on each size/colour."""
	return frappe.db.get_value("Item", item_code, "variant_of") or item_code


def _available(codes: list[str]) -> dict[str, float]:
	"""Pieces free to sell: in stock minus held for web orders."""
	if not codes:
		return {}
	rows = frappe.db.sql(
		"select item_code, sum(actual_qty - reserved_qty) from `tabBin` where item_code in %s group by item_code", (codes,)
	)
	return {r[0]: max(0.0, flt(r[1])) for r in rows}


def _photos(item_code: str) -> list[dict[str, Any]]:
	cover = frappe.db.get_value("Item", item_code, "image")
	files = frappe.get_all(
		"File",
		filters={"attached_to_doctype": "Item", "attached_to_name": item_code, "is_private": 0},
		fields=["name", "file_url"],
		order_by="creation",
	)
	out = [{"id": f.name, "url": f.file_url, "cover": f.file_url == cover} for f in files]
	return sorted(out, key=lambda p: not p["cover"])  # stable: cover first, then oldest first


# ------------------------------------------------------------------------------------------------
# For the website (key required)
# ------------------------------------------------------------------------------------------------


def _catalog() -> list[dict[str, Any]]:
	price_list = discover_price_list()
	products = []
	for f in frappe.get_all(
		"Item",
		filters={"tillpost_show_on_website": 1, "disabled": 0, "variant_of": ["is", "not set"]},
		fields=["name", "item_name", "tillpost_name_bn", "item_group", "has_variants", "tillpost_web_description", "tillpost_web_description_bn", "modified",
				"tillpost_web_collection", "tillpost_web_featured", "tillpost_web_show_price", "tillpost_web_sort", "tillpost_options_bn"],
		order_by="modified desc, name asc",  # a fixed order: the sync job compares catalogs
	):
		codes = frappe.get_all("Item", filters={"variant_of": f.name, "disabled": 0}, pluck="name", order_by="name") if f.has_variants else [f.name]
		avail = _available(codes)
		pieces = []
		for code in codes:
			price = flt(frappe.db.get_value("Item Price", {"item_code": code, "price_list": price_list, "selling": 1}, "price_list_rate"))
			if price <= 0:
				continue  # not sellable yet
			attrs = dict(frappe.get_all("Item Variant Attribute", filters={"parent": code}, fields=["attribute", "attribute_value"], as_list=True))
			pieces.append({
				"item_code": code,
				"size": "" if attrs.get("Size") in (None, "Free Size") else attrs["Size"],
				"colour": "" if attrs.get("Colour") in (None, "Standard") else attrs["Colour"],
				"type": "" if attrs.get("Quality") in (None, "Standard") else attrs["Quality"],
				"price": price,
				"available": avail.get(code, 0.0),
			})
		if not pieces:
			continue
		products.append({
			"code": f.name,
			"name": f.item_name,
			"name_bn": f.tillpost_name_bn or "",
			"category": "Others" if f.item_group == "All Item Groups" else f.item_group,  # the root group is internal
			"description": f.tillpost_web_description or "",
			"description_bn": f.tillpost_web_description_bn or "",
			**({"collection": f.tillpost_web_collection} if f.tillpost_web_collection else {}),  # none chosen: the website goes by category
			"featured": bool(f.tillpost_web_featured),
			"show_price": bool(f.tillpost_web_show_price),
			"sort": cint(f.tillpost_web_sort),
			"options_bn": f.tillpost_options_bn or "",
			"price": min(p["price"] for p in pieces),
			"photos": [p["url"] for p in _photos(f.name)],
			"modified": str(f.modified),
			"variants": pieces,
		})
	return products


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_catalog(**kwargs: Any) -> dict[str, Any]:
	"""Everything the website may show. Always the whole list: a product missing from it is no longer online."""
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		products = _catalog()
	return respond({
		"success": True,
		"generated_at": str(now_datetime()),
		"categories": sorted({p["category"] for p in products}),
		"products": products,
	})


def _codes_arg(value: Any) -> list[str]:
	if isinstance(value, str):
		value = frappe.parse_json(value) if value.strip().startswith("[") else value.split(",")
	return [str(c).strip() for c in (value or []) if str(c).strip()][:200]


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_stock(item_codes: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Fresh numbers for a cart, just before ordering."""
	if refused := _refuse_without_key():
		return refused
	codes = _codes_arg(item_codes if item_codes is not None else parse_payload(payload=None, kwargs=kwargs).get("item_codes"))
	with as_admin():
		avail = _available(codes)
	return respond({"success": True, "available": {c: avail.get(c, 0.0) for c in codes}})


def _order_dict(name: str) -> dict[str, Any]:
	so = frappe.get_doc("Sales Order", name)
	return {
		"order": so.name,
		"web_order_id": so.tillpost_web_order_id,
		"status": so.tillpost_web_status,
		"customer_name": so.customer_name,
		"phone": so.tillpost_web_phone or "",
		"address": so.tillpost_delivery_address or "",
		"payment": so.tillpost_web_payment or "COD",
		"trx_id": so.tillpost_web_trx_id or "",
		"delivery_charge": flt(so.tillpost_delivery_charge),
		"total": flt(so.grand_total),
		"note": so.tillpost_web_note or "",
		"invoice": so.tillpost_web_invoice or "",
		"created": str(so.creation),
		"lines": [{"item_code": i.item_code, "item_name": i.item_name, "qty": flt(i.qty), "rate": flt(i.rate), "amount": flt(i.amount)} for i in so.items],
	}


def _find_order(web_order_id: str) -> str | None:
	return frappe.db.get_value("Sales Order", {"tillpost_web_order_id": web_order_id}, "name")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_order(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""A web order: {web_order_id, customer:{name, phone}, address, lines:[{item_code, qty}],
	payment:{method: COD|bKash|Nagad, trx_id}, delivery_charge, note}. Sending the same web_order_id again
	returns the first order. Prices come from the POS; any price the website sends is ignored."""
	if refused := _refuse_without_key():
		return refused
	return _create_order(parse_payload(payload=payload, kwargs=kwargs))


def _create_order(data: dict) -> dict[str, Any]:
	"""create_order without the key check: the shop's own sync job (tillpost.website_sync) feeds orders here."""
	web_id = str(data.get("web_order_id") or "").strip()
	customer = data.get("customer") if isinstance(data.get("customer"), dict) else {}
	cname = str(customer.get("name") or "").strip()[:140]
	phone = re.sub(r"[\s-]", "", str(customer.get("phone") or "")).removeprefix("+88")
	address = str(data.get("address") or "").strip()[:500]
	pay = data.get("payment") if isinstance(data.get("payment"), dict) else {}
	method = {"cod": "COD", "bkash": "bKash", "nagad": "Nagad"}.get(str(pay.get("method") or "COD").strip().lower())
	trx = str(pay.get("trx_id") or "").strip().upper()
	wanted: dict[str, float] = {}
	for line in data.get("lines") or []:
		if isinstance(line, dict) and cint(line.get("qty")) > 0:
			code = str(line.get("item_code") or "").strip()
			wanted[code] = wanted.get(code, 0) + cint(line.get("qty"))

	if not web_id or len(web_id) > 64:
		return respond({"success": False, "error": "web_order_id is required (max 64 characters)."})
	if not cname or not re.fullmatch(r"01\d{9}", phone):
		return respond({"success": False, "error": "A name and a phone number like 01XXXXXXXXX are required."})
	if not address:
		return respond({"success": False, "error": "A delivery address is required."})
	if not method:
		return respond({"success": False, "error": "payment.method must be COD, bKash or Nagad."})
	if method != "COD" and not trx:
		return respond({"success": False, "error": f"A {method} TrxID is required."})
	if not wanted:
		return respond({"success": False, "error": "The order has no pieces."})

	with as_admin():
		if existing := _find_order(web_id):
			return respond({"success": True, "is_duplicate": True, "order": _order_dict(existing)})

		codes = list(wanted)
		price_list = discover_price_list()
		frappe.db.sql("select name from `tabBin` where item_code in %s for update", (codes,))  # two orders can't take the same last piece
		avail = _available(codes)
		lines, unavailable = [], []
		for code, qty in wanted.items():
			item = frappe.db.get_value("Item", code, ["disabled", "has_variants", "variant_of"], as_dict=True)
			online = item and not item.disabled and not item.has_variants and frappe.db.get_value("Item", item.variant_of or code, "tillpost_show_on_website")
			price = flt(frappe.db.get_value("Item Price", {"item_code": code, "price_list": price_list, "selling": 1}, "price_list_rate")) if online else 0
			if price <= 0 or avail.get(code, 0) < qty:
				unavailable.append({"item_code": code, "available": avail.get(code, 0.0) if price > 0 else 0.0})
			lines.append({"item_code": code, "qty": qty, "rate": price})
		if unavailable:
			return respond({"success": False, "error": "Some pieces are no longer available.", "unavailable": unavailable})

		if method != "COD":
			from tillpost.api.payments import claim_payment_reference

			claim = claim_payment_reference(trx_id=trx, terminal=f"website:{web_id}")
			for k in ("claimed", "claimed_by"):
				frappe.local.response.pop(k, None)
			if not claim.get("claimed"):
				return respond({"success": False, "error": "This TrxID was already used for another payment."})

		from tillpost.api.customers import ensure_customer_and_loyalty_infrastructure

		ensure_customer_and_loyalty_infrastructure()
		cust = frappe.db.get_value("Customer", {"mobile_no": phone, "disabled": 0}, "name")
		frappe.db.savepoint("web_order")
		try:
			if not cust:
				cust = frappe.get_doc({
					"doctype": "Customer", "customer_name": cname, "customer_type": "Individual", "customer_group": "Individual",
					"territory": "Bangladesh", "mobile_no": phone, "customer_address": address,
				}).insert(ignore_permissions=True).name
			company = discover_company()
			warehouse = discover_warehouse(company=company)
			deliver = add_days(today(), 3)
			so = frappe.get_doc({
				"doctype": "Sales Order", "customer": cust, "company": company, "transaction_date": today(), "delivery_date": deliver,
				"selling_price_list": price_list, "set_warehouse": warehouse, "order_type": "Sales",
				"tillpost_web_order_id": web_id, "tillpost_web_status": "New", "tillpost_web_payment": method, "tillpost_web_trx_id": trx,
				"tillpost_web_phone": phone, "tillpost_delivery_address": address,
				# Noted only; complete_web_order(add_delivery=1) books it as income when the shop delivered itself.
				"tillpost_delivery_charge": max(0.0, flt(data.get("delivery_charge"))),
				"tillpost_web_note": str(data.get("note") or "").strip()[:500],
				"items": [{**line, "warehouse": warehouse, "delivery_date": deliver} for line in lines],
			})
			so.insert(ignore_permissions=True)
			so.submit()
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point="web_order")
			if existing := _find_order(web_id):  # the same order arrived twice at once
				return respond({"success": True, "is_duplicate": True, "order": _order_dict(existing)})
			frappe.log_error(title="Website order failed", message=frappe.get_traceback())
			return respond({"success": False, "error": f"Could not save the order: {e}"})
		return respond({"success": True, "order": _order_dict(so.name)})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_order_status(web_order_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		name = _find_order(str(web_order_id or "").strip())
		if not name:
			return respond({"success": False, "error": "No such order."})
		o = _order_dict(name)
	return respond({"success": True, "order": {k: o[k] for k in ("web_order_id", "status", "total", "delivery_charge", "note", "lines")}})


# ------------------------------------------------------------------------------------------------
# For the POS app: what a product shows online
# ------------------------------------------------------------------------------------------------


def _product_web(code: str) -> dict[str, Any]:
	d = frappe.db.get_value("Item", code, ["item_name", "tillpost_name_bn", "tillpost_show_on_website", "tillpost_web_description", "tillpost_web_description_bn",
										   "tillpost_web_collection", "tillpost_web_featured", "tillpost_web_show_price", "tillpost_web_sort", "tillpost_options_bn"], as_dict=True)
	return {
		"success": True, "item_code": code, "item_name": d.item_name, "name_bn": d.tillpost_name_bn or "", "show": bool(d.tillpost_show_on_website),
		"description": d.tillpost_web_description or "", "description_bn": d.tillpost_web_description_bn or "", "photos": _photos(code),
		"collection": d.tillpost_web_collection or "", "featured": bool(d.tillpost_web_featured), "show_price": bool(d.tillpost_web_show_price),
		"sort": cint(d.tillpost_web_sort), "options_bn": d.tillpost_options_bn or "",
	}


def _product_arg(item_code: Any, kwargs: dict) -> tuple[dict, str | None]:
	data = parse_payload(payload=None, kwargs=kwargs)
	code = str(item_code or data.get("item_code") or "").strip()
	return data, (_family(code) if code and frappe.db.exists("Item", code) else None)


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_product_web(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		_, code = _product_arg(item_code, kwargs)
		return respond(_product_web(code) if code else {"success": False, "error": "Product not found."})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_product_web(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		data, code = _product_arg(item_code, kwargs)
		if not code:
			return respond({"success": False, "error": "Product not found."})
		changes = {}
		for key, field in (("show", "tillpost_show_on_website"), ("featured", "tillpost_web_featured"), ("show_price", "tillpost_web_show_price")):
			if key in data:
				changes[field] = 1 if str(data[key]).lower() in ("1", "true") else 0
		if "sort" in data:
			changes["tillpost_web_sort"] = cint(data["sort"])
		if "collection" in data:
			slug = str(data["collection"] or "").strip()
			if slug and not frappe.db.exists(_COLLECTION, slug):
				return respond({"success": False, "error": "That website collection doesn't exist."})
			changes["tillpost_web_collection"] = slug
		for key, field in (("description", "tillpost_web_description"), ("description_bn", "tillpost_web_description_bn"), ("name_bn", "tillpost_name_bn"),
						   ("options_bn", "tillpost_options_bn")):
			if key in data:
				changes[field] = str(data[key] or "").strip()[:2000]
		if changes:
			frappe.db.set_value("Item", code, changes)  # also bumps `modified`
			frappe.db.commit()
		return respond(_product_web(code))


def photo_stem(code: str) -> str:
	"""File names say what the picture is: barcode (or product code) + product name, e.g. fer01042-cotton-kurti."""
	barcode = frappe.db.get_value("Item Barcode", {"parent": code}, "barcode", order_by="idx")
	name = frappe.db.get_value("Item", code, "item_name") or ""
	stem = re.sub(r"[^a-z0-9]+", "-", f"{barcode or code} {name}".lower())  # the website takes only a-z, 0-9 and - in photo ids
	return stem[:60].strip("-") or "photo"


def add_photo(code: str, raw: bytes, replace_file: str | None = None) -> tuple[Any, str | None]:
	"""Put a picture on a product as a public JPEG no larger than 1600 px. Returns (File, None) or (None, error).
	`replace_file`: a File on this product that the new picture takes the place of (keeps the cover; old one removed)."""
	from PIL import Image, ImageOps

	photos = _photos(code)
	old = next((p for p in photos if p["id"] == replace_file), None) if replace_file else None
	if not old and len(photos) >= _MAX_PHOTOS:
		return None, f"A product can have {_MAX_PHOTOS} photos. Delete one first."
	try:
		img = ImageOps.exif_transpose(Image.open(io.BytesIO(raw)))
		img = img.convert("RGB")
		img.thumbnail((_PHOTO_PX, _PHOTO_PX))
		out = io.BytesIO()
		img.save(out, "JPEG", quality=85, optimize=True)
	except Exception:
		return None, "That file is not a picture the shop can use."
	f = frappe.get_doc({
		"doctype": "File", "file_name": f"{photo_stem(code)}-{frappe.generate_hash(length=6)}.jpg", "content": out.getvalue(),
		"attached_to_doctype": "Item", "attached_to_name": code, "is_private": 0,
	}).insert(ignore_permissions=True)
	if old:
		if old["cover"]:
			frappe.db.set_value("Item", code, "image", f.file_url)
		frappe.delete_doc("File", old["id"], ignore_permissions=True)
	elif not frappe.db.get_value("Item", code, "image"):
		frappe.db.set_value("Item", code, "image", f.file_url)
	return f, None


@frappe.whitelist(methods=["POST"], allow_guest=True)
def upload_product_photo(item_code: str | None = None, image_base64: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Any phone/PC picture; stored as a JPEG no wider or taller than 1600 px."""
	with as_admin():
		data, code = _product_arg(item_code, kwargs)
		if not code:
			return respond({"success": False, "error": "Product not found."})
		try:
			raw = base64.b64decode(image_base64 or data.get("image_base64") or "")
		except Exception:
			raw = b""
		_, error = add_photo(code, raw)
		if error:
			return respond({"success": False, "error": error})
		frappe.db.commit()
		return respond(_product_web(code))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_product_photo(item_code: str | None = None, photo_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		data, code = _product_arg(item_code, kwargs)
		pid = str(photo_id or data.get("photo_id") or "")
		photo = next((p for p in _photos(code) if p["id"] == pid), None) if code else None
		if not photo:
			return respond({"success": False, "error": "Photo not found."})
		frappe.delete_doc("File", pid, ignore_permissions=True)
		_forget_studio_work(pid)
		if photo["cover"]:
			rest = _photos(code)
			frappe.db.set_value("Item", code, "image", rest[0]["url"] if rest else None)
		frappe.db.commit()
		return respond(_product_web(code))


def _forget_studio_work(photo_id: str) -> None:
	"""A deleted photo stays gone (owner, 6 Dec 2026: delete and retake): its shots stop being edited and their
	pictures still waiting for approval are rejected, so an approval can't bring it back. Studios mirrors the rejects."""
	shot, out, dec = "Tillpost Studio Shot", "Tillpost Studio Output", "Tillpost Studio Decision"
	for sid in frappe.get_all(shot, filters={"product_photo": photo_id}, pluck="name"):
		frappe.db.set_value(shot, sid, {"status": "skipped", "product_photo": None})
		for o in frappe.get_all(out, filters={"status": "candidate", "shot_ids": ["like", f"%{sid}%"]}, pluck="name"):
			frappe.db.set_value(out, o, {"status": "rejected", "decided_at": now_datetime()})
			frappe.get_doc({"doctype": dec, "output": o, "action": "reject"}).insert(ignore_permissions=True)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_cover_photo(item_code: str | None = None, photo_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		data, code = _product_arg(item_code, kwargs)
		pid = str(photo_id or data.get("photo_id") or "")
		photo = next((p for p in _photos(code) if p["id"] == pid), None) if code else None
		if not photo:
			return respond({"success": False, "error": "Photo not found."})
		frappe.db.set_value("Item", code, "image", photo["url"])
		frappe.db.commit()
		return respond(_product_web(code))


# ------------------------------------------------------------------------------------------------
# For the POS app: website collections (pushed to the website by website_sync.push_collections)
# ------------------------------------------------------------------------------------------------


def collections() -> list[dict[str, Any]]:
	rows = frappe.get_all(_COLLECTION, fields=list(_COLLECTION_FIELDS), order_by="sort asc, slug asc")
	for r in rows:
		r["visible"], r["sort"] = bool(r["visible"]), cint(r["sort"])
		for k in _COLLECTION_FIELDS:
			r[k] = "" if r[k] is None else r[k]
	return rows


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_web_collections(**kwargs: Any) -> dict[str, Any]:
	with as_admin():
		used = dict(frappe.db.sql("select tillpost_web_collection, count(*) from tabItem where ifnull(tillpost_web_collection, '') != '' group by 1"))
		from tillpost.api.web_admin import preview

		return respond({"success": True, "collections": [{**c, "products": cint(used.get(c["slug"])), "preview": preview(c["image"]) if c["image"] else {}}
														  for c in collections()]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_web_collection(**kwargs: Any) -> dict[str, Any]:
	"""Create or change one collection (by slug). `delete: true` removes it when no product uses it."""
	with as_admin():
		data = parse_payload(payload=kwargs if "payload" in kwargs else None, kwargs=kwargs)
		slug = re.sub(r"[^a-z0-9]+", "-", str(data.get("slug") or data.get("name_en") or "").lower()).strip("-")[:60]
		if not slug:
			return respond({"success": False, "error": "A collection needs a name."})
		exists = frappe.db.exists(_COLLECTION, slug)
		if str(data.get("delete")).lower() in ("1", "true"):
			if frappe.db.exists("Item", {"tillpost_web_collection": slug}):
				return respond({"success": False, "error": "Products are still in this collection. Hide it instead, or move them first."})
			if exists:
				frappe.delete_doc(_COLLECTION, slug, ignore_permissions=True)
			frappe.db.commit()
			return get_web_collections()
		doc = frappe.get_doc(_COLLECTION, slug) if exists else frappe.get_doc({"doctype": _COLLECTION, "slug": slug, "visible": 1})
		for k in _COLLECTION_FIELDS[1:]:
			if k in data:
				v = data[k]
				doc.set(k, cint(v) if k == "sort" else (1 if str(v).lower() in ("1", "true") else 0) if k == "visible" else str(v or "").strip()[:2000])
		if not doc.name_en:
			return respond({"success": False, "error": "A collection needs a name."})
		if doc.image and not re.fullmatch(r"(media:[A-Za-z0-9_-]+@[0-9.]+|stock:[A-Za-z0-9_-]+)", doc.image):
			return respond({"success": False, "error": "Pick the collection picture from the photo list."})  # the website refuses anything else
		doc.save(ignore_permissions=True)
		frappe.db.commit()
		return get_web_collections()


# ------------------------------------------------------------------------------------------------
# For the POS app: the Online orders inbox
# ------------------------------------------------------------------------------------------------


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_web_orders(status: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Newest first. status: one of New/Confirmed/Sent/Done/Cancelled, or 'open' (default) for the first three."""
	with as_admin():
		st = str(status or "open").strip()
		names = frappe.get_all(
			"Sales Order",
			filters={"tillpost_web_order_id": ["is", "set"], "tillpost_web_status": ["in", _OPEN] if st.lower() == "open" else st},
			pluck="name", order_by="creation desc", limit=200,
		)
		new = frappe.db.count("Sales Order", {"tillpost_web_order_id": ["is", "set"], "tillpost_web_status": "New"})
		return respond({"success": True, "orders": [_order_dict(n) for n in names], "new_count": new})


def _open_order(order: Any, kwargs: dict) -> tuple[dict, Any, str | None]:
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(order or data.get("order") or "").strip()
	if not name or not frappe.db.get_value("Sales Order", name, "tillpost_web_order_id"):
		return data, None, "Order not found."
	so = frappe.get_doc("Sales Order", name)
	if so.tillpost_web_status not in _OPEN:
		return data, None, f"This order is already {str(so.tillpost_web_status).lower()}."
	return data, so, None


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_web_order(order: str | None = None, status: str | None = None, note: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Confirmed (the shop accepted it) or Sent (handed to the courier); note = courier / tracking text."""
	with as_admin():
		data, so, err = _open_order(order, kwargs)
		if err:
			return respond({"success": False, "error": err})
		st = str(status or data.get("status") or "").strip()
		if st not in ("Confirmed", "Sent"):
			return respond({"success": False, "error": "status must be Confirmed or Sent."})
		so.db_set("tillpost_web_status", st)
		n = note if note is not None else data.get("note")
		if n is not None:
			so.db_set("tillpost_web_note", str(n).strip()[:500])
		frappe.db.commit()
		return respond({"success": True, "order": _order_dict(so.name)})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def cancel_web_order(order: str | None = None, reason: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""The held pieces go back on sale. A prepaid (bKash/Nagad) order must be refunded by hand."""
	with as_admin():
		data, so, err = _open_order(order, kwargs)
		if err:
			return respond({"success": False, "error": err})
		so.flags.ignore_permissions = True
		so.cancel()
		so.db_set("tillpost_web_status", "Cancelled")
		so.db_set("tillpost_web_note", str(reason or data.get("reason") or "").strip()[:500])
		frappe.db.commit()
		return respond({"success": True, "order": _order_dict(so.name)})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def complete_web_order(order: str | None = None, mode_of_payment: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Paid and delivered: records the sale exactly like the counter does, then releases the hold."""
	from tillpost.api.pos import submit_sale

	with as_admin():
		data, so, err = _open_order(order, kwargs)
		if err:
			return respond({"success": False, "error": err})
		paid_how = so.tillpost_web_payment if so.tillpost_web_payment in ("bKash", "Nagad") else "Cash"
		mop = str(mode_of_payment or data.get("mode_of_payment") or paid_how)
		if not frappe.db.exists("Mode of Payment", mop):
			return respond({"success": False, "error": f"Payment method '{mop}' is not set up in the shop."})
		payment = {"mode_of_payment": mop, "amount": flt(so.grand_total)}
		if so.tillpost_web_trx_id:
			payment["reference_no"] = so.tillpost_web_trx_id
		sale = submit_sale(payload={
			"items": [{"item_code": i.item_code, "qty": flt(i.qty), "rate": flt(i.rate)} for i in so.items],
			"customer": so.customer,
			"payments": [payment],
			"client_tx_id": f"WEB-{so.tillpost_web_order_id}",  # pressing twice makes one sale
			"session_token": data.get("session_token"),
			"cashier_id": data.get("cashier_id"),
		})
		if not sale.get("success"):
			return respond({"success": False, "error": sale.get("error") or "Could not record the sale."})
	charge = flt(so.tillpost_delivery_charge)
	if cint(data.get("add_delivery")) and charge > 0:
		from tillpost.api.finance import record_other_income

		income = record_other_income(
			amount=charge, income_category="Delivery charge", mode_of_payment=mop,
			description=f"Delivery for web order {so.tillpost_web_order_id}", client_tx_id=f"WEB-DLV-{so.tillpost_web_order_id}",
		)
		if not income.get("success"):
			frappe.log_error(f"Web order {so.tillpost_web_order_id}: {income.get('error')}", "Tillpost delivery charge")
	with as_admin():  # submit_sale restores the session user on its way out
		so.reload()
		so.flags.ignore_permissions = True
		so.update_status("Closed")  # frees the held pieces; the sale already took them out of stock
		so.db_set("tillpost_web_status", "Done")
		so.db_set("tillpost_web_invoice", sale.get("invoice_id"))
		frappe.db.commit()
		return respond({"success": True, "invoice_id": sale.get("invoice_id"), "order": _order_dict(so.name)})

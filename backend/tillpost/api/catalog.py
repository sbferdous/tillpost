# Copyright (c) 2026, Tillpost and contributors
"""Phone catalog copy (v2): everything a phone needs to scan and sell with no network.

One read-only call. The phone keeps the answer, sells from it offline, and queues the sales
(`submit_sale` / `sync_offline_sales`, same client_tx_id), so the server stays the only truth.
"""

from __future__ import annotations

from typing import Any

import frappe
from frappe.utils import flt

from tillpost.api.pos import buying_prices
from tillpost.api.vat import item_vat_rates
from tillpost.setup.discovery import discover_company, discover_currency, discover_price_list, discover_warehouse

PIECE = "Tillpost Piece"


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_catalog_snapshot(warehouse: str | None = None, price_list: str | None = None) -> dict[str, Any]:
	"""Active sellable items (price, stock, VAT, cost, barcodes) + every sellable piece sticker.

	Packets (templates) are left out: a packet sticker needs the server to pick the piece.
	Pieces sold/returned later are fixed by the phone's next snapshot or by the sale sync.
	"""
	company = discover_company(None)
	wh = discover_warehouse(company=company, warehouse=warehouse)
	pl = discover_price_list(price_list=price_list)

	items = frappe.get_all(
		"Item",
		filters={"disabled": 0, "is_sales_item": 1, "has_variants": 0},
		fields=["name", "item_name", "item_group", "brand", "stock_uom", "standard_rate", "variant_of", "image", "tillpost_supplier"],
		order_by="creation desc",  # the phone's "Newest" sort is this order
		limit_page_length=0,
	)
	codes = [i.name for i in items]
	prices = {r.item_code: flt(r.price_list_rate) for r in frappe.get_all(
		"Item Price", filters={"price_list": pl, "selling": 1}, fields=["item_code", "price_list_rate"], limit_page_length=0)}
	stock = {r.item_code: flt(r.actual_qty) for r in frappe.get_all(
		"Bin", filters={"warehouse": wh}, fields=["item_code", "actual_qty"], limit_page_length=0)}
	codes_by_item: dict[str, list[str]] = {}
	for b in frappe.get_all("Item Barcode", fields=["parent", "barcode"], limit_page_length=0):
		codes_by_item.setdefault(b.parent, []).append(b.barcode)
	cost, vat = buying_prices(codes), item_vat_rates(codes)
	# the phone's Products page lists, sorts and searches from this copy: size/colour, supplier and memo too
	variant: dict[str, list[str]] = {}
	for a in frappe.get_all("Item Variant Attribute", filters={"parenttype": "Item", "attribute_value": ["is", "set"]},
			fields=["parent", "attribute", "attribute_value"], order_by="idx asc", limit_page_length=0):
		variant.setdefault(a.parent, []).append(f"{a.attribute}: {a.attribute_value}")
	from tillpost.api.pieces import memos_for
	memos = memos_for(codes)
	sup_names = dict(frappe.get_all("Supplier", fields=["name", "supplier_name"], as_list=True, limit_page_length=0))
	from tillpost.api.product_titles import titles_for
	titles = titles_for(codes)
	# the family's cover photo (photos live on the family); a product without sizes keeps its own
	fam_image = dict(frappe.get_all("Item", filters={"has_variants": 1, "image": ["is", "set"]}, fields=["name", "image"], as_list=True, limit_page_length=0))
	# the app asks for a photo by its File id (studio picture), not its path
	photo_id = {f.file_url: f.name for f in frappe.get_all("File", filters={"attached_to_doctype": "Item", "is_private": 0,
		"file_url": ["in", list(set(fam_image.values()) | {i.image for i in items if i.image}) or ["__none__"]]}, fields=["name", "file_url"], limit_page_length=0)}
	from tillpost.api.price_stickers import flagged
	price_only = flagged(codes)

	out_items = [{
		"item_code": i.name, "item_name": i.item_name, "item_group": i.item_group, "brand": i.brand or "",
		"uom": i.stock_uom, "selling_price": prices.get(i.name, flt(i.standard_rate)),
		"buying_price": cost.get(i.name, 0.0), "vat_rate": vat.get(i.name, 0.0),
		"stock_available": stock.get(i.name, 0.0), "barcodes": codes_by_item.get(i.name, []),
		"variant": " · ".join(variant.get(i.name, [])),
		"supplier_name": sup_names.get((memos.get(i.name) or {}).get("supplier") or i.tillpost_supplier or "", ""),
		"memo_no": (memos.get(i.name) or {}).get("memo") or "",
		**titles.get(i.name, {}),  # title, subtitle ("" = not named yet), fabric, design
		"variant_of": i.variant_of or "", "image": photo_id.get(fam_image.get(i.variant_of) or i.image or "", ""),
		"price_sticker": price_only.get(i.name, False),  # one ৳<price> sticker for all, no sticker per piece
	} for i in items]

	# "Not printed" too: the printer never confirmed it, but a scanned sticker exists (lookup_item sells it the same way)
	pieces = frappe.get_all(PIECE, filters={"status": ["in", ["In stock", "Not printed"]]}, fields=["name", "item_code", "piece_no"], limit_page_length=0)
	live = set(codes)
	pieces = [p for p in pieces if p.item_code in live]  # an archived product's stickers must not sell offline
	return {
		"success": True,
		"generated_at": str(frappe.utils.now_datetime()),
		"currency": discover_currency(company=company),
		"warehouse": wh, "price_list": pl,
		"items": out_items,
		"shop_empty": not out_items,  # really no products (after the 5 Dec archive): the phone may drop its copy
		"pieces": [{"code": p.name, "item_code": p.item_code, "piece_no": p.piece_no} for p in pieces],
	}

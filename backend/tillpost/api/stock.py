# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Stock / Inventory API Endpoints for Tillpost."""

import json
from typing import Any
import frappe
from frappe.utils import cint, flt

from tillpost.api.utils import as_admin, count_records, parse_payload, respond
from tillpost.setup.discovery import discover_company, discover_cost_center, discover_warehouse


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_stock_balance(
	search: str | None = None,
	warehouse: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve current stock balance across bins with valuation."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_warehouse = str(warehouse or data.get("warehouse") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		company = discover_company(kwargs.get("company"))
		company_warehouses = frappe.get_all(
			"Warehouse",
			filters={"company": company, "is_group": 0},
			pluck="name",
		)
		if not company_warehouses:
			return respond({
				"success": True,
				"balances": [],
				"total_count": 0,
				"page": p,
				"page_length": pl,
			})

		filters: dict[str, Any] = {}
		if q_warehouse and q_warehouse != "All":
			if q_warehouse in company_warehouses:
				filters["warehouse"] = q_warehouse
			else:
				return respond({
					"success": True,
					"balances": [],
					"total_count": 0,
					"page": p,
					"page_length": pl,
				})
		else:
			filters["warehouse"] = ["in", company_warehouses]

		or_filters = None
		if q_search:
			or_filters = [
				["Bin", "item_code", "like", f"%{q_search}%"],
				["Bin", "warehouse", "like", f"%{q_search}%"],
			]

		total_count = count_records("Bin", filters=filters, or_filters=or_filters)

		bins = frappe.get_all(
			"Bin",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"item_code",
				"warehouse",
				"actual_qty",
				"reserved_qty",
				"ordered_qty",
				"valuation_rate",
				"stock_uom",
			],
			order_by="actual_qty desc, item_code asc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		item_codes = list({b.item_code for b in bins})
		items_map = {}
		if item_codes:
			items_meta = frappe.get_all(
				"Item",
				filters={"name": ["in", item_codes]},
				fields=["name", "item_name", "item_group", "stock_uom"],
			)
			for im in items_meta:
				items_map[im.name] = im

		balance_list = []
		for b in bins:
			im = items_map.get(b.item_code)
			act_qty = flt(b.actual_qty)
			val_rate = flt(b.valuation_rate, 2)
			balance_list.append({
				"item_code": b.item_code,
				"item_name": im.item_name if im else b.item_code,
				"item_group": im.item_group if im else "General",
				"warehouse": b.warehouse,
				"actual_qty": act_qty,
				"reserved_qty": flt(b.reserved_qty),
				"ordered_qty": flt(b.ordered_qty),
				"available_qty": act_qty - flt(b.reserved_qty),
				"uom": (im.stock_uom if im else b.stock_uom) or "Nos",
				"valuation_rate": val_rate,
				"stock_value": flt(act_qty * val_rate, 2),
			})

		return respond({
			"success": True,
			"balances": balance_list,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_stock_ledger(
	item_code: str | None = None,
	warehouse: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Stock Ledger Entries."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_item = str(item_code or data.get("item_code") or "").strip()
	q_warehouse = str(warehouse or data.get("warehouse") or "").strip()
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {}
		company = discover_company()
		if company:
			filters["company"] = company

		if q_item:
			filters["item_code"] = q_item
		if q_warehouse and q_warehouse != "All":
			filters["warehouse"] = q_warehouse

		if q_from and q_to:
			filters["posting_date"] = ["between", [q_from, q_to]]
		elif q_from:
			filters["posting_date"] = [">=", q_from]
		elif q_to:
			filters["posting_date"] = ["<=", q_to]

		total_count = frappe.db.count("Stock Ledger Entry", filters=filters)

		entries = frappe.get_all(
			"Stock Ledger Entry",
			filters=filters,
			fields=[
				"name",
				"posting_date",
				"posting_time",
				"item_code",
				"warehouse",
				"actual_qty",
				"qty_after_transaction",
				"voucher_type",
				"voucher_no",
				"incoming_rate",
				"valuation_rate",
			],
			order_by="posting_date desc, posting_time desc, creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		for e in entries:
			e["actual_qty"] = flt(e.actual_qty)
			e["qty_after_transaction"] = flt(e.qty_after_transaction)
			e["incoming_rate"] = flt(e.incoming_rate, 2)
			e["valuation_rate"] = flt(e.valuation_rate, 2)

		return respond({
			"success": True,
			"entries": entries,
			"ledger": entries,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_warehouses(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve list of active warehouses for the company."""
	with as_admin():
		company = discover_company()
		filters = {"is_group": 0, "disabled": 0}
		if company:
			filters["company"] = company
		warehouses = frappe.get_all("Warehouse", filters=filters, fields=["name", "warehouse_name"])
		return respond({
			"success": True,
			"warehouses": [w.name for w in warehouses] or [discover_warehouse()],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_stock_entry(
	purpose: str = "Material Receipt",
	items: list[dict[str, Any]] | None = None,
	warehouse: str | None = None,
	posting_date: str | None = None,
	remarks: str | None = None,
	submit: Any = 1,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create and optionally submit an ERPNext Stock Entry (Material Receipt or Material Issue)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	purp = str(purpose or data.get("purpose") or "Material Receipt").strip()
	raw_items = items if items is not None else data.get("items") or []
	if isinstance(raw_items, str):
		try:
			raw_items = json.loads(raw_items)
		except Exception:
			raw_items = []
	wh_input = str(warehouse or data.get("warehouse") or "").strip()
	p_date = str(posting_date or data.get("posting_date") or "").strip()
	notes = str(remarks or data.get("remarks") or "").strip()
	do_submit = bool(submit if submit is not None else data.get("submit", 1))
	# a phone that saved offline sends its edit again until it hears back: the same id never adds stock twice
	tx_id = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or "").strip()[:64]
	if tx_id:
		notes = f"{notes} [tx:{tx_id}]".strip()

	if purp not in ("Material Receipt", "Material Issue"):
		return respond({
			"success": False,
			"error": f"Unsupported purpose '{purp}'. Must be 'Material Receipt' or 'Material Issue'.",
		})

	if not raw_items or not isinstance(raw_items, list):
		return respond({"success": False, "error": "Items list is required for Stock Entry."})

	with as_admin():
		if tx_id and (done := frappe.db.get_value("Stock Entry", {"remarks": ["like", f"%[tx:{tx_id}]%"], "docstatus": ["<", 2]}, "name")):
			return respond({"success": True, "duplicate": True, "voucher_no": done, "message": f"Already saved as {done}."})
		company = discover_company()
		default_wh = discover_warehouse(company=company) if not wh_input or wh_input == "All" else wh_input
		if not frappe.db.exists("Warehouse", default_wh):
			return respond({"success": False, "error": f"Warehouse '{default_wh}' does not exist."})

		cost_center = discover_cost_center(company=company)
		stock_adj_account = frappe.db.get_value("Company", company, "stock_adjustment_account")

		save_point = "create_stock_entry"
		frappe.db.savepoint(save_point)
		try:
			doc = frappe.new_doc("Stock Entry")
			doc.purpose = purp
			doc.stock_entry_type = purp
			doc.company = company
			if p_date:
				doc.posting_date = p_date
			if notes:
				doc.remarks = notes

			for row in raw_items:
				code = str(row.get("item_code") or "").strip()
				if not code or not frappe.db.exists("Item", code):
					frappe.db.rollback(save_point=save_point)
					return respond({"success": False, "error": f"Item '{code}' does not exist."})

				item_doc = frappe.get_doc("Item", code)
				if not item_doc.is_stock_item:
					frappe.db.rollback(save_point=save_point)
					return respond({"success": False, "error": f"Item '{code}' is not a stock item."})

				qty = flt(row.get("qty") or 0.0)
				if qty <= 0:
					frappe.db.rollback(save_point=save_point)
					return respond({"success": False, "error": f"Quantity for '{code}' must be greater than zero."})

				row_wh = str(row.get("warehouse") or default_wh).strip()
				if not frappe.db.exists("Warehouse", row_wh):
					row_wh = default_wh

				rate = flt(row.get("basic_rate") or row.get("rate") or 0.0, 2)
				if rate <= 0:  # what it cost: never the selling price (that inflated stock value and profit)
					from tillpost.api.pos import buying_prices
					rate = flt(
						frappe.db.get_value("Bin", {"item_code": code, "warehouse": row_wh}, "valuation_rate")
						or buying_prices([code]).get(code),
						2,
					)

				detail = {
					"item_code": code,
					"item_name": item_doc.item_name,
					"qty": qty,
					"uom": item_doc.stock_uom or "Nos",
					"stock_uom": item_doc.stock_uom or "Nos",
					"conversion_factor": 1.0,
					"cost_center": cost_center,
				}

				if purp == "Material Receipt":
					detail["t_warehouse"] = row_wh
					detail["basic_rate"] = rate
					detail["allow_zero_valuation_rate"] = 1 if rate <= 0 else 0  # cost unknown: 0, not a guess
					if stock_adj_account:
						detail["expense_account"] = stock_adj_account
				elif purp == "Material Issue":
					detail["s_warehouse"] = row_wh
					detail["basic_rate"] = rate
					if stock_adj_account:
						detail["expense_account"] = stock_adj_account

				doc.append("items", detail)

			doc.insert(ignore_permissions=True)
			if do_submit:
				doc.submit()

			frappe.db.commit()
			total_qty = sum(flt(i.qty) for i in doc.items)
			total_amount = flt(getattr(doc, "total_incoming_value", 0.0) or getattr(doc, "total_outgoing_value", 0.0) or getattr(doc, "value_difference", 0.0), 2)
			frappe.db.commit()
			return respond({
				"success": True,
				"message": f"Stock Entry '{doc.name}' ({purp}) successfully created and submitted.",
				"voucher_no": doc.name,
				"purpose": doc.purpose,
				"total_qty": total_qty,
				"total_amount": total_amount,
				"docstatus": doc.docstatus,
			})
		except Exception as e:
			frappe.db.rollback()
			return respond({"success": False, "error": f"Failed to create Stock Entry: {str(e)}"})

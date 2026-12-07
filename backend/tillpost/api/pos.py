# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted POS API Endpoints for Tillpost.

Exposes:
1. lookup_item(barcode): Resolves item details, selling rate, available stock, UOM.
2. submit_sale(payload): Atomic retail sale submission via ERPNext Sales Invoice.
"""

from collections import defaultdict
import json
from typing import Any
import uuid
import frappe
from frappe.utils import cint, flt

from tillpost.api.vat import item_vat_rates
from tillpost.api.settings import get_shop_info_dict
from tillpost.receipt import compile_receipt
from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_customer,
	discover_income_account,
	discover_payment_account,
	discover_buying_price_list,
	discover_price_list,
	discover_warehouse,
)


def _parse_payload(payload: Any = None, kwargs: dict | None = None) -> dict[str, Any]:
	"""Robust payload parser supporting raw dicts, JSON strings, kwargs, and form_dict."""
	if payload is not None:
		if isinstance(payload, str):
			try:
				return json.loads(payload)
			except Exception:
				return frappe.parse_json(payload)
		if isinstance(payload, dict):
			if "payload" in payload:
				inner = payload["payload"]
				if isinstance(inner, str):
					try:
						return json.loads(inner)
					except Exception:
						return frappe.parse_json(inner)
				if isinstance(inner, dict):
					return inner
			return payload

	if kwargs:
		data = dict(kwargs)
		if "items" in data and isinstance(data["items"], str):
			try:
				data["items"] = json.loads(data["items"])
			except Exception:
				pass
		if "payments" in data and isinstance(data["payments"], str):
			try:
				data["payments"] = json.loads(data["payments"])
			except Exception:
				pass
		return data

	if hasattr(frappe, "request") and frappe.request:
		try:
			raw = frappe.request.get_data(as_text=True)
			if raw:
				parsed = json.loads(raw)
				if isinstance(parsed, dict):
					return parsed
		except Exception:
			pass

	if hasattr(frappe, "form_dict") and frappe.form_dict:
		form_data = dict(frappe.form_dict)
		form_data.pop("cmd", None)
		if "items" in form_data and isinstance(form_data["items"], str):
			try:
				form_data["items"] = json.loads(form_data["items"])
			except Exception:
				pass
		if "payments" in form_data and isinstance(form_data["payments"], str):
			try:
				form_data["payments"] = json.loads(form_data["payments"])
			except Exception:
				pass
		return form_data

	return {}


def buying_prices(item_codes: list[str]) -> dict[str, float]:
	"""What each piece cost the shop (Buying price list); a piece with no buying price is left out."""
	rows = frappe.get_all(
		"Item Price",
		filters={"item_code": ["in", list(item_codes) or [""]], "price_list": discover_buying_price_list()},
		fields=["item_code", "price_list_rate"],
	)
	return {r.item_code: flt(r.price_list_rate) for r in rows}


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def lookup_item(
	barcode: str | None = None,
	warehouse: str | None = None,
	company: str | None = None,
	price_list: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Look up garment item by internal or manufacturer barcode.

	Args:
		barcode: Barcode string (e.g. 'FER01001') or direct item code.
		warehouse: Optional warehouse override.
		company: Optional company override.
		price_list: Optional price list override.

	Returns:
		dict conforming to PROJECT.md interface contract:
		{
			"success": True,
			"data": {
				"item_code": "FER-SR-01001-FS",
				"item_name": "Cotton Jamdani Saree (Navy Blue)",
				"item_group": "Saree",
				"selling_price": 4500.0,
				"currency": "BDT",
				"stock_available": 10.0,
				"uom": "Nos"
			}
		}
	"""
	barcode_val = str(barcode or kwargs.get("barcode") or kwargs.get("item_code") or "").strip()
	if not barcode_val:
		res = {"success": False, "error": "Barcode parameter is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	# 1. Barcode -> Item Code mapping
	item_code = frappe.db.get_value("Item Barcode", {"barcode": barcode_val}, "parent")
	if not item_code and frappe.db.exists("Item", barcode_val):
		item_code = barcode_val

	# A piece sticker: that piece's product. A sold piece comes back with its sale, for return / exchange.
	piece = None
	if not item_code:
		from tillpost.api.pieces import piece_info

		piece = piece_info(barcode_val)
		if piece and piece["status"] == "Not printed":
			# Scanned, so the sticker exists: the printer did print it, we just never heard back. It is stock now.
			from tillpost.api.pieces import found_by_scan

			found_by_scan(barcode_val)
			piece["status"] = "In stock"
		if piece and piece["status"] != "In stock":
			sold = piece["status"] == "Sold"
			res = {"success": False, "already_sold": sold, "piece": piece,
				"error": f"This piece was sold on {piece.get('sale_date')} ({piece.get('sales_invoice')})." if sold
				else "This sticker's product was converted into another product: scan the new product's sticker."
				if piece["status"] == "Converted" else "This piece went back to the supplier."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res
		item_code = piece["item_code"] if piece else None

	# A price sticker (P350): every price-sticker product at that price; the cashier picks, as with a packet.
	if not item_code:
		from tillpost.api.price_stickers import scanned

		packet = scanned(barcode_val)
		if packet is not None:
			res = {"success": False, "is_packet": True, "error": f"{packet['item_name']}: pick what the customer took.", "packet": packet} if packet["pieces"] \
				else {"success": False, "error": f"Nothing on price stickers at ৳{packet['item_code'][1:]} is in stock."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

	if not item_code:
		res = {"success": False, "error": f"Item with barcode '{barcode_val}' not found."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	# A packet sticker (undergarments): not a piece itself; the cashier picks the piece the customer took.
	if frappe.db.get_value("Item", item_code, "has_variants"):
		from tillpost.api.listing import packet_contents

		res = {"success": False, "is_packet": True, "error": "Packet sticker: pick the piece.", "packet": packet_contents(item_code)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	# 2. Item Master Details
	item = frappe.db.get_value(
		"Item",
		item_code,
		["item_name", "item_group", "brand", "stock_uom", "disabled", "is_sales_item"],
		as_dict=True,
	)
	if not item:
		res = {"success": False, "error": f"Item '{item_code}' not found."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	if item.disabled:
		# archived at the shop re-count (5 Dec 2026), or switched off: the piece must be entered again
		res = {"success": False, "error": f"Old sticker: {item.item_name} is archived. Enter this piece again (Products > Add products > Enter products) and put the new sticker on."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	if not cint(item.is_sales_item):
		res = {"success": False, "error": f"Item '{item_code}' is not marked for sale."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	# 3. Dynamic Masters Resolution
	resolved_company = discover_company(company)
	resolved_warehouse = discover_warehouse(company=resolved_company, warehouse=warehouse)
	resolved_pl = discover_price_list(price_list=price_list)
	currency = discover_currency(company=resolved_company)

	# 4. Item Price
	price_info = frappe.db.get_value(
		"Item Price",
		{"item_code": item_code, "price_list": resolved_pl, "selling": 1},
		["price_list_rate", "currency"],
		as_dict=True,
	)
	if price_info:
		selling_price = flt(price_info.price_list_rate)
		currency = price_info.currency or currency
	else:
		std_rate = frappe.db.get_value("Item", item_code, "standard_rate")
		selling_price = flt(std_rate) if std_rate else 0.0

	# 5. Bin Stock
	bin_qty = frappe.db.get_value(
		"Bin",
		{"item_code": item_code, "warehouse": resolved_warehouse},
		"actual_qty",
	)
	stock_available = flt(bin_qty) if bin_qty is not None else 0.0

	res = {
		"success": True,
		"data": {
			"item_code": item_code,
			"item_name": item.item_name,
			"item_group": item.item_group,
			"brand": getattr(item, "brand", "") or "",
			"selling_price": selling_price,
			"buying_price": buying_prices([item_code]).get(item_code, 0.0),  # the till asks for a password below cost
			"vat_rate": item_vat_rates([item_code]).get(item_code, 0.0),
			"currency": currency,
			"stock_available": stock_available,
			"uom": item.stock_uom,
			"barcode": barcode_val,
			"piece_no": piece["piece_no"] if piece else None,
		},
	}
	if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
		frappe.local.response.update(res)
	return res


QUICK_SALE = "QUICK-SALE"


def ensure_quick_sale_item() -> str:
	"""One non-stock product that carries every quick sale (the real name is on the sale line); sorted out later."""
	if not frappe.db.exists("Item", QUICK_SALE):
		group = frappe.db.get_value("Item Group", {"is_group": 0}, "name", order_by="lft asc")
		frappe.get_doc({"doctype": "Item", "item_code": QUICK_SALE, "item_name": "Quick sale (not in POS yet)", "item_group": group,
			"stock_uom": "Nos", "is_stock_item": 0, "include_item_in_manufacturing": 0}).insert(ignore_permissions=True)
	elif frappe.db.get_value("Item", QUICK_SALE, "disabled"):  # the 5 Dec 2026 archive switched it off with the old products
		frappe.db.set_value("Item", QUICK_SALE, "disabled", 0)
	return QUICK_SALE


@frappe.whitelist(methods=["POST"], allow_guest=True)
def submit_sale(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Submit an atomic POS retail sale.

	Creates a single submitted Sales Invoice:
	- is_pos = 1
	- update_stock = 1
	- is_created_using_pos = 0
	- Native payments child table with mode_of_payment = 'Cash'
	- Automatic stock decrement and General Ledger posting
	- Automatic transaction rollback on any validation failure
	"""
	data = _parse_payload(payload=payload, kwargs=kwargs)
	if not data:
		res = {"success": False, "error": "Invalid or empty request payload."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	items_raw = data.get("items")
	if not items_raw or not isinstance(items_raw, list) or len(items_raw) == 0:
		res = {"success": False, "error": "Cart is empty. At least one item is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	client_tx_id = str(
		data.get("client_tx_id")
		or data.get("offline_reference")
		or data.get("offline_tx_id")
		or ""
	).strip()

	if not client_tx_id:
		# If POS transaction doesn't provide a key, we allow it for legacy reasons, 
		# but it skips idempotency protection.
		pass

	# Idempotency check: Return existing invoice without duplicate stock or GL postings
	if client_tx_id:
		# Use FOR UPDATE to lock the row and prevent race conditions if column exists.
		# This handles retries where the record ALREADY exists.
		if frappe.db.has_column("Sales Invoice", "client_tx_id"):
			existing = frappe.db.sql(
				"SELECT name FROM `tabSales Invoice` WHERE client_tx_id = %s AND docstatus != 2 FOR UPDATE",
				client_tx_id,
				as_dict=True
			)
			if existing:
				doc = frappe.get_doc("Sales Invoice", existing[0].name)
				shop_info = get_shop_info_dict()
				receipt = compile_receipt(
					doc,
					cashier=data.get("cashier_id") or data.get("cashier"),
					shop_name=shop_info.get("shop_name"),
					address=shop_info.get("full_address"),
					phone=shop_info.get("phone"),
					website=shop_info.get("website"),
					return_policy=shop_info.get("return_policy"),
				)
				res = {
					"success": True,
					"invoice_id": doc.name,
					"client_tx_id": client_tx_id,
					"is_duplicate": True,
					"grand_total": flt(doc.rounded_total or doc.grand_total),
					"paid_amount": flt(doc.paid_amount),
					"change_amount": flt(doc.change_amount),
					"receipt": receipt,
					"message": f"Sale already recorded under {doc.name}. Idempotent replay returned.",
				}
				if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
					frappe.local.response.update(res)
				return res

	session_token = str(
		data.get("session_token")
		or kwargs.get("session_token")
		or (frappe.request.headers.get("X-Tillpost-Session") if hasattr(frappe, "request") and frappe.request else None)
		or ((frappe.request.headers.get("Authorization") if hasattr(frappe, "request") and frappe.request else "") or "").replace("Bearer ", "")
		or ""
	).strip()

	from tillpost.api.auth import get_authenticated_session
	session = get_authenticated_session(session_token) if session_token else None

	authenticated_user = None
	cashier_name = "Cashier"
	if session:
		client_supplied_cashier = str(data.get("cashier_id") or data.get("cashier") or kwargs.get("cashier_id") or "").strip()
		if client_supplied_cashier and session.get("cashier_id") and client_supplied_cashier != session.get("cashier_id"):
			res = {
				"success": False,
				"error": f"Client-supplied cashier_id '{client_supplied_cashier}' does not match authenticated session identity '{session.get('cashier_id')}'.",
			}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

		authenticated_user = session.get("user_id")
		cashier_id = session.get("cashier_id") or ""
		cashier_name = session.get("cashier_name") or "Cashier"
	else:
		cashier_id = str(data.get("cashier_id") or data.get("cashier") or kwargs.get("cashier_id") or "").strip()
		if cashier_id and frappe.db.exists("Employee", cashier_id):
			emp_info = frappe.db.get_value("Employee", cashier_id, ["employee_name", "user_id"], as_dict=True)
			if emp_info:
				cashier_name = emp_info.employee_name or cashier_name
				if emp_info.user_id and frappe.db.exists("User", emp_info.user_id):
					authenticated_user = emp_info.user_id

	user_before = frappe.session.user
	frappe.set_user("Administrator")

	savepoint = "tillpost_submit_sale"
	frappe.db.savepoint(savepoint)
	try:
		if not cashier_id:
			cashier_id = str(data.get("cashier_id") or data.get("cashier") or kwargs.get("cashier_id") or "").strip()
		company = discover_company(data.get("company"))
		warehouse = discover_warehouse(company=company, warehouse=data.get("warehouse"))
		cash_account = discover_cash_account(company=company)
		income_account = discover_income_account(company=company)
		price_list = discover_price_list(data.get("price_list"))
		customer = discover_customer(customer=data.get("customer"))
		from tillpost.api.sales import _bd_phone, customer_by_phone
		if (phone := _bd_phone(data.get("customer_phone"))) and customer == discover_customer(customer=None):
			customer = customer_by_phone(phone)  # a walk-in who gave a number becomes that customer
		cost_center = discover_cost_center(company=company)
		currency = discover_currency(company=company)

		# Validate Cashier Status and POS Access
		if cashier_id and frappe.db.exists("Employee", cashier_id):
			c_status = frappe.db.get_value("Employee", cashier_id, "status")
			if c_status != "Active":
				raise ValueError(f"Selected cashier '{cashier_id}' is inactive or suspended.")
			c_perms_raw = frappe.db.get_default(f"tillpost_staff_permissions_{cashier_id}")
			if c_perms_raw:
				try:
					c_perms = json.loads(c_perms_raw)
					if not c_perms.get("pos_access", True):
						raise ValueError(f"Staff member '{cashier_id}' lacks POS Counter Access authorization.")
				except Exception:
					pass

		# 1. Validate Items & Stock
		item_counts: dict[str, float] = defaultdict(float)
		invoice_items = []

		for idx, row in enumerate(items_raw):
			item_code = row.get("item_code")
			barcode = row.get("barcode")
			if str(item_code or "").startswith(QUICK_SALE):  # sold in a rush, not in the POS yet: the name + price typed
				rate = flt(row.get("rate"))
				if rate <= 0:
					raise ValueError("A quick sale needs its price.")
				what = str(row.get("item_name") or "").strip()[:140] or "Not in POS yet"
				invoice_items.append({"item_code": ensure_quick_sale_item(), "item_name": what, "description": what,
					"qty": flt(row.get("qty", 1)) or 1, "rate": rate, "uom": "Nos", "stock_uom": "Nos", "conversion_factor": 1.0,
					"warehouse": warehouse, "income_account": income_account, "cost_center": cost_center})
				continue  # no stock to check: it was never added

			if not item_code and barcode:
				item_code = frappe.db.get_value("Item Barcode", {"barcode": barcode}, "parent")

			if not item_code:
				raise ValueError(f"Missing item_code or barcode in row {idx + 1}.")

			if not frappe.db.exists("Item", item_code):
				# Check if barcode was passed in item_code field
				resolved = frappe.db.get_value("Item Barcode", {"barcode": item_code}, "parent")
				if resolved:
					item_code = resolved
				else:
					raise ValueError(f"Item '{item_code}' does not exist.")

			qty = flt(row.get("qty", 1))
			if qty <= 0:
				raise ValueError(f"Quantity for item '{item_code}' must be greater than zero.")

			rate_val = row.get("rate")
			if rate_val is not None and flt(rate_val) < 0:
				raise ValueError(f"Rate for item '{item_code}' cannot be negative.")

			rate = flt(rate_val) if rate_val is not None and flt(rate_val) > 0 else 0.0
			if rate <= 0:
				price_rate = frappe.db.get_value(
					"Item Price",
					{"item_code": item_code, "price_list": price_list, "selling": 1},
					"price_list_rate",
				)
				rate = flt(price_rate) if price_rate else flt(frappe.db.get_value("Item", item_code, "standard_rate"))

			if rate <= 0:
				raise ValueError(f"Selling rate for item '{item_code}' must be greater than zero.")

			item_counts[item_code] += qty
			stock_uom = frappe.db.get_value("Item", item_code, "stock_uom") or "Nos"

			line_item_dict = {
				"item_code": item_code,
				"qty": qty,
				"rate": rate,
				"uom": stock_uom,
				"stock_uom": stock_uom,
				"conversion_factor": 1.0,
				"warehouse": warehouse,
				"income_account": income_account,
				"cost_center": cost_center,
			}
			if "discount_amount" in row and flt(row.get("discount_amount")) > 0:
				line_item_dict["discount_amount"] = flt(row.get("discount_amount"))

			invoice_items.append(line_item_dict)

		# Validate Stock in Bin
		for ic, req_qty in item_counts.items():
			available = flt(
				frappe.db.get_value("Bin", {"item_code": ic, "warehouse": warehouse}, "actual_qty") or 0.0
			)
			if available < req_qty:
				raise ValueError(
					f"Insufficient stock for item '{ic}'. Requested: {req_qty}, Available: {available}."
				)

		# 2. Validate Payments
		payments_raw = data.get("payments", [])
		total_paid = sum(flt(p.get("amount", 0.0)) for p in payments_raw)
		if not payments_raw and "paid_amount" in data:
			total_paid = flt(data["paid_amount"])
			payments_raw = [{"mode_of_payment": "Cash", "amount": total_paid}]

		if not payments_raw:
			raise ValueError("Payment details are required.")

		invoice_payments = []
		is_all_non_cash = True
		for p in payments_raw:
			mop = p.get("mode_of_payment", "Cash")
			if mop.lower() == "cash":
				is_all_non_cash = False
			amt = flt(p.get("amount", 0.0))
			mop_type = frappe.db.get_value("Mode of Payment", mop, "type") or ("Cash" if mop == "Cash" else "Bank")
			mop_acc = p.get("account") or discover_payment_account(mop, company=company)
			txn_id = p.get("transaction_id") or p.get("reference_no") or data.get("transaction_id") or ""

			p_dict = {
				"mode_of_payment": mop,
				"amount": amt,
				"type": mop_type,
				"account": mop_acc,
			}
			if txn_id:
				p_dict["reference_no"] = txn_id
			invoice_payments.append(p_dict)

		# 3. Construct Sales Invoice
		inv_data = {
			"doctype": "Sales Invoice",
			"company": company,
			"customer": customer,
			"is_pos": 1,
			"update_stock": 1,
			"is_created_using_pos": 0,
			"selling_price_list": price_list,
			"set_warehouse": warehouse,
			"currency": currency,
			"account_for_change_amount": None if is_all_non_cash else cash_account,
			"items": invoice_items,
			"payments": invoice_payments,
		}
		if client_tx_id:
			inv_data["client_tx_id"] = client_tx_id

		# Preserve cashier transaction timestamp for offline/load-shedding sales
		posting_date = data.get("posting_date")
		posting_time = data.get("posting_time")
		if posting_date:
			inv_data["set_posting_time"] = 1
			inv_data["posting_date"] = posting_date
			if posting_time:
				inv_data["posting_time"] = posting_time

		doc = frappe.get_doc(inv_data)

		discount_pct = flt(data.get("discount_percentage", 0.0))
		discount_amount = flt(data.get("discount_amount", 0.0))

		# Validate Discounts against store policy
		if discount_pct > 0 or discount_amount > 0:
			from tillpost.api.settings import get_discount_settings
			from tillpost.api.auth import is_master_authorized

			disc_cfg = get_discount_settings().get("discount_settings", {})
			m_token = data.get("master_token") or kwargs.get("master_token")
			is_elevated = is_master_authorized(master_token=m_token)

			has_exceed_perm = False
			if cashier_id:
				c_perms_raw = frappe.db.get_default(f"tillpost_staff_permissions_{cashier_id}")
				if c_perms_raw:
					try:
						c_perms = json.loads(c_perms_raw)
						has_exceed_perm = bool(c_perms.get("exceed_discount_limit"))
					except Exception:
						pass

			if not is_elevated and not has_exceed_perm:
				if discount_pct > 0 and not disc_cfg.get("allow_percentage", True):
					raise ValueError("Percentage discounts are disabled by shop configuration.")
				if discount_amount > 0 and not disc_cfg.get("allow_fixed", True):
					raise ValueError("Fixed amount discounts are disabled by shop configuration.")


		# Discount comes off the goods before VAT (VAT is charged on what the customer actually pays for the goods).
		if discount_pct > 0:
			doc.additional_discount_percentage = discount_pct
			doc.apply_discount_on = "Net Total"
		elif discount_amount > 0:
			doc.discount_amount = discount_amount
			doc.apply_discount_on = "Net Total"

		doc.set_missing_values()
		from tillpost.api.vat import apply_vat
		apply_vat(doc)  # per-product VAT, added on top of the price
		doc.calculate_taxes_and_totals()

		# Any discount is fine while the goods still sell at or above what they cost; below cost needs the password.
		if (discount_pct > 0 or discount_amount > 0) and not is_elevated and not has_exceed_perm:
			costs = buying_prices([r["item_code"] for r in invoice_items])
			cost = sum(costs.get(r["item_code"], 0.0) * abs(flt(r.get("qty"))) for r in invoice_items)
			# An offline sale the till approved with the password: the approval has run out by the time it syncs.
			till_approved = frappe.flags.get("tillpost_offline_sync") and data.get("discount_approved")
			if flt(doc.net_total, 2) < flt(cost, 2) and till_approved:
				doc.remarks = f"{doc.remarks or ''}\nBelow buying price (৳{flt(cost):,.0f}): approved with the password on the till, sold offline.".strip()
			elif flt(doc.net_total, 2) < flt(cost, 2):
				raise ValueError(
					f"This discount sells below buying price (৳{flt(cost):,.0f}). The master password is needed."
				)

		# Loyalty points redemption
		redeem_pts = cint(data.get("redeem_loyalty_points") or data.get("redeem_points") or 0)
		loyalty_discount = 0.0
		if redeem_pts > 0:
			from tillpost.api.customers import validate_loyalty_redemption
			pre_calc_total = flt(doc.rounded_total or doc.grand_total)
			val_res = validate_loyalty_redemption(
				customer_id=customer,
				points_to_redeem=redeem_pts,
				invoice_amount=pre_calc_total,
			)
			if not val_res.get("valid"):
				raise ValueError(val_res.get("error", "Invalid loyalty points redemption."))
			loyalty_discount = flt(val_res.get("discount_amount", 0.0))
			doc.loyalty_amount = loyalty_discount
			doc.loyalty_points = redeem_pts
			doc.discount_amount = flt(doc.discount_amount or 0.0) + loyalty_discount
			doc.apply_discount_on = "Grand Total"
			doc.calculate_taxes_and_totals()

		# Tillpost manages loyalty points explicitly
		doc.dont_create_loyalty_points = 1

		grand_total = flt(doc.rounded_total or doc.grand_total)
		if is_all_non_cash:
			doc.change_amount = 0.0

		if total_paid < grand_total:
			raise ValueError(
				f"Amount tendered ({total_paid:.2f}) is less than total payable ({grand_total:.2f})."
			)

		# Customer details for invoice & receipt
		cust_info = frappe.db.get_value("Customer", customer, ["customer_name", "mobile_no", "email_id", "customer_details"], as_dict=True) or {}
		if cust_info.get("customer_name"):
			doc.customer_name = cust_info["customer_name"]
		if cust_info.get("mobile_no"):
			doc.contact_mobile = cust_info["mobile_no"]
		if cust_info.get("email_id"):
			doc.contact_email = cust_info["email_id"]

		cashier_val = (session.get("cashier_name") or session.get("cashier_id")) if session else (data.get("cashier_id") or data.get("cashier"))
		if cashier_val and frappe.db.exists("Employee", cashier_val):
			emp_name = frappe.db.get_value("Employee", cashier_val, "employee_name")
			if emp_name:
				cashier_val = emp_name

		if cashier_val:  # first line: receipts read the cashier from it
			doc.remarks = f"POS Cashier: {cashier_val}" + (f"\n{doc.remarks}" if doc.remarks else "")

		if authenticated_user:
			doc.owner = authenticated_user

		try:
			doc.insert(ignore_permissions=True)
		except frappe.DuplicateEntryError:
			# Concurrent request race: another process just inserted the same client_tx_id.
			# Perform a fresh lookup to return the existing record instead of failing.
			frappe.db.rollback(save_point=savepoint)
			if client_tx_id:
				# We use frappe.get_all to bypass transaction isolation/cache issues if possible
				existing = frappe.db.get_value(
					"Sales Invoice",
					{"client_tx_id": client_tx_id, "docstatus": ["!=", 2]},
					["name"]
				)
				if existing:
					# Recurse once into idempotency return block or just call submit_sale again?
					# Simpler to re-verify existence and return a success response manually.
					doc = frappe.get_doc("Sales Invoice", existing)
					shop_info = get_shop_info_dict()
					receipt = compile_receipt(
						doc,
						cashier=cashier_val,
						shop_name=shop_info.get("shop_name"),
						address=shop_info.get("full_address"),
						phone=shop_info.get("phone"),
						website=shop_info.get("website"),
						return_policy=shop_info.get("return_policy"),
					)
					res = {
						"success": True,
						"invoice_id": doc.name,
						"client_tx_id": client_tx_id,
						"is_duplicate": True,
						"grand_total": flt(doc.rounded_total or doc.grand_total),
						"paid_amount": flt(doc.paid_amount),
						"change_amount": 0.0 if is_all_non_cash else flt(doc.change_amount),
						"receipt": receipt,
						"message": f"Concurrent request matched existing invoice {doc.name}.",
					}
					if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
						frappe.local.response.update(res)
					return res
			# If no record found, re-raise original duplicate error
			raise

		doc.submit()
		if data.get("pieces"):  # the stickers that left in this sale
			from tillpost.api.pieces import mark_sold

			mark_sold(list(data["pieces"]), doc.name, {r["item_code"] for r in invoice_items})

		if authenticated_user:
			frappe.db.set_value("Sales Invoice", doc.name, "owner", authenticated_user)
			doc.owner = authenticated_user

		# Record loyalty redemption if points were redeemed
		if redeem_pts > 0:
			from tillpost.api.customers import apply_loyalty_redemption
			apply_loyalty_redemption(doc, points_to_redeem=redeem_pts)

		# Award earned points on collected payment
		from tillpost.api.customers import record_purchase_loyalty_points
		earned_points = record_purchase_loyalty_points(doc, paid_amount=total_paid)

		shop_info = get_shop_info_dict()
		receipt = compile_receipt(
			doc,
			cashier=cashier_val,
			shop_name=shop_info.get("shop_name"),
			address=shop_info.get("full_address"),
			phone=shop_info.get("phone"),
			website=shop_info.get("website"),
			return_policy=shop_info.get("return_policy"),
		)

		res = {
			"success": True,
			"invoice_id": doc.name,
			"client_tx_id": client_tx_id or None,
			"is_duplicate": False,
			"grand_total": flt(doc.rounded_total or doc.grand_total),
			"paid_amount": flt(doc.paid_amount),
			"change_amount": 0.0 if is_all_non_cash else flt(doc.change_amount),
			"receipt": receipt,
		}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	except Exception as e:
		frappe.db.rollback(save_point=savepoint)
		res = {"success": False, "error": str(e)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def sync_offline_sales(sales: list[dict[str, Any]] | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Batch synchronize offline POS sales with per-sale savepoints and idempotency.

	Accepts:
		sales: list of sale payload dicts, each with client_tx_id, items, payments, etc.

	Guarantees:
		- Idempotent re-submission (duplicate client_tx_id returns existing invoice without re-booking).
		- Per-transaction savepoint isolation: a failed sale will NOT roll back valid sales.
		- Zero duplicate stock decrements or GL postings.
	"""
	data = _parse_payload(payload=None, kwargs=kwargs)
	raw_sales = sales if sales is not None else data.get("sales") or data.get("payload") or []
	if isinstance(raw_sales, str):
		try:
			raw_sales = json.loads(raw_sales)
		except Exception:
			raw_sales = []

	if not raw_sales or not isinstance(raw_sales, list):
		return {
			"success": True,
			"total_received": 0,
			"synced_count": 0,
			"duplicate_count": 0,
			"failed_count": 0,
			"results": [],
			"message": "No offline sales provided for sync.",
		}

	results = []
	synced_count = 0
	duplicate_count = 0
	failed_count = 0

	for idx, sale_payload in enumerate(raw_sales):
		if not isinstance(sale_payload, dict):
			failed_count += 1
			results.append({
				"index": idx,
				"client_tx_id": None,
				"status": "failed",
				"error": "Invalid payload format; expected dictionary.",
			})
			continue

		tx_id = str(
			sale_payload.get("client_tx_id")
			or sale_payload.get("offline_reference")
			or sale_payload.get("offline_tx_id")
			or f"BATCH-ITEM-{idx+1}"
		).strip()

		savepoint = f"sp_sync_sale_{idx}_{uuid.uuid4().hex[:6]}"
		frappe.db.savepoint(savepoint)

		try:
			frappe.flags.tillpost_offline_sync = True  # set here only: a direct submit_sale can't claim it
			try:
				res = submit_sale(payload=sale_payload)
			finally:
				frappe.flags.tillpost_offline_sync = False
			if res.get("success"):
				is_dup = res.get("is_duplicate", False)
				if is_dup:
					duplicate_count += 1
				else:
					synced_count += 1

				results.append({
					"index": idx,
					"client_tx_id": tx_id,
					"status": "synced",
					"is_duplicate": is_dup,
					"invoice_id": res.get("invoice_id"),
					"grand_total": res.get("grand_total"),
					"paid_amount": res.get("paid_amount"),
					"change_amount": res.get("change_amount"),
					"receipt": res.get("receipt"),
				})
			else:
				frappe.db.rollback(save_point=savepoint)
				failed_count += 1
				results.append({
					"index": idx,
					"client_tx_id": tx_id,
					"status": "failed",
					"error": res.get("error") or "Unknown sale submission error.",
				})
		except Exception as e:
			frappe.db.rollback(save_point=savepoint)
			failed_count += 1
			results.append({
				"index": idx,
				"client_tx_id": tx_id,
				"status": "failed",
				"error": str(e),
			})

	frappe.db.commit()

	batch_response = {
		"success": True,
		"total_received": len(raw_sales),
		"synced_count": synced_count,
		"duplicate_count": duplicate_count,
		"failed_count": failed_count,
		"results": results,
		"message": (
			f"Processed {len(raw_sales)} offline sale(s): {synced_count} newly synced, "
			f"{duplicate_count} idempotent duplicate(s), {failed_count} failed."
		),
	}
	if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
		frappe.local.response.update(batch_response)
	return batch_response


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def search_customers(query: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Search customers by phone number, email, or name for POS cashier suggestions.

	Args:
		query: Phone number, email, or customer name string.

	Returns:
		dict with list of matching customers.
	"""
	q = str(query or kwargs.get("query") or kwargs.get("phone") or kwargs.get("email") or "").strip()
	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		fields = ["name", "customer_name", "mobile_no", "email_id", "customer_details"]
		if not q:
			customers = frappe.db.get_all(
				"Customer",
				filters={"disabled": 0},
				fields=fields,
				limit=5,
				order_by="modified desc",
			)
		else:
			customers = frappe.db.get_all(
				"Customer",
				filters={"disabled": 0},
				or_filters=[
					["mobile_no", "like", f"%{q}%"],
					["customer_name", "like", f"%{q}%"],
					["name", "like", f"%{q}%"],
					["email_id", "like", f"%{q}%"],
				],
				fields=fields,
				limit=10,
				order_by="modified desc",
			)

		for c in customers:
			cname = str(c.get("customer_name") or "")
			phone = str(c.get("mobile_no") or "")
			email = str(c.get("email_id") or "")
			details = str(c.get("customer_details") or "")
			c["is_member"] = bool(
				cname
				and (phone or email)
				and cname.strip().lower() not in ("walk-in customer", "cash customer", "guest")
			)
			dob = ""
			if "DOB:" in details:
				dob = details.split("DOB:")[1].split("\n")[0].strip()
			c["dob"] = dob

			# Points and Dues
			try:
				from tillpost.api.customers import get_customer_points_balance
				pts_info = get_customer_points_balance(c["name"])
				c["available_points"] = pts_info["available_points"]
				c["points_value"] = pts_info["points_value"]
			except Exception:
				c["available_points"] = 0
				c["points_value"] = 0.0

			try:
				dues = frappe.db.sql(
					"SELECT COALESCE(SUM(outstanding_amount), 0) FROM `tabSales Invoice` WHERE customer = %s AND docstatus = 1",
					(c["name"],),
				)[0][0]
				c["outstanding_balance"] = flt(dues, 2)
			except Exception:
				c["outstanding_balance"] = 0.0

		res = {"success": True, "customers": customers}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_customer(
	phone: str | None = None,
	name: str | None = None,
	email: str | None = None,
	dob: str | None = None,
	details: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Quick create a retail customer record in ERPNext from POS counter.

	Supports Tillpost Membership requirements:
	- Name + (Phone OR Email)
	- Optional Date of Birth
	"""
	data = _parse_payload(payload=None, kwargs=kwargs)
	phone_val = str(phone or data.get("phone") or data.get("mobile_no") or "").strip()
	name_val = str(name or data.get("name") or data.get("customer_name") or "").strip()
	email_val = str(email or data.get("email") or data.get("email_id") or "").strip()
	dob_val = str(dob or data.get("dob") or data.get("date_of_birth") or "").strip()
	details_val = str(details or data.get("details") or data.get("customer_details") or "").strip()

	if not phone_val and not name_val and not email_val:
		res = {"success": False, "error": "Customer name, phone number, or email is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		fields = ["name", "customer_name", "mobile_no", "email_id", "customer_details"]
		if phone_val:
			existing = frappe.db.get_value(
				"Customer",
				{"mobile_no": phone_val, "disabled": 0},
				fields,
				as_dict=True,
			)
			if existing:
				details = str(existing.get("customer_details") or "")
				existing["dob"] = details.split("DOB:")[1].split("\n")[0].strip() if "DOB:" in details else ""
				existing["is_member"] = bool(
					existing.get("customer_name")
					and (existing.get("mobile_no") or existing.get("email_id"))
					and str(existing.get("customer_name")).strip().lower() not in ("walk-in customer", "cash customer", "guest")
				)
				res = {"success": True, "customer": existing, "message": "Existing customer found."}
				if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
					frappe.local.response.update(res)
				return res

		if email_val:
			existing = frappe.db.get_value(
				"Customer",
				{"email_id": email_val, "disabled": 0},
				fields,
				as_dict=True,
			)
			if existing:
				details = str(existing.get("customer_details") or "")
				existing["dob"] = details.split("DOB:")[1].split("\n")[0].strip() if "DOB:" in details else ""
				existing["is_member"] = bool(
					existing.get("customer_name")
					and (existing.get("mobile_no") or existing.get("email_id"))
					and str(existing.get("customer_name")).strip().lower() not in ("walk-in customer", "cash customer", "guest")
				)
				res = {"success": True, "customer": existing, "message": "Existing customer found."}
				if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
					frappe.local.response.update(res)
				return res

		if name_val and frappe.db.exists("Customer", name_val):
			existing = frappe.db.get_value(
				"Customer",
				name_val,
				fields,
				as_dict=True,
			)
			details = str(existing.get("customer_details") or "")
			existing["dob"] = details.split("DOB:")[1].split("\n")[0].strip() if "DOB:" in details else ""
			existing["is_member"] = bool(
				existing.get("customer_name")
				and (existing.get("mobile_no") or existing.get("email_id"))
				and str(existing.get("customer_name")).strip().lower() not in ("walk-in customer", "cash customer", "guest")
			)
			res = {"success": True, "customer": existing, "message": "Existing customer found."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

		# A new shop has no loyalty program until the Customers screen first runs: make sure it exists.
		from tillpost.api.customers import ensure_customer_and_loyalty_infrastructure
		ensure_customer_and_loyalty_infrastructure()

		customer_name = name_val if name_val else (phone_val or email_val)
		combined_details = details_val
		if dob_val:
			dob_line = f"DOB: {dob_val}"
			combined_details = f"{dob_line}\n{combined_details}".strip() if combined_details else dob_line

		doc = frappe.get_doc({
			"doctype": "Customer",
			"customer_name": customer_name,
			"customer_type": "Individual",
			"customer_group": "Individual",
			"territory": "Bangladesh",
			"mobile_no": phone_val,
			"email_id": email_val,
			"customer_details": combined_details,
			"loyalty_program": "Tillpost Rewards",
			"loyalty_program_tier": "Member",
		})
		doc.insert(ignore_permissions=True)

		is_member = bool(
			customer_name
			and (phone_val or email_val)
			and customer_name.strip().lower() not in ("walk-in customer", "cash customer", "guest")
		)

		res = {
			"success": True,
			"customer": {
				"name": doc.name,
				"customer_name": doc.customer_name,
				"mobile_no": doc.mobile_no or "",
				"email_id": doc.email_id or "",
				"is_member": is_member,
				"dob": dob_val,
				"customer_details": doc.customer_details or "",
			},
		}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	except Exception as e:
		res = {"success": False, "error": str(e)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_cashiers(include_inactive: bool | int | str = False, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve registered POS cashiers / staff records with status and permissions."""
	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		from tillpost.api.auth import get_default_permissions_for_designation

		data = _parse_payload(payload=None, kwargs=kwargs) if (kwargs or (hasattr(frappe, "request") and frappe.request)) else {}
		company = discover_company(kwargs.get("company") or data.get("company"))

		raw_inactive = kwargs.get("include_inactive", include_inactive)
		if raw_inactive is False and "include_inactive" in data:
			raw_inactive = data["include_inactive"]

		show_all = str(raw_inactive).lower() in ["true", "1", "yes"]

		filters: dict[str, Any] = {"company": company}
		if not show_all:
			filters["status"] = "Active"

		fields = [
			"name",
			"employee_name",
			"first_name",
			"status",
			"designation",
			"cell_number",
			"personal_email",
			"user_id",
		]

		cashiers = frappe.db.get_all(
			"Employee",
			filters=filters,
			fields=fields,
			order_by="employee_name asc",
		)

		formatted = []
		for c in cashiers:
			perms_raw = frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_staff_permissions_{c.name}"}, "defvalue") or frappe.db.get_default(f"tillpost_staff_permissions_{c.name}")
			if perms_raw:
				try:
					perms = json.loads(perms_raw)
				except Exception:
					perms = get_default_permissions_for_designation(c.designation)
			else:
				perms = get_default_permissions_for_designation(c.designation)

			has_pin = bool(frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_pin_{c.name}"}, "defvalue") or frappe.db.get_default(f"tillpost_pin_{c.name}"))

			formatted.append({
				"id": c.name,
				"name": c.employee_name or c.first_name or c.name,
				"status": c.status or "Active",
				"designation": c.designation or "Cashier",
				"cell_number": c.cell_number or "",
				"personal_email": c.personal_email or "",
				"user_id": c.user_id or "",
				"permissions": perms,
				"has_custom_pin": has_pin,
			})

		res = {"success": True, "cashiers": formatted}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


def _check_staff_management_auth(data: dict[str, Any], kwargs: dict[str, Any]) -> tuple[bool, str | None]:
	"""Verify caller has Owner/Admin privileges or Master Control elevation."""
	session_token = str(
		data.get("session_token")
		or kwargs.get("session_token")
		or (frappe.request.headers.get("X-Tillpost-Session") if hasattr(frappe, "request") and frappe.request else None)
		or ((frappe.request.headers.get("Authorization") if hasattr(frappe, "request") and frappe.request else "") or "").replace("Bearer ", "")
		or ""
	).strip()

	from tillpost.api.auth import require_role, is_master_authorized

	if session_token:
		ok, session, err = require_role(session_token, ["Owner", "Administrator", "Admin"])
		if not ok:
			return False, err or "Access denied. Administrative role required."
		return True, None

	master_token = str(data.get("master_token") or kwargs.get("master_token") or "").strip()
	if master_token and is_master_authorized(master_token=master_token):
		return True, None

	if getattr(frappe.session, "user", None) == "Administrator":
		return True, None

	return False, "Access denied. Administrative role (Owner, Admin) or Master Control elevation required."


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_cashier(name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Register a new cashier / staff member as an ERPNext Employee record.

	Args:
		name: Full name of the staff member.
		designation: e.g. 'Cashier', 'Sales Associate', 'Shop Manager'.
		cell_number: Contact phone number.
		personal_email: Email address.
		status: 'Active', 'Suspended', or 'Left'.
		pin: Optional 4-digit personal PIN.
		permissions: Optional dictionary of permissions.
	"""
	data = _parse_payload(payload=None, kwargs=kwargs)

	auth_ok, auth_err = _check_staff_management_auth(data, kwargs)
	if not auth_ok:
		res = {"success": False, "error": auth_err}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	cashier_name = str(name or data.get("name") or "").strip()
	designation = str(data.get("designation") or "Cashier").strip()
	cell_number = str(data.get("cell_number") or "").strip()
	personal_email = str(data.get("personal_email") or "").strip()
	status = str(data.get("status") or "Active").strip()
	pin = str(data.get("pin") or "").strip()
	permissions = data.get("permissions")

	if not cashier_name:
		res = {"success": False, "error": "Cashier/Staff name is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		from tillpost.api.auth import _hash_credential, get_default_permissions_for_designation

		company = discover_company(data.get("company"))

		# One person, one record: a second "Karima" (owner + cashier) shows twice and confuses logins.
		same = frappe.db.sql(
			"select name, designation from `tabEmployee` where company=%s and status='Active' and lower(trim(employee_name))=lower(%s) limit 1",
			(company, cashier_name),
			as_dict=True,
		)
		if same:
			res = {"success": False, "error": f"'{cashier_name}' is already on the staff list ({same[0].designation or 'staff'}). Edit that person's role and permissions instead."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

		if not frappe.db.exists("Designation", designation):
			frappe.get_doc({
				"doctype": "Designation",
				"designation_name": designation,
			}).insert(ignore_permissions=True)

		emp_payload = {
			"doctype": "Employee",
			"first_name": cashier_name,
			"employee_name": cashier_name,
			"company": company,
			"gender": "Prefer not to say",
			"date_of_birth": "1995-01-01",
			"date_of_joining": frappe.utils.today(),
			"status": status,
			"designation": designation,
			"cell_number": cell_number,
			"personal_email": personal_email,
		}
		if status == "Left":
			emp_payload["relieving_date"] = frappe.utils.today()

		doc = frappe.get_doc(emp_payload)
		doc.insert(ignore_permissions=True)

		if pin and len(pin) >= 4:
			frappe.db.set_default(f"tillpost_pin_{doc.name}", _hash_credential(pin))

		if permissions and isinstance(permissions, dict):
			frappe.db.set_default(f"tillpost_staff_permissions_{doc.name}", json.dumps(permissions))
		else:
			default_perms = get_default_permissions_for_designation(designation)
			frappe.db.set_default(f"tillpost_staff_permissions_{doc.name}", json.dumps(default_perms))
			permissions = default_perms

		frappe.db.commit()

		res = {
			"success": True,
			"cashier": {
				"id": doc.name,
				"name": doc.employee_name or doc.first_name,
				"status": doc.status,
				"designation": doc.designation or designation,
				"cell_number": doc.cell_number or "",
				"personal_email": doc.personal_email or "",
				"user_id": doc.user_id or "",
				"permissions": permissions,
				"has_custom_pin": bool(pin and len(pin) >= 4),
			},
			"message": f"Staff member '{cashier_name}' registered successfully.",
		}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	except Exception as e:
		res = {"success": False, "error": str(e)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_cashier(
	cashier_id: str | None = None,
	name: str | None = None,
	status: str | None = None,
	designation: str | None = None,
	cell_number: str | None = None,
	personal_email: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update an existing staff member's profile, status, permissions, or PIN."""
	data = _parse_payload(payload=None, kwargs=kwargs)

	auth_ok, auth_err = _check_staff_management_auth(data, kwargs)
	if not auth_ok:
		res = {"success": False, "error": auth_err}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	cid = str(cashier_id or data.get("cashier_id") or data.get("id") or "").strip()
	new_name = str(name or data.get("name") or "").strip()
	new_status = str(status or data.get("status") or "").strip()
	new_desig = str(designation or data.get("designation") or "").strip()
	new_phone = str(cell_number or data.get("cell_number") or "").strip()
	new_email = str(personal_email or data.get("personal_email") or "").strip()
	new_pin = str(data.get("pin") or "").strip()
	permissions = data.get("permissions")

	if not cid:
		res = {"success": False, "error": "Cashier/Staff ID is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		from tillpost.api.auth import _hash_credential, get_default_permissions_for_designation

		if not frappe.db.exists("Employee", cid):
			res = {"success": False, "error": f"Staff member '{cid}' does not exist."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

		doc = frappe.get_doc("Employee", cid)
		if new_name:
			doc.first_name = new_name
			doc.employee_name = new_name
		if new_desig:
			if not frappe.db.exists("Designation", new_desig):
				frappe.get_doc({
					"doctype": "Designation",
					"designation_name": new_desig,
				}).insert(ignore_permissions=True)
			doc.designation = new_desig
		if new_phone:
			doc.cell_number = new_phone
		if new_email:
			doc.personal_email = new_email

		if new_status:
			doc.status = new_status
			if new_status == "Left":
				doc.relieving_date = frappe.utils.today()
			elif new_status == "Active":
				doc.relieving_date = None

		doc.save(ignore_permissions=True)

		if new_pin and len(new_pin) >= 4:
			frappe.db.set_default(f"tillpost_pin_{cid}", _hash_credential(new_pin))
			from tillpost.api.auth import revoke_sessions_for_user_or_cashier
			revoke_sessions_for_user_or_cashier(cashier_id=cid)
		elif new_status in ("Left", "Suspended"):
			from tillpost.api.auth import revoke_sessions_for_user_or_cashier
			revoke_sessions_for_user_or_cashier(cashier_id=cid)

		if permissions is not None and isinstance(permissions, dict):
			frappe.db.set_default(f"tillpost_staff_permissions_{cid}", json.dumps(permissions))
		else:
			perms_raw = frappe.db.get_default(f"tillpost_staff_permissions_{cid}")
			if perms_raw:
				try:
					permissions = json.loads(perms_raw)
				except Exception:
					permissions = get_default_permissions_for_designation(doc.designation)
			else:
				permissions = get_default_permissions_for_designation(doc.designation)

		frappe.db.commit()

		has_pin = bool(frappe.db.get_value("DefaultValue", {"defkey": f"tillpost_pin_{cid}"}, "defvalue") or frappe.db.get_default(f"tillpost_pin_{cid}"))

		res = {
			"success": True,
			"cashier": {
				"id": doc.name,
				"name": doc.employee_name or doc.first_name,
				"status": doc.status,
				"designation": doc.designation or "Cashier",
				"cell_number": doc.cell_number or "",
				"personal_email": doc.personal_email or "",
				"user_id": doc.user_id or "",
				"permissions": permissions,
				"has_custom_pin": has_pin,
			},
			"message": f"Staff profile for '{doc.employee_name}' updated successfully.",
		}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	except Exception as e:
		res = {"success": False, "error": str(e)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_cashier_pin(
	cashier_id: str | None = None,
	new_pin: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Assign or reset a staff member's 4-digit personal authorization PIN."""
	data = _parse_payload(payload=None, kwargs=kwargs)

	auth_ok, auth_err = _check_staff_management_auth(data, kwargs)
	if not auth_ok:
		return {"success": False, "error": auth_err}

	cid = str(cashier_id or data.get("cashier_id") or "").strip()
	pin = str(new_pin or data.get("new_pin") or data.get("pin") or "").strip()

	if not cid:
		return {"success": False, "error": "Cashier/Staff ID is required."}
	if len(pin) < 4:
		return {"success": False, "error": "Personal PIN must be at least 4 digits."}

	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		from tillpost.api.auth import _hash_credential, revoke_sessions_for_user_or_cashier

		if not frappe.db.exists("Employee", cid):
			return {"success": False, "error": f"Staff member '{cid}' does not exist."}

		frappe.db.set_default(f"tillpost_pin_{cid}", _hash_credential(pin))
		frappe.db.commit()

		revoke_sessions_for_user_or_cashier(cashier_id=cid)

		emp_name = frappe.db.get_value("Employee", cid, "employee_name") or cid
		return {
			"success": True,
			"message": f"PIN for '{emp_name}' updated successfully.",
		}
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_cashier(cashier_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Deactivate/remove a cashier from POS active list."""
	data = _parse_payload(payload=None, kwargs=kwargs)

	auth_ok, auth_err = _check_staff_management_auth(data, kwargs)
	if not auth_ok:
		res = {"success": False, "error": auth_err}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	cid = str(cashier_id or data.get("cashier_id") or data.get("id") or "").strip()

	if not cid:
		res = {"success": False, "error": "Cashier ID is required."}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	user_before = frappe.session.user
	if user_before == "Guest":
		frappe.set_user("Administrator")

	try:
		from tillpost.api.auth import revoke_sessions_for_user_or_cashier

		if not frappe.db.exists("Employee", cid):
			res = {"success": False, "error": f"Cashier '{cid}' does not exist."}
			if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
				frappe.local.response.update(res)
			return res

		doc = frappe.get_doc("Employee", cid)
		try:
			doc.delete(ignore_permissions=True)
			res = {"success": True, "message": f"Cashier '{cid}' deleted."}
		except Exception:
			doc.status = "Left"
			doc.relieving_date = frappe.utils.today()
			doc.save(ignore_permissions=True)
			res = {"success": True, "message": f"Cashier '{cid}' deactivated."}

		revoke_sessions_for_user_or_cashier(cashier_id=cid)
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res

	except Exception as e:
		res = {"success": False, "error": str(e)}
		if hasattr(frappe, "local") and hasattr(frappe.local, "response"):
			frappe.local.response.update(res)
		return res
	finally:
		if user_before == "Guest":
			frappe.set_user("Guest")



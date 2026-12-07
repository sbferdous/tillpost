# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""In-Memory Receipt Compiler for Tillpost.

Compiles native ERPNext Sales Invoice records into:
1. Structured JSON dictionary conforming to Tillpost Vault & PROJECT.md contracts.
2. Clean fixed-width plain text ticket formatted for 32/40 column thermal receipt
   printers and WhatsApp/Telegram digital delivery.

STRICT IN-MEMORY GUARANTEE:
Performs zero database queries and zero document insertions/mutations.
"""

from datetime import date, datetime, time, timedelta
import textwrap
from typing import Any

DEFAULT_SHOP_NAME = "My Shop"
DEFAULT_SHOP_ADDRESS = "Shop address not set"
DEFAULT_SHOP_PHONE = "+880 1712-XXXXXX"
DEFAULT_RETURN_POLICY = (
	"Exchange allowed within 3 days with this digital receipt intact. "
	"Garments must be unwashed and unworn.\n\nThank you for shopping with Tillpost! 🌸"
)


def format_bdt(amount: Any) -> str:
	"""Format numeric currency amount to Bangladeshi Taka format (e.g. 4,500)."""
	try:
		flt_amt = float(amount or 0.0)
	except (ValueError, TypeError):
		return "0"
	if flt_amt.is_integer():
		return f"{int(flt_amt):,}"
	return f"{flt_amt:,.2f}"


def format_date(d: Any) -> str:
	"""Format date to 'DD Mon YYYY' (e.g. '04 Oct 2026')."""
	if d is None or d == "":
		return ""
	if isinstance(d, str):
		date_part = d.split(" ")[0].strip()
		parts = date_part.split("-")
		if len(parts) == 3:
			try:
				d = date(int(parts[0]), int(parts[1]), int(parts[2]))
			except ValueError:
				return date_part
		else:
			return d
	try:
		return d.strftime("%d %b %Y")
	except Exception:
		return str(d)


def format_time(t: Any) -> str:
	"""Format time to 12-hour 'HH:MM AM/PM' format (e.g. '07:15 PM').

	Handles datetime.time, datetime.timedelta, and string representations.
	Correctly accounts for midnight (timedelta(0) is falsy in Python).
	"""
	if t is None or t == "":
		return ""
	if isinstance(t, str):
		t_clean = t.split(".")[0].strip()
		parts = t_clean.split(":")
		if len(parts) >= 2:
			try:
				h, m = int(parts[0]), int(parts[1])
			except ValueError:
				return t
		else:
			return t
	elif isinstance(t, timedelta):
		tot = int(t.total_seconds())
		h, m = (tot // 3600) % 24, (tot % 3600) // 60
	elif isinstance(t, time):
		h, m = t.hour, t.minute
	elif isinstance(t, datetime):
		h, m = t.hour, t.minute
	else:
		return str(t)
	ampm = "PM" if h >= 12 else "AM"
	h12 = h % 12 or 12
	return f"{h12:02d}:{m:02d} {ampm}"


def _get_val(doc: Any, field_name: str, default: Any = None) -> Any:
	"""Extract attribute or key from either a Frappe Document or a Python dict."""
	if isinstance(doc, dict):
		val = doc.get(field_name)
		return val if val is not None else default
	val = getattr(doc, field_name, default)
	return val if val is not None else default


def format_receipt_text(data: dict[str, Any], width: int = 40) -> str:
	"""Format structured receipt dictionary into monospaced plain-text."""
	sep = "─" * width
	lines: list[str] = []

	# Header
	shop = data.get("shop_name", DEFAULT_SHOP_NAME)
	lines.extend(textwrap.wrap(f"🏪 {shop}", width=width))
	addr = data.get("address") or DEFAULT_SHOP_ADDRESS
	if addr:
		lines.extend(textwrap.wrap(addr, width=width))
	phone = data.get("phone") or DEFAULT_SHOP_PHONE
	if phone:
		lines.extend(textwrap.wrap(f"Tel: {phone}", width=width))
	web = data.get("website")
	if web:
		lines.extend(textwrap.wrap(f"Web: {web}", width=width))
	lines.append(sep)

	# Metadata
	inv = data.get("invoice_id", "")
	if inv and not str(inv).startswith("#"):
		inv = f"#{inv}"
	lines.extend(textwrap.wrap(f"Invoice: {inv}", width=width))

	dt_str = f"Date:    {data.get('date', '')}"
	if data.get("time"):
		dt_str += f", {data['time']}"
	lines.extend(textwrap.wrap(dt_str, width=width))

	lines.extend(textwrap.wrap(f"Cashier: {data.get('cashier', 'Cashier')}", width=width))
	customer = data.get("customer")
	is_member = data.get("is_member", False)
	cust_phone = data.get("customer_phone")
	cust_email = data.get("customer_email")
	if customer:
		cust_label = f"Customer: {customer}" + (" ★ Member" if is_member else "")
		lines.extend(textwrap.wrap(cust_label, width=width))
		if cust_phone:
			lines.extend(textwrap.wrap(f"Phone:    {cust_phone}", width=width))
		elif cust_email:
			lines.extend(textwrap.wrap(f"Email:    {cust_email}", width=width))
	lines.append(sep)
	lines.append("ITEMS:")

	# Item Lines
	for idx, item in enumerate(data.get("items", []), 1):
		name = item.get("item_name") or item.get("name") or item.get("item_code") or "Item"
		qty = item.get("qty", 1)
		qty_str = str(int(qty)) if float(qty).is_integer() else str(qty)
		rate = float(item.get("rate", 0))
		rate_str = format_bdt(rate)
		line_total = float(
			item.get("line_total") if item.get("line_total") is not None else (float(qty) * rate)
		)
		total_str = format_bdt(line_total)

		lines.extend(textwrap.wrap(f"{idx}. {name}", width=width, subsequent_indent="   "))
		left = f"   {qty_str} × ৳ {rate_str}"
		right = f"= ৳ {total_str}"
		if len(left) + 1 + len(right) <= width:
			spaces = width - len(left) - len(right)
			lines.append(f"{left}{' ' * spaces}{right}")
		else:
			if len(left) <= width:
				lines.append(left)
			else:
				lines.extend(textwrap.wrap(left, width=width, subsequent_indent="   "))
			if len(right) <= width:
				right_spaces = max(0, width - len(right))
				lines.append(f"{' ' * right_spaces}{right}")
			else:
				lines.extend(textwrap.wrap(right, width=width))

	lines.append(sep)

	def add_total_line(label: str, val_str: str, prefix: str = "৳ "):
		full_val = f"{prefix}{val_str}"
		if len(label) + 1 + len(full_val) <= width:
			spaces = width - len(label) - len(full_val)
			lines.append(f"{label}{' ' * spaces}{full_val}")
		else:
			if len(label) <= width:
				lines.append(label)
			else:
				lines.extend(textwrap.wrap(label, width=width))
			if len(full_val) <= width:
				spaces = max(0, width - len(full_val))
				lines.append(f"{' ' * spaces}{full_val}")
			else:
				lines.extend(textwrap.wrap(full_val, width=width))

	subtotal = float(data.get("subtotal", 0))
	add_total_line("Subtotal:", format_bdt(subtotal))

	discount = float(data.get("discount", 0))
	discount_pct = data.get("discount_percentage")
	if discount > 0:
		label = f"Discount ({int(discount_pct)}%):" if discount_pct else "Discount:"
		add_total_line(label, format_bdt(discount), prefix="- ৳ ")

	tax = float(data.get("tax", 0))
	if tax > 0:
		# Prices include VAT: show it as part of the total, not added on top.
		add_total_line("Incl. VAT:" if data.get("tax_included") else "VAT:", format_bdt(tax))

	grand = float(data.get("grand_total", 0))
	paid = float(data.get("paid_amount", 0))
	change = float(data.get("change_amount", 0))
	mop = data.get("payment_mode", "Cash")
	txn_id = data.get("transaction_id") or data.get("reference_no")

	if mop.lower() == "cash":
		if change > 0 or paid > grand:
			add_total_line("Grand Total:", format_bdt(grand))
			add_total_line("Paid (Cash):", format_bdt(paid))
			add_total_line("Change:", format_bdt(change))
		else:
			if discount > 0:
				add_total_line("Grand Total:", format_bdt(grand))
			add_total_line("Total Paid (Cash):", format_bdt(paid or grand))
	else:
		if discount > 0:
			add_total_line("Grand Total:", format_bdt(grand))
		add_total_line(f"Total Paid ({mop}):", format_bdt(paid or grand))
		if txn_id:
			lines.append(f"Txn ID:   {txn_id}")

	lines.append(sep)
	lines.append("Return Policy:")
	policy = data.get("return_policy", DEFAULT_RETURN_POLICY).strip()
	for p_line in policy.split("\n"):
		if p_line.strip():
			lines.extend(textwrap.wrap(p_line.strip(), width=width))
		else:
			lines.append("")

	return "\n".join(lines)


def compile_receipt(
	invoice: Any,
	cashier: str | None = None,
	shop_name: str | None = None,
	address: str | None = None,
	phone: str | None = None,
	website: str | None = None,
	return_policy: str | None = None,
	width: int = 40,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Compile structured JSON and formatted plain-text receipt from a Sales Invoice document or dict.

	Strictly in-memory: performs zero database mutations.
	"""
	# Callers may omit shop details (e.g. reprints); always fall back to the saved shop profile.
	if not (shop_name and address and phone and return_policy):
		try:
			from tillpost.api.settings import get_shop_info_dict

			saved = get_shop_info_dict()
		except Exception:
			saved = {}
		shop_name = shop_name or saved.get("shop_name")
		address = address or saved.get("full_address")
		phone = phone or saved.get("phone")
		website = website or saved.get("website")
		return_policy = return_policy or saved.get("return_policy")

	invoice_id = str(_get_val(invoice, "name", "") or _get_val(invoice, "invoice_id", ""))
	posting_date = _get_val(invoice, "posting_date")
	posting_time = _get_val(invoice, "posting_time")
	owner = _get_val(invoice, "owner")
	customer = _get_val(invoice, "customer", "Walk-in Customer")

	resolved_cashier = cashier or _get_val(invoice, "cashier")
	if not resolved_cashier:
		if owner and owner not in ("Administrator", "Guest"):
			resolved_cashier = owner
		else:
			resolved_cashier = "Cashier"

	raw_items = _get_val(invoice, "items", []) or []
	items: list[dict[str, Any]] = []
	computed_subtotal = 0.0

	for itm in raw_items:
		name = (
			_get_val(itm, "item_name")
			or _get_val(itm, "name")
			or _get_val(itm, "item_code")
			or "Item"
		)
		code = _get_val(itm, "item_code") or ""
		uom = _get_val(itm, "uom") or _get_val(itm, "stock_uom") or "Nos"
		qty_val = float(_get_val(itm, "qty", 1.0))
		qty = int(qty_val) if qty_val.is_integer() else qty_val
		rate = float(_get_val(itm, "rate", 0.0))
		line_total = float(
			_get_val(itm, "amount")
			if _get_val(itm, "amount") is not None
			else (qty_val * rate)
		)
		computed_subtotal += line_total

		items.append({
			"item_code": code,
			"item_name": name,
			"qty": qty,
			"rate": rate,
			"line_total": line_total,
			"uom": uom,
		})

	subtotal_val = (
		_get_val(invoice, "total")
		or _get_val(invoice, "net_total")
		or computed_subtotal
	)
	subtotal = float(subtotal_val)

	discount_val = _get_val(invoice, "discount_amount", 0.0)
	discount = float(discount_val or 0.0)

	tax_val = _get_val(invoice, "total_taxes_and_charges", 0.0)
	tax = float(tax_val or 0.0)

	grand_total_val = _get_val(invoice, "grand_total", subtotal - discount + tax)
	grand_total = float(grand_total_val)

	paid_val = _get_val(invoice, "paid_amount", grand_total)
	paid_amount = float(paid_val if paid_val is not None else grand_total)

	change_val = _get_val(invoice, "change_amount", max(0.0, paid_amount - grand_total))
	change_amount = float(change_val if change_val is not None else 0.0)

	payments = _get_val(invoice, "payments", []) or []
	payment_mode = "Cash"
	if payments:
		first_mop = _get_val(payments[0], "mode_of_payment")
		if first_mop:
			payment_mode = str(first_mop)

	currency = str(_get_val(invoice, "currency", "BDT"))

	discount_pct_val = _get_val(invoice, "additional_discount_percentage") or _get_val(invoice, "discount_percentage")
	discount_percentage = float(discount_pct_val) if discount_pct_val else None

	transaction_id = ""
	if payments:
		transaction_id = str(_get_val(payments[0], "reference_no") or _get_val(payments[0], "transaction_id") or "")

	if payment_mode.lower() != "cash":
		change_amount = 0.0

	customer_name = str(_get_val(invoice, "customer_name") or customer)
	customer_phone = str(_get_val(invoice, "contact_mobile") or _get_val(invoice, "customer_phone") or "")
	customer_email = str(_get_val(invoice, "contact_email") or _get_val(invoice, "customer_email") or "")
	is_member = bool(_get_val(invoice, "is_member"))
	if not is_member and customer_name and customer_name.strip().lower() not in ("walk-in customer", "cash customer", "guest"):
		if customer_phone or customer_email:
			is_member = True

	receipt_dict: dict[str, Any] = {
		"shop_name": shop_name or DEFAULT_SHOP_NAME,
		"address": address or DEFAULT_SHOP_ADDRESS,
		"phone": phone or DEFAULT_SHOP_PHONE,
		"website": website or str(_get_val(invoice, "website") or ""),
		"invoice_id": invoice_id,
		"posting_date": str(posting_date or ""),
		"posting_time": str(posting_time or ""),
		"date": format_date(posting_date),
		"time": format_time(posting_time),
		"cashier": resolved_cashier,
		"customer": customer_name,
		"customer_name": customer_name,
		"customer_phone": customer_phone,
		"customer_email": customer_email,
		"is_member": is_member,
		"items": items,
		"subtotal": subtotal,
		"discount": discount,
		"discount_percentage": discount_percentage,
		"tax": tax,
		"tax_included": any(_get_val(t, "included_in_print_rate", 0) for t in (_get_val(invoice, "taxes", []) or [])),
		"grand_total": grand_total,
		"paid_amount": paid_amount,
		"change_amount": change_amount,
		"payment_mode": payment_mode,
		"transaction_id": transaction_id,
		"currency": currency,
		"return_policy": return_policy or DEFAULT_RETURN_POLICY,
	}

	receipt_dict["formatted_text"] = format_receipt_text(receipt_dict, width=width)
	return receipt_dict

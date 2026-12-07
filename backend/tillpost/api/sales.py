# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Sales API Endpoints for Tillpost."""

import base64
from collections import defaultdict
import csv
import datetime
import io
from typing import Any
import frappe
from frappe.utils import cint, flt, getdate, now_datetime

from tillpost.api.utils import as_admin, count_records, parse_payload, respond
from tillpost.receipt import compile_receipt
from tillpost.setup.discovery import discover_company


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sales_invoices(
	search: str | None = None,
	status: str | None = None,
	customer: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Sales Invoices from native ERPNext with filtering."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_status = str(status or data.get("status") or "").strip()
	q_customer = str(customer or data.get("customer") or "").strip()
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {}
		company = discover_company()
		if company:
			filters["company"] = company

		if q_status:
			if q_status == "Cancelled":
				filters["docstatus"] = 2
			elif q_status == "Draft":
				filters["docstatus"] = 0
			else:
				filters["status"] = q_status
				filters["docstatus"] = 1

		if q_customer:
			filters["customer"] = q_customer

		if q_from and q_to:
			filters["posting_date"] = ["between", [q_from, q_to]]
		elif q_from:
			filters["posting_date"] = [">=", q_from]
		elif q_to:
			filters["posting_date"] = ["<=", q_to]

		or_filters = None
		if q_search:
			or_filters = [
				["Sales Invoice", "name", "like", f"%{q_search}%"],
				["Sales Invoice", "customer_name", "like", f"%{q_search}%"],
				["Sales Invoice", "remarks", "like", f"%{q_search}%"],
			]

		total_count = count_records("Sales Invoice", filters=filters, or_filters=or_filters)

		fields = [
			"name",
			"customer",
			"customer_name",
			"posting_date",
			"posting_time",
			"grand_total",
			"paid_amount",
			"outstanding_amount",
			"status",
			"docstatus",
			"is_pos",
			"remarks",
			"currency",
		]

		invoices = frappe.get_all(
			"Sales Invoice",
			filters=filters,
			or_filters=or_filters,
			fields=fields,
			order_by="posting_date desc, posting_time desc, creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		# Extract cashier name from remarks if available (format: "POS Cashier: <Name>")
		for inv in invoices:
			rem = inv.get("remarks") or ""
			cashier_name = "Cashier"
			if "POS Cashier:" in rem:
				cashier_name = rem.split("POS Cashier:")[1].split("\n")[0].strip()
			inv["cashier"] = cashier_name
			inv["grand_total"] = flt(inv.get("grand_total"), 2)
			inv["paid_amount"] = flt(inv.get("paid_amount"), 2)
			inv["outstanding_amount"] = flt(inv.get("outstanding_amount"), 2)
		_add_pay_and_qty(invoices)

		return respond({
			"success": True,
			"invoices": invoices,
			"totals": _sales_totals(filters, or_filters),
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


def _add_pay_and_qty(invoices: list) -> None:
	"""Each listed sale gets `pay` (its payment modes, e.g. "Cash + bKash") and `qty` (pieces sold)."""
	names = [i["name"] for i in invoices]
	if not names:
		return
	modes, qty = defaultdict(list), defaultdict(float)
	for r in frappe.get_all("Sales Invoice Payment", filters={"parent": ["in", names], "amount": ["!=", 0]},
			fields=["parent", "mode_of_payment"], order_by="idx asc"):
		if r.mode_of_payment not in modes[r.parent]:
			modes[r.parent].append(r.mode_of_payment)
	for r in frappe.get_all("Sales Invoice Item", filters={"parent": ["in", names]}, fields=["parent", "qty"]):
		qty[r.parent] += flt(r.qty)
	for i in invoices:
		i["pay"] = " + ".join(modes.get(i["name"], [])) or ("Credit" if flt(i.get("outstanding_amount")) else "")
		i["qty"] = flt(qty.get(i["name"]))


def _sales_totals(filters: dict, or_filters: list | None) -> dict[str, Any]:
	"""Totals for EVERY sale the filters match (not only the page shown): count, money in by payment mode
	(cash net of change given back), returns, still owed. Cancelled and draft sales are left out."""
	f = {**filters, "docstatus": 1} if filters.get("docstatus") in (None, 1) else None
	out = {"count": 0, "total": 0.0, "returns": 0.0, "outstanding": 0.0, "qty": 0.0, "by_mode": {}}
	if f is None:
		return out
	rows = frappe.get_all("Sales Invoice", filters=f, or_filters=or_filters,
		fields=["name", "grand_total", "is_return", "outstanding_amount", "change_amount"], limit_page_length=0)
	if not rows:
		return out
	out["count"] = len(rows)
	change = {r.name: flt(r.change_amount) for r in rows}
	for r in rows:
		out["total"] += flt(r.grand_total)
		out["outstanding"] += flt(r.outstanding_amount)
		if r.is_return:
			out["returns"] += flt(r.grand_total)
	by_mode = defaultdict(float)
	cash_modes = set(frappe.get_all("Mode of Payment", filters={"type": "Cash"}, pluck="name"))
	names = list(change)
	for start in range(0, len(names), 1000):
		chunk = names[start:start + 1000]
		for p in frappe.get_all("Sales Invoice Payment", filters={"parent": ["in", chunk]},
				fields=["parent", "mode_of_payment", "amount"]):
			amt = flt(p.amount)
			if p.mode_of_payment in cash_modes and change.get(p.parent):
				amt -= change.pop(p.parent)  # change goes back once, from the cash paid
			by_mode[p.mode_of_payment] += amt
		for r in frappe.get_all("Sales Invoice Item", filters={"parent": ["in", chunk]}, fields=["qty"]):
			out["qty"] += flt(r.qty)
		# a sale paid later (credit, then a Payment Entry) has its money there, not on the invoice
		for r in frappe.db.sql("""SELECT pe.mode_of_payment, SUM(ref.allocated_amount) AS amt
			FROM `tabPayment Entry Reference` ref JOIN `tabPayment Entry` pe ON pe.name = ref.parent AND pe.docstatus = 1
			WHERE ref.reference_doctype = 'Sales Invoice' AND ref.reference_name IN %s GROUP BY pe.mode_of_payment""",
				(tuple(chunk),), as_dict=True):
			by_mode[r.mode_of_payment or "Other"] += flt(r.amt)
	out["by_mode"] = {k: flt(v, 2) for k, v in sorted(by_mode.items(), key=lambda kv: -abs(kv[1])) if flt(v, 2)}
	for k in ("total", "returns", "outstanding"):
		out[k] = flt(out[k], 2)
	return out


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sales_invoice_detail(invoice_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve full Sales Invoice detail including items, payments, and receipt ticket."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or data.get("name") or "").strip()

	if not inv_id:
		return respond({"success": False, "error": "Invoice ID is required."})

	with as_admin():
		if not frappe.db.exists("Sales Invoice", inv_id):
			return respond({"success": False, "error": f"Sales Invoice '{inv_id}' not found."})

		doc = frappe.get_doc("Sales Invoice", inv_id)

		cashier_name = "Cashier"
		if doc.remarks and "POS Cashier:" in doc.remarks:
			cashier_name = doc.remarks.split("POS Cashier:")[1].split("\n")[0].strip()

		# Fetch any linked return documents
		returns = frappe.get_all(
			"Sales Invoice",
			filters={"return_against": doc.name, "docstatus": 1},
			fields=["name", "posting_date", "posting_time", "grand_total"],
		)

		returned_qty_map = {}
		if returns:
			ret_rows = frappe.db.sql(
				"""
				SELECT child.sales_invoice_item, child.item_code, SUM(ABS(child.qty)) as qty
				FROM `tabSales Invoice Item` child
				JOIN `tabSales Invoice` par ON child.parent = par.name
				WHERE par.docstatus = 1 AND par.is_return = 1 AND par.return_against = %s
				GROUP BY child.sales_invoice_item, child.item_code
				""",
				doc.name,
				as_dict=True,
			)
			for r in ret_rows:
				if r.sales_invoice_item:
					returned_qty_map[r.sales_invoice_item] = flt(r.qty)
				already = returned_qty_map.get(r.item_code, 0.0)
				returned_qty_map[r.item_code] = already + flt(r.qty)

		items = []
		from tillpost.api.product_titles import titles_for
		titles = titles_for(list({i.item_code for i in doc.items if i.item_code}))
		for item in doc.items:
			orig_q = flt(item.qty)
			ret_q = returned_qty_map.get(item.name, returned_qty_map.get(item.item_code, 0.0))
			rem_q = max(0.0, orig_q - ret_q)
			items.append({
				"name": item.name,
				"item_code": item.item_code,
				"item_name": item.item_name,
				"description": item.description,
				"qty": orig_q,
				"returned_qty": ret_q,
				"returnable_qty": rem_q,
				"rate": flt(item.rate, 2),
				"amount": flt(item.amount, 2),
				"uom": item.uom or "Nos",
				"discount_amount": flt(getattr(item, "discount_amount", 0.0), 2),
				**{k: v for k, v in titles.get(item.item_code, {}).items() if k in ("title", "subtitle")},
			})

		payments = []
		for p in doc.payments:
			payments.append({
				"mode_of_payment": p.mode_of_payment,
				"amount": flt(p.amount, 2),
				"type": getattr(p, "type", "Cash"),
			})

		receipt = None
		try:
			receipt = compile_receipt(doc, cashier=cashier_name)
		except Exception:
			pass

		# Fetch audit comments/logs
		comments = frappe.get_all(
			"Comment",
			filters={"reference_doctype": "Sales Invoice", "reference_name": doc.name},
			fields=["content", "owner", "creation"],
			order_by="creation desc",
		)

		return respond({
			"success": True,
			"invoice": {
				"name": doc.name,
				"customer": doc.customer,
				"customer_name": doc.customer_name,
				"posting_date": str(doc.posting_date),
				"posting_time": str(doc.posting_time),
				"grand_total": flt(doc.grand_total, 2),
				"net_total": flt(doc.net_total, 2),
				"total_discount": flt(getattr(doc, "discount_amount", 0.0), 2),
				"paid_amount": flt(doc.paid_amount, 2),
				"change_amount": flt(getattr(doc, "change_amount", 0.0), 2),
				"outstanding_amount": flt(doc.outstanding_amount, 2),
				"status": doc.status,
				"docstatus": doc.docstatus,
				"is_pos": doc.is_pos,
				"is_return": bool(getattr(doc, "is_return", 0)),
				"return_against": getattr(doc, "return_against", "") or "",
				"returns": returns,
				"audit_history": [c.content for c in comments],
				"cashier": cashier_name,
				"remarks": doc.remarks,
				"currency": doc.currency or "BDT",
				"items": items,
				"payments": payments,
			},
			"receipt": receipt,
			# the sticker pieces this sale took off the shelf, and any "Sales to check" note about it
			"pieces": frappe.get_all("Tillpost Piece", filters={"sales_invoice": doc.name},
				fields=["name as code", "item_code", "piece_no", "status", "sold_on"], order_by="name asc"),
			"checks": frappe.get_all("Tillpost Sale Check", or_filters={"sales_invoice": doc.name, "earlier_invoice": doc.name},
				fields=["name", "problem", "piece", "status", "resolution"]),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def cancel_sales_invoice(invoice_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Cancel a submitted Sales Invoice using native ERPNext cancellation logic."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or data.get("name") or "").strip()

	if not inv_id:
		return respond({"success": False, "error": "Invoice ID is required."})

	with as_admin():
		if not frappe.db.exists("Sales Invoice", inv_id):
			return respond({"success": False, "error": f"Sales Invoice '{inv_id}' not found."})

		doc = frappe.get_doc("Sales Invoice", inv_id)
		if doc.docstatus != 1:
			return respond({
				"success": False,
				"error": f"Only submitted invoices can be cancelled (current docstatus: {doc.docstatus}).",
			})

		save_point = "cancel_sales_invoice"
		frappe.db.savepoint(save_point)
		try:
			doc.cancel()
			# Reverse earned loyalty points & restore redeemed points
			try:
				from tillpost.api.customers import reverse_loyalty_points_on_cancel
				reverse_loyalty_points_on_cancel(inv_id)
			except Exception:
				pass

			return respond({
				"success": True,
				"message": f"Sales Invoice '{inv_id}' cancelled successfully.",
				"status": doc.status,
				"docstatus": doc.docstatus,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to cancel invoice: {str(e)}"})


def _bd_phone(v: Any) -> str:
	"""01XXXXXXXXX, or '' when it is not a Bangladesh mobile number."""
	import re
	d = re.sub(r"\D", "", str(v or ""))
	d = d[2:] if d.startswith("880") else d
	return d if re.fullmatch(r"01[3-9]\d{8}", d) else ""


def customer_by_phone(phone: str) -> str:
	"""The customer with this mobile number, added the first time it is seen."""
	from tillpost.api.pos import create_customer
	return frappe.db.get_value("Customer", {"mobile_no": phone, "disabled": 0}) or create_customer(phone=phone)["customer"]["name"]


@frappe.whitelist(methods=["POST"], allow_guest=True)
def fix_sale(**kwargs: Any) -> dict[str, Any]:
	"""invoice_id, total (the money really taken), customer_phone. A finished sale can't be edited, so it is
	cancelled and replaced by a copy (same date, items and stickers) with the fix; stock ends where it was."""
	d = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(d.get("invoice_id") or "").strip()
	total = flt(d.get("total"), 2)
	phone_in = str(d.get("customer_phone") or "").strip()
	phone = _bd_phone(phone_in)
	with as_admin():
		if not inv_id or not frappe.db.exists("Sales Invoice", inv_id):
			return respond({"success": False, "error": "Sale not found."})
		old = frappe.get_doc("Sales Invoice", inv_id)
		if old.docstatus != 1 or old.is_return:
			return respond({"success": False, "error": "Only a finished sale can be fixed."})
		if frappe.db.exists("Sales Invoice", {"return_against": inv_id, "docstatus": 1}):
			return respond({"success": False, "error": "Something from this sale was taken back, so it can't be fixed here."})
		if phone_in and not phone:
			return respond({"success": False, "error": "That is not a valid mobile number."})
		if total < 0 or (total and total > flt(old.grand_total) + flt(old.discount_amount)):
			return respond({"success": False, "error": "The price can't be more than the items cost."})
		price_changes = bool(total) and abs(total - flt(old.rounded_total or old.grand_total)) >= 0.01
		if not price_changes and not phone:
			return respond({"success": False, "error": "Nothing to change."})

		sp = "fix_sale"
		frappe.db.savepoint(sp)
		try:
			new = frappe.copy_doc(old)
			new.amended_from, new.set_posting_time = old.name, 1
			if new.meta.has_field("client_tx_id"):
				new.client_tx_id = None  # unique: it belongs to the first sale
			new.posting_date, new.posting_time = old.posting_date, old.posting_time
			if phone:
				new.customer = customer_by_phone(phone)
				for f in ("contact_person", "contact_display", "contact_mobile", "contact_email", "customer_address", "address_display"):
					new.set(f, None)  # they were the old customer's
				new.customer_name = frappe.db.get_value("Customer", new.customer, "customer_name")
			if price_changes:
				new.apply_discount_on, new.additional_discount_percentage = "Grand Total", 0
				new.discount_amount = flt(old.discount_amount) + flt(old.grand_total) - total
			new.run_method("calculate_taxes_and_totals")
			# the money taken = the new total: take the difference off the last payments first
			over = sum(flt(p.amount) for p in new.payments) - flt(new.rounded_total or new.grand_total)
			for p in reversed(new.payments):
				cut = min(max(over, 0), flt(p.amount))
				p.amount, p.base_amount, over = flt(p.amount) - cut, flt(p.amount) - cut, over - cut
			old.cancel()
			try:
				from tillpost.api.customers import reverse_loyalty_points_on_cancel
				reverse_loyalty_points_on_cancel(inv_id)
			except Exception:
				pass
			new.insert(ignore_permissions=True)
			new.submit()
			frappe.db.set_value("Tillpost Piece", {"sales_invoice": old.name}, "sales_invoice", new.name)
			frappe.get_doc({"doctype": "Comment", "comment_type": "Comment", "reference_doctype": "Sales Invoice",
				"reference_name": new.name, "content": f"Fixed from {old.name}: total {flt(old.rounded_total or old.grand_total)} → {flt(new.rounded_total or new.grand_total)}"
				+ (f", customer {phone}" if phone else "") + (f". {d.get('reason')}" if d.get("reason") else "")}).insert(ignore_permissions=True)
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point=sp)
			return respond({"success": False, "error": f"Could not fix the sale: {e}"})
		return respond({"success": True, "invoice_id": new.name, "total": flt(new.rounded_total or new.grand_total), "customer": new.customer})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def emergency_sale_correction(
	invoice_id: str | None = None,
	correction_type: str | None = None,
	reason: str | None = None,
	operator: str | None = None,
	approver: str | None = None,
	master_token: str | None = None,
	master_password: str | None = None,
	return_items: list[dict[str, Any]] | dict[str, Any] | None = None,
	refund_mode: str | None = None,
	refund_amount: float | int | None = None,
	refund_payments: list[dict[str, Any]] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Privileged Emergency Sale Correction workflow.
	Supports:
	1. Void/Cancel duplicate or mistakenly submitted sales.
	2. Partial or Full Sales Returns / Credit Notes with refund & customer dues handling.
	3. Void/Cancel mistakenly submitted Credit Notes / Returns with full GL & stock restoration.
	Enforces:
	- Master Control / supervisor authorization with actual approver identity tracking
	- Concurrency row locking & idempotency
	- Trusted server-side operator session derivation
	- Item-level return quantity limits & cumulative returnable tracking
	- Proper GL accounting: unpaid credit sales reduce receivable dues without issuing cash
	- Support for split-tender refunds across Cash, bKash, Nagad, Card
	- Audit trail preservation and printable vouchers.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or data.get("name") or "").strip()
	corr_type = str(correction_type or data.get("correction_type") or "cancel").strip().lower()
	corr_reason = str(reason or data.get("reason") or "").strip()
	client_op = str(operator or data.get("operator") or "").strip()
	approver_param = str(approver or data.get("approver") or data.get("supervisor") or "").strip()
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()
	ret_items = return_items if return_items is not None else data.get("return_items")
	ref_mode = str(refund_mode or data.get("refund_mode") or "").strip()
	ref_amt = refund_amount if refund_amount is not None else data.get("refund_amount")
	ref_payments = refund_payments or data.get("refund_payments")

	# 1. Authorization Guard
	from tillpost.api.auth import is_master_authorized, get_master_approver
	if not is_master_authorized(m_token, m_pass):
		return respond({
			"success": False,
			"requires_master_control": True,
			"error": "Master Control or authorized supervisor approval is required for Emergency Sale Correction.",
		})

	# 2. Validate Invoice ID
	if not inv_id:
		return respond({"success": False, "error": "Sales Invoice ID is required."})

	# 3. Validate Mandatory Reason (min 5 chars)
	if not corr_reason or len(corr_reason) < 5:
		return respond({
			"success": False,
			"error": "A mandatory correction reason of at least 5 characters is required.",
		})

	# 4. Validate Correction Type
	if corr_type not in ("cancel", "return"):
		return respond({
			"success": False,
			"error": f"Invalid correction type '{corr_type}'. Supported: 'cancel', 'return'.",
		})

	# 5. Derive Trusted Server-Side Operator Identity & Approver Identity
	trusted_op = "Cashier"
	if hasattr(frappe, "session") and frappe.session and frappe.session.user and frappe.session.user != "Guest":
		emp_name = frappe.db.get_value("Employee", {"user_id": frappe.session.user}, "employee_name")
		trusted_op = emp_name or frappe.session.user
		if client_op and client_op not in (trusted_op, "Cashier"):
			trusted_op = f"{client_op} (Session: {trusted_op})"
	elif client_op:
		trusted_op = client_op

	approver_name = approver_param
	if not approver_name and m_token:
		approver_name = get_master_approver(m_token) or ""
	if not approver_name and hasattr(frappe, "session") and frappe.session and frappe.session.user and frappe.session.user != "Guest":
		emp_appr = frappe.db.get_value("Employee", {"user_id": frappe.session.user}, "employee_name")
		approver_name = emp_appr or frappe.session.user
	if not approver_name:
		approver_name = "Master Control Administrator"

	with as_admin():
		# 6. Concurrency & Row Locking (FOR UPDATE)
		locked_rows = frappe.db.sql(
			"""
			SELECT name, docstatus, is_return, return_against, grand_total, paid_amount, outstanding_amount, set_warehouse, customer, customer_name, currency, posting_date, posting_time
			FROM `tabSales Invoice`
			WHERE name = %s
			FOR UPDATE
			""",
			inv_id,
			as_dict=True,
		)
		if not locked_rows:
			return respond({"success": False, "error": f"Sales Invoice '{inv_id}' not found."})

		inv_row = locked_rows[0]

		# 7. Status checks
		if inv_row.docstatus == 2:
			return respond({
				"success": False,
				"error": f"Sales Invoice '{inv_id}' is already cancelled. Accidental re-cancellation prevented.",
			})

		if inv_row.docstatus != 1:
			return respond({
				"success": False,
				"error": f"Cannot correct invoice with docstatus {inv_row.docstatus}. Only active submitted invoices can be corrected.",
			})

		if inv_row.is_return == 1 and corr_type == "return":
			return respond({
				"success": False,
				"error": f"Invoice '{inv_id}' is already a Credit Note / Return document and cannot be returned.",
			})

		doc = frappe.get_doc("Sales Invoice", inv_id)
		now_str = str(now_datetime())[:19]
		save_point = "emergency_sale_correction"
		frappe.db.savepoint(save_point)

		try:
			if corr_type == "cancel":
				is_cancelling_return = bool(inv_row.is_return == 1)
				orig_inv_id = getattr(doc, "return_against", None) if is_cancelling_return else None

				# Prevent cancellation if active Credit Notes are linked (for original invoices)
				if not is_cancelling_return:
					active_returns = frappe.get_all(
						"Sales Invoice",
						filters={"return_against": inv_id, "docstatus": 1},
						pluck="name",
					)
					if active_returns:
						return respond({
							"success": False,
							"error": f"Cannot cancel invoice '{inv_id}' because Credit Note(s) {', '.join(active_returns)} are linked against it. Cancel those returns first.",
						})

				# Execute native cancellation
				doc.cancel()

				# Reverse loyalty points if any
				try:
					from tillpost.api.customers import reverse_loyalty_points_on_cancel
					reverse_loyalty_points_on_cancel(inv_id)
				except Exception:
					pass

				# Record audit comment in Frappe
				corr_label = "CREDIT NOTE CANCELLATION (VOID)" if is_cancelling_return else "SALE CANCELLATION (VOID)"
				audit_content = (
					f"<b>EMERGENCY {corr_label}</b><br>"
					f"<b>Reason:</b> {frappe.utils.escape_html(corr_reason)}<br>"
					f"<b>Operator:</b> {frappe.utils.escape_html(trusted_op)}<br>"
					f"<b>Authorized By:</b> {frappe.utils.escape_html(approver_name)}<br>"
					f"<b>Timestamp:</b> {now_str}<br>"
					f"<b>Reversal Status:</b> Stock and GL entries reversed and cancelled"
				)
				frappe.get_doc({
					"doctype": "Comment",
					"comment_type": "Workflow",
					"reference_doctype": "Sales Invoice",
					"reference_name": inv_id,
					"content": audit_content,
				}).insert(ignore_permissions=True)

				if is_cancelling_return and orig_inv_id:
					frappe.get_doc({
						"doctype": "Comment",
						"comment_type": "Workflow",
						"reference_doctype": "Sales Invoice",
						"reference_name": orig_inv_id,
						"content": (
							f"<b>CREDIT NOTE VOIDED:</b> Credit Note {inv_id} was cancelled.<br>"
							f"<b>Reason:</b> {frappe.utils.escape_html(corr_reason)}<br>"
							f"<b>Authorized By:</b> {frappe.utils.escape_html(approver_name)}<br>"
							f"<b>Timestamp:</b> {now_str}"
						),
					}).insert(ignore_permissions=True)

				# Generate printable correction voucher
				voucher_lines = [
					"=" * 48,
					"       TILLPOST - SALE CORRECTION VOUCHER",
					"=" * 48,
					f"Correction Type:   {corr_label}",
					f"Document Number:   {doc.name}",
					f"Posting Date/Time: {doc.posting_date} {str(doc.posting_time)[:8]}",
					f"Customer:          {doc.customer_name or doc.customer}",
					f"Original Total:    {doc.currency or 'BDT'} {flt(doc.grand_total, 2):,.2f}",
					"Status:            CANCELLED (docstatus: 2)",
					"-" * 48,
					"REVERSED ITEMS:",
				]
				for it in doc.items:
					voucher_lines.append(
						f"  {it.item_code} x {flt(it.qty):g} {it.uom or 'Nos'} @ {flt(it.rate, 2):,.2f} = {flt(it.amount, 2):,.2f}"
					)
				voucher_lines.extend([
					"-" * 48,
					"AUDIT & REVERSAL DETAILS:",
					f"Stock Restored:    Yes (returned to {doc.set_warehouse or 'Stores - DS'})",
					"General Ledger:    Active entries marked cancelled",
					f"Correction Reason: {corr_reason}",
					f"Operator:          {trusted_op}",
					f"Authorized By:     {approver_name}",
					f"Audit Timestamp:   {now_str}",
					"-" * 48,
					"Authorized Signature: ________________________",
					"=" * 48,
				])
				correction_record = "\n".join(voucher_lines)

				frappe.db.commit()

				return respond({
					"success": True,
					"correction_type": "cancel",
					"is_credit_note": is_cancelling_return,
					"invoice_id": inv_id,
					"status": "Cancelled",
					"docstatus": 2,
					"approver": approver_name,
					"correction_record": correction_record,
					"message": f"{'Credit Note' if is_cancelling_return else 'Sales Invoice'} '{inv_id}' successfully cancelled and reversed.",
				})

			elif corr_type == "return":
				# Calculate cumulative returned quantities across all submitted returns for each item
				ret_rows = frappe.db.sql(
					"""
					SELECT child.sales_invoice_item, child.item_code, SUM(ABS(child.qty)) as qty
					FROM `tabSales Invoice Item` child
					JOIN `tabSales Invoice` par ON child.parent = par.name
					WHERE par.docstatus = 1 AND par.is_return = 1 AND par.return_against = %s
					GROUP BY child.sales_invoice_item, child.item_code
					""",
					inv_id,
					as_dict=True,
				)
				already_returned_map = {}
				for r in ret_rows:
					if r.sales_invoice_item:
						already_returned_map[r.sales_invoice_item] = flt(r.qty)
					already_returned_map[r.item_code] = already_returned_map.get(r.item_code, 0.0) + flt(r.qty)

				# Map remaining returnable quantities per item on original invoice
				returnable_per_item = {}
				for it in doc.items:
					orig_q = flt(it.qty)
					already_q = already_returned_map.get(it.name, already_returned_map.get(it.item_code, 0.0))
					rem_q = max(0.0, orig_q - already_q)
					returnable_per_item[it.name] = rem_q
					returnable_per_item[it.item_code] = rem_q

				total_returnable_qty = sum(
					returnable_per_item.get(it.name, 0.0) for it in doc.items
				)
				if total_returnable_qty <= 0:
					return respond({
						"success": False,
						"error": f"Invoice '{inv_id}' has already been fully returned. No returnable items remain.",
					})

				# Parse return_items filter if provided
				requested_qtys = None
				if ret_items is not None:
					requested_qtys = {}
					if isinstance(ret_items, dict):
						for k, v in ret_items.items():
							requested_qtys[str(k).strip()] = flt(v)
					elif isinstance(ret_items, list):
						for entry in ret_items:
							if isinstance(entry, dict):
								code = entry.get("item_code") or entry.get("name") or entry.get("sales_invoice_item")
								q = entry.get("qty", entry.get("return_qty", 0.0))
								if code:
									requested_qtys[str(code).strip()] = flt(q)

					# Validate requested return quantities
					has_positive_return = False
					for it in doc.items:
						req_q = requested_qtys.get(it.name, requested_qtys.get(it.item_code, 0.0))
						if req_q < 0:
							return respond({
								"success": False,
								"error": f"Return quantity cannot be negative for '{it.item_name or it.item_code}'.",
							})
						rem_q = returnable_per_item.get(it.name, returnable_per_item.get(it.item_code, 0.0))
						if req_q > rem_q:
							return respond({
								"success": False,
								"error": f"Cannot return {req_q:g} units of '{it.item_name or it.item_code}'. Only {rem_q:g} returnable units remain.",
							})
						if req_q > 0:
							has_positive_return = True

					if not has_positive_return:
						return respond({
							"success": False,
							"error": "At least one item must have a return quantity greater than 0.",
						})

				# Native ERPNext Return / Credit Note initialization
				from erpnext.controllers.sales_and_purchase_return import make_return_doc
				ret_doc = make_return_doc("Sales Invoice", inv_id)
				from tillpost.api.utils import ensure_return_after_original
				ensure_return_after_original(ret_doc, doc)

				# Filter and adjust items in ret_doc
				new_items = []
				is_partial = False
				code_left = dict(requested_qtys or {})  # a qty asked by item code is used up across lines, not repeated per line
				for r_item in ret_doc.items:
					orig_match = next((oi for oi in doc.items if oi.name == r_item.sales_invoice_item), None) or next(
						(oi for oi in doc.items if oi.item_code == r_item.item_code), None)
					orig_id = orig_match.name if orig_match else r_item.sales_invoice_item
					item_code = r_item.item_code
					rem_q = returnable_per_item.get(orig_id, returnable_per_item.get(item_code, 0.0))

					if requested_qtys is not None:
						if orig_id in requested_qtys:
							target_q = requested_qtys[orig_id]
						else:
							target_q = min(flt(code_left.get(item_code, 0.0)), rem_q)
							if item_code in code_left:
								code_left[item_code] = flt(code_left[item_code]) - target_q
					else:
						target_q = rem_q

					if target_q > 0:
						if orig_match and target_q < flt(orig_match.qty):
							is_partial = True
						r_item.qty = -1 * abs(flt(target_q))
						r_item.stock_qty = -1 * abs(flt(target_q) * flt(r_item.conversion_factor or 1))
						new_items.append(r_item)
					else:
						is_partial = True

				if not new_items:
					return respond({"success": False, "error": "No items to return."})

				ret_doc.items = new_items
				from tillpost.api.utils import prorate_return_discount
				prorate_return_discount(ret_doc, doc)
				ret_doc.run_method("calculate_taxes_and_totals")

				# Payment and Refund calculation
				total_return_val = abs(flt(ret_doc.grand_total))

				# Calculate maximum allowable cash refund
				prior_refunds = frappe.db.sql(
					"""
					SELECT SUM(ABS(p.amount)) as refund_total
					FROM `tabSales Invoice Payment` p
					JOIN `tabSales Invoice` par ON p.parent = par.name
					WHERE par.docstatus = 1 AND par.is_return = 1 AND par.return_against = %s
					""",
					inv_id,
					as_dict=True,
				)
				already_refunded_cash = flt(prior_refunds[0].refund_total) if prior_refunds and prior_refunds[0].refund_total else 0.0
				orig_paid = flt(doc.paid_amount)
				max_cash_refundable = max(0.0, orig_paid - already_refunded_cash)

				actual_refund_mode = ref_mode or (doc.payments[0].mode_of_payment if doc.payments else "Cash")

				ret_doc.payments = []
				if orig_paid <= 0:
					# Unpaid credit sale: 0 cash refund, full return credits customer receivable dues
					cash_refund = 0.0
					credit_to_dues = total_return_val
				else:
					if ref_payments and isinstance(ref_payments, list):
						# Split-tender refund handling
						total_split_requested = sum(abs(flt(rp.get("amount", 0.0))) for rp in ref_payments)
						cash_refund = min(total_split_requested, total_return_val, max_cash_refundable)
						credit_to_dues = max(0.0, total_return_val - cash_refund)

						# Apportion across split payment rows
						remaining_refund_budget = cash_refund
						for rp in ref_payments:
							p_mode = rp.get("mode_of_payment") or "Cash"
							req_p_amt = abs(flt(rp.get("amount", 0.0)))
							allocated = min(req_p_amt, remaining_refund_budget)
							if allocated > 0:
								ret_doc.append("payments", {
									"mode_of_payment": p_mode,
									"amount": -1 * allocated,
								})
								remaining_refund_budget -= allocated
					else:
						if ref_amt is not None:
							cash_refund = min(flt(ref_amt), total_return_val, max_cash_refundable)
						else:
							cash_refund = min(total_return_val, max_cash_refundable)
						credit_to_dues = max(0.0, total_return_val - cash_refund)

						if cash_refund > 0:
							ret_doc.append("payments", {
								"mode_of_payment": actual_refund_mode,
								"amount": -1 * cash_refund,
							})

				ret_doc.remarks = (
					f"Emergency Sale Return against {inv_id}\n"
					f"Reason: {corr_reason}\n"
					f"Operator: {trusted_op}\n"
					f"Approver: {approver_name}\n"
					f"Cash Refund: {cash_refund:.2f} ({actual_refund_mode})\n"
					f"Credit to Dues / Balance: {credit_to_dues:.2f}"
				)

				ret_doc.insert(ignore_permissions=True)
				ret_doc.submit()

				# Audit Comment on original invoice
				corr_subtitle = "PARTIAL SALES RETURN" if is_partial else "FULL SALES RETURN"
				orig_audit = (
					f"<b>EMERGENCY {corr_subtitle} (CREDIT NOTE ISSUED)</b><br>"
					f"<b>Credit Note:</b> {ret_doc.name}<br>"
					f"<b>Cash Refund:</b> {doc.currency or 'BDT'} {cash_refund:,.2f} ({actual_refund_mode if cash_refund > 0 else 'None'})<br>"
					f"<b>Credit to Dues:</b> {doc.currency or 'BDT'} {credit_to_dues:,.2f}<br>"
					f"<b>Reason:</b> {frappe.utils.escape_html(corr_reason)}<br>"
					f"<b>Operator:</b> {frappe.utils.escape_html(trusted_op)}<br>"
					f"<b>Authorized By:</b> {frappe.utils.escape_html(approver_name)}<br>"
					f"<b>Timestamp:</b> {now_str}"
				)
				frappe.get_doc({
					"doctype": "Comment",
					"comment_type": "Workflow",
					"reference_doctype": "Sales Invoice",
					"reference_name": inv_id,
					"content": orig_audit,
				}).insert(ignore_permissions=True)

				# Audit Comment on return document
				frappe.get_doc({
					"doctype": "Comment",
					"comment_type": "Workflow",
					"reference_doctype": "Sales Invoice",
					"reference_name": ret_doc.name,
					"content": f"Credit Note issued against original invoice {inv_id}. Reason: {frappe.utils.escape_html(corr_reason)}. Operator: {trusted_op}. Approver: {approver_name}",
				}).insert(ignore_permissions=True)

				# Printable Return / Credit Note voucher
				voucher_lines = [
					"=" * 48,
					"       TILLPOST - SALE RETURN VOUCHER",
					"=" * 48,
					f"Correction Type:   {corr_subtitle} / CREDIT NOTE",
					f"Credit Note No:    {ret_doc.name}",
					f"Original Invoice:  {doc.name}",
					f"Posting Date/Time: {ret_doc.posting_date} {str(ret_doc.posting_time)[:8]}",
					f"Customer:          {doc.customer_name or doc.customer}",
					"-" * 48,
					"RETURNED ITEMS:",
				]
				for it in ret_doc.items:
					voucher_lines.append(
						f"  {it.item_code} x {abs(flt(it.qty)):g} {it.uom or 'Nos'} @ {flt(it.rate, 2):,.2f} = {abs(flt(it.amount, 2)):,.2f}"
					)
				voucher_lines.extend([
					"-" * 48,
					f"Return Value:      {doc.currency or 'BDT'} {total_return_val:,.2f}",
					f"Cash Refunded:     {doc.currency or 'BDT'} {cash_refund:,.2f} ({actual_refund_mode if cash_refund > 0 else 'N/A'})",
					f"Credit to Dues:    {doc.currency or 'BDT'} {credit_to_dues:,.2f}",
					f"Stock Restored:    Yes (returned to {doc.set_warehouse or 'Stores - DS'})",
					f"Reason:            {corr_reason}",
					f"Operator:          {trusted_op}",
					f"Authorized By:     {approver_name}",
					f"Audit Timestamp:   {now_str}",
					"-" * 48,
					"Customer Signature:   ________________________",
					"Authorized Signature: ________________________",
					"=" * 48,
				])
				correction_record = "\n".join(voucher_lines)

				frappe.db.commit()

				return respond({
					"success": True,
					"correction_type": "return",
					"is_partial": is_partial,
					"invoice_id": inv_id,
					"return_invoice_id": ret_doc.name,
					"return_total": total_return_val,
					"refund_amount": cash_refund,
					"credit_to_dues": credit_to_dues,
					"refund_mode": actual_refund_mode if cash_refund > 0 else "None (Credit to Account)",
					"approver": approver_name,
					"returned_items": [{"item_code": it.item_code, "qty": abs(flt(it.qty)), "amount": abs(flt(it.amount))} for it in ret_doc.items],
					"status": "Return Submitted",
					"correction_record": correction_record,
					"message": f"{corr_subtitle.capitalize()} Credit Note '{ret_doc.name}' submitted successfully.",
				})

		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Correction failed: {str(e)}"})


# =============================================================================
# HISTORICAL SALES SPREADSHEET IMPORT & CALENDAR
# =============================================================================

def _normalize_header(header: str) -> str:
	"""Normalize column names in English and Bengali to internal field keys."""
	h = str(header or "").strip().lower()
	if h in ("date", "sales date", "posting date", "তারিখ", "sales_date", "day", "transaction date", "invoice date"):
		return "sales_date"
	if h in (
		"total sales", "total", "sales", "amount", "মোট", "বিক্রয়", "মোট বিক্রয়",
		"total_sales", "net sales", "grand total", "total amount", "টাকা", "বিক্রি",
	):
		return "total_sales"
	if h in ("cash sales", "cash", "নগদ", "নগদ বিক্রয়", "cash_sales", "paid amount", "paid", "নগদে"):
		return "cash_sales"
	if h in ("credit sales", "credit", "বাকি", "ধার", "বাকি বিক্রয়", "credit_sales", "due", "বাকিতে"):
		return "credit_sales"
	if h in ("notes", "note", "remarks", "description", "মন্তব্য", "comment", "details", "বিবরণ"):
		return "notes"
	return h


def _clean_numeric(val: Any) -> float:
	"""Clean and convert string or numeric cell value to float."""
	if val is None or val == "":
		return 0.0
	if isinstance(val, (int, float)):
		return float(val)
	s = str(val).strip()
	for symbol in ("৳", "Tk", "tk", "BDT", "bdt", "$", ",", " "):
		s = s.replace(symbol, "")
	return float(s)


def _parse_flexible_date(val: Any) -> str | None:
	"""Parse date from various string formats or datetime/date objects."""
	if val is None or val == "":
		return None
	if isinstance(val, (datetime.date, datetime.datetime)):
		return val.strftime("%Y-%m-%d")
	s = str(val).strip()
	for fmt in ("%Y-%m-%d", "%d/%m/%Y", "%d-%m-%Y", "%m/%d/%Y", "%Y/%m/%d", "%d.%m.%Y", "%Y.%m.%d"):
		try:
			return datetime.datetime.strptime(s, fmt).strftime("%Y-%m-%d")
		except ValueError:
			continue
	try:
		d = getdate(s)
		if d:
			return str(d)
	except Exception:
		pass
	return None


def _fetch_google_sheet_csv(url: str) -> str:
	"""Fetch CSV content from a public/shared Google Sheets URL."""
	import re
	import urllib.error
	import urllib.request

	clean_url = str(url or "").strip()
	match = re.search(r"/spreadsheets/d/([a-zA-Z0-9-_]+)", clean_url)
	if not match:
		raise ValueError("Invalid Google Sheets URL. URL must contain '/spreadsheets/d/<SHEET_ID>'")

	sheet_id = match.group(1)
	gid = "0"
	gid_match = re.search(r"[#&?]gid=([0-9]+)", clean_url)
	if gid_match:
		gid = gid_match.group(1)

	export_url = f"https://docs.google.com/spreadsheets/d/{sheet_id}/export?format=csv&gid={gid}"
	req = urllib.request.Request(
		export_url,
		headers={"User-Agent": "Mozilla/5.0 (compatible; TillpostRetail/1.0)"},
	)
	try:
		with urllib.request.urlopen(req, timeout=12) as response:
			raw_bytes = response.read()
			text = raw_bytes.decode("utf-8", errors="replace")
			if "<html" in text.lower() or "google.com/accounts" in text.lower() or "accounts.google.com" in text.lower():
				raise PermissionError(
					"Cannot access Google Sheet. The sheet appears to be private. "
					"Please set link sharing to 'Anyone with the link can view' (or Publish to Web), "
					"or download the spreadsheet as XLSX/CSV and upload it directly."
				)
			return text
	except urllib.error.HTTPError as e:
		if e.code in (401, 403, 404):
			raise PermissionError(
				"Cannot access Google Sheet (HTTP %s). Please ensure link sharing is set to "
				"'Anyone with the link can view'." % e.code
			)
		raise RuntimeError(f"Google Sheets request failed with HTTP status {e.code}")
	except urllib.error.URLError as e:
		raise RuntimeError(f"Network error while connecting to Google Sheets: {e.reason}")


def _extract_sheet_rows(
	file_content: str | bytes | None = None,
	filename: str | None = None,
	raw_csv_text: str | None = None,
) -> list[list[Any]]:
	"""Extract 2D tabular rows from raw CSV text or binary CSV/XLSX bytes."""
	if raw_csv_text and str(raw_csv_text).strip():
		text = str(raw_csv_text).strip()
		# Sniff delimiter
		delimiter = ","
		for d in (",", "\t", ";", "|"):
			if d in text[:500]:
				delimiter = d
				break
		reader = csv.reader(io.StringIO(text), delimiter=delimiter)
		return [list(r) for r in reader if any(str(c).strip() for c in r)]

	if not file_content:
		return []

	# Decode base64 if string
	raw_bytes: bytes
	if isinstance(file_content, str):
		content_str = file_content.strip()
		if "base64," in content_str:
			content_str = content_str.split("base64,")[1]
		try:
			raw_bytes = base64.b64decode(content_str)
		except Exception:
			raw_bytes = content_str.encode("utf-8")
	else:
		raw_bytes = bytes(file_content)

	fname = str(filename or "").lower()
	if fname.endswith(".xlsx") or fname.endswith(".xls") or raw_bytes[:4] == b"PK\x03\x04":
		import openpyxl
		wb = openpyxl.load_workbook(io.BytesIO(raw_bytes), data_only=True)
		ws = wb.active
		rows = []
		for r in ws.iter_rows(values_only=True):
			if any(c is not None and str(c).strip() != "" for c in r):
				rows.append(list(r))
		return rows

	# Default to CSV decoding
	try:
		text = raw_bytes.decode("utf-8")
	except UnicodeDecodeError:
		text = raw_bytes.decode("latin-1")

	delimiter = ","
	for d in (",", "\t", ";", "|"):
		if d in text[:500]:
			delimiter = d
			break
	reader = csv.reader(io.StringIO(text), delimiter=delimiter)
	return [list(r) for r in reader if any(str(c).strip() for c in r)]


@frappe.whitelist(methods=["POST"], allow_guest=True)
def parse_and_validate_historical_sales(
	file_content: str | bytes | None = None,
	filename: str | None = None,
	raw_csv_text: str | None = None,
	sheet_url: str | None = None,
	column_mapping: dict[str, Any] | str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Parse spreadsheet and validate historical sales rows with detailed error reporting."""
	data = parse_payload(payload=None, kwargs=kwargs)
	f_content = file_content or data.get("file_content")
	f_name = filename or data.get("filename")
	c_text = raw_csv_text or data.get("raw_csv_text")
	s_url = str(sheet_url or data.get("sheet_url") or "").strip()

	if s_url:
		try:
			c_text = _fetch_google_sheet_csv(s_url)
		except Exception as e:
			return respond({"success": False, "error": str(e)})

	col_map = column_mapping or data.get("column_mapping")
	if isinstance(col_map, str):
		try:
			import json
			col_map = json.loads(col_map)
		except Exception:
			col_map = {}
	if not isinstance(col_map, dict):
		col_map = {}

	try:
		rows = _extract_sheet_rows(f_content, f_name, c_text)
	except Exception as e:
		return respond({"success": False, "error": f"Failed to parse spreadsheet file: {str(e)}"})

	if not rows or len(rows) < 2:
		return respond({
			"success": False,
			"error": "Spreadsheet must contain a header row and at least one data row.",
		})

	raw_headers = [str(c or "").strip() for c in rows[0]]
	data_rows = rows[1:]

	# Determine field mapping: explicit col_map takes precedence over normalized auto-detection
	header_to_field: dict[int, str] = {}
	for idx, h in enumerate(raw_headers):
		field_key = col_map.get(h) or _normalize_header(h)
		if field_key in ("sales_date", "total_sales", "cash_sales", "credit_sales", "notes"):
			header_to_field[idx] = field_key

	fields_found = set(header_to_field.values())
	if "sales_date" not in fields_found:
		return respond({
			"success": False,
			"error": "Required 'Date' column not found in spreadsheet. Found columns: " + ", ".join(raw_headers),
			"headers": raw_headers,
		})

	has_total = "total_sales" in fields_found
	has_cash_credit = ("cash_sales" in fields_found) and ("credit_sales" in fields_found)
	if not (has_total or has_cash_credit):
		return respond({
			"success": False,
			"error": "Required 'Total Sales' column (or both 'Cash Sales' and 'Credit Sales') not found in spreadsheet.",
			"headers": raw_headers,
		})

	company = discover_company()
	valid_rows = []
	errors = []
	seen_dates_in_file = set()
	duplicates_in_file = 0

	for row_idx, r in enumerate(data_rows, start=2):
		row_dict: dict[str, Any] = {}
		for col_idx, field_key in header_to_field.items():
			val = r[col_idx] if col_idx < len(r) else None
			row_dict[field_key] = val

		# 1. Validate Date
		raw_date = row_dict.get("sales_date")
		parsed_date = _parse_flexible_date(raw_date)
		if not parsed_date:
			errors.append({
				"row": row_idx,
				"field": "sales_date",
				"error": f"Invalid or missing date '{raw_date}'",
				"raw_data": {raw_headers[i]: r[i] for i in range(min(len(raw_headers), len(r)))},
			})
			continue

		if parsed_date in seen_dates_in_file:
			duplicates_in_file += 1
			errors.append({
				"row": row_idx,
				"field": "sales_date",
				"error": f"Duplicate date '{parsed_date}' in spreadsheet (already found in earlier row)",
				"raw_data": {raw_headers[i]: r[i] for i in range(min(len(raw_headers), len(r)))},
			})
			continue
		seen_dates_in_file.add(parsed_date)

		# 2. Validate Numeric Sales Values
		try:
			raw_total = row_dict.get("total_sales")
			total_sales = _clean_numeric(raw_total) if raw_total is not None else 0.0
		except Exception:
			errors.append({
				"row": row_idx,
				"field": "total_sales",
				"error": f"Total sales value '{row_dict.get('total_sales')}' is not numeric",
				"raw_data": {raw_headers[i]: r[i] for i in range(min(len(raw_headers), len(r)))},
			})
			continue

		try:
			raw_cash = row_dict.get("cash_sales")
			cash_sales = _clean_numeric(raw_cash) if raw_cash is not None else 0.0
		except Exception:
			cash_sales = 0.0

		try:
			raw_credit = row_dict.get("credit_sales")
			credit_sales = _clean_numeric(raw_credit) if raw_credit is not None else 0.0
		except Exception:
			credit_sales = 0.0

		if total_sales < 0 or cash_sales < 0 or credit_sales < 0:
			errors.append({
				"row": row_idx,
				"field": "total_sales",
				"error": "Negative sales values are not supported",
				"raw_data": {raw_headers[i]: r[i] for i in range(min(len(raw_headers), len(r)))},
			})
			continue

		# If total_sales was 0 or omitted, but cash + credit provided
		if total_sales == 0.0 and (cash_sales > 0.0 or credit_sales > 0.0):
			total_sales = cash_sales + credit_sales
		elif total_sales > 0.0 and cash_sales == 0.0 and credit_sales == 0.0:
			# If only total_sales was specified, default cash_sales = total_sales
			cash_sales = total_sales

		notes = str(row_dict.get("notes") or "").strip()

		valid_rows.append({
			"sales_date": parsed_date,
			"total_sales": flt(total_sales, 2),
			"cash_sales": flt(cash_sales, 2),
			"credit_sales": flt(credit_sales, 2),
			"notes": notes,
		})

	# 3. Check for existing dates in database
	existing_dates: list[str] = []
	if seen_dates_in_file:
		with as_admin():
			filters = {"sales_date": ["in", list(seen_dates_in_file)]}
			if company:
				filters["company"] = company
			existing_dates = frappe.get_all(
				"Tillpost Historical Sale",
				filters=filters,
				pluck="sales_date",
			)
			existing_dates = [str(d) for d in existing_dates]

	total_sales_sum = sum(r["total_sales"] for r in valid_rows)

	return respond({
		"success": True,
		"headers": raw_headers,
		"mapped_fields": {raw_headers[i]: f for i, f in header_to_field.items()},
		"total_rows": len(data_rows),
		"valid_count": len(valid_rows),
		"error_count": len(errors),
		"duplicate_in_file_count": duplicates_in_file,
		"existing_in_db_count": len(existing_dates),
		"existing_dates": existing_dates,
		"errors": errors,
		"preview_rows": valid_rows[:50],
		"total_sales_sum": flt(total_sales_sum, 2),
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def import_historical_sales(
	rows: list[dict[str, Any]] | str | None = None,
	duplicate_handling: str = "skip",
	import_notes: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Persist validated historical sales rows into Tillpost Historical Sale records."""
	data = parse_payload(payload=None, kwargs=kwargs)
	raw_rows = rows if rows is not None else data.get("rows")
	if isinstance(raw_rows, str):
		import json
		try:
			raw_rows = json.loads(raw_rows)
		except Exception:
			raw_rows = []

	if not raw_rows or not isinstance(raw_rows, list):
		return respond({"success": False, "error": "No valid rows provided for import."})

	dup_mode = str(duplicate_handling or data.get("duplicate_handling") or "skip").lower().strip()
	notes_text = str(import_notes or data.get("import_notes") or "").strip()

	with as_admin():
		company = discover_company()
		batch_id = f"HIST-{now_datetime().strftime('%Y%m%d-%H%M%S')}"

		imported_count = 0
		skipped_count = 0
		updated_count = 0
		total_imported_amount = 0.0

		save_point = "import_historical_sales"
		frappe.db.savepoint(save_point)

		try:
			for r in raw_rows:
				s_date = str(r.get("sales_date") or "").strip()
				if not s_date:
					continue

				t_sales = flt(r.get("total_sales"), 2)
				c_sales = flt(r.get("cash_sales"), 2)
				cr_sales = flt(r.get("credit_sales"), 2)
				row_notes = str(r.get("notes") or notes_text).strip()

				# Check existing record
				existing_rec = frappe.db.get_value(
					"Tillpost Historical Sale",
					{"sales_date": s_date, "source": ["!=", "Halkhata"], **({"company": company} if company else {})},  # Halkhata days are Finance's
					["name", "total_sales"],
					as_dict=True,
				)

				if existing_rec:
					if dup_mode == "abort":
						frappe.db.rollback(save_point=save_point)
						return respond({
							"success": False,
							"error": f"Import aborted: Record for date '{s_date}' already exists in database.",
						})
					elif dup_mode == "skip":
						skipped_count += 1
						continue
					elif dup_mode == "overwrite":
						doc = frappe.get_doc("Tillpost Historical Sale", existing_rec["name"])
						doc.total_sales = t_sales
						doc.cash_sales = c_sales
						doc.credit_sales = cr_sales
						doc.notes = row_notes
						doc.import_batch = batch_id
						doc.source = "Historical Import (Overwritten)"
						doc.save(ignore_permissions=True)
						updated_count += 1
						total_imported_amount += t_sales
						continue

				# Create new record
				doc = frappe.get_doc({
					"doctype": "Tillpost Historical Sale",
					"sales_date": s_date,
					"total_sales": t_sales,
					"cash_sales": c_sales,
					"credit_sales": cr_sales,
					"notes": row_notes,
					"company": company,
					"source": "Historical Import",
					"import_batch": batch_id,
				})
				doc.insert(ignore_permissions=True)
				imported_count += 1
				total_imported_amount += t_sales

			frappe.db.commit()

			return respond({
				"success": True,
				"batch_id": batch_id,
				"imported_count": imported_count,
				"skipped_count": skipped_count,
				"updated_count": updated_count,
				"total_imported_amount": flt(total_imported_amount, 2),
				"message": f"Successfully imported {imported_count} record(s), updated {updated_count}, skipped {skipped_count}.",
			})

		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to persist historical sales: {str(e)}"})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_historical_sales(
	from_date: str | None = None,
	to_date: str | None = None,
	search: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated imported historical sales records with totals."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	q_search = str(search or data.get("search") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		company = discover_company()
		filters: dict[str, Any] = {}
		if company:
			filters["company"] = company

		if q_from and q_to:
			filters["sales_date"] = ["between", [q_from, q_to]]
		elif q_from:
			filters["sales_date"] = [">=", q_from]
		elif q_to:
			filters["sales_date"] = ["<=", q_to]

		or_filters = None
		if q_search:
			or_filters = [
				["Tillpost Historical Sale", "notes", "like", f"%{q_search}%"],
				["Tillpost Historical Sale", "sales_date", "like", f"%{q_search}%"],
				["Tillpost Historical Sale", "import_batch", "like", f"%{q_search}%"],
			]

		total_count = count_records("Tillpost Historical Sale", filters=filters, or_filters=or_filters)

		records = frappe.get_all(
			"Tillpost Historical Sale",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"sales_date",
				"total_sales",
				"cash_sales",
				"credit_sales",
				"notes",
				"source",
				"import_batch",
				"creation",
			],
			order_by="sales_date desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		for r in records:
			r["total_sales"] = flt(r.get("total_sales"), 2)
			r["cash_sales"] = flt(r.get("cash_sales"), 2)
			r["credit_sales"] = flt(r.get("credit_sales"), 2)

		# Summary across filtered range
		all_filtered = frappe.get_all(
			"Tillpost Historical Sale",
			filters=filters,
			or_filters=or_filters,
			fields=["total_sales", "cash_sales", "credit_sales"],
		)
		sum_total = sum(flt(x["total_sales"]) for x in all_filtered)
		sum_cash = sum(flt(x["cash_sales"]) for x in all_filtered)
		sum_credit = sum(flt(x["credit_sales"]) for x in all_filtered)

		return respond({
			"success": True,
			"records": records,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
			"summary": {
				"total_sales": flt(sum_total, 2),
				"cash_sales": flt(sum_cash, 2),
				"credit_sales": flt(sum_credit, 2),
				"days_count": total_count,
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_historical_sales(
	names: list[str] | str | None = None,
	import_batch: str | None = None,
	delete_all: bool = False,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Delete historical sales records for data correction, rollback, or automated tests."""
	data = parse_payload(payload=None, kwargs=kwargs)
	raw_names = names if names is not None else data.get("names")
	batch = str(import_batch or data.get("import_batch") or "").strip()
	is_all = bool(delete_all or data.get("delete_all"))

	if isinstance(raw_names, str):
		raw_names = [n.strip() for n in raw_names.split(",") if n.strip()]

	with as_admin():
		company = discover_company()
		deleted_count = 0

		if is_all:
			filters = {"source": ["!=", "Halkhata"], **({"company": company} if company else {})}  # never Finance's Halkhata days
			all_ids = frappe.get_all("Tillpost Historical Sale", filters=filters, pluck="name")
			for n in all_ids:
				frappe.delete_doc("Tillpost Historical Sale", n, ignore_permissions=True)
			deleted_count = len(all_ids)
			frappe.db.commit()
			return respond({"success": True, "deleted_count": deleted_count, "message": f"Deleted all {deleted_count} historical sales records."})

		if batch:
			filters = {"import_batch": batch}
			if company:
				filters["company"] = company
			b_ids = frappe.get_all("Tillpost Historical Sale", filters=filters, pluck="name")
			for n in b_ids:
				frappe.delete_doc("Tillpost Historical Sale", n, ignore_permissions=True)
			deleted_count = len(b_ids)
			frappe.db.commit()
			return respond({"success": True, "deleted_count": deleted_count, "message": f"Deleted {deleted_count} records from batch '{batch}'."})

		if raw_names:
			for n in raw_names:
				if frappe.db.exists("Tillpost Historical Sale", n):
					frappe.delete_doc("Tillpost Historical Sale", n, ignore_permissions=True)
					deleted_count += 1
			frappe.db.commit()
			return respond({"success": True, "deleted_count": deleted_count, "message": f"Deleted {deleted_count} record(s)."})

		return respond({"success": False, "error": "Specify names, import_batch, or delete_all=True."})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sales_calendar(
	year: int | None = None,
	month: int | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve comprehensive daily sales calendar data combining live POS invoices and imported historical sales."""
	data = parse_payload(payload=None, kwargs=kwargs)
	now = now_datetime()
	y = cint(year or data.get("year") or now.year)
	m = cint(month or data.get("month") or now.month)

	if y < 2000 or y > 2100 or m < 1 or m > 12:
		y, m = now.year, now.month

	import calendar
	_, num_days = calendar.monthrange(y, m)
	# calendar.weekday returns 0=Monday, 6=Sunday
	first_weekday = calendar.weekday(y, m, 1)

	start_date = f"{y:04d}-{m:02d}-01"
	end_date = f"{y:04d}-{m:02d}-{num_days:02d}"

	with as_admin():
		company = discover_company()

		# 1. Fetch submitted live POS invoices in range
		inv_filters = {
			"docstatus": 1,
			"posting_date": ["between", [start_date, end_date]],
		}
		if company:
			inv_filters["company"] = company

		live_invoices = frappe.get_all(
			"Sales Invoice",
			filters=inv_filters,
			fields=["name", "posting_date", "grand_total", "customer_name", "remarks"],
		)

		live_map: dict[str, dict[str, Any]] = defaultdict(lambda: {"total": 0.0, "count": 0, "invoices": []})
		for inv in live_invoices:
			d_str = str(inv["posting_date"])
			live_map[d_str]["total"] += flt(inv["grand_total"])
			live_map[d_str]["count"] += 1
			live_map[d_str]["invoices"].append({
				"name": inv["name"],
				"amount": flt(inv["grand_total"], 2),
				"customer": inv.get("customer_name") or "",
			})

		# 2. Fetch imported historical sales in range
		hist_filters = {
			"sales_date": ["between", [start_date, end_date]],
		}
		if company:
			hist_filters["company"] = company

		hist_records = frappe.get_all(
			"Tillpost Historical Sale",
			filters=hist_filters,
			fields=["name", "sales_date", "total_sales", "cash_sales", "credit_sales", "notes", "source"],
		)

		hist_map: dict[str, dict[str, Any]] = {}
		for h in hist_records:
			d_str = str(h["sales_date"])
			hist_map[d_str] = {
				"name": h["name"],
				"total": flt(h["total_sales"], 2),
				"cash": flt(h["cash_sales"], 2),
				"credit": flt(h["credit_sales"], 2),
				"notes": h.get("notes") or "",
				"source": h.get("source") or "Historical Import",
			}

		# 3. Construct 31-day calendar map
		calendar_days = {}
		total_month_sales = 0.0
		total_live_sales = 0.0
		total_hist_sales = 0.0
		active_days = 0

		for day in range(1, num_days + 1):
			d_str = f"{y:04d}-{m:02d}-{day:02d}"
			l_entry = live_map.get(d_str)
			h_entry = hist_map.get(d_str)

			has_live = l_entry is not None and l_entry["count"] > 0
			has_hist = h_entry is not None

			l_tot = flt(l_entry["total"], 2) if has_live else 0.0
			h_tot = flt(h_entry["total"], 2) if has_hist else 0.0
			combined_tot = flt(l_tot + h_tot, 2)

			if has_live or has_hist:
				active_days += 1
				total_month_sales += combined_tot
				total_live_sales += l_tot
				total_hist_sales += h_tot

			sales_type = "none"
			if has_live and has_hist:
				sales_type = "mixed"
			elif has_live:
				sales_type = "live"
			elif has_hist:
				sales_type = "historical"

			calendar_days[d_str] = {
				"date": d_str,
				"day": day,
				"has_sales": has_live or has_hist,
				"sales_type": sales_type,
				"total_sales": combined_tot,
				"live_total": l_tot,
				"live_count": l_entry["count"] if has_live else 0,
				"live_invoices": l_entry["invoices"] if has_live else [],
				"historical_total": h_tot,
				"historical_cash": h_entry["cash"] if has_hist else 0.0,
				"historical_credit": h_entry["credit"] if has_hist else 0.0,
				"historical_notes": h_entry["notes"] if has_hist else "",
			}

		month_names = [
			"", "January", "February", "March", "April", "May", "June",
			"July", "August", "September", "October", "November", "December",
		]

		return respond({
			"success": True,
			"year": y,
			"month": m,
			"month_name": month_names[m],
			"days_in_month": num_days,
			"first_day_weekday": first_weekday,
			"days": calendar_days,
			"summary": {
				"total_sales": flt(total_month_sales, 2),
				"live_sales": flt(total_live_sales, 2),
				"historical_sales": flt(total_hist_sales, 2),
				"live_invoices_count": len(live_invoices),
				"historical_days_count": len(hist_records),
				"active_days_count": active_days,
			},
		})


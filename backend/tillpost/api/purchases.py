# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Purchase, Intake, Returns & Exchange API Endpoints for Tillpost."""

import json
from typing import Any
import uuid

import frappe
from frappe.utils import cint, flt, today

from tillpost.api.size_profiles import canonicalize_size, validate_size_for_category
from tillpost.api.utils import as_admin, count_records, parse_payload, respond
from tillpost.setup.discovery import (
	discover_buying_price_list,
	discover_cash_account,
	discover_company,
	discover_price_list,
	discover_warehouse,
)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_purchase_invoices(
	search: str | None = None,
	supplier: str | None = None,
	status: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Purchase Invoices from ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_supplier = str(supplier or data.get("supplier") or "").strip()
	q_status = str(status or data.get("status") or "").strip()
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {}
		company = discover_company()
		if company:
			filters["company"] = company

		if q_supplier:
			filters["supplier"] = q_supplier

		if q_status:
			if q_status == "Cancelled":
				filters["docstatus"] = 2
			elif q_status == "Draft":
				filters["docstatus"] = 0
			elif q_status == "Return":
				filters["is_return"] = 1
				filters["docstatus"] = 1
			else:
				filters["status"] = q_status
				filters["docstatus"] = 1
		else:
			filters["docstatus"] = ["!=", 2]  # cancelled memos/returns only under the "Cancelled" filter

		if q_from and q_to:
			filters["posting_date"] = ["between", [q_from, q_to]]
		elif q_from:
			filters["posting_date"] = [">=", q_from]
		elif q_to:
			filters["posting_date"] = ["<=", q_to]

		or_filters = None
		if q_search:
			or_filters = [
				["Purchase Invoice", "name", "like", f"%{q_search}%"],
				["Purchase Invoice", "supplier_name", "like", f"%{q_search}%"],
				["Purchase Invoice", "bill_no", "like", f"%{q_search}%"],
			]

		total_count = count_records("Purchase Invoice", filters=filters, or_filters=or_filters)

		invoices = frappe.get_all(
			"Purchase Invoice",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"supplier",
				"supplier_name",
				"posting_date",
				"grand_total",
				"outstanding_amount",
				"status",
				"docstatus",
				"currency",
				"bill_no",
				"is_return",
				"return_against",
				"is_paid",
			],
			order_by="posting_date desc, creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		for inv in invoices:
			inv["grand_total"] = flt(inv.get("grand_total"), 2)
			inv["outstanding_amount"] = flt(inv.get("outstanding_amount"), 2)

		return respond({
			"success": True,
			"invoices": invoices,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_purchase_invoice_detail(invoice_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve full detail for a Purchase Invoice."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or data.get("name") or "").strip()

	if not inv_id:
		return respond({"success": False, "error": "Invoice ID is required."})

	with as_admin():
		if not frappe.db.exists("Purchase Invoice", inv_id):
			return respond({"success": False, "error": f"Purchase Invoice '{inv_id}' not found."})

		doc = frappe.get_doc("Purchase Invoice", inv_id)
		returned = abs(flt(frappe.db.sql("select sum(grand_total) from `tabPurchase Invoice` where return_against=%s and docstatus=1 and is_return=1",
										 doc.name)[0][0], 2)) if not doc.is_return else 0.0

		items = []
		for item in doc.items:
			items.append({
				"item_code": item.item_code,
				"item_name": item.item_name,
				"qty": flt(item.qty),
				"rate": flt(item.rate, 2),
				"amount": flt(item.amount, 2),
				"uom": item.uom or "Nos",
				"warehouse": getattr(item, "warehouse", ""),
				"purchase_invoice_item": item.name,
			})

		return respond({
			"success": True,
			"invoice": {
				"name": doc.name,
				"supplier": doc.supplier,
				"supplier_name": doc.supplier_name,
				"posting_date": str(doc.posting_date),
				"bill_no": getattr(doc, "bill_no", "") or "",
				"grand_total": flt(doc.grand_total, 2),
				"net_total": flt(doc.net_total, 2),
				"outstanding_amount": flt(doc.outstanding_amount, 2),
				# everything paid on this memo (at entry + later payments), not only "paid at entry"
				"paid_amount": 0.0 if doc.is_return else flt(doc.grand_total - doc.outstanding_amount - returned, 2),
				"returned_amount": returned,
				"is_paid": cint(getattr(doc, "is_paid", 0)),
				"is_return": cint(getattr(doc, "is_return", 0)),
				"return_against": getattr(doc, "return_against", "") or "",
				"status": doc.status,
				"docstatus": doc.docstatus,
				"currency": doc.currency or "BDT",
				"remarks": getattr(doc, "remarks", "") or "",
				"items": items,
			},
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_purchase_sources(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve unique list of previously used vendor/shop/market sources and active suppliers."""
	with as_admin():
		sources_set: set[str] = set()

		# 1. From Supplier doctype
		suppliers = frappe.get_all("Supplier", filters={"disabled": 0}, fields=["name", "supplier_name"])
		for s in suppliers:
			name = (s.get("supplier_name") or s.get("name") or "").strip()
			if name:
				sources_set.add(name)

		# 2. Distinct from Purchase Invoices
		pi_suppliers = frappe.db.sql(
			"SELECT DISTINCT supplier_name FROM `tabPurchase Invoice` WHERE docstatus != 2",
			as_dict=True,
		)
		for row in pi_suppliers:
			name = (row.get("supplier_name") or "").strip()
			if name:
				sources_set.add(name)

		sources = sorted(list(sources_set), key=lambda s: s.lower())
		return respond({"success": True, "sources": sources})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_pending_products(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve products pending specifications with their current stock and valuation rate."""
	with as_admin():
		warehouse = discover_warehouse()
		buying_pl = discover_buying_price_list()

		# Query items where code starts with PND- and disabled = 0
		pending_items = frappe.get_all(
			"Item",
			filters={
				"item_code": ["like", "PND-%"],
				"disabled": 0,
			},
			fields=["name", "item_code", "item_name", "item_group", "brand", "description", "creation"],
			order_by="creation desc",
		)

		result = []
		for item in pending_items:
			icode = item["item_code"]
			# Stock balance
			actual_qty = flt(
				frappe.db.get_value("Bin", {"item_code": icode, "warehouse": warehouse}, "actual_qty") or 0.0
			)
			val_rate = flt(
				frappe.db.get_value("Bin", {"item_code": icode, "warehouse": warehouse}, "valuation_rate") or 0.0, 2
			)

			# Default buying price list rate if val_rate is 0
			if val_rate <= 0:
				price_rate = frappe.db.get_value(
					"Item Price",
					{"item_code": icode, "price_list": buying_pl},
					"price_list_rate",
				)
				if price_rate:
					val_rate = flt(price_rate, 2)

			if actual_qty > 0:
				result.append({
					"item_code": icode,
					"item_name": item["item_name"],
					"item_group": item["item_group"],
					"brand": item.get("brand") or "",
					"stock_qty": actual_qty,
					"valuation_rate": val_rate,
					"description": item.get("description") or "",
					"creation": str(item.get("creation")),
				})

		return respond({"success": True, "pending_products": result})


def _item_by_name(text: str) -> str:
	"""A product typed by its exact name instead of its code. Returns its code, or the text unchanged when no single
	product has that name. A name shared by several colours/sizes can't be guessed, so it says which codes to use."""
	if not text:
		return text
	rows = frappe.get_all("Item", filters={"item_name": text, "disabled": 0}, fields=["name", "has_variants"])
	buyable = [r.name for r in rows if not r.has_variants]
	if len(buyable) == 1:
		return buyable[0]
	templates = [r.name for r in rows if r.has_variants]
	# An empty "in" filter matches every item, so only look up variants when there is a template.
	variants = buyable or (templates and frappe.get_all("Item", filters={"variant_of": ["in", templates], "disabled": 0}, pluck="name", limit=6))
	if variants:
		frappe.throw(
			f"'{text}' comes in several colours/sizes. Type the exact item code of the one you bought, "
			f"e.g. {', '.join(variants[:5])}."
		)
	return text


def _ensure_supplier(supplier_name: str) -> str:
	"""Ensure a Supplier record exists for the given shop/vendor name."""
	supp = supplier_name.strip()
	if not supp:
		supp = "Local Clothing Market"

	if frappe.db.exists("Supplier", supp):
		return supp

	# Check by supplier_name
	existing = frappe.db.get_value("Supplier", {"supplier_name": supp}, "name")
	if existing:
		return str(existing)

	s_doc = frappe.new_doc("Supplier")
	s_doc.supplier_name = supp
	s_doc.supplier_group = "All Supplier Groups"
	s_doc.insert(ignore_permissions=True)
	return s_doc.name


def _update_or_create_item_price(item_code: str, price_list: str, rate: float, selling: int = 0, buying: int = 0) -> None:
	"""Upsert standard item price."""
	if rate <= 0:
		return

	existing = frappe.db.get_value(
		"Item Price",
		{"item_code": item_code, "price_list": price_list},
		"name",
	)
	if existing:
		p_doc = frappe.get_doc("Item Price", existing)
		p_doc.price_list_rate = rate
		p_doc.save(ignore_permissions=True)
	else:
		p_doc = frappe.new_doc("Item Price")
		p_doc.item_code = item_code
		p_doc.price_list = price_list
		p_doc.price_list_rate = rate
		p_doc.selling = selling
		p_doc.buying = buying
		p_doc.insert(ignore_permissions=True)


def book_market_expenses(company: str, expense_head: str, amount: float, memo: str, notes: str, paid_from: str | None = None,
						 posting_date: str | None = None) -> str:
	"""Rickshaw/porter fares on a buying trip: an expense paid from the trip's money (Cash unless the memo says another
	account), dated like the memo, never part of the supplier's bill."""
	je = frappe.new_doc("Journal Entry")
	je.voucher_type = "Cash Entry"
	je.company = company
	je.posting_date = posting_date or today()
	je.user_remark = f"Market expenses for purchase memo {memo}: {notes}"
	je.append("accounts", {"account": expense_head, "debit_in_account_currency": flt(amount, 2)})
	je.append("accounts", {"account": paid_from or discover_cash_account(company=company), "credit_in_account_currency": flt(amount, 2)})
	je.insert(ignore_permissions=True)
	je.submit()
	return je.name


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_purchase_intake(
	supplier: str | None = None,
	posting_date: str | None = None,
	bill_no: str | None = None,
	items: list[dict[str, Any]] | None = None,
	expenses: list[dict[str, Any]] | None = None,
	payment_status: str | None = None,
	amount_paid: float | None = None,
	mode_of_payment: str | None = None,
	remarks: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Multi-line purchase memo intake: records stock, pending/new items, landed expenses, and payment."""
	data = parse_payload(payload=None, kwargs=kwargs)
	supp_input = str(supplier or data.get("supplier") or "").strip()
	p_date = str(posting_date or data.get("posting_date") or today()).strip()
	b_no = str(bill_no or data.get("bill_no") or "").strip()
	raw_items = items if items is not None else data.get("items")
	raw_expenses = expenses if expenses is not None else data.get("expenses")
	pay_status = str(payment_status or data.get("payment_status") or "Paid").strip()
	amt_paid = flt(amount_paid if amount_paid is not None else data.get("amount_paid", 0.0), 2)
	pay_mode = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	user_remarks = str(remarks or data.get("remarks") or "").strip()

	if isinstance(raw_items, str):
		try:
			raw_items = json.loads(raw_items)
		except Exception:
			raw_items = []

	if isinstance(raw_expenses, str):
		try:
			raw_expenses = json.loads(raw_expenses)
		except Exception:
			raw_expenses = []

	if not supp_input:
		return respond({"success": False, "error": "Shop / vendor name is required."})

	if not raw_items or not isinstance(raw_items, list):
		return respond({"success": False, "error": "At least one item is required for purchase intake."})

	with as_admin():
		company = discover_company()
		warehouse = discover_warehouse()
		buying_pl = discover_buying_price_list()
		selling_pl = discover_price_list()
		cash_account = discover_cash_account(company=company)
		paid_from = str(data.get("paid_from") or "").strip()
		if paid_from:
			if not frappe.db.exists("Account", paid_from):
				return respond({"success": False, "error": f"Account '{paid_from}' does not exist."})
			cash_account = paid_from

		# Phone buying trips resend after a dropped connection; their memo number makes the resend harmless.
		if b_no.startswith("TRIP-"):
			done = frappe.db.get_value("Purchase Invoice", {"bill_no": b_no, "docstatus": 1}, ["name", "grand_total"], as_dict=True)
			if done:
				return respond({"success": True, "invoice_id": done.name, "grand_total": flt(done.grand_total, 2), "idempotent_replay": True})

		supp_name = _ensure_supplier(supp_input)

		save_point = "create_purchase_intake"
		frappe.db.savepoint(save_point)
		try:
			doc = frappe.new_doc("Purchase Invoice")
			doc.disable_rounded_total = 1  # pay the memo to the paisa; rounding made "paid in full" exceed the total
			doc.company = company
			doc.supplier = supp_name
			doc.posting_date = p_date
			doc.bill_no = b_no
			doc.update_stock = 1
			doc.set_warehouse = warehouse

			invoice_lines = []
			for itm in raw_items:
				icode = str(itm.get("item_code") or "").strip()
				bcode = str(itm.get("barcode") or "").strip()
				if not icode and bcode:
					icode = bcode
				if icode and not frappe.db.exists("Item", icode):
					resolved_item = frappe.db.get_value("Item Barcode", {"barcode": icode}, "parent")
					if resolved_item:
						icode = resolved_item
					elif not itm.get("is_new") and not itm.get("is_pending"):
						icode = _item_by_name(icode)
				iname = str(itm.get("item_name") or "").strip()
				igroup = str(itm.get("item_group") or itm.get("category") or "All Item Groups").strip()
				ibrand = str(itm.get("brand") or "").strip()
				iqty = flt(itm.get("qty", 1))
				irate = flt(itm.get("rate") or itm.get("buying_price") or 0.0, 2)
				if irate <= 0 and icode and buying_pl:
					default_buy_rate = frappe.db.get_value(
						"Item Price",
						{"item_code": icode, "price_list": buying_pl},
						"price_list_rate",
					)
					if default_buy_rate is not None:
						irate = flt(default_buy_rate, 2)
				is_pending = bool(itm.get("is_pending")) or (not icode and not itm.get("is_new")) or icode.startswith("PND-")
				is_new = bool(itm.get("is_new"))
				isell_rate = flt(itm.get("selling_price") or 0.0, 2)

				if iqty <= 0:
					frappe.throw(f"Quantity for item '{iname or icode}' must be greater than zero.")

				# Ensure item group exists
				if igroup and not frappe.db.exists("Item Group", igroup):
					try:
						ig_doc = frappe.new_doc("Item Group")
						ig_doc.item_group_name = igroup
						ig_doc.parent_item_group = "All Item Groups"
						ig_doc.is_group = 0
						ig_doc.insert(ignore_permissions=True)
					except Exception:
						igroup = "All Item Groups"

				# Ensure brand exists
				if ibrand and not frappe.db.exists("Brand", ibrand):
					try:
						b_doc = frappe.new_doc("Brand")
						b_doc.brand = ibrand
						b_doc.insert(ignore_permissions=True)
					except Exception:
						pass

				# Case A: Pending item
				if is_pending:
					if not icode or not frappe.db.exists("Item", icode):
						clean_cat = "".join(c for c in igroup.upper() if c.isalnum())[:6] or "GEN"
						icode = f"PND-{clean_cat}-{uuid.uuid4().hex[:6].upper()}"

						item_doc = frappe.new_doc("Item")
						item_doc.item_code = icode
						item_doc.item_name = iname or f"Pending {igroup}"
						item_doc.item_group = igroup
						item_doc.stock_uom = "Nos"
						item_doc.is_stock_item = 1
						item_doc.is_sales_item = 0  # CRITICAL: Not sellable at POS
						item_doc.is_purchase_item = 1
						item_doc.has_variants = 0
						item_doc.disabled = 0
						if ibrand:
							item_doc.brand = ibrand
						item_doc.description = f"Pending specifications: purchased from {supp_input} (Memo: {b_no})"
						item_doc.insert(ignore_permissions=True)

					_update_or_create_item_price(icode, buying_pl, irate, buying=1)

				# Case B: New fully-specified item
				elif is_new:
					if not icode:
						clean_name = "".join(c for c in iname.upper() if c.isalnum())[:8] or "ITM"
						icode = f"FER-{clean_name}-{uuid.uuid4().hex[:4].upper()}"

					if not frappe.db.exists("Item", icode):
						item_doc = frappe.new_doc("Item")
						item_doc.item_code = icode
						item_doc.item_name = iname or icode
						item_doc.item_group = igroup
						item_doc.stock_uom = "Nos"
						item_doc.is_stock_item = 1
						item_doc.is_sales_item = 1
						item_doc.is_purchase_item = 1
						item_doc.has_variants = 0
						item_doc.disabled = 0
						if ibrand:
							item_doc.brand = ibrand
						item_doc.insert(ignore_permissions=True)

					_update_or_create_item_price(icode, buying_pl, irate, buying=1)
					if isell_rate > 0:
						_update_or_create_item_price(icode, selling_pl, isell_rate, selling=1)

				# Case C: Existing item
				else:
					if not frappe.db.exists("Item", icode):
						frappe.throw(
							f"No product found for '{icode}'. Type its item code or scan its barcode, "
							"or switch the line to 'Pending Details' for a new product."
						)
					if irate > 0:
						_update_or_create_item_price(icode, buying_pl, irate, buying=1)

				doc.append("items", {
					"item_code": icode,
					"qty": iqty,
					"rate": irate,
					"warehouse": warehouse,
				})
				invoice_lines.append({"item_code": icode, "qty": iqty, "rate": irate})

			# Market expenses handling
			expense_head = None
			expense_notes = []
			total_expenses = 0.0
			if raw_expenses and isinstance(raw_expenses, list):
				for exp in raw_expenses:
					e_desc = str(exp.get("description") or "Market Expense").strip()
					e_amt = flt(exp.get("amount", 0.0), 2)
					if e_amt > 0:
						total_expenses += e_amt
						expense_notes.append(f"{e_desc}: {e_amt} BDT")

				if total_expenses > 0:
					# Find standard expense head
					expense_head = None
					company_abbr = frappe.db.get_value("Company", company, "abbr")
					for cand in [
						f"Freight and Forwarding Charges - {company_abbr}",
						f"Miscellaneous Expenses - {company_abbr}",
						f"Expenses Included In Valuation - {company_abbr}",
					]:
						if frappe.db.exists("Account", cand):
							expense_head = cand
							break

					if not expense_head:
						# Fallback to any direct expense account
						expense_head = frappe.db.get_value(
							"Account",
							{"company": company, "root_type": "Expense", "is_group": 0},
							"name",
						)

					# Paid to the rickshaw/porter from Cash, not owed to the supplier: booked after the memo (below).

			# Remarks consolidation
			remarks_parts = []
			if user_remarks:
				remarks_parts.append(user_remarks)
			if expense_notes:
				remarks_parts.append("Market Expenses:\n- " + "\n- ".join(expense_notes))
			if remarks_parts:
				doc.remarks = "\n\n".join(remarks_parts)

			# Pre-calculate to determine grand_total before payment setting
			doc.run_method("calculate_taxes_and_totals")

			# Payment status
			if pay_status.lower() == "paid":
				doc.is_paid = 1
				doc.mode_of_payment = pay_mode
				doc.cash_bank_account = cash_account
				doc.paid_amount = doc.grand_total
			elif pay_status.lower() == "partial":
				doc.is_paid = 1
				doc.mode_of_payment = pay_mode
				doc.cash_bank_account = cash_account
				doc.paid_amount = min(amt_paid, flt(doc.grand_total, 2))
			else:
				doc.is_paid = 0
				doc.paid_amount = 0.0

			should_submit = cint(data.get("submit", kwargs.get("submit", 1))) == 1
			doc.insert(ignore_permissions=True)
			expense_entry = None
			if should_submit:
				doc.submit()
				if total_expenses > 0 and expense_head:
					expense_entry = book_market_expenses(company, expense_head, total_expenses, doc.name, ", ".join(expense_notes),
														 paid_from=cash_account, posting_date=p_date)

			return respond({
				"success": True,
				"message": f"Purchase Memo '{doc.name}' intake recorded successfully.",
				"invoice_id": doc.name,
				"grand_total": flt(doc.grand_total, 2),
				"net_total": flt(doc.net_total, 2),
				"paid_amount": flt(doc.paid_amount, 2),
				"outstanding_amount": flt(doc.outstanding_amount, 2),
				"status": doc.status,
				"total_expenses": flt(total_expenses, 2),
				"expense_entry": expense_entry,
				"items": invoice_lines,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record purchase intake: {str(e)}"})


# Alias for backward-compatible test suites
create_purchase_invoice = create_purchase_intake


@frappe.whitelist(methods=["POST"], allow_guest=True)
def allocate_pending_product(
	pending_item_code: str | None = None,
	allocations: list[dict[str, Any]] | None = None,
	template_name: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Allocate purchased pending product stock across concrete variants using native ERPNext Stock Entry (Repack)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	p_code = str(pending_item_code or data.get("pending_item_code") or "").strip()
	raw_allocations = allocations if allocations is not None else data.get("allocations")
	t_name = str(template_name or data.get("template_name") or "").strip()

	if isinstance(raw_allocations, str):
		try:
			raw_allocations = json.loads(raw_allocations)
		except Exception:
			raw_allocations = []

	if not p_code:
		return respond({"success": False, "error": "Pending item code is required."})

	if not raw_allocations or not isinstance(raw_allocations, list):
		return respond({"success": False, "error": "At least one variant allocation is required."})

	with as_admin():
		if not frappe.db.exists("Item", p_code):
			return respond({"success": False, "error": f"Pending item '{p_code}' not found."})

		pending_item = frappe.get_doc("Item", p_code)
		company = discover_company()
		warehouse = discover_warehouse()
		buying_pl = discover_buying_price_list()
		selling_pl = discover_price_list()

		current_stock = flt(
			frappe.db.get_value("Bin", {"item_code": p_code, "warehouse": warehouse}, "actual_qty") or 0.0
		)
		valuation_rate = flt(
			frappe.db.get_value("Bin", {"item_code": p_code, "warehouse": warehouse}, "valuation_rate")
			or pending_item.valuation_rate
			or 0.0,
			2,
		)
		if valuation_rate <= 0:
			price_rate = frappe.db.get_value("Item Price", {"item_code": p_code, "price_list": buying_pl}, "price_list_rate")
			if price_rate:
				valuation_rate = flt(price_rate, 2)

		total_allocated = sum(flt(a.get("qty", 0)) for a in raw_allocations)
		if total_allocated <= 0:
			return respond({"success": False, "error": "Total allocated quantity must be greater than zero."})

		# Converting (a saree cut into two 1-pieces): source_qty units go out, total_allocated come in, and the
		# cost is shared so stock value doesn't change. Plain allocation: one in, one out.
		convert = cint(data.get("convert"))
		src_qty = flt(data.get("source_qty")) or total_allocated
		if src_qty > current_stock:
			return respond({
				"success": False,
				"error": f"Cannot use {src_qty:g} of '{pending_item.item_name}'; only {current_stock:g} in stock.",
			})
		unit_cost = flt(valuation_rate * src_qty / total_allocated, 2)

		save_point = "allocate_pending_product"
		frappe.db.savepoint(save_point)
		try:
			cat = pending_item.item_group or "All Item Groups"
			# Logged under the wrong category (a "saree" that is really 3-piece material)? Fix it while allocating.
			new_cat = str(data.get("item_group") or "").strip()
			if new_cat and frappe.db.exists("Item Group", new_cat):
				cat = new_cat
			prod_name = t_name or pending_item.item_name or "Garment"
			if prod_name.startswith("Pending "):
				prod_name = prod_name.replace("Pending ", "").strip()

			from tillpost.api.utils import code_stem
			# Same product = same full name. Codes use only the first 8 letters, so "Cotton Lawn Floral" and
			# "Cotton Lawn Plain" both stem to COTTONLA: the second gets TMPL-COTTONLA-2 instead of joining the first.
			template_code = frappe.db.get_value("Item", {"has_variants": 1, "item_name": prod_name, "item_code": ["like", "TMPL-%"]}, "name")
			if not template_code:
				base = template_code = f"TMPL-{code_stem(prod_name)}"
				n = 2
				while frappe.db.exists("Item", template_code):
					template_code = f"{base}-{n}"
					n += 1
			clean_tmpl_name = template_code[len("TMPL-"):]
			# 20 Nov: a conversion named like the saree family landed inside it (and a family fix then moved all 11).
			if convert and template_code == pending_item.variant_of:
				frappe.throw(f"'{prod_name}' is the family of the product you're converting. Give the new product its own name, e.g. '{prod_name} 3 Piece'.")

			# Ensure Template Item
			if not frappe.db.exists("Item", template_code):
				tmpl_doc = frappe.new_doc("Item")
				tmpl_doc.item_code = template_code
				tmpl_doc.item_name = prod_name
				tmpl_doc.item_group = cat
				tmpl_doc.stock_uom = "Nos"
				tmpl_doc.is_stock_item = 0
				tmpl_doc.has_variants = 1
				tmpl_doc.variant_based_on = "Item Attribute"
				tmpl_doc.disabled = 0
				if pending_item.brand:
					tmpl_doc.brand = pending_item.brand
				for a, default in [("Size", "Free Size"), ("Colour", "Standard"), ("Quality", "Standard")]:
					# A fresh shop may lack an attribute (e.g. Quality); the template link needs it to exist first.
					if not frappe.db.exists("Item Attribute", a):
						attr_doc = frappe.new_doc("Item Attribute")
						attr_doc.attribute_name = a
						attr_doc.append("item_attribute_values", {"attribute_value": default, "abbr": default[:3].upper()})
						attr_doc.insert(ignore_permissions=True)
					tmpl_doc.append("attributes", {"attribute": a})
				tmpl_doc.insert(ignore_permissions=True)
			else:
				tmpl_doc = frappe.get_doc("Item", template_code)
				if not tmpl_doc.has_variants:
					tmpl_doc.has_variants = 1
					tmpl_doc.save(ignore_permissions=True)

			target_lines = []
			for alloc in raw_allocations:
				a_qty = flt(alloc.get("qty", 0))
				if a_qty <= 0:
					continue

				raw_size = str(alloc.get("size") or "Free Size").strip()
				from tillpost.api.utils import stored_attribute_value
				colour = stored_attribute_value("Colour", str(alloc.get("colour") or "Standard"))
				quality = stored_attribute_value("Quality", str(alloc.get("quality") or "Standard"))
				brand = str(alloc.get("brand") or pending_item.brand or "").strip()
				v_buy_rate = flt(alloc.get("buying_price") or unit_cost, 2)
				v_sell_rate = flt(alloc.get("selling_price") or 0.0, 2)
				barcode = str(alloc.get("barcode") or "").strip()

				# Validate Size against category size profile
				is_valid_size, size_err = validate_size_for_category(cat, raw_size)
				if not is_valid_size:
					frappe.throw(size_err)
				canon_size = canonicalize_size(raw_size)

				# Ensure attributes exist
				from tillpost.api.products import _get_unique_abbr
				for a_name, a_val in [("Size", canon_size), ("Colour", colour), ("Quality", quality)]:
					if not frappe.db.exists("Item Attribute", a_name):
						attr_doc = frappe.new_doc("Item Attribute")
						attr_doc.attribute_name = a_name
						attr_doc.append("item_attribute_values", {"attribute_value": a_val, "abbr": _get_unique_abbr(attr_doc, a_val)})
						attr_doc.insert(ignore_permissions=True)
					elif not frappe.db.exists("Item Attribute Value", {"parent": a_name, "attribute_value": a_val}):
						attr_doc = frappe.get_doc("Item Attribute", a_name)
						# Green and Grey both start "GRE": ERPNext needs each value's short code to be unique.
						attr_doc.append("item_attribute_values", {"attribute_value": a_val, "abbr": _get_unique_abbr(attr_doc, a_val)})
						attr_doc.save(ignore_permissions=True)

				# Determine variant code
				# No spaces in codes ("No Size" made "NO "): codes go into barcodes and URLs.
				s_abbr, c_abbr, q_abbr = (v.replace(" ", "")[:3].upper() for v in (canon_size, colour, quality))
				v_code = str(alloc.get("item_code") or f"{clean_tmpl_name}-{c_abbr}-{s_abbr}-{q_abbr}").strip()
				# Existing codes use the first 3 letters; if that code belongs to another variant (Green vs Grey),
				# switch to the attribute values' unique short codes so stock never lands on the wrong item.
				wanted = {"Size": canon_size, "Colour": colour, "Quality": quality}
				if not alloc.get("item_code") and frappe.db.exists("Item", v_code):
					have = dict(frappe.get_all("Item Variant Attribute", filters={"parent": v_code}, fields=["attribute", "attribute_value"], as_list=True))
					if any(have.get(k) != v for k, v in wanted.items()) or frappe.db.get_value("Item", v_code, "variant_of") != template_code:
						ab = {k: frappe.db.get_value("Item Attribute Value", {"parent": k, "attribute_value": v}, "abbr") or v[:3].upper() for k, v in wanted.items()}
						v_code = f"{clean_tmpl_name}-{ab['Colour']}-{ab['Size']}-{ab['Quality']}"

				# Create Variant Item if not exists
				if not frappe.db.exists("Item", v_code):
					v_doc = frappe.new_doc("Item")
					v_doc.item_code = v_code
					v_doc.item_name = f"{prod_name} - {colour} - {canon_size} - {quality}"
					v_doc.item_group = cat
					v_doc.stock_uom = "Nos"
					v_doc.is_stock_item = 1
					v_doc.is_sales_item = 1  # POS sellable!
					v_doc.is_purchase_item = 1
					v_doc.has_variants = 0
					v_doc.variant_of = tmpl_doc.name
					v_doc.variant_based_on = "Item Attribute"
					v_doc.disabled = 0
					if brand:
						v_doc.brand = brand

					v_doc.append("attributes", {"attribute": "Size", "attribute_value": canon_size})
					v_doc.append("attributes", {"attribute": "Colour", "attribute_value": colour})
					v_doc.append("attributes", {"attribute": "Quality", "attribute_value": quality})

					if barcode and frappe.db.exists("Item Barcode", {"barcode": barcode}):
						barcode = ""
					from tillpost.api.products import next_free_barcode
					v_doc.append("barcodes", {"barcode": barcode or next_free_barcode()})  # every new variant is label-ready

					v_doc.insert(ignore_permissions=True)
				else:
					v_doc = frappe.get_doc("Item", v_code)
					if barcode and not frappe.db.exists("Item Barcode", {"barcode": barcode}):
						v_doc.append("barcodes", {"barcode": barcode})
						v_doc.save(ignore_permissions=True)

				# Set prices
				_update_or_create_item_price(v_code, buying_pl, v_buy_rate, buying=1)
				if v_sell_rate > 0:
					_update_or_create_item_price(v_code, selling_pl, v_sell_rate, selling=1)

				target_lines.append({
					"item_code": v_code,
					"item_name": v_doc.item_name,
					"qty": a_qty,
					"rate": unit_cost,
				})

			# ERPNext Native Repack Stock Entry
			se_doc = frappe.new_doc("Stock Entry")
			se_doc.purpose = "Repack"
			se_doc.stock_entry_type = "Repack"
			se_doc.company = company
			se_doc.posting_date = today()
			se_doc.remarks = (
				f"Converted {src_qty:g} x {pending_item.item_name} into {total_allocated:g} x {prod_name}. {data.get('reason') or ''}".strip()
				if convert else f"Variant allocation from pending item {p_code} to concrete variants."
			)

			# Outgoing source item (pending product)
			se_doc.append("items", {
				"item_code": p_code,
				"s_warehouse": warehouse,
				"qty": src_qty,
				"basic_rate": valuation_rate,
			})

			# Incoming target items (concrete variants)
			for tl in target_lines:
				se_doc.append("items", {
					"item_code": tl["item_code"],
					"t_warehouse": warehouse,
					"qty": tl["qty"],
					"basic_rate": unit_cost,
					"set_basic_rate_manually": 1,
				})

			se_doc.insert(ignore_permissions=True)
			se_doc.submit()

			# The memo's supplier goes on the tags of these pieces.
			from tillpost.api.supplier_tag import stamp_supplier
			from tillpost.api.pieces import memo_of
			stamp_supplier([tl["item_code"] for tl in target_lines], memo_of(p_code).get("supplier"))

			converted = []
			if convert:
				# The source's stickers stop being sellable: the scanned one first, then the oldest.
				piece_no = str(data.get("piece_no") or "").strip()
				converted = frappe.db.sql(
					"""SELECT name FROM `tabTillpost Piece` WHERE item_code = %s AND status IN ('In stock', 'Not printed')
					ORDER BY name = %s DESC, status = 'In stock' DESC, creation LIMIT %s""",
					(p_code, piece_no, int(src_qty)), pluck=True,
				)
				for pn in converted:
					frappe.db.set_value("Tillpost Piece", pn, "status", "Converted")
				frappe.get_doc({
					"doctype": "Comment", "comment_type": "Comment", "reference_doctype": "Item", "reference_name": p_code,
					"content": f"Converted {src_qty:g} into {total_allocated:g} x {prod_name} ({se_doc.name})."
					+ (f" Reason: {data.get('reason')}" if data.get("reason") else ""),
				}).insert(ignore_permissions=True)

			# Check remaining stock
			remaining_stock = flt(
				frappe.db.get_value("Bin", {"item_code": p_code, "warehouse": warehouse}, "actual_qty") or 0.0
			)
			if remaining_stock <= 0:
				frappe.db.set_value("Item", p_code, "disabled", 1)

			return respond({
				"success": True,
				"message": f"Successfully allocated {total_allocated} items into variants.",
				"stock_entry_id": se_doc.name,
				"remaining_pending_stock": remaining_stock,
				"variants": target_lines,
				"converted_pieces": converted,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to allocate pending product: {str(e)}"})


def _get_returned_items_map(invoice_id: str) -> dict[str, float]:
	"""Get map of already returned quantities by purchase_invoice_item row name and item_code."""
	data = frappe.db.sql(
		"""
		SELECT child.purchase_invoice_item, child.item_code, SUM(ABS(child.qty)) as returned_qty
		FROM `tabPurchase Invoice Item` child
		JOIN `tabPurchase Invoice` par ON child.parent = par.name
		WHERE par.docstatus = 1 AND par.is_return = 1 AND par.return_against = %s
		GROUP BY child.purchase_invoice_item, child.item_code
		""",
		invoice_id,
		as_dict=True,
	)
	by_item: dict[str, float] = {}
	for row in data:
		qty = flt(row.get("returned_qty", 0))
		pi_item = row.get("purchase_invoice_item")
		icode = row.get("item_code")
		if pi_item:
			by_item[pi_item] = by_item.get(pi_item, 0.0) + qty
		if icode:
			by_item[icode] = by_item.get(icode, 0.0) + qty
	return by_item


def _as_debit_note(ret_doc: Any) -> None:
	"""A return to the supplier lowers what the shop owes on that memo. It is not cash coming back (make_return_doc
	copies "paid at entry" from the memo) and the memo's market expenses are not returned."""
	ret_doc.is_paid = 0
	ret_doc.paid_amount = ret_doc.base_paid_amount = 0
	ret_doc.cash_bank_account = None
	ret_doc.mode_of_payment = None
	ret_doc.taxes_and_charges = None
	ret_doc.set("taxes", [])


def _settle_against_memo(ret_name: str, memo: str) -> str | None:
	"""ERPNext keeps a return's credit on the return itself; this uses it up against what the shop still owes: the
	memo first, then the supplier's other unpaid memos, oldest first (a Journal Entry with each as a reference).
	Credit left over after that stays on the return as money the supplier owes the shop."""
	ret = frappe.db.get_value("Purchase Invoice", ret_name, ["outstanding_amount", "supplier", "company", "credit_to"], as_dict=True)
	left = abs(flt(ret.outstanding_amount))
	others = frappe.get_all("Purchase Invoice", filters={"supplier": ret.supplier, "docstatus": 1, "is_return": 0, "outstanding_amount": [">", 0],
														 "name": ["!=", memo]}, fields=["name", "outstanding_amount"], order_by="posting_date asc, creation asc")
	lines = []
	for name, owed in [(memo, flt(frappe.db.get_value("Purchase Invoice", memo, "outstanding_amount")))] + [(o.name, flt(o.outstanding_amount)) for o in others]:
		take = min(left, owed)
		if take > 0:
			lines.append((name, take))
			left -= take
	if not lines:
		return None
	je = frappe.new_doc("Journal Entry")
	je.voucher_type = "Debit Note"
	je.company = ret.company
	je.posting_date = today()
	je.user_remark = f"Goods returned on {ret_name} taken off what is owed: " + ", ".join(f"{n} {a:g}" for n, a in lines)
	for name, amount in lines:
		je.append("accounts", {"account": ret.credit_to, "party_type": "Supplier", "party": ret.supplier, "debit_in_account_currency": amount,
							   "reference_type": "Purchase Invoice", "reference_name": name})
	je.append("accounts", {"account": ret.credit_to, "party_type": "Supplier", "party": ret.supplier,
						   "credit_in_account_currency": sum(a for _, a in lines), "reference_type": "Purchase Invoice", "reference_name": ret_name})
	je.insert(ignore_permissions=True)
	je.submit()
	return je.name

def _sorted_pieces(item_code: str, warehouse: str) -> list[dict[str, Any]]:
	"""The sizes/colours a memo line's pending item was sorted into (Repack entries), with what is in stock now."""
	codes = frappe.db.sql("""
		select distinct t.item_code from `tabStock Entry Detail` t join `tabStock Entry` se on se.name = t.parent
		where se.docstatus = 1 and se.purpose = 'Repack' and ifnull(t.t_warehouse, '') != ''
		  and exists (select 1 from `tabStock Entry Detail` s where s.parent = se.name and s.item_code = %s and ifnull(s.s_warehouse, '') != '')
		order by t.idx""", item_code, pluck=True)
	out = []
	for c in codes:
		stock = flt(frappe.db.get_value("Bin", {"item_code": c, "warehouse": warehouse}, "actual_qty") or 0.0)
		if stock > 0:
			out.append({"item_code": c, "item_name": frappe.db.get_value("Item", c, "item_name"), "stock": stock})
	return out


def _unsort_pieces(pending: str, pieces: list[dict[str, Any]], warehouse: str, company: str) -> float:
	"""Put pieces chosen for a supplier return back onto the memo line's pending item (a Repack the other way),
	so the return is booked against the memo it was bought on. Returns how many pieces moved."""
	allowed = {p["item_code"]: p["stock"] for p in _sorted_pieces(pending, warehouse)}
	moves = [(str(p.get("item_code") or ""), flt(p.get("qty"))) for p in pieces if flt(p.get("qty")) > 0]
	for code, qty in moves:
		if code not in allowed:
			frappe.throw(f"'{code}' was not sorted from this memo line.")
		if qty > allowed[code]:
			frappe.throw(f"Only {allowed[code]:g} of '{frappe.db.get_value('Item', code, 'item_name')}' are in stock.")
	total = sum(q for _, q in moves)
	if not total:
		return 0.0
	if frappe.db.get_value("Item", pending, "disabled"):
		frappe.db.set_value("Item", pending, "disabled", 0)  # turned off after sorting; needed again for the return
	se = frappe.new_doc("Stock Entry")
	se.purpose = se.stock_entry_type = "Repack"
	se.company = company
	se.posting_date = today()
	se.remarks = f"Pieces going back to the supplier, put back on {pending} for the purchase return."
	for code, qty in moves:
		se.append("items", {"item_code": code, "s_warehouse": warehouse, "qty": qty})
	se.append("items", {"item_code": pending, "t_warehouse": warehouse, "qty": total})  # value = the pieces' own value
	se.insert(ignore_permissions=True)
	se.submit()
	return total


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_eligible_purchase_return_items(invoice_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Get items eligible for return from a submitted Purchase Invoice with current stock limits."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or "").strip()

	if not inv_id:
		return respond({"success": False, "error": "Invoice ID is required."})

	with as_admin():
		if not frappe.db.exists("Purchase Invoice", inv_id):
			return respond({"success": False, "error": f"Purchase Invoice '{inv_id}' not found."})

		doc = frappe.get_doc("Purchase Invoice", inv_id)
		if doc.docstatus != 1:
			return respond({"success": False, "error": f"Purchase Invoice '{inv_id}' is not submitted."})

		if doc.is_return:
			return respond({"success": False, "error": f"Purchase Invoice '{inv_id}' is already a return document."})

		warehouse = discover_warehouse()
		already_returned = _get_returned_items_map(inv_id)

		eligible_items = []
		for item in doc.items:
			orig_qty = flt(item.qty)
			returned_qty = abs(flt(already_returned.get(item.name) or already_returned.get(item.item_code, 0.0)))
			remaining_inv_qty = max(0.0, orig_qty - returned_qty)

			item_wh = item.warehouse or warehouse
			actual_stock = flt(
				frappe.db.get_value("Bin", {"item_code": item.item_code, "warehouse": item_wh}, "actual_qty") or 0.0
			)
			pieces = _sorted_pieces(item.item_code, item_wh)
			max_returnable = max(0.0, min(remaining_inv_qty, actual_stock + sum(p["stock"] for p in pieces)))

			eligible_items.append({
				"purchase_invoice_item": item.name,
				"item_code": item.item_code,
				"item_name": item.item_name,
				"rate": flt(item.rate, 2),
				"original_qty": orig_qty,
				"already_returned_qty": returned_qty,
				"remaining_invoice_qty": remaining_inv_qty,
				"current_stock": actual_stock,
				"max_returnable_qty": max_returnable,
				"pieces": pieces,  # sorted into sizes/colours: the return picks from these
			})

		return respond({
			"success": True,
			"invoice_id": doc.name,
			"supplier": doc.supplier,
			"supplier_name": doc.supplier_name,
			"posting_date": str(doc.posting_date),
			"items": eligible_items,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_purchase_return(
	invoice_id: str | None = None,
	items: list[dict[str, Any]] | None = None,
	remarks: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create and submit a partial or full Purchase Return invoice against an existing Purchase Invoice."""
	from erpnext.controllers.sales_and_purchase_return import get_already_returned_items, make_return_doc

	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or "").strip()
	raw_items = items if items is not None else data.get("items")
	ret_remarks = str(remarks or data.get("remarks") or "").strip()

	if isinstance(raw_items, str):
		try:
			raw_items = json.loads(raw_items)
		except Exception:
			raw_items = []

	if not inv_id:
		return respond({"success": False, "error": "Original Invoice ID is required for return."})

	if not raw_items or not isinstance(raw_items, list):
		return respond({"success": False, "error": "At least one item must be selected for return."})

	with as_admin():
		if not frappe.db.exists("Purchase Invoice", inv_id):
			return respond({"success": False, "error": f"Purchase Invoice '{inv_id}' not found."})

		orig_doc = frappe.get_doc("Purchase Invoice", inv_id)
		if orig_doc.docstatus != 1:
			return respond({"success": False, "error": f"Original invoice '{inv_id}' is not submitted."})

		if orig_doc.is_return:
			return respond({"success": False, "error": f"Cannot create return against return invoice '{inv_id}'."})

		from tillpost.api.pieces import check_pieces_for_return

		bad = check_pieces_for_return(data.get("pieces"), inv_id, raw_items)
		if bad:
			return respond({"success": False, "error": bad})

		warehouse = discover_warehouse()
		already_returned = _get_returned_items_map(inv_id)

		# Build lookup maps for requested returns
		req_by_row: dict[str, float] = {}
		req_by_code: dict[str, float] = {}
		pieces_by_row: dict[str, list] = {}
		for r in raw_items:
			r_qty = flt(r.get("qty", 0))
			if r_qty <= 0:
				continue
			row_key = str(r.get("purchase_invoice_item") or r.get("row_id") or "").strip()
			code_key = str(r.get("item_code") or "").strip()
			if row_key:
				req_by_row[row_key] = r_qty
				if isinstance(r.get("pieces"), list):
					pieces_by_row[row_key] = r["pieces"]
			elif code_key:
				req_by_code[code_key] = r_qty

		save_point = "create_purchase_return"
		frappe.db.savepoint(save_point)
		try:
			# Lines already sorted into sizes/colours: the chosen pieces go back onto the memo line first.
			for row in orig_doc.items:
				if row.name in pieces_by_row:
					_unsort_pieces(row.item_code, pieces_by_row[row.name], row.warehouse or warehouse, orig_doc.company)
			ret_doc = make_return_doc("Purchase Invoice", inv_id)
			_as_debit_note(ret_doc)
			from tillpost.api.utils import ensure_return_after_original
			ensure_return_after_original(ret_doc, orig_doc)
			ret_doc.update_stock = 1
			if ret_remarks:
				ret_doc.remarks = ret_remarks

			items_to_keep = []
			for r_item in ret_doc.items:
				row_id = r_item.purchase_invoice_item
				icode = r_item.item_code
				r_qty = req_by_row.get(row_id) or req_by_code.pop(icode, 0.0)  # a code-only request fills one line, not every line

				if r_qty <= 0:
					continue

				# Validate against remaining invoice qty
				orig_row = next((x for x in orig_doc.items if x.name == row_id), None)
				orig_qty = flt(orig_row.qty) if orig_row else abs(flt(r_item.qty))
				prior_returned = abs(flt(already_returned.get(row_id, 0.0)))
				remaining_invoice_qty = max(0.0, orig_qty - prior_returned)

				if r_qty > remaining_invoice_qty:
					frappe.throw(
						f"Cannot return {r_qty} units of '{icode}'. Maximum returnable from this invoice is {remaining_invoice_qty}."
					)

				# Validate against available warehouse stock (strictly prevent negative stock)
				item_wh = r_item.warehouse or warehouse
				actual_stock = flt(
					frappe.db.get_value("Bin", {"item_code": icode, "warehouse": item_wh}, "actual_qty") or 0.0
				)
				if r_qty > actual_stock:
					frappe.throw(
						f"Cannot return {r_qty} units of '{icode}'. Only {actual_stock} units currently available in warehouse stock."
					)

				r_item.qty = -abs(r_qty)
				r_item.received_qty = -abs(r_qty)
				r_item.rejected_qty = 0.0
				items_to_keep.append(r_item)

			if not items_to_keep:
				frappe.throw("No eligible items with quantity greater than zero selected for return.")

			ret_doc.items = items_to_keep
			ret_doc.insert(ignore_permissions=True)
			ret_doc.submit()
			_settle_against_memo(ret_doc.name, ret_doc.return_against)
			if data.get("pieces"):  # scanned stickers going back to the supplier
				from tillpost.api.pieces import mark_back_to_supplier

				mark_back_to_supplier(list(data["pieces"]), ret_doc.name)
			for r_item in items_to_keep:  # a pending item with nothing left goes back to sleep, as after sorting
				if pieces_by_row.get(r_item.purchase_invoice_item) and not flt(
					frappe.db.get_value("Bin", {"item_code": r_item.item_code, "warehouse": r_item.warehouse or warehouse}, "actual_qty")):
					frappe.db.set_value("Item", r_item.item_code, "disabled", 1)

			return respond({
				"success": True,
				"message": f"Purchase Return '{ret_doc.name}' submitted successfully.",
				"return_invoice_id": ret_doc.name,
				"original_invoice_id": inv_id,
				"grand_total": flt(ret_doc.grand_total, 2),
				"status": ret_doc.status,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to process purchase return: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_purchase_exchange(
	return_invoice_id: str | None = None,
	returned_items: list[dict[str, Any]] | None = None,
	replacement_items: list[dict[str, Any]] | None = None,
	settlement_mode: str | None = None,
	remarks: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Atomic Supplier Exchange: returns items and receives replacements, calculating net payable/receivable difference."""
	from erpnext.controllers.sales_and_purchase_return import get_already_returned_items, make_return_doc

	data = parse_payload(payload=None, kwargs=kwargs)
	ret_inv_id = str(return_invoice_id or data.get("return_invoice_id") or "").strip()
	raw_ret_items = returned_items if returned_items is not None else data.get("returned_items")
	raw_rep_items = replacement_items if replacement_items is not None else data.get("replacement_items")
	mode = str(settlement_mode or data.get("settlement_mode") or "Cash").strip()
	ex_remarks = str(remarks or data.get("remarks") or "").strip()

	if isinstance(raw_ret_items, str):
		try:
			raw_ret_items = json.loads(raw_ret_items)
		except Exception:
			raw_ret_items = []

	if isinstance(raw_rep_items, str):
		try:
			raw_rep_items = json.loads(raw_rep_items)
		except Exception:
			raw_rep_items = []

	if not ret_inv_id:
		return respond({"success": False, "error": "Original invoice ID for returns is required."})

	if not raw_ret_items or not isinstance(raw_ret_items, list):
		return respond({"success": False, "error": "At least one item must be returned in an exchange."})

	if not raw_rep_items or not isinstance(raw_rep_items, list):
		return respond({"success": False, "error": "At least one replacement item is required in an exchange."})

	with as_admin():
		if not frappe.db.exists("Purchase Invoice", ret_inv_id):
			return respond({"success": False, "error": f"Purchase Invoice '{ret_inv_id}' not found."})

		from tillpost.api.pieces import check_pieces_for_return

		bad = check_pieces_for_return(data.get("pieces"), ret_inv_id, raw_ret_items)
		if bad:
			return respond({"success": False, "error": bad})

		orig_doc = frappe.get_doc("Purchase Invoice", ret_inv_id)
		supplier = orig_doc.supplier
		company = discover_company()
		warehouse = discover_warehouse()
		cash_account = discover_cash_account(company=company)

		save_point = "create_purchase_exchange"
		frappe.db.savepoint(save_point)
		try:
			# Lines already sorted into sizes/colours: the chosen pieces go back onto the memo line first.
			pieces_by_row = {str(r.get("purchase_invoice_item") or ""): r["pieces"] for r in raw_ret_items
							 if isinstance(r.get("pieces"), list) and flt(r.get("qty", 0)) > 0}
			for row in orig_doc.items:
				if row.name in pieces_by_row:
					_unsort_pieces(row.item_code, pieces_by_row[row.name], row.warehouse or warehouse, orig_doc.company)

			# 1. Process Return
			ret_doc = make_return_doc("Purchase Invoice", ret_inv_id)
			_as_debit_note(ret_doc)
			from tillpost.api.utils import ensure_return_after_original
			ensure_return_after_original(ret_doc, orig_doc)
			ret_doc.update_stock = 1
			ret_doc.remarks = f"Exchange return. {ex_remarks}"

			already_returned = _get_returned_items_map(ret_inv_id)
			req_by_row = {str(r.get("purchase_invoice_item") or r.get("row_id")): flt(r.get("qty", 0)) for r in raw_ret_items
						  if r.get("purchase_invoice_item") or r.get("row_id")}
			req_by_code = {str(r.get("item_code") or ""): flt(r.get("qty", 0)) for r in raw_ret_items
						   if not (r.get("purchase_invoice_item") or r.get("row_id"))}  # only lines sent without a row id

			items_to_keep = []
			for r_item in ret_doc.items:
				row_id = r_item.purchase_invoice_item
				icode = r_item.item_code
				r_qty = req_by_row.get(row_id) or req_by_code.pop(icode, 0.0)  # a code-only request fills one line, not every line

				if r_qty <= 0:
					continue

				orig_row = next((x for x in orig_doc.items if x.name == row_id), None)
				orig_qty = flt(orig_row.qty) if orig_row else abs(flt(r_item.qty))
				prior_returned = abs(flt(already_returned.get(row_id, 0.0)))
				remaining_invoice_qty = max(0.0, orig_qty - prior_returned)

				if r_qty > remaining_invoice_qty:
					frappe.throw(f"Cannot return {r_qty} of '{icode}'; max returnable is {remaining_invoice_qty}.")

				item_wh = r_item.warehouse or warehouse
				actual_stock = flt(
					frappe.db.get_value("Bin", {"item_code": icode, "warehouse": item_wh}, "actual_qty") or 0.0
				)
				if r_qty > actual_stock:
					frappe.throw(f"Cannot return {r_qty} of '{icode}'; warehouse stock is only {actual_stock}.")

				r_item.qty = -abs(r_qty)
				r_item.received_qty = -abs(r_qty)
				r_item.rejected_qty = 0.0
				items_to_keep.append(r_item)

			if not items_to_keep:
				frappe.throw("No valid items to return for exchange.")

			ret_doc.items = items_to_keep
			ret_doc.insert(ignore_permissions=True)
			ret_doc.submit()
			if data.get("pieces"):  # scanned stickers going back to the supplier in this exchange
				from tillpost.api.pieces import mark_back_to_supplier

				mark_back_to_supplier(list(data["pieces"]), ret_doc.name)
			for r_item in items_to_keep:  # a pending item with nothing left goes back to sleep, as after sorting
				if pieces_by_row.get(r_item.purchase_invoice_item) and not flt(
					frappe.db.get_value("Bin", {"item_code": r_item.item_code, "warehouse": r_item.warehouse or warehouse}, "actual_qty")):
					frappe.db.set_value("Item", r_item.item_code, "disabled", 1)

			returned_value = abs(flt(ret_doc.grand_total, 2))

			# 2. Process Replacement Intake
			rep_doc = frappe.new_doc("Purchase Invoice")
			rep_doc.disable_rounded_total = 1
			rep_doc.company = company
			rep_doc.supplier = supplier
			rep_doc.posting_date = today()
			rep_doc.update_stock = 1
			rep_doc.set_warehouse = warehouse
			rep_doc.remarks = f"Exchange replacement against Return Invoice {ret_doc.name}. {ex_remarks}"

			for itm in raw_rep_items:
				icode = str(itm.get("item_code") or "").strip()
				iqty = flt(itm.get("qty", 1))
				irate = flt(itm.get("rate") or itm.get("buying_price") or 0.0, 2)

				if not icode or not frappe.db.exists("Item", icode):
					frappe.throw(f"Replacement item '{icode}' not found.")

				if iqty <= 0:
					frappe.throw(f"Quantity for replacement item '{icode}' must be greater than zero.")

				rep_doc.append("items", {
					"item_code": icode,
					"qty": iqty,
					"rate": irate,
					"warehouse": warehouse,
				})

			rep_doc.run_method("calculate_taxes_and_totals")
			replacement_value = flt(rep_doc.grand_total, 2)
			net_difference = flt(replacement_value - returned_value, 2)

			# If net difference > 0, cash payment can be applied for the difference
			if net_difference > 0 and mode.lower() == "cash":
				rep_doc.is_paid = 1
				rep_doc.mode_of_payment = "Cash"
				rep_doc.cash_bank_account = cash_account
				rep_doc.paid_amount = net_difference

			rep_doc.insert(ignore_permissions=True)
			rep_doc.submit()
			# the returned goods pay for the replacement (or what is still owed on the original memo)
			_settle_against_memo(ret_doc.name, ret_doc.return_against)

			return respond({
				"success": True,
				"message": "Supplier exchange completed successfully.",
				"return_invoice_id": ret_doc.name,
				"replacement_invoice_id": rep_doc.name,
				"returned_value": returned_value,
				"replacement_value": replacement_value,
				"net_difference": net_difference,
				"payable_by_shop": max(0.0, net_difference),
				"receivable_from_supplier": max(0.0, -net_difference),
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to execute supplier exchange: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def correct_purchase_invoice(
	invoice_id: str | None = None,
	action: str | None = None,
	reason: str | None = None,
	items: list[dict[str, Any]] | None = None,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Supervisor-approved fix for a submitted purchase memo (e.g. 100000 typed instead of 10000).

	action="void":  cancel the memo (stock and supplier payable are reversed).
	action="amend": cancel, then submit an amended copy (same date) with corrected qty/rate per row,
	                given as items=[{"purchase_invoice_item": <row name>, "qty": .., "rate": ..}].
	ERPNext still guards stock: if units from this memo were already sold, cancelling would make
	stock negative and the correction is refused (record a purchase return for the excess instead).
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or "").strip()
	act = str(action or data.get("action") or "").strip().lower()
	why = str(reason or data.get("reason") or "").strip()
	raw_items = items if items is not None else data.get("items")
	if isinstance(raw_items, str):
		try:
			raw_items = json.loads(raw_items)
		except Exception:
			raw_items = None
	m_token = str(master_token or data.get("master_token") or "").strip()
	m_pass = str(master_password or data.get("master_password") or "").strip()
	override = bool(cint(data.get("override_stock_lock") or 0))

	from tillpost.api.auth import get_master_approver, is_master_authorized

	if not is_master_authorized(m_token, m_pass):
		return respond({
			"success": False,
			"requires_master_control": True,
			"error": "Supervisor approval (Master Control) is required to correct a submitted purchase memo.",
		})
	if act not in ("void", "amend"):
		return respond({"success": False, "error": "Action must be 'void' or 'amend'."})
	if len(why) < 5:
		return respond({"success": False, "error": "A correction reason of at least 5 characters is required."})
	if override and act != "amend":
		return respond({"success": False, "error": "The stock-lock override only applies to amending rates or quantities."})

	with as_admin():
		if not inv_id or not frappe.db.exists("Purchase Invoice", inv_id):
			return respond({"success": False, "error": f"Purchase memo '{inv_id}' not found."})
		frappe.db.sql("SELECT name FROM `tabPurchase Invoice` WHERE name = %s FOR UPDATE", inv_id)
		doc = frappe.get_doc("Purchase Invoice", inv_id)
		if doc.docstatus != 1:
			return respond({"success": False, "error": "Only submitted purchase memos can be corrected."})
		if cint(doc.is_return):
			return respond({"success": False, "error": "Returns cannot be corrected here; correct the original memo."})
		if frappe.db.exists("Purchase Invoice", {"return_against": inv_id, "docstatus": 1}):
			return respond({
				"success": False,
				"error": "This memo has submitted purchase returns. Void those returns before correcting it.",
			})

		by_idx: dict[int, tuple[float, float]] = {}
		if act == "amend":
			rows = {r.name: r for r in doc.items}
			for it in raw_items if isinstance(raw_items, list) else []:
				row = rows.get(str((it or {}).get("purchase_invoice_item") or ""))
				if not row:
					return respond({"success": False, "error": "Unknown line item in correction."})
				qty, rate = flt(it.get("qty")), flt(it.get("rate"), 2)
				if qty <= 0 or rate < 0:
					return respond({"success": False, "error": f"Invalid quantity or rate for {row.item_code}."})
				if override and qty < flt(row.qty):
					return respond({
						"success": False,
						"error": f"The override cannot reduce {row.item_code}: units already sold can't be un-bought. Record a purchase return instead.",
					})
				if qty != flt(row.qty) or rate != flt(row.rate, 2):
					by_idx[row.idx] = (qty, rate)
			if not by_idx:
				return respond({"success": False, "error": "Nothing to change: quantities and rates are the same."})

		approver = get_master_approver(m_token) or "Supervisor"
		save_point = "correct_purchase_invoice"
		frappe.db.savepoint(save_point)
		allow_negative = frappe.db.get_single_value("Stock Settings", "allow_negative_stock")
		try:
			if override:
				# Sold stock makes the cancel step dip below zero for a moment. No quantity goes down
				# (checked above), so the final ledger is never negative; allow it only for this swap.
				frappe.db.set_single_value("Stock Settings", "allow_negative_stock", 1)
			was_fully_paid = cint(doc.is_paid) and flt(doc.paid_amount) >= flt(doc.grand_total) - 0.01
			doc.add_comment(
				"Comment",
				f"Purchase memo {act}{' (stock-lock override)' if override else ''} approved by {approver}: {why}",
			)
			doc.cancel()
			if act == "void":  # a voided memo's rickshaw/porter fares go with it (an amended memo keeps them)
				for je in frappe.get_all("Journal Entry", filters={"docstatus": 1, "user_remark": ["like", f"Market expenses for purchase memo {doc.name}:%"]},
										 pluck="name"):
					frappe.get_doc("Journal Entry", je).cancel()

			amended = None
			if act == "amend":
				amended = frappe.copy_doc(doc)
				for d in [amended, *amended.get_all_children()]:
					d.docstatus = 0  # the copy comes from the now-cancelled memo
				amended.amended_from = doc.name
				amended.set_posting_time = 1  # keep the original memo date
				for row in amended.items:
					if row.idx in by_idx:
						row.qty, row.rate = by_idx[row.idx]
						if hasattr(row, "received_qty"):
							row.received_qty = row.qty
				amended.disable_rounded_total = 1
				amended.run_method("calculate_taxes_and_totals")
				if cint(amended.is_paid):
					# Fully paid memos stay fully paid; part-paid keep what was paid (capped at the new total).
					paid = flt(amended.grand_total) if was_fully_paid else min(flt(doc.paid_amount), flt(amended.grand_total))
					amended.paid_amount = paid
					amended.base_paid_amount = flt(paid * flt(amended.conversion_rate or 1), 2)
				amended.remarks = "\n\n".join(
					p for p in [doc.remarks or "", f"Amended from {doc.name} ({approver}): {why}"] if p
				)
				amended.insert(ignore_permissions=True)
				amended.submit()

				buying_pl = discover_buying_price_list()
				for row in amended.items:
					if row.idx in by_idx:
						_update_or_create_item_price(row.item_code, buying_pl, flt(row.rate, 2), buying=1)
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({
				"success": False,
				"locked": True,
				"error": f"ERPNext refused the correction: {frappe.utils.strip_html(str(e)).strip()}",
			})
		finally:
			if override:  # also refreshes the cached setting after a rollback
				frappe.db.set_single_value("Stock Settings", "allow_negative_stock", allow_negative)

		return respond({
			"success": True,
			"voided_invoice": doc.name,
			"amended_invoice": amended.name if amended else None,
			"grand_total": flt(amended.grand_total, 2) if amended else 0.0,
		})

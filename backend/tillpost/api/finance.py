# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Finance & Accounting API Endpoints for Tillpost.
Fully leverages native ERPNext v16 Chart of Accounts, General Ledger,
Payment Entry, and Journal Entry models. Zero duplicate accounting ledger.
"""

from datetime import datetime, timedelta
from typing import Any
import csv
import io
import json

import frappe
from frappe.utils import add_days, cint, flt, getdate, now_datetime, nowdate

from tillpost.api.reports import get_delta_and_pct, resolve_date_range
from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_customer,
	discover_payment_account,
)


def _get_company_abbr(company: str) -> str:
	return frappe.db.get_value("Company", company, "abbr") or "DS"


def _get_account_balance(account: str) -> float:
	"""Calculate accurate ledger balance for an account from tabGL Entry."""
	if not account or not frappe.db.exists("Account", account):
		return 0.0

	root_type = frappe.db.get_value("Account", account, "root_type") or "Asset"
	res = frappe.db.sql(
		"""
		SELECT SUM(debit) as total_debit, SUM(credit) as total_credit
		FROM `tabGL Entry`
		WHERE docstatus = 1 AND is_cancelled = 0 AND account = %s
		""",
		(account,),
		as_dict=True,
	)
	if not res or not res[0]:
		return 0.0

	deb = flt(res[0].get("total_debit") or 0.0)
	cred = flt(res[0].get("total_credit") or 0.0)
	if root_type in ("Asset", "Expense"):
		return flt(deb - cred, 2)
	else:
		return flt(cred - deb, 2)


def _get_receivable_account(company: str) -> str:
	abbr = _get_company_abbr(company)
	acc = frappe.db.get_value("Company", company, "default_receivable_account")
	if acc and frappe.db.exists("Account", acc):
		return acc
	fallback = f"Debtors - {abbr}"
	if frappe.db.exists("Account", fallback):
		return fallback
	accs = frappe.get_all(
		"Account",
		filters={"company": company, "account_type": "Receivable", "is_group": 0},
		fields=["name"],
		limit=1,
	)
	return accs[0].name if accs else fallback


def _get_payable_account(company: str) -> str:
	abbr = _get_company_abbr(company)
	acc = frappe.db.get_value("Company", company, "default_payable_account")
	if acc and frappe.db.exists("Account", acc):
		return acc
	fallback = f"Creditors - {abbr}"
	if frappe.db.exists("Account", fallback):
		return fallback
	accs = frappe.get_all(
		"Account",
		filters={"company": company, "account_type": "Payable", "is_group": 0},
		fields=["name"],
		limit=1,
	)
	return accs[0].name if accs else fallback


# ==============================================================================
# 1. Financial & Money Overview
# ==============================================================================


def _replayed(tx_id: str) -> dict[str, Any] | None:
	"""A money call sent again (the phone/counter retried after a lost reply): answer with the first entry, book nothing."""
	if not tx_id:
		return None
	for dt in ("Payment Entry", "Journal Entry"):
		name = frappe.db.get_value(dt, {"tillpost_client_tx_id": tx_id, "docstatus": ["<", 2]}, "name")
		if name:
			return respond({"success": True, "duplicate": True, "message": f"Already saved as {name}.", "name": name})
	return None

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_financial_overview(**kwargs: Any) -> dict[str, Any]:
	"""Backward-compatible financial overview endpoint."""
	return get_money_overview(**kwargs)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_money_overview(
	period: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve comprehensive financial control center overview.
	Displays 6 canonical account balances, period flows, comparisons, and pending alerts.
	"""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_period = str(period or data.get("period") or "today").strip()
	q_from = str(from_date or data.get("from_date") or "").strip() or None
	q_to = str(to_date or data.get("to_date") or "").strip() or None

	curr_start, curr_end, comp_start, comp_end = resolve_date_range(
		q_period, q_from, q_to
	)

	with as_admin():
		company = discover_company()
		abbr = _get_company_abbr(company)

		# 1. Accounts list & balances
		account_filters = {"is_group": 0, "disabled": 0}
		if company:
			account_filters["company"] = company

		accounts = frappe.get_all(
			"Account",
			filters=account_filters,
			fields=["name", "account_name", "account_type", "root_type"],
		)

		gl_sums = frappe.db.sql(
			"""
			SELECT account, SUM(debit) as total_debit, SUM(credit) as total_credit
			FROM `tabGL Entry`
			WHERE docstatus = 1 AND is_cancelled = 0
			GROUP BY account
			""",
			as_dict=True,
		)
		gl_map = {r["account"]: r for r in gl_sums}

		cash_accounts = []
		bank_accounts = []
		wallet_accounts = []
		loan_accounts = []
		hidden = set(_hidden_accounts())
		hidden_accounts = []
		total_cash = 0.0
		total_bank = 0.0
		total_wallets = 0.0
		total_receivable = 0.0
		total_payable = 0.0
		total_loans = 0.0
		shop_cash_balance = 0.0
		petty_cash_balance = 0.0
		bank_balance = 0.0
		bkash_balance = 0.0
		nagad_balance = 0.0
		card_settlement_balance = 0.0

		for acc in accounts:
			r = gl_map.get(acc.name, {"total_debit": 0.0, "total_credit": 0.0})
			deb = flt(r["total_debit"])
			cred = flt(r["total_credit"])
			if acc.root_type in ("Asset", "Expense"):
				balance = deb - cred
			else:
				balance = cred - deb

			acc_info = {
				"account": acc.name,
				"name": acc.account_name,
				"type": acc.account_type,
				"root_type": acc.root_type,
				"balance": flt(balance, 2),
			}
			# Hidden = money kept for someone else, or an account not in use: listed apart, left out of every total.
			if acc.name in hidden and acc.account_type in ("Cash", "Bank"):
				hidden_accounts.append(acc_info)
				continue

			acc_name_lower = acc.account_name.lower()
			if acc.name == f"Cash - {abbr}" or acc_name_lower == "cash":
				shop_cash_balance += balance
			elif "petty" in acc_name_lower:
				petty_cash_balance += balance
			elif "bkash" in acc_name_lower:
				bkash_balance += balance
			elif "nagad" in acc_name_lower:
				nagad_balance += balance
			elif "card settlement" in acc_name_lower or "card clearing" in acc_name_lower:
				card_settlement_balance += balance
			elif acc.account_type == "Bank" and not any(w in acc_name_lower for w in ("wallet", "bkash", "nagad")):
				bank_balance += balance

			if acc.account_type == "Cash":
				cash_accounts.append(acc_info)
				total_cash += balance
			elif acc.account_type == "Bank":
				is_wallet = any(w in acc_name_lower for w in ("wallet", "bkash", "nagad", "rocket"))
				if is_wallet:
					wallet_accounts.append(acc_info)
					total_wallets += balance
				else:
					bank_accounts.append(acc_info)
					total_bank += balance
			elif acc.account_type == "Receivable":
				total_receivable += balance
			elif acc.account_type == "Payable":
				total_payable += balance
			elif acc.root_type == "Liability" and any(l in acc_name_lower for l in ("loan", "emi", "borrowing")):
				loan_accounts.append(acc_info)
				total_loans += balance

		# Liquid available = Shop Cash + Petty Cash + Bank + bKash + Nagad (excluding unsettled card clearing)
		total_liquid_available = flt(total_cash + total_bank + total_wallets - card_settlement_balance, 2)

		# 2. Flow Summary for current period
		# A. Money In: Inflows to Cash/Bank/Wallet accounts
		asset_accounts = [a.name for a in accounts if a.account_type in ("Cash", "Bank")]
		acc_tuple = tuple(asset_accounts) if asset_accounts else ("NONE",)

		curr_inflows = frappe.db.sql(
			"""
			SELECT SUM(debit) as total_in
			FROM `tabGL Entry`
			WHERE docstatus = 1 AND is_cancelled = 0
			AND account IN %s
			AND posting_date BETWEEN %s AND %s
			AND voucher_type != 'Payment Entry' -- Exclude internal transfer debits
			""",
			(acc_tuple, curr_start, curr_end),
			as_dict=True,
		)
		# Add Payment Entry customer receipts and external receipts
		pe_inflows = frappe.db.sql(
			"""
			SELECT SUM(received_amount) as pe_in
			FROM `tabPayment Entry`
			WHERE docstatus = 1
			AND payment_type IN ('Receive')
			AND posting_date BETWEEN %s AND %s
			""",
			(curr_start, curr_end),
			as_dict=True,
		)
		# Sales invoice cash receipts
		pos_inflows = frappe.db.sql(
			"""
			SELECT SUM(sip.amount) as pos_in
			FROM `tabSales Invoice Payment` sip
			JOIN `tabSales Invoice` si ON si.name = sip.parent
			WHERE si.docstatus = 1 AND si.posting_date BETWEEN %s AND %s
			""",
			(curr_start, curr_end),
			as_dict=True,
		)
		total_money_in = flt(pos_inflows[0].get("pos_in") or 0.0) + flt(pe_inflows[0].get("pe_in") or 0.0)

		# B. Money Out: Outflows from Cash/Bank accounts
		# Operating expenses from Journal Entry
		exp_outflows = frappe.db.sql(
			"""
			SELECT SUM(credit) as exp_out
			FROM `tabGL Entry` gle
			JOIN `tabAccount` acc ON acc.name = gle.account
			WHERE gle.docstatus = 1 AND gle.is_cancelled = 0
			AND acc.account_type IN ('Cash', 'Bank')
			AND gle.posting_date BETWEEN %s AND %s
			AND gle.voucher_type = 'Journal Entry'
			""",
			(curr_start, curr_end),
			as_dict=True,
		)
		# Supplier payments from Payment Entry
		supp_outflows = frappe.db.sql(
			"""
			SELECT SUM(paid_amount) as supp_out
			FROM `tabPayment Entry`
			WHERE docstatus = 1
			AND payment_type = 'Pay'
			AND posting_date BETWEEN %s AND %s
			""",
			(curr_start, curr_end),
			as_dict=True,
		)
		total_money_out = flt(exp_outflows[0].get("exp_out") or 0.0) + flt(supp_outflows[0].get("supp_out") or 0.0)
		net_flow = flt(total_money_in - total_money_out, 2)

		# Comparison period flows
		pos_comp = frappe.db.sql(
			"""
			SELECT SUM(sip.amount) as pos_in
			FROM `tabSales Invoice Payment` sip
			JOIN `tabSales Invoice` si ON si.name = sip.parent
			WHERE si.docstatus = 1 AND si.posting_date BETWEEN %s AND %s
			""",
			(comp_start, comp_end),
			as_dict=True,
		)
		pe_comp = frappe.db.sql(
			"""
			SELECT SUM(received_amount) as pe_in
			FROM `tabPayment Entry`
			WHERE docstatus = 1 AND payment_type = 'Receive' AND posting_date BETWEEN %s AND %s
			""",
			(comp_start, comp_end),
			as_dict=True,
		)
		comp_money_in = flt(pos_comp[0].get("pos_in") or 0.0) + flt(pe_comp[0].get("pe_in") or 0.0)
		in_delta, in_pct, in_trend = get_delta_and_pct(total_money_in, comp_money_in)

		# Direct operating expenses vs supplier settlements
		direct_expenses = flt(exp_outflows[0].get("exp_out") or 0.0, 2)
		supplier_settlements = flt(supp_outflows[0].get("supp_out") or 0.0, 2)
		customer_collections = flt(pe_inflows[0].get("pe_in") or 0.0, 2)

		# Internal Transfers during period (zero profit/expense impact)
		transfers_res = frappe.db.sql(
			"""
			SELECT SUM(paid_amount) as transfer_total
			FROM `tabPayment Entry`
			WHERE docstatus = 1 AND payment_type = 'Internal Transfer'
			AND posting_date BETWEEN %s AND %s
			""",
			(curr_start, curr_end),
			as_dict=True,
		)
		transfers_total = flt(transfers_res[0].get("transfer_total") or 0.0, 2)

		# 3. Pending Attention Alerts
		pending_expenses_res = frappe.db.sql(
			"""
			SELECT COUNT(*) as cnt, SUM(amount) as amt
			FROM `tabTillpost Expense Voucher`
			WHERE status = 'Pending Approval'
			""",
			as_dict=True,
		)
		pending_expenses_count = cint(pending_expenses_res[0].get("cnt") or 0)
		pending_expenses_amount = flt(pending_expenses_res[0].get("amt") or 0.0, 2)

		# Active cash register / session
		active_session = frappe.get_all(
			"Tillpost Cash Session",
			filters={"status": "Open"},
			fields=["name", "register", "operator", "opened_at", "opening_balance"],
			limit=1,
		)
		active_session_info = active_session[0] if active_session else None

		# Unresolved cash discrepancies
		discrepancies_res = frappe.db.sql(
			"""
			SELECT COUNT(*) as cnt, SUM(ABS(difference)) as amt
			FROM `tabTillpost Cash Session`
			WHERE status = 'Closed' AND difference != 0 AND discrepancy_approval_status != 'Approved'
			""",
			as_dict=True,
		)
		unresolved_discrepancies_count = cint(discrepancies_res[0].get("cnt") or 0)
		unresolved_discrepancies_amount = flt(discrepancies_res[0].get("amt") or 0.0, 2)

		# Upcoming supplier payables count
		due_payables_res = frappe.db.sql(
			"""
			SELECT COUNT(*) as cnt, SUM(outstanding_amount) as amt
			FROM `tabPurchase Invoice`
			WHERE docstatus = 1 AND outstanding_amount > 0
			""",
			as_dict=True,
		)
		upcoming_payables_count = cint(due_payables_res[0].get("cnt") or 0)
		upcoming_payables_amount = flt(due_payables_res[0].get("amt") or 0.0, 2)

		# Overdue customer receivables
		overdue_receivables_res = frappe.db.sql(
			"""
			SELECT COUNT(*) as cnt, SUM(outstanding_amount) as amt
			FROM `tabSales Invoice`
			WHERE docstatus = 1 AND outstanding_amount > 0
			""",
			as_dict=True,
		)
		overdue_receivables_count = cint(overdue_receivables_res[0].get("cnt") or 0)
		overdue_receivables_amount = flt(overdue_receivables_res[0].get("amt") or 0.0, 2)

		# Fetch recent 20 GL entries for overview stream
		recent_gl = frappe.get_all(
			"GL Entry",
			filters={"docstatus": 1, "is_cancelled": 0},
			fields=[
				"name",
				"posting_date",
				"account",
				"debit",
				"credit",
				"voucher_type",
				"voucher_no",
				"remarks",
			],
			order_by="posting_date desc, creation desc",
			limit_page_length=20,
		)
		for g in recent_gl:
			g["debit"] = flt(g.debit, 2)
			g["credit"] = flt(g.credit, 2)

		# Purchasing summary
		purchase_summary = frappe.db.sql(
			"""
			SELECT
				SUM(grand_total) as total_purchases,
				SUM(outstanding_amount) as total_outstanding,
				COUNT(*) as total_invoices
			FROM `tabPurchase Invoice`
			WHERE docstatus = 1
			""",
			as_dict=True,
		)
		p_row = purchase_summary[0] if purchase_summary else {}
		p_total = flt(p_row.get("total_purchases", 0.0), 2)
		p_out = flt(p_row.get("total_outstanding", 0.0), 2)
		p_paid = max(0.0, flt(p_total - p_out, 2))

		return respond({
			"success": True,
			"company": company,
			"period": q_period,
			"from_date": curr_start,
			"to_date": curr_end,
			"comparison_from": comp_start,
			"comparison_to": comp_end,
			"canonical_accounts": {
				"shop_cash": flt(shop_cash_balance, 2),
				"petty_cash": flt(petty_cash_balance, 2),
				"bank": flt(bank_balance, 2),
				"bkash": flt(bkash_balance, 2),
				"nagad": flt(nagad_balance, 2),
				"card_settlement": flt(card_settlement_balance, 2),
				"total_available": total_liquid_available,
			},
			"summary": {
				"total_cash": flt(total_cash, 2),
				"total_bank": flt(total_bank, 2),
				"total_wallets": flt(total_wallets, 2),
				"total_liquid": flt(total_liquid_available, 2),
				"total_receivable": flt(total_receivable, 2),
				"total_payable": flt(total_payable, 2),
				"total_loans": flt(total_loans, 2),
				"purchasing": {
					"total_purchased": p_total,
					"total_paid": p_paid,
					"total_outstanding": p_out,
					"invoice_count": cint(p_row.get("total_invoices", 0)),
				},
				"flow": {
					"money_in": flt(total_money_in, 2),
					"money_out": flt(total_money_out, 2),
					"net_flow": net_flow,
					"in_delta": in_delta,
					"in_pct": in_pct,
					"in_trend": in_trend,
					"direct_expenses": direct_expenses,
					"supplier_settlements": supplier_settlements,
					"customer_collections": customer_collections,
					"transfers": transfers_total,
				},
			},
			"pending_attention": {
				"pending_expenses": {
					"count": pending_expenses_count,
					"amount": pending_expenses_amount,
				},
				"pending_card_settlements": {
					"amount": flt(card_settlement_balance, 2),
				},
				"overdue_customer_receivables": {
					"count": overdue_receivables_count,
					"amount": overdue_receivables_amount,
				},
				"upcoming_supplier_payables": {
					"count": upcoming_payables_count,
					"amount": upcoming_payables_amount,
				},
				"unresolved_cash_discrepancies": {
					"count": unresolved_discrepancies_count,
					"amount": unresolved_discrepancies_amount,
				},
				"active_cash_session": active_session_info,
			},
			"cash_accounts": cash_accounts,
			"bank_accounts": bank_accounts,
			"wallet_accounts": wallet_accounts,
			"hidden_accounts": hidden_accounts,
			"loan_accounts": loan_accounts,
			"recent_gl_entries": recent_gl,
		})


# ==============================================================================
# 2. Complete Cashbook & Transaction Register
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_cashbook(
	page: int = 1,
	page_length: int = 30,
	from_date: str | None = None,
	to_date: str | None = None,
	account: str | None = None,
	tx_type: str | None = None,
	category: str | None = None,
	party: str | None = None,
	search: str | None = None,
	sort_order: str = "desc",
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve central cashbook transaction register from native GL entries with running balance."""
	data = parse_payload(payload=None, kwargs=kwargs)
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 30)))
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	q_account = str(account or data.get("account") or "").strip()
	q_type = str(tx_type or data.get("tx_type") or "").strip()
	q_cat = str(category or data.get("category") or "").strip()
	q_party = str(party or data.get("party") or "").strip()
	q_search = str(search or data.get("search") or "").strip().lower()
	order = "ASC" if sort_order.lower() == "asc" else "DESC"

	with as_admin():
		company = discover_company()

		# Filter to Cash and Bank accounts by default to show financial movements
		conditions = ["gle.docstatus = 1", "gle.is_cancelled = 0"]
		params: list[Any] = []

		if company:
			conditions.append("gle.company = %s")
			params.append(company)

		if q_account:
			conditions.append("gle.account = %s")
			params.append(q_account)
		else:
			# Default: movements touching Cash or Bank accounts
			conditions.append("acc.account_type IN ('Cash', 'Bank')")

		if q_from and q_to:
			conditions.append("gle.posting_date BETWEEN %s AND %s")
			params.extend([q_from, q_to])
		elif q_from:
			conditions.append("gle.posting_date >= %s")
			params.append(q_from)
		elif q_to:
			conditions.append("gle.posting_date <= %s")
			params.append(q_to)

		if q_type:
			if q_type == "POS Sale":
				conditions.append("gle.voucher_type = 'Sales Invoice'")
			elif q_type == "Payment Entry":
				conditions.append("gle.voucher_type = 'Payment Entry'")
			elif q_type == "Journal Entry":
				conditions.append("gle.voucher_type = 'Journal Entry'")

		if q_party:
			conditions.append("gle.party LIKE %s")
			params.append(f"%{q_party}%")

		if q_search:
			# Journal entries keep their note on the voucher (user_remark), not on the ledger lines.
			conditions.append("(gle.voucher_no LIKE %s OR gle.remarks LIKE %s OR gle.account LIKE %s OR gle.party LIKE %s"
				" OR gle.voucher_no IN (SELECT name FROM `tabJournal Entry` WHERE user_remark LIKE %s))")
			params.extend([f"%{q_search}%"] * 5)

		where_clause = " AND ".join(conditions)

		count_sql = f"""
			SELECT COUNT(*) as cnt
			FROM `tabGL Entry` gle
			JOIN `tabAccount` acc ON acc.name = gle.account
			WHERE {where_clause}
		"""
		total_count = cint(frappe.db.sql(count_sql, tuple(params), as_dict=True)[0].get("cnt") or 0)

		# Fetch paginated rows
		query_sql = f"""
			SELECT
				gle.name,
				gle.posting_date,
				gle.creation,
				gle.account,
				gle.party_type,
				gle.party,
				gle.debit,
				gle.credit,
				gle.voucher_type,
				gle.voucher_no,
				gle.remarks,
				acc.account_name,
				acc.account_type
			FROM `tabGL Entry` gle
			JOIN `tabAccount` acc ON acc.name = gle.account
			WHERE {where_clause}
			ORDER BY gle.posting_date {order}, gle.creation {order}
			LIMIT %s OFFSET %s
		"""
		limit_params = list(params)
		limit_params.extend([pl, (p - 1) * pl])
		rows = frappe.db.sql(query_sql, tuple(limit_params), as_dict=True)
		# Journal entries keep their note on the voucher, not on the ledger lines.
		je_names = list({r.voucher_no for r in rows if r.voucher_type == "Journal Entry" and not r.remarks})
		if je_names:
			notes = dict(frappe.get_all("Journal Entry", filters={"name": ["in", je_names]}, fields=["name", "user_remark"], as_list=True))
			for r in rows:
				if r.voucher_type == "Journal Entry" and not r.remarks:
					r.remarks = notes.get(r.voucher_no) or ""

		# Enhance transaction items with type categorization
		transactions = []
		for r in rows:
			deb = flt(r.debit, 2)
			cred = flt(r.credit, 2)
			vtype = r.voucher_type
			vno = r.voucher_no
			rem = str(r.remarks or "")

			# Determine human-friendly transaction type & description
			category = "General"
			if vtype == "Sales Invoice":
				tx_label = "POS Sale"
				category = "Sales"
			elif vtype == "Payment Entry":
				# Inspect payment type
				pe_type = frappe.db.get_value("Payment Entry", vno, "payment_type") or "Payment"
				if pe_type == "Receive":
					tx_label = "Customer Collection"
					category = "Receivables"
				elif pe_type == "Pay":
					tx_label = "Supplier Payment"
					category = "Purchasing"
				elif pe_type == "Internal Transfer":
					tx_label = "Account Transfer"
					category = "Transfers"
				else:
					tx_label = "Payment Entry"
			elif vtype == "Journal Entry":
				if "expense" in rem.lower():
					tx_label = "Operating Expense"
					category = "Expenses"
				elif "contribution" in rem.lower():
					tx_label = "Owner Contribution"
					category = "Equity"
				elif "drawing" in rem.lower() or "withdrawal" in rem.lower():
					tx_label = "Owner Withdrawal"
					category = "Equity"
				elif "emi" in rem.lower() or "loan" in rem.lower():
					tx_label = "Loan Repayment"
					category = "Liabilities"
				elif "card settlement" in rem.lower():
					tx_label = "Card Settlement"
					category = "Settlement"
				else:
					tx_label = "Journal Voucher"
			else:
				tx_label = vtype

			money_in = deb if deb > 0 else 0.0
			money_out = cred if cred > 0 else 0.0

			transactions.append({
				"id": r.name,
				"posting_date": str(r.posting_date),
				"creation": str(r.creation),
				"voucher_type": vtype,
				"voucher_no": vno,
				"transaction_type": tx_label,
				"category": category,
				"account": r.account,
				"account_name": r.account_name,
				"party": r.party or "",
				"party_type": r.party_type or "",
				"money_in": money_in,
				"money_out": money_out,
				"net_amount": flt(money_in - money_out, 2),
				"remarks": rem,
			})

		return respond({
			"success": True,
			"page": p,
			"page_length": pl,
			"total_count": total_count,
			"transactions": transactions,
		})


# ==============================================================================
# 3. Quick Expense & Approval Workflow
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_quick_expense(
	amount: float | None = None,
	expense_category: str | None = None,
	payment_account: str | None = None,
	mode_of_payment: str | None = None,
	description: str | None = None,
	date: str | None = None,
	recorded_by: str | None = None,
	paid_by: str | None = None,
	party: str | None = None,
	receipt_attachment: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record an operational expense with idempotency and policy-based approval."""
	data = parse_payload(payload=None, kwargs=kwargs)
	amt = flt(amount or data.get("amount") or 0.0)
	cat = str(expense_category or data.get("expense_category") or "Other Expenses").strip()
	pay_acc = str(payment_account or data.get("payment_account") or "").strip()
	mop = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	desc = str(description or data.get("description") or f"Expense: {cat}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	rec_by = str(recorded_by or data.get("recorded_by") or frappe.session.user or "Cashier").strip()
	p_by = str(paid_by or data.get("paid_by") or rec_by).strip()
	p_party = str(party or data.get("party") or "").strip()
	attachment = str(receipt_attachment or data.get("receipt_attachment") or "").strip()
	tx_id = str(client_tx_id or data.get("client_tx_id") or "").strip()

	if amt <= 0:
		return respond({"success": False, "error": "Expense amount must be greater than zero."})

	with as_admin():
		company = discover_company()
		abbr = _get_company_abbr(company)

		# 1. Idempotency check
		if tx_id:
			existing_v = frappe.db.get_value(
				"Tillpost Expense Voucher",
				{"client_tx_id": tx_id},
				["name", "status", "journal_entry", "amount"],
				as_dict=True,
			)
			if existing_v:
				return respond({
					"success": True,
					"message": f"Idempotent replay: expense voucher '{existing_v.name}' already exists.",
					"voucher_id": existing_v.name,
					"status": existing_v.status,
					"journal_entry": existing_v.journal_entry,
					"amount": existing_v.amount,
					"idempotent_replay": True,
				})

		# 2. Resolve Payment Account
		if not pay_acc:
			pay_acc = discover_payment_account(mop, company=company) or discover_cash_account(company)
		if not frappe.db.exists("Account", pay_acc):
			return respond({"success": False, "error": f"Payment account '{pay_acc}' does not exist."})

		# 3. Resolve Expense Account from Category
		expense_acc = _resolve_expense_account_from_category(cat, company, abbr)

		# 4. Check Expense Policy
		policy = frappe.get_single("Tillpost Expense Policy") if frappe.db.table_exists("Tillpost Expense Policy") else None
		staff_limit = flt(policy.staff_max_self_approval if policy else 500.0)
		mandatory_cats = [c.strip().lower() for c in (policy.mandatory_approval_categories or "").split(",") if c.strip()] if policy else []

		requires_approval = (amt > staff_limit) or (cat.lower() in mandatory_cats)

		# 5. Create Tillpost Expense Voucher
		voucher = frappe.new_doc("Tillpost Expense Voucher")
		voucher.client_tx_id = tx_id or f"TX-EXP-{frappe.generate_hash(length=12)}"
		voucher.expense_category = cat
		voucher.amount = amt
		voucher.expense_account = expense_acc
		voucher.payment_account = pay_acc
		voucher.mode_of_payment = mop
		voucher.transaction_date = posting_date
		voucher.recorded_by = rec_by
		voucher.paid_by = p_by
		voucher.party = p_party
		voucher.description = desc
		voucher.receipt_attachment = attachment

		save_point = "record_quick_expense"
		frappe.db.savepoint(save_point)

		try:
			if requires_approval:
				voucher.status = "Pending Approval"
				voucher.insert(ignore_permissions=True)
				frappe.db.commit()
				return respond({
					"success": True,
					"message": f"Expense voucher of ৳{amt:,.2f} submitted for manager approval.",
					"voucher_id": voucher.name,
					"status": "Pending Approval",
					"requires_approval": True,
					"amount": amt,
				})
			else:
				# Auto-approved: post native Journal Entry atomically
				voucher.status = "Approved"
				voucher.approved_by = rec_by
				voucher.approval_date = now_datetime()
				voucher.approval_notes = "Auto-approved within staff threshold."
				voucher.insert(ignore_permissions=True)

				je = frappe.new_doc("Journal Entry")
				je.posting_date = posting_date
				je.company = company
				je.voucher_type = "Journal Entry"
				je.user_remark = f"Quick Expense [{cat}]: {desc} (Voucher: {voucher.name})"
				je.append("accounts", {
					"account": expense_acc,
					"debit_in_account_currency": amt,
					"credit_in_account_currency": 0.0,
				})
				je.append("accounts", {
					"account": pay_acc,
					"debit_in_account_currency": 0.0,
					"credit_in_account_currency": amt,
				})
				je.insert(ignore_permissions=True)
				je.submit()

				voucher.journal_entry = je.name
				voucher.save(ignore_permissions=True)
				frappe.db.commit()

				return respond({
					"success": True,
					"message": f"Expense of ৳{amt:,.2f} recorded and submitted successfully.",
					"voucher_id": voucher.name,
					"status": "Approved",
					"journal_entry": je.name,
					"amount": amt,
					"expense_account": expense_acc,
					"payment_account": pay_acc,
				})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record expense: {str(e)}"})


def _resolve_expense_account_from_category(category: str, company: str, abbr: str) -> str:
	"""Map business expense categories to native Chart of Accounts accounts."""
	cat_lower = category.lower().strip()

	mapping = {
		"shop rent": f"Office Rent - {abbr}",
		"rent": f"Office Rent - {abbr}",
		"electricity": f"Utility Expenses - {abbr}",
		"water": f"Utility Expenses - {abbr}",
		"internet": f"Telephone Expenses - {abbr}",
		"staff wages": f"Salary - {abbr}",
		"salary": f"Salary - {abbr}",
		"transport": f"Travel Expenses - {abbr}",
		"rickshaw/van": f"Freight and Forwarding Charges - {abbr}",
		"loading/unloading": f"Freight and Forwarding Charges - {abbr}",
		"packaging": f"Miscellaneous Expenses - {abbr}",
		"cleaning supplies": f"Office Maintenance Expenses - {abbr}",
		"repairs & maintenance": f"Office Maintenance Expenses - {abbr}",
		"stationery": f"Print and Stationery - {abbr}",
		"food and refreshments": f"Entertainment Expenses - {abbr}",
		"bank charges": f"Bank Charges - {abbr}",
		"card processing fees": f"Bank Charges - {abbr}",
		"mobile wallet charges": f"Bank Charges - {abbr}",
	}

	for k, acc_name in mapping.items():
		if k in cat_lower and frappe.db.exists("Account", acc_name):
			return acc_name

	# Try exact account_name match
	acc = frappe.db.get_value("Account", {"company": company, "account_name": category, "root_type": "Expense"})
	if acc:
		return acc

	# Fallback to Administrative or Miscellaneous Expenses
	for fallback in (f"Miscellaneous Expenses - {abbr}", f"Administrative Expenses - {abbr}"):
		if frappe.db.exists("Account", fallback):
			return fallback

	# Any non-group expense account
	first_exp = frappe.get_all(
		"Account",
		filters={"company": company, "root_type": "Expense", "is_group": 0},
		fields=["name"],
		limit=1,
	)
	return first_exp[0].name if first_exp else f"Miscellaneous Expenses - {abbr}"


@frappe.whitelist(methods=["POST"], allow_guest=True)
def approve_expense_voucher(
	voucher_id: str | None = None,
	approved_by: str | None = None,
	notes: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Approve a pending expense voucher and submit its native Journal Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	v_id = str(voucher_id or data.get("voucher_id") or "").strip()
	approver = str(approved_by or data.get("approved_by") or frappe.session.user or "Manager").strip()
	app_notes = str(notes or data.get("notes") or "Approved by management").strip()

	if not v_id or not frappe.db.exists("Tillpost Expense Voucher", v_id):
		return respond({"success": False, "error": f"Expense voucher '{v_id}' not found."})

	with as_admin():
		frappe.db.sql("select name from `tabTillpost Expense Voucher` where name=%s for update", v_id)  # a double tap waits here
		voucher = frappe.get_doc("Tillpost Expense Voucher", v_id)
		if voucher.status == "Rejected":
			return respond({"success": False, "error": f"Voucher '{v_id}' was rejected; it can't be approved."})
		if voucher.status == "Approved" and voucher.journal_entry:
			return respond({
				"success": True,
				"message": f"Voucher '{v_id}' is already approved.",
				"journal_entry": voucher.journal_entry,
				"status": "Approved",
			})

		save_point = "approve_expense"
		frappe.db.savepoint(save_point)
		try:
			company = discover_company()
			je = frappe.new_doc("Journal Entry")
			je.posting_date = voucher.transaction_date or frappe.utils.today()
			je.company = company
			je.voucher_type = "Journal Entry"
			je.user_remark = f"Expense [{voucher.expense_category}]: {voucher.description} (Voucher: {voucher.name})"
			je.append("accounts", {
				"account": voucher.expense_account,
				"debit_in_account_currency": voucher.amount,
				"credit_in_account_currency": 0.0,
			})
			je.append("accounts", {
				"account": voucher.payment_account,
				"debit_in_account_currency": 0.0,
				"credit_in_account_currency": voucher.amount,
			})
			je.insert(ignore_permissions=True)
			je.submit()

			voucher.status = "Approved"
			voucher.approved_by = approver
			voucher.approval_date = now_datetime()
			voucher.approval_notes = app_notes
			voucher.journal_entry = je.name
			voucher.save(ignore_permissions=True)
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Expense voucher '{v_id}' approved and journal entry '{je.name}' submitted.",
				"voucher_id": v_id,
				"status": "Approved",
				"journal_entry": je.name,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to approve expense voucher: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def reject_expense_voucher(
	voucher_id: str | None = None,
	rejected_by: str | None = None,
	reason: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Reject a pending expense voucher."""
	data = parse_payload(payload=None, kwargs=kwargs)
	v_id = str(voucher_id or data.get("voucher_id") or "").strip()
	rejector = str(rejected_by or data.get("rejected_by") or frappe.session.user or "Manager").strip()
	rej_reason = str(reason or data.get("reason") or "Declined by management").strip()

	if not v_id or not frappe.db.exists("Tillpost Expense Voucher", v_id):
		return respond({"success": False, "error": f"Expense voucher '{v_id}' not found."})

	with as_admin():
		voucher = frappe.get_doc("Tillpost Expense Voucher", v_id)
		if voucher.status == "Approved":
			return respond({"success": False, "error": "Cannot reject an already approved and submitted voucher."})

		voucher.status = "Rejected"
		voucher.approved_by = rejector
		voucher.rejection_reason = rej_reason
		voucher.save(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Expense voucher '{v_id}' has been rejected.",
			"voucher_id": v_id,
			"status": "Rejected",
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_expense_vouchers(
	status: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	page: int = 1,
	page_length: int = 25,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve list of expense vouchers."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_status = str(status or data.get("status") or "").strip()
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 25)))

	filters = {}
	if q_status:
		filters["status"] = q_status
	if q_from and q_to:
		filters["transaction_date"] = ["between", [q_from, q_to]]
	elif q_from:
		filters["transaction_date"] = [">=", q_from]
	elif q_to:
		filters["transaction_date"] = ["<=", q_to]

	with as_admin():
		total = frappe.db.count("Tillpost Expense Voucher", filters=filters)
		vouchers = frappe.get_all(
			"Tillpost Expense Voucher",
			filters=filters,
			fields=[
				"name",
				"client_tx_id",
				"expense_category",
				"amount",
				"status",
				"expense_account",
				"payment_account",
				"mode_of_payment",
				"transaction_date",
				"recorded_by",
				"paid_by",
				"party",
				"description",
				"journal_entry",
				"approved_by",
				"approval_date",
				"rejection_reason",
			],
			order_by="transaction_date desc, creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)
		for v in vouchers:
			v["amount"] = flt(v.amount, 2)

		return respond({
			"success": True,
			"page": p,
			"page_length": pl,
			"total_count": total,
			"vouchers": vouchers,
		})


# ==============================================================================
# 4. Other Income Recording
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_other_income(
	amount: float | None = None,
	income_category: str | None = None,
	receiving_account: str | None = None,
	mode_of_payment: str | None = None,
	description: str | None = None,
	date: str | None = None,
	reference_no: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record non-sale legitimate business income via native Journal Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	amt = flt(amount or data.get("amount") or 0.0)
	cat = str(income_category or data.get("income_category") or "Other Income").strip()
	rec_acc = str(receiving_account or data.get("receiving_account") or "").strip()
	mop = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	desc = str(description or data.get("description") or f"Other income: {cat}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	ref = str(reference_no or data.get("reference_no") or "").strip()
	tx_id = str(client_tx_id or data.get("client_tx_id") or "").strip()

	if amt <= 0:
		return respond({"success": False, "error": "Income amount must be greater than zero."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		abbr = _get_company_abbr(company)

		if not rec_acc:
			rec_acc = discover_payment_account(mop, company=company) or discover_cash_account(company)
		if not frappe.db.exists("Account", rec_acc):
			return respond({"success": False, "error": f"Receiving account '{rec_acc}' does not exist."})

		# Resolve income credit account
		income_acc = f"Other Income - {abbr}"
		if not frappe.db.exists("Account", income_acc):
			income_acc = f"Service - {abbr}" if frappe.db.exists("Account", f"Service - {abbr}") else f"Interest Income - {abbr}"

		save_point = "record_other_income"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			je.posting_date = posting_date
			je.company = company
			je.voucher_type = "Journal Entry"
			je.user_remark = f"Other Income [{cat}]: {desc} (Ref: {ref or tx_id})"
			je.append("accounts", {
				"account": rec_acc,
				"debit_in_account_currency": amt,
				"credit_in_account_currency": 0.0,
			})
			je.append("accounts", {
				"account": income_acc,
				"debit_in_account_currency": 0.0,
				"credit_in_account_currency": amt,
			})
			je.insert(ignore_permissions=True)
			je.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Other income of ৳{amt:,.2f} recorded successfully.",
				"journal_entry": je.name,
				"amount": amt,
				"receiving_account": rec_acc,
				"income_account": income_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record other income: {str(e)}"})


# ==============================================================================
# 5. Customer Collections & Receivables (Halkhata)
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_customer_collection(
	customer: str | None = None,
	amount: float | None = None,
	receiving_account: str | None = None,
	mode_of_payment: str | None = None,
	invoices: list[Any] | None = None,
	reference_no: str | None = None,
	remarks: str | None = None,
	date: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record customer due collection using native ERPNext Payment Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cust = str(customer or data.get("customer") or "").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	rec_acc = str(receiving_account or data.get("receiving_account") or "").strip()
	mop = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	inv_list = invoices or data.get("invoices") or []
	ref_no = str(reference_no or data.get("reference_no") or "").strip()
	user_remarks = str(remarks or data.get("remarks") or f"Customer collection: {cust}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	tx_id = str(client_tx_id or data.get("client_tx_id") or "").strip()

	if not cust or not frappe.db.exists("Customer", cust):
		return respond({"success": False, "error": f"Customer '{cust}' does not exist."})

	if amt <= 0:
		return respond({"success": False, "error": "Collection amount must be greater than zero."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		if not rec_acc:
			rec_acc = discover_payment_account(mop, company=company) or discover_cash_account(company)
		receivable_acc = _get_receivable_account(company)

		save_point = "customer_collection"
		frappe.db.savepoint(save_point)
		try:
			pe = frappe.new_doc("Payment Entry")
			pe.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			pe.payment_type = "Receive"
			pe.party_type = "Customer"
			pe.party = cust
			pe.company = company
			pe.paid_from = receivable_acc
			pe.paid_to = rec_acc
			pe.paid_amount = amt
			pe.received_amount = amt
			pe.reference_no = ref_no or tx_id or f"COL-{frappe.generate_hash(length=8)}"
			pe.reference_date = posting_date
			pe.posting_date = posting_date
			pe.remarks = user_remarks

			# Allocate against invoices if provided
			allocated_total = 0.0
			remaining_to_allocate = amt

			if inv_list:
				for inv in inv_list:
					inv_name = inv.get("invoice") if isinstance(inv, dict) else str(inv)
					if frappe.db.exists("Sales Invoice", inv_name):
						inv_doc = frappe.get_doc("Sales Invoice", inv_name)
						out = flt(inv_doc.outstanding_amount)
						alloc_amt = flt(inv.get("amount", out)) if isinstance(inv, dict) else min(out, remaining_to_allocate)
						alloc_amt = min(alloc_amt, remaining_to_allocate)
						if alloc_amt > 0:
							pe.append("references", {
								"reference_doctype": "Sales Invoice",
								"reference_name": inv_name,
								"total_amount": flt(inv_doc.grand_total),
								"outstanding_amount": out,
								"allocated_amount": alloc_amt,
							})
							allocated_total += alloc_amt
							remaining_to_allocate -= alloc_amt
			else:
				# Auto-allocate against oldest unpaid invoices
				unpaid_invoices = frappe.get_all(
					"Sales Invoice",
					filters={"customer": cust, "docstatus": 1, "outstanding_amount": [">", 0]},
					fields=["name", "grand_total", "outstanding_amount"],
					order_by="posting_date asc, creation asc",
				)
				for inv in unpaid_invoices:
					if remaining_to_allocate <= 0:
						break
					out = flt(inv.outstanding_amount)
					alloc = min(out, remaining_to_allocate)
					pe.append("references", {
						"reference_doctype": "Sales Invoice",
						"reference_name": inv.name,
						"total_amount": flt(inv.grand_total),
						"outstanding_amount": out,
						"allocated_amount": alloc,
					})
					allocated_total += alloc
					remaining_to_allocate -= alloc

			pe.insert(ignore_permissions=True)
			pe.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Payment of ৳{amt:,.2f} collected from {cust} successfully.",
				"payment_entry": pe.name,
				"amount": amt,
				"allocated_amount": allocated_total,
				"unallocated_amount": flt(amt - allocated_total, 2),
				"receiving_account": rec_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record customer collection: {str(e)}"})


# ==============================================================================
# 6. Supplier Settlements & Payables
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_supplier_settlement(
	supplier: str | None = None,
	amount: float | None = None,
	payment_account: str | None = None,
	mode_of_payment: str | None = None,
	invoices: list[Any] | None = None,
	reference_no: str | None = None,
	remarks: str | None = None,
	date: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record supplier settlement using native ERPNext Payment Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	supp = str(supplier or data.get("supplier") or "").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	pay_acc = str(payment_account or data.get("payment_account") or "").strip()
	mop = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	inv_list = invoices or data.get("invoices") or []
	ref_no = str(reference_no or data.get("reference_no") or "").strip()
	user_remarks = str(remarks or data.get("remarks") or f"Supplier payment: {supp}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	tx_id = str(client_tx_id or data.get("client_tx_id") or "").strip()

	if not supp or not frappe.db.exists("Supplier", supp):
		return respond({"success": False, "error": f"Supplier '{supp}' does not exist."})

	if amt <= 0:
		return respond({"success": False, "error": "Settlement amount must be greater than zero."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		if not pay_acc:
			pay_acc = discover_payment_account(mop, company=company) or discover_cash_account(company)
		payable_acc = _get_payable_account(company)

		save_point = "supplier_settlement"
		frappe.db.savepoint(save_point)
		try:
			pe = frappe.new_doc("Payment Entry")
			pe.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			pe.payment_type = "Pay"
			pe.party_type = "Supplier"
			pe.party = supp
			pe.company = company
			pe.paid_from = pay_acc
			pe.paid_to = payable_acc
			pe.paid_amount = amt
			pe.received_amount = amt
			pe.reference_no = ref_no or tx_id or f"PAY-{frappe.generate_hash(length=8)}"
			pe.reference_date = posting_date
			pe.posting_date = posting_date
			pe.remarks = user_remarks

			# Allocate against unpaid purchase invoices
			remaining_to_allocate = amt
			allocated_total = 0.0

			if inv_list:
				for inv in inv_list:
					inv_name = inv.get("invoice") if isinstance(inv, dict) else str(inv)
					if frappe.db.exists("Purchase Invoice", inv_name):
						inv_doc = frappe.get_doc("Purchase Invoice", inv_name)
						out = flt(inv_doc.outstanding_amount)
						alloc = flt(inv.get("amount", out)) if isinstance(inv, dict) else min(out, remaining_to_allocate)
						alloc = min(alloc, remaining_to_allocate)
						if alloc > 0:
							pe.append("references", {
								"reference_doctype": "Purchase Invoice",
								"reference_name": inv_name,
								"total_amount": flt(inv_doc.grand_total),
								"outstanding_amount": out,
								"allocated_amount": alloc,
							})
							allocated_total += alloc
							remaining_to_allocate -= alloc
			else:
				unpaid_purchases = frappe.get_all(
					"Purchase Invoice",
					filters={"supplier": supp, "docstatus": 1, "outstanding_amount": [">", 0]},
					fields=["name", "grand_total", "outstanding_amount"],
					order_by="posting_date asc, creation asc",
				)
				for p_inv in unpaid_purchases:
					if remaining_to_allocate <= 0:
						break
					out = flt(p_inv.outstanding_amount)
					alloc = min(out, remaining_to_allocate)
					pe.append("references", {
						"reference_doctype": "Purchase Invoice",
						"reference_name": p_inv.name,
						"total_amount": flt(p_inv.grand_total),
						"outstanding_amount": out,
						"allocated_amount": alloc,
					})
					allocated_total += alloc
					remaining_to_allocate -= alloc

			pe.insert(ignore_permissions=True)
			pe.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Supplier payment of ৳{amt:,.2f} to {supp} recorded successfully.",
				"payment_entry": pe.name,
				"amount": amt,
				"allocated_amount": allocated_total,
				"unallocated_amount": flt(amt - allocated_total, 2),
				"payment_account": pay_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record supplier payment: {str(e)}"})


# ==============================================================================
# 7. Account Transfers & Petty Cash Replenishment
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_account_transfer(
	source_account: str | None = None,
	destination_account: str | None = None,
	amount: float | None = None,
	date: str | None = None,
	reference_no: str | None = None,
	description: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record internal transfer between business accounts using native Payment Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	src_acc = str(source_account or data.get("source_account") or "").strip()
	dest_acc = str(destination_account or data.get("destination_account") or "").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	ref_no = str(reference_no or data.get("reference_no") or "").strip()
	desc = str(description or data.get("description") or f"Transfer from {src_acc} to {dest_acc}").strip()
	tx_id = str(client_tx_id or data.get("client_tx_id") or "").strip()

	if not src_acc or not frappe.db.exists("Account", src_acc):
		return respond({"success": False, "error": f"Source account '{src_acc}' does not exist."})
	if not dest_acc or not frappe.db.exists("Account", dest_acc):
		return respond({"success": False, "error": f"Destination account '{dest_acc}' does not exist."})
	if src_acc == dest_acc:
		return respond({"success": False, "error": "Source and destination accounts must be different."})
	if amt <= 0:
		return respond({"success": False, "error": "Transfer amount must be greater than zero."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()

		# Check available balance in source account to prevent unintended overdraft
		src_bal = _get_account_balance(src_acc)
		if src_bal < amt:
			frappe.logger("finance").warning(
				f"Transfer from '{src_acc}' amount ৳{amt} exceeds current book balance ৳{src_bal}."
			)

		save_point = "internal_transfer"
		frappe.db.savepoint(save_point)
		try:
			pe = frappe.new_doc("Payment Entry")
			pe.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			pe.payment_type = "Internal Transfer"
			pe.company = company
			pe.paid_from = src_acc
			pe.paid_to = dest_acc
			pe.paid_amount = amt
			pe.received_amount = amt
			pe.posting_date = posting_date
			pe.reference_no = ref_no or tx_id or f"TRF-{frappe.generate_hash(length=8)}"
			pe.reference_date = posting_date
			pe.remarks = desc
			pe.insert(ignore_permissions=True)
			pe.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Transferred ৳{amt:,.2f} from {src_acc} to {dest_acc} successfully.",
				"payment_entry": pe.name,
				"amount": amt,
				"source_account": src_acc,
				"destination_account": dest_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record transfer: {str(e)}"})


# ==============================================================================
# 8. Card Settlement Batch
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def settle_card_batch(
	gross_amount: float | None = None,
	fee_amount: float = 0.0,
	destination_bank_account: str | None = None,
	reference_no: str | None = None,
	remarks: str | None = None,
	date: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Settle collected card payments from clearing account into shop bank account."""
	data = parse_payload(payload=None, kwargs=kwargs)
	gross = flt(gross_amount or data.get("gross_amount") or 0.0)
	fee = flt(fee_amount or data.get("fee_amount") or 0.0)
	dest_bank = str(destination_bank_account or data.get("destination_bank_account") or "").strip()
	ref = str(reference_no or data.get("reference_no") or "").strip()
	user_remarks = str(remarks or data.get("remarks") or "Card settlement to bank").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()

	if gross <= 0:
		return respond({"success": False, "error": "Gross card settlement amount must be greater than zero."})
	if fee < 0 or fee >= gross:
		return respond({"success": False, "error": "Card processing fee must be non-negative and less than gross amount."})

	net = flt(gross - fee, 2)

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		abbr = _get_company_abbr(company)

		card_clearing = f"Card Settlement - {abbr}"
		if not frappe.db.exists("Account", card_clearing):
			return respond({"success": False, "error": f"Card clearing account '{card_clearing}' not found."})

		if not dest_bank:
			dest_bank = f"Shop Bank - {abbr}"
		if not frappe.db.exists("Account", dest_bank):
			return respond({"success": False, "error": f"Destination bank account '{dest_bank}' not found."})

		bank_fee_acc = f"Bank Charges - {abbr}"

		save_point = "card_settlement"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			je.posting_date = posting_date
			je.company = company
			je.voucher_type = "Journal Entry"
			je.user_remark = f"Card Settlement: Gross ৳{gross:,.2f}, Fee ৳{fee:,.2f}, Net ৳{net:,.2f} (Ref: {ref})"

			# 1. Debit Bank for net received
			je.append("accounts", {
				"account": dest_bank,
				"debit_in_account_currency": net,
				"credit_in_account_currency": 0.0,
			})
			# 2. Debit Bank Charges for processing fees (if any)
			if fee > 0:
				je.append("accounts", {
					"account": bank_fee_acc,
					"debit_in_account_currency": fee,
					"credit_in_account_currency": 0.0,
				})
			# 3. Credit Card Settlement clearing for gross amount
			je.append("accounts", {
				"account": card_clearing,
				"debit_in_account_currency": 0.0,
				"credit_in_account_currency": gross,
			})

			je.insert(ignore_permissions=True)
			je.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Settled ৳{gross:,.2f} card batch (Net ৳{net:,.2f} into {dest_bank}, Fee ৳{fee:,.2f}).",
				"journal_entry": je.name,
				"gross_amount": gross,
				"fee_amount": fee,
				"net_amount": net,
				"destination_account": dest_bank,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to settle card batch: {str(e)}"})


# ==============================================================================
# 9. Cash Registers & Daily Cash Closing Sessions
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def open_cash_session(
	register_name: str | None = None,
	operator: str | None = None,
	opening_balance: float = 0.0,
	notes: str | None = None,
	denominations: dict[str, Any] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Open a daily cash drawer session."""
	data = parse_payload(payload=None, kwargs=kwargs)
	reg_name = str(register_name or data.get("register_name") or "Main Counter").strip()
	op = str(operator or data.get("operator") or "Cashier").strip()
	op_bal = flt(opening_balance or data.get("opening_balance") or 0.0)
	op_notes = str(notes or data.get("notes") or "").strip()
	denom_data = denominations or data.get("denominations") or {}

	with as_admin():
		if not frappe.db.exists("Tillpost Cash Register", reg_name):
			return respond({"success": False, "error": f"Cash register '{reg_name}' not found."})

		# Check if already has an open session
		active = frappe.get_all(
			"Tillpost Cash Session",
			filters={"register": reg_name, "status": "Open"},
			fields=["name", "operator", "opened_at"],
		)
		if active:
			return respond({
				"success": False,
				"error": f"Register '{reg_name}' already has an open session ({active[0].name}) operated by '{active[0].operator}'.",
			})

		session = frappe.new_doc("Tillpost Cash Session")
		session.register = reg_name
		session.operator = op
		session.status = "Open"
		session.opened_at = now_datetime()
		session.opening_balance = op_bal
		session.opening_notes = op_notes
		session.denominations_json = json.dumps(denom_data) if denom_data else ""
		session.insert(ignore_permissions=True)

		# Update register current_session
		frappe.db.set_value("Tillpost Cash Register", reg_name, "current_session", session.name)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Cash session '{session.name}' opened for '{reg_name}'.",
			"session_id": session.name,
			"register": reg_name,
			"operator": op,
			"opening_balance": op_bal,
			"opened_at": str(session.opened_at),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def close_cash_session(
	session_id: str | None = None,
	counted_cash: float | None = None,
	discrepancy_reason: str | None = None,
	notes: str | None = None,
	closed_by: str | None = None,
	denominations: dict[str, Any] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Close a cash session and compute cash differences against actual ledger entries."""
	data = parse_payload(payload=None, kwargs=kwargs)
	s_id = str(session_id or data.get("session_id") or "").strip()
	cnt_cash = flt(counted_cash or data.get("counted_cash") or 0.0)
	reason = str(discrepancy_reason or data.get("discrepancy_reason") or "").strip()
	cl_notes = str(notes or data.get("notes") or "").strip()
	closer = str(closed_by or data.get("closed_by") or frappe.session.user or "Cashier").strip()
	denom_data = denominations or data.get("denominations") or {}

	if not s_id or not frappe.db.exists("Tillpost Cash Session", s_id):
		return respond({"success": False, "error": f"Cash session '{s_id}' not found."})

	with as_admin():
		session = frappe.get_doc("Tillpost Cash Session", s_id)
		if session.status == "Closed":
			return respond({"success": False, "error": f"Session '{s_id}' is already closed."})

		company = discover_company()
		reg_doc = frappe.get_doc("Tillpost Cash Register", session.register)
		cash_acc = reg_doc.cash_account or discover_cash_account(company)

		# Calculate cash movements during session window
		opened_time = session.opened_at
		closed_time = now_datetime()

		# Cash received from POS sales during session
		sales_res = frappe.db.sql(
			"""
			SELECT SUM(sip.amount) as cash_in
			FROM `tabSales Invoice Payment` sip
			JOIN `tabSales Invoice` si ON si.name = sip.parent
			WHERE si.docstatus = 1
			AND (sip.mode_of_payment = 'Cash' OR sip.account = %s)
			AND si.creation >= %s AND si.creation <= %s
			""",
			(cash_acc, opened_time, closed_time),
			as_dict=True,
		)
		cash_in = flt(sales_res[0].get("cash_in") or 0.0)

		# Cash received from Customer Collections during session
		col_res = frappe.db.sql(
			"""
			SELECT SUM(received_amount) as col_in
			FROM `tabPayment Entry`
			WHERE docstatus = 1 AND payment_type = 'Receive'
			AND paid_to = %s AND creation >= %s AND creation <= %s
			""",
			(cash_acc, opened_time, closed_time),
			as_dict=True,
		)
		col_in = flt(col_res[0].get("col_in") or 0.0)

		# Cash payouts (expenses, supplier settlements, transfers out)
		payouts_res = frappe.db.sql(
			"""
			SELECT SUM(credit) as payouts
			FROM `tabGL Entry`
			WHERE docstatus = 1 AND is_cancelled = 0
			AND account = %s
			AND voucher_type != 'Sales Invoice'
			AND creation >= %s AND creation <= %s
			""",
			(cash_acc, opened_time, closed_time),
			as_dict=True,
		)
		payouts = flt(payouts_res[0].get("payouts") or 0.0)

		# Transfers into this cash drawer
		transfers_in_res = frappe.db.sql(
			"""
			SELECT SUM(received_amount) as trf_in
			FROM `tabPayment Entry`
			WHERE docstatus = 1 AND payment_type = 'Internal Transfer'
			AND paid_to = %s AND creation >= %s AND creation <= %s
			""",
			(cash_acc, opened_time, closed_time),
			as_dict=True,
		)
		transfers_in = flt(transfers_in_res[0].get("trf_in") or 0.0)

		expected = flt(session.opening_balance + cash_in + col_in + transfers_in - payouts, 2)
		diff = flt(cnt_cash - expected, 2)

		if diff != 0 and not reason:
			return respond({
				"success": False,
				"error": f"Cash discrepancy of ৳{diff:,.2f} detected (Expected: ৳{expected:,.2f}, Counted: ৳{cnt_cash:,.2f}). Explanation is required.",
				"expected_closing": expected,
				"counted_closing": cnt_cash,
				"difference": diff,
			})

		session.status = "Closed"
		session.closed_at = closed_time
		session.expected_closing = expected
		session.counted_closing = cnt_cash
		session.difference = diff
		session.closing_notes = cl_notes
		session.discrepancy_reason = reason
		session.discrepancy_approval_status = "Approved" if diff == 0 else "Pending"
		if denom_data:
			session.denominations_json = json.dumps(denom_data)
		session.save(ignore_permissions=True)

		# Clear register current session
		frappe.db.set_value("Tillpost Cash Register", session.register, "current_session", "")
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Cash session '{s_id}' closed successfully. Difference: ৳{diff:,.2f}.",
			"session_id": s_id,
			"status": "Closed",
			"opening_balance": session.opening_balance,
			"cash_in": flt(cash_in + col_in + transfers_in, 2),
			"payouts": payouts,
			"expected_closing": expected,
			"counted_closing": cnt_cash,
			"difference": diff,
			"discrepancy_status": "Balanced" if diff == 0 else ("Shortage" if diff < 0 else "Overage"),
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_active_cash_session(register_name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Get current open cash drawer session for counter POS."""
	data = parse_payload(payload=None, kwargs=kwargs)
	reg_name = str(register_name or data.get("register_name") or "").strip()

	with as_admin():
		filters = {"status": "Open"}
		if reg_name:
			filters["register"] = reg_name

		sessions = frappe.get_all(
			"Tillpost Cash Session",
			filters=filters,
			fields=[
				"name", "register", "operator", "status", "opened_at",
				"opening_balance", "opening_notes",
			],
			order_by="creation desc",
			limit=1,
		)

		if not sessions:
			return respond({
				"success": True,
				"has_active_session": False,
				"session": None,
			})

		s = sessions[0]
		company = discover_company()
		reg_doc = frappe.get_doc("Tillpost Cash Register", s.register) if frappe.db.exists("Tillpost Cash Register", s.register) else None
		cash_acc = reg_doc.cash_account if reg_doc and reg_doc.cash_account else discover_cash_account(company)

		opened_time = s.opened_at
		now_time = now_datetime()

		sales_res = frappe.db.sql(
			"""
			SELECT SUM(sip.amount) as cash_in
			FROM `tabSales Invoice Payment` sip
			JOIN `tabSales Invoice` si ON si.name = sip.parent
			WHERE si.docstatus = 1
			AND (sip.mode_of_payment = 'Cash' OR sip.account = %s)
			AND si.creation >= %s AND si.creation <= %s
			""",
			(cash_acc, opened_time, now_time),
			as_dict=True,
		)
		cash_in = flt(sales_res[0].get("cash_in") or 0.0) if sales_res else 0.0

		payouts_res = frappe.db.sql(
			"""
			SELECT SUM(credit) as payouts
			FROM `tabGL Entry`
			WHERE docstatus = 1 AND is_cancelled = 0
			AND account = %s
			AND voucher_type != 'Sales Invoice'
			AND creation >= %s AND creation <= %s
			""",
			(cash_acc, opened_time, now_time),
			as_dict=True,
		)
		payouts = flt(payouts_res[0].get("payouts") or 0.0) if payouts_res else 0.0

		current_expected = flt(s.opening_balance + cash_in - payouts, 2)

		return respond({
			"success": True,
			"has_active_session": True,
			"session": {
				"name": s.name,
				"register": s.register,
				"operator": s.operator,
				"status": s.status,
				"opened_at": str(s.opened_at),
				"opening_balance": s.opening_balance,
				"cash_in": cash_in,
				"payouts": payouts,
				"current_expected_cash": current_expected,
			},
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_cash_sessions(
	status: str | None = None,
	limit: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""List active and historical cash sessions."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_status = str(status or data.get("status") or "").strip()
	q_limit = min(50, max(1, cint(limit or data.get("limit") or 20)))

	filters = {}
	if q_status:
		filters["status"] = q_status

	with as_admin():
		sessions = frappe.get_all(
			"Tillpost Cash Session",
			filters=filters,
			fields=[
				"name",
				"register",
				"operator",
				"status",
				"opened_at",
				"closed_at",
				"opening_balance",
				"expected_closing",
				"counted_closing",
				"difference",
				"discrepancy_reason",
				"discrepancy_approval_status",
			],
			order_by="opened_at desc",
			limit_page_length=q_limit,
		)
		for s in sessions:
			s["opening_balance"] = flt(s.opening_balance, 2)
			s["expected_closing"] = flt(s.expected_closing, 2)
			s["counted_closing"] = flt(s.counted_closing, 2)
			s["difference"] = flt(s.difference, 2)

		return respond({
			"success": True,
			"sessions": sessions,
		})


# ==============================================================================
# 10. Owner Money & Equity (Contributions & Withdrawals)
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_owner_money(
	transaction_type: str | None = None,
	amount: float | None = None,
	account: str | None = None,
	description: str | None = None,
	date: str | None = None,
	client_tx_id: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record owner capital contributions or withdrawals affecting Equity, not revenue/expense."""
	data = parse_payload(payload=None, kwargs=kwargs)
	tx_type = str(transaction_type or data.get("transaction_type") or "Contribution").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	money_acc = str(account or data.get("account") or "").strip()
	desc = str(description or data.get("description") or f"Owner {tx_type}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()

	if amt <= 0:
		return respond({"success": False, "error": "Amount must be greater than zero."})
	if tx_type not in ("Contribution", "Withdrawal"):
		return respond({"success": False, "error": "Transaction type must be 'Contribution' or 'Withdrawal'."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or client_tx_id or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		abbr = _get_company_abbr(company)

		if not money_acc:
			money_acc = discover_cash_account(company)
		if not frappe.db.exists("Account", money_acc):
			return respond({"success": False, "error": f"Account '{money_acc}' does not exist."})

		save_point = "owner_money"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			je.posting_date = posting_date
			je.company = company
			je.voucher_type = "Journal Entry"

			if tx_type == "Contribution":
				# Debit Cash/Bank, Credit Capital Stock (Equity)
				equity_acc = f"Capital Stock - {abbr}"
				je.user_remark = f"Owner Capital Contribution: {desc}"
				je.append("accounts", {
					"account": money_acc,
					"debit_in_account_currency": amt,
					"credit_in_account_currency": 0.0,
				})
				je.append("accounts", {
					"account": equity_acc,
					"debit_in_account_currency": 0.0,
					"credit_in_account_currency": amt,
				})
			else:
				# Debit Owner Drawings (Equity), Credit Cash/Bank
				equity_acc = f"Owner Drawings - {abbr}"
				if not frappe.db.exists("Account", equity_acc):
					equity_acc = f"Capital Stock - {abbr}"
				je.user_remark = f"Owner Drawings / Withdrawal: {desc}"
				je.append("accounts", {
					"account": equity_acc,
					"debit_in_account_currency": amt,
					"credit_in_account_currency": 0.0,
				})
				je.append("accounts", {
					"account": money_acc,
					"debit_in_account_currency": 0.0,
					"credit_in_account_currency": amt,
				})

			je.insert(ignore_permissions=True)
			je.submit()
			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Owner {tx_type} of ৳{amt:,.2f} recorded successfully.",
				"journal_entry": je.name,
				"transaction_type": tx_type,
				"amount": amt,
				"affected_account": money_acc,
				"equity_account": equity_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record owner money: {str(e)}"})


# ==============================================================================
# 11. Loans & EMI Repayment
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_loan_emi(
	loan_record_id: str | None = None,
	loan_account: str | None = None,
	principal_amount: float = 0.0,
	interest_amount: float = 0.0,
	payment_account: str | None = None,
	reference_no: str | None = None,
	date: str | None = None,
	remarks: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record loan EMI repayment splitting principal (liability reduction) and interest (expense)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	l_id = str(loan_record_id or data.get("loan_record_id") or "").strip()
	l_acc = str(loan_account or data.get("loan_account") or "").strip()
	p_amt = flt(principal_amount or data.get("principal_amount") or 0.0)
	i_amt = flt(interest_amount or data.get("interest_amount") or 0.0)
	pay_acc = str(payment_account or data.get("payment_account") or "").strip()
	ref = str(reference_no or data.get("reference_no") or "").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	user_remarks = str(remarks or data.get("remarks") or "Loan EMI repayment").strip()

	total_payment = flt(p_amt + i_amt, 2)
	if total_payment <= 0:
		return respond({"success": False, "error": "Total EMI repayment must be greater than zero."})

	with as_admin():
		_tx = str(data.get("client_tx_id") or kwargs.get("client_tx_id") or "").strip()
		if replay := _replayed(_tx):
			return replay
		company = discover_company()
		abbr = _get_company_abbr(company)

		# Resolve loan account
		loan_doc = None
		if l_id and frappe.db.exists("Tillpost Loan Record", l_id):
			loan_doc = frappe.get_doc("Tillpost Loan Record", l_id)
			l_acc = loan_doc.loan_account

		if not l_acc:
			l_acc = f"Secured Loans - {abbr}" if frappe.db.exists("Account", f"Secured Loans - {abbr}") else f"Unsecured Loans - {abbr}"

		interest_acc = f"Interest Expense - {abbr}"
		if i_amt > 0 and not frappe.db.exists("Account", interest_acc):
			interest_acc = _expense_account_for("Interest Expense", company)
		if not pay_acc:
			pay_acc = f"Shop Bank - {abbr}"

		save_point = "loan_emi"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.tillpost_client_tx_id = _tx or None  # unique: a retry racing the first call fails instead of booking twice
			je.posting_date = posting_date
			je.company = company
			je.voucher_type = "Journal Entry"
			je.user_remark = f"Loan EMI: Principal ৳{p_amt:,.2f}, Interest ৳{i_amt:,.2f} ({user_remarks})"

			# 1. Debit Loan liability for principal
			if p_amt > 0:
				je.append("accounts", {
					"account": l_acc,
					"debit_in_account_currency": p_amt,
					"credit_in_account_currency": 0.0,
				})
			# 2. Debit Interest Expense for interest
			if i_amt > 0:
				je.append("accounts", {
					"account": interest_acc,
					"debit_in_account_currency": i_amt,
					"credit_in_account_currency": 0.0,
				})
			# 3. Credit Payment account for total outflow
			je.append("accounts", {
				"account": pay_acc,
				"debit_in_account_currency": 0.0,
				"credit_in_account_currency": total_payment,
			})

			je.insert(ignore_permissions=True)
			je.submit()

			# Update loan record balances if linked
			if loan_doc:
				loan_doc.total_principal_paid = flt(loan_doc.total_principal_paid + p_amt, 2)
				loan_doc.total_interest_paid = flt(loan_doc.total_interest_paid + i_amt, 2)
				loan_doc.outstanding_balance = max(0.0, flt(loan_doc.outstanding_balance - p_amt, 2))
				if loan_doc.outstanding_balance == 0:
					loan_doc.status = "Paid Off"
				elif loan_doc.next_due_date:
					from frappe.utils import add_months
					loan_doc.next_due_date = add_months(loan_doc.next_due_date, 1)
				loan_doc.save(ignore_permissions=True)

			frappe.db.commit()

			return respond({
				"success": True,
				"message": f"Recorded EMI repayment of ৳{total_payment:,.2f} (Principal ৳{p_amt:,.2f}, Interest ৳{i_amt:,.2f}).",
				"journal_entry": je.name,
				"total_paid": total_payment,
				"principal_amount": p_amt,
				"interest_amount": i_amt,
				"payment_account": pay_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record loan EMI: {str(e)}"})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_loan_records(**kwargs: Any) -> dict[str, Any]:
	"""List business loan records and liabilities."""
	with as_admin():
		loans = frappe.get_all(
			"Tillpost Loan Record",
			fields=[
				"name",
				"loan_title",
				"lender",
				"loan_type",
				"principal_amount",
				"outstanding_balance",
				"total_principal_paid",
				"total_interest_paid",
				"monthly_emi",
				"status",
				"disbursement_date",
				"interest_rate_pct",
				"loan_account",
			],
			order_by="creation desc",
		)
		for l in loans:
			l["principal_amount"] = flt(l.principal_amount, 2)
			l["outstanding_balance"] = flt(l.outstanding_balance, 2)
			l["total_principal_paid"] = flt(l.total_principal_paid, 2)
			l["total_interest_paid"] = flt(l.total_interest_paid, 2)
			l["monthly_emi"] = flt(l.monthly_emi, 2)

		return respond({"success": True, "loans": loans})


# ==============================================================================
# 12. Account Reconciliation (Bank, bKash, Nagad)
# ==============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def reconcile_account(
	account: str | None = None,
	reconciliation_type: str = "Bank",
	statement_date: str | None = None,
	statement_balance: float = 0.0,
	notes: str | None = None,
	reconciled_by: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record external statement balance and calculate book discrepancy."""
	data = parse_payload(payload=None, kwargs=kwargs)
	acc = str(account or data.get("account") or "").strip()
	r_type = str(reconciliation_type or data.get("reconciliation_type") or "Bank").strip()
	stmt_date = str(statement_date or data.get("statement_date") or frappe.utils.today()).strip()
	stmt_bal = flt(statement_balance or data.get("statement_balance") or 0.0)
	r_notes = str(notes or data.get("notes") or "").strip()
	user = str(reconciled_by or data.get("reconciled_by") or frappe.session.user or "Auditor").strip()

	if not acc or not frappe.db.exists("Account", acc):
		return respond({"success": False, "error": f"Account '{acc}' not found."})

	with as_admin():
		book_bal = _get_account_balance(acc)
		diff = flt(stmt_bal - book_bal, 2)
		status = "Reconciled" if diff == 0.0 else "Unreconciled"

		rec = frappe.new_doc("Tillpost Reconciliation Record")
		rec.account = acc
		rec.reconciliation_type = r_type
		rec.statement_date = stmt_date
		rec.statement_balance = stmt_bal
		rec.book_balance = book_bal
		rec.difference = diff
		rec.status = status
		rec.notes = r_notes
		rec.reconciled_by = user
		rec.reconciled_at = now_datetime()
		rec.insert(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Account reconciliation recorded. Status: {status} (Difference: ৳{diff:,.2f}).",
			"reconciliation_id": rec.name,
			"account": acc,
			"statement_balance": stmt_bal,
			"book_balance": book_bal,
			"difference": diff,
			"status": status,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_reconciliation_history(
	account: str | None = None,
	limit: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve reconciliation records."""
	data = parse_payload(payload=None, kwargs=kwargs)
	acc = str(account or data.get("account") or "").strip()
	q_limit = min(50, max(1, cint(limit or data.get("limit") or 20)))

	filters = {}
	if acc:
		filters["account"] = acc

	with as_admin():
		records = frappe.get_all(
			"Tillpost Reconciliation Record",
			filters=filters,
			fields=[
				"name",
				"account",
				"reconciliation_type",
				"statement_date",
				"statement_balance",
				"book_balance",
				"difference",
				"status",
				"notes",
				"reconciled_by",
				"reconciled_at",
			],
			order_by="statement_date desc, creation desc",
			limit_page_length=q_limit,
		)
		for r in records:
			r["statement_balance"] = flt(r.statement_balance, 2)
			r["book_balance"] = flt(r.book_balance, 2)
			r["difference"] = flt(r.difference, 2)

		return respond({"success": True, "reconciliations": records})


# ==============================================================================
# 13. Recurring Financial Obligations
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_recurring_obligations(**kwargs: Any) -> dict[str, Any]:
	"""List recurring bills and obligations with upcoming status."""
	with as_admin():
		obligations = frappe.get_all(
			"Tillpost Recurring Obligation",
			fields=[
				"name",
				"title",
				"obligation_type",
				"amount",
				"frequency",
				"day_of_month",
				"next_due_date",
				"is_active",
				"expense_account",
				"payment_account",
				"responsible_person",
				"last_processed_date",
			],
			order_by="next_due_date asc",
		)
		today = getdate(nowdate())
		for o in obligations:
			o["amount"] = flt(o.amount, 2)
			due = getdate(o.next_due_date) if o.next_due_date else None
			if due:
				if due < today:
					o["due_status"] = "Overdue"
				elif due == today:
					o["due_status"] = "Due Today"
				else:
					o["due_status"] = "Upcoming"
			else:
				o["due_status"] = "Scheduled"

		return respond({"success": True, "obligations": obligations})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_recurring_obligation(
	title: str | None = None,
	obligation_type: str = "Other",
	amount: float = 0.0,
	frequency: str = "Monthly",
	day_of_month: int = 1,
	next_due_date: str | None = None,
	expense_account: str | None = None,
	payment_account: str | None = None,
	responsible_person: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create a new recurring financial obligation."""
	data = parse_payload(payload=None, kwargs=kwargs)
	t = str(title or data.get("title") or "").strip()
	o_type = str(obligation_type or data.get("obligation_type") or "Other").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	freq = str(frequency or data.get("frequency") or "Monthly").strip()
	dom = max(1, min(31, cint(day_of_month or data.get("day_of_month") or 1)))
	due_d = str(next_due_date or data.get("next_due_date") or "").strip()
	exp_acc = str(expense_account or data.get("expense_account") or "").strip()
	pay_acc = str(payment_account or data.get("payment_account") or "").strip()
	person = str(responsible_person or data.get("responsible_person") or "").strip()

	if not t:
		return respond({"success": False, "error": "Obligation title is required."})
	if amt <= 0:
		return respond({"success": False, "error": "Obligation amount must be greater than zero."})

	with as_admin():
		doc = frappe.new_doc("Tillpost Recurring Obligation")
		doc.title = t
		doc.obligation_type = o_type
		doc.amount = amt
		doc.frequency = freq
		doc.day_of_month = dom
		doc.next_due_date = due_d or frappe.utils.today()
		doc.expense_account = exp_acc
		doc.payment_account = pay_acc
		doc.responsible_person = person
		doc.is_active = 1
		doc.insert(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": f"Recurring obligation '{t}' created.",
			"obligation_id": doc.name,
		})


# ==============================================================================
# 14. Monthly Budgets & Spending Control
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_budgets(
	month: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve monthly budgets compared against actual GL expenditure."""
	data = parse_payload(payload=None, kwargs=kwargs)
	target_month = str(month or data.get("month") or nowdate()[:7]).strip()  # YYYY-MM

	with as_admin():
		budgets = frappe.get_all(
			"Tillpost Business Budget",
			filters={"month": target_month},
			fields=["name", "month", "expense_category", "monthly_budget", "alert_threshold_pct", "expense_account"],
		)

		company = discover_company()
		month_start = f"{target_month}-01"
		# End of month
		start_dt = datetime.strptime(month_start, "%Y-%m-%d")
		next_m = start_dt.replace(day=28) + timedelta(days=4)
		month_end = (next_m - timedelta(days=next_m.day)).strftime("%Y-%m-%d")

		# Query actual spending by expense account during month
		spend_sql = """
			SELECT gle.account, SUM(gle.debit - gle.credit) as actual_spend
			FROM `tabGL Entry` gle
			JOIN `tabAccount` acc ON acc.name = gle.account
			WHERE gle.docstatus = 1 AND gle.is_cancelled = 0
			AND acc.root_type = 'Expense'
			AND gle.posting_date BETWEEN %s AND %s
			GROUP BY gle.account
		"""
		spend_rows = frappe.db.sql(spend_sql, (month_start, month_end), as_dict=True)
		spend_map = {r["account"]: flt(r["actual_spend"]) for r in spend_rows}

		budget_items = []
		for b in budgets:
			b_amt = flt(b.monthly_budget, 2)
			exp_acc = b.expense_account or _resolve_expense_account_from_category(b.expense_category, company, _get_company_abbr(company))
			actual = spend_map.get(exp_acc, 0.0)
			remaining = flt(b_amt - actual, 2)
			pct_consumed = flt((actual / b_amt * 100) if b_amt > 0 else 0.0, 1)

			thresh = flt(b.alert_threshold_pct or 90.0)
			status = "Overbudget" if actual > b_amt else ("Warning" if pct_consumed >= thresh else "Normal")

			budget_items.append({
				"name": b.name,
				"month": b.month,
				"category": b.expense_category,
				"expense_account": exp_acc,
				"budget_amount": b_amt,
				"actual_spend": flt(actual, 2),
				"remaining": remaining,
				"pct_consumed": pct_consumed,
				"status": status,
			})

		return respond({
			"success": True,
			"month": target_month,
			"budgets": budget_items,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_budget(
	month: str | None = None,
	expense_category: str | None = None,
	monthly_budget: float = 0.0,
	alert_threshold_pct: float = 90.0,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Set or update category budget for a month."""
	data = parse_payload(payload=None, kwargs=kwargs)
	m = str(month or data.get("month") or nowdate()[:7]).strip()
	cat = str(expense_category or data.get("expense_category") or "").strip()
	b_amt = flt(monthly_budget or data.get("monthly_budget") or 0.0)
	thresh = flt(alert_threshold_pct or data.get("alert_threshold_pct") or 90.0)

	if not cat:
		return respond({"success": False, "error": "Expense category is required."})
	if b_amt <= 0:
		return respond({"success": False, "error": "Budget amount must be greater than zero."})

	with as_admin():
		company = discover_company()
		abbr = _get_company_abbr(company)
		exp_acc = _resolve_expense_account_from_category(cat, company, abbr)

		existing = frappe.get_all(
			"Tillpost Business Budget",
			filters={"month": m, "expense_category": cat},
			fields=["name"],
		)
		if existing:
			doc = frappe.get_doc("Tillpost Business Budget", existing[0].name)
			doc.monthly_budget = b_amt
			doc.alert_threshold_pct = thresh
			doc.expense_account = exp_acc
			doc.save(ignore_permissions=True)
		else:
			doc = frappe.new_doc("Tillpost Business Budget")
			doc.month = m
			doc.expense_category = cat
			doc.monthly_budget = b_amt
			doc.alert_threshold_pct = thresh
			doc.expense_account = exp_acc
			doc.insert(ignore_permissions=True)

		frappe.db.commit()
		return respond({
			"success": True,
			"message": f"Budget of ৳{b_amt:,.2f} set for '{cat}' ({m}).",
			"budget_id": doc.name,
		})


# ==============================================================================
# 15. Expense Policy & Settings
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_expense_policy(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve store expense approval policy and limits."""
	with as_admin():
		policy = frappe.get_single("Tillpost Expense Policy") if frappe.db.table_exists("Tillpost Expense Policy") else None
		return respond({
			"success": True,
			"policy": {
				"staff_max_self_approval": flt(policy.staff_max_self_approval if policy else 500.0, 2),
				"manager_max_approval": flt(policy.manager_max_approval if policy else 5000.0, 2),
				"mandatory_approval_categories": policy.mandatory_approval_categories if policy else "Shop Rent, Salary, Repairs & Maintenance",
				"require_receipt_threshold": flt(policy.require_receipt_threshold if policy else 1000.0, 2),
				"operating_mode": policy.operating_mode if policy else "Shared Register",
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_expense_policy(
	staff_max_self_approval: float | None = None,
	manager_max_approval: float | None = None,
	mandatory_approval_categories: str | None = None,
	require_receipt_threshold: float | None = None,
	operating_mode: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Configure expense approval policy thresholds."""
	data = parse_payload(payload=None, kwargs=kwargs)
	with as_admin():
		policy = frappe.get_single("Tillpost Expense Policy")
		if "staff_max_self_approval" in data or staff_max_self_approval is not None:
			policy.staff_max_self_approval = flt(staff_max_self_approval if staff_max_self_approval is not None else data.get("staff_max_self_approval"))
		if "manager_max_approval" in data or manager_max_approval is not None:
			policy.manager_max_approval = flt(manager_max_approval if manager_max_approval is not None else data.get("manager_max_approval"))
		if "mandatory_approval_categories" in data or mandatory_approval_categories is not None:
			policy.mandatory_approval_categories = str(mandatory_approval_categories if mandatory_approval_categories is not None else data.get("mandatory_approval_categories")).strip()
		if "require_receipt_threshold" in data or require_receipt_threshold is not None:
			policy.require_receipt_threshold = flt(require_receipt_threshold if require_receipt_threshold is not None else data.get("require_receipt_threshold"))
		if "operating_mode" in data or operating_mode is not None:
			policy.operating_mode = str(operating_mode if operating_mode is not None else data.get("operating_mode")).strip()

		policy.save(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": "Expense policy updated successfully.",
		})


# ==============================================================================
# 16. Cashbook CSV Export
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def export_cashbook_csv(
	from_date: str | None = None,
	to_date: str | None = None,
	account: str | None = None,
	**kwargs: Any,
) -> Any:
	"""Export Cashbook register directly to downloadable CSV format."""
	res = get_cashbook(
		page=1,
		page_length=5000,
		from_date=from_date,
		to_date=to_date,
		account=account,
		**kwargs,
	)
	data = res.get("message") or res
	txs = data.get("transactions", [])

	out = io.StringIO()
	# UTF-8 BOM for Microsoft Excel compatibility
	out.write("\ufeff")
	writer = csv.writer(out)
	writer.writerow([
		"Posting Date",
		"Creation Time",
		"Voucher Type",
		"Voucher No",
		"Transaction Type",
		"Category",
		"Account",
		"Party",
		"Money In (BDT)",
		"Money Out (BDT)",
		"Net Flow (BDT)",
		"Remarks",
	])

	for t in txs:
		writer.writerow([
			t.get("posting_date", ""),
			t.get("creation", ""),
			t.get("voucher_type", ""),
			t.get("voucher_no", ""),
			t.get("transaction_type", ""),
			t.get("category", ""),
			t.get("account_name") or t.get("account", ""),
			t.get("party", ""),
			f"{t.get('money_in', 0.0):.2f}",
			f"{t.get('money_out', 0.0):.2f}",
			f"{t.get('net_amount', 0.0):.2f}",
			t.get("remarks", ""),
		])

	content = out.getvalue()
	frappe.response["result"] = content
	frappe.response["type"] = "csv"
	frappe.response["doctype"] = "Cashbook"
	frappe.response["filename"] = f"Tillpost_Cashbook_{nowdate()}.csv"
	return


# ==============================================================================
# 17. Backward-Compatible Helper Endpoints
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_gl_entries(
	account: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
	page: int = 1,
	page_length: int = 25,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated GL entries with filters."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_account = str(account or data.get("account") or "").strip()
	q_from = str(from_date or data.get("from_date") or "").strip()
	q_to = str(to_date or data.get("to_date") or "").strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 25)))

	with as_admin():
		filters = {"docstatus": 1, "is_cancelled": 0}
		if q_account:
			filters["account"] = q_account

		if q_from and q_to:
			filters["posting_date"] = ["between", [q_from, q_to]]
		elif q_from:
			filters["posting_date"] = [">=", q_from]
		elif q_to:
			filters["posting_date"] = ["<=", q_to]

		total_count = frappe.db.count("GL Entry", filters=filters)

		entries = frappe.get_all(
			"GL Entry",
			filters=filters,
			fields=[
				"name",
				"posting_date",
				"account",
				"debit",
				"credit",
				"voucher_type",
				"voucher_no",
				"remarks",
			],
			order_by="posting_date desc, creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		for e in entries:
			e["debit"] = flt(e.debit, 2)
			e["credit"] = flt(e.credit, 2)

		return respond({
			"success": True,
			"entries": entries,
			"total_count": total_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_cash_reconciliation(
	date: str | None = None,
	opening_cash: float = 0.0,
	counted_cash: float | None = None,
	cash_out: float = 0.0,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Calculate cash desk reconciliation: opening cash, sales cash in, payouts, cash out, expected vs counted."""
	data = parse_payload(payload=None, kwargs=kwargs)
	target_date = str(date or data.get("date") or frappe.utils.today()).strip()
	op_cash = flt(opening_cash or data.get("opening_cash") or 0.0)
	c_out = flt(cash_out or data.get("cash_out") or 0.0)
	cnt_cash = data.get("counted_cash") if "counted_cash" in data else counted_cash
	counted_cash_val = flt(cnt_cash) if cnt_cash is not None else None

	with as_admin():
		company = discover_company()
		cash_acc = discover_cash_account(company)

		sales_cash_in = 0.0
		cash_in_res = frappe.db.sql(
			"""
			SELECT SUM(sip.amount) as total_cash
			FROM `tabSales Invoice Payment` sip
			JOIN `tabSales Invoice` si ON si.name = sip.parent
			WHERE si.docstatus = 1 AND si.posting_date = %s
			AND (sip.mode_of_payment = 'Cash' OR sip.account = %s)
			""",
			(target_date, cash_acc),
			as_dict=True,
		)
		if cash_in_res and cash_in_res[0].get("total_cash"):
			sales_cash_in = flt(cash_in_res[0]["total_cash"])

		payouts_res = frappe.db.sql(
			"""
			SELECT SUM(credit) as total_payouts
			FROM `tabGL Entry`
			WHERE docstatus = 1 AND is_cancelled = 0
			AND account = %s AND posting_date = %s
			AND voucher_type != 'Sales Invoice'
			""",
			(cash_acc, target_date),
			as_dict=True,
		)
		cash_payouts = flt(payouts_res[0]["total_payouts"]) if payouts_res and payouts_res[0].get("total_payouts") else 0.0

		expected_cash = flt(op_cash + sales_cash_in - cash_payouts - c_out, 2)
		difference = flt(counted_cash_val - expected_cash, 2) if counted_cash_val is not None else 0.0

		return respond({
			"success": True,
			"date": target_date,
			"cash_account": cash_acc,
			"opening_cash": op_cash,
			"cash_received": flt(sales_cash_in, 2),
			"cash_payouts": flt(cash_payouts, 2),
			"cash_removed": flt(c_out, 2),
			"expected_cash": expected_cash,
			"counted_cash": counted_cash_val,
			"difference": difference,
			"status": "Balanced" if difference == 0.0 else ("Shortage" if difference < 0 else "Overage"),
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_expense_accounts(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve list of Expense Accounts from ERPNext Chart of Accounts."""
	with as_admin():
		company = discover_company()
		filters = {"root_type": "Expense", "is_group": 0}
		if company:
			filters["company"] = company

		accounts = frappe.get_all(
			"Account",
			filters=filters,
			fields=["name", "account_name", "account_type"],
			order_by="name asc",
		)
		return respond({
			"success": True,
			"expense_accounts": [
				{"account": a.name, "name": a.account_name, "type": a.account_type or "Expense"}
				for a in accounts
			],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def record_expense(
	expense_account: str | None = None,
	amount: float | None = None,
	payment_account: str | None = None,
	mode_of_payment: str | None = None,
	remarks: str | None = None,
	date: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Record an operational expense directly as a native ERPNext Journal Entry."""
	data = parse_payload(payload=None, kwargs=kwargs)
	exp_acc = str(expense_account or data.get("expense_account") or "").strip()
	amt = flt(amount or data.get("amount") or 0.0)
	pay_acc = str(payment_account or data.get("payment_account") or "").strip()
	mop = str(mode_of_payment or data.get("mode_of_payment") or "Cash").strip()
	user_remarks = str(remarks or data.get("remarks") or f"Operating expense: {exp_acc}").strip()
	posting_date = str(date or data.get("date") or frappe.utils.today()).strip()
	tx_id = str(data.get("client_tx_id") or "").strip()[:140]

	if not exp_acc:
		return respond({"success": False, "error": "Expense account is required."})

	if amt <= 0:
		return respond({"success": False, "error": "Expense amount must be greater than zero."})

	with as_admin():
		company = discover_company()
		if not frappe.db.exists("Account", exp_acc):
			matched = frappe.db.get_value("Account", {"account_name": exp_acc, "company": company})
			# A plain category from the quick-add sheet ("Shop Rent", "Tea & Food") gets its own expense account.
			exp_acc = matched or _expense_account_for(exp_acc, company)

		if not pay_acc:
			pay_acc = discover_payment_account(mop, company=company) or discover_cash_account(company)

		# A retried phone request (lost reply) returns the first entry instead of booking it twice.
		existing = tx_id and frappe.db.get_value("Journal Entry", {"cheque_no": tx_id, "docstatus": 1}, ["name", "total_debit"], as_dict=True)
		if existing:
			return respond({"success": True, "journal_entry": existing.name, "amount": flt(existing.total_debit), "is_duplicate": True})

		save_point = "record_expense"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.posting_date = posting_date
			je.company = company
			je.voucher_type = "Journal Entry"
			je.user_remark = user_remarks
			if tx_id:
				je.cheque_no, je.cheque_date = tx_id, posting_date
			je.append("accounts", {
				"account": exp_acc,
				"debit_in_account_currency": amt,
				"credit_in_account_currency": 0.0,
			})
			je.append("accounts", {
				"account": pay_acc,
				"debit_in_account_currency": 0.0,
				"credit_in_account_currency": amt,
			})
			je.insert(ignore_permissions=True)
			je.submit()

			return respond({
				"success": True,
				"message": f"Expense of ৳{amt:,.2f} recorded successfully.",
				"journal_entry": je.name,
				"amount": amt,
				"expense_account": exp_acc,
				"payment_account": pay_acc,
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to record expense: {str(e)}"})


# ==============================================================================
# Simple Money screen (desktop + phone): charts, accounts, bills
# ==============================================================================

def _expense_account_for(category: str, company: str) -> str:
	"""Expense account named after the category; created under Indirect Expenses the first time."""
	cat = category.strip()[:120]
	acc = frappe.db.get_value("Account", {"company": company, "account_name": cat, "root_type": "Expense", "is_group": 0})
	if acc:
		return acc
	abbr = _get_company_abbr(company)
	parent = frappe.db.get_value("Account", {"company": company, "account_name": "Indirect Expenses", "is_group": 1}) \
		or frappe.db.get_value("Account", f"Miscellaneous Expenses - {abbr}", "parent_account")
	if not parent:
		return _resolve_expense_account_from_category(cat, company, abbr)
	doc = frappe.get_doc({"doctype": "Account", "account_name": cat, "parent_account": parent, "company": company, "is_group": 0})
	doc.insert(ignore_permissions=True)
	return doc.name


def _money_account_names(company: str) -> list[str]:
	hidden = set(_hidden_accounts())
	names = frappe.get_all("Account", filters={"company": company, "is_group": 0, "account_type": ["in", ["Cash", "Bank"]]}, pluck="name")
	return [n for n in names if n not in hidden]


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_money_trends(period: str | None = None, from_date: str | None = None, to_date: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Day-by-day money in / out / running costs plus spending by category, for the Money charts.
	In/out = real movements on cash, bank and wallet accounts (transfers between them excluded);
	costs = operating expenses (not cost of goods sold)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	start, end, _, _ = resolve_date_range(
		str(period or data.get("period") or "30d"),
		str(from_date or data.get("from_date") or "") or None,
		str(to_date or data.get("to_date") or "") or None,
	)
	with as_admin():
		company = discover_company()
		accounts = tuple(_money_account_names(company)) or ("NONE",)
		flows = frappe.db.sql(
			"""
			SELECT gle.posting_date AS d, SUM(gle.debit) AS money_in, SUM(gle.credit) AS money_out
			FROM `tabGL Entry` gle
			LEFT JOIN `tabPayment Entry` pe ON gle.voucher_type = 'Payment Entry' AND pe.name = gle.voucher_no
			WHERE gle.is_cancelled = 0 AND gle.company = %s AND gle.account IN %s
			AND gle.posting_date BETWEEN %s AND %s
			AND IFNULL(pe.payment_type, '') != 'Internal Transfer'
			GROUP BY gle.posting_date
			""",
			(company, accounts, start, end),
			as_dict=True,
		)
		cost_filter = """
			FROM `tabGL Entry` gle JOIN `tabAccount` acc ON acc.name = gle.account
			WHERE gle.is_cancelled = 0 AND gle.company = %s AND acc.root_type = 'Expense'
			AND IFNULL(acc.account_type, '') NOT IN ('Cost of Goods Sold', 'Stock Adjustment', 'Round Off', 'Depreciation')
			AND gle.posting_date BETWEEN %s AND %s
		"""
		costs = frappe.db.sql(
			f"SELECT gle.posting_date AS d, SUM(gle.debit - gle.credit) AS cost {cost_filter} GROUP BY gle.posting_date",
			(company, start, end),
			as_dict=True,
		)
		categories = frappe.db.sql(
			f"""SELECT acc.account_name AS category, SUM(gle.debit - gle.credit) AS amount {cost_filter}
			GROUP BY acc.account_name HAVING amount > 0 ORDER BY amount DESC""",
			(company, start, end),
			as_dict=True,
		)

	by_day = {str(r.d): r for r in flows}
	cost_by_day = {str(r.d): flt(r.cost) for r in costs}
	days = []
	d = getdate(start)
	while d <= getdate(end):
		k = str(d)
		r = by_day.get(k)
		days.append({
			"date": k,
			"money_in": flt(r.money_in, 2) if r else 0.0,
			"money_out": flt(r.money_out, 2) if r else 0.0,
			"cost": flt(cost_by_day.get(k, 0.0), 2),
		})
		d = add_days(d, 1)
	total_cost = flt(sum(x["cost"] for x in days), 2)
	return respond({
		"success": True,
		"from_date": start,
		"to_date": end,
		"days": days,
		"categories": [{"category": c.category, "amount": flt(c.amount, 2)} for c in categories],
		"total_in": flt(sum(x["money_in"] for x in days), 2),
		"total_out": flt(sum(x["money_out"] for x in days), 2),
		"total_cost": total_cost,
		"avg_daily_cost": flt(total_cost / max(1, len(days)), 2),
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_money_account(account_name: str | None = None, kind: str | None = None, opening_balance: float | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Add a place where money is kept: a bank account, a mobile wallet (bKash, Nagad…) or a cash box.
	An opening balance is posted as owner capital so the books stay balanced."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(account_name or data.get("account_name") or "").strip()[:100]
	k = str(kind or data.get("kind") or "bank").strip().lower()
	opening = flt(opening_balance or data.get("opening_balance") or 0.0)
	if not name:
		return respond({"success": False, "error": "Give the account a name, e.g. 'Pubali Bank' or 'bKash Personal'."})
	if k not in ("bank", "wallet", "cash"):
		return respond({"success": False, "error": "Kind must be bank, wallet or cash."})
	if opening < 0:
		return respond({"success": False, "error": "Opening balance cannot be negative."})
	# The overview sorts wallets by name, so make sure a wallet's name says so.
	if k == "wallet" and not any(w in name.lower() for w in ("wallet", "bkash", "nagad", "rocket")):
		name = f"{name} Wallet"

	with as_admin():
		company = discover_company()
		abbr = _get_company_abbr(company)
		if frappe.db.exists("Account", {"company": company, "account_name": name}):
			return respond({"success": False, "error": f"'{name}' already exists."})
		acc_type = "Cash" if k == "cash" else "Bank"
		group = "Cash In Hand" if k == "cash" else "Bank Accounts"
		parent = frappe.db.get_value("Account", {"company": company, "account_name": group, "is_group": 1}) \
			or frappe.db.get_value("Account", {"company": company, "account_type": acc_type, "is_group": 1})
		if not parent:
			return respond({"success": False, "error": f"No '{group}' group in the chart of accounts."})
		save_point = "create_money_account"
		frappe.db.savepoint(save_point)
		try:
			acc = frappe.get_doc({
				"doctype": "Account", "account_name": name, "parent_account": parent,
				"company": company, "account_type": acc_type, "is_group": 0,
			}).insert(ignore_permissions=True)
			if opening > 0:
				je = frappe.new_doc("Journal Entry")
				je.posting_date = nowdate()
				je.company = company
				je.user_remark = f"Opening balance of {name}"
				je.append("accounts", {"account": acc.name, "debit_in_account_currency": opening})
				je.append("accounts", {"account": f"Capital Stock - {abbr}", "credit_in_account_currency": opening})
				je.insert(ignore_permissions=True)
				je.submit()
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Could not add the account: {e}"})
		return respond({"success": True, "account": acc.name, "message": f"Added {name}."})


_FREQ_DAYS = {"Weekly": 7}
_FREQ_MONTHS = {"Monthly": 1, "Quarterly": 3, "Annual": 12}


def _next_due(ob: Any) -> Any:
	from frappe.utils import add_months

	due = getdate(ob.next_due_date or nowdate())
	return add_days(due, _FREQ_DAYS[ob.frequency]) if ob.frequency in _FREQ_DAYS else add_months(due, _FREQ_MONTHS.get(ob.frequency, 1))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_recurring_obligation(obligation: str | None = None, action: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Change a bill. action: edit (title, amount, frequency, next_due_date, payment_account, obligation_type),
	skip (move to the next date without paying), pause, resume, delete."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(obligation or data.get("obligation") or "").strip()
	act = str(action or data.get("action") or "edit").strip()
	with as_admin():
		if not name or not frappe.db.exists("Tillpost Recurring Obligation", name):
			return respond({"success": False, "error": "Bill not found."})
		if act == "delete":
			frappe.delete_doc("Tillpost Recurring Obligation", name, ignore_permissions=True)
			frappe.db.commit()
			return respond({"success": True, "message": "Bill deleted."})
		ob = frappe.get_doc("Tillpost Recurring Obligation", name)
		if act == "skip":
			ob.next_due_date = _next_due(ob)
		elif act in ("pause", "resume"):
			ob.is_active = 1 if act == "resume" else 0
		elif act == "edit":
			for f in ("title", "obligation_type", "frequency", "next_due_date", "payment_account"):
				if f in data:
					ob.set(f, data.get(f) or None)
			if "amount" in data:
				if flt(data.get("amount")) <= 0:
					return respond({"success": False, "error": "Amount must be greater than zero."})
				ob.amount = flt(data.get("amount"))
			if ob.next_due_date:
				ob.day_of_month = getdate(ob.next_due_date).day
		else:
			return respond({"success": False, "error": f"Unknown action: {act}"})
		ob.save(ignore_permissions=True)
		frappe.db.commit()
		return respond({"success": True, "next_due_date": str(ob.next_due_date or ""), "is_active": ob.is_active})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def pay_recurring_obligation(obligation: str | None = None, due_date: str | None = None, payment_account: str | None = None, amount: float | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Pay a bill (rent, electricity, salary…): post the expense and move the bill to its next due date.
	due_date must be the date the screen showed, so a double tap cannot pay next month's bill too."""
	from frappe.utils import add_months

	data = parse_payload(payload=None, kwargs=kwargs)
	ob_name = str(obligation or data.get("obligation") or "").strip()
	seen_due = str(due_date or data.get("due_date") or "").strip()
	with as_admin():
		if not ob_name or not frappe.db.exists("Tillpost Recurring Obligation", ob_name):
			return respond({"success": False, "error": "Bill not found."})
		ob = frappe.get_doc("Tillpost Recurring Obligation", ob_name)
		if seen_due and str(ob.next_due_date) != seen_due:
			return respond({"success": False, "error": "This bill was already paid (refresh to see the next due date)."})
		company = discover_company()
		amt = flt(amount or data.get("amount") or ob.amount)
		pay_acc = str(payment_account or data.get("payment_account") or ob.payment_account or "").strip() or discover_cash_account(company)
		exp_acc = ob.expense_account or _expense_account_for(ob.title, company)
		if amt <= 0:
			return respond({"success": False, "error": "Amount must be greater than zero."})
		save_point = "pay_obligation"
		frappe.db.savepoint(save_point)
		try:
			je = frappe.new_doc("Journal Entry")
			je.posting_date = nowdate()
			je.company = company
			je.user_remark = f"Bill paid: {ob.title} (due {ob.next_due_date})"
			je.append("accounts", {"account": exp_acc, "debit_in_account_currency": amt})
			je.append("accounts", {"account": pay_acc, "credit_in_account_currency": amt})
			je.insert(ignore_permissions=True)
			je.submit()
			ob.next_due_date = _next_due(ob)
			ob.last_processed_date = nowdate()
			ob.last_voucher = je.name
			if not ob.expense_account:
				ob.expense_account = exp_acc
			ob.save(ignore_permissions=True)
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Could not pay the bill: {e}"})
		return respond({"success": True, "journal_entry": je.name, "next_due_date": str(ob.next_due_date),
			"message": f"Paid ৳{amt:,.0f} for {ob.title}."})


# ==============================================================================
# Accounts book: account details, loans and dues (Money → Accounts)
# ==============================================================================

_DETAIL_FIELDS = ("bank_name", "branch", "account_number", "holder_name", "account_type", "notes")
_LOAN_FIELDS = ("loan_title", "lender", "loan_type", "interest_rate_pct", "tenure_months", "monthly_emi", "disbursement_date", "next_due_date", "notes")


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_accounts_book(**kwargs: Any) -> dict[str, Any]:
	"""Everything the Accounts tab shows besides balances: each account's bank details, active loans, and dues by party."""
	with as_admin():
		details = {d.account: d for d in frappe.get_all("Tillpost Account Details", fields=["account", *_DETAIL_FIELDS])}
		loans = frappe.get_all(
			"Tillpost Loan Record",
			filters={"status": "Active"},
			fields=["name", *_LOAN_FIELDS, "principal_amount", "outstanding_balance", "total_principal_paid", "total_interest_paid", "loan_account"],
			order_by="next_due_date asc",
		)

		def dues(doctype: str, party: str) -> list[dict[str, Any]]:
			return frappe.db.sql(
				f"""select {party} as party, sum(outstanding_amount) as amount, count(*) as memos, min(due_date) as oldest_due
				from `tab{doctype}` where docstatus = 1 and outstanding_amount > 0.005
				group by {party} order by amount desc""",
				as_dict=True,
			)

		return respond({
			"success": True,
			"details": details,
			"loans": loans,
			"dues": {"suppliers": dues("Purchase Invoice", "supplier"), "customers": dues("Sales Invoice", "customer")},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_account_details(account: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Bank name, branch, account / wallet number, holder and notes for one money account."""
	data = parse_payload(payload=None, kwargs=kwargs)
	acc = str(account or data.get("account") or "").strip()
	with as_admin():
		if acc not in _money_account_names(discover_company()):
			return respond({"success": False, "error": "Pick one of your cash, bank or wallet accounts."})
		doc = frappe.get_doc("Tillpost Account Details", acc) if frappe.db.exists("Tillpost Account Details", acc) \
			else frappe.new_doc("Tillpost Account Details")
		doc.account = acc
		for f in _DETAIL_FIELDS:
			if f in data:
				doc.set(f, str(data.get(f) or "").strip()[:140 if f != "notes" else 1000])
		doc.save(ignore_permissions=True)
		frappe.db.commit()
		return respond({"success": True, "message": "Details saved."})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_loan(name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Add a loan (or edit its details). A new loan gets its own liability account and an opening entry:
	money received into an account today (received_into), or, for a loan taken earlier, the amount still owed
	posted against owner capital. Amounts of an existing loan change only through installments."""
	data = parse_payload(payload=None, kwargs=kwargs)
	loan_id = str(name or data.get("name") or "").strip()
	with as_admin():
		if loan_id:
			if not frappe.db.exists("Tillpost Loan Record", loan_id):
				return respond({"success": False, "error": "Loan not found."})
			doc = frappe.get_doc("Tillpost Loan Record", loan_id)
			for f in _LOAN_FIELDS:
				if f in data:
					doc.set(f, data.get(f) or None)
			doc.save(ignore_permissions=True)
			frappe.db.commit()
			return respond({"success": True, "loan": doc.name, "message": "Loan updated."})

		title = str(data.get("loan_title") or "").strip()[:100]
		lender = str(data.get("lender") or "").strip()[:140]
		principal = flt(data.get("principal_amount"))
		owed = flt(data.get("outstanding_balance") or principal)
		received_into = str(data.get("received_into") or "").strip()
		if not title or not lender:
			return respond({"success": False, "error": "Give the loan a name and the lender."})
		if principal <= 0 or owed <= 0 or owed > principal * 3:
			return respond({"success": False, "error": "Enter the loan amount and how much is still owed."})
		company = discover_company()
		abbr = _get_company_abbr(company)
		if received_into and received_into not in _money_account_names(company):
			return respond({"success": False, "error": "Pick the account the loan money came into."})
		parent = frappe.db.get_value("Account", {"company": company, "account_name": "Loans (Liabilities)", "is_group": 1}) \
			or frappe.db.get_value("Account", f"Unsecured Loans - {abbr}", "parent_account")
		acc_name = title if "loan" in title.lower() else f"{title} Loan"
		if frappe.db.exists("Account", {"company": company, "account_name": acc_name}):
			return respond({"success": False, "error": f"A loan called '{acc_name}' already exists."})

		save_point = "save_loan"
		frappe.db.savepoint(save_point)
		try:
			acc = frappe.get_doc({
				"doctype": "Account", "account_name": acc_name, "parent_account": parent,
				"company": company, "is_group": 0, "root_type": "Liability",
			}).insert(ignore_permissions=True)
			je = frappe.new_doc("Journal Entry")
			je.posting_date = nowdate()
			je.company = company
			je.user_remark = f"Loan from {lender}: {title}" + ("" if received_into else " (still owed at start)")
			je.append("accounts", {"account": acc.name, "credit_in_account_currency": owed})
			je.append("accounts", {"account": received_into or f"Capital Stock - {abbr}", "debit_in_account_currency": owed})
			je.insert(ignore_permissions=True)
			je.submit()
			doc = frappe.new_doc("Tillpost Loan Record")
			for f in _LOAN_FIELDS:
				doc.set(f, data.get(f) or None)
			doc.loan_title, doc.lender = title, lender
			doc.loan_type = data.get("loan_type") or "Bank Loan"
			doc.principal_amount = principal
			doc.outstanding_balance = owed
			doc.total_principal_paid = flt(principal - owed, 2) if owed < principal else 0
			doc.status = "Active"
			doc.loan_account = acc.name
			doc.disbursement_account = received_into or None
			doc.insert(ignore_permissions=True)
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Could not add the loan: {e}"})
		return respond({"success": True, "loan": doc.name, "message": f"Added {title}."})


# ==============================================================================
# Fix a mistake + shortcuts (phone Money)
# ==============================================================================

_UNDOABLE = ("Journal Entry", "Payment Entry")


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_money_entry(voucher_type: str | None = None, voucher_no: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Undo a money entry typed by mistake (expense, income, transfer, owner money, collection, supplier payment).
	The entry is cancelled, not erased, so the books keep the trail. Sales and purchases are refused. A bill payment
	or loan installment is undone too: the bill goes back to its due date, the loan gets its balance back."""
	data = parse_payload(payload=None, kwargs=kwargs)
	vt = str(voucher_type or data.get("voucher_type") or "").strip()
	vn = str(voucher_no or data.get("voucher_no") or "").strip()
	if vt not in _UNDOABLE:
		return respond({"success": False, "error": "Sales and purchases are undone with a return, not here."})
	with as_admin():
		if not vn or not frappe.db.exists(vt, vn):
			return respond({"success": False, "error": "Entry not found."})
		doc = frappe.get_doc(vt, vn)
		if doc.docstatus != 1:
			return respond({"success": False, "error": "This entry is already removed."})
		if vt == "Journal Entry" and str(doc.get("cheque_no") or "").startswith(_HK_PREFIX):
			return respond({"success": False, "error": "This is a halkhata day: change or remove it in Finance ⋮ → Halkhata."})
		remark = str(doc.get("user_remark") or doc.get("remarks") or "")
		bill = loan = None
		if vt == "Journal Entry" and remark.startswith("Bill paid"):
			bill = frappe.db.get_value("Tillpost Recurring Obligation", {"last_voucher": vn}, "name")
			if not bill:
				return respond({"success": False, "error": "Only the latest payment of a bill can be undone."})
		elif vt == "Journal Entry":
			loans = {r.loan_account: r.name for r in frappe.get_all("Tillpost Loan Record", fields=["name", "loan_account"])}
			hit = [r for r in doc.accounts if r.account in loans]
			if hit and not remark.startswith("Loan EMI"):
				return respond({"success": False, "error": "A loan's starting entry can't be removed; edit the loan instead."})
			if hit:
				later = frappe.db.sql(
					"""select 1 from `tabGL Entry` where account = %s and is_cancelled = 0 and debit > 0 and voucher_no != %s
					and (posting_date > %s or (posting_date = %s and creation > %s)) limit 1""",
					(hit[0].account, vn, doc.posting_date, doc.posting_date, doc.creation),
				)
				if later:
					return respond({"success": False, "error": "Only the latest installment of a loan can be undone."})
				loan = (loans[hit[0].account], flt(hit[0].debit_in_account_currency))
		try:
			if bill:
				due = remark.rsplit("(due ", 1)[-1].rstrip(")") if "(due " in remark else None
				frappe.db.set_value("Tillpost Recurring Obligation", bill, {"next_due_date": due or nowdate(), "last_voucher": None})
			if loan:
				from frappe.utils import add_months

				ld = frappe.get_doc("Tillpost Loan Record", loan[0])
				interest = sum(flt(r.debit_in_account_currency) for r in doc.accounts if r.account not in (ld.loan_account,) and flt(r.debit_in_account_currency) > 0)
				ld.outstanding_balance = flt(ld.outstanding_balance + loan[1], 2)
				ld.total_principal_paid = max(0.0, flt(ld.total_principal_paid - loan[1], 2))
				ld.total_interest_paid = max(0.0, flt(ld.total_interest_paid - interest, 2))
				if ld.status == "Paid Off":
					ld.status = "Active"
				elif ld.next_due_date:
					ld.next_due_date = add_months(ld.next_due_date, -1)
				ld.save(ignore_permissions=True)
			doc.cancel()
			frappe.db.commit()
		except Exception as e:
			frappe.db.rollback()
			return respond({"success": False, "error": f"Could not remove it: {e}"})
	return respond({"success": True, "message": "Removed."})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def close_money_account(account: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Close a bank, wallet or cash box that is no longer used. Only at ৳0 (so no money vanishes from the books),
	and not one the counter takes payments into. Closed = disabled: hidden from Money, history kept."""
	data = parse_payload(payload=None, kwargs=kwargs)
	acc = str(account or data.get("account") or "").strip()
	with as_admin():
		row = frappe.db.get_value("Account", acc, ["account_type", "is_group", "disabled", "account_name"], as_dict=True) if acc else None
		if not row or row.is_group or row.account_type not in ("Cash", "Bank"):
			return respond({"success": False, "error": "Account not found."})
		if row.disabled:
			return respond({"success": False, "error": "This account is already closed."})
		bal = flt(_get_account_balance(acc), 2)
		if abs(bal) >= 0.01:
			return respond({"success": False, "error": f"{row.account_name} still has ৳{bal:,.0f}. Move it to another account first, then close it."})
		if frappe.db.exists("Mode of Payment Account", {"default_account": acc}):
			return respond({"success": False, "error": f"The counter takes payments into {row.account_name}, so it can't be closed."})
		frappe.db.set_value("Account", acc, "disabled", 1)
		# Bills that were paid from it ask for an account next time instead of failing.
		frappe.db.set_value("Tillpost Recurring Obligation", {"payment_account": acc}, "payment_account", None)
		frappe.db.commit()
	return respond({"success": True, "message": f"Closed {row.account_name}."})


_HIDDEN_KEY = "tillpost_hidden_accounts"


def _hidden_accounts() -> list[str]:
	try:
		v = json.loads(frappe.db.get_default(_HIDDEN_KEY) or "[]")
	except ValueError:
		return []
	return v if isinstance(v, list) else []


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_account_hidden(account: str | None = None, hidden: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Hide an account that isn't the shop's spending money (kept for someone, not in use) or bring it back.
	Its balance and history stay; it is just left out of Money's totals and pickers."""
	data = parse_payload(payload=None, kwargs=kwargs)
	acc = str(account or data.get("account") or "").strip()
	hide = cint(hidden if hidden is not None else data.get("hidden"))
	with as_admin():
		row = frappe.db.get_value("Account", acc, ["account_type", "is_group", "account_name"], as_dict=True) if acc else None
		if not row or row.is_group or row.account_type not in ("Cash", "Bank"):
			return respond({"success": False, "error": "Account not found."})
		if hide and frappe.db.exists("Mode of Payment Account", {"default_account": acc}):
			return respond({"success": False, "error": f"The counter takes payments into {row.account_name}, so it can't be hidden."})
		current = [a for a in _hidden_accounts() if a != acc]
		frappe.db.set_default(_HIDDEN_KEY, json.dumps(current + ([acc] if hide else [])))
		frappe.db.commit()
	return respond({"success": True, "hidden": bool(hide), "message": f"{'Hid' if hide else 'Showing'} {row.account_name}."})


_SHORTCUTS_KEY = "tillpost_money_shortcuts"


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_money_shortcuts(**kwargs: Any) -> dict[str, Any]:
	"""Saved one-tap entries (e.g. "Tea ৳50 from Cash"), shared by everyone who uses Money."""
	with as_admin():
		raw = frappe.db.get_default(_SHORTCUTS_KEY)
	try:
		items = json.loads(raw) if raw else []
	except ValueError:
		items = []
	return respond({"success": True, "shortcuts": items if isinstance(items, list) else []})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_money_shortcuts(shortcuts: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Replace the shortcut list. Each: {name, type, category, amount, account}; at most 24."""
	data = parse_payload(payload=None, kwargs=kwargs)
	items = shortcuts if shortcuts is not None else data.get("shortcuts")
	if isinstance(items, str):
		items = json.loads(items or "[]")
	if not isinstance(items, list):
		return respond({"success": False, "error": "Shortcuts must be a list."})
	keep = ("name", "type", "category", "amount", "account")
	clean = [{k: s.get(k) for k in keep} for s in items[:24] if isinstance(s, dict) and str(s.get("name") or "").strip()]
	with as_admin():
		frappe.db.set_default(_SHORTCUTS_KEY, json.dumps(clean, ensure_ascii=False))
		frappe.db.commit()
	return respond({"success": True, "shortcuts": clean})


# ==============================================================================
# Halkhata: the paper book's daily totals (25 Feb → POS start), kept as INFORMATION ONLY.
# The old money can't be traced (two shops shared one cash, loan money went in), so the book never touches
# Finance's cash: each day is an old-sales record (Tillpost Historical Sale, source "Halkhata") that Reports
# already read. Opening cash and expenses ride in its notes; the "money gone" check is worked out on reading.
# ==============================================================================

_HK_PREFIX = "HALKHATA-"  # journal entries of the first version; patches/halkhata_out_of_cash moved them out of cash
_HK_SOURCE = "Halkhata"


def _hk_days(company: str) -> list[dict[str, Any]]:
	"""Every halkhata day, oldest first: opening (as written), sold, expenses, closing, and the gap to the day before."""
	recs = frappe.get_all(
		"Tillpost Historical Sale",
		filters={"source": _HK_SOURCE, "company": company},
		fields=["name", "sales_date", "total_sales", "notes"],
		order_by="sales_date asc",
	)
	days, closing = [], 0.0
	for r in recs:
		try:
			extra = json.loads(r.notes or "{}")
		except ValueError:
			extra = {}
		opening, sold, expenses = flt(extra.get("opening")), flt(r.total_sales), flt(extra.get("expenses"))
		gap = opening - closing  # the first day's "gap" is just its opening cash
		closing = opening + sold - expenses
		days.append({"date": str(r.sales_date), "record": r.name, "opening": opening, "sold": sold,
			"expenses": expenses, "closing": closing, "gap": gap})
	return days


def _hk_result(company: str) -> dict[str, Any]:
	days = _hk_days(company)
	gaps = [d["gap"] for d in days[1:]]
	return {
		"success": True,
		"days": days,
		"totals": {
			"sold": sum(d["sold"] for d in days),
			"expenses": sum(d["expenses"] for d in days),
			"money_gone": -sum(g for g in gaps if g < 0),
			"money_added": sum(g for g in gaps if g > 0),
		},
	}


def hk_store_day(company: str, date: str, opening: float, sold: float, expenses: float) -> None:
	"""Create or replace one halkhata day (also used by the patch that moved the first version's days)."""
	name = frappe.db.get_value("Tillpost Historical Sale", {"source": _HK_SOURCE, "company": company, "sales_date": date})
	doc = frappe.get_doc("Tillpost Historical Sale", name) if name else frappe.new_doc("Tillpost Historical Sale")
	doc.update({
		"sales_date": date, "total_sales": sold, "cash_sales": sold, "company": company, "source": _HK_SOURCE,
		"notes": json.dumps({"opening": opening, "expenses": expenses}),
	})
	doc.flags.ignore_mandatory = True  # a day with nothing sold is still a day
	doc.save(ignore_permissions=True)


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_halkhata_days(**kwargs: Any) -> dict[str, Any]:
	with as_admin():
		return respond(_hk_result(discover_company()))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_halkhata_day(date: str | None = None, opening: float | None = None, sold: float | None = None, expenses: float | None = None, **kwargs: Any) -> dict[str, Any]:
	"""One halkhata page: opening cash, total sold, total expenses. Saving a day again replaces it."""
	data = parse_payload(payload=None, kwargs=kwargs)
	day = str(date or data.get("date") or "").strip()
	vals = {k: flt(v if v is not None else data.get(k)) for k, v in (("opening", opening), ("sold", sold), ("expenses", expenses))}
	try:
		day = str(getdate(day))
	except Exception:
		return respond({"success": False, "error": "Pick the halkhata date."})
	if getdate(day) > getdate(nowdate()):
		return respond({"success": False, "error": "That date is in the future."})
	if any(v < 0 for v in vals.values()):
		return respond({"success": False, "error": "Amounts cannot be negative."})
	with as_admin():
		company = discover_company()
		hk_store_day(company, day, vals["opening"], vals["sold"], vals["expenses"])
		frappe.db.commit()
		return respond(_hk_result(company))


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_halkhata_day(date: str | None = None, **kwargs: Any) -> dict[str, Any]:
	data = parse_payload(payload=None, kwargs=kwargs)
	day = str(date or data.get("date") or "").strip()
	with as_admin():
		company = discover_company()
		try:
			day = str(getdate(day))
		except Exception:
			return respond({"success": False, "error": "Pick the halkhata date."})
		name = frappe.db.get_value("Tillpost Historical Sale", {"source": _HK_SOURCE, "company": company, "sales_date": day})
		if name:
			frappe.delete_doc("Tillpost Historical Sale", name, ignore_permissions=True)
			frappe.db.commit()
		return respond(_hk_result(company))

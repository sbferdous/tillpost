# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Tillpost Customer Management & Points-Based Loyalty Module.

Pure native ERPNext v16 engine integration:
- Customer Directory & Master Profiles (reusing native Customer DocType)
- Points-based Loyalty Program with auditable transaction ledger (Loyalty Point Entry)
- Proportional point earnings based on collected payments, zero points on unpaid debt
- Server-side redemption validation with configurable limits (min points, max % of bill)
- Cancellation and return reversals with reward restoration
- Customer Dues (Halkhata) visibility directly from Accounts Receivable
- Dynamic customer classification (New, Regular, VIP, Inactive)
- Apparel preferences (categories, sizes, colours, brands, fabrics, notes)
- Zero external/cloud dependencies.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime
from typing import Any

import frappe
from frappe.utils import add_days, add_months, cint, flt, getdate, nowdate, today

from tillpost.api.auth import is_master_authorized
from tillpost.api.utils import as_admin, parse_payload, respond


DEFAULT_CUSTOMER_SETTINGS = {
	"loyalty_enabled": True,
	"earn_rate_spend": 100.0,  # ৳100 spent
	"earn_points": 1.0,  # 1 point earned per ৳100
	"redemption_conversion_rate": 0.5,  # 100 points = ৳50 discount (1 point = ৳0.50)
	"min_redemption_points": 100,
	"max_redemption_percentage": 50.0,  # Max 50% of invoice total
	"expiry_duration_months": 12,  # 12 months (365 days)
	"never_expire": False,
	"vip_spending_threshold": 15000.0,
	"vip_visits_threshold": 10,
	"regular_visits_threshold": 3,
	"inactivity_days": 90,
}

LOYALTY_PROGRAM_NAME = "Tillpost Rewards"


# =============================================================================
# INFRASTRUCTURE & SETTINGS
# =============================================================================

def ensure_customer_and_loyalty_infrastructure() -> None:
	"""Ensure custom fields, loyalty program, and default settings exist in ERPNext."""
	# 1. Custom fields on Loyalty Point Entry
	if frappe.db.table_exists("Loyalty Point Entry"):
		from frappe.custom.doctype.custom_field.custom_field import create_custom_field

		if not frappe.db.has_column("Loyalty Point Entry", "transaction_type"):
			create_custom_field(
				"Loyalty Point Entry",
				{
					"fieldname": "transaction_type",
					"label": "Transaction Type",
					"fieldtype": "Select",
					"options": "Purchase Reward\nRedemption\nReturn Reversal\nCancellation Reversal\nExpiration\nManual Adjustment\nReward Restoration",
					"insert_after": "customer",
					"in_list_view": 1,
					"in_standard_filter": 1,
				},
				ignore_validate=True,
			)
		if not frappe.db.has_column("Loyalty Point Entry", "notes"):
			create_custom_field(
				"Loyalty Point Entry",
				{
					"fieldname": "notes",
					"label": "Notes / Reason",
					"fieldtype": "Data",
					"insert_after": "discretionary_reason",
				},
				ignore_validate=True,
			)

	# 2. Custom fields on Customer
	if frappe.db.table_exists("Customer"):
		from frappe.custom.doctype.custom_field.custom_field import create_custom_field

		if not frappe.db.has_column("Customer", "clothing_preferences"):
			create_custom_field(
				"Customer",
				{
					"fieldname": "clothing_preferences",
					"label": "Clothing Preferences",
					"fieldtype": "Code",
					"options": "JSON",
					"hidden": 1,
				},
				ignore_validate=True,
			)
		if not frappe.db.has_column("Customer", "customer_address"):
			create_custom_field(
				"Customer",
				{
					"fieldname": "customer_address",
					"label": "Customer Address",
					"fieldtype": "Small Text",
					"insert_after": "customer_details",
				},
				ignore_validate=True,
			)

	# 3. Ensure native Loyalty Program exists
	if not frappe.db.exists("Loyalty Program", LOYALTY_PROGRAM_NAME):
		# Discover company & accounts
		company = frappe.db.get_single_value("Global Defaults", "default_company") or "Demo Shop"
		expense_acc = (
			frappe.db.get_value("Account", {"company": company, "account_name": ["like", "%Marketing%"]}, "name")
			or frappe.db.get_value("Account", {"company": company, "account_name": ["like", "%Sales Expenses%"]}, "name")
			or frappe.db.get_value("Account", {"company": company, "root_type": "Expense", "is_group": 0}, "name")
		)
		cost_center = frappe.db.get_value("Cost Center", {"company": company, "is_group": 0}, "name") or "Main - DS"

		lp_doc = frappe.get_doc({
			"doctype": "Loyalty Program",
			"loyalty_program_name": LOYALTY_PROGRAM_NAME,
			"loyalty_program_type": "Single Tier Program",
			"from_date": "2026-01-01",
			"auto_opt_in": 1,
			"conversion_factor": DEFAULT_CUSTOMER_SETTINGS["redemption_conversion_rate"],
			"expiry_duration": 365,
			"company": company,
			"cost_center": cost_center,
			"expense_account": expense_acc,
			"collection_rules": [{
				"tier_name": "Member",
				"min_spent": 0.0,
				"collection_factor": DEFAULT_CUSTOMER_SETTINGS["earn_rate_spend"],
			}],
		})
		lp_doc.insert(ignore_permissions=True)
		frappe.db.commit()


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customer_settings(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve active Customer and Loyalty settings."""
	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		raw = frappe.db.get_default("tillpost_customer_settings")
		settings = dict(DEFAULT_CUSTOMER_SETTINGS)
		if raw:
			try:
				parsed = json.loads(raw) if isinstance(raw, str) else raw
				if isinstance(parsed, dict):
					settings.update(parsed)
			except Exception:
				pass

		return respond({"success": True, "settings": settings})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_customer_settings(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Save Customer and Loyalty settings and synchronize native Loyalty Program."""
	data = parse_payload(payload=payload, kwargs=kwargs)
	settings_input = data.get("settings") or data

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		current = get_customer_settings().get("settings", dict(DEFAULT_CUSTOMER_SETTINGS))

		# Update allowed keys
		for key in DEFAULT_CUSTOMER_SETTINGS:
			if key in settings_input:
				val = settings_input[key]
				if isinstance(DEFAULT_CUSTOMER_SETTINGS[key], bool):
					current[key] = bool(val)
				elif isinstance(DEFAULT_CUSTOMER_SETTINGS[key], int):
					current[key] = cint(val)
				elif isinstance(DEFAULT_CUSTOMER_SETTINGS[key], float):
					current[key] = flt(val)
				else:
					current[key] = val

		frappe.db.set_default("tillpost_customer_settings", json.dumps(current))

		# Synchronize native Loyalty Program
		if frappe.db.exists("Loyalty Program", LOYALTY_PROGRAM_NAME):
			lp = frappe.get_doc("Loyalty Program", LOYALTY_PROGRAM_NAME)
			lp.conversion_factor = flt(current.get("redemption_conversion_rate", 0.5))
			lp.expiry_duration = cint(current.get("expiry_duration_months", 12)) * 30
			if lp.collection_rules:
				lp.collection_rules[0].collection_factor = flt(current.get("earn_rate_spend", 100.0))
			lp.save(ignore_permissions=True)

		frappe.db.commit()
		return respond({
			"success": True,
			"message": "Customer & Loyalty settings saved successfully.",
			"settings": current,
		})


# =============================================================================
# STATS & CLASSIFICATION LOGIC
# =============================================================================

def compute_customer_classification(
	total_spent: float,
	invoice_count: int,
	last_purchase_date: str | None,
	creation_date: str | None,
	settings: dict[str, Any],
) -> str:
	"""Compute dynamic customer classification (New, Regular, VIP, Inactive)."""
	vip_spend = flt(settings.get("vip_spending_threshold", 15000.0))
	vip_visits = cint(settings.get("vip_visits_threshold", 10))
	reg_visits = cint(settings.get("regular_visits_threshold", 3))
	inact_days = cint(settings.get("inactivity_days", 90))

	today_dt = getdate(today())

	# Inactivity check
	if last_purchase_date:
		last_dt = getdate(last_purchase_date)
		days_inactive = (today_dt - last_dt).days
		if days_inactive > inact_days:
			return "Inactive"

	# VIP check
	if total_spent >= vip_spend or invoice_count >= vip_visits:
		return "VIP"

	# Regular check
	if invoice_count >= reg_visits:
		return "Regular"

	# New customer
	return "New"


def get_customer_points_balance(customer_id: str, as_of_date: str | None = None) -> dict[str, Any]:
	"""Calculate active unexpired loyalty points balance strictly from Loyalty Point Entry."""
	if not customer_id:
		return {"available_points": 0, "total_earned": 0, "total_redeemed": 0, "next_expiry": None}

	ref_date = as_of_date or today()
	ensure_customer_and_loyalty_infrastructure()

	settings = get_customer_settings().get("settings", {})
	never_expire = bool(settings.get("never_expire", False))

	# Sum points
	if never_expire:
		sql = """
			SELECT 
				COALESCE(SUM(loyalty_points), 0) as balance,
				COALESCE(SUM(CASE WHEN loyalty_points > 0 THEN loyalty_points ELSE 0 END), 0) as total_earned,
				COALESCE(SUM(CASE WHEN loyalty_points < 0 AND transaction_type = 'Redemption' THEN ABS(loyalty_points) ELSE 0 END), 0) as total_redeemed
			FROM `tabLoyalty Point Entry`
			WHERE customer = %s
		"""
		row = frappe.db.sql(sql, (customer_id,), as_dict=True)
	else:
		sql = """
			SELECT 
				COALESCE(SUM(loyalty_points), 0) as balance,
				COALESCE(SUM(CASE WHEN loyalty_points > 0 THEN loyalty_points ELSE 0 END), 0) as total_earned,
				COALESCE(SUM(CASE WHEN loyalty_points < 0 AND transaction_type = 'Redemption' THEN ABS(loyalty_points) ELSE 0 END), 0) as total_redeemed
			FROM `tabLoyalty Point Entry`
			WHERE customer = %s AND (expiry_date IS NULL OR expiry_date >= %s)
		"""
		row = frappe.db.sql(sql, (customer_id, ref_date), as_dict=True)

	res_dict = row[0] if row else {"balance": 0, "total_earned": 0, "total_redeemed": 0}
	available_points = max(0, cint(res_dict.get("balance", 0)))

	# Find next expiring points batch
	next_exp = None
	if not never_expire:
		exp_row = frappe.db.sql(
			"""
			SELECT loyalty_points, expiry_date 
			FROM `tabLoyalty Point Entry`
			WHERE customer = %s AND loyalty_points > 0 AND expiry_date IS NOT NULL AND expiry_date >= %s
			ORDER BY expiry_date ASC LIMIT 1
			""",
			(customer_id, ref_date),
			as_dict=True,
		)
		if exp_row:
			next_exp = {
				"points": cint(exp_row[0].loyalty_points),
				"expiry_date": str(exp_row[0].expiry_date),
			}

	conv_rate = flt(settings.get("redemption_conversion_rate", 0.5))
	return {
		"available_points": available_points,
		"points_value": flt(available_points * conv_rate, 2),
		"total_earned": cint(res_dict.get("total_earned", 0)),
		"total_redeemed": cint(res_dict.get("total_redeemed", 0)),
		"next_expiry": next_exp,
	}


# =============================================================================
# CUSTOMER DIRECTORY & PROFILES
# =============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customers_directory(
	search: str | None = None,
	status: str = "active",
	classification: str | None = None,
	sort_by: str = "recent",
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Searchable, paginated Customer directory with real-time statistics and classifications."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_status = str(status or data.get("status") or "active").lower().strip()
	q_class = str(classification or data.get("classification") or "").strip()
	q_sort = str(sort_by or data.get("sort_by") or "recent").lower().strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		settings = get_customer_settings().get("settings", {})

		filters: dict[str, Any] = {}
		if q_status == "active":
			filters["disabled"] = 0
		elif q_status == "archived":
			filters["disabled"] = 1

		or_filters = None
		if q_search:
			or_filters = [
				["Customer", "name", "like", f"%{q_search}%"],
				["Customer", "customer_name", "like", f"%{q_search}%"],
				["Customer", "mobile_no", "like", f"%{q_search}%"],
				["Customer", "email_id", "like", f"%{q_search}%"],
			]

		raw_customers = frappe.get_all(
			"Customer",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"customer_name",
				"customer_group",
				"mobile_no",
				"email_id",
				"disabled",
				"customer_details",
				"customer_address",
				"clothing_preferences",
				"creation",
			],
			order_by="creation desc",
		)

		if not raw_customers:
			return respond({
				"success": True,
				"customers": [],
				"total_count": 0,
				"active_count": frappe.db.count("Customer", {"disabled": 0}),
				"archived_count": frappe.db.count("Customer", {"disabled": 1}),
				"page": p,
				"page_length": pl,
			})

		cust_ids = [c.name for c in raw_customers]

		# 1. Batch aggregate sales statistics from tabSales Invoice
		sales_agg: dict[str, dict[str, Any]] = {}
		invoices = frappe.get_all(
			"Sales Invoice",
			filters={"customer": ["in", cust_ids], "docstatus": 1},
			fields=["customer", "grand_total", "outstanding_amount", "posting_date", "is_return"],
			order_by="posting_date desc",
		)
		for inv in invoices:
			cid = inv.customer
			entry = sales_agg.setdefault(
				cid,
				{
					"total_spent": 0.0,
					"outstanding_dues": 0.0,
					"invoice_count": 0,
					"last_purchase_date": None,
				},
			)
			if not inv.is_return:
				entry["total_spent"] += flt(inv.grand_total)
				entry["invoice_count"] += 1
				if not entry["last_purchase_date"]:
					entry["last_purchase_date"] = str(inv.posting_date)
			else:
				# Return reduces lifetime spending
				entry["total_spent"] -= abs(flt(inv.grand_total))
			entry["outstanding_dues"] += flt(inv.outstanding_amount)

		# 2. Batch calculate loyalty points balances from tabLoyalty Point Entry
		never_expire = bool(settings.get("never_expire", False))
		ref_date = today()
		if never_expire:
			l_rows = frappe.db.sql(
				"""
				SELECT customer, COALESCE(SUM(loyalty_points), 0) as balance
				FROM `tabLoyalty Point Entry`
				WHERE customer IN %s
				GROUP BY customer
				""",
				(tuple(cust_ids),),
				as_dict=True,
			)
		else:
			l_rows = frappe.db.sql(
				"""
				SELECT customer, COALESCE(SUM(loyalty_points), 0) as balance
				FROM `tabLoyalty Point Entry`
				WHERE customer IN %s AND (expiry_date IS NULL OR expiry_date >= %s)
				GROUP BY customer
				""",
				(tuple(cust_ids), ref_date),
				as_dict=True,
			)
		points_map = {r.customer: max(0, cint(r.balance)) for r in l_rows}

		conv_rate = flt(settings.get("redemption_conversion_rate", 0.5))

		# Build full processed list
		processed: list[dict[str, Any]] = []
		for c in raw_customers:
			cid = c.name
			s_info = sales_agg.get(
				cid,
				{"total_spent": 0.0, "outstanding_dues": 0.0, "invoice_count": 0, "last_purchase_date": None},
			)
			cname = c.customer_name or ""
			phone = c.mobile_no or ""
			email = c.email_id or ""
			details = c.customer_details or ""
			address = c.customer_address or ""

			dob = ""
			if "DOB:" in details:
				dob = details.split("DOB:")[1].split("\n")[0].strip()

			is_mem = bool(
				cname
				and (phone or email)
				and cname.strip().lower() not in ("walk-in customer", "cash customer", "guest")
			)

			spent = flt(s_info["total_spent"], 2)
			inv_cnt = s_info["invoice_count"]
			last_p_date = s_info["last_purchase_date"]
			avg_order = flt(spent / inv_cnt, 2) if inv_cnt > 0 else 0.0
			dues = flt(s_info["outstanding_dues"], 2)
			pts = points_map.get(cid, 0)
			pts_val = flt(pts * conv_rate, 2)

			cust_class = compute_customer_classification(
				total_spent=spent,
				invoice_count=inv_cnt,
				last_purchase_date=last_p_date,
				creation_date=str(c.creation),
				settings=settings,
			)

			# Classification filter
			if q_class and cust_class.lower() != q_class.lower():
				continue

			processed.append({
				"id": cid,
				"name": cname,
				"group": c.customer_group or "Individual",
				"mobile_no": phone,
				"email_id": email,
				"customer_address": address,
				"customer_details": details,
				"dob": dob,
				"is_member": is_mem,
				"is_disabled": bool(c.disabled),
				"creation": str(c.creation).split(" ")[0] if c.creation else "",
				# Statistics
				"total_spent": spent,
				"invoice_count": inv_cnt,
				"average_order": avg_order,
				"last_purchase_date": last_p_date or "No purchases yet",
				"available_points": pts,
				"points_value": pts_val,
				"outstanding_balance": dues,
				"classification": cust_class,
			})

		# Sorting
		if q_sort == "spending":
			processed.sort(key=lambda x: x["total_spent"], reverse=True)
		elif q_sort == "name":
			processed.sort(key=lambda x: x["name"].lower())
		elif q_sort == "dues":
			processed.sort(key=lambda x: x["outstanding_balance"], reverse=True)
		elif q_sort == "points":
			processed.sort(key=lambda x: x["available_points"], reverse=True)
		else:  # recent
			processed.sort(key=lambda x: (x["last_purchase_date"] or "", x["creation"]), reverse=True)

		total_filtered = len(processed)
		start_idx = (p - 1) * pl
		paged_results = processed[start_idx : start_idx + pl]

		return respond({
			"success": True,
			"customers": paged_results,
			"total_count": total_filtered,
			"active_count": frappe.db.count("Customer", {"disabled": 0}),
			"archived_count": frappe.db.count("Customer", {"disabled": 1}),
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customer_profile(customer_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve full 6-section Customer profile."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or data.get("id") or "").strip()

	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		if not frappe.db.exists("Customer", cid):
			return respond({"success": False, "error": f"Customer '{cid}' not found."})

		doc = frappe.get_doc("Customer", cid)
		settings = get_customer_settings().get("settings", {})

		# 1. Invoices & Purchase History
		raw_invoices = frappe.get_all(
			"Sales Invoice",
			filters={"customer": cid, "docstatus": 1},
			fields=[
				"name",
				"posting_date",
				"posting_time",
				"grand_total",
				"paid_amount",
				"outstanding_amount",
				"status",
				"is_pos",
				"is_return",
				"return_against",
				"remarks",
			],
			order_by="posting_date desc, creation desc",
			limit_page_length=50,
		)

		inv_names = [i.name for i in raw_invoices]
		items_map: dict[str, list[dict[str, Any]]] = {}
		if inv_names:
			raw_items = frappe.get_all(
				"Sales Invoice Item",
				filters={"parent": ["in", inv_names]},
				fields=["parent", "item_code", "item_name", "qty", "rate", "amount"],
			)
			for it in raw_items:
				items_map.setdefault(it.parent, []).append({
					"item_code": it.item_code,
					"item_name": it.item_name,
					"qty": flt(it.qty),
					"rate": flt(it.rate),
					"amount": flt(it.amount),
				})

		purchase_history = []
		returns_history = []
		total_spent = 0.0
		outstanding_dues = 0.0
		valid_invoices_cnt = 0
		last_purchase_date = None

		for inv in raw_invoices:
			inv_dict = {
				"id": inv.name,
				"name": inv.name,
				"posting_date": str(inv.posting_date),
				"posting_time": str(inv.posting_time) if inv.posting_time else "",
				"grand_total": flt(inv.grand_total, 2),
				"paid_amount": flt(inv.paid_amount, 2),
				"outstanding_amount": flt(inv.outstanding_amount, 2),
				"status": inv.status,
				"is_pos": bool(inv.is_pos),
				"is_return": bool(inv.is_return),
				"return_against": inv.return_against or "",
				"items": items_map.get(inv.name, []),
				"remarks": inv.remarks or "",
			}
			if inv.is_return:
				returns_history.append(inv_dict)
				total_spent -= abs(flt(inv.grand_total))
			else:
				purchase_history.append(inv_dict)
				total_spent += flt(inv.grand_total)
				valid_invoices_cnt += 1
				if not last_purchase_date:
					last_purchase_date = str(inv.posting_date)
			outstanding_dues += flt(inv.outstanding_amount)

		# 2. Loyalty points & ledger
		pts_info = get_customer_points_balance(cid)
		loyalty_ledger_rows = frappe.get_all(
			"Loyalty Point Entry",
			filters={"customer": cid},
			fields=[
				"name",
				"posting_date",
				"transaction_type",
				"loyalty_points",
				"purchase_amount",
				"invoice",
				"redeem_against",
				"expiry_date",
				"discretionary_reason",
				"notes",
				"owner",
			],
			order_by="posting_date desc, creation desc",
			limit_page_length=50,
		)

		loyalty_ledger = []
		for entry in loyalty_ledger_rows:
			loyalty_ledger.append({
				"id": entry.name,
				"posting_date": str(entry.posting_date),
				"transaction_type": entry.transaction_type or ("Redemption" if entry.loyalty_points < 0 else "Purchase Reward"),
				"loyalty_points": cint(entry.loyalty_points),
				"purchase_amount": flt(entry.purchase_amount, 2),
				"invoice": entry.invoice or "",
				"expiry_date": str(entry.expiry_date) if entry.expiry_date else "",
				"description": entry.notes or entry.discretionary_reason or "",
				"created_by": entry.owner or "Administrator",
			})

		# 3. Customer Dues / Halkhata invoices
		due_invoices = [inv for inv in purchase_history if inv["outstanding_amount"] > 0]

		# 4. Clothing Preferences
		prefs = {}
		if getattr(doc, "clothing_preferences", None):
			try:
				prefs = json.loads(doc.clothing_preferences) if isinstance(doc.clothing_preferences, str) else doc.clothing_preferences
			except Exception:
				pass

		cname = doc.customer_name or ""
		phone = doc.mobile_no or ""
		email = doc.email_id or ""
		details = doc.customer_details or ""
		dob = ""
		if "DOB:" in details:
			dob = details.split("DOB:")[1].split("\n")[0].strip()

		is_mem = bool(
			cname
			and (phone or email)
			and cname.strip().lower() not in ("walk-in customer", "cash customer", "guest")
		)

		cust_class = compute_customer_classification(
			total_spent=total_spent,
			invoice_count=valid_invoices_cnt,
			last_purchase_date=last_purchase_date,
			creation_date=str(doc.creation),
			settings=settings,
		)

		return respond({
			"success": True,
			"customer": {
				"id": doc.name,
				"name": cname,
				"customer_name": cname,
				"group": doc.customer_group or "Individual",
				"mobile_no": phone,
				"email_id": email,
				"customer_address": doc.get("customer_address") or "",
				"customer_details": details,
				"dob": dob,
				"is_member": is_mem,
				"is_disabled": bool(doc.disabled),
				"creation": str(doc.creation).split(" ")[0] if doc.creation else "",
				# Statistics
				"total_spent": flt(total_spent, 2),
				"invoice_count": valid_invoices_cnt,
				"number_of_visits": valid_invoices_cnt,
				"average_order": flt(total_spent / valid_invoices_cnt, 2) if valid_invoices_cnt > 0 else 0.0,
				"last_purchase_date": last_purchase_date or "No purchases yet",
				"available_points": pts_info["available_points"],
				"points_value": pts_info["points_value"],
				"outstanding_balance": flt(outstanding_dues, 2),
				"classification": cust_class,
				"next_expiry": pts_info["next_expiry"],
				# Sections
				"preferences": prefs,
				"purchase_history": purchase_history,
				"recent_invoices": purchase_history[:15],  # backwards compatibility
				"returns_and_exchanges": returns_history,
				"loyalty_ledger": loyalty_ledger,
				"outstanding_dues": due_invoices,
			},
		})


# =============================================================================
# CREATE & UPDATE CUSTOMER
# =============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_customer(
	name: str | None = None,
	phone: str | None = None,
	email: str | None = None,
	address: str | None = None,
	notes: str | None = None,
	dob: str | None = None,
	preferences: Any = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Quick create or idempotent lookup for Retail Customer."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name_val = str(name or data.get("name") or data.get("customer_name") or "").strip()
	phone_val = str(phone or data.get("phone") or data.get("mobile_no") or "").strip()
	email_val = str(email or data.get("email") or data.get("email_id") or "").strip()
	addr_val = str(address or data.get("address") or data.get("customer_address") or "").strip()
	notes_val = str(notes or data.get("notes") or data.get("customer_details") or "").strip()
	dob_val = str(dob or data.get("dob") or data.get("date_of_birth") or "").strip()
	prefs_val = preferences if preferences is not None else data.get("preferences")

	if not name_val and not phone_val and not email_val:
		return respond({"success": False, "error": "Customer name, phone number, or email is required."})

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()

		# Check existing by phone or email
		existing = None
		if phone_val:
			existing = frappe.db.get_value("Customer", {"mobile_no": phone_val, "disabled": 0}, "name")
		if not existing and email_val:
			existing = frappe.db.get_value("Customer", {"email_id": email_val, "disabled": 0}, "name")
		if not existing and name_val and frappe.db.exists("Customer", name_val):
			existing = name_val

		if existing:
			doc = frappe.get_doc("Customer", existing)
			if addr_val and not doc.get("customer_address"):
				doc.customer_address = addr_val
			if prefs_val and isinstance(prefs_val, (dict, list)):
				doc.clothing_preferences = json.dumps(prefs_val)
			doc.save(ignore_permissions=True)
			frappe.db.commit()
			return get_customer_profile(existing)

		# Create new Customer
		customer_name = name_val if name_val else (phone_val or email_val)
		combined_details = notes_val
		if dob_val:
			dob_line = f"DOB: {dob_val}"
			combined_details = f"{dob_line}\n{combined_details}".strip() if combined_details else dob_line

		prefs_json = json.dumps(prefs_val) if prefs_val and isinstance(prefs_val, (dict, list)) else None

		doc = frappe.get_doc({
			"doctype": "Customer",
			"customer_name": customer_name,
			"customer_type": "Individual",
			"customer_group": "Individual",
			"territory": "Bangladesh",
			"mobile_no": phone_val,
			"email_id": email_val,
			"customer_details": combined_details,
			"customer_address": addr_val,
			"clothing_preferences": prefs_json,
			"loyalty_program": LOYALTY_PROGRAM_NAME,
			"loyalty_program_tier": "Member",
		})
		doc.insert(ignore_permissions=True)
		frappe.db.commit()

		return get_customer_profile(doc.name)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_customer(customer_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Update Customer profile details, notes, preferences, or archive status."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or data.get("id") or "").strip()

	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		if not frappe.db.exists("Customer", cid):
			return respond({"success": False, "error": f"Customer '{cid}' not found."})

		doc = frappe.get_doc("Customer", cid)

		if "name" in data or "customer_name" in data:
			doc.customer_name = str(data.get("name") or data.get("customer_name")).strip()
		if "mobile_no" in data or "phone" in data:
			doc.mobile_no = str(data.get("mobile_no") or data.get("phone") or "").strip()
		if "email_id" in data or "email" in data:
			doc.email_id = str(data.get("email_id") or data.get("email") or "").strip()
		if "customer_address" in data or "address" in data:
			doc.customer_address = str(data.get("customer_address") or data.get("address") or "").strip()
		if "customer_details" in data or "notes" in data:
			doc.customer_details = str(data.get("customer_details") or data.get("notes") or "").strip()
		if "is_disabled" in data or "disabled" in data:
			dis = data.get("is_disabled") if "is_disabled" in data else data.get("disabled")
			doc.disabled = 1 if dis in (True, 1, "1", "true") else 0
		if "clothing_preferences" in data or "preferences" in data:
			pr = data.get("clothing_preferences") if "clothing_preferences" in data else data.get("preferences")
			doc.clothing_preferences = json.dumps(pr) if isinstance(pr, (dict, list)) else pr

		doc.save(ignore_permissions=True)
		frappe.db.commit()

		return get_customer_profile(cid)


# =============================================================================
# LOYALTY POINTS EARNING, REDEMPTION & REVERSALS
# =============================================================================

def record_purchase_loyalty_points(doc: Any, paid_amount: float | None = None) -> int:
	"""Award points based on actual collected payment against a Sales Invoice."""
	customer = getattr(doc, "customer", None)
	if not customer or customer.strip().lower() in ("walk-in customer", "cash customer", "guest"):
		return 0

	ensure_customer_and_loyalty_infrastructure()
	settings = get_customer_settings().get("settings", {})
	if not settings.get("loyalty_enabled", True):
		return 0

	collection_factor = flt(settings.get("earn_rate_spend", 100.0))
	if collection_factor <= 0:
		return 0

	# 1. Idempotency check: don't award twice for the same invoice
	existing = frappe.db.get_value(
		"Loyalty Point Entry",
		{"customer": customer, "invoice": doc.name, "transaction_type": "Purchase Reward"},
		"loyalty_points",
	)
	if existing is not None:
		return cint(existing)

	# 2. Eligible payment: actual collected payment minus any loyalty redemption discount
	total_paid = flt(paid_amount if paid_amount is not None else getattr(doc, "paid_amount", 0.0))
	grand_total = flt(getattr(doc, "grand_total", 0.0))
	collected = min(total_paid, grand_total)

	loyalty_amount = flt(getattr(doc, "loyalty_amount", 0.0))
	eligible_amount = max(0.0, collected - loyalty_amount)

	points_earned = int(eligible_amount // collection_factor)
	if points_earned <= 0:
		return 0

	# Expiry calculation
	posting_date = getattr(doc, "posting_date", today())
	never_expire = bool(settings.get("never_expire", False))
	expiry_date = "2099-12-31"
	if not never_expire:
		months = cint(settings.get("expiry_duration_months", 12))
		expiry_date = add_months(posting_date, months)

	entry = frappe.get_doc({
		"doctype": "Loyalty Point Entry",
		"loyalty_program": LOYALTY_PROGRAM_NAME,
		"loyalty_program_tier": "Member",
		"customer": customer,
		"invoice_type": "Sales Invoice",
		"invoice": doc.name,
		"transaction_type": "Purchase Reward",
		"loyalty_points": points_earned,
		"purchase_amount": eligible_amount,
		"posting_date": posting_date,
		"expiry_date": expiry_date,
		"company": getattr(doc, "company", "Demo Shop"),
		"discretionary_reason": f"Points earned from invoice {doc.name}",
		"notes": f"Collected ৳{collected:.2f} on invoice {doc.name}",
	})
	entry.insert(ignore_permissions=True)
	return points_earned


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customer_loyalty_summary(customer_id: str | None = None, invoice_amount: float = 0.0, **kwargs: Any) -> dict[str, Any]:
	"""Get customer loyalty summary with redemption eligibility for POS checkout."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or "").strip()
	inv_amt = flt(invoice_amount or data.get("invoice_amount") or 0.0)

	if not cid or cid.strip().lower() in ("walk-in customer", "cash customer", "guest"):
		return respond({
			"success": True,
			"eligible": False,
			"available_points": 0,
			"points_value": 0.0,
			"max_redeemable_points": 0,
			"max_redeemable_discount": 0.0,
			"reason": "Walk-in customer not eligible for loyalty points.",
		})

	with as_admin():
		settings = get_customer_settings().get("settings", {})
		if not settings.get("loyalty_enabled", True):
			return respond({
				"success": True,
				"eligible": False,
				"available_points": 0,
				"reason": "Loyalty program is currently disabled.",
			})

		pts_info = get_customer_points_balance(cid)
		avail = pts_info["available_points"]
		conv_rate = flt(settings.get("redemption_conversion_rate", 0.5))
		min_points = cint(settings.get("min_redemption_points", 100))
		max_pct = flt(settings.get("max_redemption_percentage", 50.0))

		max_disc = flt(inv_amt * (max_pct / 100.0), 2)
		max_pts_by_bill = int(max_disc / conv_rate) if conv_rate > 0 else 0

		eligible_pts = min(avail, max_pts_by_bill)
		if eligible_pts < min_points:
			eligible_pts = 0

		return respond({
			"success": True,
			"eligible": eligible_pts > 0,
			"customer_id": cid,
			"available_points": avail,
			"points_value": flt(avail * conv_rate, 2),
			"min_redemption_points": min_points,
			"max_redemption_percentage": max_pct,
			"conversion_rate": conv_rate,
			"eligible_redemption_points": eligible_pts,
			"eligible_discount_amount": flt(eligible_pts * conv_rate, 2),
			"next_expiry": pts_info["next_expiry"],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def validate_loyalty_redemption(
	customer_id: str | None = None,
	points_to_redeem: int = 0,
	invoice_amount: float = 0.0,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Server-side validation of customer loyalty points redemption."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or "").strip()
	pts = cint(points_to_redeem or data.get("points_to_redeem") or 0)
	inv_amt = flt(invoice_amount or data.get("invoice_amount") or 0.0)

	if not cid or cid.strip().lower() in ("walk-in customer", "cash customer", "guest"):
		return respond({"success": False, "valid": False, "error": "Walk-in customers cannot redeem points."})

	if pts <= 0:
		return respond({"success": False, "valid": False, "error": "Redemption points must be greater than zero."})

	with as_admin():
		settings = get_customer_settings().get("settings", {})
		if not settings.get("loyalty_enabled", True):
			return respond({"success": False, "valid": False, "error": "Loyalty program is disabled."})

		pts_info = get_customer_points_balance(cid)
		avail = pts_info["available_points"]
		if pts > avail:
			return respond({
				"success": False,
				"valid": False,
				"error": f"Cannot redeem {pts} points. Customer only has {avail} available unexpired points.",
			})

		min_pts = cint(settings.get("min_redemption_points", 100))
		if pts < min_pts:
			return respond({
				"success": False,
				"valid": False,
				"error": f"Minimum redemption is {min_pts} points.",
			})

		conv_rate = flt(settings.get("redemption_conversion_rate", 0.5))
		discount = flt(pts * conv_rate, 2)
		max_pct = flt(settings.get("max_redemption_percentage", 50.0))
		max_allowed_discount = flt(inv_amt * (max_pct / 100.0), 2)

		if discount > max_allowed_discount:
			return respond({
				"success": False,
				"valid": False,
				"error": f"Redemption discount (৳{discount:.2f}) exceeds maximum allowed {max_pct:.0f}% of bill (৳{max_allowed_discount:.2f}).",
			})

		return respond({
			"success": True,
			"valid": True,
			"points_to_redeem": pts,
			"discount_amount": discount,
			"remaining_points": avail - pts,
		})


def apply_loyalty_redemption(doc: Any, points_to_redeem: int) -> None:
	"""Create negative Loyalty Point Entry against earliest unexpired points batch."""
	pts = cint(points_to_redeem)
	if pts <= 0:
		return

	customer = getattr(doc, "customer", None)
	if not customer:
		return

	ensure_customer_and_loyalty_infrastructure()
	settings = get_customer_settings().get("settings", {})
	conv_rate = flt(settings.get("redemption_conversion_rate", 0.5))
	discount = flt(pts * conv_rate, 2)

	# Find earliest unexpired earned entry to set redeem_against link
	earliest = frappe.db.get_value(
		"Loyalty Point Entry",
		{"customer": customer, "loyalty_points": [">", 0], "expiry_date": [">=", today()]},
		"name",
		order_by="expiry_date asc, creation asc",
	)

	entry = frappe.get_doc({
		"doctype": "Loyalty Point Entry",
		"loyalty_program": LOYALTY_PROGRAM_NAME,
		"loyalty_program_tier": "Member",
		"customer": customer,
		"invoice_type": "Sales Invoice",
		"invoice": doc.name,
		"transaction_type": "Redemption",
		"redeem_against": earliest or None,
		"loyalty_points": -abs(pts),
		"purchase_amount": flt(getattr(doc, "grand_total", 0.0)),
		"posting_date": getattr(doc, "posting_date", today()),
		"expiry_date": today(),
		"company": getattr(doc, "company", "Demo Shop"),
		"discretionary_reason": f"Points redeemed for ৳{discount:.2f} discount on invoice {doc.name}",
		"notes": f"Redeemed {pts} points",
	})
	entry.insert(ignore_permissions=True)


def reverse_loyalty_points_on_cancel(invoice_name: str) -> None:
	"""Reverse earned points and restore redeemed points when a Sales Invoice is cancelled."""
	if not invoice_name:
		return

	with as_admin():
		# 1. Reverse earned points
		earned_entries = frappe.get_all(
			"Loyalty Point Entry",
			filters={"invoice": invoice_name, "transaction_type": "Purchase Reward"},
			fields=["name", "customer", "loyalty_points", "company", "posting_date"],
		)
		for entry in earned_entries:
			# Check if already reversed
			already_rev = frappe.db.get_value(
				"Loyalty Point Entry",
				{"invoice": invoice_name, "transaction_type": "Cancellation Reversal"},
				"name",
			)
			if not already_rev and entry.loyalty_points > 0:
				rev_doc = frappe.get_doc({
					"doctype": "Loyalty Point Entry",
					"loyalty_program": LOYALTY_PROGRAM_NAME,
					"loyalty_program_tier": "Member",
					"customer": entry.customer,
					"invoice_type": "Sales Invoice",
					"invoice": invoice_name,
					"transaction_type": "Cancellation Reversal",
					"loyalty_points": -abs(entry.loyalty_points),
					"purchase_amount": 0.0,
					"posting_date": today(),
					"expiry_date": today(),
					"company": entry.company,
					"discretionary_reason": f"Cancelled invoice {invoice_name} rewards reversed.",
				})
				rev_doc.insert(ignore_permissions=True)

		# 2. Restore redeemed points
		redeemed_entries = frappe.get_all(
			"Loyalty Point Entry",
			filters={"invoice": invoice_name, "transaction_type": "Redemption"},
			fields=["name", "customer", "loyalty_points", "company", "posting_date"],
		)
		for entry in redeemed_entries:
			already_restored = frappe.db.get_value(
				"Loyalty Point Entry",
				{"invoice": invoice_name, "transaction_type": "Reward Restoration"},
				"name",
			)
			if not already_restored and entry.loyalty_points < 0:
				rest_doc = frappe.get_doc({
					"doctype": "Loyalty Point Entry",
					"loyalty_program": LOYALTY_PROGRAM_NAME,
					"loyalty_program_tier": "Member",
					"customer": entry.customer,
					"invoice_type": "Sales Invoice",
					"invoice": invoice_name,
					"transaction_type": "Reward Restoration",
					"loyalty_points": abs(entry.loyalty_points),
					"purchase_amount": 0.0,
					"posting_date": today(),
					"expiry_date": add_days(today(), 365),
					"company": entry.company,
					"discretionary_reason": f"Cancelled invoice {invoice_name} redeemed points restored.",
				})
				rest_doc.insert(ignore_permissions=True)


def reverse_loyalty_points_on_return(return_invoice_name: str, original_invoice_name: str, returned_amount: float) -> None:
	"""Reverse earned points attributable to returned goods."""
	if not return_invoice_name or not original_invoice_name:
		return

	with as_admin():
		settings = get_customer_settings().get("settings", {})
		collection_factor = flt(settings.get("earn_rate_spend", 100.0))
		if collection_factor <= 0:
			return

		customer = frappe.db.get_value("Sales Invoice", original_invoice_name, "customer")
		if not customer or customer.strip().lower() in ("walk-in customer", "cash customer", "guest"):
			return

		pts_to_reverse = int(returned_amount // collection_factor)
		if pts_to_reverse <= 0:
			return

		# Idempotency
		existing = frappe.db.get_value(
			"Loyalty Point Entry",
			{"invoice": return_invoice_name, "transaction_type": "Return Reversal"},
			"name",
		)
		if existing:
			return

		company = frappe.db.get_value("Sales Invoice", original_invoice_name, "company") or "Demo Shop"
		rev_doc = frappe.get_doc({
			"doctype": "Loyalty Point Entry",
			"loyalty_program": LOYALTY_PROGRAM_NAME,
			"loyalty_program_tier": "Member",
			"customer": customer,
			"invoice_type": "Sales Invoice",
			"invoice": return_invoice_name,
			"transaction_type": "Return Reversal",
			"loyalty_points": -abs(pts_to_reverse),
			"purchase_amount": returned_amount,
			"posting_date": today(),
			"expiry_date": today(),
			"company": company,
			"discretionary_reason": f"Points reversed for return {return_invoice_name} against {original_invoice_name}",
		})
		rev_doc.insert(ignore_permissions=True)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def adjust_loyalty_points_manually(
	customer_id: str | None = None,
	points: int = 0,
	reason: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Permission-controlled manual loyalty points adjustment with mandatory audit trail."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or "").strip()
	pts = cint(points or data.get("points") or 0)
	reason_str = str(reason or data.get("reason") or "").strip()
	pass_val = str(master_password or data.get("master_password") or "").strip()

	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	if pts == 0:
		return respond({"success": False, "error": "Adjustment points cannot be zero."})

	if not reason_str:
		return respond({"success": False, "error": "Reason is mandatory for manual loyalty adjustments."})

	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		# Enforce elevation verification if master credentials exist
		if frappe.db.get_default("tillpost_security_credentials"):
			if not is_master_authorized(master_password=pass_val):
				return respond({"success": False, "error": "Invalid Master Password. Authorization required."})

		company = frappe.db.get_single_value("Global Defaults", "default_company") or "Demo Shop"
		entry = frappe.get_doc({
			"doctype": "Loyalty Point Entry",
			"loyalty_program": LOYALTY_PROGRAM_NAME,
			"loyalty_program_tier": "Member",
			"customer": cid,
			"invoice_type": "Sales Invoice",
			"transaction_type": "Manual Adjustment",
			"loyalty_points": pts,
			"purchase_amount": 0.0,
			"posting_date": today(),
			"expiry_date": add_days(today(), 365),
			"company": company,
			"discretionary_reason": reason_str,
			"notes": f"Manual adjustment by {frappe.session.user}: {reason_str}",
		})
		entry.insert(ignore_permissions=True)
		frappe.db.commit()

		new_bal = get_customer_points_balance(cid)
		return respond({
			"success": True,
			"message": f"Successfully adjusted {pts} points for customer {cid}.",
			"customer_id": cid,
			"adjusted_points": pts,
			"new_balance": new_bal["available_points"],
			"points_value": new_bal["points_value"],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def process_expired_loyalty_points(**kwargs: Any) -> dict[str, Any]:
	"""Idempotent runner identifying expired points batches and writing Expiration ledger entries."""
	with as_admin():
		ensure_customer_and_loyalty_infrastructure()
		settings = get_customer_settings().get("settings", {})
		if settings.get("never_expire", False):
			return respond({"success": True, "expired_count": 0, "message": "Points expiry is disabled."})

		ref_date = today()
		# Find positive earned entries where expiry_date < today that have not been expired yet
		expired_batches = frappe.db.sql(
			"""
			SELECT name, customer, loyalty_points, company, posting_date, expiry_date
			FROM `tabLoyalty Point Entry`
			WHERE loyalty_points > 0 AND expiry_date IS NOT NULL AND expiry_date < %s
			AND name NOT IN (
				SELECT redeem_against FROM `tabLoyalty Point Entry` 
				WHERE transaction_type = 'Expiration' AND redeem_against IS NOT NULL
			)
			""",
			(ref_date,),
			as_dict=True,
		)

		count = 0
		total_pts = 0
		for b in expired_batches:
			exp_doc = frappe.get_doc({
				"doctype": "Loyalty Point Entry",
				"loyalty_program": LOYALTY_PROGRAM_NAME,
				"loyalty_program_tier": "Member",
				"customer": b.customer,
				"invoice_type": "Sales Invoice",
				"transaction_type": "Expiration",
				"redeem_against": b.name,
				"loyalty_points": -abs(b.loyalty_points),
				"purchase_amount": 0.0,
				"posting_date": ref_date,
				"expiry_date": b.expiry_date or ref_date,
				"company": b.company,
				"discretionary_reason": f"Points expired on {b.expiry_date}",
			})
			exp_doc.insert(ignore_permissions=True)
			count += 1
			total_pts += b.loyalty_points

		frappe.db.commit()
		return respond({
			"success": True,
			"expired_count": count,
			"total_points_expired": total_pts,
			"message": f"Processed {count} expired batches totaling {total_pts} points.",
		})


# =============================================================================
# SALES RETURN WITH LOYALTY REVERSAL
# =============================================================================

@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_sales_return(
	invoice_id: str | None = None,
	items: list[dict[str, Any]] | None = None,
	remarks: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create a native ERPNext Sales Invoice return against an original invoice and reverse loyalty points."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv_id = str(invoice_id or data.get("invoice_id") or "").strip()
	items_list = items or data.get("items") or []
	remarks_str = str(remarks or data.get("remarks") or "").strip()

	if not inv_id:
		return respond({"success": False, "error": "Invoice ID is required."})

	with as_admin():
		if not frappe.db.exists("Sales Invoice", inv_id):
			return respond({"success": False, "error": f"Sales Invoice '{inv_id}' not found."})

		orig_doc = frappe.get_doc("Sales Invoice", inv_id)
		if orig_doc.docstatus != 1:
			return respond({"success": False, "error": "Only submitted Sales Invoices can be returned."})
		if orig_doc.is_return:
			return respond({"success": False, "error": "Cannot create a return against a return invoice."})

		from erpnext.controllers.sales_and_purchase_return import make_return_doc

		save_point = "create_sales_return"
		frappe.db.savepoint(save_point)
		try:
			ret_doc = make_return_doc("Sales Invoice", inv_id)
			from tillpost.api.utils import ensure_return_after_original
			ensure_return_after_original(ret_doc, orig_doc)
			ret_doc.update_stock = 1
			# Ensure return invoice does not collide with original client_tx_id unique constraint
			if getattr(ret_doc, "client_tx_id", None):
				ret_doc.client_tx_id = f"{ret_doc.client_tx_id}-RET-{uuid.uuid4().hex[:6]}"

			# If item quantities specified, adjust rows
			if items_list:
				req_map = {it.get("item_code"): abs(flt(it.get("qty", 1))) for it in items_list if it.get("item_code")}
				kept_items = []
				for r_item in ret_doc.items:
					r_qty = min(flt(req_map.get(r_item.item_code, 0)), abs(flt(r_item.qty)))  # used up across lines of the same item
					if r_qty > 0:
						req_map[r_item.item_code] -= r_qty
						r_item.qty = -abs(r_qty)
						r_item.amount = flt(r_item.qty * r_item.rate, 2)
						kept_items.append(r_item)
				if not kept_items:
					frappe.throw("None of the chosen items are on this sale. Nothing was returned.")
				over = {c: q for c, q in req_map.items() if q > 0.0001}
				if over:  # asked for more than was sold: refuse, don't quietly return less
					frappe.throw(f"More pieces asked back than were sold: {', '.join(over)}.")
				ret_doc.items = kept_items

			ret_doc.dont_create_loyalty_points = 1  # Tillpost manages reverse points explicitly
			ret_doc.loyalty_program = None  # Prevent ERPNext native on_submit from deleting and rewriting original invoice points
			if remarks_str:
				ret_doc.remarks = remarks_str

			from tillpost.api.utils import prorate_return_discount
			prorate_return_discount(ret_doc, orig_doc)
			ret_doc.set_missing_values()
			ret_doc.calculate_taxes_and_totals()

			refunds = []
			if ret_doc.is_pos and ret_doc.payments:
				from tillpost.api.utils import refund_split
				for p in ret_doc.payments:
					p.amount = 0.0
				refunds = refund_split(orig_doc, abs(flt(ret_doc.grand_total)))
				for mode, amt in refunds:  # make_return_doc copied the sale's payment rows, so each mode has a row
					next(p for p in ret_doc.payments if p.mode_of_payment == mode).amount = -amt

			ret_doc.insert(ignore_permissions=True)
			frappe.db.set_value("Sales Invoice", ret_doc.name, "loyalty_program", None)
			ret_doc.reload()
			ret_doc.submit()
			if data.get("pieces"):  # scanned stickers coming back: on the shelf again, history kept
				from tillpost.api.pieces import mark_returned

				mark_returned(list(data["pieces"]), ret_doc.name)

			# Reverse loyalty points
			returned_val = abs(flt(ret_doc.grand_total))
			reverse_loyalty_points_on_return(
				return_invoice_name=ret_doc.name,
				original_invoice_name=inv_id,
				returned_amount=returned_val,
			)

			frappe.db.commit()
			return respond({
				"success": True,
				"message": f"Sales Return '{ret_doc.name}' created successfully.",
				"return_invoice_id": ret_doc.name,
				"returned_amount": returned_val,
				"refunds": [{"mode_of_payment": m, "amount": a} for m, a in refunds],
				"credit_to_dues": flt(returned_val - sum(a for _, a in refunds), 2),
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to process sales return: {str(e)}"})

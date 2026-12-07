# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Comprehensive Business Intelligence, Analytics & Reporting Engine for Tillpost.
Fully leverages native ERPNext v16 accounting, stock, and purchasing registers.
"""

from collections import defaultdict
from datetime import datetime, timedelta
import csv
import io
from typing import Any
import frappe
from frappe.utils import add_days, add_months, cint, flt, getdate, now_datetime, nowdate

from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.setup.discovery import discover_company


# ==============================================================================
# Helper Functions: Date Range & Comparison Calculations
# ==============================================================================

def resolve_date_range(
	preset: str | None = None,
	from_date: str | None = None,
	to_date: str | None = None,
) -> tuple[str, str, str, str]:
	"""Resolve date range and previous comparison date range."""
	if from_date and to_date:
		start = getdate(from_date)
		end = getdate(to_date)
		days = max(1, (end - start).days + 1)
		comp_end = start - timedelta(days=1)
		comp_start = comp_end - timedelta(days=days - 1)
		return str(start), str(end), str(comp_start), str(comp_end)

	today = getdate(nowdate())
	preset = (preset or "30d").lower().strip()

	if preset == "today":
		start = today
		end = today
		comp_start = add_days(start, -1)
		comp_end = add_days(end, -1)
	elif preset == "yesterday":
		start = add_days(today, -1)
		end = start
		comp_start = add_days(start, -1)
		comp_end = comp_start
	elif preset == "7d":
		start = add_days(today, -6)
		end = today
		comp_start = add_days(start, -7)
		comp_end = add_days(start, -1)
	elif preset == "30d":
		start = add_days(today, -29)
		end = today
		comp_start = add_days(start, -30)
		comp_end = add_days(start, -1)
	elif preset == "this_month":
		start = today.replace(day=1)
		end = today
		# Previous month same period
		prev_month_end = start - timedelta(days=1)
		comp_start = prev_month_end.replace(day=1)
		comp_end = prev_month_end
	elif preset == "last_month":
		this_month_start = today.replace(day=1)
		end = this_month_start - timedelta(days=1)
		start = end.replace(day=1)
		comp_end = start - timedelta(days=1)
		comp_start = comp_end.replace(day=1)
	elif preset == "this_quarter":
		quarter_month = ((today.month - 1) // 3) * 3 + 1
		start = today.replace(month=quarter_month, day=1)
		end = today
		days = (end - start).days + 1
		comp_end = start - timedelta(days=1)
		comp_start = comp_end - timedelta(days=days - 1)
	elif preset == "this_year":
		start = today.replace(month=1, day=1)
		end = today
		comp_start = start.replace(year=start.year - 1)
		comp_end = end.replace(year=end.year - 1)
	elif preset == "prev_year":
		start = today.replace(year=today.year - 1, month=1, day=1)
		end = today.replace(year=today.year - 1, month=12, day=31)
		comp_start = start.replace(year=start.year - 1)
		comp_end = end.replace(year=end.year - 1)
	elif preset == "custom" and from_date and to_date:
		start = getdate(from_date)
		end = getdate(to_date)
		days = (end - start).days + 1
		comp_end = start - timedelta(days=1)
		comp_start = comp_end - timedelta(days=days - 1)
	else:
		start = add_days(today, -29)
		end = today
		comp_start = add_days(start, -30)
		comp_end = add_days(start, -1)

	return str(start), str(end), str(comp_start), str(comp_end)


def get_delta_and_pct(current: float, previous: float) -> tuple[float, float, str]:
	"""Calculate difference, percentage change, and trend direction."""
	delta = flt(current - previous, 2)
	if previous > 0:
		pct = flt((delta / previous) * 100, 1)
	elif previous == 0 and current > 0:
		pct = 100.0
	else:
		pct = 0.0
	trend = "up" if delta > 0 else ("down" if delta < 0 else "neutral")
	return delta, pct, trend


# ==============================================================================
# PART 2: Executive Business Overview (8 Core KPIs)
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_executive_overview(**kwargs: Any) -> dict[str, Any]:
	"""Return 8 core executive KPIs with previous-period comparisons and drill-down links."""
	data = parse_payload(payload=None, kwargs=kwargs)
	preset = data.get("preset") or "30d"
	q_from = data.get("from_date")
	q_to = data.get("to_date")
	warehouse = data.get("warehouse")
	compare_with = data.get("compare_with") or "prev_period"

	from_date, to_date, comp_from, comp_to = resolve_date_range(preset, q_from, q_to)
	if compare_with == "prev_year":
		s = getdate(from_date)
		e = getdate(to_date)
		comp_from = str(s.replace(year=s.year - 1))
		comp_to = str(e.replace(year=e.year - 1))

	with as_admin():
		company = data.get("company") or discover_company()

		# --- Period 1: Current ---
		inv_filters = {
			"docstatus": 1,
			"posting_date": ["between", [from_date, to_date]],
		}
		if company:
			inv_filters["company"] = company

		current_invoices = frappe.get_all(
			"Sales Invoice",
			filters=inv_filters,
			fields=["name", "grand_total", "net_total", "is_return", "outstanding_amount", "paid_amount", "change_amount"],
		)

		current_gross_sales = sum(flt(inv.grand_total) for inv in current_invoices if not inv.is_return)
		current_sales_returns = sum(abs(flt(inv.grand_total)) for inv in current_invoices if inv.is_return)
		current_net_sales = sum(flt(inv.net_total) for inv in current_invoices if not inv.is_return) - current_sales_returns

		# Historical sales integration
		hist_filters = {"sales_date": ["between", [from_date, to_date]]}
		if company:
			hist_filters["company"] = company
		current_hist = frappe.get_all("Tillpost Historical Sale", filters=hist_filters, fields=["total_sales", "cash_sales", "credit_sales"])
		hist_sales_current = sum(flt(h.total_sales) for h in current_hist)
		current_gross_sales += hist_sales_current
		current_net_sales += hist_sales_current

		# --- Period 2: Previous Comparison ---
		comp_filters = {
			"docstatus": 1,
			"posting_date": ["between", [comp_from, comp_to]],
		}
		if company:
			comp_filters["company"] = company

		comp_invoices = frappe.get_all(
			"Sales Invoice",
			filters=comp_filters,
			fields=["name", "grand_total", "net_total", "is_return", "outstanding_amount", "paid_amount", "change_amount"],
		)
		comp_gross_sales = sum(flt(inv.grand_total) for inv in comp_invoices if not inv.is_return)
		comp_sales_returns = sum(abs(flt(inv.grand_total)) for inv in comp_invoices if inv.is_return)
		comp_net_sales = sum(flt(inv.net_total) for inv in comp_invoices if not inv.is_return) - comp_sales_returns

		comp_hist = frappe.get_all(
			"Tillpost Historical Sale",
			filters={"sales_date": ["between", [comp_from, comp_to]], "company": company} if company else {"sales_date": ["between", [comp_from, comp_to]]},
			fields=["total_sales"],
		)
		comp_hist_sales = sum(flt(h.total_sales) for h in comp_hist)
		comp_gross_sales += comp_hist_sales
		comp_net_sales += comp_hist_sales

		# --- Gross Profit & COGS using native ERPNext incoming rate / Gross Profit logic ---
		current_inv_names = [inv.name for inv in current_invoices if not inv.is_return]
		current_cogs = 0.0
		if current_inv_names:
			sold_items = frappe.get_all(
				"Sales Invoice Item",
				filters={"parent": ["in", current_inv_names]},
				fields=["item_code", "qty", "incoming_rate", "amount"],
			)
			for itm in sold_items:
				rate = flt(itm.incoming_rate)
				if rate <= 0:
					rate = flt(frappe.db.get_value("Item", itm.item_code, "valuation_rate") or 0.0)
				current_cogs += rate * flt(itm.qty)

		comp_inv_names = [inv.name for inv in comp_invoices if not inv.is_return]
		comp_cogs = 0.0
		if comp_inv_names:
			comp_sold_items = frappe.get_all(
				"Sales Invoice Item",
				filters={"parent": ["in", comp_inv_names]},
				fields=["item_code", "qty", "incoming_rate", "amount"],
			)
			for itm in comp_sold_items:
				rate = flt(itm.incoming_rate)
				if rate <= 0:
					rate = flt(frappe.db.get_value("Item", itm.item_code, "valuation_rate") or 0.0)
				comp_cogs += rate * flt(itm.qty)

		# Not floored at 0: selling below cost must show as a loss, not as "no profit".
		current_gross_profit = flt(current_net_sales - current_cogs, 2)
		comp_gross_profit = flt(comp_net_sales - comp_cogs, 2)

		current_margin_pct = flt((current_gross_profit / current_net_sales * 100) if current_net_sales > 0 else 0.0, 1)
		comp_margin_pct = flt((comp_gross_profit / comp_net_sales * 100) if comp_net_sales > 0 else 0.0, 1)

		# Margin benchmark status
		margin_status = "healthy" if current_margin_pct >= 30 else ("fair" if current_margin_pct >= 20 else "warning")

		# --- Cash Collected from native Payment Ledger / Sales Invoice Payment ---
		# what stayed in the shop: tendered minus the change handed back
		cash_collected_current = sum(flt(inv.paid_amount) - flt(inv.change_amount) for inv in current_invoices if not inv.is_return)

		hist_cash_current = sum(flt(h.cash_sales) for h in current_hist)
		cash_collected_current += hist_cash_current

		# what stayed in the shop: tendered minus the change handed back
		cash_collected_comp = sum(flt(inv.paid_amount) - flt(inv.change_amount) for inv in comp_invoices if not inv.is_return)

		# --- Customer Outstanding (Accounts Receivable) ---
		# Total unpaid across all open submitted invoices
		ar_res = frappe.db.sql(
			"""
			SELECT SUM(outstanding_amount) as total_ar
			FROM `tabSales Invoice`
			WHERE docstatus = 1 AND outstanding_amount > 0
			""",
			as_dict=True,
		)
		customer_outstanding = flt(ar_res[0]["total_ar"]) if ar_res and ar_res[0]["total_ar"] else 0.0

		# --- Supplier Outstanding (Accounts Payable) ---
		ap_res = frappe.db.sql(
			"""
			SELECT SUM(outstanding_amount) as total_ap
			FROM `tabPurchase Invoice`
			WHERE docstatus = 1 AND outstanding_amount > 0
			""",
			as_dict=True,
		)
		supplier_outstanding = flt(ap_res[0]["total_ap"]) if ap_res and ap_res[0]["total_ap"] else 0.0

		# --- Current Stock Valuation (tabBin / Stock Balance) ---
		bin_query = """
			SELECT SUM(stock_value) as total_value, SUM(actual_qty) as total_qty
			FROM `tabBin`
		"""
		params = []
		if warehouse:
			bin_query += " WHERE warehouse = %s"
			params.append(warehouse)

		stock_res = frappe.db.sql(bin_query, params, as_dict=True)
		stock_valuation = flt(stock_res[0]["total_value"]) if stock_res and stock_res[0]["total_value"] else 0.0
		stock_qty = flt(stock_res[0]["total_qty"]) if stock_res and stock_res[0]["total_qty"] else 0.0

		# Calculate deltas and percentages
		d_gross, p_gross, t_gross = get_delta_and_pct(current_gross_sales, comp_gross_sales)
		d_net, p_net, t_net = get_delta_and_pct(current_net_sales, comp_net_sales)
		d_profit, p_profit, t_profit = get_delta_and_pct(current_gross_profit, comp_gross_profit)
		d_margin, p_margin, t_margin = get_delta_and_pct(current_margin_pct, comp_margin_pct)
		d_cash, p_cash, t_cash = get_delta_and_pct(cash_collected_current, cash_collected_comp)

		kpis = {
			"gross_sales": {
				"title": "Gross Sales",
				"value": flt(current_gross_sales, 2),
				"comp_value": flt(comp_gross_sales, 2),
				"delta": d_gross,
				"pct_change": p_gross,
				"trend": t_gross,
				"explanation": "Total sales before returns and discounts",
				"drill_down_target": "sales_register",
			},
			"net_sales": {
				"title": "Net Sales",
				"value": flt(current_net_sales, 2),
				"comp_value": flt(comp_net_sales, 2),
				"delta": d_net,
				"pct_change": p_net,
				"trend": t_net,
				"explanation": "Actual revenue after deducting sales returns and discounts",
				"drill_down_target": "item_wise_sales",
			},
			"gross_profit": {
				"title": "Gross Profit",
				"value": flt(current_gross_profit, 2),
				"comp_value": flt(comp_gross_profit, 2),
				"delta": d_profit,
				"pct_change": p_profit,
				"trend": t_profit,
				"explanation": "Revenue minus Cost of Goods Sold (stock valuation rate)",
				"drill_down_target": "gross_profit",
			},
			"gross_margin": {
				"title": "Gross Margin %",
				"value": current_margin_pct,
				"comp_value": comp_margin_pct,
				"delta": d_margin,
				"pct_change": p_margin,
				"trend": t_margin,
				"benchmark_status": margin_status,
				"explanation": "Profitability percentage (>30% healthy, 20-30% fair, <20% warning)",
				"drill_down_target": "category_profitability",
			},
			"cash_collected": {
				"title": "Cash Collected",
				"value": flt(cash_collected_current, 2),
				"comp_value": flt(cash_collected_comp, 2),
				"delta": d_cash,
				"pct_change": p_cash,
				"trend": t_cash,
				"explanation": "Actual cash & digital payments received in the period",
				"drill_down_target": "payment_distribution",
			},
			"customer_outstanding": {
				"title": "Customer Dues (Halkhata)",
				"value": flt(customer_outstanding, 2),
				"explanation": "Total unpaid accounts receivable owed by customers",
				"drill_down_target": "halkhata_ageing",
			},
			"supplier_outstanding": {
				"title": "Supplier Payables",
				"value": flt(supplier_outstanding, 2),
				"explanation": "Total unpaid invoices owed to wholesale vendors",
				"drill_down_target": "accounts_payable",
			},
			"stock_valuation": {
				"title": "Inventory Valuation",
				"value": flt(stock_valuation, 2),
				"total_units": flt(stock_qty),
				"explanation": "Total value of stock currently on hand in warehouse",
				"drill_down_target": "stock_balance",
			},
		}

		# Get active insights preview count
		insights_res = get_business_insights(warehouse=warehouse, company=company)
		active_insights = insights_res.get("insights", [])

		return respond({
			"success": True,
			"period": {
				"preset": preset,
				"from_date": from_date,
				"to_date": to_date,
				"comp_from": comp_from,
				"comp_to": comp_to,
				"compare_with": compare_with,
				"company": company,
				"warehouse": warehouse,
			},
			"kpis": kpis,
			"insights_count": len(active_insights),
			"critical_insights_count": len([i for i in active_insights if i.get("priority") == "Critical"]),
		})


# ==============================================================================
# PART 3: Business Insights & Action Centre (Deterministic)
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_business_insights(**kwargs: Any) -> dict[str, Any]:
	"""Proactively identify actionable business conditions from real data."""
	data = parse_payload(payload=None, kwargs=kwargs)
	warehouse = data.get("warehouse")
	today = getdate(nowdate())
	today_str = str(today)

	with as_admin():
		# Load saved insight states (snoozed, dismissed, reviewed)
		saved_states = {}
		if frappe.db.table_exists("Tillpost Insight State"):
			rows = frappe.get_all(
				"Tillpost Insight State",
				fields=["insight_id", "status", "snoozed_until", "notes"],
			)
			for r in rows:
				# If snoozed and date has passed, it becomes active again
				if r.status == "Snoozed" and r.snoozed_until and getdate(r.snoozed_until) < today:
					saved_states[r.insight_id] = "Active"
				else:
					saved_states[r.insight_id] = r.status

		insights = []

		# 1. Low Stock & Runout Warnings
		bin_filters = "b.actual_qty <= 5 AND i.disabled = 0"
		params = []
		if warehouse:
			bin_filters += " AND b.warehouse = %s"
			params.append(warehouse)

		low_stock = frappe.db.sql(
			f"""
			SELECT b.item_code, i.item_name, i.item_group, b.actual_qty, b.warehouse
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE {bin_filters}
			ORDER BY b.actual_qty ASC
			LIMIT 8
			""",
			params,
			as_dict=True,
		)

		for item in low_stock:
			iid = f"low_stock_{item['item_code']}_{item['warehouse']}"
			st = saved_states.get(iid, "Active")
			if st not in ("Dismissed", "Snoozed"):
				qty = flt(item["actual_qty"])
				priority = "Critical" if qty <= 2 else "High"
				insights.append({
					"id": iid,
					"priority": priority,
					"category": "Inventory",
					"title": f"Low Stock: {item['item_name']}",
					"explanation": f"Only {qty:.0f} units remaining in {item['warehouse']}. High risk of stockout.",
					"evidence": f"Item: {item['item_code']} | Category: {item['item_group']} | In Stock: {qty:.0f}",
					"recommended_action": "Create purchase memo or reorder from wholesale market.",
					"action_type": "navigate_purchasing",
					"action_payload": {"item_code": item["item_code"], "item_name": item["item_name"]},
					"status": st,
				})

		# 2. Dead / Slow Stock (Items with stock but 0 sales in last 60 days)
		sixty_days_ago = add_days(today_str, -60)
		dead_stock = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, i.item_group, b.actual_qty, b.stock_value, b.warehouse
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE b.actual_qty > 0 AND i.disabled = 0
			  AND b.item_code NOT IN (
				  SELECT DISTINCT sii.item_code
				  FROM `tabSales Invoice Item` sii
				  JOIN `tabSales Invoice` si ON si.name = sii.parent
				  WHERE si.docstatus = 1 AND si.posting_date >= %s
			  )
			ORDER BY b.stock_value DESC
			LIMIT 5
			""",
			(sixty_days_ago,),
			as_dict=True,
		)

		for ds in dead_stock:
			iid = f"dead_stock_{ds['item_code']}"
			st = saved_states.get(iid, "Active")
			if st not in ("Dismissed", "Snoozed"):
				val = flt(ds["stock_value"])
				insights.append({
					"id": iid,
					"priority": "Medium",
					"category": "Inventory",
					"title": f"Dead Stock: {ds['item_name']}",
					"explanation": f"Zero sales in the last 60 days. Tying up ৳{val:,.2f} of capital.",
					"evidence": f"Stock: {flt(ds['actual_qty']):.0f} units | Value: ৳{val:,.2f} | Warehouse: {ds['warehouse']}",
					"recommended_action": "Apply a clearance discount or feature in bundle promotion.",
					"action_type": "apply_discount",
					"action_payload": {"item_code": ds["item_code"], "suggested_discount": 15},
					"status": st,
				})

		# 3. High Dues Customer Alert (Overdue receivables > 30 days or high balance)
		high_dues = frappe.db.sql(
			"""
			SELECT name, customer_name, total_unpaid, oldest_due_date
			FROM (
				SELECT customer as name, customer_name,
					   SUM(outstanding_amount) as total_unpaid,
					   MIN(posting_date) as oldest_due_date
				FROM `tabSales Invoice`
				WHERE docstatus = 1 AND outstanding_amount > 0
				GROUP BY customer, customer_name
			) as dues
			WHERE total_unpaid >= 5000 OR oldest_due_date <= %s
			ORDER BY total_unpaid DESC
			LIMIT 5
			""",
			(add_days(today_str, -30),),
			as_dict=True,
		)

		for c in high_dues:
			iid = f"high_dues_{c['name']}"
			st = saved_states.get(iid, "Active")
			if st not in ("Dismissed", "Snoozed"):
				unpaid = flt(c["total_unpaid"])
				insights.append({
					"id": iid,
					"priority": "High",
					"category": "Customers",
					"title": f"Overdue Halkhata Dues: {c['customer_name']}",
					"explanation": f"Customer has ৳{unpaid:,.2f} in unpaid balances dating back to {c['oldest_due_date']}.",
					"evidence": f"Customer ID: {c['name']} | Unpaid: ৳{unpaid:,.2f}",
					"recommended_action": "Follow up for payment collection or issue friendly reminder.",
					"action_type": "navigate_customer",
					"action_payload": {"customer": c["name"]},
					"status": st,
				})

		# 4. Unallocated Intake (Pending products PND- from market visits)
		pnd_items = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, b.actual_qty, b.stock_value
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE b.item_code LIKE 'PND-%%' AND b.actual_qty > 0
			LIMIT 5
			""",
			as_dict=True,
		)

		for pnd in pnd_items:
			iid = f"unallocated_pnd_{pnd['item_code']}"
			st = saved_states.get(iid, "Active")
			if st not in ("Dismissed", "Snoozed"):
				insights.append({
					"id": iid,
					"priority": "High",
					"category": "Purchasing",
					"title": f"Unallocated Intake: {pnd['item_name']}",
					"explanation": f"{flt(pnd['actual_qty']):.0f} units brought from market need size/colour specification.",
					"evidence": f"Intake Code: {pnd['item_code']} | Value: ৳{flt(pnd['stock_value']):,.2f}",
					"recommended_action": "Complete specification in Purchasing -> Complete Intake.",
					"action_type": "navigate_intake",
					"action_payload": {"item_code": pnd["item_code"]},
					"status": st,
				})

		# 5. Data Health Diagnostics (Negative stock or 0 valuation rate)
		data_health_issues = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, b.actual_qty, b.warehouse
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE b.actual_qty < 0
			LIMIT 5
			""",
			as_dict=True,
		)

		for dh in data_health_issues:
			iid = f"negative_stock_{dh['item_code']}_{dh['warehouse']}"
			st = saved_states.get(iid, "Active")
			if st not in ("Dismissed", "Snoozed"):
				insights.append({
					"id": iid,
					"priority": "Critical",
					"category": "Data Health",
					"title": f"Negative Stock Discrepancy: {dh['item_name']}",
					"explanation": f"Recorded quantity is negative ({flt(dh['actual_qty']):.0f}) in {dh['warehouse']}. Inventory records require reconciliation.",
					"evidence": f"Item: {dh['item_code']} | Actual Qty: {flt(dh['actual_qty']):.0f}",
					"recommended_action": "Perform physical stock count and create Stock Reconciliation.",
					"action_type": "stock_reconciliation",
					"action_payload": {"item_code": dh["item_code"], "warehouse": dh["warehouse"]},
					"status": st,
				})

		# Sort by priority: Critical > High > Medium > Informational
		priority_weight = {"Critical": 4, "High": 3, "Medium": 2, "Informational": 1}
		insights.sort(key=lambda x: priority_weight.get(x["priority"], 0), reverse=True)

		return respond({
			"success": True,
			"insights": insights,
			"total_count": len(insights),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_insight_status(**kwargs: Any) -> dict[str, Any]:
	"""Update status of an insight (Active, Reviewed, Snoozed, Dismissed)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	insight_id = str(data.get("insight_id") or "").strip()
	status = str(data.get("status") or "Active").strip()
	snoozed_until = data.get("snoozed_until")
	notes = data.get("notes")

	if not insight_id:
		frappe.throw("insight_id is required", frappe.ValidationError)

	with as_admin():
		if not frappe.db.table_exists("Tillpost Insight State"):
			return respond({"success": True, "insight_id": insight_id, "status": status})

		existing = frappe.db.get_value("Tillpost Insight State", {"insight_id": insight_id}, "name")
		if existing:
			doc = frappe.get_doc("Tillpost Insight State", existing)
			doc.status = status
			if snoozed_until:
				doc.snoozed_until = snoozed_until
			if notes:
				doc.notes = notes
			doc.reviewed_by = frappe.session.user or "Administrator"
			doc.reviewed_at = now_datetime()
			doc.save(ignore_permissions=True)
		else:
			doc = frappe.get_doc({
				"doctype": "Tillpost Insight State",
				"insight_id": insight_id,
				"status": status,
				"snoozed_until": snoozed_until,
				"notes": notes,
				"reviewed_by": frappe.session.user or "Administrator",
				"reviewed_at": now_datetime(),
			})
			doc.insert(ignore_permissions=True)

		frappe.db.commit()
		return respond({
			"success": True,
			"insight_id": insight_id,
			"status": status,
			"snoozed_until": snoozed_until,
		})


# ==============================================================================
# PART 4: Sales & Profit Analysis
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sales_analytics(**kwargs: Any) -> dict[str, Any]:
	"""Comprehensive Sales & Profit Breakdown (Trends, Heatmaps, Dynamic Categories, Top/Slow Products)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	preset = data.get("preset") or "30d"
	from_date, to_date, _, _ = resolve_date_range(preset, data.get("from_date"), data.get("to_date"))

	with as_admin():
		company = data.get("company") or discover_company()
		filters = {
			"docstatus": 1,
			"posting_date": ["between", [from_date, to_date]],
		}
		if company:
			filters["company"] = company

		invoices = frappe.get_all(
			"Sales Invoice",
			filters=filters,
			fields=["name", "posting_date", "posting_time", "grand_total", "net_total", "is_return"],
			order_by="posting_date asc",
		)

		# Imported historical sales
		hist_filters = {"sales_date": ["between", [from_date, to_date]]}
		if company:
			hist_filters["company"] = company
		hist_records = frappe.get_all("Tillpost Historical Sale", filters=hist_filters, fields=["sales_date", "total_sales", "cash_sales", "credit_sales"])

		# 1. Daily Trend
		daily_map: dict[str, dict[str, Any]] = defaultdict(lambda: {"total": 0.0, "count": 0, "has_hist": False, "hist_total": 0.0, "live_total": 0.0})
		for inv in invoices:
			d = str(inv.posting_date)
			amt = flt(inv.grand_total) if not inv.is_return else -abs(flt(inv.grand_total))
			daily_map[d]["total"] += amt
			daily_map[d]["live_total"] += amt
			daily_map[d]["count"] += 1

		for h in hist_records:
			d = str(h.sales_date)
			amt = flt(h.total_sales)
			daily_map[d]["total"] += amt
			daily_map[d]["hist_total"] += amt
			daily_map[d]["has_hist"] = True

		# Fill date gaps
		start_date = getdate(from_date)
		end_date = getdate(to_date)
		delta_days = (end_date - start_date).days
		daily_trend = []
		if delta_days <= 90:
			curr = start_date
			while curr <= end_date:
				c_str = str(curr)
				entry = daily_map.get(c_str, {"total": 0.0, "count": 0, "has_hist": False, "hist_total": 0.0, "live_total": 0.0})
				daily_trend.append({
					"date": c_str,
					"total": flt(entry["total"], 2),
					"live_total": flt(entry.get("live_total", 0.0), 2),
					"historical_total": flt(entry.get("hist_total", 0.0), 2),
					"count": entry["count"],
					"has_historical": entry["has_hist"],
				})
				curr = add_days(curr, 1)
		else:
			for d_str, v in sorted(daily_map.items()):
				daily_trend.append({
					"date": d_str,
					"total": flt(v["total"], 2),
					"live_total": flt(v.get("live_total", 0.0), 2),
					"historical_total": flt(v.get("hist_total", 0.0), 2),
					"count": v["count"],
					"has_historical": v["has_hist"],
				})

		# 2. Hourly Sales Distribution (Peak Hours)
		hourly_map = {h: 0.0 for h in range(8, 23)}  # 8 AM to 10 PM
		for inv in invoices:
			if inv.posting_time:
				try:
					hour = int(str(inv.posting_time).split(":")[0])
					if hour in hourly_map:
						hourly_map[hour] += flt(inv.grand_total)
				except Exception:
					pass

		hourly_distribution = [
			{"hour": f"{h:02d}:00", "sales": flt(hourly_map[h], 2)}
			for h in sorted(hourly_map.keys())
		]

		# 3. Day of Week Distribution
		dow_names = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
		dow_map = {name: 0.0 for name in dow_names}
		for inv in invoices:
			dt = getdate(inv.posting_date)
			day_name = dow_names[dt.weekday()]
			dow_map[day_name] += flt(inv.grand_total)

		day_of_week_distribution = [
			{"day": d, "sales": flt(dow_map[d], 2)}
			for d in dow_names
		]

		# 4. Dynamic Category Performance & Profitability
		inv_names = [inv.name for inv in invoices if not inv.is_return]
		cat_map = defaultdict(lambda: {"revenue": 0.0, "cogs": 0.0, "qty": 0.0})
		prod_map = defaultdict(lambda: {"name": "", "category": "", "revenue": 0.0, "cogs": 0.0, "qty": 0.0, "returns": 0.0})

		if inv_names:
			items_sold = frappe.get_all(
				"Sales Invoice Item",
				filters={"parent": ["in", inv_names]},
				fields=["item_code", "item_name", "item_group", "qty", "amount", "incoming_rate"],
			)
			for item in items_sold:
				cat = item.item_group or "General"
				rev = flt(item.amount)
				qty = flt(item.qty)
				inc = flt(item.incoming_rate)
				if inc <= 0:
					inc = flt(frappe.db.get_value("Item", item.item_code, "valuation_rate") or 0.0)
				cogs = inc * qty

				cat_map[cat]["revenue"] += rev
				cat_map[cat]["cogs"] += cogs
				cat_map[cat]["qty"] += qty

				icode = item.item_code
				prod_map[icode]["name"] = item.item_name
				prod_map[icode]["category"] = cat
				prod_map[icode]["revenue"] += rev
				prod_map[icode]["cogs"] += cogs
				prod_map[icode]["qty"] += qty

		# Track returns by item
		return_inv_names = [inv.name for inv in invoices if inv.is_return]
		if return_inv_names:
			returned_items = frappe.get_all(
				"Sales Invoice Item",
				filters={"parent": ["in", return_inv_names]},
				fields=["item_code", "qty"],
			)
			for ritm in returned_items:
				if ritm.item_code in prod_map:
					prod_map[ritm.item_code]["returns"] += abs(flt(ritm.qty))

		total_rev = sum(v["revenue"] for v in cat_map.values())
		category_performance = []
		for cat, v in sorted(cat_map.items(), key=lambda x: x[1]["revenue"], reverse=True):
			prof = flt(v["revenue"] - v["cogs"], 2)
			mrg = flt((prof / v["revenue"] * 100) if v["revenue"] > 0 else 0.0, 1)
			category_performance.append({
				"category": cat,
				"revenue": flt(v["revenue"], 2),
				"cogs": flt(v["cogs"], 2),
				"gross_profit": prof,
				"gross_margin_pct": mrg,
				"qty_sold": flt(v["qty"]),
				"share_pct": flt((v["revenue"] / total_rev * 100) if total_rev > 0 else 0.0, 1),
			})

		# Product Performance Arrays
		product_list = []
		for icode, v in prod_map.items():
			prof = flt(v["revenue"] - v["cogs"], 2)
			mrg = flt((prof / v["revenue"] * 100) if v["revenue"] > 0 else 0.0, 1)
			ret_rate = flt((v["returns"] / v["qty"] * 100) if v["qty"] > 0 else 0.0, 1)
			product_list.append({
				"item_code": icode,
				"item_name": v["name"],
				"category": v["category"],
				"revenue": flt(v["revenue"], 2),
				"cogs": flt(v["cogs"], 2),
				"gross_profit": prof,
				"gross_margin_pct": mrg,
				"qty_sold": flt(v["qty"]),
				"returns_qty": flt(v["returns"]),
				"return_rate_pct": ret_rate,
			})

		top_by_revenue = sorted(product_list, key=lambda x: x["revenue"], reverse=True)[:10]
		top_by_profit = sorted(product_list, key=lambda x: x["gross_profit"], reverse=True)[:10]
		top_by_units = sorted(product_list, key=lambda x: x["qty_sold"], reverse=True)[:10]
		loss_makers = sorted([p for p in product_list if p["gross_profit"] < 0], key=lambda x: x["gross_profit"])[:5]
		highest_return = sorted([p for p in product_list if p["returns_qty"] > 0], key=lambda x: x["return_rate_pct"], reverse=True)[:5]

		# 5. Payment Method Distribution
		pay_map = defaultdict(lambda: {"total": 0.0, "count": 0})
		if inv_names:
			pmts = frappe.get_all(
				"Sales Invoice Payment",
				filters={"parent": ["in", inv_names]},
				fields=["mode_of_payment", "amount"],
			)
			for p in pmts:
				m = p.mode_of_payment or "Cash"
				pay_map[m]["total"] += flt(p.amount)
				pay_map[m]["count"] += 1

		if not pay_map and invoices:
			pay_map["Cash"]["total"] = sum(flt(inv.grand_total) for inv in invoices if not inv.is_return)
			pay_map["Cash"]["count"] = len(invoices)

		total_paid = sum(v["total"] for v in pay_map.values())
		payment_mix = [
			{
				"mode": k,
				"total": flt(v["total"], 2),
				"count": v["count"],
				"share_pct": flt((v["total"] / total_paid * 100) if total_paid > 0 else 0.0, 1),
			}
			for k, v in sorted(pay_map.items(), key=lambda x: x[1]["total"], reverse=True)
		]

		hist_total = sum(flt(h.total_sales) for h in hist_records)
		hist_cash = sum(flt(h.cash_sales) for h in hist_records)
		hist_credit = sum(flt(h.credit_sales) for h in hist_records)
		live_total = sum(flt(inv.grand_total) for inv in invoices if not inv.is_return)
		total_gross = flt(live_total + hist_total, 2)
		total_gross_profit = flt(sum(p["gross_profit"] for p in product_list), 2)
		margin_pct = flt((total_gross_profit / total_gross * 100) if total_gross > 0 else 0.0, 1)
		summary = {
			"gross_sales": total_gross,
			"live_gross_sales": flt(live_total, 2),
			"historical_gross_sales": flt(hist_total, 2),
			"historical_cash_sales": flt(hist_cash, 2),
			"historical_credit_sales": flt(hist_credit, 2),
			"historical_days_count": len(hist_records),
			"net_sales": total_gross,
			"gross_profit": total_gross_profit,
			"units_sold": flt(sum(p["qty_sold"] for p in product_list), 2),
			"profit_margin": margin_pct,
			"gross_margin_pct": margin_pct,
			"invoice_count": len(invoices),
		}

		payment_distribution = list(payment_mix)
		if hist_credit > 0:
			payment_distribution.append({
				"mode": "Credit / Halkhata",
				"total": flt(hist_credit, 2),
				"count": len([h for h in hist_records if flt(h.credit_sales) > 0]),
				"share_pct": flt((hist_credit / (total_paid + hist_credit) * 100) if (total_paid + hist_credit) > 0 else 0.0, 1),
				"percentage": flt((hist_credit / (total_paid + hist_credit) * 100) if (total_paid + hist_credit) > 0 else 0.0, 1),
			})

		return respond({
			"success": True,
			"from_date": from_date,
			"to_date": to_date,
			"summary": summary,
			"daily_trend": daily_trend,
			"hourly_distribution": hourly_distribution,
			"day_of_week_distribution": day_of_week_distribution,
			"category_performance": category_performance,
			"category_breakdown": category_performance,
			"top_by_revenue": top_by_revenue,
			"top_products": top_by_revenue,
			"top_by_profit": top_by_profit,
			"top_by_units": top_by_units,
			"loss_makers": loss_makers,
			"highest_return_products": highest_return,
			"payment_mix": payment_mix,
			"payment_distribution": payment_distribution,
			"forecasting": {
				"insufficient_data": True,
				"distinct_days_recorded": len(daily_trend),
				"message": "More daily data required for predictive forecasting.",
			},
			"purchasing_summary": {
				"total_spend": 0.0,
				"total_invoices": 0,
			},
			"stock_summary": {
				"total_items": len(product_list),
				"total_qty": sum(flt(p.get("qty_sold", 0)) for p in product_list),
			},
		})


# ==============================================================================
# PART 5: Inventory Intelligence
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_inventory_intelligence(**kwargs: Any) -> dict[str, Any]:
	"""Stock balance, ageing, turnover, dead stock, and unallocated pending intake."""
	data = parse_payload(payload=None, kwargs=kwargs)
	warehouse = data.get("warehouse")
	today = getdate(nowdate())
	today_str = str(today)

	with as_admin():
		# 1. Total Stock & Valuation by Category
		cat_query = """
			SELECT i.item_group, SUM(b.actual_qty) as total_qty, SUM(b.stock_value) as total_value, COUNT(DISTINCT b.item_code) as item_count
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE i.disabled = 0
		"""
		params = []
		if warehouse:
			cat_query += " AND b.warehouse = %s"
			params.append(warehouse)
		cat_query += " GROUP BY i.item_group ORDER BY total_value DESC"

		category_stock = frappe.db.sql(cat_query, params, as_dict=True)

		# 2. Warehouse Distribution
		wh_query = """
			SELECT warehouse, SUM(actual_qty) as total_qty, SUM(stock_value) as total_value, COUNT(DISTINCT item_code) as item_count
			FROM `tabBin`
			GROUP BY warehouse
		"""
		warehouse_stock = frappe.db.sql(wh_query, as_dict=True)

		# 3. Stock Ageing Analysis (0-30, 31-60, 61-90, 90+ days)
		# Derived from last stock receipt date in Stock Ledger Entry
		ageing_items = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, i.item_group, b.actual_qty, b.stock_value, b.warehouse,
				   COALESCE(MAX(sle.posting_date), i.creation) as last_receipt_date
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			LEFT JOIN `tabStock Ledger Entry` sle ON sle.item_code = b.item_code AND sle.actual_qty > 0 AND sle.is_cancelled = 0
			WHERE b.actual_qty > 0 AND i.disabled = 0
			GROUP BY b.item_code, b.warehouse
			""",
			as_dict=True,
		)

		buckets = {
			"0_30": {"label": "0 - 30 Days", "value": 0.0, "qty": 0.0, "count": 0, "items": []},
			"31_60": {"label": "31 - 60 Days", "value": 0.0, "qty": 0.0, "count": 0, "items": []},
			"61_90": {"label": "61 - 90 Days", "value": 0.0, "qty": 0.0, "count": 0, "items": []},
			"90_plus": {"label": "90+ Days", "value": 0.0, "qty": 0.0, "count": 0, "items": []},
		}

		for item in ageing_items:
			r_date = getdate(item["last_receipt_date"])
			days_old = (today - r_date).days
			val = flt(item["stock_value"])
			qty = flt(item["actual_qty"])

			if days_old <= 30:
				b_key = "0_30"
			elif days_old <= 60:
				b_key = "31_60"
			elif days_old <= 90:
				b_key = "61_90"
			else:
				b_key = "90_plus"

			buckets[b_key]["value"] += val
			buckets[b_key]["qty"] += qty
			buckets[b_key]["count"] += 1
			if len(buckets[b_key]["items"]) < 10:
				buckets[b_key]["items"].append({
					"item_code": item["item_code"],
					"item_name": item["item_name"],
					"days_old": days_old,
					"qty": qty,
					"value": val,
				})

		total_inventory_val = sum(b["value"] for b in buckets.values())
		ageing_summary = [
			{
				"bucket": k,
				"label": v["label"],
				"value": flt(v["value"], 2),
				"qty": flt(v["qty"]),
				"item_count": v["count"],
				"share_pct": flt((v["value"] / total_inventory_val * 100) if total_inventory_val > 0 else 0.0, 1),
				"sample_items": v["items"],
			}
			for k, v in buckets.items()
		]

		# 4. Fast-Moving vs Slow-Moving & Days of Inventory on Hand (DOH)
		# Calculate 30-day sales velocity
		thirty_days_ago = add_days(today_str, -30)
		velocity_data = frappe.db.sql(
			"""
			SELECT sii.item_code, SUM(sii.qty) as sold_30d
			FROM `tabSales Invoice Item` sii
			JOIN `tabSales Invoice` si ON si.name = sii.parent
			WHERE si.docstatus = 1 AND si.posting_date >= %s
			GROUP BY sii.item_code
			""",
			(thirty_days_ago,),
			as_dict=True,
		)
		vel_map = {v["item_code"]: flt(v["sold_30d"]) for v in velocity_data}

		turnover_items = []
		for item in ageing_items[:25]:
			sold = vel_map.get(item["item_code"], 0.0)
			daily_rate = sold / 30.0
			qty = flt(item["actual_qty"])
			doh = flt(qty / daily_rate, 1) if daily_rate > 0 else 999.0
			status = "Fast-Moving" if doh < 20 else ("Moderate" if doh <= 60 else "Slow-Moving")
			turnover_items.append({
				"item_code": item["item_code"],
				"item_name": item["item_name"],
				"category": item["item_group"],
				"qty_on_hand": qty,
				"sold_last_30d": sold,
				"days_on_hand": doh if doh < 999 else "No Recent Sales",
				"movement_status": status,
			})

		# 5. Dead Stock Items (Stock > 0 and 0 sales in 60+ days)
		sixty_ago = add_days(today_str, -60)
		dead_stock = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, i.item_group, b.actual_qty, b.stock_value, b.warehouse
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE b.actual_qty > 0 AND i.disabled = 0
			  AND b.item_code NOT IN (
				  SELECT DISTINCT sii.item_code
				  FROM `tabSales Invoice Item` sii
				  JOIN `tabSales Invoice` si ON si.name = sii.parent
				  WHERE si.docstatus = 1 AND si.posting_date >= %s
			  )
			ORDER BY b.stock_value DESC
			""",
			(sixty_ago,),
			as_dict=True,
		)

		dead_stock_summary = [
			{
				"item_code": d["item_code"],
				"item_name": d["item_name"],
				"category": d["item_group"],
				"actual_qty": flt(d["actual_qty"]),
				"stock_value": flt(d["stock_value"], 2),
				"warehouse": d["warehouse"],
				"suggested_action": "15-20% clearance discount or feature on display shelf",
			}
			for d in dead_stock
		]

		# 6. Pending Intake (PND- items from market visits awaiting specification)
		pending_intake = frappe.db.sql(
			"""
			SELECT b.item_code, i.item_name, b.actual_qty, b.stock_value, i.creation as intake_date
			FROM `tabBin` b
			JOIN `tabItem` i ON i.name = b.item_code
			WHERE b.item_code LIKE 'PND-%%' AND b.actual_qty > 0
			ORDER BY i.creation DESC
			""",
			as_dict=True,
		)

		pending_intake_list = [
			{
				"item_code": p["item_code"],
				"item_name": p["item_name"],
				"pending_qty": flt(p["actual_qty"]),
				"estimated_value": flt(p["stock_value"], 2),
				"intake_date": str(p["intake_date"])[:10],
			}
			for p in pending_intake
		]

		return respond({
			"success": True,
			"total_valuation": flt(total_inventory_val, 2),
			"category_distribution": [
				{
					"category": c["item_group"],
					"qty": flt(c["total_qty"]),
					"value": flt(c["total_value"], 2),
					"item_count": c["item_count"],
				}
				for c in category_stock
			],
			"warehouse_distribution": [
				{
					"warehouse": w["warehouse"],
					"qty": flt(w["total_qty"]),
					"value": flt(w["total_value"], 2),
					"item_count": w["item_count"],
				}
				for w in warehouse_stock
			],
			"stock_ageing": ageing_summary,
			"turnover_analysis": turnover_items,
			"dead_stock": {
				"total_dead_stock_items": len(dead_stock_summary),
				"total_tied_up_capital": flt(sum(d["stock_value"] for d in dead_stock_summary), 2),
				"items": dead_stock_summary[:15],
			},
			"pending_intake": {
				"total_pending_items": len(pending_intake_list),
				"total_pending_qty": flt(sum(p["pending_qty"] for p in pending_intake_list)),
				"total_pending_value": flt(sum(p["estimated_value"] for p in pending_intake_list), 2),
				"items": pending_intake_list,
			},
		})


# ==============================================================================
# PART 6: Purchasing & Market Analysis
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_purchasing_analytics(**kwargs: Any) -> dict[str, Any]:
	"""Wholesale market spending, vendor breakdown, landed expenses, and price trends."""
	data = parse_payload(payload=None, kwargs=kwargs)
	preset = data.get("preset") or "30d"
	from_date, to_date, comp_from, comp_to = resolve_date_range(preset, data.get("from_date"), data.get("to_date"))

	with as_admin():
		company = data.get("company") or discover_company()

		# Current purchasing invoices
		filters = {"docstatus": 1, "posting_date": ["between", [from_date, to_date]]}
		if company:
			filters["company"] = company

		current_pinvs = frappe.get_all(
			"Purchase Invoice",
			filters=filters,
			fields=["name", "supplier", "posting_date", "grand_total", "net_total", "total_taxes_and_charges", "is_return", "outstanding_amount"],
		)

		total_spend = sum(flt(p.grand_total) for p in current_pinvs if not p.is_return)
		total_returns = sum(abs(flt(p.grand_total)) for p in current_pinvs if p.is_return)
		net_spend = total_spend - total_returns

		# Comparison purchasing
		comp_filters = {"docstatus": 1, "posting_date": ["between", [comp_from, comp_to]]}
		if company:
			comp_filters["company"] = company
		comp_pinvs = frappe.get_all("Purchase Invoice", filters=comp_filters, fields=["grand_total", "is_return"])
		comp_spend = sum(flt(p.grand_total) for p in comp_pinvs if not p.is_return) - sum(abs(flt(p.grand_total)) for p in comp_pinvs if p.is_return)
		d_spend, p_spend, t_spend = get_delta_and_pct(net_spend, comp_spend)

		# Landed expenses (transport, porter, food from taxes and charges)
		total_landed = sum(flt(p.total_taxes_and_charges) for p in current_pinvs if not p.is_return)  # older memos
		total_landed += flt(frappe.db.sql(  # since 16 Nov: paid from Cash as a Journal Entry per memo
			"""select sum(total_debit) from `tabJournal Entry` where docstatus = 1 and posting_date between %s and %s
			and user_remark like 'Market expenses for purchase memo %%'""", (from_date, to_date))[0][0])

		# Vendor Breakdown
		vendor_map = defaultdict(lambda: {"total": 0.0, "invoices": 0, "outstanding": 0.0})
		for pinv in current_pinvs:
			s = pinv.supplier or "Unknown Vendor"
			amt = flt(pinv.grand_total) if not pinv.is_return else -abs(flt(pinv.grand_total))
			vendor_map[s]["total"] += amt
			vendor_map[s]["invoices"] += 1
			vendor_map[s]["outstanding"] += flt(pinv.outstanding_amount)

		vendor_breakdown = [
			{
				"vendor": k,
				"total_spent": flt(v["total"], 2),
				"invoice_count": v["invoices"],
				"outstanding_due": flt(v["outstanding"], 2),
				"share_pct": flt((v["total"] / net_spend * 100) if net_spend > 0 else 0.0, 1),
			}
			for k, v in sorted(vendor_map.items(), key=lambda x: x[1]["total"], reverse=True)
		]

		# Buying Price History Comparison (Recent purchase rates across suppliers)
		pinv_names = [p.name for p in current_pinvs if not p.is_return]
		price_history = []
		if pinv_names:
			p_items = frappe.db.sql(
				"""
				SELECT pii.item_code, pii.item_name, pi.supplier, pi.posting_date, pii.rate, pii.qty
				FROM `tabPurchase Invoice Item` pii
				JOIN `tabPurchase Invoice` pi ON pi.name = pii.parent
				WHERE pi.name IN %s
				ORDER BY pii.item_code, pi.posting_date DESC
				LIMIT 30
				""",
				(pinv_names,),
				as_dict=True,
			)
			for pi in p_items:
				price_history.append({
					"item_code": pi["item_code"],
					"item_name": pi["item_name"],
					"supplier": pi["supplier"],
					"date": str(pi["posting_date"]),
					"unit_rate": flt(pi["rate"], 2),
					"qty_purchased": flt(pi["qty"]),
				})

		return respond({
			"success": True,
			"period": {"from_date": from_date, "to_date": to_date},
			"summary": {
				"gross_spend": flt(total_spend, 2),
				"returns_value": flt(total_returns, 2),
				"net_spend": flt(net_spend, 2),
				"comp_spend": flt(comp_spend, 2),
				"spend_delta": d_spend,
				"spend_pct_change": p_spend,
				"spend_trend": t_spend,
				"invoice_count": len(current_pinvs),
				"landed_expenses": flt(total_landed, 2),
			},
			"vendor_breakdown": vendor_breakdown,
			"price_history": price_history,
		})


# ==============================================================================
# PART 7: Customer Intelligence & Loyalty
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customer_intelligence(**kwargs: Any) -> dict[str, Any]:
	"""Customer segmentation, VIPs, Loyalty program ROI & Halkhata dues ageing."""
	data = parse_payload(payload=None, kwargs=kwargs)
	preset = data.get("preset") or "30d"
	from_date, to_date, _, _ = resolve_date_range(preset, data.get("from_date"), data.get("to_date"))
	today = getdate(nowdate())
	today_str = str(today)

	with as_admin():
		company = data.get("company") or discover_company()

		# Total customers registered
		total_customers = frappe.db.count("Customer", {"disabled": 0})
		new_customers = frappe.db.count("Customer", {"disabled": 0, "creation": ["between", [from_date + " 00:00:00", to_date + " 23:59:59"]]})

		# Sales in period by customer
		inv_filters = {"docstatus": 1, "posting_date": ["between", [from_date, to_date]]}
		if company:
			inv_filters["company"] = company

		period_invoices = frappe.get_all(
			"Sales Invoice",
			filters=inv_filters,
			fields=["name", "customer", "customer_name", "grand_total", "is_return", "loyalty_points"],
		)

		cust_sales_map = defaultdict(lambda: {"revenue": 0.0, "visits": 0, "customer_name": ""})
		for inv in period_invoices:
			c = inv.customer or "Guest"
			amt = flt(inv.grand_total) if not inv.is_return else -abs(flt(inv.grand_total))
			cust_sales_map[c]["revenue"] += amt
			cust_sales_map[c]["visits"] += 1
			cust_sales_map[c]["customer_name"] = inv.customer_name or c

		# Active vs Inactive (no purchase in 60+ days)
		sixty_days_ago = add_days(today_str, -60)
		active_cust_count = len([c for c, v in cust_sales_map.items() if c != "Guest"])
		inactive_cust_count = max(0, total_customers - active_cust_count)

		# VIP Customers (Top Revenue)
		vips = [
			{
				"customer_id": c,
				"customer_name": v["customer_name"],
				"total_spent": flt(v["revenue"], 2),
				"visit_count": v["visits"],
				"avg_basket": flt((v["revenue"] / v["visits"]) if v["visits"] > 0 else 0.0, 2),
			}
			for c, v in sorted(cust_sales_map.items(), key=lambda x: x[1]["revenue"], reverse=True)
			if c != "Guest"
		][:10]

		# Loyalty Program Metrics
		lpe_issued = frappe.db.sql(
			"""
			SELECT SUM(loyalty_points) as total_issued
			FROM `tabLoyalty Point Entry`
			WHERE loyalty_points > 0 AND posting_date BETWEEN %s AND %s
			""",
			(from_date, to_date),
			as_dict=True,
		)
		pts_issued = flt(lpe_issued[0]["total_issued"]) if lpe_issued and lpe_issued[0]["total_issued"] else 0.0

		lpe_redeemed = frappe.db.sql(
			"""
			SELECT SUM(abs(loyalty_points)) as total_redeemed
			FROM `tabLoyalty Point Entry`
			WHERE loyalty_points < 0 AND posting_date BETWEEN %s AND %s
			""",
			(from_date, to_date),
			as_dict=True,
		)
		pts_redeemed = flt(lpe_redeemed[0]["total_redeemed"]) if lpe_redeemed and lpe_redeemed[0]["total_redeemed"] else 0.0

		# Total outstanding loyalty liability
		tot_pts_res = frappe.db.sql("SELECT SUM(loyalty_points) as net_points FROM `tabLoyalty Point Entry`", as_dict=True)
		tot_points = flt(tot_pts_res[0]["net_points"]) if tot_pts_res and tot_pts_res[0]["net_points"] else 0.0
		# Standard Tillpost conversion: 1 point = ৳1.00
		loyalty_liability_bdt = tot_points * 1.0

		# Halkhata Dues Ageing (0-15, 16-30, 31-60, 60+ days)
		open_invoices = frappe.get_all(
			"Sales Invoice",
			filters={"docstatus": 1, "outstanding_amount": [">", 0]},
			fields=["name", "customer", "customer_name", "posting_date", "outstanding_amount"],
		)

		halkhata_buckets = {
			"0_15": {"label": "0 - 15 Days", "total": 0.0, "count": 0},
			"16_30": {"label": "16 - 30 Days", "total": 0.0, "count": 0},
			"31_60": {"label": "31 - 60 Days", "total": 0.0, "count": 0},
			"60_plus": {"label": "60+ Days", "total": 0.0, "count": 0},
		}

		for inv in open_invoices:
			age = (today - getdate(inv.posting_date)).days
			out = flt(inv.outstanding_amount)
			if age <= 15:
				halkhata_buckets["0_15"]["total"] += out
				halkhata_buckets["0_15"]["count"] += 1
			elif age <= 30:
				halkhata_buckets["16_30"]["total"] += out
				halkhata_buckets["16_30"]["count"] += 1
			elif age <= 60:
				halkhata_buckets["31_60"]["total"] += out
				halkhata_buckets["31_60"]["count"] += 1
			else:
				halkhata_buckets["60_plus"]["total"] += out
				halkhata_buckets["60_plus"]["count"] += 1

		total_halkhata = sum(b["total"] for b in halkhata_buckets.values())
		halkhata_summary = [
			{
				"bucket": k,
				"label": v["label"],
				"total": flt(v["total"], 2),
				"count": v["count"],
				"share_pct": flt((v["total"] / total_halkhata * 100) if total_halkhata > 0 else 0.0, 1),
			}
			for k, v in halkhata_buckets.items()
		]

		return respond({
			"success": True,
			"customer_overview": {
				"total_registered": total_customers,
				"new_in_period": new_customers,
				"active_customers": active_cust_count,
				"inactive_customers": inactive_cust_count,
			},
			"vip_customers": vips,
			"loyalty_metrics": {
				"points_issued": pts_issued,
				"points_redeemed": pts_redeemed,
				"total_points_outstanding": tot_points,
				"liability_bdt": flt(loyalty_liability_bdt, 2),
			},
			"halkhata_ageing": {
				"total_outstanding": flt(total_halkhata, 2),
				"buckets": halkhata_summary,
			},
		})


# ==============================================================================
# PART 8: Financial Health & Accounting Statements
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_financial_health(**kwargs: Any) -> dict[str, Any]:
	"""Financial statements (P&L, Balance Sheet, Cash Flow) from native ERPNext GL entries."""
	data = parse_payload(payload=None, kwargs=kwargs)
	preset = data.get("preset") or "this_month"
	from_date, to_date, _, _ = resolve_date_range(preset, data.get("from_date"), data.get("to_date"))

	with as_admin():
		company = data.get("company") or discover_company()

		# 1. Profit & Loss: Revenue, COGS, Expenses, Net Profit
		gl_pnl = frappe.db.sql(
			"""
			SELECT a.root_type, a.account_name, SUM(gl.credit - gl.debit) as net_amount
			FROM `tabGL Entry` gl
			JOIN `tabAccount` a ON a.name = gl.account
			WHERE gl.is_cancelled = 0 AND gl.posting_date BETWEEN %s AND %s
			  AND a.root_type IN ('Income', 'Expense')
			GROUP BY a.root_type, a.account_name
			""",
			(from_date, to_date),
			as_dict=True,
		)

		total_income = 0.0
		total_expense = 0.0
		operating_expenses = []

		for entry in gl_pnl:
			if entry["root_type"] == "Income":
				total_income += flt(entry["net_amount"])
			elif entry["root_type"] == "Expense":
				# Debit - credit for expense
				exp_amt = -flt(entry["net_amount"])
				total_expense += exp_amt
				operating_expenses.append({
					"account": entry["account_name"],
					"amount": flt(exp_amt, 2),
				})

		net_profit = flt(total_income - total_expense, 2)

		# 2. Balance Sheet: Assets, Liabilities, Equity
		gl_bs = frappe.db.sql(
			"""
			SELECT a.root_type, SUM(gl.debit - gl.credit) as balance
			FROM `tabGL Entry` gl
			JOIN `tabAccount` a ON a.name = gl.account
			WHERE gl.is_cancelled = 0 AND gl.posting_date <= %s
			  AND a.root_type IN ('Asset', 'Liability', 'Equity')
			GROUP BY a.root_type
			""",
			(to_date,),
			as_dict=True,
		)

		bs_map = {r["root_type"]: flt(r["balance"]) for r in gl_bs}
		total_assets = flt(bs_map.get("Asset", 0.0), 2)
		total_liabilities = flt(-bs_map.get("Liability", 0.0), 2)
		total_equity = flt(-bs_map.get("Equity", 0.0), 2)

		# 3. Cash Flow: Net Cash & Bank Movements
		cash_gl = frappe.db.sql(
			"""
			SELECT SUM(gl.debit - gl.credit) as net_cash
			FROM `tabGL Entry` gl
			JOIN `tabAccount` a ON a.name = gl.account
			WHERE gl.is_cancelled = 0 AND gl.posting_date BETWEEN %s AND %s
			  AND (a.account_type IN ('Cash', 'Bank') OR a.account_name LIKE '%%Cash%%' OR a.account_name LIKE '%%Bank%%')
			""",
			(from_date, to_date),
			as_dict=True,
		)
		net_cash_flow = flt(cash_gl[0]["net_cash"]) if cash_gl and cash_gl[0]["net_cash"] else 0.0

		# Plain-Language Business Translation for the shop owner
		if net_profit >= 0:
			summary_text = (
				f"Your business generated a net profit of ৳{net_profit:,.2f} in this period. "
				f"Total income was ৳{total_income:,.2f} against ৳{total_expense:,.2f} in operating costs and COGS. "
				f"Net cash flow changed by ৳{net_cash_flow:,.2f}."
			)
		else:
			summary_text = (
				f"Your business had a net loss of ৳{abs(net_profit):,.2f} in this period. "
				f"Operating expenses and COGS (৳{total_expense:,.2f}) exceeded recorded income (৳{total_income:,.2f})."
			)

		return respond({
			"success": True,
			"period": {"from_date": from_date, "to_date": to_date},
			"pnl": {
				"total_income": flt(total_income, 2),
				"total_expense": flt(total_expense, 2),
				"net_profit": net_profit,
				"operating_expenses": operating_expenses,
			},
			"balance_sheet": {
				"total_assets": total_assets,
				"total_liabilities": total_liabilities,
				"total_equity": total_equity,
			},
			"cash_flow": {
				"net_cash_flow": flt(net_cash_flow, 2),
			},
			"business_explanation": summary_text,
		})


# ==============================================================================
# PART 9: Data Health & Diagnostics
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_data_health_diagnostics(**kwargs: Any) -> dict[str, Any]:
	"""Audit system for missing buying prices, negative stock, and data anomalies."""
	with as_admin():
		diagnostics = []

		# 1. Missing Valuation Rate on active items
		missing_val = frappe.db.sql(
			"""
			SELECT item_code, item_name, item_group
			FROM `tabItem`
			WHERE disabled = 0 AND is_stock_item = 1 AND (valuation_rate IS NULL OR valuation_rate <= 0)
			LIMIT 10
			""",
			as_dict=True,
		)
		if missing_val:
			diagnostics.append({
				"code": "MISSING_VALUATION_RATE",
				"severity": "Warning",
				"title": f"{len(missing_val)} Items Missing Valuation / Buying Rate",
				"description": "Stock valuation and COGS calculations may be distorted for items without standard rates.",
				"affected_count": len(missing_val),
				"sample_items": [m["item_code"] for m in missing_val],
				"action_label": "Update Item Rates",
				"action_target": "item_master",
			})

		# 2. Negative Stock Balances
		negative_bins = frappe.db.sql(
			"""
			SELECT item_code, warehouse, actual_qty
			FROM `tabBin`
			WHERE actual_qty < 0
			LIMIT 10
			""",
			as_dict=True,
		)
		if negative_bins:
			diagnostics.append({
				"code": "NEGATIVE_STOCK",
				"severity": "Critical",
				"title": f"{len(negative_bins)} Items with Negative Stock Balances",
				"description": "Physical inventory does not match ledger entries. Discrepancy requires reconciliation.",
				"affected_count": len(negative_bins),
				"sample_items": [f"{n['item_code']} ({flt(n['actual_qty']):.0f} in {n['warehouse']})" for n in negative_bins],
				"action_label": "Create Stock Reconciliation",
				"action_target": "stock_reconciliation",
			})

		# 3. Unallocated Pending Market Purchases (PND- items)
		pnd_unallocated = frappe.db.sql(
			"""
			SELECT item_code, actual_qty
			FROM `tabBin`
			WHERE item_code LIKE 'PND-%%' AND actual_qty > 0
			LIMIT 10
			""",
			as_dict=True,
		)
		if pnd_unallocated:
			diagnostics.append({
				"code": "UNALLOCATED_INTAKE",
				"severity": "Info",
				"title": f"{len(pnd_unallocated)} Pending Market Purchase Batches Unallocated",
				"description": "Intake items require variant/size specification before they can be sold.",
				"affected_count": len(pnd_unallocated),
				"sample_items": [p["item_code"] for p in pnd_unallocated],
				"action_label": "Complete Intake",
				"action_target": "purchasing_intake",
			})

		# 4. Loyalty Points without linked invoice
		unlinked_loyalty = frappe.db.sql(
			"""
			SELECT name, customer, loyalty_points
			FROM `tabLoyalty Point Entry`
			WHERE (invoice IS NULL OR invoice = '') AND loyalty_points != 0
			LIMIT 10
			""",
			as_dict=True,
		)
		if unlinked_loyalty:
			diagnostics.append({
				"code": "UNLINKED_LOYALTY",
				"severity": "Warning",
				"title": f"{len(unlinked_loyalty)} Loyalty Point Entries Unlinked to Invoices",
				"description": "Point adjustments made without explicit Sales Invoice linkage.",
				"affected_count": len(unlinked_loyalty),
				"sample_items": [l["name"] for l in unlinked_loyalty],
				"action_label": "Review Loyalty Audit",
				"action_target": "loyalty_ledger",
			})

		return respond({
			"success": True,
			"diagnostics": diagnostics,
			"healthy": len(diagnostics) == 0,
		})


# ==============================================================================
# PART 11: Export & Sharing (CSV / Excel Format)
# ==============================================================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def export_report_csv(**kwargs: Any) -> Any:
	"""Export report data in standard CSV format with active filters in header."""
	data = parse_payload(payload=None, kwargs=kwargs)
	report_type = data.get("report_type") or "sales"
	from_date, to_date, _, _ = resolve_date_range(data.get("preset"), data.get("from_date"), data.get("to_date"))

	output = io.StringIO()
	writer = csv.writer(output)

	# Metadata header
	writer.writerow(["Tillpost Business Intelligence Report"])
	writer.writerow(["Report Type", report_type.upper()])
	writer.writerow(["Date Range", f"{from_date} to {to_date}"])
	writer.writerow(["Generated At", nowdate()])
	writer.writerow([])

	with as_admin():
		if report_type == "sales":
			writer.writerow(["Date", "Invoice / Ref", "Customer", "Grand Total (BDT)", "Status"])
			invoices = frappe.get_all(
				"Sales Invoice",
				filters={"docstatus": 1, "posting_date": ["between", [from_date, to_date]]},
				fields=["posting_date", "name", "customer_name", "grand_total", "status"],
			)
			for inv in invoices:
				writer.writerow([inv.posting_date, inv.name, inv.customer_name, flt(inv.grand_total, 2), inv.status])

		elif report_type == "inventory":
			writer.writerow(["Item Code", "Item Name", "Category", "Warehouse", "In Stock Qty", "Stock Value (BDT)"])
			bins = frappe.db.sql(
				"""
				SELECT b.item_code, i.item_name, i.item_group, b.warehouse, b.actual_qty, b.stock_value
				FROM `tabBin` b
				JOIN `tabItem` i ON i.name = b.item_code
				WHERE i.disabled = 0
				ORDER BY b.stock_value DESC
				""",
				as_dict=True,
			)
			for b in bins:
				writer.writerow([b["item_code"], b["item_name"], b["item_group"], b["warehouse"], flt(b["actual_qty"]), flt(b["stock_value"], 2)])

		csv_content = output.getvalue()
		frappe.response["result"] = csv_content
		frappe.response["type"] = "csv"
		frappe.response["doctype"] = f"Tillpost_{report_type}_report_{from_date}_{to_date}"
		return respond({
			"success": True,
			"csv_data": csv_content,
			"filename": f"tillpost_{report_type}_{from_date}_{to_date}.csv",
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_vat_report(**kwargs: Any) -> dict[str, Any]:
	"""VAT collected in a period (for the VAT return): total from the invoices' VAT rows, split by rate."""
	data = parse_payload(payload=None, kwargs=kwargs)
	from_date, to_date, _, _ = resolve_date_range(data.get("preset") or "this_month", data.get("from_date"), data.get("to_date"))
	with as_admin():
		company = data.get("company") or discover_company()
		total = frappe.db.sql(
			"""select ifnull(sum(t.tax_amount), 0), count(distinct si.name) from `tabSales Taxes and Charges` t
			join `tabSales Invoice` si on si.name = t.parent and t.parenttype = 'Sales Invoice'
			where si.docstatus = 1 and si.company = %s and si.posting_date between %s and %s and t.description = 'VAT'""",
			(company, from_date, to_date),
		)[0]
		rows = frappe.db.sql(
			"""select itt.title, sum(sii.net_amount) from `tabSales Invoice Item` sii
			join `tabSales Invoice` si on si.name = sii.parent
			join `tabItem Tax Template` itt on itt.name = sii.item_tax_template
			where si.docstatus = 1 and si.company = %s and si.posting_date between %s and %s and itt.title like 'VAT %%'
			group by itt.title""",
			(company, from_date, to_date),
		)
	# The invoices' VAT rows are what was really charged; split that total across rates by each rate's share.
	parts = [(flt(title.removeprefix("VAT ").rstrip("%")), flt(base)) for title, base in rows]
	weight = sum(rate * base for rate, base in parts) or 1
	by_rate = [{"rate": rate, "taxable": flt(base, 2), "vat": flt(flt(total[0]) * rate * base / weight, 2)} for rate, base in parts]
	return respond({
		"success": True, "from_date": from_date, "to_date": to_date,
		"total_vat": flt(total[0], 2), "invoices": int(total[1] or 0),
		"by_rate": sorted(by_rate, key=lambda r: r["rate"]),
	})

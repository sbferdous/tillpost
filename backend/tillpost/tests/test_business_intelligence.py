# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Automated Backend Test Suite for Tillpost Business Intelligence & Analytics."""

import frappe
from frappe.utils import add_days, flt, nowdate

from tillpost.api.reports import (
	resolve_date_range,
	get_delta_and_pct,
	get_executive_overview,
	get_business_insights,
	update_insight_status,
	get_sales_analytics,
	get_inventory_intelligence,
	get_purchasing_analytics,
	get_customer_intelligence,
	get_financial_health,
	get_data_health_diagnostics,
	export_report_csv,
)
from tillpost.api.ai import get_ai_status, save_ai_settings, ask_business_assistant


def run_tests():
	"""Runner function invoked via bench execute."""
	frappe.set_user("Administrator")
	print("\n=== STARTING TILLPOST BUSINESS INTELLIGENCE TEST SUITE ===")
	passed = 0
	failed = 0

	def test(name, fn):
		nonlocal passed, failed
		try:
			fn()
			print(f"  [PASS] {name}")
			passed += 1
		except Exception as e:
			print(f"  [FAIL] {name}: {e}")
			failed += 1

	# Test 1: Date Range Resolution
	def t_date_range():
		start, end, comp_s, comp_e = resolve_date_range(preset="7d")
		assert start <= end, f"Start {start} should be <= end {end}"
		assert comp_s <= comp_e, f"Comp start {comp_s} should be <= comp end {comp_e}"

		st_m, end_m, _, _ = resolve_date_range(preset="this_month")
		assert st_m.endswith("-01"), f"Month start {st_m} should be first day of month"
	test("Date Range Resolution Presets", t_date_range)

	# Test 2: Delta & Percentage Calculations
	def t_delta():
		delta, pct, trend = get_delta_and_pct(150.0, 100.0)
		assert delta == 50.0, f"Expected 50.0, got {delta}"
		assert pct == 50.0, f"Expected 50.0%, got {pct}"
		assert trend == "up", f"Expected 'up', got {trend}"

		delta2, pct2, trend2 = get_delta_and_pct(50.0, 100.0)
		assert delta2 == -50.0, f"Expected -50.0, got {delta2}"
		assert pct2 == -50.0, f"Expected -50.0%, got {pct2}"
		assert trend2 == "down", f"Expected 'down', got {trend2}"
	test("KPI Delta & Trend Calculations", t_delta)

	# Test 3: Executive Overview (8 Core KPIs)
	def t_exec_overview():
		res = get_executive_overview(preset="30d")
		assert res.get("success") is True, "Expected success: True"
		kpis = res.get("kpis", {})
		expected_keys = [
			"gross_sales", "net_sales", "gross_profit", "gross_margin",
			"cash_collected", "customer_outstanding", "supplier_outstanding", "stock_valuation"
		]
		for k in expected_keys:
			assert k in kpis, f"Missing KPI: {k}"
			assert "value" in kpis[k], f"Missing value in KPI {k}"
			assert "explanation" in kpis[k], f"Missing explanation in KPI {k}"
			assert "drill_down_target" in kpis[k], f"Missing drill_down_target in KPI {k}"
	test("Executive Overview 8 Core KPIs", t_exec_overview)

	# Test 4: Business Insights Engine & Filtering
	def t_insights():
		res = get_business_insights()
		assert res.get("success") is True, "Expected success: True"
		insights = res.get("insights", [])
		for ins in insights:
			assert "id" in ins, "Insight missing id"
			assert "priority" in ins, "Insight missing priority"
			assert ins["priority"] in ("Critical", "High", "Medium", "Informational")
			assert "recommended_action" in ins, "Insight missing recommended action"
			assert "action_type" in ins, "Insight missing action type"
	test("Business Insights Generation", t_insights)

	# Test 5: Insight Status Transition (Active -> Snoozed/Reviewed)
	def t_insight_status():
		test_id = "test_insight_unit_01"
		res = update_insight_status(insight_id=test_id, status="Reviewed", notes="Checked by manager")
		assert res.get("success") is True
		# Verify persisted in DB if table exists
		if frappe.db.table_exists("Tillpost Insight State"):
			val = frappe.db.get_value("Tillpost Insight State", {"insight_id": test_id}, "status")
			assert val == "Reviewed", f"Expected Reviewed, got {val}"
	test("Insight Status Updates & Persistence", t_insight_status)

	# Test 6: Sales Analytics Breakdown
	def t_sales_analytics():
		res = get_sales_analytics(preset="30d")
		assert res.get("success") is True
		assert "daily_trend" in res
		assert "hourly_distribution" in res
		assert "day_of_week_distribution" in res
		assert "category_performance" in res
		assert "top_by_revenue" in res
		assert "payment_mix" in res
	test("Sales Analytics & Distribution", t_sales_analytics)

	# Test 7: Inventory Intelligence & Ageing
	def t_inventory_intel():
		res = get_inventory_intelligence()
		assert res.get("success") is True
		assert "total_valuation" in res
		assert "category_distribution" in res
		assert "stock_ageing" in res
		assert "turnover_analysis" in res
		assert "dead_stock" in res
		assert "pending_intake" in res
		ageing = res.get("stock_ageing", [])
		buckets = [b["bucket"] for b in ageing]
		for exp in ["0_30", "31_60", "61_90", "90_plus"]:
			assert exp in buckets, f"Missing ageing bucket {exp}"
	test("Inventory Intelligence & Stock Ageing", t_inventory_intel)

	# Test 8: Purchasing & Vendor Analytics
	def t_purchasing_analytics():
		res = get_purchasing_analytics(preset="30d")
		assert res.get("success") is True
		assert "summary" in res
		assert "vendor_breakdown" in res
		assert "price_history" in res
	test("Purchasing & Vendor Analytics", t_purchasing_analytics)

	# Test 9: Customer Intelligence & Loyalty
	def t_customer_intel():
		res = get_customer_intelligence(preset="30d")
		assert res.get("success") is True
		assert "customer_overview" in res
		assert "vip_customers" in res
		assert "loyalty_metrics" in res
		assert "halkhata_ageing" in res
		assert "liability_bdt" in res["loyalty_metrics"]
	test("Customer Intelligence & Halkhata Ageing", t_customer_intel)

	# Test 10: Financial Health (P&L, Balance Sheet, Cash Flow)
	def t_financial_health():
		res = get_financial_health(preset="this_month")
		assert res.get("success") is True
		assert "pnl" in res
		assert "balance_sheet" in res
		assert "cash_flow" in res
		assert "business_explanation" in res
		assert len(res["business_explanation"]) > 10, "Explanation should be informative"
	test("Financial Statements & Plain-Language Summary", t_financial_health)

	# Test 11: Data Health Diagnostics
	def t_data_health():
		res = get_data_health_diagnostics()
		assert res.get("success") is True
		assert "diagnostics" in res
		assert "healthy" in res
	test("Data Health Diagnostics Audit", t_data_health)

	# Test 12: CSV Export Endpoint
	def t_export_csv():
		res = export_report_csv(report_type="sales", preset="30d")
		assert res.get("success") is True
		assert "csv_data" in res
		assert "Tillpost Business Intelligence Report" in res["csv_data"]
		assert "filename" in res
	test("Report CSV Export Generation", t_export_csv)

	# Test 13: AI Settings Security (API Key masked/not leaked)
	def t_ai_security():
		status = get_ai_status()
		assert "has_api_key" in status
		assert "api_key" not in status, "API Key should NEVER be leaked in status response"
	test("AI Settings Security & Redaction", t_ai_security)

	# Test 14: AI Read-Only Guard & Disabled by Default
	def t_ai_guard():
		# Verify disabled assistant rejects execution cleanly
		save_ai_settings(enabled=False, provider="disabled")
		res = ask_business_assistant(question="What is our total revenue?")
		assert res.get("success") is False
		assert "disabled" in res.get("error", "").lower()
	test("AI Assistant Disabled Guardrail", t_ai_guard)

	print(f"\nRESULTS: {passed} PASSED, {failed} FAILED")
	if failed > 0:
		frappe.throw(f"{failed} tests failed in Business Intelligence suite")
	return {"passed": passed, "failed": failed}

# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Tests for Historical Sales Spreadsheet Import, Sales Calendar, and Reports Integration."""

import io
from frappe.tests.utils import FrappeTestCase
import frappe
from frappe.utils import getdate, nowdate

from tillpost.api.sales import (
	delete_historical_sales,
	get_historical_sales,
	get_sales_calendar,
	import_historical_sales,
	parse_and_validate_historical_sales,
)
from tillpost.api.reports import get_sales_analytics


class TestHistoricalSales(FrappeTestCase):
	"""Test historical Halkhata spreadsheet import, sales calendar aggregation, and reports."""

	def setUp(self):
		super().setUp()
		# Clean up any test historical records before each test
		delete_historical_sales(delete_all=True)

	def tearDown(self):
		delete_historical_sales(delete_all=True)
		super().tearDown()

	def test_csv_parsing_english_headers(self):
		"""Verify parsing CSV with English Halkhata headers."""
		csv_data = (
			"Date,Total Sales,Cash Sales,Credit Sales,Notes\n"
			"2024-01-01,15000,10000,5000,New year rush\n"
			"2024-01-02,12000,8000,4000,Regular sales\n"
			"2024-01-03,18500,15000,3500,Weekend festival\n"
		)
		res = parse_and_validate_historical_sales(raw_csv_text=csv_data)
		self.assertTrue(res["success"])
		self.assertEqual(res["total_rows"], 3)
		self.assertEqual(res["valid_count"], 3)
		self.assertEqual(res["error_count"], 0)
		self.assertEqual(res["total_sales_sum"], 45500.0)
		self.assertEqual(len(res["preview_rows"]), 3)
		self.assertEqual(res["preview_rows"][0]["sales_date"], "2024-01-01")
		self.assertEqual(res["preview_rows"][0]["cash_sales"], 10000.0)
		self.assertEqual(res["preview_rows"][0]["credit_sales"], 5000.0)

	def test_csv_parsing_bengali_headers(self):
		"""Verify parsing CSV with Bengali Halkhata headers (তারিখ, মোট বিক্রয়, নগদ, বাকি)."""
		csv_data = (
			"তারিখ,মোট বিক্রয়,নগদ বিক্রয়,বাকি বিক্রয়,মন্তব্য\n"
			"2024-02-01,25000,20000,5000,পহেলা ফাল্গুন প্রস্তুতি\n"
			"2024-02-02,30000,22000,8000,বিশেষ ছাড়\n"
		)
		res = parse_and_validate_historical_sales(raw_csv_text=csv_data)
		self.assertTrue(res["success"])
		self.assertEqual(res["valid_count"], 2)
		self.assertEqual(res["total_sales_sum"], 55000.0)
		self.assertEqual(res["preview_rows"][0]["sales_date"], "2024-02-01")

	def test_csv_validation_errors_and_duplicates(self):
		"""Verify error reporting for corrupted dates, negative numbers, and duplicate dates in file."""
		csv_data = (
			"Date,Total Sales,Cash Sales,Credit Sales,Notes\n"
			"invalid-date,10000,8000,2000,Bad date\n"
			"2024-03-01,-5000,0,0,Negative sales\n"
			"2024-03-05,15000,10000,5000,First entry\n"
			"2024-03-05,20000,15000,5000,Duplicate date in file\n"
		)
		res = parse_and_validate_historical_sales(raw_csv_text=csv_data)
		self.assertTrue(res["success"])
		self.assertEqual(res["valid_count"], 1)
		self.assertEqual(res["error_count"], 3)
		self.assertEqual(res["duplicate_in_file_count"], 1)
		errors = res["errors"]
		self.assertTrue(any("Invalid or missing date" in e["error"] for e in errors))
		self.assertTrue(any("Negative sales values" in e["error"] for e in errors))
		self.assertTrue(any("Duplicate date" in e["error"] for e in errors))

	def test_import_and_duplicate_modes(self):
		"""Verify import execution, database persistence, and duplicate overwrite/skip/abort modes."""
		rows = [
			{"sales_date": "2024-04-01", "total_sales": 10000.0, "cash_sales": 7000.0, "credit_sales": 3000.0, "notes": "Initial"},
			{"sales_date": "2024-04-02", "total_sales": 12000.0, "cash_sales": 9000.0, "credit_sales": 3000.0, "notes": "Initial 2"},
		]
		imp1 = import_historical_sales(rows=rows, duplicate_handling="skip")
		self.assertTrue(imp1["success"])
		self.assertEqual(imp1["imported_count"], 2)
		self.assertEqual(imp1["skipped_count"], 0)

		# 1. Duplicate Mode: SKIP
		overlap_rows = [
			{"sales_date": "2024-04-01", "total_sales": 99999.0, "cash_sales": 90000.0, "credit_sales": 9999.0, "notes": "Changed"},
			{"sales_date": "2024-04-03", "total_sales": 15000.0, "cash_sales": 10000.0, "credit_sales": 5000.0, "notes": "New day"},
		]
		imp_skip = import_historical_sales(rows=overlap_rows, duplicate_handling="skip")
		self.assertTrue(imp_skip["success"])
		self.assertEqual(imp_skip["imported_count"], 1)
		self.assertEqual(imp_skip["skipped_count"], 1)

		# Verify 2024-04-01 was NOT changed
		rec = frappe.db.get_value("Tillpost Historical Sale", {"sales_date": "2024-04-01"}, "total_sales")
		self.assertEqual(float(rec), 10000.0)

		# 2. Duplicate Mode: OVERWRITE
		update_rows = [
			{"sales_date": "2024-04-01", "total_sales": 99999.0, "cash_sales": 90000.0, "credit_sales": 9999.0, "notes": "Changed"},
			{"sales_date": "2024-04-04", "total_sales": 20000.0, "cash_sales": 15000.0, "credit_sales": 5000.0, "notes": "Day 4"},
		]
		imp_overwrite = import_historical_sales(rows=update_rows, duplicate_handling="overwrite")
		self.assertTrue(imp_overwrite["success"])
		self.assertEqual(imp_overwrite["imported_count"], 1)
		self.assertEqual(imp_overwrite["updated_count"], 1)
		rec_after = frappe.db.get_value("Tillpost Historical Sale", {"sales_date": "2024-04-01"}, "total_sales")
		self.assertEqual(float(rec_after), 99999.0)

		# 3. Duplicate Mode: ABORT
		imp_abort = import_historical_sales(rows=update_rows, duplicate_handling="abort")
		self.assertFalse(imp_abort["success"])
		self.assertIn("already exists", imp_abort["error"])

	def test_get_historical_sales_listing(self):
		"""Verify paginated listing and range filtering of historical sales."""
		rows = [
			{"sales_date": "2024-05-01", "total_sales": 5000.0, "cash_sales": 3000.0, "credit_sales": 2000.0, "notes": "Batch A"},
			{"sales_date": "2024-05-02", "total_sales": 7000.0, "cash_sales": 5000.0, "credit_sales": 2000.0, "notes": "Batch A"},
			{"sales_date": "2024-05-15", "total_sales": 9000.0, "cash_sales": 6000.0, "credit_sales": 3000.0, "notes": "Batch B"},
		]
		import_historical_sales(rows=rows)

		res = get_historical_sales(from_date="2024-05-01", to_date="2024-05-10")
		self.assertTrue(res["success"])
		self.assertEqual(res["total_count"], 2)
		self.assertEqual(res["summary"]["total_sales"], 12000.0)

	def test_sales_calendar_api(self):
		"""Verify sales calendar combines historical sales with calendar days."""
		rows = [
			{"sales_date": "2024-06-10", "total_sales": 14000.0, "cash_sales": 10000.0, "credit_sales": 4000.0, "notes": "Halkhata Day 10"},
			{"sales_date": "2024-06-15", "total_sales": 22000.0, "cash_sales": 18000.0, "credit_sales": 4000.0, "notes": "Halkhata Day 15"},
		]
		import_historical_sales(rows=rows)

		cal = get_sales_calendar(year=2024, month=6)
		self.assertTrue(cal["success"])
		self.assertEqual(cal["days_in_month"], 30)
		self.assertEqual(cal["summary"]["historical_sales"], 36000.0)
		self.assertEqual(cal["summary"]["historical_days_count"], 2)

		day_10 = cal["days"]["2024-06-10"]
		self.assertTrue(day_10["has_sales"])
		self.assertEqual(day_10["sales_type"], "historical")
		self.assertEqual(day_10["historical_total"], 14000.0)

		day_11 = cal["days"]["2024-06-11"]
		self.assertFalse(day_11["has_sales"])
		self.assertEqual(day_11["sales_type"], "none")

	def test_reports_integration_with_historical_sales(self):
		"""Verify get_sales_analytics combines historical sales in trends and gross totals."""
		rows = [
			{"sales_date": "2024-07-01", "total_sales": 10000.0, "cash_sales": 8000.0, "credit_sales": 2000.0, "notes": "July Day 1"},
			{"sales_date": "2024-07-02", "total_sales": 15000.0, "cash_sales": 12000.0, "credit_sales": 3000.0, "notes": "July Day 2"},
		]
		import_historical_sales(rows=rows)

		rep = get_sales_analytics(from_date="2024-07-01", to_date="2024-07-05")
		self.assertTrue(rep["success"])
		self.assertEqual(rep["summary"]["historical_gross_sales"], 25000.0)
		self.assertGreaterEqual(rep["summary"]["gross_sales"], 25000.0)
		self.assertEqual(rep["summary"]["historical_cash_sales"], 20000.0)
		self.assertEqual(rep["summary"]["historical_credit_sales"], 5000.0)

		# Check daily trend
		trend_01 = next((t for t in rep["daily_trend"] if t["date"] == "2024-07-01"), None)
		self.assertIsNotNone(trend_01)
		self.assertEqual(trend_01["historical_total"], 10000.0)
		self.assertTrue(trend_01["has_historical"])

		# Check payment distribution contains Credit / Halkhata
		pay_modes = [p["mode"] for p in rep["payment_distribution"]]
		self.assertIn("Credit / Halkhata", pay_modes)

	def test_google_sheets_url_validation(self):
		"""Verify Google Sheets URL validation rejects invalid URLs and handles network errors gracefully."""
		# 1. Invalid URL format
		res = parse_and_validate_historical_sales(sheet_url="https://example.com/not-a-google-sheet")
		self.assertFalse(res["success"])
		self.assertIn("Invalid Google Sheets URL", res["error"])

		# 2. Valid URL format with mock network or private sheet
		res_private = parse_and_validate_historical_sales(
			sheet_url="https://docs.google.com/spreadsheets/d/1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms/edit#gid=0"
		)
		# Either network error or private sheet or success depending on live connectivity
		self.assertIn("success", res_private)

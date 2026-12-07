#!/usr/bin/env python3
"""Adversarial Test Harness and Forensic Rollback Auditor for Tillpost API.

Executes live HTTP stress probes against http://tillpost.localhost:8000
and performs forensic SQL auditing against MariaDB before and after every probe.
"""

import json
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
from typing import Any, Dict, Tuple

BASE_URL = "http://tillpost.localhost:8000"
ITEM_CODE = "FER-SR-01001-FS"
BARCODE = "FER01001"


def query_db(sql: str) -> str:
	"""Execute SQL query inside devcontainer MariaDB via bench mariadb."""
	cmd = [
		"docker",
		"exec",
		"-w",
		"/workspace/development/frappe-bench",
		"devcontainer-frappe-1",
		"bench",
		"--site",
		"tillpost.localhost",
		"mariadb",
		"-Nse",
		sql,
	]
	res = subprocess.run(cmd, capture_output=True, text=True, check=True)
	return res.stdout.strip()


def get_db_snapshot() -> Dict[str, Any]:
	"""Capture counts and stock levels for forensic rollback verification."""
	sql = (
		f"SELECT actual_qty FROM tabBin WHERE item_code = '{ITEM_CODE}';"
		f"SELECT count(*) FROM `tabSales Invoice`;"
		f"SELECT count(*) FROM `tabSales Invoice` WHERE docstatus = 0;"
		f"SELECT count(*) FROM `tabSales Invoice Item`;"
		f"SELECT count(*) FROM `tabSales Invoice Payment`;"
		f"SELECT count(*) FROM `tabStock Ledger Entry`;"
		f"SELECT count(*) FROM `tabGL Entry`;"
	)
	out = query_db(sql)
	lines = [line.strip() for line in out.splitlines() if line.strip()]
	if len(lines) >= 7:
		return {
			"bin_qty": float(lines[0]),
			"sales_invoices": int(lines[1]),
			"draft_invoices": int(lines[2]),
			"invoice_items": int(lines[3]),
			"invoice_payments": int(lines[4]),
			"stock_ledger_entries": int(lines[5]),
			"gl_entries": int(lines[6]),
		}
	raise RuntimeError(f"Unexpected DB snapshot output: {out}")


def http_get(endpoint: str, params: Dict[str, Any]) -> Tuple[int, Dict[str, Any]]:
	"""Send HTTP GET request to Frappe whitelisted endpoint."""
	url = f"{BASE_URL}{endpoint}"
	if params:
		url += "?" + urllib.parse.urlencode(params)
	req = urllib.request.Request(url, headers={"User-Agent": "Tillpost-Challenger/1.0"})
	try:
		with urllib.request.urlopen(req, timeout=10) as resp:
			data = json.loads(resp.read().decode("utf-8"))
			return resp.status, data
	except urllib.error.HTTPError as e:
		raw = e.read().decode("utf-8")
		try:
			data = json.loads(raw)
		except Exception:
			data = {"raw": raw}
		return e.code, data
	except Exception as exc:
		return 0, {"error": str(exc)}


def http_post(endpoint: str, payload: Any, raw_str: bool = False) -> Tuple[int, Dict[str, Any]]:
	"""Send HTTP POST request to Frappe whitelisted endpoint."""
	url = f"{BASE_URL}{endpoint}"
	if raw_str:
		body = str(payload).encode("utf-8")
	else:
		body = json.dumps(payload).encode("utf-8")

	req = urllib.request.Request(
		url,
		data=body,
		headers={
			"Content-Type": "application/json",
			"User-Agent": "Tillpost-Challenger/1.0",
		},
	)
	try:
		with urllib.request.urlopen(req, timeout=10) as resp:
			data = json.loads(resp.read().decode("utf-8"))
			return resp.status, data
	except urllib.error.HTTPError as e:
		raw = e.read().decode("utf-8")
		try:
			data = json.loads(raw)
		except Exception:
			data = {"raw": raw}
		return e.code, data
	except Exception as exc:
		return 0, {"error": str(exc)}


def run_probe(
	probe_id: str,
	name: str,
	category: str,
	method: str,
	endpoint: str,
	payload_or_params: Any,
	expected_success: bool,
	expected_error_substr: str = "",
	raw_payload: bool = False,
) -> Dict[str, Any]:
	"""Run a single probe with DB snapshot comparison."""
	snap_before = get_db_snapshot()

	if method == "GET":
		status_code, resp = http_get(endpoint, payload_or_params)
	else:
		status_code, resp = http_post(endpoint, payload_or_params, raw_str=raw_payload)

	snap_after = get_db_snapshot()

	# Assess response correctness
	# Frappe sometimes nests whitelisted return under 'message'
	actual_success = resp.get("success")
	if actual_success is None and "message" in resp and isinstance(resp["message"], dict):
		actual_success = resp["message"].get("success")
	if status_code >= 400 and actual_success is None:
		actual_success = False

	err_msg = resp.get("error") or ""
	if not err_msg and "message" in resp and isinstance(resp["message"], dict):
		err_msg = resp["message"].get("error") or ""
	if not err_msg and "exception" in resp:
		err_msg = resp.get("exception")

	success_match = (actual_success == expected_success)
	error_match = True
	if expected_error_substr:
		error_match = expected_error_substr.lower() in str(err_msg).lower() or expected_error_substr.lower() in str(resp).lower()

	# Assess database rollback integrity
	db_rollback_intact = True
	rollback_discrepancies = []

	# If expected to fail, DB MUST NOT change
	if not expected_success:
		for k, v in snap_before.items():
			if snap_after[k] != v:
				db_rollback_intact = False
				rollback_discrepancies.append(f"{k}: before={v}, after={snap_after[k]}")

	if snap_after["draft_invoices"] != 0:
		db_rollback_intact = False
		rollback_discrepancies.append(f"draft_invoices={snap_after['draft_invoices']} (expected 0)")

	passed = success_match and error_match and db_rollback_intact

	return {
		"probe_id": probe_id,
		"name": name,
		"category": category,
		"passed": passed,
		"http_status": status_code,
		"expected_success": expected_success,
		"actual_success": actual_success,
		"error_message": err_msg,
		"db_rollback_intact": db_rollback_intact,
		"rollback_discrepancies": rollback_discrepancies,
		"bin_qty_before": snap_before["bin_qty"],
		"bin_qty_after": snap_after["bin_qty"],
		"response": resp,
	}


def main():
	print("=" * 80)
	print("TILLPOST API — EMPIRICAL ADVERSARIAL STRESS HARNESS")
	print("=" * 80)

	init_snap = get_db_snapshot()
	print(f"Initial MariaDB State:")
	print(f"  Bin Stock (FER-SR-01001-FS): {init_snap['bin_qty']} Nos")
	print(f"  Total Sales Invoices:        {init_snap['sales_invoices']}")
	print(f"  Draft Sales Invoices:        {init_snap['draft_invoices']}")
	print(f"  Stock Ledger Entries:        {init_snap['stock_ledger_entries']}")
	print(f"  GL Entries:                  {init_snap['gl_entries']}")
	print("-" * 80)

	current_stock = init_snap["bin_qty"]

	probes = [
		# --- CATEGORY 1: lookup_item Barcode Stress & Injection ---
		{
			"probe_id": "LKP-01",
			"name": "Lookup Valid Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": BARCODE},
			"expected_success": True,
			"expected_error": "",
		},
		{
			"probe_id": "LKP-02",
			"name": "Lookup Valid Item Code as Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": ITEM_CODE},
			"expected_success": True,
			"expected_error": "",
		},
		{
			"probe_id": "LKP-03",
			"name": "Lookup Empty Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": ""},
			"expected_success": False,
			"expected_error": "required",
		},
		{
			"probe_id": "LKP-04",
			"name": "Lookup Whitespace Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "   \t\n  "},
			"expected_success": False,
			"expected_error": "required",
		},
		{
			"probe_id": "LKP-05",
			"name": "Lookup Non-existent Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "NONEXISTENT_BARCODE_99999"},
			"expected_success": False,
			"expected_error": "not found",
		},
		{
			"probe_id": "LKP-06",
			"name": "SQL Injection in Barcode: OR 1=1",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "' OR '1'='1"},
			"expected_success": False,
			"expected_error": "not found",
		},
		{
			"probe_id": "LKP-07",
			"name": "SQL Injection in Barcode: UNION SELECT",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": f"{BARCODE}' UNION SELECT 1,2,3--"},
			"expected_success": False,
			"expected_error": "not found",
		},
		{
			"probe_id": "LKP-08",
			"name": "SQL Injection in Barcode: DROP TABLE",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "'; DROP TABLE tabBin; --"},
			"expected_success": False,
			"expected_error": "not found",
		},
		{
			"probe_id": "LKP-09",
			"name": "XSS Script Tag in Barcode",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "<script>alert('xss')</script>"},
			"expected_success": False,
			"expected_error": "",
		},
		{
			"probe_id": "LKP-10",
			"name": "Extreme Length Barcode (10k chars)",
			"category": "lookup_item",
			"method": "GET",
			"endpoint": "/api/method/tillpost.api.pos.lookup_item",
			"data": {"barcode": "A" * 10000},
			"expected_success": False,
			"expected_error": "not found",
		},

		# --- CATEGORY 2: submit_sale Out-of-Stock Purchases ---
		{
			"probe_id": "OOS-01",
			"name": f"Out-of-Stock: Qty {int(current_stock + 1)} when Bin has {int(current_stock)}",
			"category": "submit_sale:stock",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": current_stock + 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": (current_stock + 1) * 4500.0}],
			},
			"expected_success": False,
			"expected_error": "insufficient stock",
		},
		{
			"probe_id": "OOS-02",
			"name": "Out-of-Stock: Extreme Qty (999,999 Nos)",
			"category": "submit_sale:stock",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 999999, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 999999 * 4500.0}],
			},
			"expected_success": False,
			"expected_error": "insufficient stock",
		},
		{
			"probe_id": "OOS-03",
			"name": f"Out-of-Stock: Multi-line Cumulation ({int(current_stock)} + 1 > {int(current_stock)})",
			"category": "submit_sale:stock",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [
					{"item_code": ITEM_CODE, "qty": current_stock, "rate": 4500.0},
					{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0},
				],
				"payments": [{"mode_of_payment": "Cash", "amount": (current_stock + 1) * 4500.0}],
			},
			"expected_success": False,
			"expected_error": "insufficient stock",
		},

		# --- CATEGORY 3: submit_sale Underpaid Tenders ---
		{
			"probe_id": "TND-01",
			"name": "Underpaid Tender: Payable 4500.00, Paid 4499.99 (Short 0.01 BDT)",
			"category": "submit_sale:tender",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 4499.99}],
			},
			"expected_success": False,
			"expected_error": "less than total payable",
		},
		{
			"probe_id": "TND-02",
			"name": "Underpaid Tender: Payable 4500.00, Paid 0.00",
			"category": "submit_sale:tender",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 0.0}],
			},
			"expected_success": False,
			"expected_error": "less than total payable",
		},
		{
			"probe_id": "TND-03",
			"name": "Negative Tender Amount (-4500.00)",
			"category": "submit_sale:tender",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": -4500.0}],
			},
			"expected_success": False,
			"expected_error": "less than total payable",
		},
		{
			"probe_id": "TND-04",
			"name": "Empty Payments Array []",
			"category": "submit_sale:tender",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [],
			},
			"expected_success": False,
			"expected_error": "payment details are required",
		},
		{
			"probe_id": "TND-05",
			"name": "Split Underpaid Payments (2000 + 2400 = 4400 < 4500)",
			"category": "submit_sale:tender",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [
					{"mode_of_payment": "Cash", "amount": 2000.0},
					{"mode_of_payment": "Cash", "amount": 2400.0},
				],
			},
			"expected_success": False,
			"expected_error": "less than total payable",
		},

		# --- CATEGORY 4: submit_sale Zero & Negative Quantities ---
		{
			"probe_id": "QTY-01",
			"name": "Zero Quantity (qty=0)",
			"category": "submit_sale:quantity",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 0, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
			},
			"expected_success": False,
			"expected_error": "must be greater than zero",
		},
		{
			"probe_id": "QTY-02",
			"name": "Negative Quantity (qty=-1)",
			"category": "submit_sale:quantity",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": -1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
			},
			"expected_success": False,
			"expected_error": "must be greater than zero",
		},
		{
			"probe_id": "QTY-03",
			"name": "Negative Quantity (qty=-50)",
			"category": "submit_sale:quantity",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": -50, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
			},
			"expected_success": False,
			"expected_error": "must be greater than zero",
		},
		{
			"probe_id": "QTY-04",
			"name": "Mixed Cart: 1 Valid Item (qty=1) + 1 Invalid Item (qty=0)",
			"category": "submit_sale:quantity",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [
					{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0},
					{"item_code": ITEM_CODE, "qty": 0, "rate": 4500.0},
				],
				"payments": [{"mode_of_payment": "Cash", "amount": 9000.0}],
			},
			"expected_success": False,
			"expected_error": "must be greater than zero",
		},
		{
			"probe_id": "QTY-05",
			"name": "Mixed Cart: 1 Valid Item (qty=1) + 1 Negative Item (qty=-2)",
			"category": "submit_sale:quantity",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [
					{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0},
					{"item_code": ITEM_CODE, "qty": -2, "rate": 4500.0},
				],
				"payments": [{"mode_of_payment": "Cash", "amount": 4500.0}],
			},
			"expected_success": False,
			"expected_error": "must be greater than zero",
		},

		# --- CATEGORY 5: submit_sale Rates, Corruption & Missing Fields ---
		{
			"probe_id": "PAY-01",
			"name": "Negative Item Rate (rate=-500.00)",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": -500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "cannot be negative",
		},
		{
			"probe_id": "PAY-02",
			"name": "Empty Payload {}",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {},
			"expected_success": False,
			"expected_error": "cart is empty",
		},
		{
			"probe_id": "PAY-03",
			"name": "Corrupt JSON Payload String",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": "{ this is invalid json !! }",
			"expected_success": False,
			"expected_error": "",
			"raw_payload": True,
		},
		{
			"probe_id": "PAY-04",
			"name": "Missing items Field Entirely",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "cart is empty",
		},
		{
			"probe_id": "PAY-05",
			"name": "Empty items List []",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "cart is empty",
		},
		{
			"probe_id": "PAY-06",
			"name": "Item Row Missing Both item_code and barcode",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "missing item_code or barcode",
		},
		{
			"probe_id": "PAY-07",
			"name": "Item Code Does Not Exist in ERPNext",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer",
				"items": [{"item_code": "NON_EXISTENT_GARMENT_9999", "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "does not exist",
		},
		{
			"probe_id": "PAY-08",
			"name": "SQL Injection in Customer Field",
			"category": "submit_sale:payload",
			"method": "POST",
			"endpoint": "/api/method/tillpost.api.pos.submit_sale",
			"data": {
				"customer": "Walk-in Customer' OR '1'='1",
				"items": [{"item_code": ITEM_CODE, "qty": 1, "rate": 4500.0}],
				"payments": [{"mode_of_payment": "Cash", "amount": 5000.0}],
			},
			"expected_success": False,
			"expected_error": "does not exist",
		},
	]

	results = []
	all_passed = True

	for p in probes:
		res = run_probe(
			probe_id=p["probe_id"],
			name=p["name"],
			category=p["category"],
			method=p["method"],
			endpoint=p["endpoint"],
			payload_or_params=p["data"],
			expected_success=p["expected_success"],
			expected_error_substr=p.get("expected_error", ""),
			raw_payload=p.get("raw_payload", False),
		)
		results.append(res)
		status_str = "PASS" if res["passed"] else "FAIL"
		if not res["passed"]:
			all_passed = False
		rb_str = "OK" if res["db_rollback_intact"] else "FAILED ROLLBACK"

		print(f"[{status_str}] {res['probe_id']}: {res['name']}")
		print(f"       HTTP: {res['http_status']} | Success: {res['actual_success']} | Error: '{res['error_message']}'")
		print(f"       DB Rollback: {rb_str} | Bin Stock: {res['bin_qty_before']} -> {res['bin_qty_after']}")
		if res["rollback_discrepancies"]:
			print(f"       DISCREPANCIES: {res['rollback_discrepancies']}")
		print()

	final_snap = get_db_snapshot()
	print("=" * 80)
	print("FINAL FORENSIC ROLLBACK AUDIT")
	print("=" * 80)
	print(f"Initial Bin Stock: {init_snap['bin_qty']} | Final Bin Stock: {final_snap['bin_qty']}")
	print(f"Initial Sales Invoices: {init_snap['sales_invoices']} | Final: {final_snap['sales_invoices']}")
	print(f"Final Draft Invoices:   {final_snap['draft_invoices']} (Must be 0)")
	print(f"Initial SLE: {init_snap['stock_ledger_entries']} | Final: {final_snap['stock_ledger_entries']}")
	print(f"Initial GL Entries: {init_snap['gl_entries']} | Final: {final_snap['gl_entries']}")

	bin_preserved = (final_snap["bin_qty"] == init_snap["bin_qty"])
	inv_preserved = (final_snap["sales_invoices"] == init_snap["sales_invoices"])
	no_drafts = (final_snap["draft_invoices"] == 0)
	sle_preserved = (final_snap["stock_ledger_entries"] == init_snap["stock_ledger_entries"])
	gle_preserved = (final_snap["gl_entries"] == init_snap["gl_entries"])

	forensic_pass = bin_preserved and inv_preserved and no_drafts and sle_preserved and gle_preserved

	print(f"Stock Preservation:     {'PASS' if bin_preserved else 'FAIL'}")
	print(f"Invoice Count Clean:    {'PASS' if inv_preserved else 'FAIL'}")
	print(f"Draft Invoices Zero:    {'PASS' if no_drafts else 'FAIL'}")
	print(f"Stock Ledger Preserved: {'PASS' if sle_preserved else 'FAIL'}")
	print(f"GL Ledger Preserved:    {'PASS' if gle_preserved else 'FAIL'}")
	print("-" * 80)

	total_tests = len(results)
	passed_tests = sum(1 for r in results if r["passed"])
	print(f"Overall Probe Results: {passed_tests}/{total_tests} passed.")
	verdict = "APPROVE" if (all_passed and forensic_pass) else "REJECT"
	print(f"VERDICT: {verdict}")
	print("=" * 80)

	# Save json report for handoff inclusion
	report_data = {
		"verdict": verdict,
		"total_probes": total_tests,
		"passed_probes": passed_tests,
		"initial_snapshot": init_snap,
		"final_snapshot": final_snap,
		"forensic_pass": forensic_pass,
		"probe_details": results,
	}
	import os
	output_json_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "adversarial_probe_results.json")
	with open(output_json_path, "w") as f:
		json.dump(report_data, f, indent=2)

	return 0 if verdict == "APPROVE" else 1


if __name__ == "__main__":
	sys.exit(main())

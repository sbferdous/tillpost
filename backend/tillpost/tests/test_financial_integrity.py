# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Authoritative Automated Financial Integrity & Real Shop Simulation Suite for Tillpost.

Simulates complete authentic retail shop days, executing every core business workflow
and rigorously verifying underlying accounting general ledgers, stock movements,
customer receivables, and till reconciliations.
"""

import json
import uuid
import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt, nowdate, today

from tillpost.api.customers import (
	create_customer,
	create_sales_return,
	get_customer_profile,
)
from tillpost.api.finance import (
	close_cash_session,
	get_cash_sessions,
	get_cashbook,
	get_money_overview,
	open_cash_session,
	record_account_transfer,
	record_customer_collection,
	record_quick_expense,
)
from tillpost.api.pos import lookup_item, submit_sale
from tillpost.api.purchases import (
	allocate_pending_product,
	create_purchase_intake,
	create_purchase_return,
	get_eligible_purchase_return_items,
	get_purchase_sources,
)
from tillpost.api.reports import (
	get_executive_overview,
	get_financial_health,
	get_sales_analytics,
)
from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_warehouse,
)
from tillpost.tests.test_data_factory import FIXTURE_PREFIX, TestDataFactory


class TestFinancialIntegrityAndShopSimulation(FrappeTestCase):
	"""Rigorous, end-to-end shop simulation asserting mathematical and double-entry integrity."""

	def setUp(self):
		super().setUp()
		self.factory = TestDataFactory(prefix="QA-FIN-")
		self.company = self.factory.company
		self.warehouse = self.factory.warehouse
		self.currency = self.factory.currency
		self.abbr = self.factory.abbr
		self.cash_account = f"Cash - {self.abbr}"
		self.bank_account = f"Shop Bank - {self.abbr}"

	def _assert_gl_balanced(self, voucher_no: str, voucher_type: str | None = None):
		"""Verify that general ledger entries for the voucher exist and debit equals credit."""
		self.assertTrue(bool(voucher_no), "voucher_no must be non-empty to verify GL balance")
		filters = {"voucher_no": voucher_no}
		if voucher_type:
			filters["voucher_type"] = voucher_type
		gl_entries = frappe.get_all(
			"GL Entry",
			filters=filters,
			fields=["name", "account", "debit", "credit", "is_cancelled"],
		)
		active_gl = [g for g in gl_entries if not g.is_cancelled]
		self.assertTrue(len(active_gl) >= 2, f"Voucher '{voucher_no}' must have at least 2 GL entries, found {len(active_gl)}")

		total_debit = round(sum(flt(g.debit) for g in active_gl), 2)
		total_credit = round(sum(flt(g.credit) for g in active_gl), 2)
		self.assertEqual(
			total_debit,
			total_credit,
			f"Double-entry unbalanced in {voucher_no}: Total Debit ({total_debit}) != Total Credit ({total_credit})",
		)
		return active_gl

	def _assert_stock_ledger_movement(self, voucher_no: str, item_code: str, expected_qty_diff: float):
		"""Verify that stock ledger entry reflects exact expected physical movement."""
		sle_entries = frappe.get_all(
			"Stock Ledger Entry",
			filters={"voucher_no": voucher_no, "item_code": item_code},
			fields=["name", "actual_qty", "warehouse", "stock_value_difference"],
		)
		self.assertTrue(len(sle_entries) > 0, f"No Stock Ledger Entry found for voucher '{voucher_no}', item '{item_code}'")
		net_qty = sum(flt(s.actual_qty) for s in sle_entries)
		self.assertEqual(
			round(net_qty, 2),
			round(expected_qty_diff, 2),
			f"Stock movement mismatch in {voucher_no} for {item_code}: Expected {expected_qty_diff}, found {net_qty}",
		)

	# -------------------------------------------------------------------------
	# 1. Shift Opening & Cash Float
	# -------------------------------------------------------------------------
	def test_01_shift_opening_and_float_verification(self):
		"""Scenario 1: Open a cash drawer session and verify recorded float."""
		session_res = self.factory.ensure_clean_cash_session(operator="Salma Cashier", opening_cash=5000.0)
		self.assertTrue(session_res.get("success"), f"Failed opening cash session: {session_res}")
		s_id = session_res.get("session_id")

		session_doc = frappe.get_doc("Tillpost Cash Session", s_id)
		self.assertEqual(session_doc.status, "Open")
		self.assertEqual(flt(session_doc.opening_balance), 5000.0)
		self.assertEqual(session_doc.operator, "Salma Cashier")

	# -------------------------------------------------------------------------
	# 2. Wholesale Intake Memo & Landed Transport Costs
	# -------------------------------------------------------------------------
	def test_02_wholesale_intake_memo_and_landed_expenses(self):
		"""Scenario 2: Record wholesale intake with transport expenses and assert GL & Stock."""
		supplier = self.factory.ensure_supplier("Bismillah Wholesale (Islampur)")
		test_code = "QA-FIN-COTTON-01"

		# Ensure base item exists
		if not frappe.db.exists("Item", test_code):
			cat = self.factory.ensure_category("Fabrics")
			item_doc = frappe.new_doc("Item")
			item_doc.item_code = test_code
			item_doc.item_name = "Premium Cotton Fabric"
			item_doc.item_group = cat
			item_doc.stock_uom = "Nos"
			item_doc.is_stock_item = 1
			item_doc.is_sales_item = 1
			item_doc.is_purchase_item = 1
			item_doc.standard_rate = 600.0
			item_doc.insert(ignore_permissions=True)
			frappe.db.commit()

		init_stock = self.factory.get_stock(test_code)

		intake_payload = {
			"supplier": supplier,
			"bill_no": f"MEMO-{uuid.uuid4().hex[:6].upper()}",
			"items": [
				{"item_code": test_code, "qty": 10, "rate": 600.0}
			],
			"expenses": [
				{"description": "CNG transport from Islampur", "amount": 250.0}
			],
			"payment_status": "Paid",
			"mode_of_payment": "Cash",
			"remarks": "Wholesale simulation procurement",
		}
		res = create_purchase_intake(**intake_payload)
		self.assertTrue(res.get("success"), f"Intake failed: {res}")
		inv_id = res["invoice_id"]

		# 1. Invoice status
		inv_doc = frappe.get_doc("Purchase Invoice", inv_id)
		self.assertEqual(inv_doc.docstatus, 1, "Purchase Invoice must be submitted")
		self.assertEqual(flt(inv_doc.grand_total), 6000.0, "the supplier's bill is the goods only: 10 * 600")
		je = frappe.get_doc("Journal Entry", res["expense_entry"])
		self.assertEqual(sum(flt(a.credit) for a in je.accounts), 250.0, "the 250 transport is paid from Cash as an expense")
		self._assert_gl_balanced(je.name, "Journal Entry")

		# 2. Stock Ledger: Stock incremented by 10
		self._assert_stock_ledger_movement(inv_id, test_code, expected_qty_diff=10.0)
		self.assertEqual(self.factory.get_stock(test_code), init_stock + 10.0)

		# 3. General Ledger: Double entry balances perfectly
		self._assert_gl_balanced(inv_id, "Purchase Invoice")

	# -------------------------------------------------------------------------
	# 3. Retail POS Cash Sale with Discount
	# -------------------------------------------------------------------------
	def test_03_retail_pos_cash_sale_with_discount(self):
		"""Scenario 3: Complete cash checkout at counter with item discount."""
		prod = self.factory.ensure_product(
			code_suffix="JMD-01",
			item_name="Dhakai Jamdani Retail",
			selling_price=4000.0,
			target_stock=10.0,
		)
		item_code = prod["item_code"]
		barcode = prod["barcode"]
		init_stock = self.factory.get_stock(item_code)

		sale_payload = {
			"customer": "Walk-in Customer",
			"client_tx_id": f"TX-{uuid.uuid4().hex[:8]}",
			"items": [
				{"barcode": barcode, "item_code": item_code, "qty": 2, "rate": 4000.0}
			],
			"discount_amount": 500.0,
			"payments": [
				{"mode_of_payment": "Cash", "amount": 7500.0}
			],
			"remarks": "POS Cash sale simulation",
		}
		sale_res = submit_sale(payload=sale_payload)
		self.assertTrue(sale_res.get("success"), f"Sale submission failed: {sale_res}")
		inv_name = sale_res.get("invoice_id")

		# 1. Invoice status
		inv = frappe.get_doc("Sales Invoice", inv_name)
		self.assertEqual(inv.docstatus, 1, "Sales Invoice must be submitted")
		self.assertEqual(flt(inv.grand_total), 7500.0, "2 * 4000 - 500 discount = 7500")
		self.assertEqual(flt(inv.paid_amount), 7500.0)
		self.assertEqual(flt(inv.outstanding_amount), 0.0)

		# 2. Stock Ledger: stock decremented by exactly 2
		self._assert_stock_ledger_movement(inv_name, item_code, expected_qty_diff=-2.0)
		self.assertEqual(self.factory.get_stock(item_code), init_stock - 2.0)

		# 3. General Ledger: COGS, Stock, Income, Cash all balanced
		self._assert_gl_balanced(inv_name, "Sales Invoice")

	# -------------------------------------------------------------------------
	# 4. Split Payment Sale (Cash + bKash MFS)
	# -------------------------------------------------------------------------
	def test_04_split_payment_cash_and_bkash(self):
		"""Scenario 4: Complete checkout with split cash and bKash MFS payment."""
		prod = self.factory.ensure_product(
			code_suffix="SPLIT-01",
			item_name="Silk Party Saree",
			selling_price=5000.0,
			target_stock=10.0,
		)
		sale_payload = {
			"customer": "Walk-in Customer",
			"client_tx_id": f"TX-{uuid.uuid4().hex[:8]}",
			"items": [
				{"item_code": prod["item_code"], "barcode": prod["barcode"], "qty": 1, "rate": 5000.0}
			],
			"payments": [
				{"mode_of_payment": "Cash", "amount": 2000.0},
				{"mode_of_payment": "bKash", "amount": 3000.0, "reference_no": "BKASH987654"},
			],
		}
		res = submit_sale(payload=sale_payload)
		self.assertTrue(res.get("success"), f"Split sale failed: {res}")
		inv_name = res.get("invoice_id")

		gl_entries = self._assert_gl_balanced(inv_name, "Sales Invoice")
		accounts_debited = {g.account: flt(g.debit) for g in gl_entries if flt(g.debit) > 0}

		# Verify cash account and bkash account were debited
		self.assertTrue(any("Cash" in acc for acc in accounts_debited), "Cash account must be debited")
		self.assertTrue(any("bKash" in acc or "Bank" in acc for acc in accounts_debited), "bKash account must be debited")

	# -------------------------------------------------------------------------
	# 5. Customer Credit Sale & Halkhata Dues Tracking
	# -------------------------------------------------------------------------
	def test_05_customer_credit_sale_and_dues_tracking(self):
		"""Scenario 5: Sell on credit, track outstanding Halkhata balance."""
		customer = self.factory.ensure_customer("Mrs. Anwara Begum", phone="01722334455")
		prod = self.factory.ensure_product(
			code_suffix="CRE-01",
			item_name="Georgette Salwar Kameez",
			selling_price=3500.0,
			target_stock=10.0,
		)
		profile_before = get_customer_profile(customer_id=customer)
		init_dues = flt(profile_before.get("customer", {}).get("outstanding_balance", 0.0))

		credit_res = self.factory.create_credit_sale(
			customer=customer,
			item_code=prod["item_code"],
			qty=1.0,
			rate=3500.0,
		)
		self.assertTrue(credit_res.get("success"), f"Credit sale failed: {credit_res}")
		inv_name = credit_res["invoice_id"]

		inv = frappe.get_doc("Sales Invoice", inv_name)
		self.assertEqual(flt(inv.outstanding_amount), 3500.0)

		# Verify customer dues API reports updated debt
		profile_res = get_customer_profile(customer_id=customer)
		new_dues = flt(profile_res.get("customer", {}).get("outstanding_balance", 0.0))
		self.assertEqual(new_dues, init_dues + 3500.0, "Customer outstanding dues must increase by credit portion")

		self._assert_gl_balanced(inv_name, "Sales Invoice")

	# -------------------------------------------------------------------------
	# 6. Dues Collection via Payment Entry
	# -------------------------------------------------------------------------
	def test_06_customer_dues_collection_reduces_receivables(self):
		"""Scenario 6: Collect customer dues into Nagad and assert balance reduction."""
		customer = self.factory.ensure_customer("Mrs. Anwara Begum")
		prod = self.factory.ensure_product(
			code_suffix="COL-01",
			item_name="Printed Lawn Kurti",
			selling_price=2000.0,
			target_stock=10.0,
		)
		self.factory.create_credit_sale(customer=customer, item_code=prod["item_code"], qty=1.0, rate=2000.0)

		current_dues = flt(get_customer_profile(customer_id=customer).get("customer", {}).get("outstanding_balance", 0.0))
		self.assertTrue(current_dues >= 1000.0, "Customer must have outstanding dues to collect")

		col_res = record_customer_collection(
			customer=customer,
			amount=1000.0,
			mode_of_payment="Nagad",
			remarks="NAGAD-COLL-101",
		)
		self.assertTrue(col_res.get("success"), f"Collection failed: {col_res}")
		pe_id = col_res.get("payment_entry")

		# Verify Payment Entry GL balance
		self._assert_gl_balanced(pe_id, "Payment Entry")

		# Verify remaining dues decreased by 1000
		rem_dues = flt(get_customer_profile(customer_id=customer).get("customer", {}).get("outstanding_balance", 0.0))
		self.assertEqual(rem_dues, current_dues - 1000.0)

	# -------------------------------------------------------------------------
	# 7. Partial Sales Return & Accounting Reversal
	# -------------------------------------------------------------------------
	def test_07_sales_return_restores_stock_and_reverses_income(self):
		"""Scenario 7: Return 1 unit from a 2-unit sale, verify stock & GL restoration."""
		prod = self.factory.ensure_product(
			code_suffix="RET-01",
			item_name="Embroidered Kurti",
			selling_price=2000.0,
			target_stock=10.0,
		)
		item_code = prod["item_code"]
		init_stock = self.factory.get_stock(item_code)

		# Initial sale of 2 units
		sale_payload = {
			"customer": "Walk-in Customer",
			"client_tx_id": f"TX-{uuid.uuid4().hex[:8]}",
			"items": [{"item_code": item_code, "barcode": prod["barcode"], "qty": 2, "rate": 2000.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 4000.0}],
		}
		s_res = submit_sale(payload=sale_payload)
		inv_name = s_res.get("invoice_id")
		self.assertEqual(self.factory.get_stock(item_code), init_stock - 2.0)

		# Return 1 unit
		ret_res = create_sales_return(
			invoice_id=inv_name,
			items=[{"item_code": item_code, "qty": 1}],
			remarks="Customer exchanged for alternate color",
		)
		self.assertTrue(ret_res.get("success"), f"Sales return failed: {ret_res}")
		ret_inv_name = ret_res.get("return_invoice_id")

		# 1. Stock restored (+1)
		self._assert_stock_ledger_movement(ret_inv_name, item_code, expected_qty_diff=1.0)
		self.assertEqual(self.factory.get_stock(item_code), init_stock - 1.0)

		# 2. GL entries reversed and balanced
		self._assert_gl_balanced(ret_inv_name, "Sales Invoice")

	# -------------------------------------------------------------------------
	# 8. Operational Store Expense & Journal Entry
	# -------------------------------------------------------------------------
	def test_08_operational_store_expense(self):
		"""Scenario 8: Record petty cash store expense and verify GL balance."""
		exp_res = record_quick_expense(
			amount=350.0,
			expense_category="Other Expenses",
			payment_account=self.cash_account,
			description="Store fluorescent bulb replacement & tea",
		)
		self.assertTrue(exp_res.get("success"), f"Expense failed: {exp_res}")
		voucher_no = exp_res.get("journal_entry") or exp_res.get("voucher_id")

		self._assert_gl_balanced(voucher_no, "Journal Entry")

	# -------------------------------------------------------------------------
	# 9. Internal Asset Transfer (Zero P&L Impact)
	# -------------------------------------------------------------------------
	def test_09_internal_asset_transfer_pure_reallocation(self):
		"""Scenario 9: Transfer cash till funds to bank, asserting zero P&L effect."""
		transfer_res = record_account_transfer(
			source_account=self.cash_account,
			destination_account=self.bank_account,
			amount=5000.0,
			description="Counter mid-day bank deposit",
		)
		self.assertTrue(transfer_res.get("success"), f"Transfer failed: {transfer_res}")
		pe_name = transfer_res.get("payment_entry")

		gl_entries = self._assert_gl_balanced(pe_name, "Payment Entry")
		# Verify accounts affected are balance sheet asset accounts (not income/expense)
		for g in gl_entries:
			root_type = frappe.db.get_value("Account", g.account, "root_type")
			self.assertEqual(root_type, "Asset", "Internal transfer must only affect Asset accounts")

	# -------------------------------------------------------------------------
	# 10. Cash Session Closing & Till Reconciliation
	# -------------------------------------------------------------------------
	def test_10_cash_session_closing_and_reconciliation(self):
		"""Scenario 10: Close shift, enter counted till cash, verify discrepancy math."""
		# Ensure an active session
		session_info = self.factory.ensure_clean_cash_session(operator="Salma Cashier", opening_cash=5000.0)
		s_id = session_info["session_id"]

		# Close session with ৳4,950 actual counted cash (৳50 shortage)
		close_res = close_cash_session(
			session_id=s_id,
			counted_cash=4950.0,
			discrepancy_reason="Shortage of 50 Taka due to coin shortage",
			closed_by="Salma Cashier",
		)
		self.assertTrue(close_res.get("success"), f"Session closing failed: {close_res}")

		session_doc = frappe.get_doc("Tillpost Cash Session", s_id)
		self.assertEqual(session_doc.status, "Closed")
		self.assertEqual(flt(session_doc.counted_closing), 4950.0)
		expected = flt(session_doc.expected_closing)
		diff = flt(session_doc.difference)
		self.assertEqual(round(diff, 2), round(4950.0 - expected, 2))

	# -------------------------------------------------------------------------
	# 11. Executive BI Reports Mathematical Concordance
	# -------------------------------------------------------------------------
	def test_11_bi_reports_concordance_with_general_ledger(self):
		"""Scenario 11: Compare executive BI KPI endpoints against raw DB totals."""
		exec_res = get_executive_overview(preset="today")
		self.assertTrue(exec_res.get("success"), f"Executive overview failed: {exec_res}")
		kpis = exec_res.get("kpis", {})

		# Verify Gross Sales matches SUM(grand_total) from non-return Sales Invoices
		db_gross = frappe.db.sql("""
			SELECT COALESCE(SUM(grand_total), 0.0)
			FROM `tabSales Invoice`
			WHERE docstatus = 1 AND is_return = 0 AND posting_date = %s AND company = %s
		""", (today(), self.company))[0][0]

		self.assertEqual(round(flt(kpis.get("gross_sales", {}).get("value", 0.0)), 2), round(flt(db_gross), 2))

	# -------------------------------------------------------------------------
	# 12. Security, Idempotency & Adversarial Replay
	# -------------------------------------------------------------------------
	def test_12_idempotency_and_adversarial_rejections(self):
		"""Scenario 12: Verify duplicate submission returns identical invoice without re-booking."""
		prod = self.factory.ensure_product(
			code_suffix="IDEMP-01",
			item_name="Chanderi Silk Dupatta",
			selling_price=1200.0,
			target_stock=10.0,
		)
		fixed_client_tx = f"TX-IDEMP-{uuid.uuid4().hex[:6]}"
		sale_payload = {
			"customer": "Walk-in Customer",
			"client_tx_id": fixed_client_tx,
			"items": [{"item_code": prod["item_code"], "barcode": prod["barcode"], "qty": 1, "rate": 1200.0}],
			"payments": [{"mode_of_payment": "Cash", "amount": 1200.0}],
		}
		res1 = submit_sale(payload=sale_payload)
		self.assertTrue(res1.get("success"))
		inv1 = res1.get("invoice_id")
		stock_after_first = self.factory.get_stock(prod["item_code"])

		# Re-submit exact same payload (network timeout retry simulation)
		res2 = submit_sale(payload=sale_payload)
		self.assertTrue(res2.get("success"))
		inv2 = res2.get("invoice_id")

		# Assert identical invoice returned and zero duplicate stock deduction
		self.assertEqual(inv1, inv2, "Duplicate client_tx_id must return existing invoice name")
		stock_after_second = self.factory.get_stock(prod["item_code"])
		self.assertEqual(stock_after_first, stock_after_second, "Idempotent re-submission must NOT deduct stock twice")

		# Adversarial: Over-return attempt must fail
		bad_return = create_sales_return(
			invoice_id=inv1,
			items=[{"item_code": prod["item_code"], "qty": 999}],  # Only 1 purchased
		)
		self.assertFalse(bad_return.get("success"), "Over-return of 999 units must be rejected")

# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Automated Backend Unit & Integration Tests for Tillpost Money Management & Financial Operations."""

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt, nowdate

from tillpost.api.finance import (
	_get_account_balance,
	approve_expense_voucher,
	close_cash_session,
	create_money_account,
	create_recurring_obligation,
	get_money_trends,
	pay_recurring_obligation,
	record_expense,
	export_cashbook_csv,
	get_budgets,
	get_cash_sessions,
	get_cashbook,
	get_expense_policy,
	get_money_overview,
	open_cash_session,
	reconcile_account,
	record_account_transfer,
	record_customer_collection,
	record_loan_emi,
	record_other_income,
	record_owner_money,
	record_quick_expense,
	record_supplier_settlement,
	reject_expense_voucher,
	set_budget,
	settle_card_batch,
)
from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_customer,
)


class TestMoneyManagement(FrappeTestCase):
	"""Comprehensive test suite for Money Management & Financial Operations."""

	def _res(self, res):
		if isinstance(res, dict):
			return res
		return {}

	def setUp(self):
		super().setUp()
		self.company = discover_company()
		self.abbr = frappe.db.get_value("Company", self.company, "abbr") or "DS"
		self.cash_account = discover_cash_account(self.company)
		self.bank_account = f"Shop Bank - {self.abbr}"
		self.petty_cash = f"Petty Cash - {self.abbr}"
		self.card_clearing = f"Card Settlement - {self.abbr}"

	def test_01_canonical_accounts_and_modes_of_payment(self):
		"""Verify that the 6 canonical accounts and mode of payment mappings exist."""
		expected_accounts = [
			f"Cash - {self.abbr}",
			f"Shop Bank - {self.abbr}",
			f"bKash Wallet - {self.abbr}",
			f"Nagad Wallet - {self.abbr}",
			f"Petty Cash - {self.abbr}",
			f"Card Settlement - {self.abbr}",
			f"Owner Drawings - {self.abbr}",
		]
		for acc in expected_accounts:
			self.assertTrue(frappe.db.exists("Account", acc), f"Account {acc} must exist in Chart of Accounts.")

		# Verify Mode of Payment Card is mapped to Card Settlement
		card_acc = frappe.db.get_value(
			"Mode of Payment Account",
			{"parent": "Card", "company": self.company},
			"default_account",
		)
		self.assertEqual(card_acc, self.card_clearing, "Mode of Payment 'Card' must map to Card Settlement clearing.")

	def test_02_money_overview(self):
		"""Verify get_money_overview returns 6 account balances, flow, and pending alerts."""
		res = get_money_overview(period="today")
		data = res
		self.assertTrue(data.get("success"), "get_money_overview must return success: True.")

		canon = data.get("canonical_accounts", {})
		self.assertIn("shop_cash", canon)
		self.assertIn("petty_cash", canon)
		self.assertIn("bank", canon)
		self.assertIn("bkash", canon)
		self.assertIn("nagad", canon)
		self.assertIn("card_settlement", canon)
		self.assertIn("total_available", canon)

		summary = data.get("summary", {})
		self.assertIn("flow", summary)
		flow = summary["flow"]
		self.assertIn("money_in", flow)
		self.assertIn("money_out", flow)
		self.assertIn("net_flow", flow)

		pending = data.get("pending_attention", {})
		self.assertIn("pending_expenses", pending)
		self.assertIn("pending_card_settlements", pending)
		self.assertIn("overdue_customer_receivables", pending)
		self.assertIn("upcoming_supplier_payables", pending)

	def test_03_quick_expense_auto_approved(self):
		"""Verify small expense (<= 500 BDT) is auto-approved and posts Journal Entry atomically."""
		initial_petty_balance = _get_account_balance(self.petty_cash)
		tx_id = f"TX-TEST-EXP-AUTO-{frappe.generate_hash(length=8)}"

		res = record_quick_expense(
			amount=50.0,
			expense_category="Rickshaw/Van",
			payment_account=self.petty_cash,
			mode_of_payment="Cash",
			description="Rickshaw fare for thread samples",
			recorded_by="Cashier",
			client_tx_id=tx_id,
		)
		data = res
		self.assertTrue(data.get("success"), f"Expense failed: {data.get('error')}")
		self.assertEqual(data.get("status"), "Approved")
		je_name = data.get("journal_entry")
		self.assertTrue(je_name, "Approved expense must have a linked Journal Entry.")
		self.assertTrue(frappe.db.exists("Journal Entry", je_name))
		self.assertEqual(frappe.db.get_value("Journal Entry", je_name, "docstatus"), 1)

		# Verify petty cash balance decreased by 50
		new_petty_balance = _get_account_balance(self.petty_cash)
		self.assertAlmostEqual(new_petty_balance, initial_petty_balance - 50.0, places=2)

	def test_04_quick_expense_requires_approval(self):
		"""Verify expense > 500 BDT requires manager approval before posting Journal Entry."""
		tx_id = f"TX-TEST-EXP-REQ-{frappe.generate_hash(length=8)}"

		res = record_quick_expense(
			amount=1500.0,
			expense_category="Electricity",
			payment_account=self.cash_account,
			mode_of_payment="Cash",
			description="Shop DESCO bill",
			recorded_by="Cashier",
			client_tx_id=tx_id,
		)
		data = res
		self.assertTrue(data.get("success"))
		self.assertEqual(data.get("status"), "Pending Approval")
		v_id = data.get("voucher_id")

		# Voucher must not have a journal entry yet
		v_doc = frappe.get_doc("Tillpost Expense Voucher", v_id)
		self.assertFalse(v_doc.journal_entry)

		# Now manager approves
		app_res = approve_expense_voucher(
			voucher_id=v_id,
			approved_by="Manager",
			notes="Verified meter bill slip",
		)
		app_data = app_res
		self.assertTrue(app_data.get("success"))
		self.assertEqual(app_data.get("status"), "Approved")
		self.assertTrue(app_data.get("journal_entry"))

		# Verify journal entry was submitted
		je_doc = frappe.get_doc("Journal Entry", app_data["journal_entry"])
		self.assertEqual(je_doc.docstatus, 1)

	def test_05_quick_expense_rejection(self):
		"""Verify expense voucher rejection prevents Journal Entry creation."""
		tx_id = f"TX-TEST-EXP-REJ-{frappe.generate_hash(length=8)}"

		res = record_quick_expense(
			amount=2500.0,
			expense_category="Other Expenses",
			payment_account=self.cash_account,
			description="Personal expense by staff",
			recorded_by="Staff",
			client_tx_id=tx_id,
		)
		data = res
		v_id = data.get("voucher_id")

		rej_res = reject_expense_voucher(
			voucher_id=v_id,
			rejected_by="Owner",
			reason="Not a business expense",
		)
		rej_data = rej_res
		self.assertTrue(rej_data.get("success"))
		self.assertEqual(rej_data.get("status"), "Rejected")

		v_doc = frappe.get_doc("Tillpost Expense Voucher", v_id)
		self.assertEqual(v_doc.status, "Rejected")
		self.assertFalse(v_doc.journal_entry)

	def test_06_customer_collection_reduces_dues(self):
		"""Verify customer due collection creates native Payment Entry and reduces dues."""
		cust = discover_customer()
		# Create an invoice with partial payment to establish outstanding dues
		inv = frappe.get_doc({
			"doctype": "Sales Invoice",
			"customer": cust,
			"company": self.company,
			"posting_date": nowdate(),
			"due_date": nowdate(),
			"is_pos": 0,
			"items": [
				{
					"item_code": "FER-SR-01001-FS",
					"qty": 1,
					"rate": 4500.0,
				}
			],
		})
		inv.insert(ignore_permissions=True)
		inv.submit()

		initial_out = flt(inv.outstanding_amount)
		self.assertGreater(initial_out, 0)

		# Collect ৳1,000 via bKash
		tx_id = f"TX-TEST-COL-{frappe.generate_hash(length=8)}"
		col_res = record_customer_collection(
			customer=cust,
			amount=1000.0,
			receiving_account=f"bKash Wallet - {self.abbr}",
			mode_of_payment="bKash",
			invoices=[{"invoice": inv.name, "amount": 1000.0}],
			remarks="Halkhata collection via bKash",
			client_tx_id=tx_id,
		)
		data = col_res
		self.assertTrue(data.get("success"), f"Collection failed: {data.get('error')}")
		pe_name = data.get("payment_entry")
		self.assertTrue(pe_name)

		# Verify Payment Entry is submitted
		pe_doc = frappe.get_doc("Payment Entry", pe_name)
		self.assertEqual(pe_doc.docstatus, 1)
		self.assertEqual(pe_doc.payment_type, "Receive")
		self.assertEqual(flt(pe_doc.received_amount), 1000.0)

		# Verify Sales Invoice outstanding decreased by 1,000
		inv.reload()
		self.assertAlmostEqual(flt(inv.outstanding_amount), initial_out - 1000.0, places=2)

	def test_07_supplier_settlement_reduces_payables(self):
		"""Verify supplier settlement creates native Payment Entry and reduces payables."""
		# Find or create a purchase invoice
		existing_pinv = frappe.get_all(
			"Purchase Invoice",
			filters={"docstatus": 1, "outstanding_amount": [">=", 500.0]},
			fields=["name", "supplier", "outstanding_amount"],
			limit=1,
		)
		if not existing_pinv:
			supp = "Bismillah Fashion (Islampur)"
			if not frappe.db.exists("Supplier", supp):
				supp_doc = frappe.get_doc({"doctype": "Supplier", "supplier_name": supp})
				supp_doc.insert(ignore_permissions=True)
			pinv = frappe.get_doc({
				"doctype": "Purchase Invoice",
				"supplier": supp,
				"company": self.company,
				"posting_date": nowdate(),
				"items": [
					{
						"item_code": "FER-SR-01001-FS",
						"qty": 2,
						"rate": 2000.0,
					}
				],
			})
			pinv.insert(ignore_permissions=True)
			pinv.submit()
			target_inv = pinv.name
			target_supp = supp
			initial_out = 4000.0
		else:
			target_inv = existing_pinv[0].name
			target_supp = existing_pinv[0].supplier
			initial_out = flt(existing_pinv[0].outstanding_amount)

		# Pay ৳500 towards supplier
		tx_id = f"TX-TEST-PAY-{frappe.generate_hash(length=8)}"
		pay_res = record_supplier_settlement(
			supplier=target_supp,
			amount=500.0,
			payment_account=self.cash_account,
			mode_of_payment="Cash",
			invoices=[{"invoice": target_inv, "amount": 500.0}],
			remarks="Partial supplier memo payment",
			client_tx_id=tx_id,
		)
		data = pay_res
		self.assertTrue(data.get("success"), f"Settlement failed: {data.get('error')}")
		pe_name = data.get("payment_entry")

		pe_doc = frappe.get_doc("Payment Entry", pe_name)
		self.assertEqual(pe_doc.docstatus, 1)
		self.assertEqual(pe_doc.payment_type, "Pay")
		self.assertEqual(flt(pe_doc.paid_amount), 500.0)

	def test_08_account_transfer_zero_income_expense(self):
		"""Verify internal transfer between Cash and Bank does not alter Income or Expense."""
		cash_before = _get_account_balance(self.cash_account)
		bank_before = _get_account_balance(self.bank_account)

		tx_id = f"TX-TEST-TRF-{frappe.generate_hash(length=8)}"
		res = record_account_transfer(
			source_account=self.cash_account,
			destination_account=self.bank_account,
			amount=500.0,
			description="Cash deposit to bank",
			client_tx_id=tx_id,
		)
		data = res
		self.assertTrue(data.get("success"), f"Transfer failed: {data.get('error')}")
		pe_name = data.get("payment_entry")

		pe_doc = frappe.get_doc("Payment Entry", pe_name)
		self.assertEqual(pe_doc.payment_type, "Internal Transfer")
		self.assertEqual(pe_doc.docstatus, 1)

		# Verify balance shifts
		cash_after = _get_account_balance(self.cash_account)
		bank_after = _get_account_balance(self.bank_account)
		self.assertAlmostEqual(cash_after, cash_before - 500.0, places=2)
		self.assertAlmostEqual(bank_after, bank_before + 500.0, places=2)

		# Verify zero GL entries touching Income or Expense root types
		gles = frappe.get_all(
			"GL Entry",
			filters={"voucher_type": "Payment Entry", "voucher_no": pe_name},
			fields=["account", "debit", "credit"],
		)
		for g in gles:
			root_type = frappe.db.get_value("Account", g.account, "root_type")
			self.assertEqual(root_type, "Asset", "Internal transfer must only touch Asset accounts.")

	def test_09_card_settlement_batch(self):
		"""Verify settling card batch credits Card Settlement clearing and debits Bank and Charges."""
		tx_id = f"TX-TEST-CARD-SETTLE-{frappe.generate_hash(length=8)}"
		res = settle_card_batch(
			gross_amount=1000.0,
			fee_amount=20.0,
			destination_bank_account=self.bank_account,
			reference_no="BATCH-20261101",
			remarks="POS Card batch settlement",
			client_tx_id=tx_id,
		)
		data = res
		self.assertTrue(data.get("success"), f"Card settlement failed: {data.get('error')}")
		self.assertEqual(data.get("net_amount"), 980.0)
		je_name = data.get("journal_entry")

		je_doc = frappe.get_doc("Journal Entry", je_name)
		self.assertEqual(je_doc.docstatus, 1)

		# Verify accounts in JE
		accounts_hit = {acc.account: (flt(acc.debit_in_account_currency), flt(acc.credit_in_account_currency)) for acc in je_doc.accounts}
		self.assertIn(self.card_clearing, accounts_hit)
		self.assertEqual(accounts_hit[self.card_clearing][1], 1000.0)  # Credit 1000
		self.assertIn(self.bank_account, accounts_hit)
		self.assertEqual(accounts_hit[self.bank_account][0], 980.0)   # Debit 980
		self.assertIn(f"Bank Charges - {self.abbr}", accounts_hit)
		self.assertEqual(accounts_hit[f"Bank Charges - {self.abbr}"][0], 20.0)  # Debit 20

	def test_10_cash_register_session_closing_and_discrepancy(self):
		"""Verify cash session opening, expected cash calculation, and discrepancy capture."""
		reg_name = "Main Counter"
		# Close any open sessions for test cleanliness
		open_sessions = frappe.get_all("Tillpost Cash Session", filters={"register": reg_name, "status": "Open"}, pluck="name")
		for os_id in open_sessions:
			frappe.db.set_value("Tillpost Cash Session", os_id, "status", "Closed")
		frappe.db.set_value("Tillpost Cash Register", reg_name, "current_session", "")
		frappe.db.commit()

		# Open session
		open_res = open_cash_session(
			register_name=reg_name,
			operator="Owner",
			opening_balance=1000.0,
			notes="Morning float",
			denominations={"1000": 1},
		)
		open_data = open_res
		self.assertTrue(open_data.get("success"), f"Open session failed: {open_data.get('error')}")
		s_id = open_data.get("session_id")

		# Close session with a 50 BDT shortage
		# Without explanation -> should be rejected
		close_fail = close_cash_session(
			session_id=s_id,
			counted_cash=950.0,
			discrepancy_reason="",
			closed_by="Owner",
		)
		fail_data = close_fail
		self.assertFalse(fail_data.get("success"), "Closing with discrepancy and no explanation must fail.")

		# With explanation -> should succeed
		close_ok = close_cash_session(
			session_id=s_id,
			counted_cash=950.0,
			discrepancy_reason="Given small change to customer without coins",
			closed_by="Owner",
		)
		ok_data = close_ok
		self.assertTrue(ok_data.get("success"), f"Close session failed: {ok_data.get('error')}")
		self.assertEqual(ok_data.get("status"), "Closed")
		self.assertEqual(ok_data.get("difference"), -50.0)

	def test_11_owner_money_equity(self):
		"""Verify owner contribution affects Equity (Capital Stock) and withdrawal affects Owner Drawings."""
		# Contribution
		contrib_res = record_owner_money(
			transaction_type="Contribution",
			amount=5000.0,
			account=self.bank_account,
			description="Owner infusion for shop decor",
		)
		c_data = contrib_res
		self.assertTrue(c_data.get("success"))
		self.assertEqual(c_data.get("equity_account"), f"Capital Stock - {self.abbr}")

		# Withdrawal
		draw_res = record_owner_money(
			transaction_type="Withdrawal",
			amount=1000.0,
			account=self.bank_account,
			description="Personal family withdrawal",
		)
		d_data = draw_res
		self.assertTrue(d_data.get("success"))
		self.assertEqual(d_data.get("equity_account"), f"Owner Drawings - {self.abbr}")

	def test_12_loan_emi_principal_vs_interest(self):
		"""Verify loan EMI repayment properly splits principal (reduces liability) and interest (expense)."""
		res = record_loan_emi(
			principal_amount=1000.0,
			interest_amount=200.0,
			payment_account=self.bank_account,
			remarks="Monthly Bank Loan installment",
		)
		data = res
		self.assertTrue(data.get("success"), f"Loan EMI failed: {data.get('error')}")
		self.assertEqual(data.get("total_paid"), 1200.0)
		je_name = data.get("journal_entry")

		je_doc = frappe.get_doc("Journal Entry", je_name)
		accounts_hit = {acc.account: (flt(acc.debit_in_account_currency), flt(acc.credit_in_account_currency)) for acc in je_doc.accounts}
		self.assertIn(self.bank_account, accounts_hit)
		self.assertEqual(accounts_hit[self.bank_account][1], 1200.0)  # Credit 1200
		self.assertIn(f"Interest Expense - {self.abbr}", accounts_hit)
		self.assertEqual(accounts_hit[f"Interest Expense - {self.abbr}"][0], 200.0)  # Debit 200

	def test_13_reconciliation_and_budgets(self):
		"""Verify bank statement reconciliation calculation and monthly budget setting."""
		# Reconciliation
		rec_res = reconcile_account(
			account=self.bank_account,
			reconciliation_type="Bank",
			statement_balance=50000.0,
			notes="End of month Sonali Bank e-statement",
		)
		r_data = rec_res
		self.assertTrue(r_data.get("success"))
		self.assertIn("difference", r_data)

		# Budgets
		bgt_res = set_budget(
			month=nowdate()[:7],
			expense_category="Electricity",
			monthly_budget=5000.0,
			alert_threshold_pct=85.0,
		)
		b_data = bgt_res
		self.assertTrue(b_data.get("success"))

		get_bgt = get_budgets(month=nowdate()[:7])
		gb_data = get_bgt
		self.assertTrue(gb_data.get("success"))
		self.assertGreater(len(gb_data.get("budgets", [])), 0)

	def test_14_idempotency_and_rollback(self):
		"""Verify client_tx_id idempotency and database rollback on invalid parameters."""
		tx_id = f"TX-IDEMP-TEST-{frappe.generate_hash(length=8)}"

		# First call
		res1 = record_quick_expense(
			amount=100.0,
			expense_category="Stationery",
			payment_account=self.cash_account,
			description="Notebooks and pens",
			client_tx_id=tx_id,
		)
		data1 = res1
		self.assertTrue(data1.get("success"))
		v_id_1 = data1.get("voucher_id")

		# Second call with same client_tx_id
		res2 = record_quick_expense(
			amount=100.0,
			expense_category="Stationery",
			payment_account=self.cash_account,
			description="Notebooks and pens duplicate retry",
			client_tx_id=tx_id,
		)
		data2 = res2
		self.assertTrue(data2.get("success"))
		self.assertEqual(data2.get("voucher_id"), v_id_1, "Idempotent replay must return original voucher ID.")
		self.assertTrue(data2.get("idempotent_replay"))

		# Rollback test: transfer with same source and destination must fail cleanly
		fail_trf = record_account_transfer(
			source_account=self.cash_account,
			destination_account=self.cash_account,
			amount=100.0,
		)
		f_data = fail_trf
		self.assertFalse(f_data.get("success"))
		self.assertIn("must be different", f_data.get("error"))

	def test_15_simple_money_screen(self):
		"""New bank with opening balance, a category expense, a paid bill (once only), and the trend totals."""
		name = f"Test Bank {frappe.generate_hash(length=6)}"
		acc = create_money_account(account_name=name, kind="bank", opening_balance=5000)
		self.assertTrue(acc.get("success"), acc)
		self.assertEqual(flt(_get_account_balance(acc["account"])), 5000.0)
		self.assertFalse(create_money_account(account_name=name, kind="bank").get("success"))
		self.assertTrue(create_money_account(account_name=f"Wal {name}", kind="wallet")["account"].startswith(f"Wal {name} Wallet"))

		before = get_money_trends(period="today")
		exp = record_expense(expense_account="Tea & Food", amount=120, payment_account=acc["account"])
		self.assertTrue(exp.get("success"), exp)
		self.assertTrue(exp["expense_account"].startswith("Tea & Food"))

		ob = create_recurring_obligation(title=f"Rent {name}", obligation_type="Rent", amount=1000, next_due_date=nowdate())
		due = frappe.db.get_value("Tillpost Recurring Obligation", ob["obligation_id"], "next_due_date")
		paid = pay_recurring_obligation(obligation=ob["obligation_id"], due_date=str(due), payment_account=acc["account"])
		self.assertTrue(paid.get("success"), paid)
		self.assertGreater(paid["next_due_date"], str(due))
		self.assertFalse(pay_recurring_obligation(obligation=ob["obligation_id"], due_date=str(due)).get("success"))
		self.assertEqual(flt(_get_account_balance(acc["account"])), 5000.0 - 120 - 1000)

		after = get_money_trends(period="today")
		self.assertEqual(flt(after["total_cost"] - before["total_cost"]), 1120.0)
		self.assertEqual(flt(after["total_out"] - before["total_out"]), 1120.0)
		cats = {c["category"] for c in after["categories"]}
		self.assertIn("Tea & Food", cats)
		self.assertIn(f"Rent {name}", cats)

	def test_16_phone_buying_trip_memo(self):
		"""A trip memo paid from a chosen account; resending the same TRIP- memo does not buy twice."""
		from tillpost.api.purchases import create_purchase_intake

		acc = create_money_account(account_name=f"Trip Wallet {frappe.generate_hash(length=6)}", kind="wallet", opening_balance=10000)["account"]
		bill = f"TRIP-T{frappe.generate_hash(length=6)}-ABCD1234"
		args = dict(
			supplier="Handpick Test Shop", bill_no=bill, posting_date=nowdate(), payment_status="Paid", paid_from=acc,
			items=[
				{"item_name": "Red Jamdani", "item_group": "Saree", "qty": 1, "rate": 2500, "is_new": True, "selling_price": 3800},
				{"item_name": "Kurti (Handpick)", "item_group": "Kurti", "qty": 3, "rate": 600, "is_pending": True},
			],
		)
		first = create_purchase_intake(**args)
		self.assertTrue(first.get("success"), first)
		self.assertEqual(flt(_get_account_balance(acc)), 10000 - 4300)
		again = create_purchase_intake(**args)
		self.assertTrue(again.get("idempotent_replay"))
		self.assertEqual(again["invoice_id"], first["invoice_id"])
		self.assertEqual(flt(_get_account_balance(acc)), 10000 - 4300)
		self.assertFalse(create_purchase_intake(**{**args, "bill_no": bill + "X", "paid_from": "Nope - DS"}).get("success"))

	def test_17_accounts_book(self):
		"""Account details, a loan with its next installment, and dues by party for the Accounts tab."""
		from tillpost.api.finance import get_accounts_book, record_loan_emi, save_account_details, save_loan

		acc = create_money_account(account_name=f"Book Bank {frappe.generate_hash(length=6)}", kind="bank")["account"]
		self.assertTrue(save_account_details(account=acc, bank_name="Pubali Bank", branch="Mirpur", account_number="1234-567", holder_name="Owner").get("success"))
		self.assertFalse(save_account_details(account="Sales - DS", bank_name="x").get("success"), "only money accounts get details")
		self.assertEqual(get_accounts_book()["details"][acc]["account_number"], "1234-567")

		title = f"Shop Expansion {frappe.generate_hash(length=6)}"
		r = save_loan(loan_title=title, lender="BRAC", principal_amount=100000, received_into=acc,
			interest_rate_pct=12, monthly_emi=8885, next_due_date="2026-12-05")
		self.assertTrue(r.get("success"), r)
		self.assertEqual(flt(_get_account_balance(acc)), 100000)
		self.assertFalse(save_loan(loan_title=title, lender="BRAC", principal_amount=5).get("success"), "same loan twice")

		r = record_loan_emi(loan_record_id=r["loan"], principal_amount=7885, interest_amount=1000, payment_account=acc)
		self.assertTrue(r.get("success"), r)
		loan = next(l for l in get_accounts_book()["loans"] if l["loan_title"] == title)
		self.assertEqual(flt(loan["outstanding_balance"]), 100000 - 7885)
		self.assertEqual(str(loan["next_due_date"]), "2027-01-05", "paying moves the next installment a month on")
		self.assertEqual(flt(_get_account_balance(acc)), 100000 - 8885)

		old = save_loan(loan_title=f"Old {title}", lender="Uncle", loan_type="Personal Loan", principal_amount=50000, outstanding_balance=20000)
		self.assertTrue(old.get("success"), old)
		self.assertEqual(flt(frappe.db.get_value("Tillpost Loan Record", old["loan"], "outstanding_balance")), 20000)
		self.assertIn("suppliers", get_accounts_book()["dues"])

	def test_18_fix_mistakes_bills_and_shortcuts(self):
		"""Undo an expense, a bill payment and a loan installment; edit/skip/pause/delete a bill; notes are searchable."""
		from tillpost.api.finance import (
			delete_money_entry, get_money_shortcuts, save_loan, save_money_shortcuts, update_recurring_obligation,
		)

		acc = create_money_account(account_name=f"Fix Bank {frappe.generate_hash(length=6)}", kind="bank", opening_balance=50000)["account"]
		tag = frappe.generate_hash(length=8)
		r = record_expense(expense_account="Tea & Food", amount=120, payment_account=acc, remarks=f"Tea & Food: {tag}")
		self.assertTrue(r.get("success"), r)
		found = get_cashbook(search=tag)["transactions"]
		self.assertEqual([t["remarks"] for t in found], [f"Tea & Food: {tag}"], "search finds a journal entry by its note")
		self.assertTrue(delete_money_entry(voucher_type="Journal Entry", voucher_no=r["journal_entry"]).get("success"))
		self.assertEqual(flt(_get_account_balance(acc)), 50000, "removing gives the money back")
		self.assertFalse(delete_money_entry(voucher_type="Journal Entry", voucher_no=r["journal_entry"]).get("success"), "twice")
		self.assertFalse(delete_money_entry(voucher_type="Sales Invoice", voucher_no="x").get("success"))

		ob = create_recurring_obligation(title=f"Rent {tag}", amount=1000, obligation_type="Rent", frequency="Monthly",
			day_of_month=5, next_due_date="2026-12-05", payment_account=acc)["obligation_id"]
		paid = pay_recurring_obligation(obligation=ob, due_date="2026-12-05", payment_account=acc)
		self.assertEqual(paid["next_due_date"], "2027-01-05")
		self.assertTrue(delete_money_entry(voucher_type="Journal Entry", voucher_no=paid["journal_entry"]).get("success"))
		self.assertEqual(str(frappe.db.get_value("Tillpost Recurring Obligation", ob, "next_due_date")), "2026-12-05", "undo puts the bill back")
		self.assertEqual(flt(_get_account_balance(acc)), 50000)

		self.assertEqual(update_recurring_obligation(obligation=ob, action="skip")["next_due_date"], "2027-01-05")
		self.assertEqual(update_recurring_obligation(obligation=ob, action="pause")["is_active"], 0)
		r = update_recurring_obligation(obligation=ob, action="edit", amount=1500, next_due_date="2027-02-10")
		self.assertTrue(r.get("success"), r)
		self.assertEqual(frappe.db.get_value("Tillpost Recurring Obligation", ob, ["amount", "day_of_month"]), (1500, 10))
		self.assertFalse(update_recurring_obligation(obligation=ob, action="edit", amount=0).get("success"))
		self.assertTrue(update_recurring_obligation(obligation=ob, action="delete").get("success"))
		self.assertFalse(frappe.db.exists("Tillpost Recurring Obligation", ob))

		loan = save_loan(loan_title=f"Undo loan {tag}", lender="BRAC", principal_amount=10000, received_into=acc, next_due_date="2026-12-01")["loan"]
		first = record_loan_emi(loan_record_id=loan, principal_amount=900, interest_amount=100, payment_account=acc)
		emi = record_loan_emi(loan_record_id=loan, principal_amount=900, interest_amount=100, payment_account=acc)
		self.assertFalse(delete_money_entry(voucher_type="Journal Entry", voucher_no=first["journal_entry"]).get("success"), "only the latest")
		self.assertTrue(delete_money_entry(voucher_type="Journal Entry", voucher_no=emi["journal_entry"]).get("success"))
		emi = first
		self.assertTrue(delete_money_entry(voucher_type="Journal Entry", voucher_no=emi["journal_entry"]).get("success"))
		ld = frappe.get_doc("Tillpost Loan Record", loan)
		self.assertEqual((flt(ld.outstanding_balance), flt(ld.total_interest_paid), str(ld.next_due_date)), (10000, 0, "2026-12-01"))
		start_je = frappe.db.get_value("Journal Entry", {"user_remark": ["like", f"Loan from BRAC: Undo loan {tag}%"]})
		self.assertFalse(delete_money_entry(voucher_type="Journal Entry", voucher_no=start_je).get("success"), "loan start stays")

		self.assertTrue(save_money_shortcuts(shortcuts=[{"name": "Tea", "type": "spent", "category": "Tea & Food", "amount": 120, "account": acc, "x": 1}]).get("success"))
		self.assertEqual(get_money_shortcuts()["shortcuts"], [{"name": "Tea", "type": "spent", "category": "Tea & Food", "amount": 120, "account": acc}])
		save_money_shortcuts(shortcuts=[])

	def test_19_close_unused_account(self):
		"""A bank no longer used can be closed only once it is empty, and never the counter's payment account."""
		from tillpost.api.finance import close_money_account

		acc = create_money_account(account_name=f"Old Bank {frappe.generate_hash(length=6)}", kind="bank", opening_balance=500)["account"]
		self.assertFalse(close_money_account(account=acc).get("success"), "money still in it")
		self.assertTrue(record_account_transfer(source_account=acc, destination_account=self.cash_account, amount=500).get("success"))
		self.assertTrue(close_money_account(account=acc).get("success"))
		self.assertEqual(frappe.db.get_value("Account", acc, "disabled"), 1)
		self.assertNotIn(acc, [a["account"] for a in get_money_overview()["bank_accounts"]])
		self.assertFalse(close_money_account(account=acc).get("success"), "twice")
		self.assertFalse(close_money_account(account=f"Sales - {self.abbr}").get("success"), "not a money account")

	def test_20_hide_account_with_money(self):
		"""Money kept for someone else is hidden from totals but keeps its balance, and can be shown again."""
		from tillpost.api.finance import set_account_hidden

		acc = create_money_account(account_name=f"Kept Bank {frappe.generate_hash(length=6)}", kind="bank", opening_balance=7000)["account"]
		before = get_money_overview()["summary"]["total_liquid"]
		self.assertTrue(set_account_hidden(account=acc, hidden=1).get("success"))
		ov = get_money_overview()
		self.assertAlmostEqual(ov["summary"]["total_liquid"], before - 7000)
		self.assertNotIn(acc, [a["account"] for a in ov["bank_accounts"]])
		self.assertEqual([a["balance"] for a in ov["hidden_accounts"] if a["account"] == acc], [7000])
		self.assertTrue(set_account_hidden(account=acc, hidden=0).get("success"))
		self.assertAlmostEqual(get_money_overview()["summary"]["total_liquid"], before)

	def test_21_halkhata_is_information_only(self):
		"""Daily totals from the paper book are kept as old-sales records; they never change Finance's cash.
		An opening that doesn't match the day before shows up as money gone without a record (for information)."""
		from tillpost.api.finance import delete_halkhata_day, get_halkhata_days, save_halkhata_day
		from tillpost.setup.discovery import discover_cash_account, discover_company

		for d in get_halkhata_days()["days"]:  # leftovers from an earlier run
			delete_halkhata_day(date=d["date"])
		cash = discover_cash_account(discover_company())
		start = _get_account_balance(cash)

		self.assertTrue(save_halkhata_day(date="2026-02-25", opening=10000, sold=5000, expenses=1000)["success"])
		r = save_halkhata_day(date="2026-02-26", opening=13500, sold=2000, expenses=0)  # 500 went somewhere
		self.assertEqual([(d["opening"], d["closing"], d["gap"]) for d in r["days"]], [(10000, 14000, 10000), (13500, 15500, -500)])
		self.assertEqual(r["totals"], {"sold": 7000, "expenses": 1000, "money_gone": 500, "money_added": 0})
		self.assertAlmostEqual(_get_account_balance(cash), start, msg="the book never touches cash")
		self.assertEqual(frappe.db.get_value("Tillpost Historical Sale", r["days"][0]["record"], "total_sales"), 5000, "Reports see old sales")

		r = save_halkhata_day(date="2026-02-25", opening=10000, sold=5500, expenses=1000)  # fix a day: replaced, not doubled
		self.assertEqual([d["sold"] for d in r["days"]], [5500, 2000])
		self.assertEqual(r["totals"]["money_gone"], 1000)
		self.assertFalse(save_halkhata_day(date="2099-01-01", opening=1, sold=1, expenses=0)["success"], "future date")
		r = delete_halkhata_day(date="2026-02-25")
		self.assertEqual([(d["date"], d["opening"]) for d in r["days"]], [("2026-02-26", 13500)])
		delete_halkhata_day(date="2026-02-26")

	def test_22_first_version_halkhata_moves_out_of_cash(self):
		"""Days typed with the first version were booked into cash; the patch turns them into records and undoes the cash."""
		from tillpost.api.finance import _expense_account_for, delete_halkhata_day, get_halkhata_days
		from tillpost.patches.halkhata_out_of_cash import execute
		from tillpost.setup.discovery import discover_cash_account, discover_company

		execute()  # older first-version days on this site (e.g. from a preview) out of the way first
		for d in get_halkhata_days()["days"]:
			delete_halkhata_day(date=d["date"])
		company = discover_company()
		cash = discover_cash_account(company)
		start = _get_account_balance(cash)
		je = frappe.new_doc("Journal Entry")
		je.update({"posting_date": "2026-08-01", "company": company, "cheque_no": "HALKHATA-2026-08-01", "cheque_date": "2026-08-01"})
		sales = frappe.db.get_value("Company", company, "default_income_account") or f"Sales - {self.abbr}"
		for acc, dr, cr in [(cash, 5000, 0), (sales, 0, 5000), (_expense_account_for("Halkhata expenses", company), 1000, 0), (cash, 0, 1000),
				(cash, 10000, 0), (f"Capital Stock - {self.abbr}", 0, 10000)]:
			je.append("accounts", {"account": acc, "debit_in_account_currency": dr, "credit_in_account_currency": cr})
		je.insert(ignore_permissions=True)
		je.submit()
		self.assertAlmostEqual(_get_account_balance(cash) - start, 14000)

		execute()
		self.assertEqual(frappe.db.get_value("Journal Entry", je.name, "docstatus"), 2, "cancelled")
		self.assertAlmostEqual(_get_account_balance(cash), start, msg="cash back to what it was")
		day = get_halkhata_days()["days"]
		self.assertEqual([(d["date"], d["opening"], d["sold"], d["expenses"]) for d in day], [("2026-08-01", 10000, 5000, 1000)])
		delete_halkhata_day(date="2026-08-01")

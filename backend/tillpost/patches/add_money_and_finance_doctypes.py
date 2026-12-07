# Copyright (c) 2026, Tillpost and contributors
# Migration patch for Money Management & Financial Operations doctypes and accounts

import frappe
from tillpost.setup.discovery import discover_company

def execute():
	"""Ensure accounts, modes of payment, expense policy, and default cash register exist."""
	company = discover_company()
	abbr = frappe.db.get_value("Company", company, "abbr") or "DS"

	# 1. Ensure Petty Cash account exists under Cash In Hand
	petty_cash_name = f"Petty Cash - {abbr}"
	cash_in_hand_parent = f"Cash In Hand - {abbr}"
	if frappe.db.exists("Account", cash_in_hand_parent) and not frappe.db.exists("Account", petty_cash_name):
		doc = frappe.get_doc({
			"doctype": "Account",
			"account_name": "Petty Cash",
			"company": company,
			"parent_account": cash_in_hand_parent,
			"account_type": "Cash",
			"root_type": "Asset",
			"is_group": 0,
		})
		doc.insert(ignore_permissions=True)

	# 2. Ensure Card Settlement account exists under Bank Accounts
	card_settlement_name = f"Card Settlement - {abbr}"
	bank_accounts_parent = f"Bank Accounts - {abbr}"
	if frappe.db.exists("Account", bank_accounts_parent) and not frappe.db.exists("Account", card_settlement_name):
		doc = frappe.get_doc({
			"doctype": "Account",
			"account_name": "Card Settlement",
			"company": company,
			"parent_account": bank_accounts_parent,
			"account_type": "Bank",
			"root_type": "Asset",
			"is_group": 0,
		})
		doc.insert(ignore_permissions=True)

	# 3. Ensure Owner Drawings exists under Equity
	drawings_name = f"Owner Drawings - {abbr}"
	equity_parent = f"Equity - {abbr}"
	if frappe.db.exists("Account", equity_parent) and not frappe.db.exists("Account", drawings_name):
		doc = frappe.get_doc({
			"doctype": "Account",
			"account_name": "Owner Drawings",
			"company": company,
			"parent_account": equity_parent,
			"account_type": "Equity",
			"root_type": "Equity",
			"is_group": 0,
		})
		doc.insert(ignore_permissions=True)

	# 3b. Ensure Other Income exists under Indirect Income
	other_income_name = f"Other Income - {abbr}"
	indirect_income_parent = f"Indirect Income - {abbr}"
	if frappe.db.exists("Account", indirect_income_parent) and not frappe.db.exists("Account", other_income_name):
		doc = frappe.get_doc({
			"doctype": "Account",
			"account_name": "Other Income",
			"company": company,
			"parent_account": indirect_income_parent,
			"root_type": "Income",
			"is_group": 0,
		})
		doc.insert(ignore_permissions=True)

	# 4. Configure Mode of Payment accounts
	# Update Card to use Card Settlement
	if frappe.db.exists("Mode of Payment", "Card"):
		mop_doc = frappe.get_doc("Mode of Payment", "Card")
		found = False
		for acc in mop_doc.accounts:
			if acc.company == company:
				acc.default_account = card_settlement_name
				found = True
				break
		if not found:
			mop_doc.append("accounts", {
				"company": company,
				"default_account": card_settlement_name,
			})
		mop_doc.save(ignore_permissions=True)

	# Ensure Bank Transfer mode exists
	if not frappe.db.exists("Mode of Payment", "Bank Transfer"):
		bank_acc_name = f"Shop Bank - {abbr}"
		mop = frappe.get_doc({
			"doctype": "Mode of Payment",
			"mode_of_payment": "Bank Transfer",
			"type": "Bank",
			"enabled": 1,
			"accounts": [
				{"company": company, "default_account": bank_acc_name}
			],
		})
		mop.insert(ignore_permissions=True)

	# 5. Ensure default Tillpost Expense Policy
	if frappe.db.table_exists("Tillpost Expense Policy"):
		if not frappe.db.exists("Tillpost Expense Policy", "Tillpost Expense Policy"):
			policy = frappe.get_doc({
				"doctype": "Tillpost Expense Policy",
				"staff_max_self_approval": 500.0,
				"manager_max_approval": 5000.0,
				"mandatory_approval_categories": "Shop Rent, Salary, Repairs & Maintenance",
				"require_receipt_threshold": 1000.0,
				"operating_mode": "Shared Register",
			})
			policy.insert(ignore_permissions=True)

	# 6. Ensure default Tillpost Cash Register ("Main Counter")
	if frappe.db.table_exists("Tillpost Cash Register"):
		if not frappe.db.exists("Tillpost Cash Register", "Main Counter"):
			cash_acc = f"Cash - {abbr}"
			register = frappe.get_doc({
				"doctype": "Tillpost Cash Register",
				"register_name": "Main Counter",
				"cash_account": cash_acc,
				"operating_mode": "Shared Register",
				"is_active": 1,
			})
			register.insert(ignore_permissions=True)

	frappe.db.commit()

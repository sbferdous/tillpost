# Copyright (c) 2026, Tillpost and contributors
"""Halkhata became information only (build 18): the first version booked each day into Finance's cash with a
journal entry ("HALKHATA-<date>"). Move those days into old-sales records and cancel the entries, so the paper
book stops changing the shop's cash. The days keep their opening cash, sales and expenses."""

import frappe
from frappe.utils import flt


def execute():
	from tillpost.api.finance import _HK_PREFIX, hk_store_day

	jes = frappe.get_all(
		"Journal Entry",
		filters={"docstatus": 1, "cheque_no": ["like", f"{_HK_PREFIX}%"]},
		fields=["name", "posting_date", "company"],
		order_by="posting_date asc",
	)
	closing: dict[str, float] = {}
	for je in jes:
		sold = expenses = gap = 0.0
		for line in frappe.get_all("Journal Entry Account", filters={"parent": je.name}, fields=["account", "debit_in_account_currency as dr", "credit_in_account_currency as cr"]):
			name, root = frappe.db.get_value("Account", line.account, ["account_name", "root_type"]) or ("", "")
			if root == "Income":
				sold += flt(line.cr)
			elif name == "Halkhata expenses":
				expenses += flt(line.dr)
			elif name == "Money gone without a record":
				gap -= flt(line.dr)
			elif root == "Equity":
				gap += flt(line.cr)
		opening = closing.get(je.company, 0.0) + gap
		closing[je.company] = opening + sold - expenses
		hk_store_day(je.company, str(je.posting_date), opening, sold, expenses)
		frappe.get_doc("Journal Entry", je.name).cancel()
	frappe.db.commit()

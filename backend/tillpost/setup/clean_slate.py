# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Zero-data production start.

The embedded site seed is a snapshot of a development database: it carries demo customers,
items, invoices, an employee and even a stored master-password hash. A new shop must start
empty and run the in-app First-Run Wizard, so the appliance installer calls
reset_to_clean_shop() exactly once, right after `bench new-site`.
"""

from typing import Any

import frappe

CONFIRM_PHRASE = "ERASE-ALL-SHOP-DATA"
_DONE_FLAG = "tillpost_clean_slate_done"

# Business records the seed may carry. Accounts, companies, item groups, UOMs, payment modes,
# price lists and warehouses are configuration and are kept.
_TRANSACTIONS = [
	"Sales Invoice", "POS Invoice", "Sales Order", "Delivery Note",
	"Purchase Invoice", "Purchase Order", "Purchase Receipt",
	"Payment Entry", "Journal Entry", "Stock Entry", "Stock Reconciliation",
	"Loyalty Point Entry", "Repost Item Valuation",
	"GL Entry", "Stock Ledger Entry", "Payment Ledger Entry", "Bin",
	"Tillpost Cash Session", "Tillpost Cash Register", "Tillpost Expense Voucher",
	"Tillpost Historical Sale", "Tillpost Loan Record", "Tillpost Reconciliation Record",
	"Tillpost Recurring Obligation", "Tillpost Business Budget", "Tillpost AI Audit Log",
	"Tillpost Insight State",
]
_MASTERS = ["Item Price", "Item", "Supplier", "Customer", "Contact", "Address", "Employee"]
# Tillpost state kept in system defaults (credentials hash, cashier sessions, bootstrap secret marker).
_DEFAULT_KEYS = ["tillpost_security_credentials", "tillpost_setup_bootstrap_secret", "tillpost_return_policy"]


def _wipe(doctype: str) -> int:
	if not frappe.db.exists("DocType", doctype):
		return 0
	meta = frappe.get_meta(doctype)
	for df in meta.get_table_fields():
		frappe.db.delete(df.options, {"parenttype": doctype})
	count = frappe.db.count(doctype)
	frappe.db.delete(doctype)
	return count


def reset_to_clean_shop(confirm: str | None = None) -> dict[str, Any]:
	"""Delete every business record and stored credential so the shop starts at zero.

	Guards (all required): the exact confirm phrase, a site declared `tillpost_environment:
	production`, and the one-time flag not yet set. It refuses on TEST sandboxes, whose demo
	data is wanted, and never runs twice on a live shop.
	"""
	if confirm != CONFIRM_PHRASE:
		return {"success": False, "error": f"Refused: pass confirm='{CONFIRM_PHRASE}'."}
	env = str(frappe.conf.get("tillpost_environment") or "").strip().lower()
	if env not in ("production", "prod", "live"):
		return {"success": False, "error": f"Refused: only for a fresh production site (environment='{env}')."}
	if frappe.conf.get(_DONE_FLAG):
		return {"success": False, "error": "Refused: this site was already reset once; it may hold real data now."}

	removed: dict[str, int] = {}
	for dt in _TRANSACTIONS + _MASTERS:
		n = _wipe(dt)
		if n:
			removed[dt] = n
	for key in _DEFAULT_KEYS:
		frappe.db.sql("delete from `tabDefaultValue` where defkey=%s", key)
	# The developer shop's name/phone/address; the First-Run Wizard asks for the real ones.
	frappe.db.sql("delete from `tabDefaultValue` where defkey like 'tillpost\\_shop\\_%%'")
	# Restart document numbering (ACC-SINV-2026-00001, HR-EMP-00001, ...).
	frappe.db.sql("delete from `tabSeries`")

	from tillpost.setup.seeding import seed_walk_in_customer

	seed_walk_in_customer()
	frappe.db.commit()

	from frappe.installer import update_site_config

	update_site_config(_DONE_FLAG, 1)
	_remove_bootstrap_file()
	return {"success": True, "removed": removed}


def _remove_bootstrap_file() -> None:
	"""A seeded bootstrap secret file would let whoever made the seed run first-time setup."""
	import os

	try:
		from tillpost.api.auth import get_bootstrap_secret_path
	except ImportError:  # older auth module without file-based bootstrap secrets
		return
	path = get_bootstrap_secret_path()
	if os.path.exists(path):
		os.remove(path)

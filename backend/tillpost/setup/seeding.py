# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Tillpost Catalog Seeding Module.

Provides idempotent seeding functions for:
1. Item Group 'Saree' under parent 'All Item Groups'
2. Garment Item 'FER-SR-01001-FS' ('Cotton Jamdani Saree (Navy Blue)')
   with child barcode 'FER01001' (barcode_type='')
3. Item Price under 'Standard Selling' at BDT 4,500.0
4. Opening stock of 10 Nos @ BDT 2,800.0 valuation rate into discovered shop warehouse
   via native Stock Reconciliation (purpose='Opening Stock') and Balance Sheet temporary account.
"""

from typing import Any

import frappe
from frappe.utils import flt, nowdate, nowtime

from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_price_list,
	discover_warehouse,
	get_pos_master_context,
)


def seed_item_group(
	group_name: str = "Saree", parent_item_group: str = "All Item Groups"
) -> str:
	"""Ensure Item Group exists under parent 'All Item Groups' idempotently."""
	if frappe.db.exists("Item Group", group_name):
		return group_name

	if not frappe.db.exists("Item Group", parent_item_group):
		# Fallback to root item group
		root_groups = frappe.get_all(
			"Item Group",
			filters={"is_group": 1, "parent_item_group": ""},
			fields=["name"],
			limit=1,
		)
		parent_item_group = root_groups[0].name if root_groups else "All Item Groups"

	doc = frappe.get_doc({
		"doctype": "Item Group",
		"item_group_name": group_name,
		"parent_item_group": parent_item_group,
		"is_group": 0,
	})
	doc.insert(ignore_permissions=True)
	return doc.name


def seed_garment_item(
	item_code: str = "FER-SR-01001-FS",
	item_name: str = "Cotton Jamdani Saree (Navy Blue)",
	item_group: str = "Saree",
	stock_uom: str = "Nos",
	barcode: str = "FER01001",
) -> str:
	"""Ensure garment Item and associated barcode child record exist idempotently.

	Note: barcode_type is intentionally set to empty string '' to prevent
	external standard checksum validation errors (e.g. EAN / UPC checksum)
	on internal shop barcodes, while strictly enforcing uniqueness.
	"""
	# Ensure item group exists first
	seed_item_group(group_name=item_group)

	if frappe.db.exists("Item", item_code):
		item = frappe.get_doc("Item", item_code)
		modified = False

		existing_barcodes = [b.barcode for b in item.barcodes]
		if barcode and barcode not in existing_barcodes:
			item.append(
				"barcodes",
				{
					"barcode": barcode,
					"barcode_type": "",  # Blank avoids checksum failure
					"uom": stock_uom,
				},
			)
			modified = True

		if item.is_stock_item != 1:
			item.is_stock_item = 1
			modified = True

		if item.is_sales_item != 1:
			item.is_sales_item = 1
			modified = True

		if modified:
			item.save(ignore_permissions=True)
		return item.name

	# Create new Item
	item = frappe.get_doc({
		"doctype": "Item",
		"item_code": item_code,
		"item_name": item_name,
		"item_group": item_group,
		"stock_uom": stock_uom,
		"is_stock_item": 1,
		"is_sales_item": 1,
		"is_purchase_item": 1,
		"barcodes": [
			{
				"barcode": barcode,
				"barcode_type": "",
				"uom": stock_uom,
			}
		]
		if barcode
		else [],
	})
	item.insert(ignore_permissions=True)
	return item.name


def seed_item_price(
	item_code: str = "FER-SR-01001-FS",
	price_list: str = "Standard Selling",
	price_list_rate: float = 4500.0,
	uom: str = "Nos",
	currency: str | None = None,
) -> str:
	"""Ensure Item Price record exists under specified Price List idempotently."""
	if not currency:
		currency = frappe.db.get_value("Price List", price_list, "currency") or "BDT"

	existing_price = frappe.db.get_value(
		"Item Price",
		{"item_code": item_code, "price_list": price_list},
		["name", "price_list_rate"],
		as_dict=True,
	)

	if existing_price:
		if flt(existing_price.price_list_rate) != flt(price_list_rate):
			doc = frappe.get_doc("Item Price", existing_price.name)
			doc.price_list_rate = price_list_rate
			doc.save(ignore_permissions=True)
		return existing_price.name

	doc = frappe.get_doc({
		"doctype": "Item Price",
		"item_code": item_code,
		"price_list": price_list,
		"price_list_rate": price_list_rate,
		"uom": uom,
		"currency": currency,
		"selling": 1,
	})
	doc.insert(ignore_permissions=True)
	return doc.name


def check_opening_stock_seeded(
	item_code: str = "FER-SR-01001-FS",
	warehouse: str | None = None,
	company: str | None = None,
) -> dict | None:
	"""Check whether opening stock or prior stock transactions have already been established.

	IDEMPOTENCY GUARANTEE:
	Operational transactions (e.g. retail sales reducing stock from 10 to 9) must NOT
	cause setup/seeding to re-inject opening stock.

	Checks:
	1. Existing submitted Stock Reconciliation (docstatus=1) with purpose='Opening Stock'
	   for the specified item, warehouse, and company.
	2. Defense-in-depth: Any active (non-cancelled) Stock Ledger Entry for the item
	   and warehouse, confirming that inventory lifecycle has already commenced.

	Returns:
	    dict with existing voucher and stock information if opening stock is satisfied,
	    or None if no opening stock or transactions exist.
	"""
	resolved_company = discover_company(company)
	resolved_warehouse = discover_warehouse(
		company=resolved_company, warehouse=warehouse
	)

	# Check 1: Existing submitted Stock Reconciliation with purpose="Opening Stock"
	existing_reco = frappe.db.sql(
		"""
		SELECT sr.name, sr.posting_date, sri.qty, sri.valuation_rate
		FROM `tabStock Reconciliation` sr
		INNER JOIN `tabStock Reconciliation Item` sri ON sri.parent = sr.name
		WHERE sr.docstatus = 1
		  AND sr.purpose = 'Opening Stock'
		  AND sr.company = %(company)s
		  AND sri.item_code = %(item_code)s
		  AND sri.warehouse = %(warehouse)s
		ORDER BY sr.creation DESC
		LIMIT 1
		""",
		{
			"company": resolved_company,
			"item_code": item_code,
			"warehouse": resolved_warehouse,
		},
		as_dict=True,
	)

	if existing_reco:
		bin_qty = flt(
			frappe.db.get_value(
				"Bin",
				{"item_code": item_code, "warehouse": resolved_warehouse},
				"actual_qty",
			)
			or 0.0
		)
		return {
			"status": "already_satisfied",
			"voucher_no": existing_reco[0].name,
			"item_code": item_code,
			"warehouse": resolved_warehouse,
			"current_qty": bin_qty,
			"initial_qty": flt(existing_reco[0].qty),
			"valuation_rate": flt(existing_reco[0].valuation_rate),
		}

	# Check 2: Defense-in-depth: Any non-cancelled Stock Ledger Entry
	existing_sle = frappe.db.get_value(
		"Stock Ledger Entry",
		{
			"company": resolved_company,
			"item_code": item_code,
			"warehouse": resolved_warehouse,
			"is_cancelled": 0,
		},
		["voucher_type", "voucher_no", "qty_after_transaction", "valuation_rate"],
		as_dict=True,
	)

	if existing_sle:
		bin_qty = flt(
			frappe.db.get_value(
				"Bin",
				{"item_code": item_code, "warehouse": resolved_warehouse},
				"actual_qty",
			)
			or 0.0
		)
		return {
			"status": "already_satisfied",
			"voucher_no": existing_sle.voucher_no,
			"voucher_type": existing_sle.voucher_type,
			"item_code": item_code,
			"warehouse": resolved_warehouse,
			"current_qty": bin_qty,
			"initial_qty": flt(existing_sle.qty_after_transaction),
			"valuation_rate": flt(existing_sle.valuation_rate),
		}

	return None


def seed_walk_in_customer(
	customer_name: str = "Walk-in Customer",
	customer_group: str | None = None,
	territory: str | None = None,
) -> str:
	"""Ensure walk-in customer exists idempotently.

	Handles both 'Customer Name' and 'Naming Series' (e.g. CUST-00001)
	customer naming modes in ERPNext Selling Settings.

	Returns:
		str: Primary key `name` of the customer document.
	"""
	existing = frappe.db.get_value(
		"Customer",
		filters={"customer_name": customer_name},
		fieldname="name",
	) or frappe.db.get_value(
		"Customer",
		filters={"name": customer_name},
		fieldname="name",
	)
	if existing:
		if frappe.db.get_value("Customer", existing, "disabled"):
			frappe.db.set_value("Customer", existing, "disabled", 0)
		return existing

	if not customer_group:
		cust_group = frappe.db.get_single_value("Selling Settings", "customer_group")
		if cust_group and frappe.db.exists("Customer Group", cust_group):
			customer_group = cust_group
		elif frappe.db.exists("Customer Group", "Individual"):
			customer_group = "Individual"
		else:
			cgs = frappe.get_all("Customer Group", filters={"is_group": 0}, limit=1)
			customer_group = cgs[0].name if cgs else None

	if not territory:
		terr = frappe.db.get_single_value("Selling Settings", "territory")
		if terr and frappe.db.exists("Territory", terr):
			territory = terr
		elif frappe.db.exists("Territory", "Bangladesh"):
			territory = "Bangladesh"
		else:
			terrs = frappe.get_all("Territory", filters={"is_group": 0}, limit=1)
			territory = terrs[0].name if terrs else None

	doc = frappe.get_doc({
		"doctype": "Customer",
		"customer_name": customer_name,
		"customer_type": "Individual",
		"customer_group": customer_group,
		"territory": territory,
	})
	doc.insert(ignore_permissions=True)
	return doc.name


def seed_opening_stock(
	item_code: str = "FER-SR-01001-FS",
	warehouse: str | None = None,
	qty: float = 10.0,
	valuation_rate: float = 2800.0,
	company: str | None = None,
) -> dict:
	"""Receive opening stock into warehouse idempotently using native Stock Reconciliation.

	CRITICAL ACCOUNTING REQUIREMENT:
	For purpose="Opening Stock", expense_account MUST have report_type="Balance Sheet".
	Defaulting to Company.stock_adjustment_account ('Stock Adjustment - DS') triggers
	OpeningEntryAccountError because it is a Profit and Loss account.
	We resolve to a Balance Sheet Temporary Opening or Equity Opening account.

	IDEMPOTENCY BEHAVIOR:
	Guarded against operational decrements (e.g. retail sales reducing stock from 10 to 9).
	Checks whether an opening stock reconciliation or stock ledger entries have already
	been established for this item/warehouse before attempting to inject opening inventory.
	"""
	resolved_company = discover_company(company)
	resolved_warehouse = discover_warehouse(
		company=resolved_company, warehouse=warehouse
	)

	# Check whether opening stock has already been established
	existing_record = check_opening_stock_seeded(
		item_code=item_code,
		warehouse=resolved_warehouse,
		company=resolved_company,
	)
	if existing_record:
		return existing_record

	# Secondary check: bin balance already meets or exceeds target
	current_qty = flt(
		frappe.db.get_value(
			"Bin",
			{"item_code": item_code, "warehouse": resolved_warehouse},
			"actual_qty",
		)
		or 0.0
	)
	if current_qty >= qty:
		return {
			"status": "already_satisfied",
			"item_code": item_code,
			"warehouse": resolved_warehouse,
			"current_qty": current_qty,
			"valuation_rate": valuation_rate,
		}

	# Dynamically resolve Balance Sheet Temporary Opening account
	temp_account = (
		frappe.db.get_value(
			"Account",
			{
				"company": resolved_company,
				"account_type": "Temporary",
				"is_group": 0,
				"disabled": 0,
			},
			"name",
		)
		or frappe.db.get_value(
			"Account",
			{
				"company": resolved_company,
				"report_type": "Balance Sheet",
				"is_group": 0,
				"disabled": 0,
				"account_name": ["like", "%Temporary Opening%"],
			},
			"name",
		)
		or frappe.db.get_value(
			"Account",
			{
				"company": resolved_company,
				"report_type": "Balance Sheet",
				"account_type": "Equity",
				"is_group": 0,
				"disabled": 0,
				"account_name": ["like", "%Opening%"],
			},
			"name",
		)
		or frappe.db.get_value(
			"Account",
			{
				"company": resolved_company,
				"report_type": "Balance Sheet",
				"is_group": 0,
				"disabled": 0,
				"name": ["like", "%Opening%"],
			},
			"name",
		)
	)

	if not temp_account:
		frappe.throw(
			f"No suitable Balance Sheet Temporary Opening Account found for company '{resolved_company}'."
		)

	# Verify report_type is strictly Balance Sheet
	rep_type = frappe.db.get_value("Account", temp_account, "report_type")
	if rep_type != "Balance Sheet":
		frappe.throw(
			f"Account '{temp_account}' has report_type '{rep_type}'; must be 'Balance Sheet' for opening stock."
		)

	cost_center = discover_cost_center(company=resolved_company)

	sr = frappe.get_doc({
		"doctype": "Stock Reconciliation",
		"company": resolved_company,
		"purpose": "Opening Stock",
		"posting_date": nowdate(),
		"posting_time": nowtime(),
		"set_posting_time": 1,
		"expense_account": temp_account,
		"cost_center": cost_center,
		"items": [
			{
				"item_code": item_code,
				"warehouse": resolved_warehouse,
				"qty": qty,
				"valuation_rate": valuation_rate,
			}
		],
	})
	sr.insert(ignore_permissions=True)
	sr.submit()

	return {
		"status": "created",
		"voucher_no": sr.name,
		"item_code": item_code,
		"warehouse": resolved_warehouse,
		"qty": qty,
		"valuation_rate": valuation_rate,
	}


@frappe.whitelist(methods=["POST"])
def seed_slice1_catalog(
	company: str | None = None,
	warehouse: str | None = None,
	ensure_walk_in: bool = True,
) -> dict:
	"""Master seeding entry point for Tillpost Vertical Slice 1.

	Requires System Manager or Stock Manager role. Restricted to POST requests.
	Ensures Walk-in Customer, Item Group 'Saree', Garment Item 'FER-SR-01001-FS'
	with barcode 'FER01001', Standard Selling price BDT 4,500.0, and opening stock
	of 10 Nos @ BDT 2,800.0.
	"""
	frappe.only_for(["System Manager", "Stock Manager"])

	# Step 0: Ensure Walk-in Customer exists (seeding mutation)
	if ensure_walk_in:
		seed_walk_in_customer()

	# Step 1: Discover active context (strictly read-only query)
	context = get_pos_master_context(
		company=company,
		warehouse=warehouse,
	)

	# Step 2: Ensure Item Group exists
	item_group = seed_item_group(group_name="Saree", parent_item_group="All Item Groups")

	# Step 3: Seed Garment Item with internal barcode
	item_code = seed_garment_item(
		item_code="FER-SR-01001-FS",
		item_name="Cotton Jamdani Saree (Navy Blue)",
		item_group=item_group,
		stock_uom="Nos",
		barcode="FER01001",
	)

	# Step 4: Seed Selling Price
	price_name = seed_item_price(
		item_code=item_code,
		price_list=context["price_list"],
		price_list_rate=4500.0,
		uom="Nos",
		currency=context["currency"],
	)

	# Step 5: Seed Opening Stock
	stock_res = seed_opening_stock(
		item_code=item_code,
		warehouse=context["warehouse"],
		qty=10.0,
		valuation_rate=2800.0,
		company=context["company"],
	)

	return {
		"success": True,
		"master_context": context,
		"item_group": item_group,
		"item_code": item_code,
		"item_price": price_name,
		"stock": stock_res,
	}


@frappe.whitelist(methods=["POST"])
def seed_catalog(
	company: str | None = None,
	warehouse: str | None = None,
	ensure_walk_in: bool = True,
) -> dict:
	"""Alias for seed_slice1_catalog."""
	return seed_slice1_catalog(
		company=company,
		warehouse=warehouse,
		ensure_walk_in=ensure_walk_in,
	)


@frappe.whitelist(methods=["POST"])
def seed_payment_modes(company: str | None = None) -> dict[str, Any]:
	"""Ensure Cash, Card, bKash, and Nagad payment modes and accounts exist idempotently."""
	resolved_company = discover_company(company)
	comp_abbr = frappe.db.get_value("Company", resolved_company, "abbr") or "DS"

	# 1. Ensure leaf Bank and Wallet accounts exist
	bank_parent = f"Bank Accounts - {comp_abbr}"
	if not frappe.db.exists("Account", bank_parent):
		bank_groups = frappe.get_all(
			"Account",
			filters={"company": resolved_company, "account_type": "Bank", "is_group": 1},
			fields=["name"],
			limit=1,
		)
		bank_parent = bank_groups[0].name if bank_groups else f"Current Assets - {comp_abbr}"

	accounts_to_ensure = [
		{"name": f"Shop Bank - {comp_abbr}", "account_name": "Shop Bank", "type": "Bank"},
		{"name": f"bKash Wallet - {comp_abbr}", "account_name": "bKash Wallet", "type": "Bank"},
		{"name": f"Nagad Wallet - {comp_abbr}", "account_name": "Nagad Wallet", "type": "Bank"},
	]

	for acc_info in accounts_to_ensure:
		if not frappe.db.exists("Account", acc_info["name"]):
			try:
				acc_doc = frappe.get_doc({
					"doctype": "Account",
					"account_name": acc_info["account_name"],
					"parent_account": bank_parent,
					"company": resolved_company,
					"account_type": acc_info["type"],
					"currency": "BDT",
					"is_group": 0,
				})
				acc_doc.insert(ignore_permissions=True)
			except Exception:
				pass

	cash_acc = discover_cash_account(company=resolved_company)

	modes_map = {
		"Cash": cash_acc,
		"Card": f"Shop Bank - {comp_abbr}",
		"bKash": f"bKash Wallet - {comp_abbr}",
		"Nagad": f"Nagad Wallet - {comp_abbr}",
	}

	for mop_name, default_acc in modes_map.items():
		if not frappe.db.exists("Mode of Payment", mop_name):
			try:
				mop_doc = frappe.get_doc({
					"doctype": "Mode of Payment",
					"mode_of_payment": mop_name,
					"type": "Cash" if mop_name == "Cash" else "Bank",
					"enabled": 1,
				})
				mop_doc.insert(ignore_permissions=True)
			except Exception:
				pass

		# Ensure child table entry exists
		existing_acc = frappe.db.get_value(
			"Mode of Payment Account",
			{"parent": mop_name, "company": resolved_company},
			"name",
		)
		if not existing_acc and frappe.db.exists("Account", default_acc):
			try:
				m_doc = frappe.get_doc("Mode of Payment", mop_name)
				m_doc.append("accounts", {
					"company": resolved_company,
					"default_account": default_acc,
				})
				m_doc.save(ignore_permissions=True)
			except Exception:
				pass

	return {"success": True, "modes": modes_map}


def cleanup_demo_catalog_and_transactions() -> dict[str, Any]:
	"""Idempotently purge legacy demo records belonging to 'Tillpost (Demo)' company

	and remove dummy SKUs (SKU001-SKU010) and test groups.
	"""
	dummy_skus = [f"SKU{i:03d}" for i in range(1, 11)]

	# 1. Cancel and delete Sales Invoices belonging to Tillpost (Demo)
	demo_sinvs = frappe.db.get_all("Sales Invoice", filters={"company": "Tillpost (Demo)"}, pluck="name")
	for inv in demo_sinvs:
		try:
			doc = frappe.get_doc("Sales Invoice", inv)
			if doc.docstatus == 1:
				doc.cancel()
			frappe.delete_doc("Sales Invoice", inv, force=1)
		except Exception:
			pass

	# 2. Cancel and delete Purchase Invoices belonging to Tillpost (Demo)
	demo_pinvs = frappe.db.get_all("Purchase Invoice", filters={"company": "Tillpost (Demo)"}, pluck="name")
	for pinv in demo_pinvs:
		try:
			pdoc = frappe.get_doc("Purchase Invoice", pinv)
			if pdoc.docstatus == 1:
				pdoc.cancel()
			frappe.delete_doc("Purchase Invoice", pinv, force=1)
		except Exception:
			pass

	# 3. Clean remaining GL & Stock ledger entries for Tillpost (Demo)
	frappe.db.sql('delete from `tabGL Entry` where company = "Tillpost (Demo)"')
	frappe.db.sql('delete from `tabStock Ledger Entry` where company = "Tillpost (Demo)"')

	# 4. Clean Bins, Item Prices, and Vouchers for dummy skus and Saree
	deleted_items = []
	all_demo_items = list(dummy_skus) + ["FER-SR-01001-FS"]
	for sku in all_demo_items:
		if frappe.db.exists("Item", sku):
			try:
				from tillpost.api.products import purge_item_nuclear
				purge_item_nuclear(sku)
				deleted_items.append(sku)
			except Exception:
				frappe.db.sql("delete from `tabBin` where item_code = %s", (sku,))
				frappe.db.sql("delete from `tabItem Price` where item_code = %s", (sku,))
				frappe.delete_doc("Item", sku, force=1)
				deleted_items.append(sku)

	# 5. Clean dummy Item Groups
	deleted_groups = []
	dummy_groups = ["3 piece", "A3", "a2", "aaa", "Demo Item Group", "Saree"]
	for grp in dummy_groups:
		if frappe.db.exists("Item Group", grp):
			frappe.db.sql("UPDATE `tabItem` SET item_group = 'All Item Groups' WHERE item_group = %s", (grp,))
			frappe.delete_doc("Item Group", grp, force=1)
			deleted_groups.append(grp)

	frappe.db.commit()
	return {
		"success": True,
		"deleted_items": deleted_items,
		"deleted_groups": deleted_groups,
	}


def seed_shop_taxonomy() -> dict[str, Any]:
	"""Idempotently seed canonical shop Item Group hierarchy under 'All Item Groups'.

	Canonical Categories:
	- 2 Piece, 1 Piece, Kurti, Shirt, Pant, Western Clothes
	- Undergarments (group) -> Bra, Panty
	"""
	top_level_leaves = ["2 Piece", "1 Piece", "Kurti", "Shirt", "Pant", "Western Clothes"]
	for cat in top_level_leaves:
		if not frappe.db.exists("Item Group", cat):
			frappe.get_doc({
				"doctype": "Item Group",
				"item_group_name": cat,
				"parent_item_group": "All Item Groups",
				"is_group": 0,
			}).insert(ignore_permissions=True)

	# Undergarments parent group
	if not frappe.db.exists("Item Group", "Undergarments"):
		frappe.get_doc({
			"doctype": "Item Group",
			"item_group_name": "Undergarments",
			"parent_item_group": "All Item Groups",
			"is_group": 1,
		}).insert(ignore_permissions=True)
	else:
		frappe.db.set_value("Item Group", "Undergarments", "is_group", 1)

	# Undergarments subcategories
	for sub in ["Bra", "Panty"]:
		if not frappe.db.exists("Item Group", sub):
			frappe.get_doc({
				"doctype": "Item Group",
				"item_group_name": sub,
				"parent_item_group": "Undergarments",
				"is_group": 0,
			}).insert(ignore_permissions=True)

	frappe.db.commit()
	return {"success": True}



# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Dynamic Master Discovery for Tillpost.

Discovers active ERPNext configuration records (Company, Warehouse,
Cash Account, Income Account, Price List, Customer, Cost Center, Currency)
without hardcoded database names or assumptions.
"""

from typing import Any
import frappe


def _parse_bool(val: Any, default: bool = True) -> bool:
	"""Helper to safely parse boolean values from API query parameters or kwargs."""
	if val is None:
		return default
	if isinstance(val, bool):
		return val
	if isinstance(val, (int, float)):
		return bool(val)
	if isinstance(val, str):
		return val.lower() in ("1", "true", "yes", "t")
	return bool(val)


def discover_company(company: str | None = None) -> str:
	"""Discover the active Company.

	Order of resolution:
	1. If `company` parameter is provided and exists in tabCompany, return it.
	2. Check frappe.db.get_single_value("Global Defaults", "default_company").
	3. Check user/system default via frappe.defaults.get_user_default("Company")
	   or frappe.db.get_default("company").
	4. Fallback to first non-group Company from tabCompany ordered by creation.
	"""
	if company:
		if frappe.db.exists("Company", company):
			return company
		frappe.throw(f"Specified company '{company}' does not exist.")

	# 1. Global Defaults
	default_comp = frappe.db.get_single_value("Global Defaults", "default_company")
	if default_comp and frappe.db.exists("Company", default_comp):
		return default_comp

	# 2. User / System Default
	user_default = frappe.defaults.get_user_default("Company") or frappe.db.get_default("company")
	if user_default and frappe.db.exists("Company", user_default):
		return user_default

	# 3. First non-group company
	companies = frappe.get_all(
		"Company",
		filters={"is_group": 0},
		fields=["name"],
		order_by="creation asc",
		limit=1,
	)
	if companies:
		return companies[0].name

	# 4. Any company
	any_comp = frappe.get_all("Company", fields=["name"], order_by="creation asc", limit=1)
	if any_comp:
		return any_comp[0].name

	frappe.throw("No active Company found in database.")


def discover_warehouse(company: str | None = None, warehouse: str | None = None) -> str:
	"""Discover active leaf Warehouse for the resolved Company.

	Order of resolution:
	1. If `warehouse` provided, verify it exists, belongs to company, and is_group=0.
	2. Check Stock Settings default_warehouse if it belongs to company, is_group=0, and enabled.
	3. Query leaf warehouses for company, prioritizing names containing
	   'Stores', 'Shop', 'Retail', or 'Finished Goods'.
	4. Fallback to first leaf warehouse (is_group=0, disabled=0).
	"""
	resolved_company = discover_company(company)

	if warehouse:
		wh_info = frappe.db.get_value(
			"Warehouse",
			warehouse,
			["company", "is_group", "disabled"],
			as_dict=True,
		)
		if not wh_info:
			frappe.throw(f"Warehouse '{warehouse}' does not exist.")
		if wh_info.company != resolved_company:
			frappe.throw(
				f"Warehouse '{warehouse}' does not belong to company '{resolved_company}'."
			)
		if wh_info.is_group:
			frappe.throw(f"Warehouse '{warehouse}' is a group warehouse; leaf warehouse required.")
		if wh_info.disabled:
			frappe.throw(f"Warehouse '{warehouse}' is disabled.")
		return warehouse

	# 0. Tillpost configured default_warehouse
	tillpost_default = frappe.db.get_default("tillpost_default_warehouse")
	if tillpost_default:
		wh_info = frappe.db.get_value(
			"Warehouse",
			tillpost_default,
			["company", "is_group", "disabled"],
			as_dict=True,
		)
		if (
			wh_info
			and wh_info.company == resolved_company
			and not wh_info.is_group
			and not wh_info.disabled
		):
			return tillpost_default

	# 1. Stock Settings default_warehouse
	stock_default = frappe.db.get_single_value("Stock Settings", "default_warehouse")
	if stock_default:
		wh_info = frappe.db.get_value(
			"Warehouse",
			stock_default,
			["company", "is_group", "disabled"],
			as_dict=True,
		)
		if (
			wh_info
			and wh_info.company == resolved_company
			and not wh_info.is_group
			and not wh_info.disabled
		):
			return stock_default

	# 2. Query leaf warehouses for company
	leaf_warehouses = frappe.get_all(
		"Warehouse",
		filters={"company": resolved_company, "is_group": 0, "disabled": 0},
		fields=["name", "warehouse_name"],
		order_by="creation asc",
	)
	if not leaf_warehouses:
		frappe.throw(f"No active leaf warehouse found for company '{resolved_company}'.")

	# Priority name match
	preferred = ["stores", "shop", "retail", "finished goods"]
	for pref in preferred:
		for wh in leaf_warehouses:
			if pref in wh.warehouse_name.lower():
				return wh.name

	return leaf_warehouses[0].name


def discover_cash_account(company: str | None = None) -> str:
	"""Discover active Cash Account for Company.

	Order of resolution:
	1. Company default_cash_account.
	2. Mode of Payment 'Cash' child table mapping for resolved company.
	3. Account with company=company, account_type="Cash", is_group=0, disabled=0.
	4. Account with company=company, root_type="Asset", account_name like "%Cash%", is_group=0, disabled=0.
	"""
	resolved_company = discover_company(company)

	# 1. Company default_cash_account
	comp_default = frappe.db.get_value("Company", resolved_company, "default_cash_account")
	if comp_default:
		acc = frappe.db.get_value("Account", comp_default, ["is_group", "disabled"], as_dict=True)
		if acc and not acc.is_group and not acc.disabled:
			return comp_default

	# 2. Mode of Payment 'Cash' child table mapping
	mop_account = frappe.db.get_value(
		"Mode of Payment Account",
		{"parent": "Cash", "company": resolved_company},
		"default_account",
	)
	if mop_account:
		acc = frappe.db.get_value("Account", mop_account, ["is_group", "disabled"], as_dict=True)
		if acc and not acc.is_group and not acc.disabled:
			return mop_account

	# 3. Account with account_type="Cash"
	cash_accounts = frappe.get_all(
		"Account",
		filters={
			"company": resolved_company,
			"account_type": "Cash",
			"is_group": 0,
			"disabled": 0,
		},
		fields=["name"],
		order_by="creation asc",
	)
	if cash_accounts:
		return cash_accounts[0].name

	# 4. Account with root_type="Asset" and name containing "Cash"
	asset_cash = frappe.get_all(
		"Account",
		filters={
			"company": resolved_company,
			"root_type": "Asset",
			"is_group": 0,
			"disabled": 0,
			"account_name": ["like", "%Cash%"],
		},
		fields=["name"],
		order_by="creation asc",
	)
	if asset_cash:
		return asset_cash[0].name

	frappe.throw(f"No active Cash Account found for company '{resolved_company}'.")


def discover_payment_account(mode_of_payment: str = "Cash", company: str | None = None) -> str:
	"""Discover active Account for given Mode of Payment (Cash, Card, bKash, Nagad)."""
	resolved_company = discover_company(company)
	mop = str(mode_of_payment or "Cash").strip()

	# 1. Check child table Mode of Payment Account
	mop_account = frappe.db.get_value(
		"Mode of Payment Account",
		{"parent": mop, "company": resolved_company},
		"default_account",
	)
	if mop_account:
		acc = frappe.db.get_value("Account", mop_account, ["is_group", "disabled"], as_dict=True)
		if acc and not acc.is_group and not acc.disabled:
			return mop_account

	# 2. If Cash, return discover_cash_account
	if mop.lower() == "cash":
		return discover_cash_account(company=resolved_company)

	# 3. For Card, bKash, Nagad, find account containing name
	matches = frappe.get_all(
		"Account",
		filters={
			"company": resolved_company,
			"is_group": 0,
			"disabled": 0,
			"account_name": ["like", f"%{mop}%"],
		},
		fields=["name"],
		order_by="creation asc",
	)
	if matches:
		return matches[0].name

	# 4. Any leaf Bank account
	bank_accounts = frappe.get_all(
		"Account",
		filters={
			"company": resolved_company,
			"account_type": "Bank",
			"is_group": 0,
			"disabled": 0,
		},
		fields=["name"],
		order_by="creation asc",
	)
	if bank_accounts:
		return bank_accounts[0].name

	# 5. Fallback to cash account
	return discover_cash_account(company=resolved_company)


def discover_income_account(company: str | None = None) -> str:
	"""Discover active Income Account for Company.

	Order of resolution:
	1. Company default_income_account.
	2. Account with company=company, root_type="Income", account_name like "%Sales%", is_group=0, disabled=0.
	3. Any Account with company=company, root_type="Income", is_group=0, disabled=0.
	"""
	resolved_company = discover_company(company)

	# 1. Company default_income_account
	comp_default = frappe.db.get_value("Company", resolved_company, "default_income_account")
	if comp_default:
		acc = frappe.db.get_value("Account", comp_default, ["is_group", "disabled"], as_dict=True)
		if acc and not acc.is_group and not acc.disabled:
			return comp_default

	# 2. Account with root_type="Income" and name like "%Sales%"
	sales_income = frappe.get_all(
		"Account",
		filters={
			"company": resolved_company,
			"root_type": "Income",
			"is_group": 0,
			"disabled": 0,
			"account_name": ["like", "%Sales%"],
		},
		fields=["name"],
		order_by="creation asc",
	)
	if sales_income:
		return sales_income[0].name

	# 3. Any active Income leaf account
	any_income = frappe.get_all(
		"Account",
		filters={"company": resolved_company, "root_type": "Income", "is_group": 0, "disabled": 0},
		fields=["name"],
		order_by="creation asc",
	)
	if any_income:
		return any_income[0].name

	frappe.throw(f"No active Income Account found for company '{resolved_company}'.")


def discover_price_list(price_list: str | None = None) -> str:
	"""Discover active Price List for POS sales.

	Order of resolution:
	1. If `price_list` provided, verify it exists, selling=1, enabled=1.
	2. Check Selling Settings selling_price_list.
	3. Check if "Standard Selling" exists with selling=1, enabled=1.
	4. Query any Price List with selling=1, enabled=1.
	"""
	if price_list:
		pl = frappe.db.get_value("Price List", price_list, ["selling", "enabled"], as_dict=True)
		if not pl:
			frappe.throw(f"Price List '{price_list}' does not exist.")
		if not pl.selling:
			frappe.throw(f"Price List '{price_list}' is not a selling price list.")
		if not pl.enabled:
			frappe.throw(f"Price List '{price_list}' is disabled.")
		return price_list

	# 1. Selling Settings
	selling_settings_pl = frappe.db.get_single_value("Selling Settings", "selling_price_list")
	if selling_settings_pl:
		pl = frappe.db.get_value(
			"Price List", selling_settings_pl, ["selling", "enabled"], as_dict=True
		)
		if pl and pl.selling and pl.enabled:
			return selling_settings_pl

	# 2. Standard Selling
	std_selling = frappe.db.get_value(
		"Price List", "Standard Selling", ["selling", "enabled"], as_dict=True
	)
	if std_selling and std_selling.selling and std_selling.enabled:
		return "Standard Selling"

	# 3. Any active selling price list
	active_pls = frappe.get_all(
		"Price List",
		filters={"selling": 1, "enabled": 1},
		fields=["name"],
		order_by="creation asc",
	)
	if active_pls:
		return active_pls[0].name

	frappe.throw("No active Selling Price List found.")


def discover_buying_price_list(price_list: str | None = None) -> str:
	"""Discover active Price List for purchasing.

	Order of resolution:
	1. If `price_list` provided, verify it exists, buying=1, enabled=1.
	2. Check Buying Settings buying_price_list.
	3. Check if "Standard Buying" exists with buying=1, enabled=1.
	4. Query any Price List with buying=1, enabled=1.
	"""
	if price_list:
		pl = frappe.db.get_value("Price List", price_list, ["buying", "enabled"], as_dict=True)
		if not pl:
			frappe.throw(f"Price List '{price_list}' does not exist.")
		if not pl.buying:
			frappe.throw(f"Price List '{price_list}' is not a buying price list.")
		if not pl.enabled:
			frappe.throw(f"Price List '{price_list}' is disabled.")
		return price_list

	# 1. Buying Settings
	buying_settings_pl = frappe.db.get_single_value("Buying Settings", "buying_price_list")
	if buying_settings_pl:
		pl = frappe.db.get_value(
			"Price List", buying_settings_pl, ["buying", "enabled"], as_dict=True
		)
		if pl and pl.buying and pl.enabled:
			return buying_settings_pl

	# 2. Standard Buying
	std_buying = frappe.db.get_value(
		"Price List", "Standard Buying", ["buying", "enabled"], as_dict=True
	)
	if std_buying and std_buying.buying and std_buying.enabled:
		return "Standard Buying"

	# 3. Any active buying price list
	active_pls = frappe.get_all(
		"Price List",
		filters={"buying": 1, "enabled": 1},
		fields=["name"],
		order_by="creation asc",
	)
	if active_pls:
		return active_pls[0].name

	frappe.throw("No active Buying Price List found.")


def discover_customer(
	customer: str | None = None,
	**kwargs: Any,
) -> str:
	"""Discover active Customer primary key for POS transactions without side effects.

	Order of resolution:
	1. If `customer` parameter is provided:
	   - Query tabCustomer where name = customer (primary key match, e.g. 'CUST-00001').
	   - Fallback query where customer_name = customer (display name match, e.g. 'Walk-in Customer').
	   - Verify customer exists and is not disabled.
	   - Return customer primary key `name`.
	2. If `customer` is not provided:
	   - Match existing active customer where customer_name == "Walk-in Customer" and disabled == 0.
	   - Match existing active customer where name == "Walk-in Customer" and disabled == 0.
	   - Fallback to first active non-disabled Customer from tabCustomer.
	   - Return customer primary key `name`.
	3. If no active customer exists in the database, raise ValidationError.

	NOTE: This function is strictly read-only and performs zero database writes.
	To seed or ensure Walk-in Customer, call `tillpost.setup.seeding.seed_walk_in_customer()`.
	"""
	if customer:
		cust_info = frappe.db.get_value(
			"Customer",
			filters={"name": customer},
			fieldname=["name", "disabled"],
			as_dict=True,
		)
		if not cust_info:
			cust_info = frappe.db.get_value(
				"Customer",
				filters={"customer_name": customer},
				fieldname=["name", "disabled"],
				as_dict=True,
			)

		if not cust_info:
			frappe.throw(f"Customer '{customer}' does not exist.")
		if cust_info.disabled:
			frappe.throw(f"Customer '{customer}' is disabled.")
		return cust_info.name

	# 1. Match existing active Walk-in Customer by customer_name or name
	walk_in_id = frappe.db.get_value(
		"Customer",
		filters={"customer_name": "Walk-in Customer", "disabled": 0},
		fieldname="name",
	) or frappe.db.get_value(
		"Customer",
		filters={"name": "Walk-in Customer", "disabled": 0},
		fieldname="name",
	)
	if walk_in_id:
		return walk_in_id

	# 2. Fallback to first active non-disabled customer
	active_customers = frappe.get_all(
		"Customer",
		filters={"disabled": 0},
		fields=["name"],
		order_by="creation asc",
		limit=1,
	)
	if active_customers:
		return active_customers[0].name

	frappe.throw(
		"No active Customer found in database. Run catalog seeding to initialize Walk-in Customer."
	)


def discover_cost_center(company: str | None = None) -> str:
	"""Discover default leaf Cost Center for Company."""
	resolved_company = discover_company(company)
	comp_cc = frappe.db.get_value("Company", resolved_company, "cost_center")
	if comp_cc and frappe.db.exists("Cost Center", comp_cc):
		is_group = frappe.db.get_value("Cost Center", comp_cc, "is_group")
		if not is_group:
			return comp_cc

	ccs = frappe.get_all(
		"Cost Center",
		filters={"company": resolved_company, "is_group": 0},
		fields=["name"],
		limit=1,
	)
	if ccs:
		return ccs[0].name
	frappe.throw(f"No active Cost Center found for company '{resolved_company}'.")


def discover_currency(company: str | None = None) -> str:
	"""Discover default currency for Company."""
	resolved_company = discover_company(company)
	curr = frappe.db.get_value("Company", resolved_company, "default_currency")
	if curr:
		return curr
	return frappe.db.get_single_value("Global Defaults", "default_currency") or "BDT"


@frappe.whitelist(methods=["GET", "POST"])
def get_pos_master_context(
	company: str | None = None,
	warehouse: str | None = None,
	customer: str | None = None,
	**kwargs: Any,
) -> dict[str, str]:
	"""Discover all active masters required for Tillpost and catalog seeding.

	Strictly read-only query endpoint. Guaranteed zero database writes.

	Args:
		company: Optional company name override. If None, dynamically discovers active company.
		warehouse: Optional warehouse override. If None, dynamically discovers leaf warehouse.
		customer: Optional customer override. If None, discovers active 'Walk-in Customer' or default.
		**kwargs: Absorbs legacy arguments (e.g. ensure_walk_in) without side effects.

	Returns:
		dict with keys:
			company: Active company name (e.g. 'Demo Shop')
			warehouse: Active leaf shop warehouse (e.g. 'Stores - DS')
			cash_account: Discovered cash asset account (e.g. 'Cash - DS')
			income_account: Discovered sales income account (e.g. 'Sales - DS')
			price_list: Selling price list (e.g. 'Standard Selling')
			customer: Discovered customer primary key (e.g. 'Walk-in Customer' or 'CUST-00001')
			cost_center: Leaf cost center (e.g. 'Main - DS')
			currency: Currency symbol/code (e.g. 'BDT')
	"""
	comp = discover_company(company)
	wh = discover_warehouse(company=comp, warehouse=warehouse)
	cash = discover_cash_account(company=comp)
	income = discover_income_account(company=comp)
	pl = discover_price_list()
	buying_pl = discover_buying_price_list()
	cust = discover_customer(customer=customer)
	cc = discover_cost_center(company=comp)
	curr = discover_currency(company=comp)

	return {
		"company": comp,
		"warehouse": wh,
		"cash_account": cash,
		"income_account": income,
		"price_list": pl,
		"buying_price_list": buying_pl,
		"customer": cust,
		"cost_center": cc,
		"currency": curr,
	}


@frappe.whitelist(methods=["GET", "POST"])
def discover_masters(
	company: str | None = None,
	warehouse: str | None = None,
	customer: str | None = None,
	**kwargs: Any,
) -> dict[str, str]:
	"""Alias for get_pos_master_context."""
	return get_pos_master_context(
		company=company,
		warehouse=warehouse,
		customer=customer,
		**kwargs,
	)

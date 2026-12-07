# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Tillpost Setup & Seeding Package.

Provides discovery and seeding utilities for Tillpost ERPNext initialization.
"""

from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_customer,
	discover_income_account,
	discover_masters,
	discover_price_list,
	discover_warehouse,
	get_pos_master_context,
)
from tillpost.setup.seeding import (
	check_opening_stock_seeded,
	seed_catalog,
	seed_garment_item,
	seed_item_group,
	seed_item_price,
	seed_opening_stock,
	seed_slice1_catalog,
	seed_walk_in_customer,
)

__all__ = [
	"check_opening_stock_seeded",
	"discover_cash_account",
	"discover_company",
	"discover_cost_center",
	"discover_currency",
	"discover_customer",
	"discover_income_account",
	"discover_masters",
	"discover_price_list",
	"discover_warehouse",
	"get_pos_master_context",
	"seed_catalog",
	"seed_garment_item",
	"seed_item_group",
	"seed_item_price",
	"seed_opening_stock",
	"seed_slice1_catalog",
	"seed_walk_in_customer",
]

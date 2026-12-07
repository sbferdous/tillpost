# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	"""Ensure custom fields exist for Customer and Loyalty Point Entry."""
	# 1. Custom field on Loyalty Point Entry: transaction_type
	if frappe.db.table_exists("Loyalty Point Entry"):
		create_custom_field(
			"Loyalty Point Entry",
			{
				"fieldname": "transaction_type",
				"label": "Transaction Type",
				"fieldtype": "Select",
				"options": "Purchase Reward\nRedemption\nReturn Reversal\nCancellation Reversal\nExpiration\nManual Adjustment\nReward Restoration",
				"insert_after": "customer",
				"in_list_view": 1,
				"in_standard_filter": 1,
			},
			ignore_validate=True,
		)
		create_custom_field(
			"Loyalty Point Entry",
			{
				"fieldname": "notes",
				"label": "Notes / Reason",
				"fieldtype": "Data",
				"insert_after": "discretionary_reason",
			},
			ignore_validate=True,
		)

	# 2. Custom fields on Customer: clothing_preferences, customer_address
	if frappe.db.table_exists("Customer"):
		create_custom_field(
			"Customer",
			{
				"fieldname": "clothing_preferences",
				"label": "Clothing Preferences",
				"fieldtype": "Code",
				"options": "JSON",
				"hidden": 1,
			},
			ignore_validate=True,
		)
		create_custom_field(
			"Customer",
			{
				"fieldname": "customer_address",
				"label": "Customer Address",
				"fieldtype": "Small Text",
				"insert_after": "customer_details",
			},
			ignore_validate=True,
		)

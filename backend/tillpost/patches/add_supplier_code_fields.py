# Copyright (c) 2026, Tillpost and contributors
"""Supplier short code on the tag: a code per supplier, and the supplier of a product's latest batch."""

from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	create_custom_field("Supplier", {"fieldname": "tillpost_short_code", "label": "Short code (on tags)", "fieldtype": "Data", "length": 6, "insert_after": "supplier_name"}, ignore_validate=True)
	create_custom_field("Item", {"fieldname": "tillpost_supplier", "label": "Supplier (latest batch)", "fieldtype": "Link", "options": "Supplier", "insert_after": "item_group"}, ignore_validate=True)

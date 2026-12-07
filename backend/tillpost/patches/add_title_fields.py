# Copyright (c) 2026, Tillpost and contributors
"""Product titles (3 Dec 2026): picked fields, never guessed. Title = setting products.title_pattern from these."""

from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	create_custom_field("Item", {"fieldname": "tillpost_fabric", "label": "Fabric", "fieldtype": "Data", "length": 40,
		"insert_after": "tillpost_tag_name"}, ignore_validate=True)
	create_custom_field("Item", {"fieldname": "tillpost_design", "label": "Design name", "fieldtype": "Data", "length": 80,
		"insert_after": "tillpost_fabric"}, ignore_validate=True)

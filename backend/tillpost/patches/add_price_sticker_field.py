# Copyright (c) 2026, Tillpost and contributors
"""Price stickers (3 Dec 2026): a product family that gets no sticker per piece, only the shop's ৳<price> sticker."""

from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	create_custom_field("Item", {"fieldname": "tillpost_price_sticker", "label": "Price sticker only (no sticker per piece)",
		"fieldtype": "Check", "default": "0", "insert_after": "tillpost_design"}, ignore_validate=True)

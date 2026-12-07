# Copyright (c) 2026, Tillpost and contributors
"""Piece tracking (18 Nov 2026): the short name printed on stickers, and each supplier's disguised key on piece codes."""

from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	create_custom_field("Item", {"fieldname": "tillpost_tag_name", "label": "Name on sticker", "fieldtype": "Data", "length": 60, "insert_after": "item_name"}, ignore_validate=True)
	create_custom_field("Supplier", {"fieldname": "tillpost_tag_key", "label": "Key on piece stickers", "fieldtype": "Data", "length": 4, "insert_after": "tillpost_short_code"}, ignore_validate=True)

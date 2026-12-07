# Copyright (c) 2026, Tillpost and contributors
"""Fields the website needs: what a product shows online, and what a web order carries."""

import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_field

FIELDS = {
	"Item": [
		{"fieldname": "tillpost_show_on_website", "label": "Show on website", "fieldtype": "Check", "insert_after": "item_group"},
		{"fieldname": "tillpost_name_bn", "label": "Name (Bangla)", "fieldtype": "Data", "insert_after": "item_name"},
		{"fieldname": "tillpost_web_description", "label": "Website description", "fieldtype": "Small Text", "insert_after": "description"},
		{"fieldname": "tillpost_web_description_bn", "label": "Website description (Bangla)", "fieldtype": "Small Text", "insert_after": "tillpost_web_description"},
		{"fieldname": "tillpost_web_collection", "label": "Website collection", "fieldtype": "Data", "insert_after": "tillpost_show_on_website"},
		{"fieldname": "tillpost_web_featured", "label": "Featured on website", "fieldtype": "Check", "insert_after": "tillpost_web_collection"},
		{"fieldname": "tillpost_web_show_price", "label": "Show price on website", "fieldtype": "Check", "default": "1", "insert_after": "tillpost_web_featured"},
		{"fieldname": "tillpost_web_sort", "label": "Website order", "fieldtype": "Int", "insert_after": "tillpost_web_show_price"},
		{"fieldname": "tillpost_options_bn", "label": "Sizes & colours (Bangla, one per line)", "fieldtype": "Small Text", "insert_after": "tillpost_web_description_bn"},
	],
	"Sales Order": [
		{"fieldname": "tillpost_web_order_id", "label": "Website order", "fieldtype": "Data", "unique": 1, "no_copy": 1, "insert_after": "customer"},
		{"fieldname": "tillpost_web_status", "label": "Website order status", "fieldtype": "Select", "options": "\nNew\nConfirmed\nSent\nDone\nCancelled", "no_copy": 1, "insert_after": "tillpost_web_order_id"},
		{"fieldname": "tillpost_web_payment", "label": "Website payment", "fieldtype": "Data", "no_copy": 1, "insert_after": "tillpost_web_status"},
		{"fieldname": "tillpost_web_trx_id", "label": "Website payment TrxID", "fieldtype": "Data", "no_copy": 1, "insert_after": "tillpost_web_payment"},
		{"fieldname": "tillpost_web_phone", "label": "Website customer phone", "fieldtype": "Data", "no_copy": 1, "insert_after": "tillpost_web_trx_id"},
		{"fieldname": "tillpost_delivery_address", "label": "Delivery address", "fieldtype": "Small Text", "no_copy": 1, "insert_after": "tillpost_web_phone"},
		{"fieldname": "tillpost_delivery_charge", "label": "Delivery charge", "fieldtype": "Currency", "no_copy": 1, "insert_after": "tillpost_delivery_address"},
		{"fieldname": "tillpost_web_note", "label": "Website order note", "fieldtype": "Small Text", "no_copy": 1, "insert_after": "tillpost_delivery_charge"},
		{"fieldname": "tillpost_web_invoice", "label": "Sale made from this order", "fieldtype": "Link", "options": "Sales Invoice", "no_copy": 1, "insert_after": "tillpost_web_note"},
	],
}


def execute():
	for doctype, fields in FIELDS.items():
		for f in fields:
			create_custom_field(doctype, f, ignore_validate=True)

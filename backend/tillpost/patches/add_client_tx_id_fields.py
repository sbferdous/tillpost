# Copyright (c) 2026, Tillpost and contributors
"""Money calls remember the app's transaction id, so a retry after a lost reply books nothing twice."""

from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	for dt in ("Payment Entry", "Journal Entry"):
		create_custom_field(dt, {"fieldname": "tillpost_client_tx_id", "label": "App transaction ID", "fieldtype": "Data",
								 "unique": 1, "no_copy": 1, "read_only": 1, "insert_after": "remarks" if dt == "Payment Entry" else "user_remark"},
							ignore_validate=True)

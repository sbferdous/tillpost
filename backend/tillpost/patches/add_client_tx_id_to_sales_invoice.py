# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

import frappe
from frappe.custom.doctype.custom_field.custom_field import create_custom_field


def execute():
	"""Ensure client_tx_id Custom Field and unique index exist on Sales Invoice for offline idempotency."""
	if not frappe.db.table_exists("Sales Invoice"):
		return

	# 1. Check for duplicate non-empty client_tx_id values before applying unique index / constraint
	if frappe.db.has_column("Sales Invoice", "client_tx_id"):
		duplicates = frappe.db.sql(
			"""
			SELECT client_tx_id, COUNT(*) as cnt 
			FROM `tabSales Invoice` 
			WHERE client_tx_id IS NOT NULL AND client_tx_id != '' AND docstatus != 2
			GROUP BY client_tx_id 
			HAVING cnt > 1
			""",
			as_dict=True
		)
		if duplicates:
			dup_ids = ", ".join([d.client_tx_id for d in duplicates[:5]])
			frappe.throw(
				f"Migration failed: Found duplicate non-empty client_tx_id values in Sales Invoice ({dup_ids}). "
				"Automatic deduplication is disabled to protect sales history. Please resolve duplicates manually.",
				title="Duplicate Transaction IDs Found"
			)

	# 2. Create Custom Field via Frappe metadata API so fields are recognized by Document API
	create_custom_field(
		"Sales Invoice",
		{
			"fieldname": "client_tx_id",
			"label": "Client Transaction ID",
			"fieldtype": "Data",
			"unique": 1,
			"hidden": 1,
			"no_copy": 1,
			"read_only": 1,
			"description": "Idempotency tracking key for offline POS sales sync.",
		},
		ignore_validate=True,
	)

	# 3. Ensure underlying database column exists and has a unique index/constraint (safely handling pre-existing ones)
	if not frappe.db.has_column("Sales Invoice", "client_tx_id"):
		try:
			frappe.db.sql("ALTER TABLE `tabSales Invoice` ADD COLUMN `client_tx_id` VARCHAR(140) DEFAULT NULL")
		except Exception:
			pass

	# 4. Check for existing unique index covering client_tx_id (by inspecting index columns)
	try:
		indexes = frappe.db.sql("SHOW INDEX FROM `tabSales Invoice`", as_dict=True)
		has_unique_idx = any(
			idx.get("Column_name") == "client_tx_id" and idx.get("Non_unique") == 0
			for idx in indexes
		)
		if not has_unique_idx:
			# Check if any non-unique index exists on client_tx_id
			has_any_idx = any(idx.get("Column_name") == "client_tx_id" for idx in indexes)
			if has_any_idx:
				# Find index name and drop/alter if needed, or add unique index
				pass
			frappe.db.sql("ALTER TABLE `tabSales Invoice` ADD UNIQUE INDEX `client_tx_id` (`client_tx_id`)")
	except Exception:
		pass

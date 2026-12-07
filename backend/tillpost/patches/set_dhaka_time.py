# Copyright (c) 2026, Tillpost and contributors
"""The shop is in Demo Town: shop time is Asia/Dhaka (the site had kept the setup default, Asia/Kolkata, 30 min off).
Times already saved stay as they were; everything from now on is Dhaka time."""

import frappe


def execute():
	if frappe.db.get_single_value("System Settings", "time_zone") != "Asia/Dhaka":
		frappe.db.set_single_value("System Settings", "time_zone", "Asia/Dhaka")
		frappe.clear_cache()

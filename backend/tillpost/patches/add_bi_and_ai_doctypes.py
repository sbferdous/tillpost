# Copyright (c) 2026, Tillpost and contributors
# Migration patch for BI & AI assistant doctypes

import frappe

def execute():
    """Ensure Tillpost AI Settings, Insight State, and AI Audit Log exist."""
    # Ensure default AI Settings record exists
    if frappe.db.table_exists("Tillpost AI Settings"):
        if not frappe.db.exists("Tillpost AI Settings", "Tillpost AI Settings"):
            doc = frappe.get_doc({
                "doctype": "Tillpost AI Settings",
                "enabled": 0,
                "provider": "disabled",
                "api_endpoint": "http://127.0.0.1:3001/v1",
                "model": "gpt-4o-mini",
                "max_tokens": 1000,
                "temperature": 0.2,
                "monthly_budget": 1000,
                "requests_this_month": 0,
                "anonymize_data": 1,
            })
            doc.insert(ignore_permissions=True)
            frappe.db.commit()

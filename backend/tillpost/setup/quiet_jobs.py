# Copyright (c) 2026, Tillpost and contributors
"""Stop ERPNext/Frappe timed jobs for parts the shop never uses (owner, 5 Dec 2026: least CPU and RAM).

Each timed job starts a worker process; ~65 of the 87 were for email, CRM, projects, assets, manufacturing,
subscriptions, telemetry and update checks. Kept running: stock reposting, invoice status, fiscal year, log/session
cleanup, Frappe's own plumbing and every tillpost job. A denylist (not an allowlist), so a new job that an ERPNext
upgrade adds still runs until someone decides otherwise. Runs after every migrate (migrate re-syncs job types).
"""

import frappe

QUIET = (
	# accounts features the shop does not use
	"erpnext.accounts.deferred_revenue.process_deferred_accounting",
	"erpnext.accounts.doctype.bank_transaction_rule.bank_transaction_rule.scheduler_run_rule_evaluation",
	"erpnext.accounts.doctype.process_statement_of_accounts.process_statement_of_accounts.send_auto_email",
	"erpnext.accounts.doctype.process_subscription.process_subscription.create_subscription_process",
	"erpnext.accounts.utils.auto_create_exchange_rate_revaluation_daily",
	"erpnext.accounts.utils.auto_create_exchange_rate_revaluation_monthly",
	"erpnext.accounts.utils.auto_create_exchange_rate_revaluation_weekly",
	# assets, buying/selling quotes, CRM, projects, quality, support, manufacturing, integrations
	"erpnext.assets.doctype.asset_maintenance_log.asset_maintenance_log.update_asset_maintenance_log_status",
	"erpnext.assets.doctype.asset.asset.make_post_gl_entry",
	"erpnext.assets.doctype.asset.asset.update_maintenance_status",
	"erpnext.assets.doctype.asset.depreciation.post_depreciation_entries",
	"erpnext.buying.doctype.supplier_quotation.supplier_quotation.set_expired_status",
	"erpnext.buying.doctype.supplier_scorecard.supplier_scorecard.refresh_scorecards",
	"erpnext.selling.doctype.quotation.quotation.set_expired_status",
	"erpnext.crm.doctype.appointment.appointment.handle_expired_unverified_appointments",
	"erpnext.crm.doctype.contract.contract.update_status_for_contracts",
	"erpnext.crm.doctype.email_campaign.email_campaign.send_email_to_leads_or_contacts",
	"erpnext.crm.doctype.email_campaign.email_campaign.set_email_campaign_status",
	"erpnext.crm.doctype.opportunity.opportunity.auto_close_opportunity",
	"erpnext.crm.utils.open_leads_opportunities_based_on_todays_event",
	"erpnext.erpnext_integrations.doctype.plaid_settings.plaid_settings.automatic_synchronization",
	"erpnext.manufacturing.doctype.bom_update_log.bom_update_log.resume_bom_cost_update_jobs",
	"erpnext.manufacturing.doctype.bom_update_tool.bom_update_tool.auto_update_latest_price_in_all_boms",
	"erpnext.projects.doctype.project.project.collect_project_status",
	"erpnext.projects.doctype.project.project.hourly_reminder",
	"erpnext.projects.doctype.project.project.project_status_update_reminder",
	"erpnext.projects.doctype.project.project.send_project_status_email_to_users",
	"erpnext.projects.doctype.project.project.update_project_sales_billing",
	"erpnext.projects.doctype.task.task.set_tasks_as_overdue",
	"erpnext.quality_management.doctype.quality_review.quality_review.review",
	"erpnext.setup.doctype.company.company.cache_companies_monthly_sales_history",
	"erpnext.setup.doctype.email_digest.email_digest.send",
	"erpnext.stock.doctype.serial_no.serial_no.update_maintenance_status",
	"erpnext.stock.reorder_item.reorder_item",
	"erpnext.support.doctype.issue.issue.auto_close_tickets",
	"erpnext.support.doctype.service_level_agreement.service_level_agreement.check_agreement_status",
	"erpnext.utilities.doctype.video.video.update_youtube_data",
	# frappe: email (no email accounts), desk extras, phoning home
	"frappe.automation.doctype.auto_repeat.auto_repeat.make_auto_repeat_entry",
	"frappe.automation.doctype.reminder.reminder.send_reminders",
	"frappe.core.doctype.security_settings.security_settings_alert.check_security_txt_expiry",
	"frappe.core.doctype.user_invitation.user_invitation.mark_expired_invitations",
	"frappe.desk.doctype.changelog_feed.changelog_feed.fetch_changelog_feed",
	"frappe.desk.doctype.event.event.send_event_digest",
	"frappe.desk.form.document_follow.send_daily_updates",
	"frappe.desk.form.document_follow.send_hourly_updates",
	"frappe.desk.form.document_follow.send_weekly_updates",
	"frappe.email.doctype.auto_email_report.auto_email_report.send_daily",
	"frappe.email.doctype.auto_email_report.auto_email_report.send_monthly",
	"frappe.email.doctype.email_account.email_account.notify_unreplied",
	"frappe.email.doctype.email_account.email_account.pull",
	"frappe.email.doctype.notification.notification.trigger_daily_alerts",
	"frappe.email.doctype.notification.notification.trigger_offset_alerts",
	"frappe.email.queue.flush",
	"frappe.email.queue.retry_sending_emails",
	"frappe.integrations.doctype.google_calendar.google_calendar.sync",
	"frappe.model.utils.link_count.update_link_count",
	"frappe.monitor.flush",
	"frappe.oauth.delete_oauth2_data",
	"frappe.twofactor.delete_all_barcodes_for_users",
	"frappe.utils.change_log.check_for_update",
	"frappe.utils.global_search.sync_global_search",
	"frappe.utils.telemetry.pulse.client.send_queued_events",
	"frappe.website.doctype.personal_data_deletion_request.personal_data_deletion_request.process_data_deletion_request",
	"frappe.website.doctype.personal_data_deletion_request.personal_data_deletion_request.remove_unverified_record",
	"frappe.website.doctype.web_page.web_page.check_publish_status",
)


def execute():
	names = frappe.get_all("Scheduled Job Type", filters={"method": ["in", QUIET], "stopped": 0}, pluck="name")
	for name in names:
		frappe.db.set_value("Scheduled Job Type", name, "stopped", 1, update_modified=False)
	frappe.db.commit()
	return len(names)

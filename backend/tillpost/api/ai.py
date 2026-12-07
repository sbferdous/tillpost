# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""AI Assistant API & Provider Abstraction for Tillpost BI."""

import json
import urllib.request
import urllib.error
from typing import Any
import frappe
from frappe.utils import cint, flt, now_datetime

from tillpost.api.utils import as_admin, parse_payload, respond


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_ai_status(**kwargs: Any) -> dict[str, Any]:
	"""Get AI Assistant configuration status without leaking API keys."""
	with as_admin():
		doc = frappe.get_single("Tillpost AI Settings") if frappe.db.table_exists("Tillpost AI Settings") else None
		if not doc:
			return respond({
				"enabled": False,
				"provider": "disabled",
				"api_endpoint": "http://127.0.0.1:3001/v1",
				"model": "gpt-4o-mini",
				"max_tokens": 1000,
				"temperature": 0.2,
				"monthly_budget": 1000,
				"requests_this_month": 0,
				"anonymize_data": True,
				"has_api_key": False,
			})

		return respond({
			"enabled": bool(cint(doc.enabled)),
			"provider": doc.provider or "disabled",
			"api_endpoint": doc.api_endpoint or "http://127.0.0.1:3001/v1",
			"model": doc.model or "gpt-4o-mini",
			"max_tokens": cint(doc.max_tokens or 1000),
			"temperature": flt(doc.temperature or 0.2),
			"monthly_budget": cint(doc.monthly_budget or 1000),
			"requests_this_month": cint(doc.requests_this_month or 0),
			"anonymize_data": bool(cint(doc.anonymize_data if doc.anonymize_data is not None else 1)),
			"has_api_key": bool(doc.get_password("api_key") if hasattr(doc, "get_password") else False),
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_ai_settings(**kwargs: Any) -> dict[str, Any]:
	"""Save AI assistant configuration securely."""
	data = parse_payload(payload=None, kwargs=kwargs)
	with as_admin():
		doc = frappe.get_single("Tillpost AI Settings")
		if "enabled" in data:
			doc.enabled = 1 if data["enabled"] in (True, 1, "1", "true") else 0
		if "provider" in data:
			doc.provider = str(data["provider"]).strip()
		if "api_endpoint" in data:
			doc.api_endpoint = str(data["api_endpoint"]).strip()
		if "model" in data:
			doc.model = str(data["model"]).strip()
		if "max_tokens" in data:
			doc.max_tokens = cint(data["max_tokens"])
		if "temperature" in data:
			doc.temperature = flt(data["temperature"])
		if "monthly_budget" in data:
			doc.monthly_budget = cint(data["monthly_budget"])
		if "anonymize_data" in data:
			doc.anonymize_data = 1 if data["anonymize_data"] in (True, 1, "1", "true") else 0
		if data.get("api_key"):
			doc.api_key = str(data["api_key"]).strip()

		doc.save(ignore_permissions=True)
		frappe.db.commit()

		return respond({
			"success": True,
			"message": "AI Settings updated successfully",
			"enabled": bool(doc.enabled),
			"provider": doc.provider,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def test_ai_connection(**kwargs: Any) -> dict[str, Any]:
	"""Test connectivity to configured AI endpoint."""
	data = parse_payload(payload=None, kwargs=kwargs)
	with as_admin():
		doc = frappe.get_single("Tillpost AI Settings")
		endpoint = (data.get("api_endpoint") or doc.api_endpoint or "http://127.0.0.1:3001/v1").rstrip("/")
		api_key = data.get("api_key") or (doc.get_password("api_key") if hasattr(doc, "get_password") else "") or ""
		model = data.get("model") or doc.model or "gpt-4o-mini"

		url = f"{endpoint}/chat/completions"
		headers = {
			"Content-Type": "application/json",
		}
		if api_key:
			headers["Authorization"] = f"Bearer {api_key}"

		payload = {
			"model": model,
			"messages": [
				{"role": "system", "content": "You are a test ping agent. Reply with 'OK'."},
				{"role": "user", "content": "ping"},
			],
			"max_tokens": 10,
		}

		try:
			req = urllib.request.Request(
				url,
				data=json.dumps(payload).encode("utf-8"),
				headers=headers,
				method="POST",
			)
			with urllib.request.urlopen(req, timeout=8) as response:
				resp_body = response.read().decode("utf-8")
				resp_json = json.loads(resp_body)
				return respond({
					"success": True,
					"endpoint": endpoint,
					"model": model,
					"message": "Connection successful! Provider responded.",
					"response_sample": resp_json.get("choices", [{}])[0].get("message", {}).get("content", ""),
				})
		except Exception as e:
			return respond({
				"success": False,
				"endpoint": endpoint,
				"error": str(e),
				"message": f"Connection test failed: {e}",
			})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def ask_business_assistant(**kwargs: Any) -> dict[str, Any]:
	"""Grounded, read-only AI Business Assistant grounded in ERPNext reports."""
	data = parse_payload(payload=None, kwargs=kwargs)
	question = str(data.get("question") or "").strip()
	if not question:
		frappe.throw("Question is required", frappe.ValidationError)

	with as_admin():
		doc = frappe.get_single("Tillpost AI Settings")
		if not doc.enabled or doc.provider == "disabled":
			return respond({
				"success": False,
				"error": "AI Assistant is currently disabled. Enable it in Reports -> AI Settings.",
			})

		# Enforce monthly budget
		budget = cint(doc.monthly_budget or 1000)
		used = cint(doc.requests_this_month or 0)
		if used >= budget:
			return respond({
				"success": False,
				"error": f"Monthly query budget limit reached ({used}/{budget}). Increase budget in settings to continue.",
			})

		# Step 1: Collect Grounded ERPNext Report Context
		from tillpost.api.reports import get_executive_overview
		overview_res = get_executive_overview()
		overview_data = overview_res.get("data") if isinstance(overview_res, dict) and "data" in overview_res else overview_res

		context_summary = {
			"shop_name": "Tillpost Fashion",
			"currency": "BDT (৳)",
			"kpi_overview": overview_data.get("kpis", {}) if isinstance(overview_data, dict) else {},
			"active_insights_count": len(overview_data.get("insights", [])) if isinstance(overview_data, dict) else 0,
		}

		endpoint = (doc.api_endpoint or "http://127.0.0.1:3001/v1").rstrip("/")
		api_key = (doc.get_password("api_key") if hasattr(doc, "get_password") else "") or ""
		model = doc.model or "gpt-4o-mini"

		system_prompt = (
			"You are an intelligent, trusted business advisor for Tillpost, an apparel retail shop in Bangladesh.\n"
			"RULES:\n"
			"1. You are STRICTLY READ-ONLY. You cannot execute transactions, modify records, or approve changes.\n"
			"2. You MUST cite verified figures from the provided accounting context below.\n"
			"3. Use BDT / ৳ for currency.\n"
			"4. Keep explanations practical, clear, and actionable for the shop owner.\n"
			"5. If you do not have sufficient data in the context to answer, explicitly say so.\n"
			"6. Always append a reminder to verify with formal accounting reports before financial decisions.\n\n"
			f"VERIFIED ACCOUNTING DATA:\n{json.dumps(context_summary, indent=2)}"
		)

		url = f"{endpoint}/chat/completions"
		headers = {"Content-Type": "application/json"}
		if api_key:
			headers["Authorization"] = f"Bearer {api_key}"

		payload = {
			"model": model,
			"messages": [
				{"role": "system", "content": system_prompt},
				{"role": "user", "content": question},
			],
			"max_tokens": cint(doc.max_tokens or 1000),
			"temperature": flt(doc.temperature or 0.2),
		}

		try:
			req = urllib.request.Request(
				url,
				data=json.dumps(payload).encode("utf-8"),
				headers=headers,
				method="POST",
			)
			with urllib.request.urlopen(req, timeout=15) as response:
				resp_body = response.read().decode("utf-8")
				resp_json = json.loads(resp_body)
				answer = resp_json.get("choices", [{}])[0].get("message", {}).get("content", "")

			# Increment usage
			doc.requests_this_month = used + 1
			doc.save(ignore_permissions=True)

			# Record audit log
			if frappe.db.table_exists("Tillpost AI Audit Log"):
				log_entry = frappe.get_doc({
					"doctype": "Tillpost AI Audit Log",
					"query_time": now_datetime(),
					"user": frappe.session.user or "Administrator",
					"model_used": model,
					"tokens_used": resp_json.get("usage", {}).get("total_tokens", 0),
					"question": question,
					"context_summary": json.dumps(context_summary)[:500],
					"response_text": answer,
				})
				log_entry.insert(ignore_permissions=True)
			frappe.db.commit()

			return respond({
				"success": True,
				"question": question,
				"answer": answer,
				"model": model,
				"disclaimer": "AI-generated business analysis grounded in live ERPNext reports. Always verify with standard accounting registers before taking financial action.",
			})
		except Exception as e:
			return respond({
				"success": False,
				"error": f"AI provider request failed: {e}",
				"fallback_note": "Please check your AI Settings endpoint or test connection.",
			})

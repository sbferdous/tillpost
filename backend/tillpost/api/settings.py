# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Settings & System Configuration API Endpoints for Tillpost."""

import json
from typing import Any
import frappe
from frappe.utils import cint

from tillpost.api.utils import as_admin, parse_payload, respond
from tillpost.receipts.generator import (
	DEFAULT_RETURN_POLICY,
	DEFAULT_SHOP_ADDRESS,
	DEFAULT_SHOP_NAME,
	DEFAULT_SHOP_PHONE,
)
from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_customer,
	discover_income_account,
	discover_price_list,
	discover_warehouse,
)


def get_shop_info_dict() -> dict[str, Any]:
	"""Internal helper to retrieve dynamic shop profile from Company and Address."""
	company = discover_company()
	comp_doc = frappe.db.get_value(
		"Company",
		company,
		["company_name", "phone_no", "email", "website", "tax_id"],
		as_dict=True,
	) or {}

	# Address
	links = frappe.get_all(
		"Dynamic Link",
		filters={"link_doctype": "Company", "link_name": company},
		fields=["parent"],
		order_by="creation desc",
		limit=1,
	)
	addr_info = {}
	if links:
		addr_info = frappe.db.get_value(
			"Address",
			links[0].parent,
			["name", "address_line1", "address_line2", "city", "country", "phone", "email_id"],
			as_dict=True,
		) or {}

	addr1 = addr_info.get("address_line1") or frappe.db.get_default("tillpost_shop_address_line1") or ""
	addr2 = addr_info.get("address_line2") or frappe.db.get_default("tillpost_shop_address_line2") or ""
	city = addr_info.get("city") or frappe.db.get_default("tillpost_shop_city") or ""
	country = addr_info.get("country") or ""

	parts = [p.strip() for p in (addr1, addr2, city, country) if p and p.strip()]
	# A single free-text address saved from Settings wins over the structured parts.
	full_addr = frappe.db.get_default("tillpost_shop_full_address") or (", ".join(parts) if parts else DEFAULT_SHOP_ADDRESS)

	phone = addr_info.get("phone") or comp_doc.get("phone_no") or frappe.db.get_default("tillpost_shop_phone") or DEFAULT_SHOP_PHONE
	email = addr_info.get("email_id") or comp_doc.get("email") or frappe.db.get_default("tillpost_shop_email") or ""
	website = comp_doc.get("website") or frappe.db.get_default("tillpost_shop_website") or ""
	tax_id = comp_doc.get("tax_id") or frappe.db.get_default("tillpost_shop_tax_id") or ""
	return_policy = frappe.db.get_default("tillpost_return_policy") or DEFAULT_RETURN_POLICY

	custom_name = frappe.db.get_default("tillpost_shop_name")
	if custom_name:
		shop_name = custom_name
	elif comp_doc.get("company_name") and comp_doc.get("company_name") != "Demo Shop":
		shop_name = comp_doc.get("company_name")
	else:
		shop_name = DEFAULT_SHOP_NAME

	return {
		"shop_name": shop_name,
		"company": company,
		"address_line1": addr1,
		"address_line2": addr2,
		"city": city,
		"country": country,
		"full_address": full_addr,
		"phone": phone,
		"email": email,
		"website": website,
		"tax_id": tax_id,
		"return_policy": return_policy,
	}


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_shop_info(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve dynamic Shop and Company profile for About Shop and Receipts."""
	with as_admin():
		return respond({"success": True, "shop_info": get_shop_info_dict()})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_shop_info(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Update dynamic Shop information (Address, Phone, Email, Website, Policy)."""
	data = parse_payload(payload=payload, kwargs=kwargs)

	session_token = str(
		data.get("session_token")
		or kwargs.get("session_token")
		or (frappe.request.headers.get("X-Tillpost-Session") if hasattr(frappe, "request") and frappe.request else None)
		or ((frappe.request.headers.get("Authorization") if hasattr(frappe, "request") and frappe.request else "") or "").replace("Bearer ", "")
		or ""
	).strip()
	if session_token:
		from tillpost.api.auth import require_role
		ok, session, err = require_role(session_token, ["Owner"])
		if not ok:
			return respond({"success": False, "error": err or "Access denied. Owner privilege required."})

	with as_admin():
		company = discover_company()
		shop_name = data.get("shop_name")
		phone = data.get("phone")
		email = data.get("email")
		website = data.get("website")
		tax_id = data.get("tax_id")
		addr1 = data.get("address_line1")
		addr2 = data.get("address_line2")
		city = data.get("city")
		country = data.get("country", "Bangladesh")
		return_policy = data.get("return_policy")

		# Update Company
		comp_updates = {}
		if phone is not None:
			comp_updates["phone_no"] = phone
		if email is not None:
			comp_updates["email"] = email
		if website is not None:
			comp_updates["website"] = website
		if tax_id is not None:
			comp_updates["tax_id"] = tax_id
		if comp_updates:
			frappe.db.set_value("Company", company, comp_updates)

		# Update or insert Address
		links = frappe.get_all(
			"Dynamic Link",
			filters={"link_doctype": "Company", "link_name": company},
			fields=["parent"],
			limit=1,
		)
		if links:
			addr_name = links[0].parent
			addr_updates = {}
			if addr1 is not None:
				addr_updates["address_line1"] = addr1
			if addr2 is not None:
				addr_updates["address_line2"] = addr2
			if city is not None:
				addr_updates["city"] = city
			if country is not None:
				addr_updates["country"] = country
			if phone is not None:
				addr_updates["phone"] = phone
			if email is not None:
				addr_updates["email_id"] = email
			frappe.db.set_value("Address", addr_name, addr_updates)
		elif addr1:
			addr_doc = frappe.get_doc({
				"doctype": "Address",
				"address_title": shop_name or company,
				"address_type": "Shop",
				"address_line1": addr1,
				"address_line2": addr2 or "",
				"city": city or "Dhaka",
				"country": country,
				"phone": phone or "",
				"email_id": email or "",
				"is_primary_address": 1,
				"is_your_company_address": 1,
				"links": [{"link_doctype": "Company", "link_name": company}],
			})
			addr_doc.insert(ignore_permissions=True)

		if return_policy is not None:
			frappe.db.set_default("tillpost_return_policy", return_policy)
		if shop_name is not None:
			frappe.db.set_default("tillpost_shop_name", str(shop_name).strip())
		if data.get("full_address") is not None:
			frappe.db.set_default("tillpost_shop_full_address", str(data.get("full_address")).strip())
		if addr1 is not None:
			frappe.db.set_default("tillpost_shop_address_line1", addr1)
		if addr2 is not None:
			frappe.db.set_default("tillpost_shop_address_line2", addr2)
		if city is not None:
			frappe.db.set_default("tillpost_shop_city", city)
		if phone is not None:
			frappe.db.set_default("tillpost_shop_phone", phone)
		if email is not None:
			frappe.db.set_default("tillpost_shop_email", email)
		if website is not None:
			frappe.db.set_default("tillpost_shop_website", website)
		if tax_id is not None:
			frappe.db.set_default("tillpost_shop_tax_id", tax_id)

		frappe.db.commit()
		return respond({"success": True, "shop_info": get_shop_info_dict()})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_sidebar_settings(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve visibility configuration and order for canonical sidebar modules."""
	with as_admin():
		default_modules = {
			"home": True,
			"sales": True,
			"products": True,
			"purchasing": True,
			"customers": True,
			"reports": True,
			"money": True,
		}
		default_order = [
			"home",
			"sales",
			"purchasing",
			"products",
			"customers",
			"money",
			"reports",
			"settings",
		]
		raw = frappe.db.get_default("tillpost_sidebar_settings")
		if raw:
			try:
				parsed = json.loads(raw)
				if "modules" in parsed and isinstance(parsed["modules"], dict):
					default_modules.update(parsed["modules"])
				elif "sidebar_modules" in parsed and isinstance(parsed["sidebar_modules"], dict):
					default_modules.update(parsed["sidebar_modules"])
				else:
					default_modules.update({k: v for k, v in parsed.items() if k in default_modules})

				if "module_order" in parsed and isinstance(parsed["module_order"], list):
					default_order = parsed["module_order"]
				elif "order" in parsed and isinstance(parsed["order"], list):
					default_order = parsed["order"]
			except Exception:
				pass
		# Home and Settings are strictly immutable
		default_modules["home"] = True
		return respond({
			"success": True,
			"sidebar_modules": default_modules,
			"module_order": default_order,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_sidebar_settings(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Update visibility settings and module display order for sidebar modules."""
	data = parse_payload(payload=payload, kwargs=kwargs)
	with as_admin():
		modules = data.get("modules") or data.get("sidebar_modules") or {}
		if isinstance(modules, dict) and "modules" in modules and isinstance(modules["modules"], dict):
			modules = modules["modules"]
		if not isinstance(modules, dict):
			modules = {}

		# Sanitize & enforce Home locked
		clean_modules = {
			"home": True,
			"sales": modules.get("sales", True) if isinstance(modules.get("sales"), bool) else True,
			"products": modules.get("products", True) if isinstance(modules.get("products"), bool) else True,
			"purchasing": modules.get("purchasing", True) if isinstance(modules.get("purchasing"), bool) else True,
			"customers": modules.get("customers", True) if isinstance(modules.get("customers"), bool) else True,
			"reports": modules.get("reports", True) if isinstance(modules.get("reports"), bool) else True,
			"money": modules.get("money", True) if isinstance(modules.get("money"), bool) else True,
		}

		order = data.get("module_order") or data.get("order")
		if not order or not isinstance(order, list):
			order = [
				"home",
				"sales",
				"purchasing",
				"products",
				"customers",
				"money",
				"reports",
				"settings",
			]

		saved_record = {
			"modules": clean_modules,
			"module_order": order,
		}
		frappe.db.set_default("tillpost_sidebar_settings", json.dumps(saved_record))
		frappe.db.commit()
		return respond({
			"success": True,
			"sidebar_modules": clean_modules,
			"module_order": order,
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def reset_sidebar_settings(**kwargs: Any) -> dict[str, Any]:
	"""Reset sidebar configuration to canonical default layout and visibility."""
	with as_admin():
		default_modules = {
			"home": True,
			"sales": True,
			"products": True,
			"purchasing": True,
			"customers": True,
			"reports": True,
			"money": True,
		}
		default_order = [
			"home",
			"sales",
			"purchasing",
			"products",
			"customers",
			"money",
			"reports",
			"settings",
		]
		saved_record = {
			"modules": default_modules,
			"module_order": default_order,
		}
		frappe.db.set_default("tillpost_sidebar_settings", json.dumps(saved_record))
		frappe.db.commit()
		return respond({
			"success": True,
			"sidebar_modules": default_modules,
			"module_order": default_order,
			"message": "Sidebar layout reset to default.",
		})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_discount_settings(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve available discount methods, presets, caps, and manager approval thresholds."""
	with as_admin():
		default_discounts = {
			"allow_percentage": True,
			"allow_fixed": True,
			"max_flat_discount": 5000.0,
			"max_percentage_discount": 100.0,
			"manager_approval_pct_threshold": 0.0,
			"manager_approval_amount_threshold": 0.0,
			"preset_percentages": [5, 10, 15, 20],
			"special_offers": [
				{"name": "Eid Festival Offer", "percentage": 15, "active": True},
				{"name": "New Season Launch", "percentage": 10, "active": False},
			],
		}
		raw = frappe.db.get_default("tillpost_discount_settings")
		if raw:
			try:
				parsed = json.loads(raw)
				if isinstance(parsed, dict):
					default_discounts.update(parsed)
			except Exception:
				pass
		return respond({"success": True, "discount_settings": default_discounts})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_discount_settings(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Save discount configuration (percentages, presets, caps, thresholds)."""
	data = parse_payload(payload=payload, kwargs=kwargs)
	with as_admin():
		settings = data.get("discount_settings") or data
		if not isinstance(settings, dict):
			settings = {}

		# the app's model names the switches allow_*_discount; a key left out keeps what is saved (special offers too)
		for app_key, key in (("allow_percentage_discount", "allow_percentage"), ("allow_fixed_discount", "allow_fixed")):
			if app_key in settings and key not in settings:
				settings[key] = settings[app_key]
		cur = get_discount_settings()["discount_settings"]
		pick = lambda k: settings[k] if k in settings else cur.get(k)  # noqa: E731
		cleaned = {
			"allow_percentage": bool(pick("allow_percentage")),
			"allow_fixed": bool(pick("allow_fixed")),
			"max_flat_discount": float(pick("max_flat_discount")),
			"max_percentage_discount": float(pick("max_percentage_discount")),
			"manager_approval_pct_threshold": float(pick("manager_approval_pct_threshold")),
			"manager_approval_amount_threshold": float(pick("manager_approval_amount_threshold")),
			"preset_percentages": [float(p) for p in (pick("preset_percentages") or []) if float(p) >= 0],
			"special_offers": pick("special_offers") or [],
		}
		frappe.db.set_default("tillpost_discount_settings", json.dumps(cleaned))
		frappe.db.commit()
		return respond({"success": True, "discount_settings": cleaned})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_available_warehouses(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve active leaf warehouses for selection."""
	with as_admin():
		company = discover_company(kwargs.get("company"))
		warehouses = frappe.get_all(
			"Warehouse",
			filters={"company": company, "is_group": 0, "disabled": 0},
			fields=["name", "warehouse_name", "company"],
			order_by="warehouse_name asc",
		)
		return respond({"success": True, "warehouses": warehouses})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_terminal_config(payload: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Save active POS Terminal ID, Counter name, default warehouse, and receipt width."""
	data = parse_payload(payload=payload, kwargs=kwargs)
	with as_admin():
		terminal_id = str(data.get("terminal_id") or "POS-TER-01").strip()
		counter_name = str(data.get("counter_name") or "Counter 01").strip()
		warehouse = str(data.get("warehouse") or "").strip()
		receipt_width = str(data.get("receipt_width") or "58mm").strip()

		if terminal_id:
			frappe.db.set_default("tillpost_terminal_id", terminal_id)
		if counter_name:
			frappe.db.set_default("tillpost_counter_name", counter_name)
		if warehouse and frappe.db.exists("Warehouse", warehouse):
			frappe.db.set_default("tillpost_default_warehouse", warehouse)
		if receipt_width in ["58mm", "80mm"]:
			frappe.db.set_default("tillpost_receipt_width", receipt_width)

		frappe.db.commit()
		return respond({
			"success": True,
			"terminal": {
				"terminal_id": terminal_id,
				"counter_name": counter_name,
				"warehouse": warehouse or discover_warehouse(),
				"receipt_width": receipt_width,
			},
			"message": "Terminal and outlet settings saved successfully.",
		})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_terminal_config(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve active terminal, outlet, warehouses, and backend system context."""
	with as_admin():
		company = discover_company()
		warehouse = discover_warehouse()
		price_list = discover_price_list()
		cash_account = discover_cash_account()
		income_account = discover_income_account()
		cost_center = discover_cost_center()
		currency = discover_currency()
		default_customer = discover_customer()

		terminal_id = frappe.db.get_default("tillpost_terminal_id") or "POS-TER-01"
		counter_name = frappe.db.get_default("tillpost_counter_name") or "Counter 01"
		receipt_width = frappe.db.get_default("tillpost_receipt_width") or "58mm"

		# Available warehouses
		leaf_warehouses = frappe.get_all(
			"Warehouse",
			filters={"company": company, "is_group": 0, "disabled": 0},
			fields=["name", "warehouse_name", "company"],
			order_by="warehouse_name asc",
		)

		# Counts
		cashier_count = frappe.db.count("Employee", {"status": "Active"})
		product_count = frappe.db.count("Item", {"disabled": 0})
		customer_count = frappe.db.count("Customer", {"disabled": 0})
		invoice_count = frappe.db.count("Sales Invoice", {"docstatus": 1})

		frappe_version = getattr(frappe, "__version__", "16.x")
		erpnext_version = "16.x"
		try:
			import erpnext
			erpnext_version = getattr(erpnext, "__version__", "16.x")
		except Exception:
			pass

		shop_info = get_shop_info_dict()

		return respond({
			"success": True,
			"terminal": {
				"terminal_id": terminal_id,
				"counter_name": counter_name,
				"receipt_width": receipt_width,
				"register_status": "OPEN",
			},
			"outlet": {
				"company": company,
				"warehouse": warehouse,
				"price_list": price_list,
				"cash_account": cash_account,
				"income_account": income_account,
				"cost_center": cost_center,
				"currency": currency,
				"default_customer": default_customer,
			},
			"available_warehouses": leaf_warehouses,
			"shop_info": shop_info,
			"metrics": {
				"active_cashiers": cashier_count,
				"active_products": product_count,
				"registered_customers": customer_count,
				"completed_sales": invoice_count,
			},
			"system": {
				"frappe_version": frappe_version,
				"erpnext_version": erpnext_version,
				"database": "MariaDB 11.8",
				"status": "Healthy / Connected",
			},
		})


def _server_build() -> int:
	"""Build of the installed server part (scripts/package_appliance.sh writes build.txt); 0 on a dev checkout."""
	try:
		return cint(open(frappe.get_app_path("tillpost", "build.txt")).read().strip())
	except OSError:
		return 0


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_devices(**kwargs: Any) -> dict[str, Any]:
	"""Counters and phones that checked in (settings.ping), newest first."""
	raw = frappe.cache.hgetall("tillpost_devices") or {}
	devices = sorted(raw.values(), key=lambda d: d.get("last_seen") or "", reverse=True)
	return respond({"success": True, "server_build": _server_build(), "devices": devices})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def ping(client_version: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Semantic handshake endpoint verifying API availability and client compatibility."""
	server_version = "1.0.0"
	min_client_version = "1.0.0"
	api_version = "v1"

	compatible = True
	if client_version:
		try:
			c_parts = [int(p) for p in client_version.split(".")[:3] if p.isdigit()]
			m_parts = [int(p) for p in min_client_version.split(".")[:3] if p.isdigit()]
			compatible = c_parts >= m_parts
		except Exception:
			compatible = True

	shop_info = get_shop_info_dict()
	data = parse_payload(payload=None, kwargs=kwargs)
	device_id = str(data.get("device_id") or "").strip()[:64]
	if device_id:
		# shortcut: devices live in the Redis cache (lost if Redis is wiped; they reappear within a minute), move to a doctype if a history is needed.
		frappe.cache.hset("tillpost_devices", device_id, {
			"device_id": device_id,
			"name": str(data.get("device_name") or "")[:80],
			"platform": str(data.get("platform") or "")[:20],
			"build": cint(data.get("build")),
			"last_seen": frappe.utils.now(),
		})

	return respond({
		"success": True,
		"server_build": _server_build(),
		"status": "ready",
		"message": "pong",
		"api_version": api_version,
		"server_version": server_version,
		"min_client_version": min_client_version,
		"schema_compatible": compatible,
		"offline_sync_supported": True,
		"shop_name": shop_info.get("shop_name") or "My Shop",
		"timestamp": frappe.utils.now(),
	})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def check_update(
	platform: str | None = "linux",
	version: str | None = "1.0.0",
	**kwargs: Any,
) -> dict[str, Any]:
	"""Check for application updates across Linux desktop and Android handheld clients."""
	latest_version = "1.0.0"
	return respond({
		"success": True,
		"platform": platform or "linux",
		"current_version": version or "1.0.0",
		"latest_version": latest_version,
		"update_available": False,
		"release_notes": "Tillpost Production Release v1.0.0 — Offline-first POS, Dual Barcode Studio, Universal Archive & Supplier Notebook.",
		"download_url": None,
	})

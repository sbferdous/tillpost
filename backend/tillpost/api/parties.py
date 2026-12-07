# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Whitelisted Customer and Supplier API Endpoints for Tillpost."""

from typing import Any
import frappe
from frappe.utils import cint, flt

from tillpost.api.auth import is_master_authorized
from tillpost.api.utils import as_admin, count_records, parse_payload, respond


# ==========================================
# Customers
# ==========================================

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customers(
	search: str | None = None,
	status: str = "active",
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Customers with sales totals, loyalty points, and classifications."""
	from tillpost.api.customers import get_customers_directory
	return get_customers_directory(search=search, status=status, page=page, page_length=page_length, **kwargs)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_customer_detail(customer_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve full Customer detail, recent sales history, loyalty ledger, and dues."""
	from tillpost.api.customers import get_customer_profile
	return get_customer_profile(customer_id=customer_id, **kwargs)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_customer(
	customer_id: str | None = None,
	customer_name: str | None = None,
	mobile_no: str | None = None,
	email_id: str | None = None,
	is_disabled: Any = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update existing customer profile."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or data.get("id") or "").strip()
	cname = str(customer_name or data.get("customer_name") or data.get("name") or "").strip()
	cmobile = str(mobile_no or data.get("mobile_no") or "").strip()
	cemail = str(email_id or data.get("email_id") or "").strip()
	cdisabled = data.get("is_disabled") if "is_disabled" in data else is_disabled

	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	with as_admin():
		if not frappe.db.exists("Customer", cid):
			return respond({"success": False, "error": f"Customer '{cid}' not found."})

		doc = frappe.get_doc("Customer", cid)
		if cname:
			doc.customer_name = cname
		if cmobile:
			doc.mobile_no = cmobile
		if cemail:
			doc.email_id = cemail
		if cdisabled is not None:
			doc.disabled = 1 if str(cdisabled).lower() in ("true", "1") else 0

		doc.save(ignore_permissions=True)
		return respond({"success": True, "message": f"Customer '{cid}' updated successfully."})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_customer(
	customer_id: str | None = None,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Universal Delete/Archive for Customer. Deletes if safe, archives if linked."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or data.get("id") or "").strip()
	m_token = master_token or data.get("master_token")
	m_pass = master_password or data.get("master_password")

	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	if cid.lower() in ("walk-in customer", "guest"):
		return respond({"success": False, "error": "Default cashier customer cannot be deleted."})

	with as_admin():
		if not frappe.db.exists("Customer", cid):
			return respond({"success": False, "error": f"Customer '{cid}' not found."})

		demo_customers = {"Grant Plastics Ltd.", "Palmer Productions Ltd.", "West View Software Ltd."}
		is_demo = cid in demo_customers or cid.startswith("TEST-") or cid.startswith("DEMO-")

		if is_demo:
			if not is_master_authorized(m_token, m_pass):
				return respond({
					"success": False,
					"error": "Master Control elevation is required to purge demo customer records.",
					"require_elevation": True,
				})
			frappe.delete_doc("Customer", cid, force=1, ignore_permissions=True)
			return respond({
				"success": True,
				"action": "purged",
				"message": f"Demo customer '{cid}' permanently purged.",
			})

		save_point = "delete_customer"
		frappe.db.savepoint(save_point)
		try:
			frappe.delete_doc("Customer", cid, ignore_permissions=True)
			return respond({
				"success": True,
				"action": "deleted",
				"message": f"Customer '{cid}' permanently deleted.",
			})
		except Exception:
			frappe.db.rollback(save_point=save_point)
			frappe.db.set_value("Customer", cid, "disabled", 1)
			return respond({
				"success": True,
				"action": "archived",
				"message": f"Customer '{cid}' has linked transactions. Safely archived and hidden from active lists.",
			})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def restore_customer(customer_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Reactivate an archived customer."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cid = str(customer_id or data.get("customer_id") or data.get("id") or "").strip()
	if not cid:
		return respond({"success": False, "error": "Customer ID is required."})

	with as_admin():
		if not frappe.db.exists("Customer", cid):
			return respond({"success": False, "error": f"Customer '{cid}' not found."})
		frappe.db.set_value("Customer", cid, "disabled", 0)
		return respond({"success": True, "message": f"Customer '{cid}' restored to active list."})


# ==========================================
# Suppliers (Digital Supplier Notebook)
# ==========================================

def _serialize_supplier_details(notebook_data: dict[str, Any]) -> str:
	import json
	return json.dumps(notebook_data, ensure_ascii=False)


def _deserialize_supplier_details(raw_text: str | None) -> dict[str, Any]:
	import json
	if not raw_text or not raw_text.strip():
		return {}
	text = raw_text.strip()
	try:
		return json.loads(text)
	except Exception:
		meta: dict[str, Any] = {}
		for line in text.splitlines():
			if ":" in line:
				k, v = line.split(":", 1)
				meta[k.strip().lower().replace(" ", "_")] = v.strip()
			else:
				if line.strip():
					meta["notes"] = (str(meta.get("notes") or "") + "\n" + line.strip()).strip()
		return meta


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_suppliers(
	search: str | None = None,
	supplier_group: str | None = None,
	status: str = "active",
	page: int = 1,
	page_length: int = 20,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Retrieve paginated Suppliers formatted as digital notebook profiles."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q_search = str(search or data.get("search") or "").strip()
	q_group = str(supplier_group or data.get("supplier_group") or "").strip()
	q_status = str(status or data.get("status") or "active").lower().strip()
	p = max(1, cint(page or data.get("page") or 1))
	pl = min(100, max(1, cint(page_length or data.get("page_length") or 20)))

	with as_admin():
		filters: dict[str, Any] = {}
		if q_group:
			filters["supplier_group"] = q_group
		if q_status == "active":
			filters["disabled"] = 0
		elif q_status == "archived":
			filters["disabled"] = 1

		or_filters = None
		if q_search:
			or_filters = [
				["Supplier", "name", "like", f"%{q_search}%"],
				["Supplier", "supplier_name", "like", f"%{q_search}%"],
				["Supplier", "mobile_no", "like", f"%{q_search}%"],
				["Supplier", "email_id", "like", f"%{q_search}%"],
				["Supplier", "supplier_details", "like", f"%{q_search}%"],
			]

		total_count = count_records("Supplier", filters=filters, or_filters=or_filters)
		active_count = count_records("Supplier", filters={"disabled": 0})
		archived_count = count_records("Supplier", filters={"disabled": 1})

		suppliers = frappe.get_all(
			"Supplier",
			filters=filters,
			or_filters=or_filters,
			fields=[
				"name",
				"supplier_name",
				"supplier_group",
				"supplier_type",
				"country",
				"mobile_no",
				"email_id",
				"primary_address",
				"payment_terms",
				"supplier_details",
				"disabled",
			],
			order_by="creation desc",
			start=(p - 1) * pl,
			page_length=pl,
		)

		supp_names = [s.name for s in suppliers]
		purchase_summary: dict[str, dict[str, Any]] = {}
		if supp_names:
			invoices = frappe.get_all(
				"Purchase Invoice",
				filters={"supplier": ["in", supp_names], "docstatus": 1},
				fields=["supplier", "grand_total", "outstanding_amount"],
			)
			for pinv in invoices:
				s_entry = purchase_summary.setdefault(
					pinv.supplier,
					{"total_purchases": 0.0, "outstanding": 0.0, "invoice_count": 0},
				)
				s_entry["total_purchases"] += flt(pinv.grand_total)
				s_entry["outstanding"] += flt(pinv.outstanding_amount)
				s_entry["invoice_count"] += 1

		result = []
		for s in suppliers:
			p_info = purchase_summary.get(s.name, {"total_purchases": 0.0, "outstanding": 0.0, "invoice_count": 0})
			meta = _deserialize_supplier_details(s.supplier_details)
			result.append({
				"id": s.name,
				"name": s.supplier_name,
				"business_name": meta.get("business_name") or s.supplier_name,
				"group": s.supplier_group or "Local",
				"supplier_type": s.supplier_type or "Company",
				"country": s.country or "Bangladesh",
				"contact_person": meta.get("contact_person") or "",
				"mobile_no": s.mobile_no or meta.get("mobile_no") or "",
				"phone": meta.get("phone") or "",
				"whatsapp_no": meta.get("whatsapp_no") or meta.get("mobile_no") or s.mobile_no or "",
				"email_id": s.email_id or meta.get("email_id") or "",
				"address": s.primary_address or meta.get("address") or "",
				"area": meta.get("area") or "",
				"city": meta.get("city") or "",
				"district": meta.get("district") or "",
				"postal_code": meta.get("postal_code") or "",
				"payment_terms": s.payment_terms or meta.get("payment_terms") or "",
				"notes": meta.get("notes") or "",
				"is_disabled": bool(s.disabled),
				"total_purchased": flt(p_info["total_purchases"], 2),
				"outstanding_amount": flt(p_info["outstanding"], 2),
				"invoice_count": p_info["invoice_count"],
			})

		return respond({
			"success": True,
			"suppliers": result,
			"total_count": total_count,
			"active_count": active_count,
			"archived_count": archived_count,
			"page": p,
			"page_length": pl,
		})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_supplier_detail(supplier_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Retrieve full Supplier digital notebook profile and purchase history."""
	data = parse_payload(payload=None, kwargs=kwargs)
	sid = str(supplier_id or data.get("supplier_id") or data.get("id") or "").strip()

	if not sid:
		return respond({"success": False, "error": "Supplier ID is required."})

	with as_admin():
		if not frappe.db.exists("Supplier", sid):
			return respond({"success": False, "error": f"Supplier '{sid}' not found."})

		doc = frappe.get_doc("Supplier", sid)
		meta = _deserialize_supplier_details(doc.supplier_details)

		invoices = frappe.get_all(
			"Purchase Invoice",
			filters={"supplier": sid, "docstatus": 1},
			fields=["name", "posting_date", "grand_total", "outstanding_amount", "status"],
			order_by="posting_date desc, creation desc",
			limit_page_length=20,
		)
		total_purchased = sum(flt(inv.grand_total) for inv in invoices)
		total_outstanding = sum(flt(inv.outstanding_amount) for inv in invoices)

		return respond({
			"success": True,
			"supplier": {
				"id": doc.name,
				"name": doc.supplier_name,
				"business_name": meta.get("business_name") or doc.supplier_name,
				"group": doc.supplier_group or "Local",
				"supplier_type": doc.supplier_type or "Company",
				"country": doc.country or "Bangladesh",
				"contact_person": meta.get("contact_person") or "",
				"mobile_no": doc.mobile_no or meta.get("mobile_no") or "",
				"phone": meta.get("phone") or "",
				"whatsapp_no": meta.get("whatsapp_no") or meta.get("mobile_no") or doc.mobile_no or "",
				"email_id": doc.email_id or meta.get("email_id") or "",
				"address": doc.primary_address or meta.get("address") or "",
				"area": meta.get("area") or "",
				"city": meta.get("city") or "",
				"district": meta.get("district") or "",
				"postal_code": meta.get("postal_code") or "",
				"payment_terms": doc.payment_terms or meta.get("payment_terms") or "",
				"notes": meta.get("notes") or "",
				"is_disabled": bool(doc.disabled),
				"total_purchased": flt(total_purchased, 2),
				"outstanding_amount": flt(total_outstanding, 2),
				"invoice_count": len(invoices),
				"recent_invoices": [
					{
						"name": inv.name,
						"posting_date": str(inv.posting_date),
						"grand_total": flt(inv.grand_total, 2),
						"outstanding_amount": flt(inv.outstanding_amount, 2),
						"status": inv.status,
					}
					for inv in invoices
				],
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def create_supplier(
	supplier_name: str | None = None,
	business_name: str | None = None,
	supplier_group: str | None = None,
	supplier_type: str | None = None,
	country: str | None = None,
	contact_person: str | None = None,
	mobile_no: str | None = None,
	phone: str | None = None,
	whatsapp_no: str | None = None,
	email_id: str | None = None,
	address: str | None = None,
	area: str | None = None,
	city: str | None = None,
	district: str | None = None,
	postal_code: str | None = None,
	payment_terms: str | None = None,
	notes: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create a new Supplier digital notebook entry in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	sname = str(supplier_name or data.get("supplier_name") or data.get("name") or "").strip()
	bname = str(business_name or data.get("business_name") or sname).strip()
	sgroup = str(supplier_group or data.get("supplier_group") or "Local").strip()
	stype = str(supplier_type or data.get("supplier_type") or "Company").strip()
	scountry = str(country or data.get("country") or "Bangladesh").strip()
	cperson = str(contact_person or data.get("contact_person") or "").strip()
	mobile = str(mobile_no or data.get("mobile_no") or "").strip()
	alt_phone = str(phone or data.get("phone") or "").strip()
	whatsapp = str(whatsapp_no or data.get("whatsapp_no") or mobile).strip()
	email = str(email_id or data.get("email_id") or "").strip()
	full_addr = str(address or data.get("address") or data.get("primary_address") or "").strip()
	s_area = str(area or data.get("area") or "").strip()
	s_city = str(city or data.get("city") or "").strip()
	s_district = str(district or data.get("district") or "").strip()
	s_post = str(postal_code or data.get("postal_code") or "").strip()
	pterms = str(payment_terms or data.get("payment_terms") or "").strip()
	snotes = str(notes or data.get("notes") or "").strip()

	if not sname:
		return respond({"success": False, "error": "Supplier name is required."})

	with as_admin():
		if frappe.db.exists("Supplier", sname):
			doc = frappe.get_doc("Supplier", sname)
			meta = _deserialize_supplier_details(doc.supplier_details)
			return respond({
				"success": True,
				"message": f"Supplier '{sname}' already exists.",
				"supplier": {
					"id": doc.name,
					"name": doc.supplier_name,
					"business_name": meta.get("business_name") or doc.supplier_name,
					"group": doc.supplier_group,
					"supplier_type": doc.supplier_type,
					"country": doc.country,
					"contact_person": meta.get("contact_person") or "",
					"mobile_no": doc.mobile_no or "",
					"phone": meta.get("phone") or "",
					"whatsapp_no": meta.get("whatsapp_no") or "",
					"email_id": doc.email_id or "",
					"address": doc.primary_address or "",
					"area": meta.get("area") or "",
					"city": meta.get("city") or "",
					"district": meta.get("district") or "",
					"postal_code": meta.get("postal_code") or "",
					"payment_terms": doc.payment_terms or "",
					"notes": meta.get("notes") or "",
					"is_disabled": bool(doc.disabled),
				},
			})

		if not frappe.db.exists("Supplier Group", sgroup):
			sgroup = "All Supplier Groups"

		save_point = "create_supplier"
		frappe.db.savepoint(save_point)
		try:
			doc = frappe.new_doc("Supplier")
			doc.supplier_name = sname
			doc.supplier_group = sgroup
			doc.supplier_type = stype
			doc.country = scountry
			doc.mobile_no = mobile
			doc.email_id = email
			doc.primary_address = full_addr
			if pterms and frappe.db.exists("Payment Terms Template", pterms):
				doc.payment_terms = pterms
			else:
				doc.payment_terms = None

			notebook_meta = {
				"business_name": bname,
				"contact_person": cperson,
				"mobile_no": mobile,
				"phone": alt_phone,
				"whatsapp_no": whatsapp,
				"email_id": email,
				"address": full_addr,
				"area": s_area,
				"city": s_city,
				"district": s_district,
				"postal_code": s_post,
				"payment_terms": pterms,
				"notes": snotes,
			}
			doc.supplier_details = _serialize_supplier_details(notebook_meta)
			doc.insert(ignore_permissions=True)

			return respond({
				"success": True,
				"message": f"Supplier '{sname}' saved to notebook.",
				"supplier": {
					"id": doc.name,
					"name": doc.supplier_name,
					"business_name": bname,
					"group": doc.supplier_group,
					"supplier_type": doc.supplier_type,
					"country": doc.country,
					"contact_person": cperson,
					"mobile_no": mobile,
					"phone": alt_phone,
					"whatsapp_no": whatsapp,
					"email_id": email,
					"address": full_addr,
					"area": s_area,
					"city": s_city,
					"district": s_district,
					"postal_code": s_post,
					"payment_terms": pterms,
					"notes": snotes,
					"is_disabled": False,
					"total_purchased": 0.0,
					"outstanding_amount": 0.0,
					"invoice_count": 0,
				},
			})
		except Exception as e:
			frappe.db.rollback(save_point=save_point)
			return respond({"success": False, "error": f"Failed to create supplier: {str(e)}"})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def update_supplier(
	supplier_id: str | None = None,
	supplier_name: str | None = None,
	business_name: str | None = None,
	supplier_group: str | None = None,
	supplier_type: str | None = None,
	country: str | None = None,
	contact_person: str | None = None,
	mobile_no: str | None = None,
	phone: str | None = None,
	whatsapp_no: str | None = None,
	email_id: str | None = None,
	address: str | None = None,
	area: str | None = None,
	city: str | None = None,
	district: str | None = None,
	postal_code: str | None = None,
	payment_terms: str | None = None,
	notes: str | None = None,
	is_disabled: Any = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Update an existing Supplier notebook profile in ERPNext."""
	data = parse_payload(payload=None, kwargs=kwargs)
	sid = str(supplier_id or data.get("supplier_id") or data.get("id") or "").strip()
	if not sid:
		return respond({"success": False, "error": "Supplier ID is required."})

	with as_admin():
		if not frappe.db.exists("Supplier", sid):
			return respond({"success": False, "error": f"Supplier '{sid}' not found."})

		doc = frappe.get_doc("Supplier", sid)
		meta = _deserialize_supplier_details(doc.supplier_details)

		if "supplier_name" in data or supplier_name:
			doc.supplier_name = str(supplier_name or data.get("supplier_name")).strip()
		if "business_name" in data or business_name:
			meta["business_name"] = str(business_name or data.get("business_name")).strip()
		if "supplier_group" in data or supplier_group:
			sg = str(supplier_group or data.get("supplier_group")).strip()
			if frappe.db.exists("Supplier Group", sg):
				doc.supplier_group = sg
		if "supplier_type" in data or supplier_type:
			doc.supplier_type = str(supplier_type or data.get("supplier_type")).strip()
		if "country" in data or country:
			doc.country = str(country or data.get("country")).strip()
		if "contact_person" in data or contact_person:
			meta["contact_person"] = str(contact_person or data.get("contact_person")).strip()
		if "mobile_no" in data or mobile_no:
			mob = str(mobile_no or data.get("mobile_no")).strip()
			doc.mobile_no = mob
			meta["mobile_no"] = mob
			if doc.supplier_primary_contact and frappe.db.exists("Contact", doc.supplier_primary_contact):
				frappe.db.set_value("Contact", doc.supplier_primary_contact, {"mobile_no": mob, "phone": mob})
		if "phone" in data or phone:
			meta["phone"] = str(phone or data.get("phone")).strip()
		if "whatsapp_no" in data or whatsapp_no:
			meta["whatsapp_no"] = str(whatsapp_no or data.get("whatsapp_no")).strip()
		if "email_id" in data or email_id:
			em = str(email_id or data.get("email_id")).strip()
			doc.email_id = em
			meta["email_id"] = em
			if doc.supplier_primary_contact and frappe.db.exists("Contact", doc.supplier_primary_contact):
				frappe.db.set_value("Contact", doc.supplier_primary_contact, "email_id", em)
		if "address" in data or "primary_address" in data or address:
			addr = str(address or data.get("address") or data.get("primary_address")).strip()
			doc.primary_address = addr
			meta["address"] = addr
		if "area" in data or area:
			meta["area"] = str(area or data.get("area")).strip()
		if "city" in data or city:
			meta["city"] = str(city or data.get("city")).strip()
		if "district" in data or district:
			meta["district"] = str(district or data.get("district")).strip()
		if "postal_code" in data or postal_code:
			meta["postal_code"] = str(postal_code or data.get("postal_code")).strip()
		if "payment_terms" in data or payment_terms:
			pt = str(payment_terms or data.get("payment_terms")).strip()
			if pt and frappe.db.exists("Payment Terms Template", pt):
				doc.payment_terms = pt
			meta["payment_terms"] = pt
		if "notes" in data or notes:
			meta["notes"] = str(notes or data.get("notes")).strip()

		sdisabled = data.get("is_disabled") if "is_disabled" in data else is_disabled
		if sdisabled is not None:
			doc.disabled = 1 if str(sdisabled).lower() in ("true", "1") else 0

		doc.supplier_details = _serialize_supplier_details(meta)
		doc.save(ignore_permissions=True)

		return respond({
			"success": True,
			"message": f"Supplier '{sid}' updated successfully.",
			"supplier": {
				"id": doc.name,
				"name": doc.supplier_name,
				"business_name": meta.get("business_name") or doc.supplier_name,
				"group": doc.supplier_group,
				"supplier_type": doc.supplier_type,
				"country": doc.country,
				"contact_person": meta.get("contact_person") or "",
				"mobile_no": meta.get("mobile_no") or doc.mobile_no or "",
				"phone": meta.get("phone") or "",
				"whatsapp_no": meta.get("whatsapp_no") or "",
				"email_id": meta.get("email_id") or doc.email_id or "",
				"address": doc.primary_address or meta.get("address") or "",
				"area": meta.get("area") or "",
				"city": meta.get("city") or "",
				"district": meta.get("district") or "",
				"postal_code": meta.get("postal_code") or "",
				"payment_terms": meta.get("payment_terms") or doc.payment_terms or "",
				"notes": meta.get("notes") or "",
				"is_disabled": bool(doc.disabled),
			},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_supplier(
	supplier_id: str | None = None,
	master_token: str | None = None,
	master_password: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Universal Delete/Archive for Supplier. Deletes if safe, archives if linked to purchases."""
	data = parse_payload(payload=None, kwargs=kwargs)
	sid = str(supplier_id or data.get("supplier_id") or data.get("id") or "").strip()
	m_token = master_token or data.get("master_token")
	m_pass = master_password or data.get("master_password")

	if not sid:
		return respond({"success": False, "error": "Supplier ID is required."})

	with as_admin():
		if not frappe.db.exists("Supplier", sid):
			return respond({"success": False, "error": f"Supplier '{sid}' not found."})

		demo_suppliers = {"MA Inc.", "Summit Traders Ltd.", "Zuckerman Security Ltd."}
		is_demo = sid in demo_suppliers or sid.startswith("DEMO-") or sid.startswith("TEST-")

		if is_demo:
			if not is_master_authorized(m_token, m_pass):
				return respond({
					"success": False,
					"error": "Master Control elevation is required to purge demo supplier records.",
					"require_elevation": True,
				})
			# Cascade delete demo purchase orders if any
			po_names = frappe.get_all("Purchase Order", filters={"supplier": sid}, pluck="name")
			for po in po_names:
				try:
					frappe.delete_doc("Purchase Order", po, force=1, ignore_permissions=True)
				except Exception:
					pass
			frappe.delete_doc("Supplier", sid, force=1, ignore_permissions=True)
			return respond({
				"success": True,
				"action": "purged",
				"message": f"Demo supplier '{sid}' permanently purged.",
			})

		save_point = "delete_supplier"
		frappe.db.savepoint(save_point)
		try:
			frappe.delete_doc("Supplier", sid, ignore_permissions=True)
			return respond({
				"success": True,
				"action": "deleted",
				"message": f"Supplier '{sid}' permanently deleted.",
			})
		except Exception:
			frappe.db.rollback(save_point=save_point)
			frappe.db.set_value("Supplier", sid, "disabled", 1)
			return respond({
				"success": True,
				"action": "archived",
				"message": f"Supplier '{sid}' has historical purchase records. Safely archived and hidden from active lists.",
			})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def restore_supplier(supplier_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Reactivate an archived supplier."""
	data = parse_payload(payload=None, kwargs=kwargs)
	sid = str(supplier_id or data.get("supplier_id") or data.get("id") or "").strip()
	if not sid:
		return respond({"success": False, "error": "Supplier ID is required."})

	with as_admin():
		if not frappe.db.exists("Supplier", sid):
			return respond({"success": False, "error": f"Supplier '{sid}' not found."})
		frappe.db.set_value("Supplier", sid, "disabled", 0)
		return respond({"success": True, "message": f"Supplier '{sid}' restored to active list."})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_supplier_groups(**kwargs: Any) -> dict[str, Any]:
	"""Retrieve list of Supplier Groups."""
	with as_admin():
		groups = frappe.get_all(
			"Supplier Group",
			fields=["name", "supplier_group_name"],
			order_by="name asc",
		)
		return respond({
			"success": True,
			"supplier_groups": [g.name for g in groups if g.name != "All Supplier Groups"] or ["Distributor", "Local"],
		})

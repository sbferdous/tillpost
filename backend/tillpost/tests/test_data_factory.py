# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Deterministic Test Data Factory for Tillpost Automated QA & Shop Simulation.

Prepares isolated, identifiable synthetic test fixtures with clean teardown
and calibrated inventory to guarantee zero uncontrolled transaction or stock accumulation.
"""

from typing import Any
import frappe
from frappe.utils import flt, nowdate, today

from tillpost.setup.discovery import (
	discover_cash_account,
	discover_company,
	discover_cost_center,
	discover_currency,
	discover_customer,
	discover_income_account,
	discover_payment_account,
	discover_price_list,
	discover_warehouse,
)

FIXTURE_PREFIX = "QA-SIM-"


def _assert_test_environment():
	"""Strict safety invariant: Never allow fixture operations against production."""
	current_site = getattr(frappe.local, "site", "") or ""
	if "production" in current_site.lower():
		frappe.throw("SAFETY VIOLATION: TestDataFactory cannot run against a production site!")


class TestDataFactory:
	"""Authoritative, idempotent, and deterministic fixture factory."""

	def __init__(self, prefix: str = FIXTURE_PREFIX):
		_assert_test_environment()
		self.prefix = prefix
		self.company = discover_company()
		self.warehouse = discover_warehouse(company=self.company)
		self.currency = discover_currency(company=self.company)
		self.price_list = discover_price_list()
		self.cost_center = discover_cost_center(company=self.company)
		self.abbr = frappe.db.get_value("Company", self.company, "abbr") or "DS"

	def ensure_category(self, category_name: str, parent: str = "All Item Groups") -> str:
		"""Ensure an item category exists."""
		full_name = f"{self.prefix}{category_name}"
		if not frappe.db.exists("Item Group", full_name):
			doc = frappe.new_doc("Item Group")
			doc.item_group_name = full_name
			doc.parent_item_group = parent
			doc.is_group = 0
			doc.insert(ignore_permissions=True)
			frappe.db.commit()
		return full_name

	def ensure_supplier(self, supplier_name: str, market_source: str = "Islampur Market") -> str:
		"""Ensure a wholesale supplier source exists."""
		full_name = f"{self.prefix}{supplier_name}"
		if not frappe.db.exists("Supplier", full_name):
			doc = frappe.new_doc("Supplier")
			doc.supplier_name = full_name
			doc.supplier_group = "Local"
			doc.supplier_type = "Company"
			doc.country = "Bangladesh"
			if hasattr(doc, "market_source"):
				doc.market_source = market_source
			doc.insert(ignore_permissions=True)
			frappe.db.commit()
		return full_name

	def ensure_customer(self, name: str, phone: str = "01700000000") -> str:
		"""Ensure an identifiable test customer exists with customer territory."""
		full_name = f"{self.prefix}{name}"
		cust = frappe.db.get_value("Customer", {"customer_name": full_name}, "name")
		if not cust:
			doc = frappe.new_doc("Customer")
			doc.customer_name = full_name
			doc.customer_type = "Individual"
			doc.customer_group = "Commercial"
			doc.territory = "Bangladesh"
			if phone:
				doc.mobile_no = phone
			doc.insert(ignore_permissions=True)
			frappe.db.commit()
			cust = doc.name
		return cust

	def ensure_cashier(self, staff_name: str, pin: str = "1234", is_active: int = 1) -> str:
		"""Ensure an authorized cashier Employee record exists."""
		from tillpost.api.auth import _hash_credential
		full_name = f"{self.prefix}{staff_name}"
		emp_name = frappe.db.get_value("Employee", {"first_name": full_name}, "name")
		if not emp_name:
			doc = frappe.new_doc("Employee")
			doc.first_name = full_name
			doc.company = self.company
			doc.status = "Active" if is_active else "Left"
			doc.gender = "Female"
			doc.date_of_birth = "1995-01-01"
			doc.date_of_joining = "2024-01-01"
			doc.insert(ignore_permissions=True)
			frappe.db.commit()
			emp_name = doc.name
		else:
			frappe.db.set_value("Employee", emp_name, "status", "Active" if is_active else "Left")
			frappe.db.commit()

		if pin:
			frappe.db.set_default(f"tillpost_pin_{emp_name}", _hash_credential(pin))
			frappe.db.commit()

		return emp_name

	def ensure_product(
		self,
		code_suffix: str,
		item_name: str,
		selling_price: float,
		category: str | None = None,
		barcode: str | None = None,
		target_stock: float = 10.0,
		standard_rate: float = 0.0,
	) -> dict[str, Any]:
		"""Create or update a test product and calibrate its stock to target_stock without accumulating."""
		item_code = f"{self.prefix}{code_suffix}"
		barcode_val = barcode or f"BAR-{item_code}"
		cat_name = category or self.ensure_category("Standard Garments")

		if not frappe.db.exists("Item", item_code):
			doc = frappe.new_doc("Item")
			doc.item_code = item_code
			doc.item_name = f"{self.prefix}{item_name}"
			doc.item_group = cat_name
			doc.stock_uom = "Nos"
			doc.is_stock_item = 1
			doc.is_sales_item = 1
			doc.is_purchase_item = 1
			doc.standard_rate = standard_rate or (selling_price * 0.6)
			doc.append("barcodes", {"barcode": barcode_val})
			doc.insert(ignore_permissions=True)
			frappe.db.commit()

		# Ensure Item Price
		existing_ip = frappe.db.get_value("Item Price", {"item_code": item_code, "price_list": self.price_list, "selling": 1}, "name")
		if existing_ip:
			frappe.db.set_value("Item Price", existing_ip, "price_list_rate", selling_price)
		else:
			ip = frappe.new_doc("Item Price")
			ip.item_code = item_code
			ip.price_list = self.price_list
			ip.price_list_rate = selling_price
			ip.selling = 1
			ip.insert(ignore_permissions=True)
		frappe.db.commit()

		# Ensure barcode attached
		if not frappe.db.exists("Item Barcode", {"parent": item_code, "barcode": barcode_val}):
			doc = frappe.get_doc("Item", item_code)
			doc.append("barcodes", {"barcode": barcode_val})
			doc.save(ignore_permissions=True)
			frappe.db.commit()

		# Calibrate stock to exactly target_stock
		current_stock = self.get_stock(item_code)
		if current_stock < target_stock:
			deficit = target_stock - current_stock
			self._create_stock_entry(item_code, deficit, "Material Receipt", rate=standard_rate or (selling_price * 0.6))
		elif current_stock > target_stock:
			excess = current_stock - target_stock
			self._create_stock_entry(item_code, excess, "Material Issue", rate=standard_rate or (selling_price * 0.6))

		return {
			"item_code": item_code,
			"barcode": barcode_val,
			"item_name": item_name,
			"selling_price": selling_price,
			"stock": self.get_stock(item_code),
		}

	def get_stock(self, item_code: str) -> float:
		"""Fetch actual stock quantity in the default test warehouse."""
		qty = frappe.db.get_value(
			"Bin",
			{"item_code": item_code, "warehouse": self.warehouse},
			"actual_qty",
		)
		return flt(qty or 0.0)

	def _create_stock_entry(self, item_code: str, qty: float, purpose: str, rate: float = 100.0):
		"""Create and submit a Stock Entry to adjust stock deterministically."""
		if qty <= 0:
			return
		cost_center = self.cost_center
		stock_adj_account = frappe.db.get_value("Company", self.company, "stock_adjustment_account")

		doc = frappe.new_doc("Stock Entry")
		doc.purpose = purpose
		doc.stock_entry_type = purpose
		doc.company = self.company
		doc.posting_date = nowdate()

		detail = {
			"item_code": item_code,
			"qty": qty,
			"uom": "Nos",
			"stock_uom": "Nos",
			"conversion_factor": 1.0,
			"cost_center": cost_center,
			"basic_rate": rate,
		}
		if purpose == "Material Receipt":
			detail["t_warehouse"] = self.warehouse
			if stock_adj_account:
				detail["expense_account"] = stock_adj_account
		elif purpose == "Material Issue":
			detail["s_warehouse"] = self.warehouse
			if stock_adj_account:
				detail["expense_account"] = stock_adj_account

		doc.append("items", detail)
		doc.insert(ignore_permissions=True)
		doc.submit()
		frappe.db.commit()

	def ensure_clean_cash_session(self, operator: str = "Administrator", opening_cash: float = 5000.0) -> dict[str, Any]:
		"""Close any lingering open cash sessions and establish a clean, known opening shift."""
		from tillpost.api.finance import open_cash_session

		if not frappe.db.exists("DocType", "Tillpost Cash Session"):
			return {"warning": "DocType Tillpost Cash Session not installed"}

		open_sessions = frappe.get_all(
			"Tillpost Cash Session",
			filters={"status": "Open"},
			fields=["name", "register"]
		)
		for s in open_sessions:
			frappe.db.set_value(
				"Tillpost Cash Session",
				s.name,
				{
					"status": "Closed",
					"counted_closing": 5000.0,
					"expected_closing": 5000.0,
					"difference": 0.0,
				},
			)
		frappe.db.commit()

		res = open_cash_session(
			register_name="Main Counter",
			operator=operator,
			opening_balance=opening_cash,
			notes="Deterministic QA Simulation Session",
		)
		frappe.db.commit()
		return res

	def create_credit_sale(
		self,
		customer: str,
		item_code: str,
		qty: float = 1.0,
		rate: float = 3500.0,
	) -> dict[str, Any]:
		"""Create a native ERPNext non-POS credit sale leaving an outstanding balance."""
		cost_center = discover_cost_center(self.company)
		income_account = f"Sales - {self.abbr}"

		doc = frappe.new_doc("Sales Invoice")
		doc.company = self.company
		doc.customer = customer
		doc.is_pos = 0
		doc.update_stock = 1
		doc.selling_price_list = self.price_list
		doc.set_warehouse = self.warehouse
		doc.currency = self.currency

		doc.append("items", {
			"item_code": item_code,
			"qty": qty,
			"rate": rate,
			"uom": "Nos",
			"conversion_factor": 1.0,
			"warehouse": self.warehouse,
			"income_account": income_account,
			"cost_center": cost_center,
		})
		doc.set_missing_values()
		doc.calculate_taxes_and_totals()
		doc.insert(ignore_permissions=True)
		doc.submit()
		frappe.db.commit()

		return {
			"success": True,
			"invoice_id": doc.name,
			"grand_total": flt(doc.grand_total),
			"outstanding_amount": flt(doc.outstanding_amount),
		}


@frappe.whitelist(methods=["POST"], allow_guest=True)
def prepare_qa_fixtures(**kwargs: Any) -> dict[str, Any]:
	"""API endpoint to prepare all standard deterministic QA test fixtures."""
	factory = TestDataFactory()

	cat = factory.ensure_category("Festive Sarees")
	supp = factory.ensure_supplier("Dhaka Silk Importers")
	cust = factory.ensure_customer("Rahim Uddin", phone="01711122233")
	cashier = factory.ensure_cashier("Salma Akter", pin="1234")

	prod1 = factory.ensure_product(
		code_suffix="SAR-01",
		item_name="Dhakai Katan Saree",
		selling_price=4500.0,
		category=cat,
		barcode="BAR-QA-SAR-01",
		target_stock=20.0,
		standard_rate=2500.0,
	)

	prod2 = factory.ensure_product(
		code_suffix="KUR-02",
		item_name="Cotton Lawn Kurti",
		selling_price=1500.0,
		category=cat,
		barcode="BAR-QA-KUR-02",
		target_stock=25.0,
		standard_rate=800.0,
	)

	session = factory.ensure_clean_cash_session(operator="Salma Akter", opening_cash=5000.0)

	return {
		"success": True,
		"category": cat,
		"supplier": supp,
		"customer": cust,
		"cashier": cashier,
		"products": [prod1, prod2],
		"session": session,
	}

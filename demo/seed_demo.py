"""Turn a fresh ERPNext site into a working demo shop. Safe to re-run.

Run inside the server container (docker-compose.yml does this once, on first start):
    cd /home/frappe/frappe-bench/sites && ../env/bin/python ../demo/seed_demo.py

Creates: company "Demo Shop" (Bangladesh, BDT), shop categories, walk-in customer, payment modes,
10 products with barcodes, two suppliers and one purchase each (so there is stock to sell),
three weeks of sample sales (so the reports have something to show),
and the POS logins below. Every name, price and login here is made up.
"""

import os

import frappe
import random

from frappe.utils import add_days, getdate, nowdate

SITE = os.environ.get("SITE_NAME", "tillpost.localhost")
MIN_STOCK = 5
RESTOCK_TO = 20
HISTORY_DAYS = 21  # sample sales over the last three weeks, so reports have something to show

# POS logins for the demo. Change them before using the demo for anything real.
OWNER = {"owner_name": "Demo Owner", "owner_username": "owner", "owner_password": "Till-demo-2468"}
MASTER_PASSWORD = "Master-demo-1357"
CASHIERS = [{"name": "Demo Cashier", "pin": "123456"}]

SUPPLIERS = {
	"wholesale": "Demo Supplier - City Wholesale",
	"fabrics": "Demo Supplier - River Fabrics",
}

# code, name, category, selling price (৳), cost (৳), barcode, supplier key
PRODUCTS = [
	("DEMO-SAR-01", "Jamdani Saree - Red", "1 Piece", 6500, 4200, "DEMO0001", "wholesale"),
	("DEMO-SAR-02", "Katan Silk Saree - Gold", "1 Piece", 9800, 6500, "DEMO0002", "wholesale"),
	("DEMO-SAR-03", "Cotton Tant Saree - Blue", "1 Piece", 1800, 1100, "DEMO0003", "wholesale"),
	("DEMO-3PC-01", "Lawn Three-Piece - Mint (M)", "2 Piece", 2400, 1500, "DEMO0004", "fabrics"),
	("DEMO-3PC-02", "Georgette Three-Piece - Maroon (L)", "2 Piece", 3200, 2000, "DEMO0005", "fabrics"),
	("DEMO-KRT-01", "Embroidered Kurti - White (M)", "Kurti", 1250, 700, "DEMO0006", "fabrics"),
	("DEMO-SHT-01", "Linen Shirt - Sky (L)", "Shirt", 1450, 850, "DEMO0007", "wholesale"),
	("DEMO-PNT-01", "Denim Pant - Indigo (32)", "Pant", 1650, 950, "DEMO0008", "wholesale"),
	("DEMO-WST-01", "Western Top - Black (S)", "Western Clothes", 900, 500, "DEMO0009", "fabrics"),
	("DEMO-KRT-02", "Printed Kurti - Yellow (L)", "Kurti", 950, 550, "DEMO0010", "fabrics"),
]


def setup_erpnext() -> None:
	"""ERPNext's own setup wizard, answered in code."""
	if frappe.is_setup_complete():
		return
	from frappe.desk.page.setup_wizard.setup_wizard import setup_complete

	year = getdate(nowdate()).year
	res = setup_complete({
		"language": "English", "country": "Bangladesh", "timezone": "Asia/Dhaka", "currency": "BDT",
		"full_name": "Demo Manager", "email": "manager@example.com", "password": OWNER["owner_password"],
		"company_name": "Demo Shop", "company_abbr": "DS", "chart_of_accounts": "Standard",
		"fy_start_date": f"{year}-01-01", "fy_end_date": f"{year}-12-31",
	})
	assert frappe.is_setup_complete(), f"ERPNext setup failed: {res}"


def ensure_item(code, name, group, price, barcode, selling_pl) -> None:
	if not frappe.db.exists("Item", code):
		frappe.get_doc({
			"doctype": "Item", "item_code": code, "item_name": name, "item_group": group,
			"stock_uom": "Nos", "is_stock_item": 1, "is_sales_item": 1, "is_purchase_item": 1,
			"standard_rate": price, "barcodes": [{"barcode": barcode}],
		}).insert(ignore_permissions=True)
	ip = frappe.db.get_value("Item Price", {"item_code": code, "price_list": selling_pl, "selling": 1}, "name")
	if ip:
		frappe.db.set_value("Item Price", ip, "price_list_rate", price)
	else:
		frappe.get_doc({"doctype": "Item Price", "item_code": code, "price_list": selling_pl,
			"price_list_rate": price, "selling": 1}).insert(ignore_permissions=True)


def ensure_supplier(name: str) -> str:
	if not frappe.db.exists("Supplier", name):
		group = "Local" if frappe.db.exists("Supplier Group", "Local") else "All Supplier Groups"
		frappe.get_doc({"doctype": "Supplier", "supplier_name": name, "supplier_group": group}).insert(ignore_permissions=True)
	return name


def main() -> None:
	frappe.init(site=SITE, sites_path=".")
	frappe.connect()
	frappe.set_user("Administrator")
	try:
		setup_erpnext()
		frappe.db.commit()

		from tillpost.api import auth
		from tillpost.setup import seeding
		from tillpost.setup.discovery import discover_company, discover_price_list, discover_warehouse

		env = auth.get_server_environment().get("environment")
		if env != "TEST":
			raise SystemExit(f"REFUSING: the demo seeds only a TEST site; this one says {env!r}.")

		# What the receipts print at the top.
		for key, value in {"tillpost_shop_name": "Demo Shop", "tillpost_shop_full_address": "12 Market Road, Demo Town",
				"tillpost_shop_phone": "01700000000"}.items():
			frappe.db.set_default(key, value)
		seeding.seed_shop_taxonomy()
		seeding.seed_walk_in_customer()
		company = discover_company()
		seeding.seed_payment_modes(company)
		warehouse = discover_warehouse(company=company)
		selling_pl = discover_price_list()

		for code, name, group, price, _cost, barcode, _sup in PRODUCTS:
			ensure_item(code, name, group, price, barcode, selling_pl)
		frappe.db.commit()

		for key, supplier in SUPPLIERS.items():
			lines = []
			for code, _n, _g, _p, cost, _b, sup in PRODUCTS:
				stock = frappe.db.get_value("Bin", {"item_code": code, "warehouse": warehouse}, "actual_qty") or 0
				if sup == key and stock < MIN_STOCK:
					lines.append({"item_code": code, "qty": RESTOCK_TO - stock, "rate": cost, "warehouse": warehouse})
			if lines:
				pi = frappe.get_doc({
					"doctype": "Purchase Invoice", "supplier": ensure_supplier(supplier), "company": company,
					"posting_date": add_days(nowdate(), -30), "set_posting_time": 1, "update_stock": 1, "set_warehouse": warehouse, "items": lines,
					"remarks": "Demo purchase (demo/seed_demo.py)",
				})
				pi.insert(ignore_permissions=True)
				pi.submit()
		frappe.db.commit()

		if not auth.get_security_status().get("initialized"):
			res = auth.setup_first_time(
				bootstrap_secret=auth.get_or_create_bootstrap_secret(), master_password=MASTER_PASSWORD,
				cashiers=CASHIERS, expected_environment="TEST", **OWNER,
			)
			assert res.get("success"), res
			frappe.db.commit()

		# Sample sales. Fixed client_tx_ids: a re-run sends the same sales again and the server books none twice.
		from tillpost.api.pos import submit_sale

		rng = random.Random(7)
		modes = ["Cash", "Cash", "Cash", "bKash", "Card"]
		sold = 0
		for day in range(HISTORY_DAYS, -1, -1):  # day 0 = today, booked at the current time
			for n in range(rng.randint(0, 3)):
				lines = rng.sample(PRODUCTS, rng.choice([1, 1, 2]))
				total = sum(p[3] for p in lines)
				res = submit_sale(payload={
					"client_tx_id": f"demo-history-{day}-{n}",
					**({"posting_date": add_days(nowdate(), -day), "posting_time": f"{rng.randint(11, 20)}:{rng.randint(0, 59):02d}:00"} if day else {}),
					"items": [{"item_code": p[0], "qty": 1, "rate": p[3]} for p in lines],
					"payments": [{"mode_of_payment": rng.choice(modes), "amount": total}],
				})
				assert res.get("success"), res
				sold += 1
		frappe.db.commit()

		print(f"Demo shop ready: {len(PRODUCTS)} products, {sold} sample sales, company {company!r}, warehouse {warehouse!r}")
	finally:
		frappe.destroy()


main()

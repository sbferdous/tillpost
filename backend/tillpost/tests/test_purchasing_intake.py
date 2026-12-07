# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Automated Verification Suite for Purchasing, Intake, Allocation, Returns & Exchange."""

import unittest

import frappe
from frappe.utils import flt

from tillpost.api.pos import lookup_item
from tillpost.api.purchases import (
	allocate_pending_product,
	create_purchase_exchange,
	create_purchase_intake,
	create_purchase_return,
	get_eligible_purchase_return_items,
	get_pending_products,
	get_purchase_sources,
)
from tillpost.setup.discovery import discover_company, discover_warehouse


def run_tests():
	"""Execute end-to-end integration tests for purchasing intake and lifecycle."""
	print("=" * 60)
	print("STARTING TILLPOST PURCHASING INTAKE & LIFECYCLE TEST SUITE")
	print("=" * 60)

	company = discover_company()
	warehouse = discover_warehouse()
	print(f"Company: {company}, Warehouse: {warehouse}")

	# -------------------------------------------------------------
	# Test 1: get_purchase_sources
	# -------------------------------------------------------------
	print("\n--- Test 1: get_purchase_sources ---")
	sources_res = get_purchase_sources()
	assert sources_res.get("success") is True, f"Failed get_purchase_sources: {sources_res}"
	sources = sources_res.get("sources", [])
	print(f"Discovered {len(sources)} purchase sources: {sources[:5]}...")
	assert isinstance(sources, list), "Sources must be a list"

	# -------------------------------------------------------------
	# Test 2: create_purchase_intake with Pending Product & Expenses
	# -------------------------------------------------------------
	print("\n--- Test 2: create_purchase_intake (Pending Product + Expenses) ---")
	intake_payload = {
		"supplier": "Bismillah Fashion (Islampur)",
		"bill_no": "MEMO-TEST-9901",
		"items": [
			{
				"item_name": "Unstitched Cotton Lawn 3-Piece",
				"category": "Kameez",
				"is_pending": True,
				"qty": 10,
				"rate": 750.0,
			}
		],
		"expenses": [
			{"description": "Rickshaw van fare", "amount": 120.0},
			{"description": "Porter loading fee", "amount": 80.0},
		],
		"payment_status": "Paid",
		"mode_of_payment": "Cash",
		"remarks": "Dhaka market wholesale purchase test",
	}
	res = create_purchase_intake(**intake_payload)
	assert res.get("success") is True, f"Failed create_purchase_intake: {res}"
	inv_id = res["invoice_id"]
	items_created = res["items"]
	pnd_code = items_created[0]["item_code"]
	print(f"Created Invoice: {inv_id}, Pending Item: {pnd_code}")
	print(f"Grand Total: {res['grand_total']}, Expenses: {res['total_expenses']}, Paid: {res['paid_amount']}")

	# Total items: 10 * 750 = 7500. Expenses = 200. Total = 7700.
	assert res["grand_total"] >= 7700.0, f"Expected grand total >= 7700, got {res['grand_total']}"
	assert res["paid_amount"] == res["grand_total"], f"Expected paid_amount to equal grand_total"

	# Verify Item flags
	item_doc = frappe.get_doc("Item", pnd_code)
	assert item_doc.is_stock_item == 1, "Pending item must be a stock item"
	assert item_doc.is_sales_item == 0, "Pending item must NOT be a sales item"
	assert pnd_code.startswith("PND-"), f"Pending item code should start with PND-, got {pnd_code}"

	# Verify Stock Bin
	stock = flt(frappe.db.get_value("Bin", {"item_code": pnd_code, "warehouse": warehouse}, "actual_qty") or 0.0)
	assert stock == 10.0, f"Expected 10 in stock for {pnd_code}, found {stock}"
	print(f"Verified {pnd_code} actual_qty = {stock}")

	# Verify POS Lookup BLOCKS pending item
	pos_res = lookup_item(barcode=pnd_code)
	assert pos_res.get("success") is False, f"POS lookup should have rejected pending item, but returned: {pos_res}"
	assert "not marked for sale" in pos_res.get("error", "").lower() or "disabled" in pos_res.get("error", "").lower(), f"Unexpected error: {pos_res}"
	print("Verified POS correctly rejects pending product from sale.")

	# -------------------------------------------------------------
	# Test 3: get_pending_products
	# -------------------------------------------------------------
	print("\n--- Test 3: get_pending_products ---")
	pending_res = get_pending_products()
	assert pending_res.get("success") is True, f"Failed get_pending_products: {pending_res}"
	pending_list = pending_res.get("pending_products", [])
	matched = next((p for p in pending_list if p["item_code"] == pnd_code), None)
	assert matched is not None, f"Pending item {pnd_code} not found in get_pending_products: {pending_list}"
	assert matched["stock_qty"] == 10.0, f"Expected stock 10.0, got {matched['stock_qty']}"
	print(f"Found pending product in listing: {matched['item_name']} (stock: {matched['stock_qty']})")

	# -------------------------------------------------------------
	# Test 4: allocate_pending_product (Partial: 6 units)
	# -------------------------------------------------------------
	print("\n--- Test 4: allocate_pending_product (Partial: 6 of 10) ---")
	alloc_payload = {
		"pending_item_code": pnd_code,
		"template_name": "Cotton Lawn 3-Piece Floral",
		"allocations": [
			{
				"size": "Medium",
				"colour": "Red",
				"quality": "Standard",
				"qty": 3,
				"selling_price": 1250.0,
				"buying_price": 750.0,
			},
			{
				"size": "Large",
				"colour": "Red",
				"quality": "Standard",
				"qty": 3,
				"selling_price": 1250.0,
				"buying_price": 750.0,
			},
		],
	}
	alloc_res = allocate_pending_product(**alloc_payload)
	assert alloc_res.get("success") is True, f"Failed allocate_pending_product: {alloc_res}"
	se_id = alloc_res["stock_entry_id"]
	rem_stock = alloc_res["remaining_pending_stock"]
	print(f"Created Repack Stock Entry: {se_id}, Remaining Pending Stock: {rem_stock}")
	assert rem_stock == 4.0, f"Expected 4 remaining pending stock, got {rem_stock}"

	# Check variant items stock
	v_lines = alloc_res["variants"]
	for vl in v_lines:
		v_code = vl["item_code"]
		v_stock = flt(frappe.db.get_value("Bin", {"item_code": v_code, "warehouse": warehouse}, "actual_qty") or 0.0)
		assert v_stock >= 3.0, f"Variant {v_code} stock should be at least 3, got {v_stock}"

		# Check POS lookup now SUCCEEDS for variant
		pos_v = lookup_item(barcode=v_code)
		assert pos_v.get("success") is True, f"POS lookup failed for allocated variant {v_code}: {pos_v}"
		assert pos_v["data"]["selling_price"] == 1250.0, f"Expected 1250 selling price, got {pos_v['data']['selling_price']}"
		print(f"Variant {v_code} successfully verified at POS: Price {pos_v['data']['selling_price']}, Stock {pos_v['data']['stock_available']}")

	# -------------------------------------------------------------
	# Test 5: allocate_pending_product (Complete remaining: 4 units)
	# -------------------------------------------------------------
	print("\n--- Test 5: allocate_pending_product (Complete remaining 4 units) ---")
	alloc_payload2 = {
		"pending_item_code": pnd_code,
		"template_name": "Cotton Lawn 3-Piece Floral",
		"allocations": [
			{
				"size": "Extra Large",
				"colour": "Blue",
				"quality": "Premium",
				"qty": 4,
				"selling_price": 1350.0,
				"buying_price": 750.0,
			}
		],
	}
	alloc_res2 = allocate_pending_product(**alloc_payload2)
	assert alloc_res2.get("success") is True, f"Failed second allocate_pending_product: {alloc_res2}"
	assert alloc_res2["remaining_pending_stock"] == 0.0, f"Expected 0 remaining stock, got {alloc_res2['remaining_pending_stock']}"

	# Pending item should now be marked disabled = 1
	pnd_disabled = frappe.db.get_value("Item", pnd_code, "disabled")
	assert pnd_disabled == 1, f"Expected pending item {pnd_code} to be disabled, got {pnd_disabled}"
	print(f"Pending item {pnd_code} stock is now 0 and disabled = 1 verified.")

	# -------------------------------------------------------------
	# Test 6: create_purchase_intake for Concrete Items
	# -------------------------------------------------------------
	print("\n--- Test 6: create_purchase_intake (Concrete Items) ---")
	# First get or create an item
	test_item_code = "FER-TEST-JEANS-01"
	if not frappe.db.exists("Item Group", "Pant"):
		ig = frappe.new_doc("Item Group")
		ig.item_group_name = "Pant"
		ig.parent_item_group = "All Item Groups"
		ig.insert(ignore_permissions=True)

	if not frappe.db.exists("Item", test_item_code):
		it_doc = frappe.new_doc("Item")
		it_doc.item_code = test_item_code
		it_doc.item_name = "Ladies Slim Fit Jeans"
		it_doc.item_group = "Pant"
		it_doc.stock_uom = "Nos"
		it_doc.is_stock_item = 1
		it_doc.is_sales_item = 1
		it_doc.insert(ignore_permissions=True)

	initial_stock = flt(frappe.db.get_value("Bin", {"item_code": test_item_code, "warehouse": warehouse}, "actual_qty") or 0.0)

	intake_concrete = {
		"supplier": "Bismillah Fashion (Islampur)",
		"bill_no": "MEMO-TEST-9902",
		"items": [
			{
				"item_code": test_item_code,
				"qty": 5,
				"rate": 500.0,
			}
		],
		"payment_status": "Paid",
		"mode_of_payment": "Cash",
	}
	concrete_res = create_purchase_intake(**intake_concrete)
	assert concrete_res.get("success") is True, f"Failed concrete intake: {concrete_res}"
	concrete_inv_id = concrete_res["invoice_id"]
	new_stock = flt(frappe.db.get_value("Bin", {"item_code": test_item_code, "warehouse": warehouse}, "actual_qty") or 0.0)
	assert new_stock == initial_stock + 5.0, f"Expected stock {initial_stock + 5.0}, found {new_stock}"
	print(f"Created Concrete Purchase Invoice: {concrete_inv_id}, Item stock increased to {new_stock}")

	# -------------------------------------------------------------
	# Test 7: get_eligible_purchase_return_items
	# -------------------------------------------------------------
	print("\n--- Test 7: get_eligible_purchase_return_items ---")
	elig_res = get_eligible_purchase_return_items(invoice_id=concrete_inv_id)
	assert elig_res.get("success") is True, f"Failed get_eligible_purchase_return_items: {elig_res}"
	elig_items = elig_res["items"]
	assert len(elig_items) == 1, f"Expected 1 item, got {len(elig_items)}"
	item_elig = elig_items[0]
	assert item_elig["original_qty"] == 5.0, f"Expected original_qty 5.0, got {item_elig['original_qty']}"
	assert item_elig["max_returnable_qty"] == 5.0, f"Expected max_returnable_qty 5.0, got {item_elig['max_returnable_qty']}"
	print(f"Eligible return item verified: {item_elig['item_code']}, max returnable: {item_elig['max_returnable_qty']}")

	# -------------------------------------------------------------
	# Test 8: Partial Return (2 units)
	# -------------------------------------------------------------
	print("\n--- Test 8: Partial Return (2 units) ---")
	ret_res = create_purchase_return(
		invoice_id=concrete_inv_id,
		items=[{"purchase_invoice_item": item_elig["purchase_invoice_item"], "qty": 2}],
		remarks="Returned 2 defective pants",
	)
	assert ret_res.get("success") is True, f"Failed create_purchase_return: {ret_res}"
	ret_inv_id = ret_res["return_invoice_id"]
	print(f"Created Return Invoice: {ret_inv_id}")

	stock_after_ret = flt(frappe.db.get_value("Bin", {"item_code": test_item_code, "warehouse": warehouse}, "actual_qty") or 0.0)
	assert stock_after_ret == new_stock - 2.0, f"Expected stock {new_stock - 2.0}, found {stock_after_ret}"
	print(f"Verified stock reduced to {stock_after_ret}")

	# Check updated eligibility: should now be 3
	elig_res2 = get_eligible_purchase_return_items(invoice_id=concrete_inv_id)
	assert elig_res2["items"][0]["remaining_invoice_qty"] == 3.0, f"Expected remaining 3.0, got {elig_res2['items'][0]['remaining_invoice_qty']}"
	print("Verified remaining invoice returnable qty is now 3.")

	# Attempting to return 4 units (more than 3 remaining) MUST FAIL
	ret_fail = create_purchase_return(
		invoice_id=concrete_inv_id,
		items=[{"purchase_invoice_item": item_elig["purchase_invoice_item"], "qty": 4}],
	)
	assert ret_fail.get("success") is False, "Expected return of 4 units to fail, but it succeeded!"
	print(f"Correctly rejected over-return attempt: {ret_fail.get('error')}")

	# -------------------------------------------------------------
	# Test 9: Supplier Exchange
	# -------------------------------------------------------------
	print("\n--- Test 9: Supplier Exchange ---")
	# Create a replacement item
	rep_item_code = "FER-TEST-SKIRT-01"
	if not frappe.db.exists("Item Group", "Skirt"):
		ig2 = frappe.new_doc("Item Group")
		ig2.item_group_name = "Skirt"
		ig2.parent_item_group = "All Item Groups"
		ig2.insert(ignore_permissions=True)

	if not frappe.db.exists("Item", rep_item_code):
		it_doc2 = frappe.new_doc("Item")
		it_doc2.item_code = rep_item_code
		it_doc2.item_name = "Cotton Flared Skirt"
		it_doc2.item_group = "Skirt"
		it_doc2.stock_uom = "Nos"
		it_doc2.is_stock_item = 1
		it_doc2.is_sales_item = 1
		it_doc2.insert(ignore_permissions=True)

	# Exchange 1 pant (rate 500) for 2 skirts (rate 350, total 700)
	# Net difference: 700 - 500 = 200 BDT payable
	ex_payload = {
		"return_invoice_id": concrete_inv_id,
		"returned_items": [{"purchase_invoice_item": item_elig["purchase_invoice_item"], "qty": 1}],
		"replacement_items": [{"item_code": rep_item_code, "qty": 2, "rate": 350.0}],
		"settlement_mode": "Cash",
		"remarks": "Exchange 1 pant for 2 skirts",
	}
	ex_res = create_purchase_exchange(**ex_payload)
	assert ex_res.get("success") is True, f"Failed create_purchase_exchange: {ex_res}"
	print(f"Exchange Return Invoice: {ex_res['return_invoice_id']}")
	print(f"Exchange Replacement Invoice: {ex_res['replacement_invoice_id']}")
	print(f"Returned Value: {ex_res['returned_value']}, Replacement Value: {ex_res['replacement_value']}, Net Diff: {ex_res['net_difference']}")

	assert ex_res["returned_value"] == 500.0, f"Expected 500 returned value, got {ex_res['returned_value']}"
	assert ex_res["replacement_value"] == 700.0, f"Expected 700 replacement value, got {ex_res['replacement_value']}"
	assert ex_res["net_difference"] == 200.0, f"Expected 200 net difference, got {ex_res['net_difference']}"
	assert ex_res["payable_by_shop"] == 200.0, f"Expected 200 payable, got {ex_res['payable_by_shop']}"

	# Check replacement stock
	rep_stock = flt(frappe.db.get_value("Bin", {"item_code": rep_item_code, "warehouse": warehouse}, "actual_qty") or 0.0)
	assert rep_stock >= 2.0, f"Expected at least 2 in stock for replacement item, got {rep_stock}"
	print(f"Replacement item {rep_item_code} stock verified: {rep_stock}")

	print("\n" + "=" * 60)
	print("ALL 9 PURCHASING & INTAKE LIFECYCLE TESTS PASSED PERFECTLY!")
	print("=" * 60)


class TestItemByName(unittest.TestCase):
	def test_typed_name_finds_one_product_and_explains_the_rest(self):
		from collections import Counter

		from tillpost.api.purchases import _item_by_name

		self.assertEqual(_item_by_name("No product is called this zz9"), "No product is called this zz9")
		self.assertEqual(_item_by_name(""), "")
		items = frappe.get_all("Item", filters={"has_variants": 0, "disabled": 0}, fields=["name", "item_name"])
		count = Counter(i.item_name for i in items)
		single = next((i for i in items if count[i.item_name] == 1 and not frappe.get_all("Item", filters={"item_name": i.item_name, "has_variants": 1})), None)
		if single:
			self.assertEqual(_item_by_name(single.item_name.upper()), single.name)
		template = frappe.get_all("Item", filters={"has_variants": 1, "disabled": 0}, pluck="item_name", limit=1)
		if template and frappe.db.exists("Item", {"variant_of": ["is", "set"]}):
			with self.assertRaises(frappe.ValidationError):
				_item_by_name(template[0])

	def test_paid_in_full_with_paisa_is_not_rounded(self):
		from tillpost.api.purchases import create_purchase_intake

		frappe.set_user("Administrator")
		frappe.db.savepoint("paisa")
		try:
			r = create_purchase_intake(
				supplier="Test Rounding Supplier", bill_no="",
				items=[{"item_name": "Rounding test", "category": "Kameez", "qty": 1, "rate": 1000.4, "is_pending": True}],
				payment_status="Paid", submit=1,
			)
			self.assertTrue(r.get("success"), r.get("error"))
			self.assertEqual((r["grand_total"], r["paid_amount"], r["outstanding_amount"]), (1000.4, 1000.4, 0.0))
		finally:
			frappe.db.rollback(save_point="paisa")

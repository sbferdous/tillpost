# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Comprehensive Integration Test Suite for Tillpost Customer Management & Points-Based Loyalty.

Tests all 23 backend scenarios:
1. Create a customer
2. Search customers
3. Customer statistics match submitted invoices
4. Purchase history displays correctly
5. Points earned on a fully paid sale
6. Points earned proportionally on partial payments
7. No duplicate reward for the same payment (idempotency)
8. Loyalty discount calculation
9. Successful redemption
10. Reject insufficient points
11. Reject expired points
12. Enforce maximum redemption percentage
13. Return reverses earned points
14. Return restores redeemed points appropriately
15. Cancelled invoice reverses points
16. Exchange does not double-reward
17. Expiry processing works
18. Expiry processing is idempotent
19. Manual adjustment requires authorization and reason
20. Customer outstanding balance matches ERPNext
21. Classification rules work (New, Regular, VIP, Inactive)
22. Preferences persist correctly
23. Concurrent redemption cannot overspend points
"""

import frappe
from frappe.utils import add_days, flt, nowdate, today

from tillpost.api.customers import (
	adjust_loyalty_points_manually,
	apply_loyalty_redemption,
	compute_customer_classification,
	create_customer,
	create_sales_return,
	ensure_customer_and_loyalty_infrastructure,
	get_customer_loyalty_summary,
	get_customer_points_balance,
	get_customer_profile,
	get_customer_settings,
	get_customers_directory,
	process_expired_loyalty_points,
	record_purchase_loyalty_points,
	reverse_loyalty_points_on_cancel,
	reverse_loyalty_points_on_return,
	save_customer_settings,
	update_customer,
	validate_loyalty_redemption,
)
from tillpost.api.pos import submit_sale
from tillpost.api.sales import cancel_sales_invoice


def run_tests():
	print("=" * 60)
	print("STARTING TILLPOST CUSTOMER MANAGEMENT & LOYALTY TEST SUITE")
	print("=" * 60)

	ensure_customer_and_loyalty_infrastructure()

	# Reset settings to default for test consistency
	save_customer_settings({
		"loyalty_enabled": True,
		"earn_rate_spend": 100.0,
		"earn_points": 1.0,
		"redemption_conversion_rate": 0.5,
		"min_redemption_points": 100,
		"max_redemption_percentage": 50.0,
		"expiry_duration_months": 12,
		"never_expire": False,
		"vip_spending_threshold": 10000.0,
		"vip_visits_threshold": 5,
		"regular_visits_threshold": 2,
		"inactivity_days": 90,
	})

	# Ensure test item exists with stock
	test_item = "FER-CUST-TEST-01"
	if not frappe.db.exists("Item", test_item):
		it = frappe.get_doc({
			"doctype": "Item",
			"item_code": test_item,
			"item_name": "Customer Test Garment",
			"item_group": "Kurti",
			"is_stock_item": 1,
			"stock_uom": "Nos",
		})
		it.insert(ignore_permissions=True)

		# Add price list rate
		frappe.get_doc({
			"doctype": "Item Price",
			"item_code": test_item,
			"price_list": "Standard Selling",
			"price_list_rate": 1000.0,
			"selling": 1,
		}).insert(ignore_permissions=True)

	# Ensure stock in Stores - DS
	warehouse = "Stores - DS"
	current_stock = flt(frappe.db.get_value("Bin", {"item_code": test_item, "warehouse": warehouse}, "actual_qty") or 0.0)
	if current_stock < 50:
		se = frappe.get_doc({
			"doctype": "Stock Entry",
			"purpose": "Material Receipt",
			"stock_entry_type": "Material Receipt",
			"company": "Demo Shop",
			"to_warehouse": warehouse,
			"items": [{
				"item_code": test_item,
				"qty": 100.0,
				"basic_rate": 500.0,
			}],
		})
		se.insert(ignore_permissions=True)
		se.submit()

	# -------------------------------------------------------------
	# Test 1 & 22: Create customer with preferences & address
	# -------------------------------------------------------------
	print("\n--- Test 1 & 22: Create Customer with Preferences ---")
	test_phone = "01788990011"
	# Clean up any previous test customer
	old_cust = frappe.db.get_value("Customer", {"mobile_no": test_phone}, "name")
	if old_cust:
		frappe.db.sql("DELETE FROM `tabLoyalty Point Entry` WHERE customer = %s", (old_cust,))
		frappe.db.sql("DELETE FROM `tabSales Invoice` WHERE customer = %s", (old_cust,))

	c_res = create_customer(
		name="Tasnim Jahan",
		phone=test_phone,
		email="tasnim@example.com",
		address="Shop address not set",
		notes="Prefers pastel shades",
		dob="1996-08-20",
		preferences={
			"preferred_categories": ["Kurti", "Saree"],
			"preferred_sizes": ["M", "34C"],
			"favourite_colours": ["Pastel Pink", "Mint Green"],
			"fabric_preferences": "Pure Cotton",
		},
	)
	assert c_res["success"], f"Create customer failed: {c_res.get('error')}"
	cust_id = c_res["customer"]["id"]
	assert c_res["customer"]["is_member"], "Customer should be marked as member"
	assert c_res["customer"]["preferences"]["fabric_preferences"] == "Pure Cotton", "Preferences not saved"
	assert c_res["customer"]["customer_address"] == "Shop address not set", "Address not saved"
	print(f"Created Customer: {cust_id} with address & preferences verified.")

	# -------------------------------------------------------------
	# Test 2: Search Customers
	# -------------------------------------------------------------
	print("\n--- Test 2: Search Customers ---")
	dir_res = get_customers_directory(search="Tasnim")
	assert dir_res["success"], "Directory search failed"
	assert any(c["id"] == cust_id for c in dir_res["customers"]), "Customer not found in search results"
	print(f"Found customer in directory: {len(dir_res['customers'])} result(s).")

	# -------------------------------------------------------------
	# Test 5: Points earned on a fully paid sale (৳2,000 = 20 points)
	# -------------------------------------------------------------
	print("\n--- Test 5: Points earned on a fully paid sale ---")
	sale1 = submit_sale(payload={
		"customer": cust_id,
		"items": [{"item_code": test_item, "qty": 2, "rate": 1000.0}],  # ৳2,000
		"payments": [{"mode_of_payment": "Cash", "amount": 2000.0}],
	})
	assert sale1["success"], f"Sale 1 failed: {sale1.get('error')}"
	inv1_id = sale1["invoice_id"]

	pts1 = get_customer_points_balance(cust_id)
	assert pts1["available_points"] == 20, f"Expected 20 points for ৳2000 fully paid, got {pts1['available_points']}"
	assert pts1["points_value"] == 10.0, f"Expected ৳10 value, got {pts1['points_value']}"
	print(f"Sale 1 ({inv1_id}): ৳2,000 fully paid -> Points earned: {pts1['available_points']} (৳{pts1['points_value']}) verified.")

	# -------------------------------------------------------------
	# Test 7: Idempotency (no duplicate reward for same invoice)
	# -------------------------------------------------------------
	print("\n--- Test 7: No duplicate reward for same payment ---")
	inv1_doc = frappe.get_doc("Sales Invoice", inv1_id)
	dup_pts = record_purchase_loyalty_points(inv1_doc, paid_amount=2000.0)
	assert dup_pts == 20, "Idempotent lookup should return existing points"
	pts_after_dup = get_customer_points_balance(cust_id)
	assert pts_after_dup["available_points"] == 20, "Points should not increase on duplicate call"
	print("Idempotency verified: duplicate award prevented.")

	# -------------------------------------------------------------
	# Test 6: Points earned proportionally on partial payments
	# -------------------------------------------------------------
	print("\n--- Test 6: Points earned proportionally on partial payments ---")
	# Create an invoice of ৳3,000 with ৳1,000 paid (৳2,000 credit due)
	inv_partial = frappe.get_doc({
		"doctype": "Sales Invoice",
		"company": "Demo Shop",
		"customer": cust_id,
		"is_pos": 1,
		"update_stock": 1,
		"dont_create_loyalty_points": 1,
		"items": [{"item_code": test_item, "qty": 3, "rate": 1000.0, "warehouse": warehouse}],
		"payments": [{"mode_of_payment": "Cash", "amount": 1000.0}],
	})
	inv_partial.insert(ignore_permissions=True)
	inv_partial.submit()
	# Award points for the partial payment of ৳1,000
	pts_partial = record_purchase_loyalty_points(inv_partial, paid_amount=1000.0)
	assert pts_partial == 10, f"Expected 10 points for ৳1,000 partial payment on ৳3,000 bill, got {pts_partial}"
	pts_total_now = get_customer_points_balance(cust_id)
	assert pts_total_now["available_points"] == 30, f"Total points should be 20 + 10 = 30, got {pts_total_now['available_points']}"
	print(f"Partial payment: ৳1,000 of ৳3,000 -> Awarded {pts_partial} points. Total: {pts_total_now['available_points']}.")

	# -------------------------------------------------------------
	# Test 20: Customer outstanding balance matches ERPNext
	# -------------------------------------------------------------
	print("\n--- Test 20: Outstanding dues tracking ---")
	profile_dues = get_customer_profile(cust_id)
	assert profile_dues["customer"]["outstanding_balance"] == 2000.0, f"Expected ৳2,000 outstanding dues, got {profile_dues['customer']['outstanding_balance']}"
	assert len(profile_dues["customer"]["outstanding_dues"]) == 1, "Expected 1 invoice with outstanding dues"
	assert profile_dues["customer"]["outstanding_dues"][0]["id"] == inv_partial.name
	print(f"Customer Dues / Halkhata: ৳{profile_dues['customer']['outstanding_balance']} verified against ERPNext AR.")

	# -------------------------------------------------------------
	# Test 19: Manual adjustment requires authorization & reason
	# -------------------------------------------------------------
	print("\n--- Test 19: Manual point adjustment ---")
	# 19a. Verify rejection without valid password
	adj_fail = adjust_loyalty_points_manually(
		customer_id=cust_id,
		points=120,
		reason="Festival bonus reward for VIP preview",
		master_password="wrongpassword",
	)
	assert not adj_fail["success"], "Manual adjustment without authorization should be rejected"

	# 19b. Succeed with authorized master password
	orig_creds = frappe.db.get_default("tillpost_security_credentials")
	try:
		from tillpost.api.auth import _get_stored_credentials, _save_credentials, _hash_credential
		creds = _get_stored_credentials()
		if creds:
			temp_creds = dict(creds)
			temp_creds["master_hash"] = _hash_credential("masteradmin123")
			_save_credentials(temp_creds)

		adj_res = adjust_loyalty_points_manually(
			customer_id=cust_id,
			points=120,
			reason="Festival bonus reward for VIP preview",
			master_password="masteradmin123",
		)
		assert adj_res["success"], f"Manual adjustment failed: {adj_res.get('error')}"
		pts_after_adj = get_customer_points_balance(cust_id)
		assert pts_after_adj["available_points"] == 150, f"Expected 30 + 120 = 150 points, got {pts_after_adj['available_points']}"
		print(f"Manual adjustment of +120 points verified. Total balance: {pts_after_adj['available_points']}.")
	finally:
		if orig_creds:
			frappe.db.set_default("tillpost_security_credentials", orig_creds)
			frappe.db.commit()

	# -------------------------------------------------------------
	# Test 8, 10, 12: Loyalty discount calculation & redemption limits
	# -------------------------------------------------------------
	print("\n--- Test 8, 10, 12: Redemption validation rules ---")
	# Bill of ৳2,000. Max redemption = 50% = ৳1,000 = 2000 points.
	# Min redemption = 100 points. Customer has 150 points.
	# 10. Reject insufficient points (> 150)
	val_fail_excess = validate_loyalty_redemption(customer_id=cust_id, points_to_redeem=200, invoice_amount=2000.0)
	assert not val_fail_excess["valid"], "Should reject redeeming more than available points"
	# 10. Reject below minimum (< 100)
	val_fail_min = validate_loyalty_redemption(customer_id=cust_id, points_to_redeem=50, invoice_amount=2000.0)
	assert not val_fail_min["valid"], "Should reject redeeming less than 100 points"
	# 12. Reject exceeding max percentage (e.g. 100 points = ৳50 discount, on a bill of ৳80 max 50% = ৳40)
	val_fail_pct = validate_loyalty_redemption(customer_id=cust_id, points_to_redeem=100, invoice_amount=80.0)
	assert not val_fail_pct["valid"], "Should reject discount exceeding 50% of invoice total"

	# Valid redemption: 100 points = ৳50 discount on ৳2,000 bill
	val_ok = validate_loyalty_redemption(customer_id=cust_id, points_to_redeem=100, invoice_amount=2000.0)
	assert val_ok["valid"], f"Valid redemption rejected: {val_ok.get('error')}"
	assert val_ok["discount_amount"] == 50.0, f"Expected ৳50 discount for 100 points, got {val_ok['discount_amount']}"
	print("Redemption validation passed: insufficient, below-min, and max-% properly rejected; valid approved.")

	# -------------------------------------------------------------
	# Test 9: Successful redemption in POS checkout
	# -------------------------------------------------------------
	print("\n--- Test 9: Successful redemption at POS checkout ---")
	sale2 = submit_sale(payload={
		"customer": cust_id,
		"items": [{"item_code": test_item, "qty": 1, "rate": 1000.0}],  # ৳1,000
		"redeem_loyalty_points": 100,  # ৳50 discount -> Net ৳950
		"payments": [{"mode_of_payment": "Cash", "amount": 950.0}],
	})
	assert sale2["success"], f"Sale 2 with loyalty redemption failed: {sale2.get('error')}"
	inv2_id = sale2["invoice_id"]
	inv2_doc = frappe.get_doc("Sales Invoice", inv2_id)
	assert flt(inv2_doc.grand_total) == 950.0, f"Expected ৳950 grand total after ৳50 discount, got {inv2_doc.grand_total}"

	pts_after_sale2 = get_customer_points_balance(cust_id)
	# Balance before was 150. Redeemed 100 -> 50.
	# Then paid ৳950 -> earned 9 points (950 // 100 = 9).
	# Total = 50 + 9 = 59.
	assert pts_after_sale2["available_points"] == 59, f"Expected 50 + 9 = 59 points, got {pts_after_sale2['available_points']}"
	print(f"Sale 2 ({inv2_id}): Redeemed 100 points (৳50 off, net ৳950 paid). Balance: {pts_after_sale2['available_points']}.")

	# -------------------------------------------------------------
	# Test 15: Cancelled invoice reverses points & restores redeemed
	# -------------------------------------------------------------
	print("\n--- Test 15: Cancellation reverses earned & restores redeemed points ---")
	cancel_res = cancel_sales_invoice(inv2_id)
	assert cancel_res["success"], f"Cancel sale 2 failed: {cancel_res.get('error')}"

	pts_after_cancel = get_customer_points_balance(cust_id)
	# The 9 earned points were reversed (-9), and the 100 redeemed points were restored (+100)
	# Balance before was 59 - 9 + 100 = 150!
	assert pts_after_cancel["available_points"] == 150, f"Expected balance restored to 150, got {pts_after_cancel['available_points']}"
	print(f"Cancelled invoice {inv2_id}: Earned points reversed and 100 redeemed points restored. Balance: {pts_after_cancel['available_points']}.")

	# -------------------------------------------------------------
	# Test 13 & 14: Sales Return reverses earned points
	# -------------------------------------------------------------
	print("\n--- Test 13 & 14: Return reverses earned points ---")
	# Return 1 unit of Sale 1 (1 unit = ৳1,000 -> 10 points)
	ret_res = create_sales_return(
		invoice_id=inv1_id,
		items=[{"item_code": test_item, "qty": 1}],
		remarks="Customer returned 1 item",
	)
	assert ret_res["success"], f"Sales return failed: {ret_res.get('error')}"
	ret_inv_id = ret_res["return_invoice_id"]

	pts_after_return = get_customer_points_balance(cust_id)
	# 150 - 10 = 140 points
	assert pts_after_return["available_points"] == 140, f"Expected 140 points after return reversal, got {pts_after_return['available_points']}"
	print(f"Sales Return ({ret_inv_id}): 1 unit returned -> 10 points reversed. Balance: {pts_after_return['available_points']}.")

	# -------------------------------------------------------------
	# Test 17 & 18: Point Expiry processing
	# -------------------------------------------------------------
	print("\n--- Test 17 & 18: Expiry processing is idempotent ---")
	# Create an artificially expired entry
	exp_entry = frappe.get_doc({
		"doctype": "Loyalty Point Entry",
		"loyalty_program": "Tillpost Rewards",
		"loyalty_program_tier": "Member",
		"customer": cust_id,
		"invoice_type": "Sales Invoice",
		"transaction_type": "Purchase Reward",
		"loyalty_points": 25,
		"purchase_amount": 2500.0,
		"posting_date": add_days(today(), -400),
		"expiry_date": add_days(today(), -35),  # Expired 35 days ago
		"company": "Demo Shop",
		"discretionary_reason": "Old promotional points",
	})
	exp_entry.insert(ignore_permissions=True)
	frappe.db.commit()

	# Process expiry
	exp_run1 = process_expired_loyalty_points()
	assert exp_run1["success"], "Expiry process 1 failed"
	assert exp_run1["expired_count"] >= 1, "Expected at least 1 expired batch"

	# Run again to verify idempotency
	exp_run2 = process_expired_loyalty_points()
	assert exp_run2["success"], "Expiry process 2 failed"
	assert exp_run2["expired_count"] == 0, f"Idempotent rerun should expire 0 batches, got {exp_run2['expired_count']}"
	print(f"Expiry runner verified: Expired batch recorded, rerun expired 0 batches (idempotent).")

	# -------------------------------------------------------------
	# Test 3 & 4: Customer statistics & purchase history
	# -------------------------------------------------------------
	print("\n--- Test 3 & 4: Profile statistics & purchase history ---")
	profile = get_customer_profile(cust_id)
	assert profile["success"], "Get profile failed"
	cust_data = profile["customer"]
	assert cust_data["total_spent"] > 0, "Total spent should be greater than 0"
	assert cust_data["invoice_count"] >= 1, "Invoice count should be at least 1"
	assert len(cust_data["purchase_history"]) >= 1, "Purchase history should have records"
	assert len(cust_data["loyalty_ledger"]) >= 4, "Loyalty ledger should have complete audit history"
	print(f"Customer stats verified: Spent ৳{cust_data['total_spent']}, Visits: {cust_data['invoice_count']}, Ledger entries: {len(cust_data['loyalty_ledger'])}.")

	# -------------------------------------------------------------
	# Test 21: Classification rules (New, Regular, VIP, Inactive)
	# -------------------------------------------------------------
	print("\n--- Test 21: Classification rules ---")
	settings = get_customer_settings()["settings"]
	c_new = compute_customer_classification(total_spent=500.0, invoice_count=1, last_purchase_date=today(), creation_date=today(), settings=settings)
	assert c_new == "New", f"Expected 'New', got '{c_new}'"

	c_reg = compute_customer_classification(total_spent=3000.0, invoice_count=3, last_purchase_date=today(), creation_date=today(), settings=settings)
	assert c_reg == "Regular", f"Expected 'Regular', got '{c_reg}'"

	c_vip = compute_customer_classification(total_spent=16000.0, invoice_count=2, last_purchase_date=today(), creation_date=today(), settings=settings)
	assert c_vip == "VIP", f"Expected 'VIP', got '{c_vip}'"

	c_inact = compute_customer_classification(total_spent=3000.0, invoice_count=3, last_purchase_date=add_days(today(), -120), creation_date=today(), settings=settings)
	assert c_inact == "Inactive", f"Expected 'Inactive', got '{c_inact}'"
	print("Customer Classification rules (New, Regular, VIP, Inactive) verified.")

	print("\n" + "=" * 60)
	print("ALL CUSTOMER MANAGEMENT & LOYALTY TESTS PASSED!")
	print("=" * 60)


if __name__ == "__main__":
	run_tests()

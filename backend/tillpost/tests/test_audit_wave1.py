# Copyright (c) 2026, Tillpost and contributors
"""Audit wave 1 (17 Nov 2026): money, stock and data-loss fixes."""

import uuid

import frappe
from frappe.tests.utils import FrappeTestCase
from frappe.utils import flt

from tillpost.api import products, studio
from tillpost.api import website as web
from tillpost.api.finance import record_supplier_settlement
from tillpost.api.purchases import create_purchase_intake, create_purchase_return, get_eligible_purchase_return_items


class TestAuditWave1(FrappeTestCase):
	def test_real_categories_are_never_demo_data(self):
		for grp in ("Saree", "3 Piece"):
			code = frappe.db.get_value("Item", {"item_group": grp}, "name")
			if code:
				self.assertFalse(products.is_verified_demo_item(code), f"{grp} items must not be purged as demo data")

	def test_studio_ids_cannot_leave_the_photo_folder(self):
		r = studio.upload_shot(shot_id="../../public/files/x", item_code="anything")
		self.assertFalse(r["success"])
		self.assertIn("shot_id", r["error"])

	def test_photo_ids_are_website_safe(self):
		code = frappe.db.get_value("Item", {"variant_of": ["is", "not set"]}, "name")
		self.assertRegex(web.photo_stem(code), r"^[a-z0-9-]+$")

	def test_collection_picture_must_be_a_website_picture(self):
		r = web.save_web_collection(payload={"slug": f"t-{frappe.generate_hash(length=5)}", "name_en": "T", "image": "https://evil/x.png"})
		self.assertFalse(r["success"])

	def test_money_call_sent_twice_books_once(self):
		tag = frappe.generate_hash(length=5)
		r = create_purchase_intake(supplier=f"Twice {tag}", bill_no=f"TW-{tag}", items=[
			{"item_name": f"Twice {tag}", "category": "Saree", "is_pending": True, "qty": 2, "rate": 500}], payment_status="Unpaid")
		self.assertTrue(r["success"], r)
		supplier = frappe.db.get_value("Purchase Invoice", r["invoice_id"], "supplier")
		tx = str(uuid.uuid4())
		first = record_supplier_settlement(supplier=supplier, amount=300, client_tx_id=tx)
		again = record_supplier_settlement(supplier=supplier, amount=300, client_tx_id=tx)
		self.assertTrue(first["success"], first)
		self.assertTrue(again.get("duplicate"), again)
		self.assertEqual(frappe.db.get_value("Purchase Invoice", r["invoice_id"], "outstanding_amount"), 700, "paid once")

	def test_return_credit_goes_to_the_suppliers_other_unpaid_memo(self):
		tag = frappe.generate_hash(length=5)
		sup = f"Spill {tag}"
		paid = create_purchase_intake(supplier=sup, bill_no=f"SP1-{tag}", items=[
			{"item_name": f"Spill A {tag}", "category": "Saree", "is_pending": True, "qty": 2, "rate": 500}],
			payment_status="Paid", mode_of_payment="Cash")
		owed = create_purchase_intake(supplier=sup, bill_no=f"SP2-{tag}", items=[
			{"item_name": f"Spill B {tag}", "category": "Saree", "is_pending": True, "qty": 4, "rate": 500}], payment_status="Unpaid")
		self.assertTrue(paid["success"] and owed["success"])
		line = get_eligible_purchase_return_items(invoice_id=paid["invoice_id"])["items"][0]
		ret = create_purchase_return(invoice_id=paid["invoice_id"], items=[{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 1}])
		self.assertTrue(ret["success"], ret)
		self.assertEqual(frappe.db.get_value("Purchase Invoice", owed["invoice_id"], "outstanding_amount"), 1500,
						 "the paid memo had nothing owed, so the 500 credit comes off the other memo")
		self.assertEqual(flt(frappe.db.get_value("Purchase Invoice", ret["return_invoice_id"], "outstanding_amount")), 0)

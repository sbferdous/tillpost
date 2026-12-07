# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

import uuid

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.payments import claim_payment_reference


class TestPaymentClaims(FrappeTestCase):
	def test_one_counter_wins_and_may_retry(self):
		trx = f"QA{uuid.uuid4().hex[:8]}".upper()
		self.assertTrue(claim_payment_reference(trx_id=trx, terminal="shop-pc")["claimed"])
		self.assertTrue(claim_payment_reference(trx_id=trx.lower(), terminal="shop-pc")["claimed"], "same counter retry")
		other = claim_payment_reference(trx_id=trx, terminal="fair-laptop")
		self.assertFalse(other["claimed"])
		self.assertEqual(other["claimed_by"], "shop-pc")

	def test_reference_already_on_a_submitted_sale_is_refused(self):
		used = frappe.db.sql(
			"""select p.reference_no from `tabSales Invoice Payment` p join `tabSales Invoice` s on s.name = p.parent
			where s.docstatus = 1 and ifnull(p.reference_no, '') != '' limit 1"""
		)
		if not used:
			self.skipTest("sandbox has no sale with a payment reference")
		self.assertFalse(claim_payment_reference(trx_id=used[0][0], terminal="any")["claimed"])

	def test_requires_trx_id(self):
		self.assertFalse(claim_payment_reference(trx_id="  ")["success"])

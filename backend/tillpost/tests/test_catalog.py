# Copyright (c) 2026, Tillpost and contributors
"""The phone's offline catalog copy: what it holds, and that a sticker it sells is marked sold."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.catalog import get_catalog_snapshot
from tillpost.api.pos import submit_sale
from tillpost.tests.test_pieces import _memo_product
from tillpost.thermal import label_bytes


class TestCatalogSnapshot(FrappeTestCase):
	def test_snapshot_holds_product_and_unconfirmed_stickers_and_sale_marks_them_sold(self):
		code, _ = _memo_product(2)
		r = label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25", track=1)  # printer never confirms
		self.assertTrue(r["success"], r)
		nos = sorted(frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name"))

		snap = get_catalog_snapshot()
		self.assertTrue(snap["success"])
		item = next(i for i in snap["items"] if i["item_code"] == code)
		self.assertEqual((item["selling_price"], item["buying_price"]), (4500, 2200))
		self.assertTrue(item["supplier_name"] and item["memo_no"], "Products page shows and sorts by supplier offline")
		self.assertEqual(snap["items"][0]["item_code"], code, "newest first")
		self.assertEqual({p["code"] for p in snap["pieces"] if p["item_code"] == code}, set(nos), "Not printed stickers are sellable offline")

		# sold offline from the copy, synced later: the "Not printed" sticker must end Sold, or it sells twice
		sale = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [nos[0]],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"CAT-{nos[0]}"})
		self.assertTrue(sale["success"], sale)
		self.assertEqual(frappe.db.get_value("Tillpost Piece", nos[0], "status"), "Sold")
		self.assertNotIn(nos[0], {p["code"] for p in get_catalog_snapshot()["pieces"]})


class TestSaleChecks(FrappeTestCase):
	def test_two_phones_sell_one_sticker_offline_both_sales_kept_and_listed(self):
		from tillpost.api.pieces import get_sale_checks, resolve_sale_check

		code, _ = _memo_product(2)
		label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25")
		piece = sorted(frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name"))[0]
		sale = lambda tx: submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [piece],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": tx})

		first, second = sale(f"PHONE-A-{piece}"), sale(f"PHONE-B-{piece}")
		self.assertTrue(first["success"] and second["success"], "money taken offline is never refused at sync")
		self.assertTrue(sale(f"PHONE-B-{piece}")["is_duplicate"], "a re-sent sale is not a new problem")

		checks = [c for c in get_sale_checks()["checks"] if c["piece"] == piece]
		self.assertEqual(len(checks), 1, checks)
		c = checks[0]
		self.assertEqual((c["problem"], c["sales_invoice"], c["earlier_invoice"]), ("Sold twice", second["invoice_id"], first["invoice_id"]))
		self.assertEqual(frappe.db.get_value("Tillpost Piece", piece, "sales_invoice"), first["invoice_id"], "the first sale keeps the sticker")

		self.assertFalse(resolve_sale_check(name=c["name"], resolution="  ")["success"], "what was done is required")
		self.assertTrue(resolve_sale_check(name=c["name"], resolution="Second customer got the other piece", by="Owner")["success"])
		self.assertNotIn(c["name"], [x["name"] for x in get_sale_checks()["checks"]])

	def test_unknown_and_other_product_stickers_become_checks(self):
		code, _ = _memo_product(1)
		other, _ = _memo_product(1)
		label_bytes(labels=[{"item_code": other, "qty": 1}], size="38x25")
		other_piece = frappe.get_all("Tillpost Piece", filters={"item_code": other}, pluck="name")[0]
		r = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [other_piece, "2099999999"],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"MIX-{other_piece}"})
		self.assertTrue(r["success"], r)
		probs = set(frappe.get_all("Tillpost Sale Check", filters={"sales_invoice": r["invoice_id"]}, pluck="problem"))
		self.assertEqual(probs, {"Other product", "Unknown sticker"})
		self.assertEqual(frappe.db.get_value("Tillpost Piece", other_piece, "status"), "In stock", "never marks another product's sticker")


class TestSalesListTotals(FrappeTestCase):
	def test_totals_cover_every_matching_sale_cash_net_of_change_and_detail_lists_pieces(self):
		from tillpost.api.sales import get_sales_invoice_detail, get_sales_invoices

		if not frappe.db.exists("Mode of Payment", "bKash"):
			frappe.get_doc({"doctype": "Mode of Payment", "mode_of_payment": "bKash", "type": "Bank"}).insert()
		code, _ = _memo_product(2)
		label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25")
		p1, p2 = sorted(frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name"))
		cash = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [p1],  # 5000 handed, 500 back
			"payments": [{"mode_of_payment": "Cash", "amount": 5000}], "client_tx_id": f"TOT-A-{p1}"})
		split = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [p2],
			"payments": [{"mode_of_payment": "Cash", "amount": 1500}, {"mode_of_payment": "bKash", "amount": 3000}],
			"client_tx_id": f"TOT-B-{p2}"})
		self.assertTrue(cash["success"] and split["success"], (cash, split))
		names = [cash["invoice_id"], split["invoice_id"]]

		before = get_sales_invoices(page_length=1)["totals"]
		r = get_sales_invoices(search="", page_length=1)
		self.assertEqual(len(r["invoices"]), 1, "one row per page asked")
		self.assertEqual(r["totals"]["count"], before["count"], "totals count every match, not the page")
		for n in names:  # each row says how it was paid
			row = next(i for i in get_sales_invoices(search=n, page_length=5)["invoices"] if i["name"] == n)
			self.assertEqual(row["pay"], "Cash" if n == cash["invoice_id"] else "Cash + bKash")
			self.assertEqual(row["qty"], 1)
		mine = get_sales_invoices(search=code, page_length=5)["totals"]  # item code is in no name; use the two by name
		both = [get_sales_invoices(search=n)["totals"] for n in names]
		self.assertEqual(both[0]["by_mode"], {"Cash": 4500}, "cash counted after the 500 change went back")
		self.assertEqual(both[1]["by_mode"], {"bKash": 3000, "Cash": 1500})
		self.assertEqual(mine["count"], 0)
		t = get_sales_invoices(page_length=1)["totals"]  # the sheet's footer must add up, whatever is in the database
		self.assertAlmostEqual(sum(t["by_mode"].values()) + t["outstanding"], t["total"], places=2)

		d = get_sales_invoice_detail(invoice_id=split["invoice_id"])
		self.assertEqual([p["code"] for p in d["pieces"]], [p2])
		self.assertEqual(d["checks"], [])

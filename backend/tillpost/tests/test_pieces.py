# Copyright (c) 2026, Tillpost and contributors
"""Every sticker is one piece: it knows its memo line, it is sold once, a sold one comes back as a return."""

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api.customers import create_sales_return
from tillpost.api.pieces import scan_piece
from tillpost.api.pos import lookup_item, submit_sale
from tillpost.api.products import code128_pattern
from tillpost.api.purchases import allocate_pending_product, create_purchase_exchange, create_purchase_intake, create_purchase_return, get_eligible_purchase_return_items
from tillpost.thermal import label_bytes


class TestPieces(FrappeTestCase):
	def test_piece_from_memo_to_sale_and_back(self):
		tag = frappe.generate_hash(length=4)
		name = f"MESI KHALI JAMDANI ROYAL GRACE {tag}-SL4"
		sup = frappe.get_all("Supplier", limit=1, pluck="name")[0]
		intake = create_purchase_intake(supplier=sup, payment_status="Unpaid", items=[{"item_name": name, "category": "Saree", "qty": 2, "rate": 2200, "is_pending": True}])
		a = allocate_pending_product(pending_item_code=intake["items"][0]["item_code"], template_name=name,
			allocations=[{"size": "Free Size", "colour": "White", "qty": 2, "selling_price": 4500, "buying_price": 2200}])
		code = a["variants"][0]["item_code"]

		self.assertTrue(label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25")["success"])
		pieces = frappe.get_all("Tillpost Piece", filters={"item_code": code}, fields=["piece_no", "tag_code", "purchase_invoice", "memo_line", "supplier", "buy_rate"])
		self.assertEqual(len(pieces), 2, "one piece per sticker")
		p = pieces[0]
		self.assertEqual((p.memo_line, p.supplier, p.buy_rate), (4, sup, 2200))
		self.assertEqual(p.purchase_invoice, intake["invoice_id"])
		self.assertRegex(p.tag_code, r"^FER\d+-SL4-[QXZJKVWY]\d$", "product barcode, memo place, disguised supplier key")

		found = lookup_item(barcode=p.piece_no)
		self.assertTrue(found["success"], found)
		self.assertEqual((found["data"]["item_code"], found["data"]["piece_no"]), (code, p.piece_no))

		sale = submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [p.piece_no],
			"payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"PC-{tag}"})
		self.assertTrue(sale["success"], sale)
		again = lookup_item(barcode=p.piece_no)
		self.assertTrue(again.get("already_sold"), again)
		self.assertEqual((again["piece"]["sales_invoice"], again["piece"]["paid"]), (sale["invoice_id"], 4500))

		back = create_sales_return(invoice_id=sale["invoice_id"], items=[{"item_code": code, "qty": 1}], pieces=[p.piece_no])
		self.assertTrue(back["success"], back)
		info = scan_piece(code=p.piece_no)["piece"]
		self.assertEqual(info["status"], "In stock")
		self.assertIn("sold in", info["history"])
		self.assertIn("customer returned it", info["history"])
		self.assertEqual(info["memo_line"], 4, "the memo line stays with the piece")

		# Supplier return by scanning: the piece goes back on its memo line and is marked so.
		line = get_eligible_purchase_return_items(invoice_id=intake["invoice_id"])["items"][0]
		r = create_purchase_return(invoice_id=intake["invoice_id"], pieces=[p.piece_no],
			items=[{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 1, "pieces": [{"item_code": code, "qty": 1}]}])
		self.assertTrue(r["success"], r)
		self.assertEqual(scan_piece(code=p.piece_no)["piece"]["status"], "Back to supplier")
		self.assertTrue(lookup_item(barcode=p.piece_no).get("piece"), "a piece back with the supplier can't be sold")

		# An older sticker (the product barcode) still finds its memo line.
		old = scan_piece(code=frappe.db.get_value("Item Barcode", {"parent": code}, "barcode"))["piece"]
		self.assertEqual((old["purchase_invoice"], old["memo_line"], old["piece_no"]), (intake["invoice_id"], 4, None))

	def test_piece_barcode_fits_a_38mm_sticker(self):
		modules = sum(int(d) for d in code128_pattern("2000000123"))
		self.assertLessEqual(modules * 2, 264, "2 dots per bar inside the 38 mm design area")

	def test_sticker_name_guess_and_save(self):
		from tillpost.api.pieces import get_sticker_names, guess_tag_name, save_sticker_names
		from tillpost.thermal import tag_name

		self.assertEqual(guess_tag_name("MESI KHALI JAMDANI ROYAL GRACE-SL4 - White - Free Size - Standard"), "Royal Grace")
		self.assertEqual(guess_tag_name("HANDWOVEN SHAWL -SL14"), "Handwoven Shawl")
		tag = frappe.generate_hash(length=4)
		from tillpost.api.listing import create_packet

		p = create_packet(name=f"{tag} HALF SILK JAMDANI CLASSIC ELEGANCE-SL1", item_group="All Item Groups", selling_price=4500, lines=[{"size": "", "colour": "Red", "qty": 1}])
		code = p["packet"]["pieces"][0]["item_code"]
		family = frappe.db.get_value("Item", code, "variant_of") or code
		row = next(r for r in get_sticker_names()["names"] if r["item_code"] == family)
		self.assertEqual(row["tag_name"], "", "not checked yet")
		self.assertEqual(tag_name(frappe.get_doc("Item", code)), "Classic Elegance", "unchecked: the sticker prints the guess")
		self.assertTrue(save_sticker_names(names=[{"item_code": family, "tag_name": "Elegance Silk"}])["success"])
		self.assertEqual(tag_name(frappe.get_doc("Item", code)), "Elegance Silk", "a saved name wins over the guess")
		self.assertTrue(save_sticker_names(names=[{"item_code": family, "tag_name": "Classic Elegance Silk"}])["success"])
		self.assertEqual(tag_name(frappe.get_doc("Item", code)), "Classic Elegance Silk", "the family's name goes on every piece")


def _memo_product(qty: int = 3, price: int = 4500):
	"""A product sorted out of a memo line 'MESI ... ROYAL GRACE-SL4' (the shop's real flow): (code, memo intake)."""
	tag = frappe.generate_hash(length=4)
	name = f"{tag} MESI KHALI JAMDANI ROYAL GRACE-SL4"
	sup = frappe.get_all("Supplier", limit=1, pluck="name")[0]
	intake = create_purchase_intake(supplier=sup, payment_status="Unpaid", items=[{"item_name": name, "category": "Saree", "qty": qty, "rate": 2200, "is_pending": True}])
	a = allocate_pending_product(pending_item_code=intake["items"][0]["item_code"], template_name=name,
		allocations=[{"size": "Free Size", "colour": "White", "qty": qty, "selling_price": price, "buying_price": 2200}])
	return a["variants"][0]["item_code"], intake


class TestPrintJobs(FrappeTestCase):
	def test_job_lifecycle_partial_confirm_reprint_discard(self):
		from tillpost.api.pieces import confirm_print, discard_job, unprinted_jobs
		from tillpost.thermal import reprint_bytes

		code, _ = _memo_product(3)
		r = label_bytes(labels=[{"item_code": code, "qty": 3}], size="38x25", track=1)
		self.assertTrue(r["success"], r)
		job, part = r["job"], r["parts"][0]
		self.assertEqual((r["count"], part["qty"], part["short"]), (3, 3, "Royal Grace"))
		status = lambda: dict(frappe.db.sql("SELECT name, status FROM `tabTillpost Piece` WHERE print_job = %s", job))
		self.assertEqual(set(status().values()), {"Not printed"}, "nothing counts as a sticker until the printer took it")

		nos = part["piece_nos"]
		self.assertEqual(confirm_print(job=job, piece_nos=nos[:2])["not_printed_left"], 1)
		self.assertEqual([s for s in status().values()].count("In stock"), 2)
		jobs = unprinted_jobs()["jobs"]
		self.assertEqual([(j["job"], j["not_printed"], j["total"]) for j in jobs if j["job"] == job], [(job, 1, 3)])

		before = frappe.db.count("Tillpost Piece")
		again = reprint_bytes(job=job)
		self.assertTrue(again["success"], again)
		self.assertEqual(again["parts"][0]["piece_nos"], [nos[2]], "only the sticker that never printed, same number")
		self.assertEqual(frappe.db.count("Tillpost Piece"), before, "a reprint makes no new piece")
		self.assertTrue(confirm_print(job=job)["success"])
		self.assertFalse([j for j in unprinted_jobs()["jobs"] if j["job"] == job])
		self.assertFalse(reprint_bytes(job=job)["success"], "nothing left to reprint")

		two = label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25", track=1)
		self.assertEqual(discard_job(job=two["job"])["discarded"], 2)
		self.assertEqual(frappe.db.count("Tillpost Piece", {"print_job": two["job"]}), 0)
		self.assertEqual(frappe.db.count("Tillpost Piece", {"print_job": job}), 3, "other jobs are untouched")

	def test_scanning_an_unconfirmed_sticker_proves_it_printed(self):
		code, _ = _memo_product(1)
		r = label_bytes(labels=[{"item_code": code, "qty": 1}], size="38x25", track=1)
		no = r["parts"][0]["piece_nos"][0]
		found = lookup_item(barcode=no)
		self.assertTrue(found["success"], found)
		self.assertEqual(frappe.db.get_value("Tillpost Piece", no, "status"), "In stock")
		self.assertIn("found by scan", frappe.db.get_value("Tillpost Piece", no, "history"))

		# the same goes for a scan on the phone's supplier screen (it is in hand, so it came out)
		two = label_bytes(labels=[{"item_code": code, "qty": 1}], size="38x25", track=1)["parts"][0]["piece_nos"][0]
		self.assertEqual(scan_piece(code=two)["piece"]["status"], "In stock")
		self.assertEqual(frappe.db.get_value("Tillpost Piece", two, "status"), "In stock")

	def test_recover_a_batch_made_before_jobs_were_tracked(self):
		from tillpost.api.pieces import print_history, recover_batch

		code, _ = _memo_product(5)
		label_bytes(labels=[{"item_code": code, "qty": 5}], size="38x25")  # old style: all "In stock" at once
		nos = sorted(frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name"))
		self.assertEqual(len(nos), 5)
		submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [nos[4]], "payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"REC-{nos[4]}"})
		# dated ahead at a random time: it is the newest batch (the history shows 15) and other tests' pieces (they persist) can't merge into it
		import random

		def _forget():  # the pieces are committed by the print calls: remove them, or old runs outrank this batch in the history
			frappe.db.sql("DELETE FROM `tabTillpost Piece` WHERE name IN %s", (tuple(nos),))
			frappe.db.commit()

		self.addCleanup(_forget)
		frappe.db.sql("UPDATE `tabTillpost Piece` SET creation = DATE_ADD(NOW(), INTERVAL %s MINUTE) WHERE name IN %s", (random.randint(2000, 90000), tuple(nos)))
		batch = next(b for b in print_history()["batches"] if b["first"] == nos[0])
		self.assertEqual((batch["last"], batch["total"], batch["sold"]), (nos[4], 5, 1))

		r = recover_batch(first=nos[0], last=nos[4], printed=2)
		self.assertEqual((r["flagged"], r["kept"]), (2, 2), "pieces 3 and 4 never came out; 5 is sold and untouched")
		st = {n: frappe.db.get_value("Tillpost Piece", n, "status") for n in nos}
		self.assertEqual([st[n] for n in nos], ["In stock", "In stock", "Not printed", "Not printed", "Sold"])
		self.assertTrue(r["job"])

	def test_candidates_trace_and_memo_products(self):
		from tillpost.api.pieces import get_product_trace, get_sticker_candidates, memo_of, memos_for

		code, intake = _memo_product(3)
		self.assertEqual(memos_for([code])[code], memo_of(code), "the batch lookup follows the same rule as memo_of")
		label_bytes(labels=[{"item_code": code, "qty": 2}], size="38x25")
		row = next(r for r in get_sticker_candidates(memo=intake["invoice_id"])["products"] if r["item_code"] == code)
		self.assertEqual((row["stock"], row["pieces"]["in_stock"], row["to_sticker"]), (3, 2, 1), "3 in stock, 2 stickered, 1 to go")
		self.assertEqual((row["memo"]["memo"], row["memo"]["memo_line"], row["short"], row["details"]), (intake["invoice_id"], 4, "Royal Grace", "Free Size · White · Standard"))
		self.assertTrue(row["memo"]["supplier_name"])
		self.assertEqual(row["family"], frappe.db.get_value("Item", code, "variant_of"), "short names are saved per family")
		self.assertIn(code, [r["item_code"] for r in get_sticker_candidates(filter="needs", search="ROYAL GRACE")["products"]])
		label_bytes(labels=[{"item_code": code, "qty": 1}], size="38x25")
		self.assertNotIn(code, [r["item_code"] for r in get_sticker_candidates(filter="needs", search="ROYAL GRACE")["products"]], "all stickered")

		no = frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name", limit=1)[0]
		submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [no], "payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"TR-{no}"})
		t = get_product_trace(item_code=code)["trace"]
		self.assertEqual((t["sold_qty"], t["pieces"]["sold"], t["memo_no"], t["buying_price"]), (1, 1, intake["invoice_id"], 2200))
		self.assertTrue(t["last_sale"])
		self.assertFalse(get_product_trace(item_code="NOPE")["success"])


class TestSupplierReturnGuards(FrappeTestCase):
	def _line(self, code, intake):
		return get_eligible_purchase_return_items(invoice_id=intake["invoice_id"])["items"][0]

	def test_a_return_only_takes_real_in_stock_pieces_of_that_memo(self):
		code, intake = _memo_product(3)
		other, other_intake = _memo_product(2)
		label_bytes(labels=[{"item_code": code, "qty": 2}, {"item_code": other, "qty": 1}], size="38x25")
		mine = sorted(frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name"))
		theirs = frappe.get_all("Tillpost Piece", filters={"item_code": other}, pluck="name")[0]
		line = self._line(code, intake)
		item = lambda q=1: [{"purchase_invoice_item": line["purchase_invoice_item"], "qty": q, "pieces": [{"item_code": code, "qty": q}]}]
		ret = lambda pieces, q=1: create_purchase_return(invoice_id=intake["invoice_id"], pieces=pieces, items=item(q))

		self.assertIn("came on memo", ret([theirs])["error"], "a piece of another memo")
		self.assertIn("twice", ret([mine[0], mine[0]], 2)["error"])
		self.assertIn("not a piece sticker", ret(["2099999999"])["error"])
		submit_sale(payload={"items": [{"item_code": code, "qty": 1}], "pieces": [mine[1]], "payments": [{"mode_of_payment": "Cash", "amount": 4500}], "client_tx_id": f"G-{mine[1]}"})
		self.assertIn("take it back at the Counter", ret([mine[1]])["error"], "a sold piece")
		self.assertEqual(frappe.db.get_value("Tillpost Piece", mine[0], "status"), "In stock", "every refusal changes nothing")

		ok = ret([mine[0]])
		self.assertTrue(ok["success"], ok)
		self.assertIn("already went back", ret([mine[0]])["error"], "a second tap can't return it twice")

	def test_an_exchange_marks_the_scanned_piece_back(self):
		code, intake = _memo_product(2)
		label_bytes(labels=[{"item_code": code, "qty": 1}], size="38x25")
		no = frappe.get_all("Tillpost Piece", filters={"item_code": code}, pluck="name")[0]
		line = self._line(code, intake)
		r = create_purchase_exchange(return_invoice_id=intake["invoice_id"], pieces=[no], settlement_mode="Credit",
			returned_items=[{"purchase_invoice_item": line["purchase_invoice_item"], "qty": 1, "pieces": [{"item_code": code, "qty": 1}]}],
			replacement_items=[{"item_code": code, "qty": 1, "rate": 2200}])
		self.assertTrue(r["success"], r)
		self.assertEqual(frappe.db.get_value("Tillpost Piece", no, "status"), "Back to supplier")


class TestProductListShowsItsSupplier(FrappeTestCase):
	def test_every_product_row_says_who_gave_it_and_on_which_memo(self):
		from tillpost.api.products import get_products

		code, intake = _memo_product(2)
		row = next(p for p in get_products(search=code, page_length=20)["products"] if p["item_code"] == code)
		self.assertEqual(row["memo_no"], intake["invoice_id"])
		self.assertTrue(row["supplier_name"])
		self.assertEqual(row["supplier_name"], frappe.db.get_value("Supplier", frappe.db.get_value("Purchase Invoice", intake["invoice_id"], "supplier"), "supplier_name"))

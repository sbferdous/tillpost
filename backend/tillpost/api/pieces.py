# Copyright (c) 2026, Tillpost and contributors
"""Every piece has its own sticker (owner, 18 Nov 2026): where it came from (memo, place on the memo, supplier, what it
cost) and where it went (sold in which sale, returned). Stock is still counted per product; a piece only adds the
history, so a scanned sticker can find its exact sale or memo line.

Barcode: the piece number, digits only ("20" + 8 digits), so Code 128-C fits it on a 38 mm sticker. Under it the
sticker prints a code people can read: product barcode, memo place and the supplier's disguised key (FER01312-SL14-Q3).
"""

import re
from typing import Any

import frappe
from frappe.utils import add_days, cint, flt, now_datetime

from tillpost.api.utils import as_admin, parse_payload, respond

PIECE = "Tillpost Piece"
_KEY_LETTERS = "QXZJKVWY"  # not anyone's initials on purpose: the key hides who the supplier is
_SL = re.compile(r"-\s*SL\s*(\d+)", re.IGNORECASE)


BOX_STOCK = 25  # more pieces than this in one product = a box sticker product (rings, bangles), not one sticker per piece


def is_piece_code(code: str | None) -> bool:
	return bool(code) and len(code) == 10 and code.isdigit() and code.startswith("20")


def tag_key(supplier: str | None) -> str:
	"""The supplier's disguised key (Q2, X5, ...), given the first time it's needed. Empty for no supplier."""
	if not supplier or not frappe.db.exists("Supplier", supplier):
		return ""
	key = frappe.db.get_value("Supplier", supplier, "tillpost_tag_key")
	if key:
		return key
	used = set(frappe.get_all("Supplier", filters={"tillpost_tag_key": ["is", "set"]}, pluck="tillpost_tag_key"))
	key = next((f"{c}{d}" for c in _KEY_LETTERS for d in "23456789" if f"{c}{d}" not in used), "")
	frappe.db.set_value("Supplier", supplier, "tillpost_tag_key", key, update_modified=False)
	return key


def memo_of(item_code: str) -> dict[str, Any]:
	"""The latest memo line this product came from: memo, place on it (SL), supplier, what it cost. Empty if none."""
	sources, todo = [item_code], [item_code]
	# Sorted out of a pending memo line (PND-...) or converted from another product (saree -> 1-piece): follow the
	# Repacks back, a few steps at most, to the product that is on a memo.
	for _ in range(4):
		todo = [r[0] for r in frappe.db.sql(
			"""SELECT src.item_code FROM `tabStock Entry Detail` dst
			JOIN `tabStock Entry` se ON se.name = dst.parent AND se.docstatus = 1 AND se.purpose = 'Repack'
			JOIN `tabStock Entry Detail` src ON src.parent = se.name AND IFNULL(src.s_warehouse, '') != ''
			WHERE dst.item_code IN %s AND IFNULL(dst.t_warehouse, '') != '' ORDER BY se.creation DESC""",
			(tuple(todo),),
		) if r[0] not in sources]
		if not todo:
			break
		sources += todo
	row = frappe.db.sql(
		"""SELECT pi.name AS memo, pi.supplier, pi.posting_date, pii.idx, pii.rate, pii.item_name
		FROM `tabPurchase Invoice Item` pii JOIN `tabPurchase Invoice` pi ON pi.name = pii.parent
		WHERE pi.docstatus = 1 AND pi.is_return = 0 AND pii.item_code IN %s
		ORDER BY pi.posting_date DESC, pi.creation DESC LIMIT 1""",
		(tuple(sources),),
		as_dict=True,
	)
	if not row:
		return {}
	r = row[0]
	sl = _SL.search(r.item_name or "") or _SL.search(frappe.db.get_value("Item", item_code, "item_name") or "")
	from tillpost.api.pos import buying_prices

	return {
		"memo": r.memo, "supplier": r.supplier, "memo_date": str(r.posting_date),
		"memo_line": int(sl.group(1)) if sl else int(r.idx),
		"buy_rate": buying_prices([item_code]).get(item_code) or flt(r.rate),
	}


def _tag_code(item_code: str, barcode: str) -> tuple[str, dict[str, Any]]:
	"""The readable code under the barcode (product barcode, memo place, disguised supplier key) and the memo line."""
	m = memo_of(item_code)
	key = tag_key(m.get("supplier"))
	return "-".join(p for p in (barcode, f"SL{m['memo_line']}" if m.get("memo_line") else "", key) if p), m


def preview_piece(item_code: str, barcode: str) -> dict[str, str]:
	"""What the next sticker will look like: a stand-in piece number, the real readable code. Writes nothing."""
	return {"piece_no": "2000000000", "tag_code": _tag_code(item_code, barcode)[0]}


def new_pieces(item_code: str, qty: int, barcode: str, job: str | None = None, size: str | None = None) -> list[dict[str, Any]]:
	"""Make `qty` pieces of a product for freshly made stickers, each with its memo line and printed code.
	With a `job` they start as "Not printed" until the app confirms the printer took them (confirm_print)."""
	tag, m = _tag_code(item_code, barcode)
	out = []
	for _ in range(qty):
		no = "20" + frappe.model.naming.getseries("FPC", 8)
		frappe.get_doc({
			"doctype": PIECE, "piece_no": no, "item_code": item_code, "status": "Not printed" if job else "In stock", "tag_code": tag,
			"supplier": m.get("supplier"), "purchase_invoice": m.get("memo"), "memo_line": m.get("memo_line"),
			"buy_rate": m.get("buy_rate"), "print_job": job, "label_size": size,
			"history": f"{now_datetime():%d %b %Y %H:%M} " + ("sticker made, not printed yet" if job else "sticker printed"),
		}).insert(ignore_permissions=True)
		out.append({"piece_no": no, "tag_code": tag})
	return out


def piece_info(code: str) -> dict[str, Any] | None:
	"""Everything a scanned piece sticker tells: the product, its memo line and, if sold, the sale."""
	if not is_piece_code(code) or not frappe.db.exists(PIECE, code):
		return None
	p = frappe.get_doc(PIECE, code)
	info = {k: p.get(k) for k in ("piece_no", "item_code", "status", "tag_code", "supplier", "purchase_invoice",
		"memo_line", "buy_rate", "sales_invoice", "history")}
	info["sold_on"] = str(p.sold_on or "")
	info["item_name"] = frappe.db.get_value("Item", p.item_code, "item_name")
	if p.supplier:
		info["supplier_name"] = frappe.db.get_value("Supplier", p.supplier, "supplier_name")
	if p.purchase_invoice:
		info["memo_date"] = str(frappe.db.get_value("Purchase Invoice", p.purchase_invoice, "posting_date") or "")
	if p.status == "Sold" and p.sales_invoice:
		si = frappe.db.get_value("Sales Invoice", p.sales_invoice, ["customer_name", "posting_date"], as_dict=True) or {}
		rate = frappe.db.get_value("Sales Invoice Item", {"parent": p.sales_invoice, "item_code": p.item_code}, "net_rate")
		info.update({"customer_name": si.get("customer_name"), "sale_date": str(si.get("posting_date") or ""), "paid": flt(rate)})
	return info


def _log(doc: Any, text: str) -> None:
	doc.history = f"{doc.history or ''}\n{now_datetime():%d %b %Y %H:%M} {text}".strip()


def mark_sold(pieces: list[str], invoice: str, item_codes: set[str]) -> None:
	"""These stickers left in this sale. A sticker that can't leave (already sold - two phones offline -, gone back
	to the supplier, of another product, unknown) never stops the sale: it becomes a Sale Check for a person."""
	for code in pieces or []:
		if not frappe.db.exists(PIECE, code):
			_sale_check("Unknown sticker", code, invoice, details="No sticker with this number exists.")
			continue
		p = frappe.get_doc(PIECE, code)
		if p.status == "Sold" and p.sales_invoice == invoice:
			continue  # the same sale sent again
		if p.item_code not in item_codes:
			_sale_check("Other product", code, invoice, p, details=f"The sticker belongs to {p.item_code}, which is not on this sale.")
		# "Not printed" = the printer never confirmed, but it was scanned at a till, so it existed (as lookup_item does)
		elif p.status in ("In stock", "Not printed"):
			p.status, p.sales_invoice, p.sold_on = "Sold", invoice, now_datetime()
			_log(p, f"sold in {invoice}")
			p.save(ignore_permissions=True)
		elif p.status == "Sold":
			_sale_check("Sold twice", code, invoice, p, earlier=p.sales_invoice,
				details=f"Already sold in {p.sales_invoice}. One of the two customers got a different piece.")
			_log(p, f"sold AGAIN in {invoice}: see Sales to check")
			p.save(ignore_permissions=True)
		else:
			_sale_check("Not on the shelf", code, invoice, p, details=f"The sticker's state was '{p.status}'.")


def _sale_check(problem: str, code: str, invoice: str, p: Any = None, earlier: str | None = None, details: str = "") -> None:
	frappe.get_doc({
		"doctype": "Tillpost Sale Check", "problem": problem, "piece": code, "sales_invoice": invoice,
		"item_code": p.item_code if p else None, "earlier_invoice": earlier, "piece_status": p.status if p else "",
		"details": details, "status": "Open",
	}).insert(ignore_permissions=True)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sale_checks(status: str = "Open", limit: int = 200) -> dict[str, Any]:
	"""The "Sales to check" list, newest first, with product and customer names for the phone."""
	rows = frappe.get_all("Tillpost Sale Check", filters={"status": status} if status else {},
		fields=["name", "problem", "piece", "item_code", "sales_invoice", "earlier_invoice", "piece_status", "details",
			"status", "resolution", "resolved_by", "resolved_on", "creation"],
		order_by="creation desc", limit_page_length=cint(limit) or 200)
	names = {r.item_code for r in rows if r.item_code}
	item_names = dict(frappe.get_all("Item", filters={"name": ["in", list(names) or [""]]}, fields=["name", "item_name"], as_list=True))
	for r in rows:
		r["item_name"] = item_names.get(r.item_code, "")
		for key in ("sales_invoice", "earlier_invoice"):
			if r.get(key):
				si = frappe.db.get_value("Sales Invoice", r[key], ["customer_name", "posting_date", "posting_time", "owner"], as_dict=True) or {}
				r[key + "_info"] = {k: str(v or "") for k, v in si.items()}
		r["creation"] = str(r["creation"])
		r["resolved_on"] = str(r["resolved_on"] or "")
	return {"success": True, "checks": rows, "open_count": frappe.db.count("Tillpost Sale Check", {"status": "Open"})}


@frappe.whitelist(methods=["POST"], allow_guest=True)
def resolve_sale_check(name: str, resolution: str, by: str = "") -> dict[str, Any]:
	"""A person checked it: what was done is required, so the list explains itself later."""
	if not (resolution or "").strip():
		return {"success": False, "error": "Write what was done."}
	if not frappe.db.exists("Tillpost Sale Check", name):
		return {"success": False, "error": "This check no longer exists."}
	frappe.db.set_value("Tillpost Sale Check", name, {"status": "Done", "resolution": resolution.strip(),
		"resolved_by": (by or "").strip(), "resolved_on": now_datetime()})
	return {"success": True}


def mark_returned(pieces: list[str], return_invoice: str) -> None:
	"""A customer brought these pieces back: on the shelf again, history kept."""
	for code in pieces or []:
		if frappe.db.exists(PIECE, code):
			p = frappe.get_doc(PIECE, code)
			p.status, p.sales_invoice, p.sold_on = "In stock", None, None
			_log(p, f"customer returned it ({return_invoice})")
			p.save(ignore_permissions=True)


def mark_back_to_supplier(pieces: list[str], debit_note: str) -> None:
	"""These pieces went back to the supplier on this return memo."""
	for code in pieces or []:
		if frappe.db.exists(PIECE, code):
			p = frappe.get_doc(PIECE, code)
			p.status = "Back to supplier"
			_log(p, f"back to the supplier ({debit_note})")
			p.save(ignore_permissions=True)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def scan_piece(code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""A scanned sticker: the piece with its memo line and sale, for returns and supplier returns."""
	code = str(code or parse_payload(payload=None, kwargs=kwargs).get("code") or "").strip()
	with as_admin():
		info = piece_info(code)
		if info and info["status"] == "Not printed":  # held in hand, so it was printed after all (as at the till)
			found_by_scan(code)
			frappe.db.commit()
			info["status"] = "In stock"
		if not info:  # an older sticker (product barcode, no piece): the product's latest memo line
			item = frappe.db.get_value("Item Barcode", {"barcode": code}, "parent") or (code if frappe.db.exists("Item", code) else None)
			if not item:
				return respond({"success": False, "error": f"No product or piece with the code '{code}'."})
			m = memo_of(item)
			info = {"piece_no": None, "item_code": item, "item_name": frappe.db.get_value("Item", item, "item_name"),
				"status": None, "purchase_invoice": m.get("memo"), "memo_line": m.get("memo_line"), "supplier": m.get("supplier"),
				"memo_date": m.get("memo_date"), "buy_rate": m.get("buy_rate")}
			if m.get("supplier"):
				info["supplier_name"] = frappe.db.get_value("Supplier", m["supplier"], "supplier_name")
	return respond({"success": True, "piece": info})


def guess_tag_name(item_name: str) -> str:
	"""A first guess at the short name: names are '<memo text> <our name>-SL<n>', and our name is usually the last
	two words ("MESI KHALI JAMDANI ROYAL GRACE-SL4" -> "Royal Grace"). Someone checks it once in the list."""
	words = _SL.sub("", (item_name or "").split(" - ")[0]).split()
	return " ".join(words[-2:] if len(words) > 3 else words).title()


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sticker_names(**kwargs: Any) -> dict[str, Any]:
	"""Every product family with its short sticker name (saved, or a guess to check), unchecked ones first."""
	from tillpost.thermal import default_tag_name

	with as_admin():
		rows = frappe.get_all(
			"Item",
			filters=[["disabled", "=", 0], ["name", "not like", "PND-%"], ["variant_of", "in", ["", None]]],
			fields=["name", "item_name", "item_group", "tillpost_tag_name"],
			order_by="creation desc",
		)
	out = [{"item_code": r.name, "item_name": r.item_name, "item_group": r.item_group,
		"tag_name": r.tillpost_tag_name or "", "guess": default_tag_name(r.name, r.item_name)} for r in rows]
	out.sort(key=lambda r: bool(r["tag_name"]))  # the ones still to check on top
	return respond({"success": True, "names": out})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_sticker_names(names: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""names: [{item_code, tag_name}]: the short name printed on that family's stickers."""
	import json

	raw = names if names is not None else parse_payload(payload=None, kwargs=kwargs).get("names") or []
	raw = json.loads(raw) if isinstance(raw, str) else raw
	saved = 0
	with as_admin():
		for r in raw:
			code, name = str(r.get("item_code") or ""), str(r.get("tag_name") or "").strip()[:60]
			if code and name and frappe.db.exists("Item", code):
				frappe.db.set_value("Item", code, "tillpost_tag_name", name, update_modified=False)
				saved += 1
		frappe.db.commit()
	return respond({"success": True, "saved": saved})


# --------------------------------------------------------------------------------------------------------------
# Print jobs: which stickers really came out (owner, 19 Nov: a 60-sticker batch stopped after 20 and nobody knew
# which). Pieces of a tracked job start "Not printed"; the app confirms each product once the printer took it.
# --------------------------------------------------------------------------------------------------------------

def _stamp(text: str) -> str:
	return f"\n{now_datetime():%d %b %Y %H:%M} {text}"


def new_job() -> str:
	return "J" + frappe.generate_hash(length=9).upper()


@frappe.whitelist(methods=["POST"], allow_guest=True)
def confirm_print(job: str | None = None, piece_nos: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""The printer took these stickers: their pieces become "In stock". piece_nos omitted = the whole job."""
	import json

	data = parse_payload(payload=None, kwargs=kwargs)
	job = str(job or data.get("job") or "").strip()
	nos = piece_nos if piece_nos is not None else data.get("piece_nos")
	nos = json.loads(nos) if isinstance(nos, str) else nos
	if not job:
		return respond({"success": False, "error": "job is required."})
	with as_admin():
		filters: dict[str, Any] = {"print_job": job, "status": "Not printed"}
		if nos:
			filters["name"] = ["in", [str(n) for n in nos]]
		names = frappe.get_all(PIECE, filters=filters, pluck="name")
		if names:
			frappe.db.sql(
				"""UPDATE `tabTillpost Piece` SET status = 'In stock', printed_on = %s,
				history = CONCAT(IFNULL(history, ''), %s) WHERE name IN %s""",
				(now_datetime(), _stamp("printed"), tuple(names)),
			)
		frappe.db.commit()
		left = frappe.db.count(PIECE, {"print_job": job, "status": "Not printed"})
	return respond({"success": True, "confirmed": len(names), "not_printed_left": left})


def found_by_scan(piece_no: str) -> None:
	"""A piece nobody confirmed was scanned at the till: it was printed after all."""
	frappe.db.sql(
		"""UPDATE `tabTillpost Piece` SET status = 'In stock', printed_on = %s, history = CONCAT(IFNULL(history, ''), %s)
		WHERE name = %s AND status = 'Not printed'""",
		(now_datetime(), _stamp("found by scan: it was printed"), piece_no),
	)


def _job_rows(extra: dict[str, Any] | None = None) -> list[dict[str, Any]]:
	filters: dict[str, Any] = {"print_job": ["is", "set"], "status": "Not printed"}
	filters.update(extra or {})
	return frappe.get_all(PIECE, filters=filters, fields=["name", "item_code", "print_job", "label_size", "creation"], order_by="creation asc")


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def unprinted_jobs(**kwargs: Any) -> dict[str, Any]:
	"""Jobs that still have stickers nobody confirmed printed, newest first, with the products still to print."""
	with as_admin():
		rows = _job_rows()
		jobs: dict[str, dict[str, Any]] = {}
		for r in rows:
			j = jobs.setdefault(r.print_job, {"job": r.print_job, "size": r.label_size, "created": str(r.creation), "not_printed": 0,
				"total": frappe.db.count(PIECE, {"print_job": r.print_job}), "products": {}})
			j["not_printed"] += 1
			j["products"][r.item_code] = j["products"].get(r.item_code, 0) + 1
		out = []
		for j in sorted(jobs.values(), key=lambda j: j["created"], reverse=True)[:20]:
			j["products"] = [{"item_code": c, "item_name": frappe.db.get_value("Item", c, "item_name"), "count": n} for c, n in j["products"].items()]
			out.append(j)
	return respond({"success": True, "jobs": out})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def discard_job(job: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Give up on a job's stickers that never printed: their piece records are removed (nothing was sold on them)."""
	job = str(job or parse_payload(payload=None, kwargs=kwargs).get("job") or "").strip()
	if not job:
		return respond({"success": False, "error": "job is required."})
	with as_admin():
		n = frappe.db.count(PIECE, {"print_job": job, "status": "Not printed"})
		frappe.db.sql("DELETE FROM `tabTillpost Piece` WHERE print_job = %s AND status = 'Not printed'", job)
		frappe.db.commit()
	return respond({"success": True, "discarded": n})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def print_history(**kwargs: Any) -> dict[str, Any]:
	"""Recent print jobs (newest first): when, size, how many, how many came out; plus older stickers made before jobs
	were tracked, grouped into batches (pieces made within 20 seconds of each other: one print request) so a half-printed one can be fixed."""
	with as_admin():
		rows = frappe.get_all(PIECE, filters={"creation": [">", add_days(now_datetime(), -30)]},
			fields=["name", "item_code", "status", "print_job", "label_size", "creation"], order_by="creation asc", limit=5000)
	jobs: dict[str, dict[str, Any]] = {}
	untracked: list[dict[str, Any]] = []
	last = None
	for r in rows:
		if r.print_job:
			j = jobs.setdefault(r.print_job, {"job": r.print_job, "size": r.label_size, "created": str(r.creation), "total": 0, "not_printed": 0})
			j["total"] += 1
			j["not_printed"] += r.status == "Not printed"
			continue
		if last is None or (r.creation - last).total_seconds() > 20:
			untracked.append({"first": r.name, "last": r.name, "created": str(r.creation), "total": 0, "sold": 0})
		b = untracked[-1]
		b["last"], b["total"], b["sold"] = r.name, b["total"] + 1, b["sold"] + (r.status == "Sold")
		last = r.creation
	return respond({"success": True, "jobs": sorted(jobs.values(), key=lambda j: j["created"], reverse=True)[:30],
		"batches": sorted(untracked, key=lambda b: b["created"], reverse=True)[:15]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def recover_batch(first: str | None = None, last: str | None = None, printed: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""A batch made before jobs were tracked: `printed` stickers came out (in piece-number order); the rest never did.
	Those pieces become "Not printed" in a new job, ready for "Print the rest". Sold pieces are never touched."""
	data = parse_payload(payload=None, kwargs=kwargs)
	first, last = str(first or data.get("first") or ""), str(last or data.get("last") or "")
	n = int(printed if printed is not None else data.get("printed") or 0)
	if not (is_piece_code(first) and is_piece_code(last)) or n < 0:
		return respond({"success": False, "error": "first and last must be piece numbers; printed 0 or more."})
	with as_admin():
		names = frappe.get_all(PIECE, filters={"name": ["between", [first, last]], "print_job": ["is", "not set"]}, pluck="name", order_by="name asc")
		rest = [x for x in names[n:] if frappe.db.get_value(PIECE, x, "status") == "In stock"]
		job = new_job()
		if rest:
			frappe.db.sql(
				"""UPDATE `tabTillpost Piece` SET status = 'Not printed', print_job = %s,
				history = CONCAT(IFNULL(history, ''), %s) WHERE name IN %s""",
				(job, _stamp("never came out of the printer (recovered)"), tuple(rest)),
			)
		frappe.db.commit()
	return respond({"success": True, "job": job if rest else None, "flagged": len(rest), "kept": min(n, len(names))})


# --------------------------------------------------------------------------------------------------------------
# What the sticker studio shows per product: supplier, memo, place on it, cost, stock, stickers made / sold.
# --------------------------------------------------------------------------------------------------------------

def memos_for(item_codes: list[str]) -> dict[str, dict[str, Any]]:
	"""memo_of for many products in a few queries (same rule: the latest submitted memo line of the product itself or
	of the pending line it was sorted out of)."""
	codes = list(dict.fromkeys(c for c in item_codes if c))
	if not codes:
		return {}
	sources = {c: {c} for c in codes}
	for r in frappe.db.sql(
		"""SELECT dst.item_code AS target, src.item_code AS source FROM `tabStock Entry Detail` dst
		JOIN `tabStock Entry` se ON se.name = dst.parent AND se.docstatus = 1 AND se.purpose = 'Repack'
		JOIN `tabStock Entry Detail` src ON src.parent = se.name AND IFNULL(src.s_warehouse, '') != ''
		WHERE dst.item_code IN %s AND IFNULL(dst.t_warehouse, '') != ''""",
		(tuple(codes),), as_dict=True,
	):
		sources[r.target].add(r.source)
	every = tuple({x for v in sources.values() for x in v})
	by_code: dict[str, list[Any]] = {}
	for r in frappe.db.sql(
		"""SELECT pii.item_code, pi.name AS memo, pi.supplier, pi.posting_date, pi.creation, pii.idx, pii.rate, pii.item_name
		FROM `tabPurchase Invoice Item` pii JOIN `tabPurchase Invoice` pi ON pi.name = pii.parent
		WHERE pi.docstatus = 1 AND pi.is_return = 0 AND pii.item_code IN %s""",
		(every,), as_dict=True,
	):
		by_code.setdefault(r.item_code, []).append(r)
	names = {r.name: r.item_name for r in frappe.get_all("Item", filters={"name": ["in", codes]}, fields=["name", "item_name"])}
	from tillpost.api.pos import buying_prices

	costs = buying_prices(codes)
	out: dict[str, dict[str, Any]] = {}
	for c in codes:
		cands = [r for s in sources[c] for r in by_code.get(s, [])]
		if not cands:
			continue
		r = max(cands, key=lambda r: (r.posting_date, r.creation))
		sl = _SL.search(r.item_name or "") or _SL.search(names.get(c) or "")
		out[c] = {"memo": r.memo, "supplier": r.supplier, "memo_date": str(r.posting_date),
			"memo_line": int(sl.group(1)) if sl else int(r.idx), "buy_rate": costs.get(c) or flt(r.rate)}
	return out


def piece_counts(item_codes: list[str]) -> dict[str, dict[str, int]]:
	"""Pieces per product by status: {code: {in_stock, not_printed, sold, back}}."""
	out = {c: {"in_stock": 0, "not_printed": 0, "sold": 0, "back": 0} for c in item_codes}
	if not item_codes:
		return out
	key = {"In stock": "in_stock", "Not printed": "not_printed", "Sold": "sold", "Back to supplier": "back"}
	for r in frappe.db.sql(
		"SELECT item_code, status, COUNT(*) AS n FROM `tabTillpost Piece` WHERE item_code IN %s GROUP BY item_code, status",
		(tuple(item_codes),), as_dict=True,
	):
		out[r.item_code][key.get(r.status, "in_stock")] = int(r.n)
	return out


def _details_of(codes: list[str]) -> dict[str, str]:
	"""'Free Size · White · Standard' per product, from its variant attributes."""
	vals: dict[str, dict[str, str]] = {}
	for r in frappe.get_all("Item Variant Attribute", filters={"parent": ["in", codes]}, fields=["parent", "attribute", "attribute_value"]):
		vals.setdefault(r.parent, {})[r.attribute] = r.attribute_value
	return {c: " · ".join(v for v in (vals.get(c, {}).get("Size"), vals.get(c, {}).get("Colour"), vals.get(c, {}).get("Quality"))
		if v and v.lower() != "no size") for c in codes}


def candidate_rows(codes: list[str]) -> list[dict[str, Any]]:
	"""One row per product for the sticker studio list, in the order given."""
	if not codes:
		return []
	from tillpost.setup.discovery import discover_price_list

	items = {i.name: i for i in frappe.get_all("Item", filters={"name": ["in", codes]},
		fields=["name", "item_name", "item_group", "variant_of", "tillpost_tag_name", "standard_rate"])}
	families = {i.variant_of for i in items.values() if i.variant_of}
	fam_tag = {r.name: r.tillpost_tag_name for r in frappe.get_all("Item", filters={"name": ["in", list(families)]}, fields=["name", "tillpost_tag_name"])} if families else {}
	stock = {r[0]: flt(r[1]) for r in frappe.db.sql("SELECT item_code, SUM(actual_qty) FROM `tabBin` WHERE item_code IN %s GROUP BY item_code", (tuple(codes),))}
	barcode = {}
	for r in frappe.get_all("Item Barcode", filters={"parent": ["in", codes]}, fields=["parent", "barcode"], order_by="idx asc"):
		barcode.setdefault(r.parent, r.barcode)
	sell = {r.item_code: flt(r.price_list_rate) for r in frappe.get_all("Item Price", filters={"item_code": ["in", codes], "price_list": discover_price_list()}, fields=["item_code", "price_list_rate"])}
	from tillpost.api.product_titles import titles_for

	memos, counts, details, titles = memos_for(codes), piece_counts(codes), _details_of(codes), titles_for(codes)
	suppliers = {r.name: r.supplier_name for r in frappe.get_all("Supplier", filters={"name": ["in", list({m["supplier"] for m in memos.values() if m.get("supplier")})]}, fields=["name", "supplier_name"])} if memos else {}
	out = []
	for c in codes:
		i = items.get(c)
		if not i:
			continue
		saved = i.tillpost_tag_name or fam_tag.get(i.variant_of) or ""
		m, n = memos.get(c) or {}, counts[c]
		stickered = n["in_stock"] + n["not_printed"]
		out.append({
			"item_code": c, "family": i.variant_of or c, "item_name": i.item_name, "item_group": i.item_group, "details": details.get(c, ""),
			"short": saved or titles.get(c, {}).get("title") or guess_tag_name(i.item_name), "short_saved": bool(saved),
			"selling_price": sell.get(c, flt(i.standard_rate)), "buying_price": flt(m.get("buy_rate")),
			"stock": stock.get(c, 0.0), "barcode": barcode.get(c, ""), "pieces": n, "to_sticker": max(0, int(stock.get(c, 0.0)) - stickered),
			"memo": {"memo": m.get("memo"), "supplier": m.get("supplier"), "supplier_name": suppliers.get(m.get("supplier") or ""),
				"memo_date": m.get("memo_date"), "memo_line": m.get("memo_line")} if m else None,
		})
	return out


def memo_product_codes(memo: str) -> list[str]:
	"""Every product bought on this memo: its lines, each either a product itself or the variants it was sorted into."""
	codes: list[str] = []
	for line in frappe.get_all("Purchase Invoice Item", filters={"parent": memo}, fields=["item_code"], order_by="idx asc"):
		sorted_to = frappe.db.sql(
			"""SELECT DISTINCT t.item_code FROM `tabStock Entry Detail` t JOIN `tabStock Entry` se ON se.name = t.parent
			WHERE se.docstatus = 1 AND se.purpose = 'Repack' AND IFNULL(t.t_warehouse, '') != ''
			AND EXISTS (SELECT 1 FROM `tabStock Entry Detail` s WHERE s.parent = se.name AND s.item_code = %s AND IFNULL(s.s_warehouse, '') != '')
			ORDER BY t.idx""", line.item_code, pluck=True)
		for c in sorted_to or ([] if str(line.item_code).startswith("PND-") else [line.item_code]):
			if c not in codes:
				codes.append(c)
	return codes


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sticker_candidates(search: str | None = None, item_group: str | None = None, filter: str | None = None,
		memo: str | None = None, page: Any = 1, page_length: Any = 50, **kwargs: Any) -> dict[str, Any]:
	"""The sticker studio's product list: products with stock, supplier/memo/SL, stickers made. filter: all | no_barcode |
	needs (stock without a piece sticker) | recent (made in the last 2 weeks). memo: only that memo's products."""
	data = parse_payload(payload=None, kwargs=kwargs)
	q, grp = str(search or data.get("search") or "").strip(), str(item_group or data.get("item_group") or "").strip()
	flt_name = str(filter or data.get("filter") or "all")
	memo = str(memo or data.get("memo") or "").strip()
	pg, pl = max(1, int(page or data.get("page") or 1)), min(100, max(1, int(page_length or data.get("page_length") or 50)))
	with as_admin():
		filters: list[Any] = [["has_variants", "=", 0], ["disabled", "=", 0], ["name", "not like", "PND-%"], ["is_sales_item", "=", 1]]
		if grp and grp not in ("All", "All Item Groups"):
			try:
				from erpnext.setup.doctype.item_group.item_group import get_child_item_groups

				filters.append(["item_group", "in", get_child_item_groups(grp) or [grp]])
			except Exception:
				filters.append(["item_group", "=", grp])
		if memo:
			filters.append(["name", "in", memo_product_codes(memo) or ["__none__"]])
		if flt_name == "recent":
			filters.append(["creation", ">", add_days(now_datetime(), -14)])
		if flt_name == "no_barcode":
			have = frappe.get_all("Item Barcode", pluck="parent", distinct=True)
			if have:
				filters.append(["name", "not in", have])
		or_filters = None
		if q:
			hits = set(frappe.get_all("Item Barcode", filters={"barcode": ["like", f"%{q}%"]}, pluck="parent"))
			if is_piece_code(q) and frappe.db.exists(PIECE, q):
				hits.add(frappe.db.get_value(PIECE, q, "item_code"))
			or_filters = [["name", "like", f"%{q}%"], ["item_name", "like", f"%{q}%"]] + ([["name", "in", list(hits)]] if hits else [])
		if flt_name == "needs":
			have_stock = [r[0] for r in frappe.db.sql("SELECT item_code FROM `tabBin` GROUP BY item_code HAVING SUM(actual_qty) > 0")]
			filters.append(["name", "in", have_stock or ["__none__"]])
			names = frappe.get_all("Item", filters=filters, or_filters=or_filters, pluck="name", order_by="creation desc", limit=600)
			rows = [r for r in candidate_rows(names) if r["to_sticker"] > 0]
			return respond({"success": True, "products": rows[(pg - 1) * pl: pg * pl], "total_count": len(rows), "page": pg, "page_length": pl})
		total = len(frappe.get_all("Item", filters=filters, or_filters=or_filters, pluck="name"))
		names = frappe.get_all("Item", filters=filters, or_filters=or_filters, pluck="name", order_by="creation desc", start=(pg - 1) * pl, page_length=pl)
		return respond({"success": True, "products": candidate_rows(names), "total_count": total, "page": pg, "page_length": pl})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_product_trace(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Where a product came from and what became of it: supplier, memo, place on it, cost, stickers by state, sold so far."""
	code = str(item_code or parse_payload(payload=None, kwargs=kwargs).get("item_code") or "").strip()
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Product '{code}' not found."})
		row = candidate_rows([code])[0]
		sold = frappe.db.sql(
			"""SELECT IFNULL(SUM(sii.qty), 0) AS qty, MAX(IF(si.is_return = 0, si.posting_date, NULL)) AS last_sale
			FROM `tabSales Invoice Item` sii JOIN `tabSales Invoice` si ON si.name = sii.parent
			WHERE si.docstatus = 1 AND sii.item_code = %s""", code, as_dict=True)[0]
		last_printed = frappe.db.sql("SELECT MAX(printed_on) FROM `tabTillpost Piece` WHERE item_code = %s", code)[0][0]
		memo = row["memo"] or {}
		row.update({"sold_qty": flt(sold.qty), "last_sale": str(sold.last_sale or ""), "last_printed": str(last_printed or ""),
			"memo_no": memo.get("memo")})
	return respond({"success": True, "trace": row})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def sticker_check(pieces: Any = None, products: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Shelf check: the garments scanned so far (piece stickers, plus old product stickers counted per product) against
	what is in stock. Only the categories where something was scanned are judged (the rest of the stock may be at another
	stall). Returns the products with more stock than stickers seen: a spoiled, torn-off or never-printed sticker.
	Products with a big stock (box stickers, e.g. 300 rings) are left out."""
	import json

	data = parse_payload(payload=None, kwargs=kwargs)
	pcs = pieces if pieces is not None else data.get("pieces") or []
	pcs = json.loads(pcs) if isinstance(pcs, str) else pcs
	prods = products if products is not None else data.get("products") or {}
	prods = json.loads(prods) if isinstance(prods, str) else prods
	with as_admin():
		seen: dict[str, int] = {}
		if pcs:
			for r in frappe.get_all(PIECE, filters={"name": ["in", [str(p) for p in pcs]], "status": "In stock"}, fields=["item_code"]):
				seen[r.item_code] = seen.get(r.item_code, 0) + 1
		for code, n in (prods or {}).items():
			seen[str(code)] = seen.get(str(code), 0) + max(0, int(n))
		checked = sum(seen.values())
		if not seen:
			return respond({"success": True, "checked": 0, "groups": [], "rows": [], "skipped_big": 0})
		groups = sorted({g for g in frappe.get_all("Item", filters={"name": ["in", list(seen)]}, pluck="item_group") if g})
		rows = frappe.db.sql(
			"""SELECT i.name AS item_code, i.item_name, i.item_group, SUM(b.actual_qty) AS stock
			FROM tabItem i JOIN tabBin b ON b.item_code = i.name
			WHERE i.disabled = 0 AND i.has_variants = 0 AND i.is_sales_item = 1 AND i.name NOT LIKE 'PND-%%' AND i.item_group IN %s
			GROUP BY i.name HAVING SUM(b.actual_qty) > 0 ORDER BY i.item_group, i.item_name""",
			(tuple(groups),), as_dict=True,
		)
		codes = [r.item_code for r in rows]
		stickered = set(frappe.get_all(PIECE, filters={"item_code": ["in", codes or ["__none__"]]}, pluck="item_code"))
		details = _details_of(codes) if codes else {}
		out, big = [], 0
		for r in rows:
			stock, n = int(r.stock), seen.get(r.item_code, 0)
			if stock > BOX_STOCK:
				big += 1
			elif stock > n:
				out.append({"item_code": r.item_code, "item_name": r.item_name, "details": details.get(r.item_code, ""), "item_group": r.item_group,
					"stock": stock, "seen": n, "missing": stock - n, "never": r.item_code not in stickered})
	return respond({"success": True, "checked": checked, "groups": groups, "rows": out, "skipped_big": big})


def check_pieces_for_return(pieces: Any, memo: str, raw_items: list[dict[str, Any]]) -> str | None:
	"""A supplier return that names scanned stickers: each must be a real, in-stock piece of THIS memo and of a product
	being returned, and counted once. Returns what is wrong in plain words, or None when all is well."""
	nos = [str(p) for p in (pieces or [])]
	if not nos:
		return None
	if len(set(nos)) != len(nos):
		return "The same sticker is listed twice."
	wanted: set[str] = set()
	for r in raw_items or []:
		if r.get("item_code"):
			wanted.add(str(r["item_code"]))
		wanted |= {str(x.get("item_code")) for x in (r.get("pieces") or []) if isinstance(x, dict) and x.get("item_code")}
	for no in nos:
		info = piece_info(no)
		if not info:
			return f"Sticker {no} is not a piece sticker of this shop."
		name = info.get("item_name") or info["item_code"]
		if info["status"] == "Sold":
			return f"{name} ({no}) was sold on {info.get('sale_date')} to {info.get('customer_name') or 'a customer'}: take it back at the Counter first."
		if info["status"] == "Back to supplier":
			return f"{name} ({no}) already went back to the supplier."
		if info["status"] == "Not printed":
			return f"{name} ({no}) has no sticker yet (not printed)."
		if info.get("purchase_invoice") != memo:
			return f"{name} ({no}) came on memo {info.get('purchase_invoice') or 'unknown'}, not {memo}."
		if wanted and info["item_code"] not in wanted:
			return f"{name} ({no}) is not among the products being returned."
	return None

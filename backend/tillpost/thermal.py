# Copyright (c) 2026, Tillpost and contributors
"""58 mm thermal printer (BS Tech MP-58T, USB name "GEZHI MP-58T"): receipts and stickers as pictures.

Receipts: ESC/POS raster (the printer's Receipt mode). Stickers: TSPL BITMAP (its Label mode, switched on the printer:
off, hold Power + Feed until the self-test prints, then press Power twice). Label mode knows the sticker size and
stops at each gap; in Receipt mode the gaps read as "paper out" (red light, beeping).

Pictures, not printer text: the printer has no ৳ or Bangla, and drawing the barcode ourselves puts every bar on
whole printer dots (203 dpi = 8 dots per mm), which scanners need. The till only passes the bytes to the printer.
"""

import base64
import io
import itertools
import os
import re
from typing import Any

import frappe
from PIL import Image, ImageDraw, ImageFont

from tillpost.api.utils import as_admin, parse_payload, respond

DOTS_PER_MM = 8
PAPER_DOTS = 384  # 48 mm printable width on 58 mm paper
RECEIPT_COLS = 32  # the text receipt's width; 384 / 32 = 12 dots per character
DEFAULT_SIZES = [{"size": "38x25", "gap": 2}, {"size": "45x35", "gap": 2}]  # the two rolls the shop has
SIZE_LIMITS = {"min_w": 20, "max_w": 48, "min_h": 15, "max_h": 100}  # mm; 48 = the printable width of 58 mm paper
_SIZES_KEY = "tillpost_sticker_sizes"
# Dots kept clear (left, top, right, bottom). Measured on the MP-58T, 18 Nov: the picture lands ~3 mm right of the
# sticker (right edge lost) and the outermost rows don't print; the design stays inside the rest.
LABEL_SAFE = (8, 12, 32, 24)  # bottom: the price was cut 1–2 mm on the 45×35 roll
_FONTS = os.path.join(os.path.dirname(__file__), "public", "fonts")
_MONO_OK = re.compile(r"[ -ɏ─-╿×•★–—]")  # what DejaVu Sans Mono draws; the rest uses Hind


def parse_size(size: Any) -> tuple[int, int] | None:
	"""'38x25' (or '38×25') -> (38, 25) when it fits the printer and the roll limits, else None."""
	m = re.fullmatch(r"\s*(\d{1,3})\s*[x×]\s*(\d{1,3})\s*", str(size or "").lower())
	if not m:
		return None
	w, h = int(m[1]), int(m[2])
	ok = SIZE_LIMITS["min_w"] <= w <= SIZE_LIMITS["max_w"] and SIZE_LIMITS["min_h"] <= h <= SIZE_LIMITS["max_h"]
	return (w, h) if ok else None


def norm_size(size: Any) -> str:
	wh = parse_size(size)
	return f"{wh[0]}x{wh[1]}" if wh else ""


def size_error() -> str:
	lim = SIZE_LIMITS
	return f"Sticker size must be width x height in mm: {lim['min_w']}-{lim['max_w']} wide, {lim['min_h']}-{lim['max_h']} high (for example 38x25)."


def saved_sizes() -> list[dict[str, Any]]:
	"""The shop's sticker sizes, the same on every computer (saved on the shop server)."""
	import json

	try:
		raw = json.loads(frappe.db.get_default(_SIZES_KEY) or "[]")
	except ValueError:
		raw = []
	out = [{"size": norm_size(r.get("size")), "gap": max(0, min(6, int(r.get("gap", 2))))} for r in raw if isinstance(r, dict) and norm_size(r.get("size"))]
	return out or [dict(d) for d in DEFAULT_SIZES]


def size_gap(size: str) -> int:
	return next((s["gap"] for s in saved_sizes() if s["size"] == norm_size(size)), 2)


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_sticker_sizes(**kwargs: Any) -> dict[str, Any]:
	return respond({"success": True, "sizes": saved_sizes(), "limits": SIZE_LIMITS})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_sticker_sizes(sizes: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""sizes: [{size: '30x20', gap: 2}]. Invalid ones are refused, not skipped, so nothing is lost silently."""
	import json

	raw = sizes if sizes is not None else parse_payload(payload=None, kwargs=kwargs).get("sizes") or []
	raw = json.loads(raw) if isinstance(raw, str) else raw
	out, seen = [], set()
	for r in raw:
		n = norm_size(r.get("size") if isinstance(r, dict) else r)
		if not n:
			return respond({"success": False, "error": f"'{r.get('size') if isinstance(r, dict) else r}': {size_error()}"})
		if n not in seen:
			seen.add(n)
			out.append({"size": n, "gap": max(0, min(6, int((r.get("gap") if isinstance(r, dict) else 2) or 2)))})
	if not out or len(out) > 12:
		return respond({"success": False, "error": "Keep between 1 and 12 sticker sizes."})
	with as_admin():
		frappe.db.set_default(_SIZES_KEY, json.dumps(out))
		frappe.db.commit()
	return respond({"success": True, "sizes": out})


def _font(name: str, size: int) -> ImageFont.FreeTypeFont:
	return ImageFont.truetype(os.path.join(_FONTS, name), size)


def raster(img: Image.Image) -> bytes:
	"""ESC/POS 'GS v 0' raster, sent in bands of 128 rows (small printers drop one huge image)."""
	bw = img.convert("L").point(lambda v: 255 if v < 128 else 0).convert("1")  # bit 1 = black dot
	out = bytearray()
	wb = (bw.width + 7) // 8
	for top in range(0, bw.height, 128):
		band = bw.crop((0, top, bw.width, min(top + 128, bw.height)))
		out += b"\x1dv0\x00" + bytes([wb & 255, wb >> 8, band.height & 255, band.height >> 8]) + band.tobytes()
	return bytes(out)


def tspl_sticker(img: Image.Image, w_mm: int, h_mm: int, copies: int, gap: int = 2) -> bytes:
	"""One sticker design printed `copies` times in Label mode. TSPL bitmap bits: 0 = black dot, 1 = blank."""
	bw = img.convert("L").point(lambda v: 0 if v < 128 else 255).convert("1")
	head = f"SIZE {w_mm} mm,{h_mm} mm\r\nGAP {gap} mm,0 mm\r\nDIRECTION 1,0\r\nREFERENCE 0,0\r\nCLS\r\n"
	bitmap = f"BITMAP 0,0,{(bw.width + 7) // 8},{bw.height},0,".encode() + bw.tobytes()
	return head.encode() + bitmap + f"\r\nPRINT 1,{copies}\r\n".encode()


def receipt_image(text: str) -> Image.Image:
	"""The 32-column text receipt drawn on a fixed grid, so its columns stay lined up."""
	cell, line_h = PAPER_DOTS // RECEIPT_COLS, 24
	mono, other = _font("DejaVuSansMono.ttf", 20), _font("HindSiliguri-SemiBold.ttf", 19)
	lines = text.splitlines()
	img = Image.new("L", (PAPER_DOTS, line_h * len(lines) + 8), 255)
	draw = ImageDraw.Draw(img)
	for row, line in enumerate(lines):
		col = 0
		chars = (c for c in line if ord(c) <= 0xFFFF)  # no emoji on paper
		for is_mono, run in itertools.groupby(chars, key=lambda c: bool(_MONO_OK.fullmatch(c))):
			run = "".join(run)
			if is_mono:
				for ch in run:
					draw.text((col * cell, row * line_h), ch, font=mono, fill=0)
					col += 1
			else:  # ৳ / Bangla as one shaped string starting at its column
				draw.text((col * cell, row * line_h - 2), run, font=other, fill=0)
				col += len(run)
	return img


def _fit(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.FreeTypeFont, width: int) -> str:
	while text and draw.textlength(text, font=font) > width:
		text = text[:-2] + "…" if len(text) > 2 else ""
	return text


_IMAGES = os.path.join(os.path.dirname(__file__), "public", "images")


def _wrap(draw: ImageDraw.ImageDraw, text: str, font: ImageFont.FreeTypeFont, width: int, lines: int) -> list[str]:
	"""Word-wrap into at most `lines` lines; the last one is shortened with … if the text is longer."""
	out, words = [], text.split()
	while words and len(out) < lines:
		line = words.pop(0)
		while words and draw.textlength(f"{line} {words[0]}", font=font) <= width:
			line += " " + words.pop(0)
		out.append(line)
	if words:
		out[-1] = _fit(draw, out[-1] + " " + " ".join(words), font, width)
	return [_fit(draw, ln, font, width) for ln in out]


def tag_name(item: Any) -> str:
	"""The short name on the sticker ("Royal Grace"): the one saved on the product or its family, else a guess from the
	name (owner chose this, 18 Nov: a short guess beats a long cut-off name; Products → Sticker names fixes it)."""
	name = item.get("tillpost_tag_name") or (
		item.variant_of and frappe.db.get_value("Item", item.variant_of, "tillpost_tag_name"))
	if name:
		return name
	return default_tag_name(item.get("name") or item.get("item_code"), item.get("item_name"))


def default_tag_name(code: str | None, item_name: str | None) -> str:
	"""No sticker name typed: the name the app shows (owner, 5 Dec 2026: stickers must match the product list),
	else a guess from the ERPNext name for products not named yet."""
	from tillpost.api.pieces import guess_tag_name
	from tillpost.api.product_titles import titles_for

	return (titles_for([code]).get(code, {}).get("title") if code else "") or guess_tag_name(item_name)


# Owner, 25 Nov 2026: colour off on stickers for now (a wrong colour name confuses); True brings it back.
STICKER_COLOUR = False


def tag_details(item: Any) -> str:
	"""Size · colour · quality, as the shop names them ("No size" left out: it says nothing)."""
	vals = {r.attribute: r.attribute_value for r in frappe.get_all(
		"Item Variant Attribute", filters={"parent": item.name}, fields=["attribute", "attribute_value"])}
	parts = [vals.get("Size"), vals.get("Colour") if STICKER_COLOUR else None, vals.get("Quality")]
	if not vals:  # a phone-made piece: "Name - Colour - Size" in its name
		parts = [p.strip() for p in item.item_name.split(" - ")[1 if STICKER_COLOUR else 2:]]
	return " · ".join(p for p in parts if p and p.lower() not in ("no size", ""))


def _lerp(small: int, big: int, t: float) -> int:
	return round(small + (big - small) * t)


def label_image(code: str, price_list: str | None, size: str, piece: dict | None = None) -> Image.Image:
	"""One sticker of any size: logo + TILLPOST, short name, size · colour · quality, the piece barcode, its number with
	the readable code (product barcode, memo place, disguised supplier key), MRP. No piece: the product barcode.
	Fonts follow the design height (38×25 = the small set, 45×35 = the big set); when a sticker is too short for the
	barcode, the colour/size line and then the logo row are dropped."""
	from tillpost.api.products import code128_pattern, label_fields

	item, barcode, mrp, _vat, _sup = label_fields(code, price_list)
	w_mm, h_mm = parse_size(size) or parse_size("38x25")
	left, top, right, bottom = LABEL_SAFE
	sticker = Image.new("L", (w_mm * DOTS_PER_MM, h_mm * DOTS_PER_MM), 255)
	w, h = sticker.width - left - right, sticker.height - top - bottom  # the design area
	img = Image.new("L", (w, h), 255)
	draw = ImageDraw.Draw(img)
	t = max(-0.5, min(1.6, (h - 164) / 80))  # 164 dots = the 38×25 design area, 244 = the 45×35
	t01 = max(0.0, min(1.0, t))
	brand_f = _font("HindSiliguri-SemiBold.ttf", _lerp(15, 20, t))
	name_f = _font("HindSiliguri-SemiBold.ttf", _lerp(18, 24, t))
	attr_f = _font("HindSiliguri-SemiBold.ttf", _lerp(14, 19, t))
	small_f = _font("DejaVuSansMono.ttf", _lerp(11, 14, t))
	price_f = _font("HindSiliguri-SemiBold.ttf", _lerp(24, 32, t))
	mh = _lerp(22, 30, t)
	details = tag_details(item)

	def centred(text: str, font: ImageFont.FreeTypeFont, y: int) -> None:
		draw.text(((w - draw.textlength(text, font=font)) / 2, y), text, font=font, fill=0)

	def bar_room(brand: bool, attr: bool) -> tuple[int, int]:
		y = (mh + 2) if brand else 0
		y += name_f.size + 1
		if attr:
			y += attr_f.size + 1
		y += _lerp(3, 6, t01)
		return y, (h - y) - (small_f.size + price_f.size + 8)

	brand, attr = next(((b, a) for b, a in ((True, bool(details)), (True, False), (False, bool(details)), (False, False))
		if bar_room(b, a)[1] >= 30), (False, False))
	y, bar_h = bar_room(brand, attr)
	bar_h = max(bar_h, 12)

	if brand:  # logo + shop name, centred together
		mark = Image.open(os.path.join(_IMAGES, "tillpost-mark.png")).convert("L")
		mark = mark.resize((round(mark.width * mh / mark.height), mh))
		brand_w = mark.width + 4 + draw.textlength("TILLPOST", font=brand_f)
		bx = int((w - brand_w) / 2)
		img.paste(mark, (bx, 0))
		draw.text((bx + mark.width + 4, (mh - brand_f.size) // 2 - 2), "TILLPOST", font=brand_f, fill=0)
	y0 = (mh + 2) if brand else 0
	centred(_fit(draw, tag_name(item), name_f, w), name_f, y0)
	if attr:
		centred(_fit(draw, details, attr_f, w), attr_f, y0 + name_f.size + 1)

	scan = piece["piece_no"] if piece else barcode
	pattern = code128_pattern(scan)
	modules = sum(int(d) for d in pattern)
	unit = max(1, min(3, w // modules))  # whole dots per bar module
	x = (w - modules * unit) // 2
	for i, d in enumerate(pattern):
		if i % 2 == 0:
			draw.rectangle((x, y, x + int(d) * unit - 1, y + bar_h), fill=0)
		x += int(d) * unit
	y += bar_h + 2

	under = f"{piece['piece_no']}  {piece['tag_code']}" if piece else barcode
	centred(_fit(draw, under, small_f, w), small_f, y)
	y += small_f.size + 1
	centred(f"৳ {mrp:,.0f}", price_f, y)
	sticker.paste(img, (left, top))
	return sticker


def price_sticker_image(price: int, size: str) -> Image.Image:
	"""The universal price sticker: logo + TILLPOST, the price big, barcode P<price> with its text under it."""
	from tillpost.api.products import code128_pattern

	w_mm, h_mm = parse_size(size) or parse_size("38x25")
	left, top, right, bottom = LABEL_SAFE
	sticker = Image.new("L", (w_mm * DOTS_PER_MM, h_mm * DOTS_PER_MM), 255)
	w, h = sticker.width - left - right, sticker.height - top - bottom
	img = Image.new("L", (w, h), 255)
	draw = ImageDraw.Draw(img)
	t = max(-0.5, min(1.6, (h - 164) / 80))
	brand_f = _font("HindSiliguri-SemiBold.ttf", _lerp(15, 20, t))
	price_f = _font("HindSiliguri-SemiBold.ttf", _lerp(36, 48, t))
	small_f = _font("DejaVuSansMono.ttf", _lerp(11, 14, t))
	mh = _lerp(22, 30, t)

	def centred(text: str, font: ImageFont.FreeTypeFont, y: int) -> None:
		draw.text(((w - draw.textlength(text, font=font)) / 2, y), text, font=font, fill=0)

	mark = Image.open(os.path.join(_IMAGES, "tillpost-mark.png")).convert("L")
	mark = mark.resize((round(mark.width * mh / mark.height), mh))
	brand_w = mark.width + 4 + draw.textlength("TILLPOST", font=brand_f)
	bx = int((w - brand_w) / 2)
	img.paste(mark, (bx, 0))
	draw.text((bx + mark.width + 4, (mh - brand_f.size) // 2 - 2), "TILLPOST", font=brand_f, fill=0)
	y = mh + 2
	text = f"৳ {price:,}"
	centred(text, price_f, y - 4)
	y = draw.textbbox((0, y - 4), text, font=price_f)[3] + 4  # the glyphs' real bottom: the barcode starts below it
	code = f"P{price}"
	bar_h = max(12, h - y - small_f.size - 4)
	pattern = code128_pattern(code)
	modules = sum(int(d) for d in pattern)
	unit = max(1, min(3, w // modules))
	x = (w - modules * unit) // 2
	for i, d in enumerate(pattern):
		if i % 2 == 0:
			draw.rectangle((x, y, x + int(d) * unit - 1, y + bar_h), fill=0)
		x += int(d) * unit
	centred(code, small_f, y + bar_h + 2)
	sticker.paste(img, (left, top))
	return sticker


def _b64(data: bytes) -> str:
	return base64.b64encode(data).decode()


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def receipt_bytes(invoice_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Printer bytes for one sale's receipt."""
	data = parse_payload(payload=None, kwargs=kwargs)
	inv = str(invoice_id or data.get("invoice_id") or "").strip()
	with as_admin():
		if not inv or not frappe.db.exists("Sales Invoice", inv):
			return respond({"success": False, "error": f"Sale '{inv}' not found (an offline sale prints once it has synced)."})
		from tillpost.receipt import compile_receipt

		remarks = frappe.db.get_value("Sales Invoice", inv, "remarks") or ""
		cashier = remarks.split("POS Cashier:")[1].split("\n")[0].strip() if "POS Cashier:" in remarks else None
		text = compile_receipt(frappe.get_doc("Sales Invoice", inv), cashier=cashier, width=RECEIPT_COLS)["formatted_text"]
	feed = b"\n" * 4  # past the tear bar; the MP-58T has no cutter
	return respond({"success": True, "data": _b64(b"\x1b@" + raster(receipt_image(text)) + feed)})


def _sticker_parts(entries: list[tuple[str, list[dict]]], size: str, price_list: str | None) -> list[dict[str, Any]]:
	"""Printer bytes per product: entries = [(item_code, [piece, ...])]; one TSPL job per sticker, so a stalled link
	never leaves half a sticker and the app can confirm product by product."""
	from tillpost.api.products import label_fields

	w, h = parse_size(size)
	gap = size_gap(size)
	parts = []
	for code, pieces in entries:
		blob = b"".join(tspl_sticker(label_image(code, price_list, size, piece), w, h, 1, gap) for piece in pieces)
		item = frappe.get_doc("Item", code)
		parts.append({"item_code": code, "name": item.item_name, "short": tag_name(item), "details": tag_details(item), "qty": len(pieces),
			"piece_nos": [p["piece_no"] for p in pieces if p], "data": _b64(blob), "barcode": label_fields(code, price_list)[1]})
	return parts


@frappe.whitelist(methods=["POST"], allow_guest=True)
def label_bytes(labels: Any = None, size: str | None = None, track: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Printer bytes for stickers, one new piece per sticker. labels: [{item_code, qty}]; size: 'WxH' mm.
	track=1: the pieces start "Not printed" under a job id and the reply is `parts` (one per product) for the app to
	send and confirm (pieces.confirm_print); without it pieces are In stock at once and the reply is one `data`."""
	import json

	from tillpost.api.pieces import new_job, new_pieces

	data = parse_payload(payload=None, kwargs=kwargs)
	raw = labels if labels is not None else data.get("labels") or []
	raw = json.loads(raw) if isinstance(raw, str) else raw
	size = norm_size(size or data.get("size") or "38x25")
	if not size:
		return respond({"success": False, "error": size_error()})
	tracked = str(track if track is not None else data.get("track") or "").lower() in ("1", "true")
	# Box sticker: the product's own barcode, no piece number, so one sticker on a box sells every piece in it.
	box = str(data.get("box") or "").lower() in ("1", "true")
	job = new_job() if tracked else None
	with as_admin():
		from tillpost.api.products import label_fields
		from tillpost.setup.discovery import discover_price_list

		price_list = discover_price_list()
		entries = []
		for entry in raw:
			code = str(entry.get("item_code") or "").strip()
			if not code or not frappe.db.exists("Item", code):
				continue
			qty = max(1, min(500, int(entry.get("qty") or 1)))
			# every sticker is its own piece: its number is the barcode, its memo line goes with it
			if box:
				if not label_fields(code, price_list)[1]:
					return respond({"success": False, "error": f"{frappe.db.get_value('Item', code, 'item_name')} has no barcode yet: press 'Give barcodes' first."})
				entries.append((code, [None] * qty))
			else:
				entries.append((code, new_pieces(code, qty, label_fields(code, price_list)[1], job=job, size=size)))
		frappe.db.commit()
		parts = _sticker_parts(entries, size, price_list) if entries else []
	if not parts:
		return respond({"success": False, "error": "No valid products to print."})
	count = sum(p["qty"] for p in parts)
	if tracked:
		return respond({"success": True, "job": job, "size": size, "count": count, "parts": parts})
	return respond({"success": True, "data": _b64(b"".join(base64.b64decode(p["data"]) for p in parts)), "count": count})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def reprint_bytes(job: str | None = None, piece_nos: Any = None, size: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Printer bytes for stickers that ALREADY have piece numbers: the stickers of a job that never printed (job: the
	pieces still "Not printed"), or chosen pieces (a damaged sticker). No new piece numbers are made."""
	import json

	data = parse_payload(payload=None, kwargs=kwargs)
	job = str(job or data.get("job") or "").strip()
	nos = piece_nos if piece_nos is not None else data.get("piece_nos")
	nos = json.loads(nos) if isinstance(nos, str) else nos
	with as_admin():
		if job:
			rows = frappe.get_all("Tillpost Piece", filters={"print_job": job, "status": "Not printed"},
				fields=["name", "item_code", "tag_code", "label_size"], order_by="name asc")
		elif nos:
			rows = frappe.get_all("Tillpost Piece", filters={"name": ["in", [str(n) for n in nos]], "status": ["in", ["Not printed", "In stock"]]},
				fields=["name", "item_code", "tag_code", "label_size"], order_by="name asc")
		else:
			return respond({"success": False, "error": "Give a job or piece numbers."})
		if not rows:
			return respond({"success": False, "error": "Nothing to reprint: those stickers are sold, returned, or already printed."})
		size = norm_size(size or rows[0].label_size or "38x25")
		if not size:
			return respond({"success": False, "error": size_error()})
		from tillpost.setup.discovery import discover_price_list

		grouped: dict[str, list[dict]] = {}
		for r in rows:
			grouped.setdefault(r.item_code, []).append({"piece_no": r.name, "tag_code": r.tag_code})
		parts = _sticker_parts(list(grouped.items()), size, discover_price_list())
	return respond({"success": True, "job": job or None, "size": size, "count": sum(p["qty"] for p in parts), "parts": parts})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def label_preview(item_code: str | None = None, size: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""The real sticker as a picture (PNG, base64) for the app's preview: same drawing as the printed one, nothing saved."""
	data = parse_payload(payload=None, kwargs=kwargs)
	code, size = str(item_code or data.get("item_code") or "").strip(), norm_size(size or data.get("size") or "38x25")
	if not size:
		return respond({"success": False, "error": size_error()})
	with as_admin():
		if not code or not frappe.db.exists("Item", code):
			return respond({"success": False, "error": f"Product '{code}' not found."})
		from tillpost.api.pieces import preview_piece
		from tillpost.api.products import label_fields
		from tillpost.setup.discovery import discover_price_list

		price_list = discover_price_list()
		img = label_image(code, price_list, size, preview_piece(code, label_fields(code, price_list)[1]))
	out = io.BytesIO()
	img.save(out, "PNG")
	return respond({"success": True, "data": _b64(out.getvalue()), "width": img.width, "height": img.height})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def test_bytes(size: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""A short test page: proves the connection, the paper width and that ৳ / Bangla print. size = a test sticker."""
	raw_size = size or parse_payload(payload=None, kwargs=kwargs).get("size")
	if raw_size:
		size = norm_size(raw_size)
		if not size:
			return respond({"success": False, "error": size_error()})
		mw, mh = parse_size(size)
		w, h = mw * DOTS_PER_MM, mh * DOTS_PER_MM
		img = Image.new("L", (w, h), 255)
		draw = ImageDraw.Draw(img)
		draw.rectangle((2, 2, w - 3, h - 3), outline=0, width=3)  # the border shows if the sticker sits straight
		left, top, right, bottom = LABEL_SAFE
		draw.rectangle((left, top, w - right, h - bottom), outline=0, width=1)  # where a real sticker's design sits
		draw.text((left + 6, top + 4), f"TILLPOST {size} mm", font=_font("HindSiliguri-SemiBold.ttf", 16), fill=0)
		draw.text((left + 6, top + 28), "৳ 1,600  Tillpost", font=_font("HindSiliguri-SemiBold.ttf", 16), fill=0)
		return respond({"success": True, "data": _b64(tspl_sticker(img, mw, mh, 1, size_gap(size)))})
	text = "\n".join(["TILLPOST printer test", "-" * RECEIPT_COLS, "123456789012345678901234567890AB", "৳ 1,600  Tillpost", "-" * RECEIPT_COLS, "Printer works.", ""])
	return respond({"success": True, "data": _b64(b"\x1b@" + raster(receipt_image(text)) + b"\n" * 4)})

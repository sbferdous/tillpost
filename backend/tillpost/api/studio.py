# Copyright (c) 2026, Tillpost and contributors
"""Tillpost Studios: product photos from the phone camera, edited on the laptop, reviewed in the POS.
Contract: pos/docs/STUDIOS_API.md.

Originals are kept at full size under <site>/private/studio/ (outside the File table and the daily backup bundle)
and are never changed. A 1600 px quick copy goes on the product at once (website.add_photo). Studios on the laptop
collects originals with a key (`tillpost_studio_key`) and sends edited candidates back; a person approves each one
in the POS, and an approved website picture takes the place of the quick copy on the product."""

import hashlib
import hmac
import io
import os
import re
from typing import Any

import frappe
from frappe.utils import cint, get_datetime, now_datetime

from tillpost.api import website
from tillpost.api.utils import as_admin, parse_payload, respond

_KEY_CONF = "tillpost_studio_key"
_MAX_BYTES = 25 * 1024 * 1024
_THUMB, _VIEW = 400, 1200
_CHANNELS = ("website", "post", "story", "square")
_ID = re.compile(r"[A-Za-z0-9_-]{1,64}")  # ids become file names: nothing that can climb out of the folder
_SHOT, _OUTPUT, _DECISION, _LOOK = "Tillpost Studio Shot", "Tillpost Studio Output", "Tillpost Studio Decision", "Tillpost Studio Look"


# ------------------------------------------------------------------------------------------------
# Helpers
# ------------------------------------------------------------------------------------------------


def _fail(error: str, status: int | None = None) -> dict[str, Any]:
	if status:
		frappe.local.response["http_status_code"] = status
	return respond({"success": False, "error": error})


def _presented_key() -> str:
	return str(frappe.request.headers.get("X-Tillpost-Studio-Key") or "") if getattr(frappe, "request", None) else ""


def _refuse_without_key() -> dict[str, Any] | None:
	"""None when the caller holds the studio key. No key configured = Studios is switched off."""
	want = str(frappe.conf.get(_KEY_CONF) or "")
	if want and hmac.compare_digest(want.encode(), _presented_key().encode()):
		return None
	return _fail("Studio key missing or wrong.", 403)


def _body() -> bytes:
	"""The raw request body (a JPEG). Tests replace this function."""
	return frappe.request.get_data() if getattr(frappe, "request", None) else b""


def _args(kwargs: dict) -> dict:
	"""JSON body / query string arrive as kwargs; tests and some callers wrap them in `payload`."""
	return parse_payload(payload=kwargs if "payload" in kwargs else None, kwargs=kwargs)


def _store(rel: str, raw: bytes) -> None:
	path = frappe.get_site_path("private", rel)
	os.makedirs(os.path.dirname(path), exist_ok=True)
	tmp = path + ".part"
	with open(tmp, "wb") as fh:
		fh.write(raw)
	os.replace(tmp, path)
	os.chmod(path, 0o440)  # read-only: an original is never changed


def _read(rel: str) -> bytes:
	with open(frappe.get_site_path("private", rel), "rb") as fh:
		return fh.read()


def _is_jpeg(raw: bytes) -> bool:
	return raw[:3] == b"\xff\xd8\xff"


def _send_picture(raw: bytes, name: str, size: int | None) -> None:
	"""Answer with image bytes instead of JSON; `size` shrinks to a preview (fast: JPEG draft mode)."""
	if size:
		from PIL import Image, ImageOps

		img = Image.open(io.BytesIO(raw))
		img.draft("RGB", (size, size))
		img = ImageOps.exif_transpose(img).convert("RGB")
		img.thumbnail((size, size))
		out = io.BytesIO()
		img.save(out, "JPEG", quality=80)
		raw = out.getvalue()
	frappe.local.response.update({"type": "binary", "filename": name, "filecontent": raw})


def _thumb_url(kind: str, ident: str, size: str = "thumb") -> str:
	return f"/api/method/tillpost.api.studio.get_picture?kind={kind}&id={ident}&size={size}"


def _shot_dict(s: Any) -> dict[str, Any]:
	return {
		"shot_id": s.name, "product": s.product, "item_code": s.item_code, "status": s.status, "kind": s.kind, "look": s.look or "",
		"taken_at": str(s.taken_at or ""), "sha256": s.sha256, "bytes": cint(s.bytes), "file_name": s.file_name,
		"thumb_url": _thumb_url("shot", s.name),
	}


def _output_dict(o: Any) -> dict[str, Any]:
	shots = [x for x in (o.shot_ids or "").split(",") if x]
	replaces = frappe.db.get_value(_SHOT, shots[0], "product_photo") if shots and o.channel == "website" else None
	return {
		"output_id": o.name, "product": o.product, "name": frappe.db.get_value("Item", o.product, "item_name"), "channel": o.channel,
		"look": o.look or "", "engine": o.engine or "", "status": o.status, "parent_output_id": o.parent_output or "",
		"url": _thumb_url("output", o.name, "view"), "thumb_url": _thumb_url("output", o.name),
		"before": [{"shot_id": s, "thumb_url": _thumb_url("shot", s)} for s in shots], "replaces_photo_id": replaces or "",
	}


def _product_info(code: str) -> dict[str, Any]:
	d = frappe.db.get_value("Item", code, ["item_name", "tillpost_name_bn", "item_group"], as_dict=True) or {}
	return {
		"product": code, "name": d.get("item_name") or code, "name_bn": d.get("tillpost_name_bn") or "", "category": d.get("item_group") or "",
		"barcode": frappe.db.get_value("Item Barcode", {"parent": code}, "barcode", order_by="idx") or "",
	}


# ------------------------------------------------------------------------------------------------
# For the POS app
# ------------------------------------------------------------------------------------------------


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_shoot_list(filter: str | None = None, search: str | None = None, limit: Any = None, **kwargs: Any) -> dict[str, Any]:
	"""Products (families) with how many photos, shots and pictures waiting for review each has."""
	with as_admin():
		cond, vals = ["i.disabled = 0", "ifnull(i.variant_of, '') = ''"], {"limit": min(cint(limit) or 50, 200)}
		if search := str(search or "").strip():
			vals["q"] = f"%{search}%"
			cond.append("(i.item_name like %(q)s or i.name like %(q)s or exists (select 1 from `tabItem Barcode` b where b.barcode like %(q)s"
						" and (b.parent = i.name or b.parent in (select v.name from tabItem v where v.variant_of = i.name))))")
		having = {"no_photo": "having photos = 0", "waiting_review": "having waiting_review > 0"}.get(str(filter or ""), "")
		if filter == "on_website":
			cond.append("i.tillpost_show_on_website = 1")
		rows = frappe.db.sql(f"""
			select i.name as product, i.item_name as name, i.tillpost_name_bn as name_bn, i.item_group as category, i.image as cover_url,
				(select count(*) from tabFile f where f.attached_to_doctype = 'Item' and f.attached_to_name = i.name and f.is_private = 0) as photos,
				(select count(*) from `tab{_SHOT}` s where s.product = i.name) as shots,
				(select count(*) from `tab{_OUTPUT}` o where o.product = i.name and o.status = 'candidate') as waiting_review
			from tabItem i where {' and '.join(cond)} {having}
			order by waiting_review desc, i.modified desc limit %(limit)s""", vals, as_dict=True)
		for r in rows:
			r["barcode"] = frappe.db.get_value("Item Barcode", {"parent": r.product}, "barcode", order_by="idx") or ""
			r["name_bn"] = r.name_bn or ""
			r["cover_photo"] = frappe.db.get_value("File", {"file_url": r.cover_url, "attached_to_name": r.product}, "name") if r.cover_url else ""
			r["cover_url"] = r.cover_url or ""
		return respond({"success": True, "products": rows})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def upload_shot(**kwargs: Any) -> dict[str, Any]:
	"""One original from the camera (body = JPEG). Same shot_id twice = the first answer; nothing new stored."""
	with as_admin():
		a = _args(kwargs)
		shot_id = str(a.get("shot_id") or "").strip()
		if not _ID.fullmatch(shot_id):
			return _fail("shot_id must be 1-64 letters, digits, - or _.")
		if frappe.db.exists(_SHOT, shot_id):
			s = frappe.get_doc(_SHOT, shot_id)
			return respond({"success": True, "duplicate": True, "shot": _shot_dict(s), "product": website._product_web(s.product)})
		item = str(a.get("item_code") or "").strip()
		if not item or not frappe.db.exists("Item", item):
			return _fail("Product not found.")
		raw = _body()
		if not raw or not _is_jpeg(raw):
			return _fail("The photo did not arrive as a JPEG. Send it again.")
		if len(raw) > _MAX_BYTES:
			return _fail("The photo is larger than 25 MB.", 413)
		digest = hashlib.sha256(raw).hexdigest()
		if a.get("sha256") and str(a["sha256"]).lower() != digest:
			return _fail("The photo was damaged on the way (check failed). Send it again.")
		product = website._family(item)
		n = frappe.db.count(_SHOT, {"product": product}) + 1
		file_name = f"{website.photo_stem(product)}-o{n:02d}-{shot_id[:6].lower()}.jpg"  # id part: two phones at once never clash
		rel = f"studio/originals/{frappe.scrub(product)}/{shot_id}.jpg"
		try:  # the row first: the same shot arriving twice at once stores one row and one file
			s = frappe.get_doc({
				"doctype": _SHOT, "shot_id": shot_id, "product": product, "item_code": item, "status": "captured",
				"kind": "closeup" if a.get("kind") == "closeup" else "whole", "look": str(a.get("look") or "")[:60],
				"taken_at": get_datetime(a["taken_at"]).replace(tzinfo=None) if a.get("taken_at") else now_datetime(),
				"device": str(a.get("device") or "")[:100], "file_name": file_name, "original_path": rel, "sha256": digest, "bytes": len(raw),
			}).insert(ignore_permissions=True)
		except frappe.DuplicateEntryError:
			frappe.db.rollback()
			s = frappe.get_doc(_SHOT, shot_id)
			return respond({"success": True, "duplicate": True, "shot": _shot_dict(s), "product": website._product_web(s.product)})
		_store(rel, raw)
		photo, _ = website.add_photo(product, raw)  # quick copy; skipped silently when the product already has 8
		if photo:
			s.db_set({"quick_photo": photo.name, "product_photo": photo.name})
		frappe.db.commit()
		return respond({"success": True, "shot": _shot_dict(s), "product": website._product_web(product)})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_product_shots(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		code = website._family(item_code) if item_code and frappe.db.exists("Item", item_code) else None
		if not code:
			return _fail("Product not found.")
		shots = [_shot_dict(s) for s in frappe.get_all(_SHOT, filters={"product": code}, fields=["*"], order_by="creation")]
		outs = [_output_dict(o) for o in frappe.get_all(_OUTPUT, filters={"product": code}, fields=["*"], order_by="creation desc")]
		return respond({"success": True, "product": website._product_web(code), "shots": shots, "outputs": outs})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_review_queue(item_code: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		filters = {"status": "candidate"}
		if item_code:
			filters["product"] = website._family(item_code)
		rows = frappe.get_all(_OUTPUT, filters=filters, fields=["*"], order_by="creation desc", limit=200)
		return respond({"success": True, "items": [_output_dict(o) for o in rows]})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def decide_output(**kwargs: Any) -> dict[str, Any]:
	"""approve: a website picture takes the place of its shot's photo on the product (other channels: marked only).
	approve_add: put it on the product as an extra photo. reject. more: Studios makes new versions (look/prompt)."""
	with as_admin():
		a = _args(kwargs)
		action = str(a.get("action") or "")
		if action not in ("approve", "approve_add", "reject", "more"):
			return _fail("action must be approve, approve_add, reject or more.")
		name = str(a.get("output_id") or "")
		if not frappe.db.exists(_OUTPUT, name):
			return _fail("Picture not found.")
		o = frappe.get_doc(_OUTPUT, name)
		if action in ("approve", "approve_add", "reject") and o.status != "candidate":
			return _fail(f"This picture was already {o.status}.")
		if action in ("approve", "approve_add"):
			on_product = action == "approve_add" or o.channel == "website"
			if on_product:
				shots = [x for x in (o.shot_ids or "").split(",") if x]
				slot = frappe.db.get_value(_SHOT, shots[0], "product_photo") if (shots and action == "approve") else None
				photo, error = website.add_photo(o.product, _read(o.file_path), replace_file=slot or None)
				if error:
					return _fail(error)
				o.photo = photo.name
				if action == "approve" and shots:
					frappe.db.set_value(_SHOT, shots[0], "product_photo", photo.name)
				for s in shots:
					frappe.db.set_value(_SHOT, s, "status", "done")
			o.status = "approved"
		elif action == "reject":
			o.status = "rejected"
		if action != "more":
			o.decided_at = now_datetime()
			o.save(ignore_permissions=True)
		frappe.get_doc({"doctype": _DECISION, "output": o.name, "action": action,
						"look": str(a.get("look") or "")[:60], "prompt": str(a.get("prompt") or "")[:2000]}).insert(ignore_permissions=True)
		frappe.db.commit()
		return respond({"success": True, "output": _output_dict(o), "product": website._product_web(o.product)})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def skip_shot(shot_id: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""No editing needed: the quick copy stays as the product photo."""
	with as_admin():
		sid = str(shot_id or _args(kwargs).get("shot_id") or "")
		if not frappe.db.exists(_SHOT, sid):
			return _fail("Photo not found.")
		frappe.db.set_value(_SHOT, sid, "status", "skipped")
		frappe.db.commit()
		return respond({"success": True, "shot": _shot_dict(frappe.get_doc(_SHOT, sid))})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_picture(kind: str | None = None, id: str | None = None, size: str | None = None, **kwargs: Any) -> Any:
	"""Picture bytes for the app's previews, under /api/ so phones reach it through the shop PC.
	kind: shot | output | photo (a File on a product); size: thumb | view | full."""
	with as_admin():
		px = {"thumb": _THUMB, "view": _VIEW, "full": None}.get(str(size or "thumb"), _THUMB)
		try:
			if kind == "shot":
				rel = frappe.db.get_value(_SHOT, id, "original_path")
				raw = _read(rel) if rel else None
			elif kind == "output":
				rel = frappe.db.get_value(_OUTPUT, id, "file_path")
				raw = _read(rel) if rel else None
			elif kind == "photo":
				url = frappe.db.get_value("File", {"name": id, "is_private": 0}, "file_url")
				raw = open(frappe.get_site_path("public", url.lstrip("/")), "rb").read() if url else None
			else:
				raw = None
		except OSError:
			raw = None
		if not raw:
			return _fail("Picture not found.", 404)
		_send_picture(raw, f"{kind}-{id}.jpg", px)


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_looks(**kwargs: Any) -> dict[str, Any]:
	with as_admin():
		rows = frappe.get_all(_LOOK, fields=["look_name as name", "label", "enabled", "website_background", "prompt", "negative_prompt", "default_for"],
							  order_by="creation")
		for r in rows:
			r["enabled"] = bool(r["enabled"])
			r["default_for"] = [x.strip() for x in (r["default_for"] or "").split(",") if x.strip()]
		return respond({"success": True, "looks": rows})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_look(**kwargs: Any) -> dict[str, Any]:
	with as_admin():
		a = _args(kwargs)
		name = frappe.scrub(str(a.get("name") or "")).replace("_", "-")
		if not name:
			return _fail("A look needs a name.")
		doc = frappe.get_doc(_LOOK, name) if frappe.db.exists(_LOOK, name) else frappe.get_doc({"doctype": _LOOK, "look_name": name})
		for key in ("label", "website_background", "prompt", "negative_prompt"):
			if key in a:
				doc.set(key, str(a[key] or "")[:4000])
		if "enabled" in a:
			doc.enabled = 1 if str(a["enabled"]).lower() in ("1", "true") else 0
		if "default_for" in a:
			v = a["default_for"]
			doc.default_for = ", ".join(v) if isinstance(v, list) else str(v or "")
		doc.save(ignore_permissions=True)
		frappe.db.commit()
		return get_looks()


# ------------------------------------------------------------------------------------------------
# For Studios on the laptop (key required)
# ------------------------------------------------------------------------------------------------


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_pending_shots(limit: Any = None, **kwargs: Any) -> dict[str, Any]:
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		rows = frappe.get_all(_SHOT, filters={"status": "captured"}, fields=["*"], order_by="creation", limit=min(cint(limit) or 50, 200))
		return respond({"success": True, "shots": [{**_shot_dict(s), **_product_info(s.product)} for s in rows]})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def download_shot(shot_id: str | None = None, **kwargs: Any) -> Any:
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		s = frappe.db.get_value(_SHOT, shot_id, ["original_path", "file_name"], as_dict=True) if shot_id else None
		if not s:
			return _fail("Photo not found.", 404)
		try:
			_send_picture(_read(s.original_path), s.file_name, None)
		except OSError:
			return _fail("The original file is missing on the shop server.", 404)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def mark_collected(**kwargs: Any) -> dict[str, Any]:
	"""Studios has a copy it checked against the hash. A wrong hash leaves the shot waiting."""
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		done, wrong = [], []
		for item in _args(kwargs).get("shots") or []:
			sid, sha = str(item.get("shot_id") or ""), str(item.get("sha256") or "").lower()
			row = frappe.db.get_value(_SHOT, sid, ["sha256", "status"], as_dict=True)
			if not row or row.sha256 != sha:
				wrong.append(sid)
				continue
			if row.status == "captured":
				frappe.db.set_value(_SHOT, sid, {"status": "collected", "collected_at": now_datetime()})
			done.append(sid)
		frappe.db.commit()
		return respond({"success": True, "collected": done, "refused": wrong})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def withdraw_output(**kwargs: Any) -> dict[str, Any]:
	"""Studios remade these (the photo was edited): pictures still waiting for approval leave the review list.
	Decided ones are left as they are."""
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		gone = []
		for name in _args(kwargs).get("output_ids") or []:
			if frappe.db.get_value(_OUTPUT, str(name), "status") == "candidate":
				frappe.db.set_value(_OUTPUT, str(name), {"status": "rejected", "decided_at": now_datetime()})
				gone.append(str(name))
		frappe.db.commit()
		return respond({"success": True, "withdrawn": gone})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def upload_output(**kwargs: Any) -> dict[str, Any]:
	"""One edited candidate (body = JPEG). Same output_key twice = the first answer."""
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		a = _args(kwargs)
		key = str(a.get("output_key") or "").strip()
		if not re.fullmatch(r"[A-Za-z0-9_.-]{1,120}", key) or ".." in key:
			return _fail("output_key must be 1-120 letters, digits, -, _ or .")
		if frappe.db.exists(_OUTPUT, key):
			return respond({"success": True, "duplicate": True, "output": _output_dict(frappe.get_doc(_OUTPUT, key))})
		product = str(a.get("product") or "")
		if not frappe.db.exists("Item", product):
			return _fail("Product not found.")
		product = website._family(product)
		channel = str(a.get("channel") or "website")
		if channel not in _CHANNELS:
			return _fail(f"channel must be one of {', '.join(_CHANNELS)}.")
		shots = [s.strip() for s in str(a.get("shot_ids") or "").split(",") if s.strip()]
		if any(frappe.db.get_value(_SHOT, s, "product") != product for s in shots):
			return _fail("A shot in shot_ids does not belong to this product.")
		raw = _body()
		if not raw or not _is_jpeg(raw):
			return _fail("The picture did not arrive as a JPEG.")
		if len(raw) > _MAX_BYTES:
			return _fail("The picture is larger than 25 MB.", 413)
		digest = hashlib.sha256(raw).hexdigest()
		if a.get("sha256") and str(a["sha256"]).lower() != digest:
			return _fail("The picture was damaged on the way (check failed). Send it again.")
		rel = f"studio/outputs/{frappe.scrub(product)}/{frappe.scrub(key)}.jpg"
		_store(rel, raw)
		o = frappe.get_doc({
			"doctype": _OUTPUT, "output_key": key, "product": product, "shot_ids": ",".join(shots), "channel": channel,
			"look": str(a.get("look") or "")[:60], "engine": str(a.get("engine") or "")[:30], "status": "candidate",
			"parent_output": str(a.get("parent_output_id") or "")[:120], "file_path": rel, "sha256": digest,
		}).insert(ignore_permissions=True)
		for s in shots:
			if frappe.db.get_value(_SHOT, s, "status") in ("captured", "collected"):
				frappe.db.set_value(_SHOT, s, "status", "edited")
		frappe.db.commit()
		return respond({"success": True, "output": _output_dict(o)})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_decisions(since: Any = None, **kwargs: Any) -> dict[str, Any]:
	if refused := _refuse_without_key():
		return refused
	with as_admin():
		rows = frappe.get_all(_DECISION, filters={"name": [">", cint(since)]}, fields=["name", "output", "action", "look", "prompt"],
							  order_by="name", limit=500)
		out = [{"seq": cint(r.name), "output_id": r.output, "action": r.action, "look": r.look or "", "prompt": r.prompt or "",
				"product": frappe.db.get_value(_OUTPUT, r.output, "product")} for r in rows]
		return respond({"success": True, "decisions": out, "next": out[-1]["seq"] if out else cint(since)})

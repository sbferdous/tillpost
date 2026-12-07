# Copyright (c) 2026, Tillpost and contributors
"""The website's admin inside the POS (pos/docs/WEBSITE_API.md, version 2): page words, page pictures, messages,
and how the website link is doing. Everything here is stored in the POS and pushed by website_sync; the website
never calls the shop.

Page words are kept exactly like the website keeps them: override rows (lang en/bn/*, a path such as "home",
a JSON value) on top of the website's own starting words, which the shop fetches with GET /content/defaults."""

import copy
import io
import json
import re
from typing import Any

import frappe
from frappe.utils import add_days, cint, get_datetime, now_datetime

from tillpost.api.utils import as_admin, parse_payload, respond

_CONTENT, _MESSAGE = "Tillpost Web Content", "Tillpost Web Message"
_DEFAULTS = ("#", "defaults")  # the website's starting words, cached here so the forms work while the website is unreachable
_D_IMPORTED = "tillpost_web_imported"


def _args(kwargs: dict) -> dict:
	return parse_payload(payload=kwargs if "payload" in kwargs else None, kwargs=kwargs)


def _fail(error: str) -> dict[str, Any]:
	return respond({"success": False, "error": error})


# ------------------------------------------------------------------------------------------------
# Override rows (same rules as the website's src/lib/content.ts)
# ------------------------------------------------------------------------------------------------


def put_row(lang: str, path: str, value: Any) -> None:
	key = f"{lang}|{path}"
	raw = json.dumps(value, ensure_ascii=False)
	if frappe.db.exists(_CONTENT, key):
		frappe.db.set_value(_CONTENT, key, "value", raw)
	else:
		frappe.get_doc({"doctype": _CONTENT, "key": key, "lang": lang, "path": path, "value": raw}).insert(ignore_permissions=True)


def rows() -> list[dict[str, Any]]:
	"""Every page-word override, as the website's POST /content wants them."""
	out = []
	for r in frappe.get_all(_CONTENT, filters={"lang": ["!=", "#"]}, fields=["lang", "path", "value"], order_by="path asc, lang asc"):
		try:
			out.append({"lang": r.lang, "path": r.path, "value": json.loads(r.value)})
		except (TypeError, ValueError):
			continue  # a broken row never breaks the push
	return out


def _get(obj: Any, path: str) -> Any:
	for k in path.split("."):
		if obj is None:
			return None
		obj = obj[int(k)] if isinstance(obj, list) and k.isdigit() and int(k) < len(obj) else obj.get(k) if isinstance(obj, dict) else None
	return obj


def _set(obj: Any, path: str, value: Any) -> None:
	keys = path.split(".")
	for i, k in enumerate(keys[:-1]):
		nxt = obj[int(k)] if isinstance(obj, list) else obj.get(k)
		if not isinstance(nxt, (dict, list)):
			nxt = [] if keys[i + 1].isdigit() else {}
			if isinstance(obj, list):
				while len(obj) <= int(k):
					obj.append(None)
				obj[int(k)] = nxt
			else:
				obj[k] = nxt
		obj = nxt
	last = keys[-1]
	if isinstance(obj, list):
		while len(obj) <= int(last):
			obj.append(None)
		obj[int(last)] = value
	else:
		obj[last] = value


def _merge(base: Any, over: Any) -> Any:
	"""Objects merge onto the defaults (a field the website adds later still shows); lists and words replace."""
	if isinstance(base, dict) and isinstance(over, dict):
		return {**base, **{k: _merge(base.get(k), v) for k, v in over.items()}}
	return base if over is None else over


# ------------------------------------------------------------------------------------------------
# The website's starting words
# ------------------------------------------------------------------------------------------------


def defaults(refresh: bool = False) -> dict | None:
	"""{sections, defaults: {"*", en, bn}, icons, …} from the website, cached in the POS."""
	from tillpost import website_sync

	key = "|".join(_DEFAULTS)
	if (refresh or not frappe.db.exists(_CONTENT, key)) and website_sync._configured():
		try:
			d = website_sync._call("GET", "/content/defaults")
			d.pop("success", None)
			put_row(*_DEFAULTS, d)
			frappe.db.commit()
		except Exception:
			frappe.log_error(title="Website sync: content defaults", message=frappe.get_traceback())
	raw = frappe.db.get_value(_CONTENT, key, "value")
	return json.loads(raw) if raw else None


def _doc(d: dict, lang: str) -> dict:
	"""The words one language shows: the website's defaults with the POS's overrides on top."""
	base = d.get("defaults") or {}
	doc = {**copy.deepcopy(base.get("*") or {}), **copy.deepcopy(base.get(lang) or {})}
	for r in sorted((r for r in rows() if r["lang"] in (lang, "*")), key=lambda r: r["lang"] != "*"):
		_set(doc, r["path"], _merge(_get(doc, r["path"]), r["value"]))
	return doc


def _default_doc(d: dict, lang: str) -> dict:
	base = d.get("defaults") or {}
	return {**copy.deepcopy(base.get("*") or {}), **copy.deepcopy(base.get(lang) or {})}


# ------------------------------------------------------------------------------------------------
# Pictures: a page picture is "media:<id>@<width/height>" (POS file or website upload) or "stock:<id>"
# ------------------------------------------------------------------------------------------------


def site_base() -> str:
	return re.sub(r"/sync/v1/?$", "", str(frappe.conf.get("tillpost_sync_url") or "").rstrip("/"))


def media_file(media_id: str) -> str | None:
	"""The public POS File behind a media id (its file name without .jpg), if the picture lives in the POS."""
	if not re.fullmatch(r"[A-Za-z0-9_-]+", media_id or ""):
		return None
	return frappe.db.get_value("File", {"file_url": f"/files/{media_id}.jpg", "is_private": 0}, "name")


def preview(ref: str) -> dict[str, str]:
	"""How the app shows a picture: a POS photo id (through /api/) or the website's own small copy."""
	base = site_base()
	if ref.startswith("media:"):
		mid = ref[6:].split("@")[0]
		f = media_file(mid)
		if f:
			return {"photo_id": f}
		return {"url": f"{base}/media/u/{mid}-480.webp"} if base else {}
	if ref.startswith("stock:") and base:
		return {"url": f"{base}/img/photo-{ref[6:]}-500.webp"}
	return {}


def refs_in(value: Any) -> set[str]:
	return set(re.findall(r"(?:media|stock):[A-Za-z0-9_-]+(?:@[0-9.]+)?", json.dumps(value)))


def _ref_for_file(file_name: str) -> str | None:
	from PIL import Image

	url = frappe.db.get_value("File", {"name": file_name, "is_private": 0}, "file_url")
	if not url or not url.startswith("/files/") or not url.endswith(".jpg"):
		return None
	with Image.open(frappe.get_site_path("public", url.lstrip("/"))) as im:
		ratio = round(im.width / im.height, 3)
	return f"media:{url[len('/files/'):-4]}@{ratio}"


# ------------------------------------------------------------------------------------------------
# Calls for the POS app
# ------------------------------------------------------------------------------------------------


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_web_status(**kwargs: Any) -> dict[str, Any]:
	"""Is the website linked, when did things last go out, what went wrong lately, how many new messages."""
	from tillpost import website_sync

	with as_admin():
		since = add_days(now_datetime(), -1)
		errors = frappe.get_all("Error Log", filters={"method": ["like", "Website sync:%"], "creation": [">", since]},
								fields=["method", "creation"], order_by="creation desc", limit=5)
		d = defaults()
		return respond({
			"success": True, "linked": website_sync._configured(), "site": site_base(),
			"catalog_at": str(frappe.db.get_default(website_sync._D_CATALOG_AT) or ""),
			"content_at": str(frappe.db.get_default(website_sync._D_CONTENT_AT) or ""),
			"errors": [{"what": e.method.replace("Website sync: ", ""), "at": str(e.creation)} for e in errors],
			"new_messages": frappe.db.count(_MESSAGE, {"status": "new"}),
			"sections": (d or {}).get("sections") or [],
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def publish_now(**kwargs: Any) -> dict[str, Any]:
	"""Send everything that changed now instead of waiting for the next 2-minute run."""
	from tillpost import website_sync

	with as_admin():
		if not website_sync._configured():
			return _fail("The website link is off: the shop can't reach the website yet.")
		frappe.enqueue("tillpost.website_sync.run", queue="short", job_id="tillpost-website-sync-now", deduplicate=True)
		return respond({"success": True})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_web_content(section: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""One page's words in both languages (defaults with the POS's changes), plus picture previews and icon names."""
	with as_admin():
		d = defaults(refresh=str(kwargs.get("refresh") or "") in ("1", "true"))
		if not d:
			return _fail("The website's page words haven't reached the shop yet. They come with the first website sync.")
		meta = next((s for s in d.get("sections") or [] if s.get("key") == section), None)
		if not meta:
			return _fail("No such page section.")
		en, bn = _doc(d, "en").get(section), _doc(d, "bn").get(section)
		return respond({
			"success": True, "section": meta, "en": en, "bn": None if meta.get("shared") else bn,
			"icons": d.get("icons") or [], "previews": {r: preview(r) for r in refs_in([en, bn])},
		})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_web_content(**kwargs: Any) -> dict[str, Any]:
	"""Save one page's words: `en` and `bn` are the whole section as the app shows it (shared sections: `en` only)."""
	with as_admin():
		a = _args(kwargs)
		d = defaults()
		section = str(a.get("section") or "")
		meta = next((s for s in (d or {}).get("sections") or [] if s.get("key") == section), None)
		if not meta:
			return _fail("No such page section.")
		langs = [("*", a.get("en"))] if meta.get("shared") else [("en", a.get("en")), ("bn", a.get("bn"))]
		for lang, value in langs:
			if not isinstance(value, dict):
				return _fail("The page words did not arrive whole. Nothing was saved.")
		for lang, value in langs:
			for n in frappe.get_all(_CONTENT, filters={"lang": lang, "path": ["like", f"{section}%"]}, fields=["name", "path"]):
				if n.path == section or n.path.startswith(section + "."):
					frappe.delete_doc(_CONTENT, n.name, ignore_permissions=True)
			default = _default_doc(d, "en" if lang == "*" else lang).get(section)
			if json.dumps(value, sort_keys=True) != json.dumps(default, sort_keys=True):  # equal to the default = no override
				put_row(lang, section, value)
		frappe.db.commit()
		return get_web_content(section=section)


@frappe.whitelist(methods=["POST"], allow_guest=True)
def add_web_picture(**kwargs: Any) -> dict[str, Any]:
	"""A page picture: a new upload (`image_base64`) or an existing product photo (`photo_id`). Returns its reference."""
	import base64

	from PIL import Image, ImageOps

	with as_admin():
		a = _args(kwargs)
		if a.get("photo_id"):
			ref = _ref_for_file(str(a["photo_id"]))
			return respond({"success": True, "ref": ref, "preview": preview(ref)}) if ref else _fail("Photo not found.")
		try:
			img = ImageOps.exif_transpose(Image.open(io.BytesIO(base64.b64decode(str(a.get("image_base64") or ""))))).convert("RGB")
			img.thumbnail((1600, 1600))
			out = io.BytesIO()
			img.save(out, "JPEG", quality=85, optimize=True)
		except Exception:
			return _fail("That file is not a picture the shop can use.")
		f = frappe.get_doc({"doctype": "File", "file_name": f"web-{frappe.generate_hash(length=10)}.jpg", "content": out.getvalue(),
							"is_private": 0}).insert(ignore_permissions=True)
		frappe.db.commit()
		ref = _ref_for_file(f.name)
		return respond({"success": True, "ref": ref, "preview": preview(ref)})


@frappe.whitelist(methods=["GET"], allow_guest=True)
def get_web_messages(status: str | None = None, **kwargs: Any) -> dict[str, Any]:
	with as_admin():
		st = status if status in ("new", "answered") else None
		rows_ = frappe.get_all(_MESSAGE, filters={"status": st} if st else {"status": ["!=", "deleted"]},
							   fields=["msg_id", "received_at", "sender_name", "phone", "email", "message", "product", "lang", "status"],
							   order_by="received_at desc", limit=200)
		for r in rows_:
			r["received_at"] = str(r["received_at"] or "")
		return respond({"success": True, "messages": rows_})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def set_web_message(**kwargs: Any) -> dict[str, Any]:
	"""new | answered | deleted; the website is told on the next sync."""
	with as_admin():
		a = _args(kwargs)
		mid, status = str(a.get("msg_id") or ""), str(a.get("status") or "")
		if status not in ("new", "answered", "deleted") or not frappe.db.exists(_MESSAGE, mid):
			return _fail("Message not found.")
		frappe.db.set_value(_MESSAGE, mid, {"status": status, "status_sent": 0})
		frappe.db.commit()
		return get_web_messages()


def store_message(item: dict) -> None:
	"""A contact-form message from the website's inbox (called by website_sync.pull_inbox)."""
	m = item.get("message") or {}
	if frappe.db.exists(_MESSAGE, item["id"]):
		return
	at = str(item.get("created_at") or "").replace("T", " ").rstrip("Z")
	if at:  # the website keeps UTC; the shop shows its own time (Dhaka), like sale times
		from frappe.utils.data import convert_utc_to_system_timezone
		at = convert_utc_to_system_timezone(get_datetime(at)).replace(tzinfo=None)
	frappe.get_doc({
		"doctype": _MESSAGE, "msg_id": item["id"], "received_at": at or now_datetime(),
		"sender_name": str(m.get("name") or "")[:140], "phone": str(m.get("phone") or "")[:40], "email": str(m.get("email") or "")[:140],
		"message": str(m.get("text") or "")[:4000], "product": str(m.get("product") or "")[:140], "lang": str(m.get("lang") or "")[:5],
		"status": "new", "status_sent": 1,
	}).insert(ignore_permissions=True)


def import_once() -> None:
	"""First link with the website: take over its page words and collections (GET /export), keeping anything the POS
	already has for the same place. Runs once; afterwards the POS is the only place the website is edited."""
	from tillpost import website_sync
	from tillpost.api import website

	if frappe.db.get_default(_D_IMPORTED):
		return
	ex = website_sync._call("GET", "/export")
	for r in ex.get("overrides") or []:
		lang, path = str(r.get("lang") or ""), str(r.get("path") or "")
		if lang in ("en", "bn", "*") and path and not frappe.db.exists(_CONTENT, f"{lang}|{path}"):
			put_row(lang, path, r.get("value"))
	for c in ex.get("collections") or []:
		slug = str(c.get("slug") or "").strip()
		if not slug or frappe.db.exists(website._COLLECTION, slug):
			continue
		doc = frappe.get_doc({"doctype": website._COLLECTION, **{k: c.get(k) for k in website._COLLECTION_FIELDS if c.get(k) is not None}})
		doc.visible = 1 if c.get("visible", True) else 0
		doc.name_en = doc.name_en or slug
		doc.insert(ignore_permissions=True)
	frappe.db.set_default(_D_IMPORTED, str(now_datetime()))
	frappe.db.commit()

# Copyright (c) 2026, Tillpost and contributors
"""The shop's side of the website (website/Tillpost Website Vault/2 Architecture/Sync API.md).

The website lives on Cloudflare and never calls the shop: this job, run by the scheduler every 2 minutes,
1. pulls waiting orders/enquiries and feeds orders into the POS (website._create_order), then acknowledges them,
2. uploads new photos and pushes the whole catalog (when it changed, or every 10 minutes),
3. pushes the status of web orders that changed.
It does nothing until site_config has `tillpost_sync_url` (…/sync/v1) and `tillpost_shop_key`.
Exact stock counts, buying prices, suppliers and barcodes never leave the shop."""

import hashlib
import io
import json
import os
from datetime import timezone
from zoneinfo import ZoneInfo

import frappe
import requests
from frappe.utils import add_to_date, get_datetime, get_system_timezone, now_datetime

from tillpost.api import web_admin, website
from tillpost.api.utils import as_admin

_WIDTHS = (480, 960, 1600)
_FEW = 2  # this many pieces or fewer shows as "few left"
_CATALOG_EVERY_MIN = 10
_D_CATALOG_AT, _D_CATALOG_HASH, _D_STATUS_AT = "tillpost_sync_catalog_at", "tillpost_sync_catalog_hash", "tillpost_sync_status_at"
_D_COLLECTIONS_HASH = "tillpost_sync_collections_hash"
_D_CONTENT_HASH, _D_CONTENT_AT = "tillpost_sync_content_hash", "tillpost_sync_content_at"
_D_MEDIA_HASH = "tillpost_sync_media_hash"


class SyncError(Exception):
	pass


def _configured() -> bool:
	return bool(frappe.conf.get("tillpost_sync_url") and frappe.conf.get("tillpost_shop_key"))


def _call(method: str, path: str, body: dict | None = None, raw: bytes | None = None) -> dict:
	"""One call to the website's sync API. Tests replace this function with a fake website."""
	headers = {"X-Tillpost-Shop-Key": frappe.conf.get("tillpost_shop_key")}
	if raw is not None:
		headers["Content-Type"] = "image/webp"
	r = requests.request(
		method, frappe.conf.get("tillpost_sync_url").rstrip("/") + path, headers=headers, json=body, data=raw, timeout=30
	)
	try:
		answer = r.json()
	except ValueError:
		raise SyncError(f"{method} {path}: HTTP {r.status_code}") from None
	if not answer.get("success"):
		raise SyncError(f"{method} {path}: {answer.get('error') or r.status_code}")
	return answer


def _utc(value) -> str:
	"""Shop (Dhaka) time → UTC like 2026-11-12T11:12:40Z."""
	local = get_datetime(value).replace(tzinfo=ZoneInfo(get_system_timezone()))
	return local.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def stock_word(available: float) -> str:
	return "out" if available <= 0 else "few" if available <= _FEW else "in"


def run() -> None:
	"""Scheduler entry point. Each step fails alone and is retried on the next run."""
	if not _configured():
		return
	for step in (pull_inbox, push_media, push_collections, push_content, push_catalog, push_statuses, push_message_statuses):
		try:
			step()
		except Exception:
			frappe.db.rollback()
			frappe.log_error(title=f"Website sync: {step.__name__}", message=frappe.get_traceback())


# ------------------------------------------------------------------------------------------------
# 1. Inbox: orders and enquiries
# ------------------------------------------------------------------------------------------------


def _result(item: dict) -> dict | None:
	"""What happened to one inbox item; None = try again next run (nothing is acknowledged)."""
	if item.get("kind") != "order":
		if item.get("kind") == "message":
			with as_admin():
				web_admin.store_message(item)  # shown in the POS: Website → Messages
		return {"id": item["id"], "result": "received"}
	if not hasattr(frappe.local, "response"):
		frappe.local.response = frappe._dict()  # the scheduler has no HTTP response; the order code writes to one
	with as_admin():
		res = website._create_order(item.get("order") or {})
	if res.get("success"):
		o = res["order"]
		return {"id": item["id"], "result": "accepted", "order": {k: o[k] for k in ("web_order_id", "status", "total", "delivery_charge")}}
	if str(res.get("error") or "").startswith("Could not save the order"):
		return None  # the POS itself failed (a lock, a restart): the same web_order_id is safe to retry
	out = {"id": item["id"], "result": "rejected", "error": res.get("error") or "Rejected"}
	if res.get("unavailable"):
		out["unavailable"] = [{"item_code": u["item_code"], "stock": stock_word(u["available"])} for u in res["unavailable"]]
	return out


def pull_inbox() -> int:
	done = 0
	for _ in range(10):  # at most 500 items per run
		box = _call("GET", "/inbox?limit=50")
		results = [r for r in map(_result, box.get("items") or []) if r]
		if results:
			_call("POST", "/inbox/ack", {"results": results})
			done += len(results)
		if not box.get("more") or not results:
			break
	return done


# ------------------------------------------------------------------------------------------------
# 2. Photos and catalog
# ------------------------------------------------------------------------------------------------


def _photo_id(url: str) -> str:
	return os.path.splitext(os.path.basename(url))[0]


def _photo_path(url: str) -> str:
	return frappe.get_site_path("public", url.lstrip("/"))


def _webp(path: str, width: int) -> bytes:
	from PIL import Image

	img = Image.open(path)
	if img.width > width:  # never enlarged; a narrow photo goes up at its own size
		img = img.resize((width, round(img.height * width / img.width)), Image.LANCZOS)
	out = io.BytesIO()
	img.convert("RGB").save(out, "WEBP", quality=80, method=6)
	return out.getvalue()


def build_catalog() -> dict:
	"""The website's catalog shape: stock as a word, photos with id and size, UTC times."""
	from PIL import Image

	with as_admin():
		products = website._catalog()
	for p in products:
		photos = []
		for url in p["photos"]:
			try:
				with Image.open(_photo_path(url)) as im:
					photos.append({"id": _photo_id(url), "w": im.width, "h": im.height, "_url": url})
			except OSError:
				continue  # a file missing on disk: the product shows without it
		p["photos"] = photos
		p["modified"] = _utc(p["modified"])
		for v in p["variants"]:
			v["stock"] = stock_word(v.pop("available"))
	return {"categories": sorted({p["category"] for p in products}), "products": products}


def _upload_photos(products: list[dict]) -> None:
	urls = {ph["id"]: ph["_url"] for p in products for ph in p["photos"]}
	if not urls:
		return
	for miss in _call("POST", "/photos/check", {"photo_ids": sorted(urls)}).get("missing") or []:
		if miss["photo_id"] in urls:
			for w in miss.get("widths") or _WIDTHS:
				_call("PUT", f"/photos/{miss['photo_id']}/{w}", raw=_webp(_photo_path(urls[miss["photo_id"]]), w))


def push_catalog(force: bool = False) -> bool:
	"""Push when the catalog changed or every 10 minutes. Returns True when pushed."""
	catalog = build_catalog()
	digest = hashlib.sha256(json.dumps(catalog, sort_keys=True, default=str).encode()).hexdigest()
	last_at = frappe.db.get_default(_D_CATALOG_AT)
	fresh = last_at and get_datetime(last_at) > add_to_date(now_datetime(), minutes=-_CATALOG_EVERY_MIN)
	if not force and fresh and digest == frappe.db.get_default(_D_CATALOG_HASH):
		return False
	if not catalog["products"] and not frappe.db.get_default(_D_CATALOG_HASH):
		return False  # nothing online yet. Taking every product offline later needs confirm_shrink from a person.
	_upload_photos(catalog["products"])
	for p in catalog["products"]:
		for ph in p["photos"]:
			ph.pop("_url")
	_call("POST", "/catalog", {"generated_at": _utc(now_datetime()), **catalog})  # a refused shrink raises: logged, a person decides
	frappe.db.set_default(_D_CATALOG_AT, str(now_datetime()))
	frappe.db.set_default(_D_CATALOG_HASH, digest)
	frappe.db.commit()
	return True


def push_collections(force: bool = False) -> bool:
	"""The whole list, only when it changed. Never sends an empty list (that would hide every collection online)."""
	with as_admin():
		web_admin.import_once()
		items = website.collections()
	if not items:
		return False
	digest = hashlib.sha256(json.dumps(items, sort_keys=True, default=str).encode()).hexdigest()
	if not force and digest == frappe.db.get_default(_D_COLLECTIONS_HASH):
		return False
	_call("POST", "/collections", {"collections": items})
	frappe.db.set_default(_D_COLLECTIONS_HASH, digest)
	frappe.db.commit()
	return True


def push_content(force: bool = False) -> bool:
	"""Page words: every override row, only when they changed. The first link takes the website's words over first."""
	with as_admin():
		web_admin.import_once()
		web_admin.defaults()  # cache the website's starting words for the POS forms
		overrides = web_admin.rows()
	digest = hashlib.sha256(json.dumps(overrides, sort_keys=True, default=str).encode()).hexdigest()
	if not force and digest == frappe.db.get_default(_D_CONTENT_HASH):
		return False
	_call("POST", "/content", {"overrides": overrides})
	frappe.db.set_default(_D_CONTENT_HASH, digest)
	frappe.db.set_default(_D_CONTENT_AT, str(now_datetime()))
	frappe.db.commit()
	return True


def push_media() -> int:
	"""Page pictures that live in the POS (used by page words or collections) go up before the words that show them."""
	with as_admin():
		refs = web_admin.refs_in([web_admin.rows(), website.collections()])
		files = {}
		for ref in refs:
			if ref.startswith("media:"):
				mid = ref[6:].split("@")[0]
				f = web_admin.media_file(mid)
				if f:
					files[mid] = frappe.db.get_value("File", f, "file_url")
	digest = hashlib.sha256(json.dumps(files, sort_keys=True).encode()).hexdigest()
	if not files or digest == frappe.db.get_default(_D_MEDIA_HASH):
		return 0  # nothing new: no check call every 2 minutes (the website's storage counts every lookup)
	sent = 0
	for miss in _call("POST", "/media/check", {"media_ids": sorted(files)}).get("missing") or []:
		mid = miss.get("media_id") or miss.get("photo_id")
		if mid in files:
			for w in miss.get("widths") or _WIDTHS:
				_call("PUT", f"/media/{mid}/{w}", raw=_webp(_photo_path(files[mid]), w))
			sent += 1
	frappe.db.set_default(_D_MEDIA_HASH, digest)
	frappe.db.commit()
	return sent


def push_message_statuses() -> int:
	"""Messages marked answered or deleted in the POS."""
	with as_admin():
		todo = frappe.get_all(web_admin._MESSAGE, filters={"status_sent": 0}, fields=["msg_id", "status"], limit=500)
	if not todo:
		return 0
	_call("POST", "/messages/status", {"items": [{"id": t.msg_id, "status": t.status} for t in todo]})
	for t in todo:
		frappe.db.set_value(web_admin._MESSAGE, t.msg_id, "status_sent", 1)
	frappe.db.commit()
	return len(todo)


# ------------------------------------------------------------------------------------------------
# 3. Order statuses
# ------------------------------------------------------------------------------------------------


def push_statuses() -> int:
	started = str(now_datetime())
	since = frappe.db.get_default(_D_STATUS_AT) or "2000-01-01"
	names = frappe.get_all(
		"Sales Order", filters={"tillpost_web_order_id": ["is", "set"], "modified": [">", since]}, pluck="name", order_by="modified"
	)
	if names:
		orders = []
		for name in names:
			o = website._order_dict(name)
			orders.append({
				**{k: o[k] for k in ("web_order_id", "status", "total", "delivery_charge", "note", "lines")},
				"updated_at": _utc(frappe.db.get_value("Sales Order", name, "modified")),
			})
		_call("POST", "/orders/status", {"orders": orders})
	frappe.db.set_default(_D_STATUS_AT, started)
	frappe.db.commit()
	return len(names)

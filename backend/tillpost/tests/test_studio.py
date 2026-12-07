# Copyright (c) 2026, Tillpost and contributors
"""Tillpost Studios: originals kept untouched, quick copy on the product, key for the laptop, approve replaces the quick copy."""

import hashlib
import io
import os
import shutil
import uuid
from unittest.mock import patch

import frappe
from frappe.tests.utils import FrappeTestCase

from tillpost.api import studio
from tillpost.api import website as web
from tillpost.api.listing import create_packet

KEY = "test-studio-key"


def jpeg(colour=(200, 30, 40), size=(2400, 3000)) -> bytes:
	from PIL import Image

	out = io.BytesIO()
	Image.new("RGB", size, colour).save(out, "JPEG", quality=90)
	return out.getvalue()


class TestStudio(FrappeTestCase):
	def setUp(self):
		frappe.conf[studio._KEY_CONF] = KEY
		self.addCleanup(lambda: frappe.conf.pop(studio._KEY_CONF, None))
		self.key = patch.object(studio, "_presented_key", return_value=KEY)
		self.key.start()
		self.addCleanup(self.key.stop)

		tag = frappe.generate_hash(length=5)
		group = frappe.get_doc({"doctype": "Item Group", "item_group_name": f"Studio Cat {tag}", "parent_item_group": "All Item Groups"}).insert(ignore_permissions=True).name
		r = create_packet(name=f"Studio Kurti {tag}", item_group=group, selling_price=900, buying_price=500, lines=[
			{"size": "", "colour": "Red", "qty": 1}, {"size": "", "colour": "Blue", "qty": 1}])
		self.assertTrue(r["success"], r)
		self.family = r["packet"]["item_code"]
		self.red = next(p["item_code"] for p in r["packet"]["pieces"] if p["colour"] == "Red")
		self.addCleanup(self._clean)

	def _clean(self):
		for dt in (studio._DECISION, studio._OUTPUT, studio._SHOT):
			field = "output" if dt == studio._DECISION else "product"
			if dt == studio._DECISION:
				outs = frappe.get_all(studio._OUTPUT, filters={"product": self.family}, pluck="name")
				for n in frappe.get_all(dt, filters={"output": ["in", outs or ["-"]]}, pluck="name"):
					frappe.delete_doc(dt, n, force=True, ignore_permissions=True)
			else:
				for n in frappe.get_all(dt, filters={field: self.family}, pluck="name"):
					frappe.delete_doc(dt, n, force=True, ignore_permissions=True)
		for f in frappe.get_all("File", filters={"attached_to_doctype": "Item", "attached_to_name": self.family}, pluck="name"):
			frappe.delete_doc("File", f, force=True, ignore_permissions=True)
		for sub in ("originals", "outputs"):
			shutil.rmtree(frappe.get_site_path("private", "studio", sub, frappe.scrub(self.family)), ignore_errors=True)
		frappe.db.commit()

	def _shot(self, raw=None, **extra):
		raw = raw or jpeg()
		args = {"shot_id": str(uuid.uuid4()), "item_code": self.red, "kind": "whole", "sha256": hashlib.sha256(raw).hexdigest(), **extra}
		with patch.object(studio, "_body", return_value=raw):
			return studio.upload_shot(**args), args, raw

	def _output(self, shot_ids, channel="website", raw=None, key=None):
		raw = raw or jpeg((20, 120, 60), (1600, 2000))
		with patch.object(studio, "_body", return_value=raw):
			return studio.upload_output(output_key=key or f"out-{uuid.uuid4()}", product=self.family, shot_ids=",".join(shot_ids),
										channel=channel, look="plain-dark", engine="local", sha256=hashlib.sha256(raw).hexdigest())

	def test_shot_keeps_original_and_puts_quick_copy_on_product(self):
		r, args, raw = self._shot()
		self.assertTrue(r["success"], r)
		s = frappe.get_doc(studio._SHOT, args["shot_id"])
		self.assertEqual(s.product, self.family, "photos live on the family, not the colour")
		self.assertEqual(studio._read(s.original_path), raw, "original stored byte for byte")
		self.assertFalse(os.access(frappe.get_site_path("private", s.original_path), os.W_OK), "original is read-only")
		photos = r["product"]["photos"]
		self.assertEqual(len(photos), 1)
		self.assertTrue(photos[0]["cover"])
		self.assertEqual(s.quick_photo, photos[0]["id"])
		self.assertRegex(s.file_name, r"-o01-[0-9a-f]{6}\.jpg$")
		self.assertIn(frappe.scrub(f"Studio Kurti").replace("_", "-"), s.file_name)

	def test_same_shot_twice_stores_once(self):
		r1, args, raw = self._shot()
		with patch.object(studio, "_body", return_value=raw):
			r2 = studio.upload_shot(**args)
		self.assertTrue(r2["duplicate"])
		self.assertEqual(frappe.db.count(studio._SHOT, {"product": self.family}), 1)
		self.assertEqual(len(r2["product"]["photos"]), 1)

	def test_damaged_or_not_a_picture_is_refused(self):
		r, _, _ = self._shot(sha256="0" * 64)
		self.assertFalse(r["success"])
		r, _, _ = self._shot(raw=b"not a jpeg at all")
		self.assertFalse(r["success"])
		self.assertEqual(frappe.db.count(studio._SHOT, {"product": self.family}), 0)

	def test_laptop_calls_need_the_key(self):
		self.key.stop()
		with patch.object(studio, "_presented_key", return_value="wrong"):
			self.assertFalse(studio.get_pending_shots()["success"])
			self.assertFalse(studio.get_decisions()["success"])
		frappe.conf.pop(studio._KEY_CONF)
		with patch.object(studio, "_presented_key", return_value=""):
			self.assertFalse(studio.get_pending_shots()["success"], "no key configured = Studios off")
		frappe.conf[studio._KEY_CONF] = KEY
		self.key.start()

	def test_collect_checks_the_hash(self):
		_, args, raw = self._shot()
		mine = [s for s in studio.get_pending_shots(limit=200)["shots"] if s["shot_id"] == args["shot_id"]]
		self.assertEqual(len(mine), 1)
		self.assertEqual(mine[0]["product"], self.family)
		r = studio.mark_collected(payload={"shots": [{"shot_id": args["shot_id"], "sha256": "bad"}]})
		self.assertEqual(r["refused"], [args["shot_id"]])
		r = studio.mark_collected(payload={"shots": [{"shot_id": args["shot_id"], "sha256": args["sha256"]}]})
		self.assertEqual(r["collected"], [args["shot_id"]])
		self.assertEqual(frappe.db.get_value(studio._SHOT, args["shot_id"], "status"), "collected")

	def test_approve_replaces_quick_copy_keeps_cover_and_original(self):
		_, a1, raw1 = self._shot()
		self._shot()  # a second photo: the first stays the cover
		quick = frappe.db.get_value(studio._SHOT, a1["shot_id"], "quick_photo")
		out = self._output([a1["shot_id"]])
		self.assertTrue(out["success"], out)
		self.assertEqual(frappe.db.get_value(studio._SHOT, a1["shot_id"], "status"), "edited")
		queue = studio.get_review_queue(item_code=self.red)["items"]
		self.assertEqual([i["output_id"] for i in queue], [out["output"]["output_id"]])
		self.assertEqual(queue[0]["replaces_photo_id"], quick)

		r = studio.decide_output(payload={"output_id": out["output"]["output_id"], "action": "approve"})
		self.assertTrue(r["success"], r)
		photos = r["product"]["photos"]
		self.assertEqual(len(photos), 2, "replaced, not added")
		self.assertNotIn(quick, [p["id"] for p in photos])
		self.assertEqual(photos[0]["id"], r["output"]["output_id"] and frappe.db.get_value(studio._OUTPUT, out["output"]["output_id"], "photo"))
		self.assertTrue(photos[0]["cover"], "took the cover's place")
		s = frappe.get_doc(studio._SHOT, a1["shot_id"])
		self.assertEqual(studio._read(s.original_path), raw1, "original untouched")
		self.assertEqual(s.status, "done")
		self.assertFalse(studio.decide_output(payload={"output_id": out["output"]["output_id"], "action": "reject"})["success"], "decided once")

	def test_approve_add_reject_more_and_decisions_feed(self):
		_, a1, _ = self._shot()
		since = studio.get_decisions()["next"]
		o1, o2, o3 = (self._output([a1["shot_id"]], channel="post")["output"]["output_id"] for _ in range(3))
		self.assertTrue(studio.decide_output(payload={"output_id": o1, "action": "approve_add"})["success"])
		self.assertTrue(studio.decide_output(payload={"output_id": o2, "action": "reject"})["success"])
		self.assertTrue(studio.decide_output(payload={"output_id": o3, "action": "more", "look": "marble-luxe", "prompt": "add jasmine"})["success"])
		self.assertEqual(len(web._photos(self.family)), 2, "quick copy + the added scene")
		self.assertEqual(frappe.db.get_value(studio._OUTPUT, o3, "status"), "candidate", "more keeps it in review")
		feed = studio.get_decisions(since=since)
		self.assertEqual([(d["output_id"], d["action"]) for d in feed["decisions"]], [(o1, "approve_add"), (o2, "reject"), (o3, "more")])
		self.assertEqual(feed["decisions"][2]["prompt"], "add jasmine")
		self.assertEqual(studio.get_decisions(since=feed["next"])["decisions"], [])

	def test_output_twice_and_wrong_product_shot(self):
		_, a1, _ = self._shot()
		r1 = self._output([a1["shot_id"]], key="same-key-" + self.family)
		r2 = self._output([a1["shot_id"]], key="same-key-" + self.family)
		self.assertTrue(r2.get("duplicate"))
		self.assertFalse(self._output(["no-such-shot"])["success"])

	def test_shoot_list_filters(self):
		mine = lambda f: [p for p in studio.get_shoot_list(filter=f, search=self.family)["products"] if p["product"] == self.family]
		self.assertEqual(len(mine("no_photo")), 1)
		_, a1, _ = self._shot()
		self.assertEqual(mine("no_photo"), [])
		self.assertEqual(mine("all")[0]["shots"], 1)
		self._output([a1["shot_id"]])
		self.assertEqual(mine("waiting_review")[0]["waiting_review"], 1)

	def test_looks_seeded_and_editable(self):
		names = [l["name"] for l in studio.get_looks()["looks"]]
		for n in ("plain-dark", "heritage-wood", "marble-luxe"):
			self.assertIn(n, names)
		r = studio.save_look(payload={"name": "Test Look X", "label": "Test", "prompt": "on jute", "default_for": ["Saree"]})
		look = next(l for l in r["looks"] if l["name"] == "test-look-x")
		self.assertEqual(look["default_for"], ["Saree"])
		frappe.delete_doc(studio._LOOK, "test-look-x", force=True, ignore_permissions=True)
		frappe.db.commit()

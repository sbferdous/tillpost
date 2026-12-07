# Copyright (c) 2026, Tillpost and contributors
"""Tillpost Studios starts with the looks Studios already has (its studio.yaml, 16 Nov 2026); the owner edits them in the POS."""

import frappe

NEGATIVE = ("person, people, hands, model, mannequin, text, watermark, logo, letters, frame, border, cartoon, illustration, "
			"painting, 3d render, blurry, lowres, oversaturated, harsh flash, duplicate fabric, extra cloth, deformed")
LOOKS = [
	("plain-dark", "Plain dark (website)", "#2b2122,#140f10", "", ""),
	("heritage-wood", "Heritage wood", "#5a3b28,#2a1a12",
	 "top-down flat lay product photograph, {thing} lying on a dark carved teak wood table, a few marigold petals and jasmine buds "
	 "scattered near the edges, soft window light from the left, gentle natural shadows, luxury Bengali fashion editorial, high detail, photorealistic",
	 "Saree"),
	("marble-luxe", "Marble luxe", "#f3f0eb,#d9d4cc",
	 "top-down flat lay product photograph, {thing} on a white Carrara marble surface with soft grey veins, two thin gold bangles and a "
	 "small brass bowl at the corner, bright diffused daylight, soft shadows, minimal luxury fashion catalogue, photorealistic",
	 "Saree, Three-Piece, Kurti, Kameez, Abaya, Hijab, Undergarment, Other"),
	("linen-natural", "Natural linen", "#e8dccb,#c9b79f",
	 "top-down flat lay product photograph, {thing} on natural beige linen cloth with soft folds, a sprig of dried pampas grass and a "
	 "cotton flower near the edge, airy morning light, soft shadows, calm handmade aesthetic, photorealistic",
	 "Three-Piece, Kurti, Kameez, Abaya, Hijab, Other"),
	("festive-wine", "Festive wine", "#5c1a22,#2a0a0e",
	 "top-down flat lay product photograph, {thing} on deep wine red velvet fabric, a small lit brass diya and a few red rose petals near "
	 "the corner, warm golden glow, rich soft shadows, festive Eid and Puja fashion editorial, photorealistic",
	 ""),
]


def execute():
	frappe.reload_doc("tillpost", "doctype", "tillpost_studio_look")
	for name, label, bg, prompt, default_for in LOOKS:
		if not frappe.db.exists("Tillpost Studio Look", name):
			frappe.get_doc({"doctype": "Tillpost Studio Look", "look_name": name, "label": label, "enabled": 1, "website_background": bg,
							"prompt": prompt, "negative_prompt": NEGATIVE if prompt else "", "default_for": default_for}).insert(ignore_permissions=True)

# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Category-based dynamic size management for Tillpost.

Provides persistent, data-driven size profiles and category assignments.
Zero hardcoded category logic. Fully customizable by administrators.
"""

from typing import Any
import json
import frappe
from frappe.utils import cstr
from tillpost.api.utils import respond, parse_payload, as_admin

CONFIG_KEY = "tillpost_size_profiles"

# Canonical alias mapping for standard sizes (case-insensitive lookup).
# Maps abbreviations / alternate names to their canonical human-readable label.
CANONICAL_SIZE_ALIASES: dict[str, str] = {
	"XS": "Extra Small",
	"EXTRA SMALL": "Extra Small",
	"S": "Small",
	"SMALL": "Small",
	"M": "Medium",
	"MEDIUM": "Medium",
	"L": "Large",
	"LARGE": "Large",
	"XL": "Extra Large",
	"EXTRA LARGE": "Extra Large",
	"XXL": "2XL",
	"2XL": "2XL",
	"XXXL": "3XL",
	"3XL": "3XL",
	"FS": "Free Size",
	"FREE SIZE": "Free Size",
	"FREE": "Free Size",
}

CANONICAL_ABBR_MAP: dict[str, str] = {
	"Extra Small": "XS",
	"Small": "S",
	"Medium": "M",
	"Large": "L",
	"Extra Large": "XL",
	"2XL": "XXL",
	"3XL": "3XL",
	"Free Size": "FS",
}

DEFAULT_INITIAL_PROFILES: dict[str, list[str]] = {
	"General Clothing": [
		"Extra Small",
		"Small",
		"Medium",
		"Large",
		"Extra Large",
		"2XL",
		"3XL",
	],
	"Trousers / Pants": [
		"28 inch",
		"30 inch",
		"32 inch",
		"34 inch",
		"35 inch",
		"36 inch",
		"38 inch",
		"40 inch",
		"42 inch",
		"44 inch",
		"45 inch",
		"46 inch",
	],
	"Bra": [
		"32B",
		"34B",
		"34C",
		"36B",
		"36C",
	],
	"Free Size Only": [
		"Free Size",
	],
}

DEFAULT_CATEGORY_ASSIGNMENTS: dict[str, str] = {
	# Root groups: items not yet filed under a category fall back to standard apparel sizes.
	"All Item Groups": "General Clothing",
	"All": "General Clothing",
	"Pant": "Trousers / Pants",
	"Pants": "Trousers / Pants",
	"Bra": "Bra",
	"Panty": "General Clothing",
	"Saree": "Free Size Only",
	"Kurti": "General Clothing",
	"Kameez": "General Clothing",
	"3 Piece": "General Clothing",
	"Three Piece": "General Clothing",
	"Shirt": "General Clothing",
	"1 Piece": "General Clothing",
	"2 Piece": "General Clothing",
	"Western Clothes": "General Clothing",
}


def canonicalize_size(size_str: str) -> str:
	"""Resolve a size string to its canonical display label."""
	cleaned = (size_str or "").strip()
	if not cleaned:
		return ""
	upper = cleaned.upper()
	return CANONICAL_SIZE_ALIASES.get(upper, cleaned)


def get_canonical_abbr(size_str: str) -> str:
	"""Get standard abbreviation for a size string."""
	canon = canonicalize_size(size_str)
	if canon in CANONICAL_ABBR_MAP:
		return CANONICAL_ABBR_MAP[canon]
	cleaned = canon.replace(" ", "")
	return cleaned[:4].upper()


def get_size_profiles_config() -> dict[str, Any]:
	"""Retrieve persistent size profiles and category assignments from Frappe system defaults.

	If uninitialized, seeds default profiles and persists them.
	"""
	raw = frappe.db.get_default(CONFIG_KEY)
	if raw:
		try:
			data = json.loads(raw) if isinstance(raw, str) else raw
			if isinstance(data, dict) and "profiles" in data and "category_profiles" in data:
				return data
		except Exception:
			pass

	# Initialize default data-driven profiles
	initial_config: dict[str, Any] = {
		"profiles": {
			name: [canonicalize_size(s) for s in sizes]
			for name, sizes in DEFAULT_INITIAL_PROFILES.items()
		},
		"category_profiles": dict(DEFAULT_CATEGORY_ASSIGNMENTS),
	}
	save_size_profiles_config(initial_config)
	return initial_config


def save_size_profiles_config(config: dict[str, Any]) -> None:
	"""Persist size profiles configuration to Frappe system defaults."""
	with as_admin():
		frappe.db.set_default(CONFIG_KEY, json.dumps(config))
		frappe.db.commit()


def get_category_profile(category: str, fallback_to_default: bool = False) -> str | None:
	"""Return the profile name assigned to the given category, or None if unassigned."""
	if not category:
		return None
	config = get_size_profiles_config()
	category_profiles = config.get("category_profiles", {})
	clean_cat = category.strip()
	if clean_cat in category_profiles:
		return category_profiles[clean_cat]
	# Case-insensitive match
	for c_name, p_name in category_profiles.items():
		if c_name.lower() == clean_cat.lower():
			return p_name
	# Check DEFAULT_CATEGORY_ASSIGNMENTS
	for c_name, p_name in DEFAULT_CATEGORY_ASSIGNMENTS.items():
		if c_name.lower() == clean_cat.lower():
			return p_name
	# A type uses its category's sizes (Pants > Plazo Jeans: the Pants sizes) unless it has its own
	parent = frappe.db.get_value("Item Group", clean_cat, "parent_item_group")
	if parent and parent != "All Item Groups":
		return get_category_profile(parent, fallback_to_default)
	# Optional fallback
	if fallback_to_default:
		profiles = config.get("profiles", {})
		if "General Clothing" in profiles:
			return "General Clothing"
	return None


def get_sizes_for_category(category: str) -> list[dict[str, str]]:
	"""Return the allowed sizes for a category with canonical display values and abbreviations.

	Returns empty list if the category has no assigned size profile.
	"""
	profile_name = get_category_profile(category)
	if not profile_name:
		return []

	config = get_size_profiles_config()
	profiles = config.get("profiles", {})
	raw_sizes = profiles.get(profile_name, [])

	seen: set[str] = set()
	result: list[dict[str, str]] = []
	for s in raw_sizes:
		canon = canonicalize_size(str(s))
		if canon and canon not in seen:
			seen.add(canon)
			result.append({
				"value": canon,
				"abbr": get_canonical_abbr(canon),
			})

	return result


def validate_size_for_category(category: str, size: str) -> tuple[bool, str | None]:
	"""Validate that a selected size belongs to the assigned profile for the category."""
	cat_clean = (category or "").strip()
	size_clean = (size or "").strip()
	if not cat_clean:
		return True, None
	if not size_clean:
		return True, None

	profile_name = get_category_profile(cat_clean)
	if not profile_name:
		return False, f"Category '{cat_clean}' does not have an assigned size profile. Please configure one."

	config = get_size_profiles_config()
	profiles = config.get("profiles", {})
	allowed_sizes = profiles.get(profile_name, [])

	# Normalize and canonicalize for comparison
	canon_req = canonicalize_size(size_clean).lower()
	allowed_canons = {canonicalize_size(str(s)).lower() for s in allowed_sizes}

	if canon_req in allowed_canons:
		return True, None

	allowed_display = ", ".join([canonicalize_size(str(s)) for s in allowed_sizes])
	return False, (
		f"Size '{size_clean}' does not belong to the '{profile_name}' profile "
		f"assigned to category '{cat_clean}'. Allowed sizes: [{allowed_display}]"
	)


def ensure_size_attribute_value_in_db(size_str: str, abbr: str | None = None) -> None:
	"""Ensure an attribute value exists in ERPNext Item Attribute 'Size'."""
	canon = canonicalize_size(size_str)
	if not canon:
		return

	target_abbr = abbr or get_canonical_abbr(canon)
	with as_admin():
		if not frappe.db.exists("Item Attribute", "Size"):
			try:
				attr_doc = frappe.new_doc("Item Attribute")
				attr_doc.attribute_name = "Size"
				attr_doc.append("item_attribute_values", {
					"attribute_value": canon,
					"abbr": target_abbr,
				})
				attr_doc.insert(ignore_permissions=True)
				return
			except Exception:
				pass

		# Check if value exists under parent 'Size'
		exists = frappe.db.exists("Item Attribute Value", {
			"parent": "Size",
			"attribute_value": canon,
		})
		if not exists:
			try:
				doc = frappe.get_doc("Item Attribute", "Size")
				# Avoid duplicate abbreviation collision
				existing_abbrs = {
					str(getattr(r, "abbr", "")).upper()
					for r in getattr(doc, "item_attribute_values", [])
					if getattr(r, "abbr", None)
				}
				cand = target_abbr
				idx = 1
				while cand in existing_abbrs:
					cand = f"{target_abbr[:3]}{idx}"
					idx += 1

				doc.append("item_attribute_values", {
					"attribute_value": canon,
					"abbr": cand,
				})
				doc.save(ignore_permissions=True)
			except Exception:
				pass


# ==============================================================================
# Whitelisted REST APIs
# ==============================================================================


def sellable_item_groups() -> list[str]:
	"""Categories a product can be saved in: every one except folders that hold other categories. A category made
	as an empty folder on the PC (Panjabi, Shawl) is still a category; leaving it out hid it from the phones."""
	groups = frappe.get_all("Item Group", fields=["name", "parent_item_group"], order_by="name asc")
	parents = {g.parent_item_group for g in groups}
	return [g.name for g in groups if g.name not in parents and g.name != "All Item Groups"]

@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_size_profiles(**kwargs: Any) -> dict[str, Any]:
	"""Return all size profiles, category assignments, and resolved category sizes."""
	config = get_size_profiles_config()
	profiles = config.get("profiles", {})
	category_profiles = config.get("category_profiles", {})

	# Fetch all existing item groups to provide comprehensive category_sizes
	with as_admin():
		item_groups = sellable_item_groups()

	all_categories = list(set(item_groups) | set(category_profiles.keys()))
	all_categories.sort()

	category_sizes: dict[str, list[dict[str, str]]] = {
		cat: get_sizes_for_category(cat)
		for cat in all_categories
	}

	formatted_profiles: dict[str, list[dict[str, str]]] = {}
	for p_name, sizes in profiles.items():
		formatted_profiles[p_name] = [
			{"value": canonicalize_size(str(s)), "abbr": get_canonical_abbr(str(s))}
			for s in sizes
		]

	return respond({
		"success": True,
		"profiles": formatted_profiles,
		"category_profiles": category_profiles,
		"category_sizes": category_sizes,
	})


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def get_category_sizes(category: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Return allowed sizes for a specific category."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cat = str(category or data.get("category") or "").strip()
	if not cat:
		return respond({"success": False, "error": "Category parameter is required."})

	profile_name = get_category_profile(cat)
	sizes = get_sizes_for_category(cat)

	return respond({
		"success": True,
		"category": cat,
		"profile_name": profile_name,
		"sizes": sizes,
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def save_size_profile(
	profile_name: str | None = None,
	sizes: list[Any] | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Create or update a Size Profile with a list of size strings."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(profile_name or data.get("profile_name") or data.get("name") or "").strip()
	raw_sizes = sizes if sizes is not None else data.get("sizes", [])

	if not name:
		return respond({"success": False, "error": "Profile name is required."})
	if not isinstance(raw_sizes, list):
		return respond({"success": False, "error": "Sizes must be a list."})

	cleaned_sizes: list[str] = []
	for s in raw_sizes:
		val = str(s.get("value") if isinstance(s, dict) else s).strip()
		canon = canonicalize_size(val)
		if canon and canon not in cleaned_sizes:
			cleaned_sizes.append(canon)
			ensure_size_attribute_value_in_db(canon)

	config = get_size_profiles_config()
	config.setdefault("profiles", {})[name] = cleaned_sizes
	save_size_profiles_config(config)

	return respond({
		"success": True,
		"message": f"Size profile '{name}' saved successfully.",
		"profile_name": name,
		"sizes": cleaned_sizes,
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def rename_size_profile(
	old_name: str | None = None,
	new_name: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Rename an existing size profile and update all referencing category assignments."""
	data = parse_payload(payload=None, kwargs=kwargs)
	o_name = str(old_name or data.get("old_name") or "").strip()
	n_name = str(new_name or data.get("new_name") or "").strip()

	if not o_name or not n_name:
		return respond({"success": False, "error": "Both old_name and new_name are required."})

	config = get_size_profiles_config()
	profiles = config.setdefault("profiles", {})
	if o_name not in profiles:
		return respond({"success": False, "error": f"Profile '{o_name}' does not exist."})

	if o_name != n_name and n_name in profiles:
		return respond({"success": False, "error": f"Profile '{n_name}' already exists."})

	# Rename profile key
	sizes = profiles.pop(o_name)
	profiles[n_name] = sizes

	# Update category assignments
	cat_profiles = config.setdefault("category_profiles", {})
	updated_categories: list[str] = []
	for cat, p_name in list(cat_profiles.items()):
		if p_name == o_name:
			cat_profiles[cat] = n_name
			updated_categories.append(cat)

	save_size_profiles_config(config)

	return respond({
		"success": True,
		"message": f"Size profile '{o_name}' renamed to '{n_name}'.",
		"old_name": o_name,
		"new_name": n_name,
		"updated_categories": updated_categories,
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def delete_size_profile(profile_name: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Delete a size profile and unassign all categories referencing it."""
	data = parse_payload(payload=None, kwargs=kwargs)
	name = str(profile_name or data.get("profile_name") or data.get("name") or "").strip()

	if not name:
		return respond({"success": False, "error": "Profile name is required."})

	config = get_size_profiles_config()
	profiles = config.setdefault("profiles", {})
	if name not in profiles:
		return respond({"success": False, "error": f"Profile '{name}' does not exist."})

	profiles.pop(name, None)

	# Unassign from categories
	cat_profiles = config.setdefault("category_profiles", {})
	unassigned_categories: list[str] = []
	for cat, p_name in list(cat_profiles.items()):
		if p_name == name:
			cat_profiles.pop(cat, None)
			unassigned_categories.append(cat)

	save_size_profiles_config(config)

	return respond({
		"success": True,
		"message": f"Size profile '{name}' deleted.",
		"unassigned_categories": unassigned_categories,
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def assign_category_size_profile(
	category: str | None = None,
	profile_name: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Assign a size profile to a product category, or unassign if profile_name is empty."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cat = str(category or data.get("category") or "").strip()
	p_name = str(profile_name or data.get("profile_name") or "").strip()

	if not cat:
		return respond({"success": False, "error": "Category parameter is required."})

	config = get_size_profiles_config()
	profiles = config.setdefault("profiles", {})
	cat_profiles = config.setdefault("category_profiles", {})

	if not p_name:
		cat_profiles.pop(cat, None)
		save_size_profiles_config(config)
		return respond({
			"success": True,
			"message": f"Unassigned size profile from category '{cat}'.",
			"category": cat,
			"profile_name": None,
			"sizes": [],
		})

	if p_name not in profiles:
		return respond({"success": False, "error": f"Size profile '{p_name}' does not exist."})

	cat_profiles[cat] = p_name
	save_size_profiles_config(config)

	sizes = get_sizes_for_category(cat)
	return respond({
		"success": True,
		"message": f"Assigned size profile '{p_name}' to category '{cat}'.",
		"category": cat,
		"profile_name": p_name,
		"sizes": sizes,
	})


@frappe.whitelist(methods=["POST"], allow_guest=True)
def add_size_to_category_profile(
	category: str | None = None,
	size_value: str | None = None,
	abbr: str | None = None,
	**kwargs: Any,
) -> dict[str, Any]:
	"""Add a custom size value to the selected category's profile (creating one if needed)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	cat = str(category or data.get("category") or "").strip()
	val = str(size_value or data.get("size_value") or data.get("size") or "").strip()
	custom_abbr = str(abbr or data.get("abbr") or "").strip() or None

	if not cat:
		return respond({"success": False, "error": "Category parameter is required."})
	if not val:
		return respond({"success": False, "error": "Size value is required."})

	canon = canonicalize_size(val)
	config = get_size_profiles_config()
	profiles = config.setdefault("profiles", {})
	cat_profiles = config.setdefault("category_profiles", {})

	# Find or create profile for this category
	profile_name = cat_profiles.get(cat)
	if not profile_name or profile_name not in profiles:
		profile_name = f"{cat} Profile"
		profiles[profile_name] = []
		cat_profiles[cat] = profile_name

	# Append size if not present
	current_sizes = profiles.setdefault(profile_name, [])
	canon_existing = [canonicalize_size(str(s)).lower() for s in current_sizes]
	if canon.lower() not in canon_existing:
		current_sizes.append(canon)

	# Ensure in ERPNext Item Attribute Value table
	ensure_size_attribute_value_in_db(canon, custom_abbr)

	save_size_profiles_config(config)

	sizes = get_sizes_for_category(cat)
	return respond({
		"success": True,
		"message": f"Added size '{canon}' to '{profile_name}'.",
		"category": cat,
		"profile_name": profile_name,
		"added_size": canon,
		"sizes": sizes,
	})

# Copyright (c) 2026, Tillpost and contributors
"""Pants come up to 45-46 inch (the shop asked, 14 Nov 2026): add the bigger sizes to the pant size list."""

from tillpost.api.size_profiles import ensure_size_attribute_value_in_db, get_size_profiles_config, save_size_profiles_config

BIGGER = ["38 inch", "40 inch", "42 inch", "44 inch", "45 inch", "46 inch"]


def execute():
	config = get_size_profiles_config()
	profiles, assigned = config.setdefault("profiles", {}), config.get("category_profiles", {})
	names = {assigned.get(c) for c in ("Pant", "Pants")} - {None}
	for name in names or {"Trousers / Pants"}:
		sizes = profiles.setdefault(name, [])
		have = {str(s).lower() for s in sizes}
		for size in BIGGER:
			if size.lower() not in have:
				sizes.append(size)
				ensure_size_attribute_value_in_db(size)
	save_size_profiles_config(config)

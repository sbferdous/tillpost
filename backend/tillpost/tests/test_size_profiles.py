# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

import frappe
from frappe.tests.utils import FrappeTestCase
from tillpost.api.size_profiles import (
	canonicalize_size,
	get_canonical_abbr,
	get_size_profiles_config,
	save_size_profiles_config,
	get_sizes_for_category,
	get_category_profile,
	validate_size_for_category,
	save_size_profile,
	rename_size_profile,
	delete_size_profile,
	assign_category_size_profile,
	add_size_to_category_profile,
	get_size_profiles,
	get_category_sizes,
)
from tillpost.api.products import get_product_meta, create_product


class TestSizeProfiles(FrappeTestCase):
	def setUp(self):
		super().setUp()
		# Reset configuration to standard test state
		config = {
			"profiles": {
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
			},
			"category_profiles": {
				"Pant": "Trousers / Pants",
				"Bra": "Bra",
				"Panty": "General Clothing",
				"Saree": "Free Size Only",
				"Kurti": "General Clothing",
				"Shirt": "General Clothing",
				"1 Piece": "General Clothing",
				"2 Piece": "General Clothing",
				"Western Clothes": "General Clothing",
			},
		}
		save_size_profiles_config(config)

	def test_pants_show_only_their_assigned_sizes(self):
		sizes = get_sizes_for_category("Pant")
		size_vals = [s["value"] for s in sizes]
		self.assertIn("30 inch", size_vals)
		self.assertIn("32 inch", size_vals)
		self.assertIn("35 inch", size_vals)
		self.assertNotIn("32B", size_vals)
		self.assertNotIn("Medium", size_vals)
		self.assertNotIn("Free Size", size_vals)

	def test_bras_show_only_their_assigned_sizes(self):
		sizes = get_sizes_for_category("Bra")
		size_vals = [s["value"] for s in sizes]
		self.assertIn("32B", size_vals)
		self.assertIn("34C", size_vals)
		self.assertNotIn("35 inch", size_vals)
		self.assertNotIn("Small", size_vals)
		self.assertNotIn("Free Size", size_vals)

	def test_shirts_show_only_their_assigned_sizes(self):
		sizes = get_sizes_for_category("Shirt")
		size_vals = [s["value"] for s in sizes]
		self.assertIn("Small", size_vals)
		self.assertIn("Medium", size_vals)
		self.assertIn("Large", size_vals)
		self.assertNotIn("32B", size_vals)
		self.assertNotIn("35 inch", size_vals)

	def test_categories_can_share_a_profile(self):
		profile_kurti = get_category_profile("Kurti")
		profile_shirt = get_category_profile("Shirt")
		profile_1piece = get_category_profile("1 Piece")
		self.assertEqual(profile_kurti, "General Clothing")
		self.assertEqual(profile_shirt, "General Clothing")
		self.assertEqual(profile_1piece, "General Clothing")
		self.assertEqual(get_sizes_for_category("Kurti"), get_sizes_for_category("Shirt"))

	def test_add_custom_size_and_reuse(self):
		res = add_size_to_category_profile(category="Pant", size_value="38 inch")
		self.assertTrue(res.get("success"))
		pant_sizes = [s["value"] for s in get_sizes_for_category("Pant")]
		self.assertIn("38 inch", pant_sizes)
		# Should not bleed into Bra or Kurti
		bra_sizes = [s["value"] for s in get_sizes_for_category("Bra")]
		self.assertNotIn("38 inch", bra_sizes)

	def test_canonical_alias_mapping_no_duplicates(self):
		# M should canonicalize to Medium
		self.assertEqual(canonicalize_size("M"), "Medium")
		self.assertEqual(canonicalize_size("m"), "Medium")
		self.assertEqual(canonicalize_size("Medium"), "Medium")
		self.assertEqual(canonicalize_size("S"), "Small")
		self.assertEqual(canonicalize_size("XS"), "Extra Small")
		self.assertEqual(canonicalize_size("FS"), "Free Size")

		# When get_product_meta is called, 'attributes'['Size'] should NOT contain separate M and Medium
		meta = get_product_meta()
		size_attrs = meta.get("attributes", {}).get("Size", [])
		size_vals = [s["value"] for s in size_attrs]
		# Ensure 'Medium' is present but 'M' is not a separate duplicate item
		medium_count = size_vals.count("Medium")
		m_count = size_vals.count("M")
		self.assertGreaterEqual(medium_count, 1)
		self.assertEqual(m_count, 0)

	def test_category_refresh_on_change(self):
		# Switching between categories returns their respective size profiles
		pant_sizes = [s["value"] for s in get_sizes_for_category("Pant")]
		bra_sizes = [s["value"] for s in get_sizes_for_category("Bra")]
		saree_sizes = [s["value"] for s in get_sizes_for_category("Saree")]

		self.assertEqual(set(pant_sizes).intersection(set(bra_sizes)), set())
		self.assertEqual(saree_sizes, ["Free Size"])

	def test_backend_validation_rejects_unassigned_size(self):
		# Pant with Bra size 32B must be rejected
		is_valid, err = validate_size_for_category("Pant", "32B")
		self.assertFalse(is_valid)
		self.assertIn("does not belong to the 'Trousers / Pants' profile", err)

		# Pant with Pant size 32 inch must be accepted
		is_valid, err = validate_size_for_category("Pant", "32 inch")
		self.assertTrue(is_valid)
		self.assertIsNone(err)

		# Category with no profile must be rejected
		is_valid, err = validate_size_for_category("UnconfiguredCategory", "Medium")
		self.assertFalse(is_valid)
		self.assertIn("does not have an assigned size profile", err)

	def test_create_product_backend_validation(self):
		# Attempting to create a product in 'Pant' with size '32B' must fail
		bad_res = create_product(
			item_name="Test Pant Wrong Size",
			item_group="Pant",
			attributes={"Size": "32B"},
			selling_price=1500,
		)
		self.assertFalse(bad_res.get("success"))
		self.assertIn("does not belong", bad_res.get("error", ""))

		# Creating a product in 'Pant' with valid size '34 inch' must succeed
		good_res = create_product(
			item_name="Test Pant Valid Size",
			item_group="Pant",
			attributes={"Size": "34 inch"},
			selling_price=1500,
		)
		self.assertTrue(good_res.get("success"))
		item_code = good_res["product"]["item_code"]
		# Verify Item Variant Attribute stored canonical size
		attr_val = frappe.db.get_value("Item Variant Attribute", {"parent": item_code, "attribute": "Size"}, "attribute_value")
		self.assertEqual(attr_val, "34 inch")

	def test_create_product_canonicalizes_m_to_medium(self):
		# Creating Kurti with 'M' should succeed and store canonical 'Medium'
		res = create_product(
			item_name="Test Kurti Size M",
			item_group="Kurti",
			attributes={"Size": "M"},
			selling_price=1800,
		)
		self.assertTrue(res.get("success"))
		item_code = res["product"]["item_code"]
		attr_val = frappe.db.get_value("Item Variant Attribute", {"parent": item_code, "attribute": "Size"}, "attribute_value")
		self.assertEqual(attr_val, "Medium")

	def test_profile_crud_apis(self):
		# Create custom profile
		save_res = save_size_profile(profile_name="Kids Footwear", sizes=["EU 28", "EU 29", "EU 30"])
		self.assertTrue(save_res.get("success"))

		# Assign to new category
		assign_res = assign_category_size_profile(category="Kids Shoes", profile_name="Kids Footwear")
		self.assertTrue(assign_res.get("success"))
		self.assertEqual(len(assign_res["sizes"]), 3)

		# Rename profile
		rename_res = rename_size_profile(old_name="Kids Footwear", new_name="Children Shoes")
		self.assertTrue(rename_res.get("success"))
		self.assertEqual(get_category_profile("Kids Shoes"), "Children Shoes")

		# Delete profile
		del_res = delete_size_profile(profile_name="Children Shoes")
		self.assertTrue(del_res.get("success"))
		self.assertIsNone(get_category_profile("Kids Shoes"))


def run_size_profiles_test():
	"""Helper runner for execute via bench."""
	suite = TestSizeProfiles()
	suite.setUp()
	suite.test_pants_show_only_their_assigned_sizes()
	suite.test_bras_show_only_their_assigned_sizes()
	suite.test_shirts_show_only_their_assigned_sizes()
	suite.test_categories_can_share_a_profile()
	suite.test_add_custom_size_and_reuse()
	suite.test_canonical_alias_mapping_no_duplicates()
	suite.test_category_refresh_on_change()
	suite.test_backend_validation_rejects_unassigned_size()
	suite.test_create_product_backend_validation()
	suite.test_create_product_canonicalizes_m_to_medium()
	suite.test_profile_crud_apis()
	print("ALL_SIZE_PROFILES_TESTS_PASSED")
	return True

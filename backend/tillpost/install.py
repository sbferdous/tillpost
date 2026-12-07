import frappe
from frappe.modules.patch_handler import get_patches_from_app, run_single


def run_all_patches() -> None:
	"""Run every patch once on a new site.

	Frappe runs patches.txt only on `bench migrate`; a fresh install marks them all done without running them.
	Our patches add what the POS needs from day one (client_tx_id, which stops a sale being booked twice;
	loyalty, money, website and piece fields). Some need a Company, so they run once ERPNext is set up.
	All of them are safe to re-run. The payment modes come first: the money patch links to their accounts.
	"""
	from tillpost.setup.seeding import seed_payment_modes

	seed_payment_modes()
	for patch in dict.fromkeys(p.split()[0] for p in get_patches_from_app("tillpost")):
		run_single(patch, force=True)
	frappe.db.commit()


def after_install() -> None:
	if frappe.is_setup_complete():  # installed on an ERPNext that is already set up
		run_all_patches()


def after_setup_wizard(args=None) -> None:
	run_all_patches()

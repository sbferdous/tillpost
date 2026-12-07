# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Cross-counter payment claims.

Payment SMS for the shop's bKash/Nagad number reach every counter (the shop PC and any companion
laptop). Before a counter auto-completes a sale with an SMS TrxID it claims that TrxID here, so two
counters with the same open amount can never both use one customer payment.
"""

from typing import Any

import frappe

from tillpost.api.utils import parse_payload, respond

_CLAIM_TTL_SECONDS = 2 * 24 * 3600


@frappe.whitelist(methods=["POST"], allow_guest=True)
def claim_payment_reference(trx_id: str | None = None, terminal: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Atomically claim a payment TrxID for one counter. Re-claiming by the same counter succeeds (retries)."""
	data = parse_payload(payload=None, kwargs=kwargs)
	trx = str(trx_id or data.get("trx_id") or "").strip().upper()
	term = str(terminal or data.get("terminal") or "").strip()[:64] or "unknown"
	if not trx or len(trx) > 64:
		return respond({"success": False, "error": "trx_id is required (max 64 characters)."})

	# Already on a submitted sale (survives a cache flush): nobody may reuse it.
	if frappe.db.sql(
		"""select 1 from `tabSales Invoice Payment` p join `tabSales Invoice` s on s.name = p.parent
		where s.docstatus = 1 and upper(p.reference_no) = %s limit 1""",
		trx,
	):
		return respond({"success": True, "claimed": False, "claimed_by": "a submitted sale"})

	key = frappe.cache.make_key(f"tillpost_payment_claim:{trx}")
	if frappe.cache.set(key, term, nx=True, ex=_CLAIM_TTL_SECONDS):
		return respond({"success": True, "claimed": True})
	owner = frappe.cache.get(key)
	owner = owner.decode() if isinstance(owner, bytes) else str(owner or "")
	return respond({"success": True, "claimed": owner == term, "claimed_by": owner})

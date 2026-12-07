__version__ = "1.0.0"

import frappe
from typing import Any


@frappe.whitelist(methods=["GET", "POST"], allow_guest=True)
def ping(client_version: str | None = None, **kwargs: Any) -> dict[str, Any]:
	"""Direct root endpoint tillpost.ping for handshake."""
	from tillpost.api.settings import ping as settings_ping
	return settings_ping(client_version=client_version, **kwargs)

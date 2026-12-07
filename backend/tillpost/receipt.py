# Copyright (c) 2026, Tillpost and contributors
# For license information, please see license.txt

"""Receipt Engine convenience alias module."""

from tillpost.receipts.generator import (
	DEFAULT_RETURN_POLICY,
	DEFAULT_SHOP_ADDRESS,
	DEFAULT_SHOP_NAME,
	DEFAULT_SHOP_PHONE,
	compile_receipt,
	format_bdt,
	format_date,
	format_receipt_text,
	format_time,
)

__all__ = [
	"compile_receipt",
	"format_receipt_text",
	"format_bdt",
	"format_date",
	"format_time",
	"DEFAULT_SHOP_NAME",
	"DEFAULT_SHOP_ADDRESS",
	"DEFAULT_SHOP_PHONE",
	"DEFAULT_RETURN_POLICY",
]

# Website ⇄ POS contract


## How it fits together

- The POS (ERPNext on the shop PC in Demo Town) is the only source of truth for products, prices, stock and sales.
- The shop PC is **not on the internet**. It is reachable only inside the shop's Tailscale network.
- The website keeps **its own copy** of the catalog and serves customers from that copy, so it stays up when
  the shop PC or the shop's internet is down.
- **Since 13 Nov the website never calls the shop**: the shop job (`website_sync.py`, below) pushes and pulls.
  Sections 1-4 describe the four key-protected calls that are kept for testing against the sandbox.

## Where to call

| | Base URL | Key |
|---|---|---|
| Sandbox (build against this) | `http://127.0.0.1:8082` on the dev laptop | `sandbox-website-key` |
| Shop | `http://shop-server.example.ts.net:8000` (Tailscale only; IP fallback `http://100.64.0.10:8000`) | set at install, given by the owner; never commit it |

Every call: `{base}/api/method/tillpost.api.website.<name>` with header `X-Tillpost-Website-Key: <key>`.
Wrong or missing key → HTTP 403 `{"success": false, "error": "..."}`.

Every answer is JSON with `"success": true|false`; on failure `"error"` is a sentence fit to log.
The same fields also appear under `"message"` (a Frappe habit) — read the top level.
Money is Taka as a number (`900.0`). Quantities are whole pieces.

The sandbox has ten demo products switched on, each with a placeholder photo. Run
`pos/scripts/seed_sandbox_demo.sh` to restore them. Do not point the website at port 8000 on the dev laptop.

## 1. `get_catalog` (GET)

Everything the website may show. No parameters. **It is always the whole list**: replace your copy with it;
a product that is no longer in the list is no longer online. Pull every few minutes.

```json
{
  "success": true,
  "generated_at": "2026-11-12 17:12:40.123456",
  "categories": ["Kurti", "Three-Piece"],
  "products": [
    {
      "code": "TMPL-COTTONKU",
      "name": "Cotton Kurti",
      "category": "Kurti",
      "description": "Soft cotton",
      "description_bn": "নরম সুতি",
      "price": 900.0,
      "photos": ["/files/tmpl_cottonku-f40bfe.jpg"],
      "modified": "2026-11-12 17:09:18.993606",
      "variants": [
        {"item_code": "COTTONKU-STD-RED-M", "size": "M", "colour": "Red", "type": "", "price": 900.0, "available": 3.0}
      ]
    }
  ]
}
```

- `code` identifies the product; `variants[].item_code` is what a customer actually buys (use it in orders).
- `price` on the product is the lowest variant price (for "from ৳…"). Online price = shop price.
- `size`, `colour`, `type` are `""` when the product has none (sarees have no size).
- `available` = pieces in the shop minus pieces held for other web orders. Show "sold out" at 0.
- `photos` are paths: fetch `{base}{path}` (no key needed), cover first, JPEG, at most 1600 px. Copy them to the
  website's own storage/CDN and make smaller sizes there — customers' browsers can't reach the shop PC.
  A changed photo gets a new path. A product can have no photos; staff decide what to switch on.
- Never sent: buying prices, suppliers, barcodes, anything about customers.

## 2. `get_stock` (GET or POST)

Fresh numbers for a cart, right before the customer confirms. `item_codes` = JSON list or comma-separated.

`GET ...get_stock?item_codes=COTTONKU-STD-RED-M,DEMO-HJB-01` →
`{"success": true, "available": {"COTTONKU-STD-RED-M": 3.0, "DEMO-HJB-01": 12.0}}` (unknown codes → 0).

## 3. `create_order` (POST, JSON body)

```json
{
  "web_order_id": "W-20261112-0007",
  "customer": {"name": "Rina Akter", "phone": "01712345678"},
  "address": "House 4, Road 2, Demo Town Sadar",
  "lines": [{"item_code": "COTTONKU-STD-RED-M", "qty": 2}],
  "payment": {"method": "COD"},
  "delivery_charge": 80,
  "note": "Call before delivery"
}
```

- `web_order_id`: made by the website, unique per order, ≤ 64 characters. **Sending the same id again returns the
  first order** (`"is_duplicate": true`) and creates nothing — so retry freely after a timeout.
- `phone`: Bangladeshi mobile, `01XXXXXXXXX` (`+88`, spaces, dashes are stripped). The phone is the customer's
  identity in the shop: the same number at the counter is the same customer.
- `payment.method`: `COD`, `bKash` or `Nagad`. For bKash/Nagad, `payment.trx_id` is required and one TrxID pays
  one order, across the website and the shop counters.
- **Prices are set by the POS.** Any price in a line is ignored; the answer carries the real total.
- `delivery_charge` is noted on the order for staff; it is not part of `total` (`total` = the pieces).

Success: `{"success": true, "order": {…}}` (the order as in §4 plus customer fields). The pieces are now held:
neither the counter nor another web order can sell them.

Failures (`"success": false`):
- pieces gone: `"unavailable": [{"item_code": "...", "available": 1.0}]` — show the customer what's left.
- bad name/phone/address/method, missing TrxID, TrxID already used: `error` says which.
- network error / timeout / HTTP 5xx: keep the order in the website's queue and send the same body again later.

## 4. `get_order_status` (GET)

`GET ...get_order_status?web_order_id=W-20261112-0007`

```json
{"success": true, "order": {"web_order_id": "W-20261112-0007", "status": "Sent", "total": 1800.0,
  "delivery_charge": 80.0, "note": "Steadfast 12345",
  "lines": [{"item_code": "COTTONKU-STD-RED-M", "item_name": "Cotton Kurti - Red - M", "qty": 2.0, "rate": 900.0, "amount": 1800.0}]}}
```

`status`: `New` (arrived) → `Confirmed` (shop accepted) → `Sent` (with the courier; `note` holds the courier
text) → `Done` (paid and delivered; it is now a sale in the POS). Or `Cancelled` (`note` holds the reason;
the pieces are back on sale). Staff move orders along in the POS's Online orders screen. Poll open orders
every few minutes; there are no webhooks.

## Not built (ask the owner if needed)

Courier booking, bKash merchant checkout, customer login/OTP, loyalty points on the website, order edits after
sending, a "changed since" catalog.

## The shop job (built 13 Nov 2026): the shop pushes and pulls

The website lives on Cloudflare and **never calls the shop**. `tillpost/website_sync.py` on the shop server
talks to the website's Sync API (`website/Tillpost Website Vault/2 Architecture/Sync API.md`):

| Every 2 minutes (scheduler) | What |
|---|---|
| `GET /inbox` → `create_order` here → `POST /inbox/ack` | Orders become held Sales Orders; enquiries are acked "received". A POS-side failure acks nothing, so the item comes back next run. |
| `POST /photos/check`, `PUT /photos/{id}/{480,960,1600}`, `POST /catalog` | Only when the catalog changed, or every 10 minutes. WebP, never enlarged. `stock` is `in` / `few` (≤ 2) / `out`, no numbers. |
| `POST /orders/status` | Web orders changed since the last push. |

- Turn on: `bench --site <site> set-config tillpost_sync_url https://shop.example.com/sync/v1` and
  `bench --site <site> set-config tillpost_shop_key <key>` (the key is in Cloudflare's secret store too; never in a repo).
  Turn off: set either to `""`. Without both the job does nothing.
- It never sends `confirm_shrink`. If the website refuses a much smaller catalog, the job logs it
  (Error Log "Website sync: push_catalog") and a person decides.
- Errors are in the Error Log, titled "Website sync: …", and are retried on the next run.
- Catalog extras for the website: `name_bn` (Bangla name, set in the product's Website page) and
  `category` "Others" instead of the internal root group.

The four key-protected calls above are now used only for testing against the sandbox; their shapes are still
what the job sends and receives.

## Version 2: the website admin moves into the POS `[PROPOSED DESIGN]`, 16 Nov 2026

Owner decision (16 Nov): everything on the website is edited in the POS (a new **Website** section); the website's
`/admin` is retired once this works. The direction stays the same: **the shop pushes, the website never calls the
shop.** All calls below are on the website's Sync API with `X-Tillpost-Shop-Key`, made by `website_sync.py`.
Each push is the whole list (like `POST /catalog`), sent only when it changed.

### Changes to `POST /catalog`

Each product gains:

| Field | Meaning |
|---|---|
| `collection` | Website collection slug chosen in the POS, or `""`. The website uses it as-is and stops guessing from `category`. |
| `featured`, `show_price`, `sort` | As in the website's `products` table. The website no longer keeps its own values for POS products. |
| `options_bn` | Bangla sizes/colours, one per line (today the English list is copied into BN). |
| `photos[].alt_en`, `photos[].alt_bn` | Picture descriptions. |

Hiding a product stays as today: switched off in the POS = left out of the catalog = hidden on the website (no
`visible` field). The website keeps honouring the forbidden-field check and the shrink guard.

The POS pushes collections only when it has at least one; when it has none it first reads `GET /export` and takes
the website's collections over, so a first push never empties the website.

### New calls (the website builds them; the shop job uses them)

| Call | Body | What the website does |
|---|---|---|
| `POST /collections` | `{"collections": [{"slug", "kind", "sort", "visible", "name_en", "name_bn", "line_en", "line_bn", "specs_en", "specs_bn", "image", "alt_en", "alt_bn"}]}` | Replaces its collections with this list. A slug missing from the list is hidden, not deleted. |
| `POST /content` | `{"overrides": [{"lang": "en"|"bn"|"*", "path": "home.hero.title", "value": …}]}` | Replaces every row of its `content` table (except `lang='#'`) with this list. |
| `GET /content/defaults` | — | Returns `defaults.json` and the section list, so the POS builds its forms from the website's own defaults. |
| `POST /media/check`, `PUT /media/{id}/{480,960,1600}` | as `/photos/*` | Page pictures (hero, story, visit, collections). Referenced as `media:<id>@<ratio>`. |
| `POST /photos/cleanup` | `{"keep": ["photo ids…"]}` | Deletes stored photos and media not in the list (and not used by content or collections). |
| `POST /messages/status` | `{"items": [{"id", "status": "answered"|"deleted"}]}` | Marks messages; the POS shows them through `GET /inbox`. |
| `GET /export` | — | One-time move, so the POS can take over: `{"success": true, "overrides": [same items as POST /content], "collections": [same items as POST /collections], "products": [hand-made website products], "media": [{id, ref, url}]}`. |

### Order of change

1. ✅ Website builds the new calls and accepts the new catalog fields (old fields keep working). Built 16 Nov, details in the
   website vault's Sync API note, "Version 2"; live once the website session publishes it.
2. POS builds the Website section and pushes; first run imports `GET /export`.
3. Website `/admin` becomes read-only ("edit in the POS"), then is removed.

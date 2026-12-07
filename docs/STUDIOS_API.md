# Studios ⇄ POS contract


## How it fits together

```
Phone (POS app → Tillpost Studios)  ──upload_shot──▶  Shop server (POS)
                                                       │ keeps the full-size original (private)
                                                       │ puts a 1600 px quick copy on the product at once
Laptop (Studios, only while switched on) ◀─get_pending_shots / download_shot─┘
   │ basic edit on the laptop; heavy AI work queued for the friend's PC (ComfyUI)
   └──upload_output──▶ Shop server ──▶ Review in the POS app (approve / reject / more)
                         │ approved: the edited picture replaces the quick copy on the product
                         └──▶ website_sync pushes it to the website as before
```

- The POS is the only source of products, names, barcodes and the photos the website shows.
- **Originals are never changed or deleted** by any call below.
- A person approves every edited picture in the POS. Studios never puts a picture on a product by itself.
- The laptop calls the shop; the shop never calls the laptop (the laptop is often off).

## Where to call

| | Base URL | Studio key |
|---|---|---|
| Sandbox (build against this) | `http://127.0.0.1:8082` on the dev laptop | `sandbox-studio-key` |
| Shop | `http://shop-server.example.ts.net:8000` (Tailscale) | set at install with `bench set-config tillpost_studio_key`, given by the owner; never commit it |

Every call: `{base}/api/method/tillpost.api.studio.<name>`. Calls marked **key** need header
`X-Tillpost-Studio-Key: <key>`; wrong or missing key → HTTP 403. No key configured = Studios is switched off.
Calls marked **app** are for the POS app (phone/PC) and follow the app's current rules (no key until per-device
keys arrive after 22 Nov).

Every answer is JSON with `"success": true|false`; on failure `"error"` is a sentence fit to show or log.

## Words

- **product**: the family item (`variant_of`, or the item itself when it has no sizes/colours). Photos live on the
  product, as on the Website page. Studios uses `product` (the POS item code) as its product id.
- **shot**: one original photo from the camera. Id `shot_id` is made by the phone (UUID), so sending it twice is safe.
- **output**: one edited picture made by Studios from one or more shots.
- **channel**: `website` (goes on the product), `post`, `story`, `square` (kept for social use, never on the product).
- **look**: a named style: background for the plain website picture plus a prompt for AI scenes.

## Shot statuses

`captured` (on the shop server) → `collected` (Studios has a verified copy) → `edited` (at least one output came back)
→ `done` (an output was approved, or the owner marked the shot finished). `skipped` = owner said no editing needed.

## Output statuses

`candidate` → `approved` | `rejected`. Asking for `more` versions leaves it a candidate (Studios makes new ones).
A decision is final for that output. `output_id` is the `output_key` Studios chose when uploading it.

## Calls for the POS app

### `get_shoot_list` (GET, app)
`filter`: `all` | `no_photo` | `waiting_review`; `search` (name, code or barcode); `limit` (default 50).
→ `{"products": [{"product", "name", "name_bn", "category", "barcode", "photos": 0, "shots": 0, "waiting_review": 0, "cover_url"}]}`

### `upload_shot` (POST, app)
Body: the JPEG bytes, `Content-Type: image/jpeg`. Everything else in the query string:
`shot_id`, `item_code` (any size/colour, or the product), `kind` (`whole` | `closeup`), `taken_at` (ISO),
`sha256` (of the body), `look` (optional), `device` (optional).
- The server checks the hash, stores the original privately at full size as
  `<barcode or product code>-<name>-o<NN>.jpg`, and makes the 1600 px quick copy on the product
  (same rules as the Website page; skipped when the product already has 8 photos).
- Same `shot_id` again → the first answer, nothing new stored.
- Largest accepted body: 25 MB.
→ `{"shot": {…}, "product": <same shape as get_product_web>}`

### `get_product_shots` (GET, app)
`item_code` → `{"product": <get_product_web shape>, "shots": [{"shot_id", "status", "kind", "look", "taken_at", "thumb_url"}], "outputs": [… as in get_review_queue]}`

### `get_review_queue` (GET, app)
`item_code` optional. → `{"items": [{"output_id", "product", "name", "channel", "look", "status", "url", "thumb_url",
"before": [{"shot_id", "thumb_url"}], "replaces_photo_id"}]}` — candidates first, newest first.

### `decide_output` (POST, app)
`{"output_id", "action": "approve" | "approve_add" | "reject" | "more", "look"?, "prompt"?}`
- `approve` on a `website` output: the picture takes the place of the photo now standing for its first shot (at first
  the quick copy; same cover position); that photo is removed; the original stays. `post`/`story`/`square`: only
  marked approved (for social use).
- `approve_add`: any channel; put it on the product as an extra photo (an AI scene next to the plain picture).
  Refused when the product already has 8.
- `more`: optional `look` and/or a one-off `prompt`; Studios makes new candidates (read through `get_decisions`).
→ `{"output": {…}, "product": <get_product_web shape>}`

### `skip_shot` (POST, app)
`{"shot_id"}` — no editing needed; the quick copy stays as the product photo.

Deleting a product photo (`website.delete_product_photo`, the phone's Delete / Delete & retake) also marks the shots
behind it `skipped` and rejects their outputs still waiting (with decision rows, so Studios mirrors the rejects).

### `get_looks` (GET, app or key) / `save_look` (POST, app)
Look: `{"name", "label", "website_background", "prompt", "negative_prompt", "default_for": ["Saree", …], "enabled"}`.
`website_background` is a colour pair like `"#2b2122,#140f10"` or `"backdrop:<file>"`. The list starts with Studios'
current looks; the owner adds and edits them from the POS. `save_look` with an existing `name` updates it.

## Calls for Studios (laptop)

### `get_pending_shots` (GET, key)
`limit` (default 50). Shots with status `captured`, oldest first. (Requests for more versions come through `get_decisions`.)
```json
{"success": true,
 "shots": [{"shot_id": "…", "product": "TMPL-COTTONKU", "item_code": "COTTONKU-STD-RED-M", "name": "Cotton Kurti",
            "name_bn": "সুতি কুর্তি", "category": "Kurti", "barcode": "FER01042", "kind": "whole",
            "look": "", "taken_at": "…", "sha256": "…", "bytes": 8123456, "file_name": "fer01042-cotton-kurti-o01.jpg"}]}
```

### `download_shot` (GET, key)
`shot_id` → the original JPEG bytes (`Content-Type: image/jpeg`). Not JSON.

### `mark_collected` (POST, key)
`{"shots": [{"shot_id", "sha256"}]}` — only after the copy on the laptop has been checked against `sha256`.
→ `{"collected": [...], "refused": [...]}`; a refused shot (wrong hash) stays `captured`.

### `upload_output` (POST, key)
Body: JPEG bytes. Query string: `output_key` (made by Studios, unique; sending it twice is safe), `product`,
`shot_ids` (comma-separated), `channel`, `look`, `engine` (`local` | `comfyui`), `sha256`, `parent_output_id`
(when made for a `more` request).
→ `{"output": {…}}` (status `candidate`).

### `withdraw_output` (POST, key)
`{"output_ids": [...]}` — Studios remade these (the owner edited the photo: rotate, crop, light). Outputs still
`candidate` become `rejected` without a decision row; decided ones are left alone. → `{"withdrawn": [...]}`.

### `get_decisions` (GET, key)
`since` (a number from the last answer; 0 the first time) →
`{"decisions": [{"seq", "output_id", "product", "action", "look", "prompt"}], "next": 123}`.
Studios keeps `next` and mirrors approvals and rejections in its own database; for `more` it makes new versions
(with `parent_output_id` set) in the given look, or with the given prompt when there is one.

### `get_picture` (GET, app)
`kind` (`shot` | `output` | `photo`), `id`, `size` (`thumb` 400 px | `view` 1200 px | `full`) → JPEG bytes. Under
`/api/` so phones reach it through the shop PC (plain `/files/` links do not pass the counter).

## Built and tested (16 Nov 2026)

`tillpost/api/studio.py`, record types Tillpost Studio Shot / Output / Decision / Look, patch `seed_studio_looks`,
tests `tillpost/tests/test_studio.py` (10). Checked over HTTP on the sandbox: a 19 MB photo as the raw body is stored
byte for byte, download without the key is refused.

## Not in this version

Deleting originals, editing on the phone, video, the website's page pictures (those come with the website admin
in the POS), automatic approval.

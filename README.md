# Tillpost

**An offline-first point of sale for small clothing shops: an Android phone app, a Linux counter app, and an ERPNext backend.**

Tillpost was built for a real family clothing shop in Bangladesh. It runs the shop every day and has been used
at a trade fair, where the internet comes and goes. The shop's own branding has been taken out. This repository
is the same system with a neutral brand and a demo shop, so anyone can run it for their own store.

*Tillpost*: a till that posts every sale exactly once, online or not.

![A sale at the counter: scan two items, take cash, print the receipt](docs/demo.gif)

The phone app has a light and a dark theme (it follows the phone, or pick one in Settings). The counter app is dark only.

![Phone app, dark: counter, products, finance and reports](docs/screenshots/phone-strip-dark.png)

![Phone app, light: counter, products, finance and reports](docs/screenshots/phone-strip-light.png)

*All screenshots come from the demo shop in this repository (`docker compose up`); every name and number is made up.*

## What it does

**On the phone (Android)**
- Sell from the phone, even offline. Sales wait in an outbox and are sent once the connection returns. A sale can never be counted twice.
- Offline product catalog with photos and search; scan barcodes with the camera.
- Add products on the spot: name, category, sizes and colours, price, photos.
- Print barcode and price stickers on a Bluetooth label printer (TSPL), straight from the phone.
- Restock, supplier returns, buying trips (record pieces at the wholesaler, price them later).

**At the counter (Linux desktop)**
- Keyboard-first selling: scanner and search, 3 held carts, discounts, split payment, receipts.
- Mobile payments (bKash/Nagad): the incoming payment SMS is matched to the sale automatically. A transaction ID can only be claimed once.
- Products and variants, size profiles per category, stock and stock ledger.
- Purchasing with landed costs, suppliers, corrections with supervisor approval.
- Customers, loyalty points and *halkhata* (customer credit).
- Money: cash drawer shifts, accounts, bills, simple charts.
- Reports: sales KPIs, profit, a "data health" page that links each problem to its fix.
- Staff logins with 6-digit PINs and roles; owner "master" approval for risky actions.
- Bangla and English UI.

**Behind it**
- ERPNext does the real bookkeeping: stock ledger, accounts, invoices. Tillpost is a Frappe app on top; it never changes ERPNext's own code.
- Optional: WhatsApp/SMS receipts through n8n (`deploy/integrations/`).

## How it fits together

```mermaid
flowchart LR
  phone["Android phone app<br/>(offline outbox, catalog,<br/>Bluetooth sticker printer)"]
  counter["Linux counter app<br/>(keyboard POS, payment SMS)"]
  server["Shop server<br/>ERPNext + tillpost app<br/>(Docker)"]
  studio["Photo studio service<br/>(optional, separate)"]
  web["Shop website<br/>(optional, separate)"]
  phone -- "Wi-Fi: via the counter, or direct" --> server
  counter -- "REST API" --> server
  studio -- "fetches new product photos,<br/>returns edited ones for approval" --> server
  server -- "products, stock, orders<br/>(docs/WEBSITE_API.md)" --> web
```

- **`app/`**: one Flutter code base. On Android it is the phone app; on Linux it is the counter app.
- **`backend/`**: the `tillpost` Frappe app: the API the apps call (`tillpost/api/`), extra fields and doctypes, receipts, label printing.
- **`demo/` + `docker-compose.yml`**: a demo shop with sample products.
- **`docs/`**: API contracts for a website and a photo studio service.

## Quick start

You need Docker. The first start downloads ERPNext and builds the demo shop, which takes about 5 to 10 minutes.

```bash
git clone https://github.com/sbferdous/tillpost.git
cd tillpost
docker compose up -d
docker compose logs -f init-site      # wait for "Demo shop ready"
```

The demo server answers on `http://127.0.0.1:8082`. Then run the app (needs [Flutter](https://docs.flutter.dev/get-started/install)):

```bash
cd app
flutter pub get
flutter run -d linux        # counter app; or plug in an Android phone and use: flutter run
```

Debug builds connect to `127.0.0.1:8082` by themselves. Demo logins (all made up; change them for real use):

| Who | Login |
|---|---|
| Cashier | "Demo Cashier", PIN `123456` |
| Owner | `owner` / `Till-demo-2468` |
| Master approval | `Master-demo-1357` |
| ERPNext admin | `Administrator` / `admin` |

Try scanning or typing barcode `DEMO0001`.

To remove the demo and its data: `docker compose down -v`.

## Tests

```bash
cd app && flutter test                       # 380 app tests, no server needed
docker compose exec backend bench --site tillpost.localhost run-tests --app tillpost   # ~290 backend tests, on the demo site
```

## Tech stack

Flutter and Dart (Android and Linux desktop) · Python, Frappe framework and ERPNext v16 · MariaDB, Redis · Docker Compose ·
TSPL label printing over Bluetooth · n8n (optional receipts).

## Status

Running in production in one shop since November 2026. The production installer (shop server, counters, updates)
is still specific to that shop and is not in this repository yet; see the issues if you want to help make it
general.

## Licence

GPL-3.0, the same licence as ERPNext. See [LICENSE](LICENSE).

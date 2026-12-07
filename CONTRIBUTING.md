# Contributing

Thanks for helping. Small, focused pull requests are easiest to review.

## Set up

1. Start the demo server: `docker compose up -d` (see the README).
2. Run the app against it: `cd app && flutter pub get && flutter run -d linux`.
3. Backend code is in `backend/tillpost/`. After changing it, rebuild: `docker compose up -d --build`.

## Before you open a pull request

- `cd app && flutter analyze && flutter test` passes.
- Backend: `ruff check backend` passes, and `docker compose exec backend bench --site tillpost.localhost run-tests --app tillpost` for the parts you touched.
- New behaviour has a test.
- Never change ERPNext or Frappe core code. Everything goes in the `tillpost` app and uses ERPNext's own doctypes
  (Item, Sales Invoice, Customer, ...).
- The counter must keep selling when the network is down. Anything a cashier does offline goes through the outbox and
  must be safe to send twice.
- UI text needs both English and Bangla (`app/lib/l10n/`).

## Reporting bugs

Use the bug report template. Never paste real customer names, phone numbers or passwords into an issue.

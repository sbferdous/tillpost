SERVER="${TILLPOST_SERVER_URL:-http://127.0.0.1:8082}"
curl -sf -m 3 "$SERVER/api/method/ping" >/dev/null || { echo "No server at $SERVER: run docker compose up -d first." >&2; exit 1; }#!/usr/bin/env bash
# Phone app preview on this PC, against the demo server (docker compose up -d; default http://127.0.0.1:8082), hot-reloading while code changes.
#   scripts/phone_preview.sh          start (window opens; keeps running)
#   kill -USR1 $(cat ~/.tillpost-dev/preview.pid)   hot reload   (-USR2 = full restart)
# Data lives in ~/.tillpost-dev, never in ~/.tillpost (the shop app's own files on this laptop).
set -euo pipefail
cd "$(dirname "$0")/../app"
mkdir -p "$HOME/.tillpost-dev"
curl -sf -m 3 http://127.0.0.1:8082/api/method/ping >/dev/null || { echo "Test server is off: run scripts/sandbox.sh up first." >&2; exit 1; }
export TILLPOST_HOME="$HOME/.tillpost-dev" TILLPOST_PHONE_PREVIEW=1 TILLPOST_PREVIEW_CAMERA=1 TILLPOST_TEST_MODE=1 TILLPOST_SERVER_URL="$SERVER"
unset TILLPOST_PROD_URL TILLPOST_UPDATE_URL TILLPOST_CLIENT_ROOT
exec flutter run -d linux --pid-file "$HOME/.tillpost-dev/preview.pid" "$@"

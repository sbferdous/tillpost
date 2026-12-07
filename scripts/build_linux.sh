#!/usr/bin/env bash
# Builds the Flutter Linux release and packs it as build/release/tillpost-linux-x64-<version>.tar.gz
# (top folder tillpost/: binary + lib/ + data/), the bundle deploy/install.sh installs to /opt/tillpost/bin.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/app"
OUT_DIR="$ROOT_DIR/build/release"
VERSION="$(sed -n 's/^version: *//p' "$APP_DIR/pubspec.yaml")"

BUILD="${VERSION##*+}"
cd "$APP_DIR"
# The build number is baked in so the app can tell when the update channel has something newer.
flutter build linux --release --dart-define=TILLPOST_BUILD="$BUILD" --dart-define=TILLPOST_VERSION="${VERSION%%+*}"

BUNDLE="$APP_DIR/build/linux/x64/release/bundle"
[[ -x "$BUNDLE/tillpost" ]] || { echo "release binary missing at $BUNDLE/tillpost" >&2; exit 1; }

mkdir -p "$OUT_DIR"
TARBALL="$OUT_DIR/tillpost-linux-x64-$VERSION.tar.gz"
tar -czf "$TARBALL" -C "$BUNDLE/.." --transform 's,^bundle,tillpost,' bundle
sha256sum "$TARBALL" > "$TARBALL.sha256"
echo "Linux bundle: $TARBALL"

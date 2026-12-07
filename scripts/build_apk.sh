#!/usr/bin/env bash
# Builds the arm64 release APK (the shop phones) and copies it to build/release/.
# Field phones are arm64: install app-arm64-v8a-release.apk.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$ROOT_DIR/app"
OUT_DIR="$ROOT_DIR/build/release"

VERSION="$(sed -n 's/^version: *//p' "$APP_DIR/pubspec.yaml")"
[[ -f "$HOME/.config/tillpost/android-key.properties" || -n "${TILLPOST_ANDROID_KEY_PROPERTIES:-}" ]] \
  || echo "WARNING: no release signing key (scripts/make_release_key.sh); this APK is debug-signed and phones can't update it in place."
cd "$APP_DIR"
flutter build apk --release --split-per-abi --target-platform android-arm64 \
  --dart-define=TILLPOST_BUILD="${VERSION##*+}" --dart-define=TILLPOST_VERSION="${VERSION%%+*}"

APK_DIR="$APP_DIR/build/app/outputs/flutter-apk"
[[ -f "$APK_DIR/app-arm64-v8a-release.apk" ]] || { echo "arm64 APK missing in $APK_DIR" >&2; exit 1; }

mkdir -p "$OUT_DIR"
cp "$APK_DIR/app-arm64-v8a-release.apk" "$OUT_DIR/"
(cd "$OUT_DIR" && sha256sum app-arm64-v8a-release.apk > apks.sha256)
ls -lh "$OUT_DIR/app-arm64-v8a-release.apk"

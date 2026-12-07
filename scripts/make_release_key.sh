#!/usr/bin/env bash
# Creates the Android release signing key (once per developer machine) in ~/.config/tillpost/.
# BACK IT UP (e.g. on a USB stick + password manager): phones only accept updates signed with this key;
# losing it means uninstalling the app on every phone.
set -euo pipefail
D="$HOME/.config/tillpost"; mkdir -p "$D"; chmod 700 "$D"
[[ ! -f "$D/android-release.jks" ]] || { echo "Key already exists: $D/android-release.jks"; exit 0; }
PW="$(openssl rand -hex 16)"
keytool -genkeypair -noprompt -keystore "$D/android-release.jks" -storetype PKCS12 -alias tillpost -keyalg RSA \
  -keysize 4096 -validity 10000 -storepass "$PW" -keypass "$PW" -dname "CN=Tillpost, O=Tillpost, L=Demo Town, C=BD"
printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=tillpost\nkeyPassword=%s\n' "$D/android-release.jks" "$PW" "$PW" > "$D/android-key.properties"
chmod 600 "$D/android-release.jks" "$D/android-key.properties"
echo "Created $D/android-release.jks — back up the whole $D folder now."

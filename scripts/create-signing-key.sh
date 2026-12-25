#!/usr/bin/env bash
# Creates a release key of your own in ~/.signing/fire-tools-mobile, where the Gradle build looks for it.
#
# It is for a fork or your own builds. Android only installs an update signed with the same key, so it
# cannot update an app from the releases of fire-tools-inc/fire-tools-mobile.
set -euo pipefail

folder="${SIGNING_DIR:-$HOME/.signing}/fire-tools-mobile"
keystore="$folder/release.jks"

fail() {
  echo "$*" >&2
  exit 1
}

for tool in keytool openssl; do
  command -v "$tool" >/dev/null || fail "Missing $tool"
done
[[ ! -e "$keystore" ]] || fail "$keystore already exists. Release builds are signed with it."

umask 077
mkdir -p "$folder"
openssl rand -hex 24 >"$folder/release.password"
keytool -genkeypair -keystore "$keystore" -storetype PKCS12 \
  -storepass:file "$folder/release.password" -alias fire-tools -keyalg RSA -keysize 4096 \
  -validity 36500 -dname "CN=Fire Tools"
echo "Done: release builds are now signed with $keystore."
echo "Back up $folder: losing it means no more updates to installed apps."

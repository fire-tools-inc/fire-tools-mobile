#!/usr/bin/env bash
# Builds the iOS app without a signature and packs it as an .ipa for a GitHub release.
#
# iOS does not open unsigned apps: whoever installs it signs it with their own Apple ID, with a sideloading tool.
set -euo pipefail

cd "$(dirname "$0")/.."

fail() {
  echo "$*" >&2
  exit 1
}

[[ "$(uname)" == Darwin ]] || fail "Building for iOS needs a Mac"
for tool in flutter xcrun ditto zip shasum; do
  command -v "$tool" >/dev/null || fail "Missing $tool"
done
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 ||
  fail "No iOS SDK. Select Xcode: sudo xcode-select -s /Applications/Xcode.app"

flutter build ios --release --no-codesign

app=build/ios/iphoneos/Runner.app
[[ -d "$app" ]] || fail "The build did not write $app"
# A provisioning profile holds the team and the device identifiers of whoever built it.
[[ ! -e "$app/embedded.mobileprovision" ]] || fail "$app has a provisioning profile. Run flutter clean and try again."

version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")"
folder="$PWD/build/ios/ipa"
name="fire-tools-mobile-v$version-unsigned.ipa"

staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
mkdir -p "$staging/Payload" "$folder"
ditto "$app" "$staging/Payload/Runner.app"
rm -f "$folder/$name" "$folder/$name.sha256"
(cd "$staging" && zip --quiet --recurse-paths --symlinks -X "$folder/$name" Payload)
(cd "$folder" && shasum -a 256 "$name" >"$name.sha256")

echo "Done: build/ios/ipa/$name"
cat "$folder/$name.sha256"

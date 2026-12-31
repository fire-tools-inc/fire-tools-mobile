#!/usr/bin/env bash
# Prints the version name and the Android version code of the next release, such as "0.1.7 8".
#
# Usage: git tag | scripts/release-version.sh <run number> [pubspec.yaml]
#
# The name is major.minor from pubspec.yaml plus the number of the workflow run. The code is one more than that
# number, because v0.1.0 has code 1. The app computes it the same way (versionCodeOf in ReleaseFeed.kt).
set -euo pipefail

fail() {
  echo "$*" >&2
  exit 1
}

run="${1:-}"
pubspec="${2:-$(cd "$(dirname "$0")/.." && pwd)/pubspec.yaml}"
[[ "$run" =~ ^[1-9][0-9]*$ ]] || fail "Not a run number: '$run'"
base="$(sed -nE 's/^version: ([0-9]+\.[0-9]+)\.[0-9]+(\+[0-9]+)?$/\1/p' "$pubspec")"
[[ -n "$base" ]] || fail "No version like 0.1.0+1 in $pubspec"
version="$base.$run"

while read -r tag; do
  [[ "$tag" =~ ^v([0-9]+\.[0-9]+\.([0-9]+))$ ]] || continue
  released="${BASH_REMATCH[1]}"
  patch="${BASH_REMATCH[2]}"
  newest="$(printf '%s\n' "$released" "$version" | sort -V | tail -n 1)"
  if [[ "$released" == "$version" || "$newest" == "$released" ]] || ((run <= patch)); then
    fail "$version is not higher than $tag, which is already released. Start a new run of the workflow instead of repeating an old one."
  fi
done
echo "$version $((run + 1))"

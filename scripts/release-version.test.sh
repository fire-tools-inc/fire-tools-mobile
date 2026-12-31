#!/usr/bin/env bash
# Tests scripts/release-version.sh.
set -euo pipefail

script="$(cd "$(dirname "$0")" && pwd)/release-version.sh"
pubspec="$(mktemp)"
trap 'rm -f "$pubspec"' EXIT
failed=0

# expect <pubspec version> <run number> <tags, separated by spaces> <answer, or "error">
expect() {
  echo "version: $1" >"$pubspec"
  local actual
  actual="$(tr ' ' '\n' <<<"$3" | "$script" "$2" "$pubspec" 2>/dev/null)" || actual=error
  if [[ "$actual" == "$4" ]]; then
    echo "ok: $1 in run $2 after [$3] is $4"
  else
    echo "FAILED: $1 in run $2 after [$3] is $actual, expected $4" >&2
    failed=1
  fi
}

expect 0.1.0+1 1 "v0.1.0" "0.1.1 2"
expect 0.1.0+1 10 "v0.1.0 v0.1.9" "0.1.10 11"
expect 0.2.0 11 "v0.1.10 nightly v0.3" "0.2.11 12"
expect 0.1.0+1 9 "v0.1.9" error
expect 0.1.0+1 9 "v0.1.10" error
expect 0.1.0+1 12 "v0.2.11" error
expect 0.2.0+1 1 "v0.1.10" error
expect 0.1.0+1 0 "" error
expect broken 1 "" error
exit "$failed"

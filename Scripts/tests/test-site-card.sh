#!/usr/bin/env bash
# Compiles SiteCard.swift against the companion fixture. No app, no catalog file.
set -euo pipefail
cd "$(dirname "$0")/../.."
FIXTURE="../terrier-gpt-companion/tools/fixtures/site-card.json"
if [[ ! -f "$FIXTURE" ]]; then
  echo "missing $FIXTURE" >&2
  exit 1
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cp Scripts/tests/site-card-main.swift "$WORK/main.swift"
xcrun swiftc -O -o "$WORK/driver" \
  Groups/Automation/SiteCard.swift \
  "$WORK/main.swift"
"$WORK/driver" "$FIXTURE"

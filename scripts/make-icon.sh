#!/usr/bin/env bash
# Renders Baton's mark (BatonUI's BatonLogo) into Resources/AppIcon.icns.
set -euo pipefail
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
swift run BatonPreview "$TMP" appicon
iconutil -c icns "$TMP/AppIcon.iconset" -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"

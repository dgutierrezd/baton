#!/usr/bin/env bash
# Builds dist/Baton.app (menu-bar only, ad-hoc signed). --install copies it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product BatonApp
BIN=$(swift build -c release --show-bin-path)
APP=dist/Baton.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS"
cp "$BIN/BatonApp" "$APP/Contents/MacOS/Baton"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/Baton.app && cp -R "$APP" /Applications/ && echo "Installed /Applications/Baton.app"
fi

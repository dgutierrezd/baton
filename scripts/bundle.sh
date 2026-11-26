#!/usr/bin/env bash
# Builds dist/Baton.app (menu-bar only). --install copies it to /Applications.
# Signs with your Apple Development certificate (or $BATON_SIGN_IDENTITY) so the app keeps the same identity
# across rebuilds: macOS ties Accessibility/Reminders permissions to it. Ad-hoc signing (the fallback) changes
# identity on every build, so those permissions silently stop applying and have to be granted again.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product BatonApp
BIN=$(swift build -c release --show-bin-path)
APP=dist/Baton.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/BatonApp" "$APP/Contents/MacOS/Baton"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"   # regenerate: scripts/make-icon.sh
IDENTITY=${BATON_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')}
if [[ -n "$IDENTITY" ]]; then
  codesign --force --sign "$IDENTITY" "$APP"
else
  echo "warning: no Apple Development certificate; signing ad-hoc (permissions reset on every rebuild)" >&2
  codesign --force --sign - "$APP"
fi
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/Baton.app && cp -R "$APP" /Applications/ && echo "Installed /Applications/Baton.app"
fi

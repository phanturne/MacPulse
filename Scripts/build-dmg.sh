#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/MacPulse.app"
DMG_OUT="$ROOT_DIR/dist/MacPulse.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
    "$ROOT_DIR/Scripts/build-app.sh"
fi

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -R "$APP_BUNDLE" "$STAGE_DIR/MacPulse.app"
ln -s /Applications "$STAGE_DIR/Applications"

rm -f "$DMG_OUT"
hdiutil create \
    -volname "MacPulse" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_OUT" >/dev/null

echo "Created DMG: $DMG_OUT"
ls -lh "$DMG_OUT"

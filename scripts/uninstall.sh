#!/usr/bin/env bash
#
# Fully remove Vani: quits it, deletes the bundle, resets permissions, and
# clears temp recordings. Safe to run multiple times.
#
# Usage:
#   ./scripts/uninstall.sh                # /Applications
#   ./scripts/uninstall.sh ~/Applications # custom location

set -euo pipefail

DEST_DIR="${1:-/Applications}"
BUNDLE_ID="com.vani.app"
APP_BUNDLE="$DEST_DIR/Vani.app"

echo "▸ Quitting Vani (if running)…"
osascript -e 'tell application "Vani" to quit' 2>/dev/null || true
sleep 0.5
pgrep -x "Vani" >/dev/null && killall -9 Vani 2>/dev/null || true

if [[ -d "$APP_BUNDLE" ]]; then
  echo "▸ Removing $APP_BUNDLE"
  rm -rf "$APP_BUNDLE"
else
  echo "▸ No bundle at $APP_BUNDLE (skipping)"
fi

echo "▸ Resetting TCC entries for $BUNDLE_ID…"
tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true

TMP_DIR="${TMPDIR:-/tmp}/Vani"
if [[ -d "$TMP_DIR" ]]; then
  echo "▸ Clearing recording cache at $TMP_DIR"
  rm -rf "$TMP_DIR"
fi

echo "▸ Clearing UserDefaults for $BUNDLE_ID…"
defaults delete "$BUNDLE_ID" 2>/dev/null || true

echo ""
echo "✔ Uninstall complete."
echo ""
echo "If Vani still appears in System Settings → Privacy & Security → Accessibility,"
echo "select it and press the - button to remove the stale entry."

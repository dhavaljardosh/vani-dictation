#!/usr/bin/env bash
#
# Build Vani, wrap the binary as Vani.app, install it to /Applications,
# reset any stale TCC (permission) entries, and launch it.
#
# Usage:
#   ./scripts/install.sh                # /Applications
#   ./scripts/install.sh ~/Applications # custom location

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$HERE"

DEST_DIR="${1:-/Applications}"
APP_NAME="Vani"
BUNDLE_ID="com.vani.app"
APP_BUNDLE="$DEST_DIR/$APP_NAME.app"

echo "▸ Building Vani (release)…"
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/Vani"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "✗ Build succeeded but binary not found at $BIN_PATH"
  exit 1
fi

echo "▸ Assembling $APP_NAME.app…"
STAGE="$(mktemp -d)"
APP="$STAGE/$APP_NAME.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_PATH" "$APP/Contents/MacOS/$APP_NAME"
cp "Sources/Vani/Resources/Info.plist" "$APP/Contents/Info.plist"

printf "APPL????" > "$APP/Contents/PkgInfo"

# ---------- Icon ----------
# Accept any of: a real .iconset directory, or a single image file named
# AppIcon.<ext> (png/jpg/jpeg/tiff/heic). We hand it to `sips` which handles
# format detection, then produce AppIcon.icns via iconutil.
resolve_icon_source() {
  local candidate

  # Prefer an existing .iconset DIRECTORY.
  if [[ -d "Sources/Vani/Resources/AppIcon.iconset" ]]; then
    echo "DIR:Sources/Vani/Resources/AppIcon.iconset"
    return
  fi

  # Otherwise, any AppIcon.* file that sips can read.
  for candidate in Sources/Vani/Resources/AppIcon.*; do
    [[ -e "$candidate" ]] || continue
    [[ -d "$candidate" ]] && continue
    # sips --getProperty format exits 0 iff it understands the file.
    if sips --getProperty format "$candidate" >/dev/null 2>&1; then
      echo "IMG:$candidate"
      return
    fi
  done

  echo ""
}

ICON_SRC="$(resolve_icon_source)"
if [[ -n "$ICON_SRC" ]]; then
  KIND="${ICON_SRC%%:*}"
  PATH_="${ICON_SRC#*:}"
  ICONSET="$STAGE/AppIcon.iconset"

  if [[ "$KIND" == "DIR" ]]; then
    echo "▸ Using existing iconset at $PATH_"
    cp -R "$PATH_" "$ICONSET"
  else
    echo "▸ Generating iconset from $PATH_"
    mkdir -p "$ICONSET"

    # Force-convert the source to a square PNG master first. `sips -s format
    # png` actually re-encodes (the extension alone isn't enough — sips keeps
    # the input's format unless told otherwise). We then resize that master
    # for each iconset slot, which is faster and avoids repeated JPEG→PNG
    # transcoding.
    MASTER="$STAGE/AppIcon-master.png"
    sips -s format png "$PATH_" --out "$MASTER" >/dev/null
    sips -z 1024 1024 "$MASTER" --out "$MASTER" >/dev/null

    sips -s format png -z 16   16   "$MASTER" --out "$ICONSET/icon_16x16.png"      >/dev/null
    sips -s format png -z 32   32   "$MASTER" --out "$ICONSET/icon_16x16@2x.png"   >/dev/null
    sips -s format png -z 32   32   "$MASTER" --out "$ICONSET/icon_32x32.png"      >/dev/null
    sips -s format png -z 64   64   "$MASTER" --out "$ICONSET/icon_32x32@2x.png"   >/dev/null
    sips -s format png -z 128  128  "$MASTER" --out "$ICONSET/icon_128x128.png"    >/dev/null
    sips -s format png -z 256  256  "$MASTER" --out "$ICONSET/icon_128x128@2x.png" >/dev/null
    sips -s format png -z 256  256  "$MASTER" --out "$ICONSET/icon_256x256.png"    >/dev/null
    sips -s format png -z 512  512  "$MASTER" --out "$ICONSET/icon_256x256@2x.png" >/dev/null
    sips -s format png -z 512  512  "$MASTER" --out "$ICONSET/icon_512x512.png"    >/dev/null
    sips -s format png -z 1024 1024 "$MASTER" --out "$ICONSET/icon_512x512@2x.png" >/dev/null
  fi

  if ! iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"; then
    echo "✗ iconutil failed — dropping CFBundleIconFile so macOS uses the default icon"
    /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$APP/Contents/Info.plist" 2>/dev/null || true
  fi
else
  echo "▸ No AppIcon source found — using default (dropping CFBundleIconFile from Info.plist)."
  # Strip the reference so macOS doesn't hunt for a missing file.
  /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$APP/Contents/Info.plist" 2>/dev/null || true
fi

# ---------- Sign ----------
# Ad-hoc sign. The cdhash will differ on every build, so TCC grants from the
# previous build won't transfer. We handle that in the TCC-reset step below.
echo "▸ Ad-hoc code-signing…"
codesign --force --deep --sign - "$APP" >/dev/null

# ---------- Quit running instance ----------
if pgrep -x "Vani" >/dev/null; then
  echo "▸ Quitting running Vani…"
  osascript -e 'tell application "Vani" to quit' 2>/dev/null || true
  for _ in 1 2 3 4 5 6; do
    pgrep -x "Vani" >/dev/null || break
    sleep 0.5
  done
  pgrep -x "Vani" >/dev/null && killall -9 Vani 2>/dev/null || true
fi

# ---------- Reset stale TCC entries ----------
# macOS binds Accessibility/Microphone grants to the code-signature hash
# (cdhash) of the specific binary. Ad-hoc signed rebuilds have a new cdhash
# each time, which is why System Settings can show "Vani: enabled" while
# AXIsProcessTrusted() returns false. Clearing the entries forces a fresh,
# clean grant against the new build.
echo "▸ Resetting TCC entries for $BUNDLE_ID (you will re-grant Accessibility once)…"
tccutil reset All "$BUNDLE_ID" >/dev/null 2>&1 || true

# ---------- Install ----------
if [[ -d "$APP_BUNDLE" ]]; then
  echo "▸ Removing existing $APP_BUNDLE"
  rm -rf "$APP_BUNDLE"
fi

echo "▸ Installing to $DEST_DIR"
mkdir -p "$DEST_DIR"
mv "$APP" "$DEST_DIR/"

rm -rf "$STAGE"

echo ""
echo "✔ Installed: $APP_BUNDLE"
echo ""
echo "Launching Vani…"
open "$APP_BUNDLE"

cat <<EOF

First-run checklist:
  1. Grant Microphone when prompted.
  2. Grant Accessibility:
        System Settings → Privacy & Security → Accessibility → enable Vani.
     (If Vani is already listed as on, toggle it OFF then ON once —
      macOS re-binds the grant to the new code hash.)
  3. Quit and relaunch Vani once after granting so AXIsProcessTrusted()
     picks up the fresh trust.
  4. Hold Control anywhere to dictate; release to paste.

Verify typing works independently:
  Click the Vani icon in the menubar → "Test Paste into Focused Field…",
  then click into any text box within 1 second.
EOF

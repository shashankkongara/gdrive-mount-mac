#!/bin/bash
# Builds GDriveMount.app (menu bar app) and installs it to /Applications
# (or ~/Applications if /Applications isn't writable).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$HERE/build/GDriveMount.app"
rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$HERE/Info.plist" "$OUT/Contents/Info.plist"
xcrun swiftc -O -parse-as-library -swift-version 5 \
  -target "$(uname -m)-apple-macos13.0" \
  -o "$OUT/Contents/MacOS/GDriveMount" "$HERE/GDriveMountApp.swift"
codesign --force --sign - "$OUT" >/dev/null 2>&1 || true

DEST=/Applications
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
pkill -x GDriveMount 2>/dev/null || true
rm -rf "$DEST/GDriveMount.app"
cp -R "$OUT" "$DEST/"
echo "$DEST/GDriveMount.app"

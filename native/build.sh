#!/bin/bash
# Builds the native game into ../dist/Skybound Metal.app. Needs Xcode command line tools.
set -euo pipefail
cd "$(dirname "$0")"
APP="${1:-../dist/Skybound Metal.app}" # give another path to build a copy elsewhere
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# ONE=1 builds only for this Mac's own chip, which is quicker while trying things out. Otherwise it runs on Apple silicon and Intel.
ARCHS="arm64 x86_64"; if [ -n "${ONE:-}" ]; then ARCHS=$(uname -m); fi
P=(); for a in $ARCHS; do swiftc -O -wmo -swift-version 5 -target "$a-apple-macos14.0" -o "$TMP/$a" Sources/*.swift & P+=($!); done
for p in "${P[@]}"; do wait $p; done
lipo -create $(for a in $ARCHS; do echo "$TMP/$a"; done) -output "$TMP/Skybound"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$TMP/Skybound" "$APP/Contents/MacOS/Skybound"
cp Resources/* "$APP/Contents/Resources/"
swift ../mac/icon.swift "$TMP/icon.png"
mkdir "$TMP/icon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/icon.iconset" -o "$APP/Contents/Resources/icon.icns"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" 2>/dev/null
echo "Built $APP"

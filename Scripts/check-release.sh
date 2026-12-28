#!/bin/bash
# Validate a local distribution build without contacting Apple or writing to peripherals.
set -euo pipefail
cd "$(dirname "$0")/.."
for script in Scripts/*.sh; do bash -n "$script"; done
swift build -Xswiftc -warnings-as-errors
./Scripts/build-app.sh --public

APP=dist/Public/Desktudio.app
RES="$APP/Contents/Resources"
BIN="$APP/Contents/MacOS/Desktudio"
codesign --verify --deep --strict "$APP"
plutil -lint "$APP/Contents/Info.plist" Scripts/Desktudio.entitlements
for file in AppIcon.icns LICENSE ASSET_CREDITS.md; do
    [[ -s "$RES/$file" ]] || { echo "Missing $file" >&2; exit 1; }
done
if plutil -extract CFBundleIconName raw "$APP/Contents/Info.plist" >/dev/null 2>&1; then
    [[ -s "$RES/Assets.car" ]] || { echo "Missing icon catalog" >&2; exit 1; }
fi
for file in ukiru-mat.jpg ipad-screen.jpg Plants VIA; do
    [[ ! -e "$RES/$file" ]] || { echo "Found local resource $file" >&2; exit 1; }
done
for map in diff nor_gl rough; do
    [[ -s "$RES/Materials/dark_wood_${map}_2k.jpg" ]] || { echo "Missing wood map $map" >&2; exit 1; }
done
for name in $(grep -Eo '"[a-zA-Z0-9_]+\.hdr"' Sources/Desktudio/Scene/Environment/DeskPhotoSky.swift | tr -d '"' | sort -u); do
    [[ -s "$RES/Environments/$name" ]] || { echo "Missing panorama $name" >&2; exit 1; }
done
"$BIN" --selftest --offline --demo-wallpaper
echo "Local checks passed for $APP"

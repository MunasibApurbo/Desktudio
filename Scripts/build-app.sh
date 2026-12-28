#!/bin/bash
# Builds a signed app with the Command Line Tools or full Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

OUTPUT=dist
case "$*" in
    "") ;;
    --public) OUTPUT=dist/Public ;;
    *) echo "Usage: $0 [--public]" >&2; exit 2 ;;
esac
mkdir -p "$OUTPUT"
swift build -c release

# Package on the destination volume so failures leave the last verified build in place.
STAGE="$(mktemp -d "$PWD/$OUTPUT/.package.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/Desktudio.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Desktudio "$APP/Contents/MacOS/Desktudio"
strip -x "$APP/Contents/MacOS/Desktudio"

generate_icon() {
    cat Sources/Desktudio/Views/Components/DesktudioLogo.swift Scripts/make-icon.swift | swift - "$@"
}
ICON_NAME=""
if xcrun --find actool >/dev/null 2>&1; then
    generate_icon "$STAGE/AppIcon.icon"
    xcrun actool "$STAGE/AppIcon.icon" --compile "$APP/Contents/Resources" \
        --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
        --output-partial-info-plist "$STAGE/partial.plist" --output-format human-readable-text
    ICON_NAME='<key>CFBundleIconName</key><string>AppIcon</string>'
else
    # Command Line Tools alone can only package a static Finder icon.
    generate_icon "$STAGE/AppIcon.iconset"
    iconutil -c icns "$STAGE/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
fi
RES="$APP/Contents/Resources"
cp Resources/ASSET_CREDITS.md LICENSE "$RES/"
mkdir -p "$RES"/{Environments,Materials}
panoramas=$(grep -Eo '"[a-zA-Z0-9_]+\.hdr"' Sources/Desktudio/Scene/Environment/DeskPhotoSky.swift | tr -d '"' | sort -u)
for file in $panoramas; do
    cp "Resources/Environments/$file" "$RES/Environments/"
done
cp Resources/Materials/dark_wood_{diff,nor_gl,rough}_2k.jpg "$RES/Materials/"

xml_escape() {
    printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/"/\&quot;/g' -e "s/'/\&apos;/g"
}

BUNDLE_ID="${BUNDLE_ID:-io.github.munasibapurbo.desktudio}"
APP_VERSION="${APP_VERSION:-2.1}"
APP_BUILD="${APP_BUILD:-2.1}"
APP_COPYRIGHT="${APP_COPYRIGHT:-© 2026 Munasib Apurbo}"

ESC_BUNDLE_ID="$(xml_escape "$BUNDLE_ID")"
ESC_APP_VERSION="$(xml_escape "$APP_VERSION")"
ESC_APP_BUILD="$(xml_escape "$APP_BUILD")"
ESC_APP_COPYRIGHT="$(xml_escape "$APP_COPYRIGHT")"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Desktudio</string>
    <key>CFBundleDisplayName</key><string>Desktudio</string>
    <key>CFBundleIdentifier</key><string>${ESC_BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>Desktudio</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    $ICON_NAME
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key><string>${ESC_APP_VERSION}</string>
    <key>CFBundleVersion</key><string>${ESC_APP_BUILD}</string>
    <key>NSHumanReadableCopyright</key><string>${ESC_APP_COPYRIGHT}</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>NSAudioCaptureUsageDescription</key><string>Desktudio reads system audio playback to synchronize keyboard lighting with music.</string>
    <key>NSBluetoothAlwaysUsageDescription</key><string>Desktudio reads battery levels from your E-68 PRO keyboard and MCHOSE G7 mouse over Bluetooth.</string>
    <key>NSScreenCaptureUsageDescription</key><string>Desktudio samples colours from your screen to match keyboard lighting to what you are watching.</string>
    <key>NSAppleEventsUsageDescription</key><string>Desktudio scrubs video timelines in real time with the DS21 rotary knobs.</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

if [[ -n "${SUITE_RELEASE_URL:-}" ]]; then
    [[ "$SUITE_RELEASE_URL" == https://* ]] || { echo "Release URL requires HTTPS" >&2; exit 1; }
    plutil -replace SuiteReleasePage -string "$SUITE_RELEASE_URL" "$APP/Contents/Info.plist"
fi
plutil -lint "$APP/Contents/Info.plist" >/dev/null
find "$APP" -name '.DS_Store' -delete
xattr -cr "$APP"

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" == "Developer ID Application:"* ]]; then
    codesign --force --options runtime --timestamp --entitlements Scripts/Desktudio.entitlements --sign "$SIGN_IDENTITY" "$APP"
else
    codesign --force --entitlements Scripts/Desktudio.entitlements --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
DEST="$OUTPUT/Desktudio.app"
if [[ -e "$DEST" ]]; then mv "$DEST" "$STAGE/previous.app"; fi
if ! mv "$APP" "$DEST"; then
    if [[ -d "$STAGE/previous.app" ]]; then
        trap - EXIT
        mv "$STAGE/previous.app" "$DEST"
    fi
    exit 1
fi
echo "Built $PWD/$DEST (signed with: $SIGN_IDENTITY)"

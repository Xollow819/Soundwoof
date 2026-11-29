#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "${1:-}" != "--skip-build" ]]; then
    ./Scripts/build-app.sh >/dev/null
fi

app_path="dist/Soundwoof.app"
if [[ ! -d "$app_path" ]]; then
    echo "Missing $app_path. Run ./Scripts/build-app.sh first." >&2
    exit 1
fi

version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app_path/Contents/Info.plist")"
dmg_path="dist/Soundwoof-v${version}-arm64.dmg"

staging="$(mktemp -d "dist/.dmg.XXXXXX")"
trap 'rm -rf "$staging"' EXIT

ditto "$app_path" "$staging/Soundwoof.app"
ln -s /Applications "$staging/Applications"

if [[ -f Resources/AppIcon.icns ]] && xcrun -f SetFile >/dev/null 2>&1; then
    cp Resources/AppIcon.icns "$staging/.VolumeIcon.icns"
    "$(xcrun -f SetFile)" -a C "$staging" || true
fi

rm -f "$dmg_path"
hdiutil create \
    -volname "Soundwoof" \
    -srcfolder "$staging" \
    -ov \
    -format UDZO \
    "$dmg_path" >/dev/null

hdiutil verify "$dmg_path" >/dev/null
echo "$PWD/$dmg_path"

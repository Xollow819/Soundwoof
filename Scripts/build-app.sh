#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ "$(uname -m)" != arm64 ]]; then
    echo "Run this script on Apple silicon with a native arm64 terminal." >&2
    exit 1
fi

sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
if (( ${sdk_version%%.*} < 26 )); then
    echo "Soundwoof requires the macOS 26 SDK or newer to build." >&2
    exit 1
fi

swift build -c release --product Soundwoof
binary_dir="$(swift build -c release --show-bin-path)"

linked_sdk="$(xcrun vtool -show-build "$binary_dir/Soundwoof" | awk '$1 == "sdk" { print $2; exit }')"
if (( ${linked_sdk%%.*} < 26 )); then
    # Some SwiftPM versions copy the deployment target into the linked SDK field.
    # Use the native build system when this would opt out of the new system appearance.
    swift build -c release --product Soundwoof --build-system native --scratch-path .build/native
    binary_dir="$(swift build -c release --build-system native --scratch-path .build/native --show-bin-path)"
    linked_sdk="$(xcrun vtool -show-build "$binary_dir/Soundwoof" | awk '$1 == "sdk" { print $2; exit }')"
    if (( ${linked_sdk%%.*} < 26 )); then
        echo "The executable must be linked with macOS SDK 26 or newer for Liquid Glass." >&2
        exit 1
    fi
fi

signature="${SOUNDWOOF_SIGN_IDENTITY:--}"

mkdir -p dist
staging="$(mktemp -d "dist/.soundwoof.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Soundwoof.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary_dir/Soundwoof" "$bundle/Contents/MacOS/Soundwoof"
install -m 644 Scripts/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Resources/AppIcon.icns "$bundle/Contents/Resources/AppIcon.icns"
ditto Resources/FxSound "$bundle/Contents/Resources/FxSound"

codesign --force --sign "$signature" "$bundle"
# Replace only the app produced by this script, after the new bundle is signed.
destination="dist/Soundwoof.app"
if [[ -e "$destination" ]] && ! cmp -s "$destination/Contents/Info.plist" Scripts/Info.plist; then
    identifier="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$identifier" != com.soundwoof.macos ]]; then
        echo "Existing $destination has a different identity. Move it before rebuilding." >&2
        exit 1
    fi
fi
if [[ -e "$destination" ]]; then
    mv "$destination" "$staging/previous.app"
fi
if ! mv "$bundle" "$destination"; then
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$destination"; fi
    exit 1
fi
echo "$PWD/$destination"

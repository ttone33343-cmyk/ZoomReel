#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
spm() {
    if [ "${ZOOMREEL_SWIFTPM_NO_NESTED_SANDBOX:-0}" = 1 ]; then
        swift build "$@" --disable-sandbox
    else
        swift build "$@"
    fi
}
spm -c release
bin_dir="$(spm -c release --show-bin-path)"
app="$PWD/dist/ZoomReel.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
/usr/bin/install -m 755 "$bin_dir/ZoomReel" "$app/Contents/MacOS/ZoomReel"
/usr/bin/install -m 644 Info.plist "$app/Contents/Info.plist"
if [ -f "Resources/AppIcon.icns" ]; then
    /usr/bin/install -m 644 Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
fi
/usr/bin/plutil -lint "$app/Contents/Info.plist"
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
printf '%s\n' "$app"

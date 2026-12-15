#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:-0.1.0}"
APP_PATH="$PWD/dist/ZoomReel.app"
DMG_PATH="$PWD/dist/ZoomReel-${VERSION}-arm64.dmg"
STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

./scripts/build-app.sh

cp -R "$APP_PATH" "$STAGE_DIR/ZoomReel.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/First-Run-Note.txt" <<'EOF'
ZoomReel (Free Public Beta - Unsigned Ad-hoc Build)
===================================================
1. Drag ZoomReel.app into the Applications folder.
2. Because this free early beta is not yet notarized with an Apple Developer certificate,
   macOS Gatekeeper may show a warning on first launch.
3. To open safely:
   - Right-click (or Control-click) ZoomReel.app in Applications -> Open -> Open, OR
   - Run in Terminal: xattr -cr /Applications/ZoomReel.app && open /Applications/ZoomReel.app
4. On first launch, allow Screen Recording in System Settings -> Privacy & Security.
EOF

rm -f "$DMG_PATH"
hdiutil create \
  -volname "ZoomReel ${VERSION}" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

shasum -a 256 "$DMG_PATH"
ls -lh "$DMG_PATH"

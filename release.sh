#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -n "${1:-}" ]]; then
  NEW_VER="${1#v}"
  sed -i '' "/CFBundleShortVersionString/{n;s|<string>.*</string>|<string>${NEW_VER}</string>|;}" "$ROOT_DIR/build.sh"
fi
zsh "$ROOT_DIR/build.sh"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT_DIR/build/Mac2BT.app/Contents/Info.plist")
DIST_DIR="$ROOT_DIR/dist"
ZIP_PATH="$DIST_DIR/Mac2BT-v${VERSION}.zip"

mkdir -p "$DIST_DIR"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$ROOT_DIR/build/Mac2BT.app" "$ZIP_PATH"

SHA=$(shasum -a 256 "$ZIP_PATH" | awk '{print $1}')
sed -i '' "s/version \".*\"/version \"${VERSION}\"/" "$ROOT_DIR/packaging/mac2bt.rb"
sed -i '' "s/sha256 \".*\"/sha256 \"${SHA}\"/" "$ROOT_DIR/packaging/mac2bt.rb"

echo "[OK] Release archive : $ZIP_PATH"
echo "[OK] SHA-256         : $SHA"
echo "[OK] Updated cask    : $ROOT_DIR/packaging/mac2bt.rb"
echo ""
echo "[NEXT] To publish to GitHub Releases:"
echo "  gh release create v${VERSION} \"$ZIP_PATH\" --title \"Mac2BT v${VERSION}\" --notes \"Release v${VERSION}\""

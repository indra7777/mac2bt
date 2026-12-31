#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="$ROOT_DIR/build/Mac2BT.app"
BIN_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

rm -rf "$APP_DIR"
mkdir -p "$BIN_DIR" "$RES_DIR"

if [[ -f "$ROOT_DIR/Assets/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Assets/AppIcon.icns" "$RES_DIR/AppIcon.icns"
fi
if [[ -f "$ROOT_DIR/Assets/AppIcon.png" ]]; then
  cp "$ROOT_DIR/Assets/AppIcon.png" "$RES_DIR/AppIcon.png"
fi

echo "[BUILD] Compiling Mac2BT (arm64, Swift + IOBluetooth + CGEventTap)..."
swiftc \
  -O \
  -target arm64-apple-macosx13.0 \
  -framework Foundation \
  -framework AppKit \
  -framework SwiftUI \
  -framework ApplicationServices \
  -framework CoreGraphics \
  -framework IOBluetooth \
  -framework ServiceManagement \
  "$ROOT_DIR/Sources/HIDDescriptor.swift" \
  "$ROOT_DIR/Sources/KeyMap.swift" \
  "$ROOT_DIR/Sources/BTServer.swift" \
  "$ROOT_DIR/Sources/HUDWindow.swift" \
  "$ROOT_DIR/Sources/InputBridge.swift" \
  "$ROOT_DIR/Sources/Updater.swift" \
  "$ROOT_DIR/Sources/MenuBarApp.swift" \
  "$ROOT_DIR/Sources/main.swift" \
  -o "$BIN_DIR/Mac2BT"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>Mac2BT</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.mac2bt</string>
    <key>CFBundleName</key>
    <string>Mac2BT</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleShortVersionString</key>
    <string>0.6.7</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Mac2BT uses Bluetooth so your MacBook can act as a keyboard and trackpad for your Samsung phone.</string>
</dict>
</plist>
PLIST

SIGN_IDENTITY="Mac2BT Local Signing"
if security find-identity -p codesigning | grep -q "$SIGN_IDENTITY"; then
  echo "[BUILD] Signing Mac2BT.app with persistent cert: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
else
  echo "[BUILD] Ad-hoc signing Mac2BT.app (persistent cert not found)..."
  codesign --force --deep --sign - "$APP_DIR"
fi

INSTALL_DIR="/Applications/Mac2BT.app"
if [[ -w "/Applications" ]]; then
  rm -rf "$INSTALL_DIR"
  cp -R "$APP_DIR" "$INSTALL_DIR"
  touch "$INSTALL_DIR"
  echo "[OK] Installed to: $INSTALL_DIR"
fi

echo "[OK] Built: $APP_DIR"
echo "[RUN] Launch from Applications, Dock, or:"
echo "  open -a Mac2BT"

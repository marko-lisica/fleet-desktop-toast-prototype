#!/bin/bash
# Build the "Fleet Toast.app" bundle. (Use ./run.sh to launch variations.)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Fleet Toast.app"
MACOS_DIR="$APP/Contents/MacOS"
RES_DIR="$APP/Contents/Resources"

rm -rf "$APP"
mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "Compiling..."
swiftc -O -parse-as-library ToastPrototype.swift -o "$MACOS_DIR/FleetToast" \
  -framework AppKit -framework WebKit

cp toast.html "$RES_DIR/toast.html"
# Bundle the icon/logo assets next to the HTML (referenced as assets/*).
if [ -d assets ]; then
  cp -R assets "$RES_DIR/assets"
fi

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Fleet Toast</string>
  <key>CFBundleDisplayName</key><string>Fleet Toast</string>
  <key>CFBundleIdentifier</key><string>com.fleetdm.fleet-toast-prototype</string>
  <key>CFBundleExecutable</key><string>FleetToast</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleVersion</key><string>0.1</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

echo "Built: $APP"

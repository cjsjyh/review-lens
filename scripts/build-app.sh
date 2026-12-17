#!/bin/bash
# Builds ReviewLens.app (release) into ./build
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product ReviewLens
BIN="$(swift build -c release --show-bin-path)/ReviewLens"

APP="build/ReviewLens.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ReviewLens"
[ -f Resources/AppIcon.icns ] || ./scripts/make-icon.sh
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>ReviewLens</string>
  <key>CFBundleDisplayName</key><string>ReviewLens</string>
  <key>CFBundleIdentifier</key><string>com.local.reviewlens</string>
  <key>CFBundleExecutable</key><string>ReviewLens</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so Gatekeeper lets it run locally
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP"
echo "Install: cp -R $APP /Applications/"

#!/bin/bash
# Builds ReviewLens.app (release) into ./build
set -euo pipefail
cd "$(dirname "$0")/.."

# Universal binary (Apple Silicon + Intel): build each arch, then merge with lipo.
# -file-prefix-map keeps local source paths out of the binary.
MAP=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
for T in arm64-apple-macosx14.0 x86_64-apple-macosx14.0; do
  swift build -c release --product ReviewLens --triple "$T" "${MAP[@]}"
done
mkdir -p build
BIN="build/ReviewLens-universal"
lipo -create .build/arm64-apple-macosx/release/ReviewLens .build/x86_64-apple-macosx/release/ReviewLens -output "$BIN"
strip -x "$BIN"

APP="build/ReviewLens.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
mv "$BIN" "$APP/Contents/MacOS/ReviewLens"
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
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

# Ad-hoc sign so Gatekeeper lets it run locally
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
if [ "${1:-}" = "--zip" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
  ZIP="build/ReviewLens-$VERSION-macos-universal.zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$ZIP"
  (cd build && shasum -a 256 "$(basename "$ZIP")") | tee "$ZIP.sha256"
  echo "Packaged $ZIP"
fi
echo "Built $APP"
echo "Install: cp -R $APP /Applications/"

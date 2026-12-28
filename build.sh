#!/bin/bash
# Builds "FH Writing Coach.app" (Apple silicon + Intel) and a drag-to-install DMG.
#   ./build.sh            → build/FH Writing Coach.app and build/FH-Writing-Coach.dmg
set -euo pipefail
cd "$(dirname "$0")"
NAME="FH Writing Coach"
APP="build/$NAME.app"
VERSION="1.1"

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -target "$arch-apple-macos13" main.swift -o "build/bin-$arch" 2>&1 | grep -v libswiftCompatibilityPacks || true
done
lipo -create build/bin-arm64 build/bin-x86_64 -output "$APP/Contents/MacOS/FHWritingCoach"
rm -f build/bin-*

# App icon: ✏️ on a green gradient
swift icon.swift build/icon.png
mkdir -p build/icon.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/icon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/icon.iconset build/icon.png

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>app.fhwritingcoach.mac</string>
  <key>CFBundleExecutable</key><string>FHWritingCoach</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

codesign --force --deep --sign - "$APP"

# DMG: the app, a shortcut to Applications, and the install guide
STAGE=build/dmg
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp HOW-TO-INSTALL.md "$STAGE/"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO build/FH-Writing-Coach.dmg
rm -rf "$STAGE"

echo "Built: $(pwd)/$APP"
echo "Share: $(pwd)/build/FH-Writing-Coach.dmg"

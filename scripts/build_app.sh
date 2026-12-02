#!/bin/zsh
# Builds Squelchbox.app (Apple silicon, release) into ./dist
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product Squelchbox
swift build -c release --product sqrender
APP=dist/Squelchbox.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Squelchbox "$APP/Contents/MacOS/Squelchbox"
cp .build/release/sqrender dist/sqrender
# icon
TMP=$(mktemp -d); xcrun swift scripts/make_icon.swift "$TMP/icon.png"
mkdir -p "$TMP/AppIcon.iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.png" --out "$TMP/AppIcon.iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Squelchbox</string>
  <key>CFBundleDisplayName</key><string>Squelchbox</string>
  <key>CFBundleIdentifier</key><string>local.squelchbox.app</string>
  <key>CFBundleExecutable</key><string>Squelchbox</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSArchitecturePriority</key><array><string>arm64</string></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>CFBundleDocumentTypes</key><array>
    <dict><key>CFBundleTypeName</key><string>Squelchbox Song</string><key>CFBundleTypeRole</key><string>Editor</string>
      <key>CFBundleTypeExtensions</key><array><string>sqbox</string></array><key>LSHandlerRank</key><string>Owner</string></dict>
    <dict><key>CFBundleTypeName</key><string>ReBirth Song (import)</string><key>CFBundleTypeRole</key><string>Viewer</string>
      <key>CFBundleTypeExtensions</key><array><string>rbs</string></array><key>LSHandlerRank</key><string>Alternate</string></dict>
  </array>
</dict></plist>
PLIST
codesign --force --deep --sign - "$APP"
rm -rf "$TMP"
echo "Built $APP"

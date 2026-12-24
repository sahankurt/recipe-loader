#!/bin/bash
# Builds "Recipe Loader.app" next to this script.
# Usage: ./make-app.sh              for this Mac
#        ./make-app.sh --universal  for both Apple silicon and Intel Macs
set -euo pipefail
cd "$(dirname "$0")"
ARCH_FLAGS=""
if [ "${1:-}" = "--universal" ]; then ARCH_FLAGS="--arch arm64 --arch x86_64"; fi
swift build -c release $ARCH_FLAGS
APP="Recipe Loader.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
BIN="$(swift build -c release $ARCH_FLAGS --show-bin-path)"
cp "$BIN/RecipeLoader" "$APP/Contents/MacOS/RecipeLoader"
# RecipeCore loads camera-layouts.json from its resource bundle, which must sit next to the app binary.
if [ -d "$BIN/RecipeLoader_RecipeCore.bundle" ]; then
  cp -R "$BIN/RecipeLoader_RecipeCore.bundle" "$APP/Contents/MacOS/"
fi
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Recipe Loader</string>
    <key>CFBundleDisplayName</key><string>Recipe Loader</string>
    <key>CFBundleIdentifier</key><string>local.recipeloader</string>
    <key>CFBundleExecutable</key><string>RecipeLoader</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.2</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>Recipe Loader uses Bluetooth to read your camera’s custom slots and write the recipe you choose into one of them.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
echo "Built $APP"

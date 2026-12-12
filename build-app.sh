#!/bin/bash
# Builds "Glow Control.app" (Apple Silicon, native) into ./dist
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64

APP="dist/Glow Control.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --arch arm64 --show-bin-path)/GlowControl" "$APP/Contents/MacOS/GlowControl"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Glow Control</string>
    <key>CFBundleDisplayName</key><string>Glow Control</string>
    <key>CFBundleIdentifier</key><string>local.glowcontrol</string>
    <key>CFBundleExecutable</key><string>GlowControl</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# Ad-hoc signature so it runs on this Mac.
codesign --force --sign - "$APP"
echo "Built $APP"

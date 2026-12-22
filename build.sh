#!/usr/bin/env bash
set -euo pipefail

APP_DIR="/Applications/MenuCenter.app"
SIGN_ID="MenuCenter Local Signer"
VERSION="$(tr -d '[:space:]' < VERSION)"

pkill -x MenuCenter 2>/dev/null || true

mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

if [ -f "AppIcon.icns" ]; then
  cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

clang -O2 -Wall -Wextra -Werror -fobjc-arc \
  -Isrc \
  -framework AppKit \
  -framework ApplicationServices \
  -framework Carbon \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework ScreenCaptureKit \
  -framework ServiceManagement \
  src/*.m \
  -o "$APP_DIR/Contents/MacOS/MenuCenter"

cat << EOF > "$APP_DIR/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>MenuCenter</string>
    <key>CFBundleIdentifier</key>
    <string>com.menucenter.app</string>
    <key>CFBundleName</key>
    <string>MenuCenter</string>
    <key>CFBundleDisplayName</key>
    <string>MenuCenter</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 Answer-version. MIT License.</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

plutil -lint "$APP_DIR/Contents/Info.plist"

if codesign --force --deep --sign "$SIGN_ID" "$APP_DIR" 2>/dev/null; then
  echo "Signed with: $SIGN_ID"
else
  codesign --force --deep --sign - "$APP_DIR"
  echo "Signed with: ad-hoc (-)"
fi

codesign --verify --deep --strict "$APP_DIR"
touch "$APP_DIR"
open "$APP_DIR"
echo "Installed and launched: $APP_DIR (v${VERSION})"

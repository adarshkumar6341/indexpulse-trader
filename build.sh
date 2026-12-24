#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="IndexPulse"
BUILD_DIR="$ROOT/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS" "$RESOURCES"

cat > "$CONTENTS/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>IndexPulse</string>
  <key>CFBundleIdentifier</key>
  <string>local.indexpulse.trader</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>IndexPulse</string>
  <key>CFBundleDisplayName</key>
  <string>IndexPulse</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

swiftc \
  -O \
  -framework AppKit \
  -framework Foundation \
  -framework UserNotifications \
  "$ROOT"/Sources/Models.swift \
  "$ROOT"/Sources/SignalEngine.swift \
  "$ROOT"/Sources/MarketDataClient.swift \
  "$ROOT"/Sources/DhanClient.swift \
  "$ROOT"/Sources/DhanSettingsWindow.swift \
  "$ROOT"/Sources/ChartView.swift \
  "$ROOT"/Sources/DashboardViewController.swift \
  "$ROOT"/Sources/AppDelegate.swift \
  "$ROOT"/Sources/main.swift \
  -o "$MACOS/$APP_NAME"

swift "$ROOT/scripts/make_icon.swift" "$RESOURCES/AppIcon.icns" "$BUILD_DIR/icon_preview.png"
codesign --force --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Built: $APP_BUNDLE"

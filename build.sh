#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Plain"
BIN_NAME="Plain"
BUNDLE_ID="com.mazidhee.plain"
VERSION="${VERSION:-1.0.0}"
APP_BUNDLE="build/${APP_NAME}.app"

echo "==> Building (universal: arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64
BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"

echo "==> Icon (drawn by the app itself)"
mkdir -p build
"${BIN_DIR}/${BIN_NAME}" --make-icon build/icon-1024.png
ICONSET="build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o build/AppIcon.icns

echo "==> Assembling ${APP_BUNDLE}"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "${BIN_DIR}/${BIN_NAME}" "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"
cp build/AppIcon.icns "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
mkdir -p "$APP_BUNDLE/Contents/Resources/Fonts" && cp assets/fonts/* "$APP_BUNDLE/Contents/Resources/Fonts/"

cat > "$APP_BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Plain</string>
    <key>CFBundleDisplayName</key><string>Plain</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${BIN_NAME}</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><false/>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>${BUNDLE_ID}</string>
            <key>CFBundleURLSchemes</key><array><string>plain</string></array>
        </dict>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key><true/>
    </dict>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Plain plans your day around the events in your calendars and adds the blocks you approve.</string>
    <key>NSCalendarsUsageDescription</key><string>Plain plans your day around the events in your calendars and adds the blocks you approve.</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>Wren sets alarms and reminders in a Wren list in Reminders, so they ring on your iPhone too.</string>
    <key>NSRemindersUsageDescription</key><string>Wren sets alarms and reminders in a Wren list in Reminders, so they ring on your iPhone too.</string>
    <key>NSAppleEventsUsageDescription</key><string>Plain sends your agent's texts through Messages and the emails you approve through Mail, and checks the tab in front during focus time.</string>
    <key>NSMicrophoneUsageDescription</key><string>Talk to your agent instead of typing.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Plain turns what you say to your agent into text, on this Mac.</string>
    <key>NSHumanReadableCopyright</key><string>Copyright © 2026 mazidhee. MIT licensed.</string>
</dict>
</plist>
PLIST

# Signed with the same local certificate every time, so macOS sees each build as the same app:
# Keychain items and privacy permissions carry over. An ad-hoc signature changes with every build,
# which made the Keychain ask for the Mac password after each one.
if [ -z "${PLAIN_ADHOC:-}" ] && "$(dirname "$0")/scripts/signing-identity.sh" >/dev/null; then
    echo "==> Signing with Plain Local Signing"
    codesign --force --deep --keychain "$HOME/Library/Keychains/plain-signing.keychain-db" --sign "Plain Local Signing" "$APP_BUNDLE"
else
    echo "==> Signing (ad hoc, designated requirement pinned to the bundle id)"
    codesign --force --deep --sign - -r="designated => identifier \"${BUNDLE_ID}\"" "$APP_BUNDLE"
fi

echo
echo "Built: $APP_BUNDLE"
echo "Install: ./scripts/install.sh"

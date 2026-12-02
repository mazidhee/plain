#!/bin/zsh
# Builds Rakazo.app (a window for Rakazo running from ~/Documents/code/rakazo) into /Applications.
set -e
here=${0:A:h}
src=$HOME/Documents/code/rakazo
out=/Applications/Rakazo.app
tmp=$(mktemp -d)
mkdir -p "$tmp/Rakazo.app/Contents/MacOS" "$tmp/Rakazo.app/Contents/Resources"
swiftc -O -o "$tmp/Rakazo.app/Contents/MacOS/Rakazo" "$here/RakazoApp.swift" -framework Cocoa -framework WebKit
icon=$src/apps/web/public/icon-512.png
if [[ -f $icon ]]; then
  set=$tmp/AppIcon.iconset; mkdir -p $set
  for s in 16 32 128 256 512; do
    sips -z $s $s $icon --out $set/icon_${s}x${s}.png >/dev/null
    sips -z $((s*2)) $((s*2)) $icon --out $set/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns $set -o "$tmp/Rakazo.app/Contents/Resources/AppIcon.icns"
fi
cat > "$tmp/Rakazo.app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Rakazo</string>
<key>CFBundleIdentifier</key><string>local.rakazo.app</string>
<key>CFBundleExecutable</key><string>Rakazo</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
</dict></plist>
PLIST
codesign --force -s - "$tmp/Rakazo.app" >/dev/null 2>&1 || true
rm -rf "$out"; mv "$tmp/Rakazo.app" "$out"; rm -rf "$tmp"
echo "installed $out"

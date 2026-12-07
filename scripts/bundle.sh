#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product PhotoCull
APP=build/PhotoCull.app
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/PhotoCull" "$APP/Contents/MacOS/PhotoCull"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>PhotoCull</string>
  <key>CFBundleIconFile</key><string>photoCull</string>
  <key>CFBundleIdentifier</key><string>io.github.johnw-07.photocull</string>
  <key>CFBundleName</key><string>photoCull</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSRemovableVolumesUsageDescription</key><string>photoCull reads photos from your SD card and deletes only the ones you confirm.</string>
  <key>NSPhotoLibraryAddUsageDescription</key><string>photoCull adds the photos you send to Photos.</string>
</dict></plist>
PLIST
# Icon (assets/icon.svg): SVG -> PNG (Quick Look) -> iconset -> icns
TMP=$(mktemp -d) && trap 'rm -rf "$TMP"' EXIT
qlmanage -t -s 1024 -o "$TMP" assets/icon.svg >/dev/null 2>&1
SET="$TMP/photoCull.iconset" && mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/icon.svg.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$TMP/icon.svg.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/photoCull.icns"
codesign --force --sign - "$APP"
touch "$APP"   # Finder/Dock pick up the new icon
echo "$APP"

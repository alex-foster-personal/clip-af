#!/bin/bash
# Release-build clip-af and assemble build/clip-af.app. Installs nothing.
#   ./build.sh
#   CLIP_AF_SIGN_IDENTITY="My Certificate" ./build.sh
# Without an identity the app is signed ad hoc, and macOS asks for the Accessibility
# permission again after every rebuild.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"
ID="io.github.alex-foster-personal.clip-af"
APP="build/clip-af.app"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/clip-af"
[[ -x "$BIN" ]] || { echo "[ERROR] the build produced no $BIN" >&2; exit 1; }
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/clip-af"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>clip-af</string>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleExecutable</key><string>clip-af</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --identifier "$ID" --sign "${CLIP_AF_SIGN_IDENTITY:--}" "$APP"
echo "[OK] built $APP (signed with: ${CLIP_AF_SIGN_IDENTITY:-ad hoc})"

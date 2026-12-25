#!/bin/zsh
# Builds Awake.app next to this script. "./build.sh install" also copies it to ~/Applications and opens it.
set -e
cd "${0:A:h}"
APP=build/Awake.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Awake.icns "$APP/Contents/Resources/"
# With only the Command Line Tools, SwiftUI's @State does not compile against the macOS 27 SDK. The macOS 15 SDK works and keeps the panel's look.
SDKS=(/Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk(N))
if (( $#SDKS )); then export SDKROOT=$SDKS[-1]; fi
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/*.swift -o "$APP/Contents/MacOS/Awake"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.awake</string>
<key>CFBundleName</key><string>Awake</string>
<key>CFBundleExecutable</key><string>Awake</string>
<key>CFBundleIconFile</key><string>Awake</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.6</string>
<key>CFBundleVersion</key><string>7</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
# A real certificate keeps macOS permissions valid across rebuilds; otherwise sign for this Mac only.
ID=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${ID:--}" "$APP" 2>/dev/null || codesign --force --sign - "$APP"
"$APP/Contents/MacOS/Awake" --selftest
if [[ "$1" == install ]]; then
  mkdir -p ~/Applications
  pkill -x Awake && sleep 1 || true
  rm -rf ~/Applications/Awake.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Awake.app
fi

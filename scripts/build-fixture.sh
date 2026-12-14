#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="build/French Caption Test.app"
mkdir -p "$APP/Contents/MacOS" build/module-cache
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Fixture</string>
<key>CFBundleIdentifier</key><string>local.ducky.fixture</string>
<key>CFBundleName</key><string>French Caption Test</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xcrun swiftc -O -module-cache-path "$PWD/build/module-cache" Tests/ScreenFixture.swift -o "$APP/Contents/MacOS/Fixture"
/usr/bin/codesign --force --sign - "$APP"

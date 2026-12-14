#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/Ducky Reader.app"
/usr/bin/codesign --verify --deep --strict "$APP"
for binary in "$APP/Contents/MacOS/DuckyReader" "$APP/Contents/Frameworks/libctranslate2.4.dylib"; do
  while IFS= read -r library; do
    case "$library" in
      /System/*|/usr/lib/*|@rpath/libctranslate2.4.dylib) ;;
      *) echo "Unexpected external runtime dependency: $library" >&2; exit 1 ;;
    esac
  done < <(/usr/bin/otool -L "$binary" | tail -n +2 | awk '{print $1}')
done
echo "PASS code signatures and bundled/system-only runtime libraries"
# Run the packaged binary with all network operations denied by macOS.
# This does not alter Wi-Fi, firewall settings, or other applications.
/usr/bin/sandbox-exec -p '(version 1) (allow default) (deny network*)' \
  "$APP/Contents/MacOS/DuckyReader" --self-test

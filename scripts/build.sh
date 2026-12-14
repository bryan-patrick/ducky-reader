#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
if [[ "${1:-}" != "--offline" ]]; then bash scripts/bootstrap.sh; fi
bash scripts/build-native.sh
build/python/bin/python scripts/convert-model.py
APP="$ROOT/dist/Ducky Reader.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks" build/module-cache
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R build/model "$APP/Contents/Resources/"
cp -L build/native/lib/libctranslate2.dylib "$APP/Contents/Frameworks/libctranslate2.4.dylib"
xcrun clang++ -std=c++17 -O2 -mmacosx-version-min=15.0 -isystem build/native/include \
  -c Sources/TranslationBridge.cpp -o build/TranslationBridge.o
xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path "$ROOT/build/module-cache" \
  -import-objc-header Sources/TranslationBridge.h Sources/*.swift build/TranslationBridge.o \
  -L build/native/lib -lctranslate2 -lsentencepiece -lc++ -framework Accelerate \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o "$APP/Contents/MacOS/DuckyReader"
bash scripts/bundle-licenses.sh
/usr/bin/codesign --force --sign - "$APP/Contents/Frameworks/libctranslate2.4.dylib"
/usr/bin/codesign --force --sign - "$APP"
echo "Built: $APP"
echo "Launch: ./ducky-reader"

#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
if [[ "${1:-}" != "--offline" ]]; then bash scripts/bootstrap.sh; fi
bash scripts/build-native.sh
build/python/bin/python scripts/convert-model.py
build/python/bin/python scripts/prepare-word-matches.py
mkdir -p build/module-cache
xcrun clang++ -std=c++17 -O2 -mmacosx-version-min=15.0 -isystem build/native/include \
  -c Sources/TranslationBridge.cpp -o build/TranslationBridge.o
xcrun swiftc -O -swift-version 5 -target arm64-apple-macosx15.0 \
  -module-cache-path "$ROOT/build/module-cache" \
  -import-objc-header Sources/TranslationBridge.h Sources/*.swift build/TranslationBridge.o \
  -L build/native/lib -lctranslate2 -lsentencepiece -lc++ -framework Accelerate -framework IOKit \
  -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
  -o build/DuckyReader
# Fail before replacing the installed executable if signing is unavailable.
bash scripts/sign-app.sh --binary
APP="$ROOT/dist/Ducky Reader.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R build/model "$APP/Contents/Resources/"
cp build/word-matches.json "$APP/Contents/Resources/"
cp -L build/native/lib/libctranslate2.dylib "$APP/Contents/Frameworks/libctranslate2.4.dylib"
cp build/DuckyReader "$APP/Contents/MacOS/DuckyReader"
DUCKY_APP_PATH="$APP" bash scripts/bundle-licenses.sh
for obsolete in french-english.sqlite Licenses/Dictionary-NOTICE.txt Licenses/CC-BY-SA-4.0.txt Licenses/dictionary-snapshot.json; do
  if [[ -f "$APP/Contents/Resources/$obsolete" ]]; then /bin/rm "$APP/Contents/Resources/$obsolete"; fi
done
bash scripts/sign-app.sh
echo "Built: $APP"
echo "Launch: ./start"

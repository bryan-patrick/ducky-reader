#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEST="${DUCKY_APP_PATH:-dist/Ducky Reader.app}/Contents/Resources/Licenses"
mkdir -p "$DEST"
cp build/sources/ctranslate2/LICENSE "$DEST/CTranslate2.txt"
cp build/sources/sentencepiece/LICENSE "$DEST/SentencePiece.txt"
cp build/sources/opus-fr-en/LICENSE "$DEST/OPUS-MT.txt"
cp build/sources/opus-fr-en/README.md "$DEST/OPUS-MT-README.md"
for component in cpu_features spdlog ruy; do
  source="build/sources/ctranslate2/third_party/$component"
  for name in LICENSE LICENSE.txt COPYING NOTICE; do
    if [[ -f "$source/$name" ]]; then cp "$source/$name" "$DEST/$component-$name.txt"; fi
  done
done
cp build/sources/ctranslate2/third_party/ruy/third_party/cpuinfo/LICENSE "$DEST/cpuinfo.txt"
cp build/sources/ctranslate2/third_party/BS_thread_pool.hpp "$DEST/BS-thread-pool-source.txt"
cp build/sources/ctranslate2/include/nlohmann/json.hpp "$DEST/nlohmann-json-source.txt"
cp build/sources/ctranslate2/include/half_float/half.hpp "$DEST/half-source.txt"
for component in absl protobuf-lite darts_clone; do
  cp "build/sources/sentencepiece/third_party/$component/LICENSE" "$DEST/SentencePiece-$component.txt"
done
cp Resources/MIT-notices.txt "$DEST/MIT-notices.txt"
cp THIRD_PARTY.md "$DEST/THIRD_PARTY.md"
cp Resources/Word-matches-NOTICE.txt "$DEST/Word-matches-NOTICE.txt"
cp Resources/CC-BY-SA-4.0.txt "$DEST/Word-matches-CC-BY-SA-4.0.txt"

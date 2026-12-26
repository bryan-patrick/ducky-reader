#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
mkdir -p build/downloads build/sources build/logs
PYTHON="${PYTHON:-}"
if [[ -z "$PYTHON" ]]; then
  for candidate in /opt/homebrew/opt/python@3.11/bin/python3.11 /usr/local/bin/python3.11 python3; do
    if command -v "$candidate" >/dev/null 2>&1; then PYTHON="$candidate"; break; fi
  done
fi
if [[ ! -x build/python/bin/python ]]; then "$PYTHON" -m venv build/python; fi
if [[ ! -f build/python/.ready ]]; then
  build/python/bin/python -m pip install --disable-pip-version-check -r scripts/build-requirements.txt
  touch build/python/.ready
fi
if [[ ! -d build/sources/ctranslate2/.git ]]; then
  git clone --depth 1 --branch v4.9.3 https://github.com/OpenNMT/CTranslate2.git build/sources/ctranslate2
fi
git -C build/sources/ctranslate2 submodule update --init --depth 1 third_party/cpu_features third_party/spdlog third_party/ruy
git -C build/sources/ctranslate2/third_party/ruy submodule update --init --depth 1
if [[ ! -d build/sources/sentencepiece/.git ]]; then
  git clone --depth 1 --branch v0.2.1 https://github.com/google/sentencepiece.git build/sources/sentencepiece
fi
[[ "$(git -C build/sources/ctranslate2 rev-parse HEAD)" == "d2922925f438c7056d6a746f409333a9b509ecee" ]] || { echo "Unexpected CTranslate2 revision" >&2; exit 1; }
[[ "$(git -C build/sources/sentencepiece rev-parse HEAD)" == "31646a467d2051eb904e0b45de3a73e91fe1c1e3" ]] || { echo "Unexpected SentencePiece revision" >&2; exit 1; }
if [[ ! -f build/downloads/opus-2020-02-26.zip ]]; then
  curl -fL --retry 3 https://object.pouta.csc.fi/OPUS-MT-models/fr-en/opus-2020-02-26.zip -o build/downloads/opus-2020-02-26.zip.partial
  mv build/downloads/opus-2020-02-26.zip.partial build/downloads/opus-2020-02-26.zip
fi
echo "9bfe937fd2bf1467b6a31ab1730870d4057bd171bd2c5d8083af5528cadbe770  build/downloads/opus-2020-02-26.zip" | shasum -a 256 -c -
if [[ ! -d build/sources/opus-fr-en ]]; then
  mkdir -p build/sources/opus-fr-en
  unzip -q build/downloads/opus-2020-02-26.zip -d build/sources/opus-fr-en
fi
echo "Build prerequisites ready."
if [[ ! -f build/downloads/french-word-matches.jsonl.gz ]]; then
  curl -fL --retry 3 https://kaikki.org/dictionary/French/kaikki.org-dictionary-French.jsonl.gz -o build/downloads/french-word-matches.jsonl.gz.partial
  mv build/downloads/french-word-matches.jsonl.gz.partial build/downloads/french-word-matches.jsonl.gz
fi

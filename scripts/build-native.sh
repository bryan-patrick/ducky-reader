#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
CMAKE="$ROOT/build/python/bin/cmake"
PREFIX="$ROOT/build/native"
mkdir -p build/logs
if [[ ! -f "$PREFIX/lib/libctranslate2.dylib" ]]; then
  "$CMAKE" -S build/sources/ctranslate2 -B build/ct2 -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DCMAKE_INSTALL_NAME_DIR=@rpath -DBUILD_SHARED_LIBS=ON -DBUILD_CLI=OFF \
    -DBUILD_TESTS=OFF -DWITH_MKL=OFF -DWITH_ACCELERATE=ON -DWITH_RUY=ON \
    -DWITH_CUDA=OFF -DWITH_MPS=OFF -DOPENMP_RUNTIME=NONE > build/logs/ctranslate2.log 2>&1
  "$CMAKE" --build build/ct2 --parallel 6 >> build/logs/ctranslate2.log 2>&1
  "$CMAKE" --install build/ct2 >> build/logs/ctranslate2.log 2>&1
fi
if [[ ! -f "$PREFIX/lib/libsentencepiece.a" ]]; then
  "$CMAKE" -S build/sources/sentencepiece -B build/spm-stable -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DSPM_ENABLE_SHARED=OFF -DSPM_BUILD_TEST=OFF -DSPM_ENABLE_TCMALLOC=OFF > build/logs/sentencepiece.log 2>&1
  "$CMAKE" --build build/spm-stable --parallel 6 >> build/logs/sentencepiece.log 2>&1
  "$CMAKE" --install build/spm-stable >> build/logs/sentencepiece.log 2>&1
fi
echo "Native libraries ready."

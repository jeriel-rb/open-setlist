#!/usr/bin/env bash
# Builds bin/setlist-demucs: our driver (tools/setlist-demucs.cpp) around demucs.cpp (MIT), compiled
# against its vendored Eigen and Apple's Accelerate. No cmake needed. The model files are not fetched
# here; the app downloads them on first use (see StemModels).
set -euo pipefail
cd "$(dirname "$0")/.."
DEMUCS_COMMIT=4edae497a114de1ccb17ac9b4a2b8fc0144714d7
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
echo "fetching demucs.cpp @ $DEMUCS_COMMIT"
git -C "$TMP" init -q demucs.cpp
git -C "$TMP/demucs.cpp" fetch -q --depth 1 https://github.com/sevagh/demucs.cpp "$DEMUCS_COMMIT"
git -C "$TMP/demucs.cpp" checkout -q FETCH_HEAD
git -C "$TMP/demucs.cpp" submodule update -q --init --depth 1 vendor/eigen
SRC="$TMP/demucs.cpp"
mkdir -p bin
build() { # arch out
  clang++ -std=c++17 -O3 -DNDEBUG -DEIGEN_USE_BLAS -DEIGEN_FAST_MATH=1 -ffast-math -fno-finite-math-only \
    -arch "$1" -mmacosx-version-min=14.0 \
    -I "$SRC/vendor/eigen" -I "$SRC/src" -I "$SRC/cli-apps" \
    "$SRC"/src/*.cpp tools/setlist-demucs.cpp -framework Accelerate -o "$2"
}
build arm64 "$TMP/demucs-arm64"
build x86_64 "$TMP/demucs-x86_64"
lipo -create "$TMP/demucs-arm64" "$TMP/demucs-x86_64" -output bin/setlist-demucs
chmod +x bin/setlist-demucs
echo "built bin/setlist-demucs ($(du -h bin/setlist-demucs | cut -f1))"

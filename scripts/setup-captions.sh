#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/.."
workspace="$PWD/.deps"
upstream="$workspace/whisper-src"
build="$workspace/whisper-build"
model="$workspace/whisper-models/ggml-base.en-q5_1.bin"
checksum=4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f
mkdir -p "$workspace/whisper-models"

if [[ ! -d "$upstream" ]]; then
    git clone --depth 1 --branch v1.8.3 https://github.com/ggml-org/whisper.cpp.git "$upstream"
fi
# Both the CMake cache and generated Metal assembly contain absolute paths.
if [[ -f "$build/CMakeCache.txt" ]] &&
    ! grep -Fqx "CMAKE_CACHEFILE_DIR:INTERNAL=$build" "$build/CMakeCache.txt"; then
    previous="$(mktemp -d "$workspace/whisper-previous.XXXXXX")"
    mv "$build" "$previous/"
    printf 'Moved the old Whisper build to %s\n' "$previous"
fi
cmake -S "$upstream" -B "$build" -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_CURL=OFF
cmake --build "$build" --target whisper-cli --parallel

if [[ ! -f "$model" ]]; then
    temporary="$(mktemp "${model}.XXXXXX")"
    trap 'rm -f "$temporary"' EXIT
    curl -fsSL --retry 2 \
        https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en-q5_1.bin \
        --output "$temporary"
    printf '%s  %s\n' "$checksum" "$temporary" | shasum -a 256 -c
    mv "$temporary" "$model"
fi
printf '%s  %s\n' "$checksum" "$model" | shasum -a 256 -c
printf '\nWhisper and the English model are ready. Reconfigure and rebuild Cutkind to include them in the Mac app.\n'

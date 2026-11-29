#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD/.deps"
brew_prefix="$(brew --prefix)"
ffmpeg_prefix="${CUTKIND_FFMPEG_PREFIX:-$(brew --prefix ffmpeg@8)}"
export PKG_CONFIG_PATH="$ffmpeg_prefix/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
mkdir -p "$root"
if [[ ! -d "$root/mlt-src" ]]; then
    git clone --depth 1 --branch v7.38.0 https://github.com/mltframework/mlt.git "$root/mlt-src"
fi
options=()
for module in DECKLINK FREI0R GDK JACKRACK MOVIT OLDFILM OPENFX PLUSGPL RESAMPLE RTAUDIO RUBBERBAND SOX VIDSTAB VORBIS XINE; do
    options+=("-DMOD_${module}=OFF")
done
cmake -S "$root/mlt-src" -B "$root/mlt-build" -DCMAKE_INSTALL_PREFIX="$root/mlt" \
    -DCMAKE_BUILD_TYPE=Release -DRELOCATABLE=OFF -DMOD_QT6=ON -DMOD_NORMALIZE=ON \
    -DMOD_SDL2=ON -DCMAKE_PREFIX_PATH="$ffmpeg_prefix;$brew_prefix" -DCLANG_FORMAT=OFF "${options[@]}"
cmake --build "$root/mlt-build" --parallel "$(sysctl -n hw.logicalcpu)"
cmake --install "$root/mlt-build"

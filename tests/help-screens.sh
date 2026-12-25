#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run from the repo root with a test-enabled Cutkind binary and a scratch directory.
set -euo pipefail
app="$1"
source "$(dirname "$0")/qt-test-env.sh" "$app"
mkdir -p "$2"
out=$(mktemp -d "$2/guide.XXXXXX")
for name in Lake Balloon; do
    art=$(echo "$name" | tr '[:upper:]' '[:lower:]')
    ffmpeg -v error -loop 1 -i "assets/transitions/$art.png" -f lavfi -i anullsrc=r=48000:cl=stereo \
        -t 3 -r 30 -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/$name.mp4"
done
QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software SDL_AUDIODRIVER=dummy \
    "$app" --ui-test "$out" guide-screens
echo "Review Help captures in $out"

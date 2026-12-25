#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Motion on the left, flat red swatch on the right for color checks, steady audio for holds.
set -euo pipefail
ffmpeg -v error -y -f lavfi -i 'testsrc2=s=360x640:r=30:d=2,drawbox=x=270:y=0:w=90:h=640:c=red:t=fill' \
    -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=2' \
    -c:v libx264 -pix_fmt yuv420p -g 15 -c:a aac "$1"

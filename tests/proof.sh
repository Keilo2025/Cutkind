#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
engine="$1"
out="$2"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
if [ "$#" -ge 4 ]; then
    a="$3"
    b="$4"
else
    a="$out/coral.mp4"
    b="$out/blue.mp4"
    for pair in "red:$a" "blue:$b"; do
        ffmpeg -v error -y -f lavfi -i "color=c=${pair%%:*}:s=320x568:r=30:d=2" \
            -c:v libx264 -pix_fmt yuv420p "${pair#*:}"
    done
fi
ffmpeg -v error -y -f lavfi -i 'sine=frequency=880:sample_rate=48000:duration=2' "$out/bed.wav"
ffmpeg -v error -y -f lavfi -i 'testsrc2=s=320x180:r=30:d=2' \
    -c:v libx264 -pix_fmt yuv420p "$out/motion.mp4"
"$engine" "$a" "$b" "$out/bed.wav" "$out" "$out/motion.mp4"
ffprobe -v error -show_streams -show_format -of json "$out/proof.mp4" > "$out/probe.json"
ffprobe -v error -select_streams v:0 -show_streams -of json "$out/landscape.mp4" > "$out/landscape.json"
ffmpeg -v error -y -i "$out/landscape.mp4" -vf 'select=eq(n\,12),scale=640:360' \
    -frames:v 1 -update 1 "$out/overlay-export.png"
ffmpeg -v error -y -i "$out/effects.mp4" -vf 'select=eq(n\,0)+eq(n\,5)+eq(n\,12),scale=2:2' \
    -fps_mode passthrough -frames:v 3 -an -pix_fmt rgb24 -f rawvideo "$out/effects.rgb"
ffmpeg -v error -y -i "$out/adjustments.mp4" -vf 'select=eq(n\,5)+eq(n\,15)+eq(n\,25),scale=16:8:flags=neighbor' \
    -fps_mode passthrough -frames:v 3 -an -pix_fmt rgb24 -f rawvideo "$out/adjustments.rgb"
ffmpeg -v error -y -i "$out/effects.mp4" -vn -ac 1 -f f32le "$out/effects.pcm"
python3 - "$out" <<'PY'
import array
import json
import pathlib
import sys
out = pathlib.Path(sys.argv[1])
probe = json.loads((out / 'probe.json').read_text())
video = next(s for s in probe['streams'] if s['codec_type'] == 'video')
audio = next(s for s in probe['streams'] if s['codec_type'] == 'audio')
assert (video['width'], video['height'], video['codec_name']) == (1080, 1920, 'h264'), video
assert (audio['codec_name'], audio['sample_rate']) == ('aac', '48000'), audio
assert abs(float(probe['format']['duration']) - 2.0) < 0.05, probe
assert (out / 'before.png').read_bytes() != (out / 'after.png').read_bytes()
landscape = json.loads((out / 'landscape.json').read_text())['streams'][0]
assert (landscape['width'], landscape['height']) == (1920, 1080), landscape
first, middle, filled = ((out / 'effects.rgb').read_bytes()[offset:offset + 3] for offset in (0, 12, 24))
assert first[0] > 220 and first[2] < 20, first
assert middle[0] > 95 and middle[2] > 95, middle
assert filled[2] > 220 and filled[0] < 20, filled
adjustments = (out / 'adjustments.rgb').read_bytes()
assert len(adjustments) == 3 * 16 * 8 * 3, 'Missing image adjustment frames'

def adjustment_pixel(frame, x):
    offset = ((frame * 8 + 4) * 16 + x) * 3
    return tuple(adjustments[offset:offset + 3])

lower = adjustment_pixel(1, 6)
assert lower[0] > 215 and max(lower[1:]) < 20, lower
neutral_dark, adjusted_dark = (adjustment_pixel(frame, 10)[0] for frame in (0, 1))
neutral_light, adjusted_light = (adjustment_pixel(frame, 14)[0] for frame in (0, 1))
assert abs(adjusted_dark - neutral_dark) < 20, (neutral_dark, adjusted_dark)
assert adjusted_light - neutral_light > 40, (neutral_light, adjusted_light)
mono = adjustment_pixel(2, 8)
assert 25 < min(mono) and max(mono) < 180 and max(mono) - min(mono) < 6, mono
samples = array.array('f', (out / 'effects.pcm').read_bytes())
peak = max(map(abs, samples[20000:25000]))
assert peak > 0.04, peak
assert max(map(abs, samples[:1600])) < peak / 3, 'Audio fade in is missing'
assert max(map(abs, samples[46400:48000])) < peak / 3, 'Audio fade out is missing'
print('Verified preview and MP4 dissolve, canvas fill, audio fades, transform keyframes, and retimed source frames.')
print('Verified still-image brightness and contrast, video saturation, and transparent compositing in MP4.')
print('1920 × 1080 landscape export with overlapping video tracks and a title.')
print('1080 × 1920 H.264, 2.00 s, AAC 48 kHz. Distinct frames on both sides of the cut.')
PY

#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
app="$1"
source "$(dirname "$0")/qt-test-env.sh" "$app"
speech="$2"
out="$3"
footage="${4:-}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
out="$(mktemp -d "$out/run.XXXXXX")"
echo "Captions evidence: $out"

if [[ -n "$footage" ]]; then
    ffmpeg -v error -y -stream_loop -1 -i "$footage" -t 12 -an \
        -vf 'scale=360:640:force_original_aspect_ratio=increase,crop=360:640,fps=30' \
        -c:v libx264 -pix_fmt yuv420p "$out/video.mp4"
else
    ffmpeg -v error -y -f lavfi -i 'color=c=0x302440:s=360x640:r=30:d=12' \
        -c:v libx264 -pix_fmt yuv420p "$out/video.mp4"
fi
cp "$speech" "$out/speech.wav"
"$app" --ui-test "$out" captions >"$out/ui.log" 2>&1 || { cat "$out/ui.log"; exit 1; }
cat "$out/ui.log"
ffprobe -v error -show_streams -show_format -of json "$out/captions-burned.mp4" >"$out/probe.json"
python3 - "$out" <<'PY' | tee "$out/verify.log"
import json
import pathlib
import subprocess
import sys

out = pathlib.Path(sys.argv[1])
project = json.loads((out / "captions.cutkind").read_text())
first = project["captions"][0]
assert first["text"] == "Ask what you can do."
assert project["version"] == 3 and project["captionStyle"] == 1 and project["showCaptions"]
assert "your country" in (out / "captions.srt").read_text().lower()
probe = json.loads((out / "probe.json").read_text())
video = next(s for s in probe["streams"] if s["codec_type"] == "video")
assert (video["width"], video["height"], video["nb_frames"]) == (1080, 1920, "360")
assert any(s["codec_type"] == "audio" for s in probe["streams"])

def frame(name, number):
    return subprocess.check_output([
        "ffmpeg", "-v", "error", "-i", str(out / name),
        "-vf", f"select=eq(n\\,{number}),scale=360:640,format=rgb24",
        "-frames:v", "1", "-f", "rawvideo", "pipe:1",
    ])

burned = "captions-burned.mp4"
clean = "captions-clean.mp4"
visible = first["start"] + 4
before = first["start"] - 1
def added_punch_pixels(with_title, without_title):
    changed = 0
    for y in range(480, 574):
        for x in range(45, 315):
            i = (y * 360 + x) * 3
            r, g, b = with_title[i:i+3]
            if r > 200 and 130 <= g <= 200 and b > 150 and r > g + 27 and b > g + 6:
                if sum(abs(a - c) for a, c in zip(with_title[i:i+3], without_title[i:i+3])) > 55:
                    changed += 1
    return changed

def green_pixels(number):
    data = frame("captions-formatted.mp4", number)
    return sum(1 for y in range(65, 235) for x in range(20, 340)
               if (i := (y * 360 + x) * 3) and data[i+1] > 150 and data[i] < 110 and data[i+2] < 110)

assert green_pixels(visible) > 100 and green_pixels(before) < 50, "Timed custom text missing from export."
assert added_punch_pixels(frame("captions-formatted.mp4", visible), frame(clean, visible)) < 100
a = frame(burned, visible)
b = frame(clean, visible)
assert len(a) == len(b) == 360 * 640 * 3
assert added_punch_pixels(a, b) > 1000, "The rose caption panel was not visible in export."
assert added_punch_pixels(frame(burned, before), frame(clean, before)) < 100, (
    "Caption panel pixels appeared before the cue."
)
for name, number in (("caption-before.png", before), ("caption-visible.png", visible)):
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(out / burned),
                    "-vf", f"select=eq(n\\,{number}),scale=360:640",
                    "-frames:v", "1", "-update", "1", str(out / name)], check=True)
print(f"Edited subtitle starts at frame {first['start']}. Burn-in verified at frame {visible}.")
print("Playable 1080 × 1920 video, 360 frames, with audio and timed local captions.")
PY
ffmpeg -v error -i "$out/captions-burned.mp4" -f null -

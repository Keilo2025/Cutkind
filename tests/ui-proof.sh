#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
app="$1"
out="$2"
a="${3:-}"
b="${4:-}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
out="$(mktemp -d "$out/run.XXXXXX")"
echo "UI evidence: $out"

if [[ "$a" == "--transport-shortcuts" ]]; then
    exec "$app" --ui-test "$out" transport-shortcuts
fi

if [[ -z "$a" || -z "$b" ]]; then
    ffmpeg -v error -y -f lavfi -i 'testsrc2=s=320x568:r=30:d=2.3' \
        -an -c:v libx264 -pix_fmt yuv420p "$out/input-a.mp4"
    ffmpeg -v error -y -f lavfi -i 'smptebars=s=320x568:r=30:d=2.3' \
        -an -c:v libx264 -pix_fmt yuv420p "$out/input-b.mp4"
    a="$out/input-a.mp4"
    b="$out/input-b.mp4"
fi

ffmpeg -v error -y -i "$a" -t 2.3 \
    -vf "fps=30,drawbox=x=iw/2-30:y=ih/2-30:w=60:h=60:color=white:t=fill:enable='between(n,27,28)'" \
    -an -c:v libx264 -pix_fmt yuv420p "$out/clip-a.mp4"
ffmpeg -v error -y -i "$b" -t 2.3 \
    -vf "fps=30,drawbox=x=iw/2-30:y=ih/2-30:w=60:h=60:color=white:t=fill:enable='between(n,30,31)'" \
    -an -c:v libx264 -pix_fmt yuv420p "$out/clip-b.mp4"
ffmpeg -v error -y -f lavfi \
    -i 'aevalsrc=0.55*sin(2*PI*880*t)*(between(t\,0.5\,0.55)+between(t\,1.5\,1.55)):s=48000:d=2' \
    "$out/bed.wav"
ffmpeg -v error -y -i "$out/clip-a.mp4" -frames:v 1 -update 1 "$out/still.png"

"$app" --ui-test "$out" file-drop 2>&1 | tee "$out/file-drop.log"
"$app" --ui-test "$out" media-drag 2>&1 | tee "$out/media-drag.log"

"$app" --ui-test "$out" edit >"$out/edit.log" 2>&1 &
pid=$!
trap 'kill -KILL "$pid" 2>/dev/null || true' EXIT
for ((i=0; i<180; i++)); do
    if [[ -f "$out/kill-ready" ]]; then break; fi
    if ! kill -0 "$pid" 2>/dev/null; then cat "$out/edit.log"; exit 1; fi
    sleep 0.25
done
cat "$out/edit.log"
test -f "$out/kill-ready"
kill -KILL "$pid"
wait "$pid" 2>/dev/null || true
trap - EXIT

ffprobe -v error -show_streams -show_format -of json "$out/studio.mp4" > "$out/probe.json"
ffmpeg -v error -i "$out/studio.mp4" -f null -
ffmpeg -v error -y -i "$out/studio.mp4" -vf \
    'crop=16:16:(iw-16)/2:(ih-16)/2,format=gray' -f rawvideo "$out/center.gray"
ffmpeg -v error -y -i "$out/studio.mp4" -vn -ac 1 -ar 48000 -f f32le "$out/audio.f32"
for pair in before:29 after:30; do
    ffmpeg -v error -y -i "$out/studio.mp4" -vf "select=eq(n\,${pair#*:}),scale=360:640" \
        -frames:v 1 -update 1 "$out/${pair%:*}.png"
done
python3 - "$out" <<'PY' | tee "$out/verify.log"
import array
import json
import math
import pathlib
import sys

folder = pathlib.Path(sys.argv[1])
probe = json.loads((folder / "probe.json").read_text())
video = next(s for s in probe["streams"] if s["codec_type"] == "video")
audio = next(s for s in probe["streams"] if s["codec_type"] == "audio")
assert (video["width"], video["height"], video["codec_name"], video["nb_frames"]) == (
    1080, 1920, "h264", "60"
), video
assert (audio["codec_name"], audio["sample_rate"], audio["channels"]) == ("aac", "48000", 2), audio
assert abs(float(probe["format"]["duration"]) - 2) <= 0.03, probe
assert (folder / "before.png").read_bytes() != (folder / "after.png").read_bytes()
project = json.loads((folder / "studio.cutkind").read_text())
assert project["vertical"] and project["version"] == 3
assert [clip["in"] for clip in project["clips"]] == [12, 15, 0], project
assert [clip["volume"] for clip in project["clips"]] == [0, 0, 70], project
luma = (folder / "center.gray").read_bytes()
frame_means = [sum(luma[i:i+256]) / 256 for i in range(0, len(luma), 256)]
samples = array.array("f")
samples.frombytes((folder / "audio.f32").read_bytes())
if sys.byteorder != "little":
    samples.byteswap()
assert all(math.isfinite(sample) for sample in samples)
for expected in (15, 45):
    indices = [f for f in range(expected - 2, expected + 3) if frame_means[f] >= 245]
    assert indices and indices[0] == expected and frame_means[expected - 1] < 245, frame_means
    windows = range((expected * 1600 - 2400) // 48, (expected * 1600 + 3500) // 48)
    pulse = next(i for i in windows if max(map(abs, samples[i*48:(i+1)*48])) > 0.05)
    delta_ms = pulse - expected * 1000 / 30
    assert abs(delta_ms) <= 1000 / 30, delta_ms
    print(f"Frame {expected}: audio pulse starts {delta_ms:+.1f} ms from visual marker.")
peak = max(map(abs, samples))
# A 0.55 source with 70% gain peaks around 0.38; allow AAC and mono downmix variation.
assert 0.24 < peak < 0.47, peak
print(f"Playable 1080 × 1920 H.264, 60 frames, 2.00 s, stereo AAC 48 kHz, peak {peak:.3f}.")
PY
cp "$out/studio.cutkind" "$out/portrait-original.cutkind"
"$app" --ui-test "$out" recover 2>&1 | tee "$out/recover.log"
test ! -e "$out/application-state/recovery.cutkind"
printf 'preserve existing output\n' >"$out/cancel.mp4"
"$app" --ui-test "$out" cancel >"$out/cancel.log" 2>&1 || { cat "$out/cancel.log"; exit 1; }
test "$(cat "$out/cancel.mp4")" = 'preserve existing output'
"$app" --ui-test "$out" tools 2>&1 | tee "$out/tools.log"
mv "$out/clip-b.mp4" "$out/relocated-b.mp4"
"$app" --ui-test "$out" relink >"$out/relink.log" 2>&1 || { cat "$out/relink.log"; exit 1; }
grep -q 'relocated-b.mp4' "$out/studio.cutkind"
sed 's|/clip-b.mp4"|/relocated-b.mp4"|' "$out/portrait-original.cutkind" > "$out/portrait.cutkind"
rm "$out/portrait-original.cutkind"
echo 'Forced-quit recovery, cancellation with existing-output preservation, and media relink passed.'
"$app" --ui-test "$out" file-menu 2>&1 | tee "$out/file-menu.log"
"$app" --ui-test "$out" recent-project 2>&1 | tee "$out/recent-project.log"

#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
app="$1"
source "$(dirname "$0")/qt-test-env.sh" "$app"
out="$2"
a="${3:-}"
b="${4:-}"
mkdir -p "$out"
out="$(cd "$out" && pwd)"
out="$(mktemp -d "$out/run.XXXXXX")"
echo "UI evidence: $out"

if [[ "$a" == "--transport-shortcuts" || "$a" == "--edit-shortcuts" || "$a" == "--menu-bar" ]]; then
    cp "$(dirname "$0")/../shared/fixtures/help.json" "$out/"
    exec "$app" --ui-test "$out" "${a#--}"
fi

if [[ "$app" == */Contents/MacOS/Cutkind ]]; then
    python3 - "$app" <<'PY'
import pathlib, plistlib, sys

bundle = plistlib.loads((pathlib.Path(sys.argv[1]).parents[1] / "Info.plist").read_bytes())
projects = {t["UTTypeIdentifier"] for t in bundle.get("UTExportedTypeDeclarations", [])
            if "cutkind" in t["UTTypeTagSpecification"].get("public.filename-extension", [])}
assert any(doc.get("CFBundleTypeRole") == "Editor" and projects.intersection(doc.get("LSItemContentTypes", []))
           for doc in bundle.get("CFBundleDocumentTypes", [])), "No macOS editor registered for .cutkind"
PY
fi

"$app" --ui-test "$out" finder-save
"$app" --ui-test "$out" project-open
"$app" --ui-test "$out" project-recovery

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
ffmpeg -v error -y -f lavfi -i 'color=c=red:s=320x568:r=30:d=2' -i "$out/bed.wav" \
    -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/with-audio.mp4"
ffmpeg -v error -y -i "$out/bed.wav" -i "$out/still.png" -map 0:a -map 1:v \
    -c:a aac -c:v copy -disposition:v attached_pic "$out/cover.m4a"

ffmpeg -v error -y -f lavfi -i 'color=blue:s=320x400:r=30:d=1,drawbox=x=40:y=0:w=240:h=ih:color=red:t=fill' \
    -i "$out/bed.wav" -t 1 -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/four-five.mp4"
cp "$(dirname "$0")/../shared/fixtures/clip-menu.json" "$out/"
cp "$(dirname "$0")/../shared/fixtures/volume-line.json" "$out/"
"$app" --ui-test "$out" clip-menu
"$app" --ui-test "$out" clip-framing
ffmpeg -v error -y -i "$out/filled.mp4" -vf 'scale=9:16:flags=neighbor' -frames:v 1 \
    -pix_fmt rgb24 -f rawvideo "$out/filled.rgb"
ffmpeg -v error -y -i "$out/zoomed.mp4" -vf 'format=rgb24,scale=20:36:flags=neighbor' \
    -pix_fmt rgb24 -f rawvideo "$out/zoomed.rgb"
ffmpeg -v error -y -f lavfi -i 'color=red:s=640x360:r=30:d=1,drawbox=x=0:y=180:w=320:h=180:color=blue:t=fill' \
    -i "$out/bed.wav" -t 1 -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/corners.mp4"
"$app" --ui-test "$out" clip-pan
ffmpeg -v error -y -i "$out/panned.mp4" -vf 'format=rgb24,scale=32:18:flags=neighbor' \
    -pix_fmt rgb24 -f rawvideo "$out/panned.rgb"
"$app" --ui-test "$out" file-drop 2>&1 | tee "$out/file-drop.log"
"$app" --ui-test "$out" track-visibility
"$app" --ui-test "$out" media-drag 2>&1 | tee "$out/media-drag.log"
ffmpeg -v error -y -f lavfi -i 'color=c=red:s=320x568:r=30:d=2' \
    -f lavfi -i 'sine=frequency=500:sample_rate=48000:duration=2' -ac 2 \
    -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/volume-source.mp4"
"$app" --ui-test "$out" split-audio 2>&1 | tee "$out/split-audio.log"
for name in volume-source volume; do
    ffmpeg -v error -y -i "$out/$name.mp4" -vn -ac 1 -ar 48000 -f f32le "$out/$name.pcm"
done
ffprobe -v error -show_streams -show_format -of json "$out/split.mp4" > "$out/split.json"
for format in mp4 wav; do
    ffmpeg -v error -y -i "$out/split.$format" -vn -ac 1 -ar 16000 -f f32le "$out/split.$format.pcm"
done

# Capture the samples actually delivered by Play, independently of the MP4 export.
SDL_AUDIODRIVER=disk SDL_DISKAUDIOFILE="$out/preview.s16" \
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
assert json.loads((folder / "volume.cutkind").read_text())["version"] == 16
assert json.loads((folder / "split.cutkind").read_text())["version"] < 16
def middle_rms(name):
    samples = array.array("f", (folder / f"{name}.pcm").read_bytes())[24000:72000]
    return math.sqrt(sum(x * x for x in samples) / len(samples))
gain = middle_rms("volume") / middle_rms("volume-source")
assert abs(gain - 4) < 0.12, f"Expected 400% clip gain, measured {gain:.3f}x"
print(f"400% clip volume delivered {gain:.3f}x RMS in MP4.")
filled = (folder / "filled.rgb").read_bytes()
assert len(filled) == 9 * 16 * 3 and min(filled[::3]) > 200, "Fill left bars or uncropped sides in the export"
zoomed = (folder / "zoomed.rgb").read_bytes()
stride = 20 * 36 * 3
assert len(zoomed) == 30 * stride, "Zoom changed the video duration"
for frame in range(30):
    red = zoomed[frame * stride:(frame + 1) * stride:3]
    assert red[1 * 20 + 10] < 20 and red[4 * 20 + 10] > 200, "Wrong zoomed picture height"
    assert red[18 * 20] < 20 and red[18 * 20 + 1] > 200, "Wrong zoomed picture width"
panned = (folder / "panned.rgb").read_bytes()
assert len(panned) == 30 * 32 * 18 * 3 and min(panned[2::3]) > 200, "Export did not keep the blue corner selected by dragging"
preview = array.array("h", (folder / "preview.s16").read_bytes())
preview_peak = max(map(abs, preview), default=0) / 32768
assert 0.20 < preview_peak < 0.47, f"Unexpected Play output peak: {preview_peak:.3f}"
print(f"Play delivered the timeline audio pulse to SDL, peak {preview_peak:.3f}.")
split = json.loads((folder / "split.json").read_text())
picture = next(s for s in split["streams"] if s["codec_type"] == "video")
assert (picture["codec_name"], picture["r_frame_rate"], picture["nb_frames"]) == ("h264", "30/1", "60")
assert [s["codec_name"] for s in split["streams"] if s["codec_type"] == "audio"] == ["aac"]
assert abs(float(split["format"]["duration"]) - 2) <= 0.03
# The audio clip is at half volume and ends before the second pulse in the source video.
for fmt in ("mp4", "wav"):
    audio = array.array("f", (folder / f"split.{fmt}.pcm").read_bytes())
    first = max(map(abs, audio[7400:9400]))
    second = max(map(abs, audio[22000:26000]))
    assert 0.15 < first < 0.4 and second < 0.001, (fmt, first, second)
    print(f"Separated audio in {fmt}: first peak {first:.3f}, second peak {second:.3f}.")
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
"$app" --ui-test "$out" crossfade 2>&1 | tee "$out/crossfade.log"
"$app" --ui-test "$out" sound 2>&1 | tee "$out/sound.log"
"$app" --ui-test "$out" library 2>&1 | tee "$out/library.log"
"$app" --ui-test "$out" tools 2>&1 | tee "$out/tools.log"
mv "$out/clip-b.mp4" "$out/relocated-b.mp4"
"$app" --ui-test "$out" relink >"$out/relink.log" 2>&1 || { cat "$out/relink.log"; exit 1; }
grep -q 'relocated-b.mp4' "$out/studio.cutkind"
sed 's|/clip-b.mp4"|/relocated-b.mp4"|' "$out/portrait-original.cutkind" > "$out/portrait.cutkind"
rm "$out/portrait-original.cutkind"
echo 'Forced-quit recovery, cancellation with existing-output preservation, and media relink passed.'
"$app" --ui-test "$out" file-menu 2>&1 | tee "$out/file-menu.log"
"$app" --ui-test "$out" recent-project 2>&1 | tee "$out/recent-project.log"

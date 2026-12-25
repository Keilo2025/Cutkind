#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
out="$2"
mkdir -p "$out"
for color in red blue; do
    ffmpeg -v error -y -f lavfi -i "color=c=$color:s=640x360:r=30:d=2" -c:v libx264 -pix_fmt yuv420p "$out/$color.mp4"
done
ffmpeg -v error -y -f lavfi -i 'sine=frequency=3000:sample_rate=48000:duration=2' "$out/tone.wav"
"$1" "$out"
ffprobe -v error -show_streams -show_format -of json "$out/library.mp4" > "$out/streams.json"
ffmpeg -v error -y -i "$out/library.mp4" -vf 'scale=64:36:flags=neighbor' -pix_fmt rgb24 -f rawvideo "$out/frames.rgb"
ffmpeg -v error -y -i "$out/library.mp4" -vn -ac 1 -ar 16000 -f f32le "$out/mix.pcm"
python3 - "$out" <<'PY'
import array, cmath, json, pathlib, sys, wave
out = pathlib.Path(sys.argv[1])
data = json.loads((out / "streams.json").read_text())
v = next(s for s in data["streams"] if s["codec_type"] == "video")
a = next(s for s in data["streams"] if s["codec_type"] == "audio")
assert (v["codec_name"], v["r_frame_rate"], v["nb_frames"]) == ("h264", "30/1", "36"), v
assert (v["width"], v["height"], a["codec_name"]) == (1920, 1080, "aac")
assert abs(float(data["format"]["duration"]) - 1.2) < .03
frames = (out / "frames.rgb").read_bytes()
assert len(frames) == 36 * 64 * 36 * 3
assert abs(frames[0] - frames[12 * 64 * 36 * 3]) < 6
for f in range(36):
    row = (36 * f + 18) * 64 * 3
    edge = max(0, min(64, 64 * (f - 12) / 11))
    for x in range(2, 62):
        r,g,b = frames[row + 3*x:row + 3*x + 3]
        if x < edge - 2:
            assert max(r,g,b) - min(r,g,b) < 10 and 8 <= r < 80, (f,x,r,g,b)
        if x > edge + 2:
            assert r > 210 and max(g,b) < 15, (f,x,r,g,b)
samples = array.array('f', (out / 'mix.pcm').read_bytes())
peak = max(map(abs, samples[3000:15000]))
assert .0001 < peak < .015, peak
for style, expected in [('dissolve', .5), ('equalPower', .707), ('smooth', .5), ('dip', 0)]:
    with wave.open(str(out / f"join-{style}.wav"), "rb") as audio:
        assert (audio.getframerate(), audio.getnchannels(), audio.getsampwidth()) == (16000, 1, 2)
        pcm = array.array('h', audio.readframes(audio.getnframes()))
    def level(frame, hz):
        center = round(frame * 16000 / 30)
        part = pcm[center - 400:center + 400]
        return abs(sum(x * cmath.exp(-2j * cmath.pi * hz * i / 16000) for i, x in enumerate(part))) / 400
    for hz, peak_frame, edge in [(3000, 18, 1), (3120, 48, 65)]:
        peak = level(peak_frame, hz)
        assert peak > 500, (style, hz, peak)
        assert level(edge, hz) < .16 * peak, (style, hz, level(edge, hz), peak)
        mid = level(33, hz) / peak
        assert abs(mid - expected) < .09, (style, hz, mid, expected)
    if style == 'smooth':
        assert abs(level(28.5, 3120) / level(48, 3120) - .15625) < .05
print("Measured trimmed sound fades, frequency shift, room and all four audio transitions.")
print("Verified wipe direction, timing, desaturation and low-pass audio in the MP4.")
PY

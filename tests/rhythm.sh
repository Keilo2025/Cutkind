#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
out=$2
mkdir -p "$out"
bash "$(dirname "$0")/rhythm-source.sh" "$out/source.mp4"
"$1" "$(dirname "$0")/../shared/fixtures/rhythm.json" "$out/source.mp4" "$out"
ffprobe -v error -show_streams -of json "$out/rhythm.mp4" > "$out/probe.json"
ffmpeg -v error -y -i "$out/rhythm.mp4" -vf scale=360:640 -an -pix_fmt rgb24 -f rawvideo "$out/render.rgb"
ffmpeg -v error -y -i "$out/rhythm.mp4" -vn -ac 1 -ar 48000 -f f32le "$out/audio.pcm"
python3 - "$out" <<'PY'
import array, json, pathlib, sys
out = pathlib.Path(sys.argv[1])
streams = json.loads((out/'probe.json').read_text())['streams']
video = next(s for s in streams if s['codec_type']=='video')
audio = next(s for s in streams if s['codec_type']=='audio')
assert (video['codec_name'], video['width'], video['height'], video['r_frame_rate'], video['nb_frames']) == ('h264',1080,1920,'30/1','57'), video
assert audio['codec_name']=='aac' and abs(float(audio['duration']) - 1.9) < .03, audio
pcm = array.array('f', (out/'audio.pcm').read_bytes())
def peak(a,b):
    return max(abs(v) for v in pcm[1600*a:1600*b])
assert peak(5,20)>.02 and peak(26,37)<.003 and peak(44,52)>.02, [peak(i,i+1) for i in range(55)]
rgb = (out/'render.rgb').read_bytes()
def frame(n):
    return rgb[n*360*640*3:(n+1)*360*640*3]
reference = tuple(map(int, (out/'reference.txt').read_text().split()))
for n in range(57):
    i = (64*360+322)*3
    r,g,b = frame(n)[i:i+3]
    if 12<=n<45:
        assert max(abs(c-54) for c in (r,g,b))<=20 and max(r,g,b)-min(r,g,b)<8, (n,r,g,b)
    else:
        assert max(abs(c-ref) for c,ref in zip((r,g,b),reference))<=20, (n,r,g,b)
def white(n, x1, x2, y1, y2):
    pixels = frame(n)
    return sum(min(pixels[i:i+3])>238 for y in range(y1,y2)
               for i in range((y*360+x1)*3,(y*360+x2)*3,3))
for n in [7,8,12,21,22]:
    assert (white(n,115,245,290,350)>300) == (8<=n<22), n
assert white(45,162,198,524,553)>50 and white(55,162,198,524,553)<10
def delta(a,b):
    return sum(abs(x-y) for x,y in zip(frame(a)[::19],frame(b)[::19]))/len(frame(a)[::19])
assert delta(24,38) < 2 and delta(24,49)>10
PY

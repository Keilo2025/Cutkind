#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -eu
out="$2"
mkdir -p "$out"
# One continuous calibration signal, followed by the dialogue with silent handles.
python3 - "$out" "$3" <<'PY'
import array, json, pathlib, sys
out, fixture = pathlib.Path(sys.argv[1]), json.load(open(sys.argv[2]))
period, rate, frames = (fixture[k] for k in ('period', 'sampleRate', 'frames'))
def sample(i):
    frame = i * fixture['fps'] // rate - frames
    if frame >= 0 and not fixture['speechStart'] <= frame < fixture['speechEnd']:
        return 0
    return 0.1 if i % period < period // 2 else -0.1
data = array.array('f', (sample(i) for i in range(rate * frames * 2 // fixture['fps'])))
(out / 'signal.raw').write_bytes(data.tobytes())
PY
ffmpeg -v error -y -f lavfi -i color=black:s=360x640:r=30:d=4 -f f32le -ar 48000 -ac 1 -i "$out/signal.raw" \
    -c:v libx264 -preset ultrafast -c:a aac -b:a 192k "$out/signal.mp4"
"$1" "$3" "$out"
ffprobe -v error -show_streams -of json "$out/mixer.mp4" > "$out/probe.json"
for type in mp4 wav; do
    ffmpeg -v error -y -i "$out/mixer.$type" -vn -ar 48000 -ac 1 -f f32le "$out/$type.raw"
done
python3 - "$out" <<'PY'
import array, json, pathlib, sys, math
out = pathlib.Path(sys.argv[1])
streams = json.loads((out / 'probe.json').read_text())['streams']
video = next(s for s in streams if s['codec_type'] == 'video')
assert (video['width'], video['height'], video['r_frame_rate'], video['nb_frames']) == (360, 640, '30/1', '60')
assert float(video['duration']) == 2.0
audio = next(s for s in streams if s['codec_type'] == 'audio')
assert audio['codec_name'] == 'aac' and abs(float(audio['duration']) - 2) < 1/30
for kind in ('wav','mp4'):
    pcm = array.array('f', (out / (kind + '.raw')).read_bytes())
    def rms(frame):
        part = pcm[frame * 1600:(frame + 1) * 1600]
        return math.sqrt(sum(x*x for x in part) / len(part))
    ratios = [rms(i)/rms(10) for i in (0,30,50,59)]
    print(kind, ratios)
    assert ratios[0] < .18 and ratios[3] < .18
    assert abs(ratios[1] - 1.86) < .22 and abs(ratios[2] - .48) < .08
PY

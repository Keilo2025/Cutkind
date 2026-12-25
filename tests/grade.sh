#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
out="$2"
mkdir -p "$out"
fixture="$(dirname "$0")/../shared/fixtures/grade.json"
python3 - "$out" "$fixture" "$1" <<'PY'
import json, pathlib, subprocess, sys
out = pathlib.Path(sys.argv[1])
fixture = json.loads(pathlib.Path(sys.argv[2]).read_text())
rate = fixture['fps']
swatch = bytes(fixture['input']).hex()
subprocess.run(['ffmpeg', '-v', 'error', '-y', '-f', 'lavfi', '-i',
                f'color=c=0x{swatch}:s=360x640:r={rate}', '-frames:v', str(fixture['frames']),
                '-c:v', 'libx264', '-pix_fmt', 'yuv420p', out / 'source.mp4'], check=True)
subprocess.run([sys.argv[3], out, sys.argv[2]], check=True)
assert json.loads((out / 'graded.cutkind').read_text())['version'] == 12
movie = out / 'graded.mp4'
probe = json.loads(subprocess.check_output(['ffprobe', '-v', 'error', '-show_streams', '-of', 'json', movie]))
video, = [s for s in probe['streams'] if s['codec_type']=='video']
assert (video['width'],video['height'],video['r_frame_rate'],int(video['nb_frames'])) == (360,640,f'{rate}/1',fixture['frames'])
assert float(video['duration']) == fixture['frames']/fixture['fps']
pixels = subprocess.check_output(['ffmpeg','-v','error','-i',movie,'-frames:v','1','-pix_fmt','rgb24','-f','rawvideo','-'])
for y, key in [(192,'inside'),(448,'outside')]:
    i = (360*y + 180)*3
    assert max(abs(a-b) for a,b in zip(pixels[i:i+3],fixture[key])) <= fixture['tolerance'], (key,list(pixels[i:i+3]))
PY

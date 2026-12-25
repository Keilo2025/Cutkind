#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
app="$1"
source "$(dirname "$0")/qt-test-env.sh" "$app"
mkdir -p "$2"
out="$(mktemp -d "$2/run.XXXXXX")"
echo "Export evidence: $out"
cp "$(dirname "$0")/../shared/fixtures/export-sharing.json" "$out"
ffmpeg -v error -f lavfi -i 'testsrc2=s=640x360:r=30:d=1' \
    -f lavfi -i 'sine=frequency=440:sample_rate=48000:duration=1' \
    -c:v libx264 -pix_fmt yuv420p -c:a aac "$out/source.mp4"
"$app" --ui-test "$out" export-options
python3 - "$out" <<'PY'
import array
import json
import math
import pathlib
import subprocess
import sys

out = pathlib.Path(sys.argv[1])
for name, width, height in [
    ("portrait.mov", 720, 1280),
    ("mobile.webm", 360, 640),
    ("tall.mkv", 1440, 2560),
    ("square.mp4", 1080, 1080),
    ("portrait-custom.mp4", 1000, 1250),
    ("landscape-custom.mov", 854, 480),
    ("wide.MOV", 960, 540),
    ("high.mp4", 1920, 1080),
    ("compact.mp4", 1920, 1080),
    ("uhd.mp4", 3840, 2160),
]:
    data = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-count_frames", "-show_streams", "-show_format",
        "-of", "json", str(out / name),
    ]))
    video, = (s for s in data["streams"] if s["codec_type"] == "video")
    audio, = (s for s in data["streams"] if s["codec_type"] == "audio")
    container = data["format"]
    ext = pathlib.Path(name).suffix.lower()
    assert (video["width"], video["height"]) == (width, height), video
    divisor = math.gcd(width, height)
    assert video["sample_aspect_ratio"] == "1:1", video
    assert video["display_aspect_ratio"] == f"{width // divisor}:{height // divisor}", video
    assert (video["r_frame_rate"], video["nb_read_frames"]) == ("30/1", "30"), video
    assert (audio["sample_rate"], audio["channels"]) == ("48000", 2), audio
    codecs = ("vp9", "opus") if ext == ".webm" else ("h264", "aac")
    assert (video["codec_name"], audio["codec_name"]) == codecs, data
    assert abs(float(container["duration"]) - 1) < 0.05, container
    if ext in (".mov", ".mp4"):
        assert (container["tags"]["major_brand"].strip() == "qt") == (ext == ".mov"), container
    else:
        assert "matroska" in container["format_name"], container
    pcm = array.array("f", subprocess.check_output([
        "ffmpeg", "-v", "error", "-xerror", "-i", str(out / name), "-vn",
        "-ac", "1", "-f", "f32le", "pipe:1",
    ]))
    assert abs(len(pcm) - 48000) <= 1600, (name, len(pcm))
    assert all(max(map(abs, pcm[i:i+2400])) > 0.05 for i in (2400, 24000, 43200)), name
    print(name, width, height, *codecs, container["duration"], container["size"])
assert (out / "compact.mp4").stat().st_size < (out / "high.mp4").stat().st_size
assert not list(out.glob(".cutkind-*"))
PY

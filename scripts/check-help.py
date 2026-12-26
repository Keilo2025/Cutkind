#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check offline Help against Cutkind's feature register and an optional prior revision."""
import argparse
import hashlib
import json
import re
import struct
import subprocess
import zlib
from pathlib import Path

ROOT = Path.cwd() if __file__ == "<stdin>" else Path(__file__).resolve().parents[1]
GUIDE = "shared/help/content/guide.json"
PARITY = "docs/PLATFORM-PARITY.md"
SOURCES = {
    "mac": ("src/", "qml/", "assets/"),
    "ios": ("ios/Cutkind/",),
    "android": ("android/app/src/main/",),
}
PLATFORMS = tuple(SOURCES)


def features(text):
    rows = {}
    table = text.split("| Feature | Mac |", 1)[1].split("\n\n", 1)[0]
    for line in table.splitlines()[2:]:
        name, mac, ios, android, _status = (cell.strip() for cell in line.strip("|").split("|"))
        name = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", name)
        if not name or name in rows:
            raise ValueError(f"Empty or duplicate feature {name!r}")
        rows[name] = dict(zip(PLATFORMS, (mac, ios, android)))
    if not rows:
        raise ValueError("The feature table is empty")
    return rows


def local(entry, platform):
    if platform in entry:
        return entry[platform]
    if platform != "mac" and "mobile" in entry:
        return entry["mobile"]
    return entry.get("all")


def instructions(topic, platform):
    return [value for step in topic["steps"] if (value := local(step, platform))]


def screenshot(topic, platform):
    name = local(topic["image"], platform)
    if not name or not re.fullmatch("[a-z0-9-]+", name):
        raise ValueError(f"{topic['id']} needs a screenshot for {platform}")
    return f"shared/help/{platform}/{name}.png"


def png_content(data, path):
    """Compare image data, ignoring filename, metadata and PNG compression level."""
    if not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError(f"Invalid screenshot: {path}")
    chunks = {}
    offset = 8
    while offset + 12 <= len(data):
        length, kind = struct.unpack_from(">I4s", data, offset)
        end = offset + 8 + length
        if end + 4 > len(data) or zlib.crc32(data[offset + 4:end]) != int.from_bytes(data[end:end + 4], "big"):
            raise ValueError(f"Corrupt screenshot: {path}")
        if kind in (b"IHDR", b"IDAT"):
            chunks.setdefault(kind, bytearray()).extend(data[offset + 8:end])
        offset = end + 4
        if kind == b"IEND":
            break
    header = chunks.get(b"IHDR", b"")
    if len(header) != 13 or data[offset - 8:offset - 4] != b"IEND" or offset != len(data):
        raise ValueError(f"Incomplete screenshot: {path}")
    width, height, depth, color, compression, filters, interlace = struct.unpack(">IIBBBBB", header)
    channels = {2: 3, 6: 4}.get(color)
    if not channels or depth != 8 or compression or filters or interlace or not 0 < width * height <= 32_000_000:
        raise ValueError(f"Use a non-interlaced 8-bit RGB or RGBA screenshot: {path}")
    expected = height * (1 + width * channels)
    decoder = zlib.decompressobj()
    pixels = decoder.decompress(chunks.get(b"IDAT", b""), expected + 1)
    if not decoder.eof or len(pixels) != expected:
        raise ValueError(f"Invalid image data: {path}")
    return hashlib.sha256(pixels).digest()


def check(topics, rows):
    ids = set()
    covered = {}
    images = {}
    for topic in topics:
        key = topic["id"]
        if not re.fullmatch("[a-z0-9-]+", key) or key in ids:
            raise ValueError(f"Invalid or repeated topic ID {key!r}")
        ids.add(key)
        if not topic["title"].strip() or not topic["caption"].strip() or not topic["covers"]:
            raise ValueError(f"{key} needs a title, screenshot description and feature list")
        for name in topic["covers"]:
            if name in covered or name not in rows:
                raise ValueError(f"{key} lists a duplicate or unknown feature {name!r}")
            covered[name] = topic
        for entry in [topic["image"], *topic["steps"]]:
            if (not entry or set(entry) - {"all", "mobile", *PLATFORMS}
                    or not all(isinstance(v, str) and v.strip() for v in entry.values())):
                raise ValueError(f"Invalid Help content in {key}: {entry}")
        for platform in PLATFORMS:
            if len(instructions(topic, platform)) < 3:
                raise ValueError(f"{key} needs instructions for {platform}")
            image = screenshot(topic, platform)
            path = ROOT / image
            if not path.is_file() or path.is_symlink():
                raise ValueError(f"{key} needs a PNG at {image}")
            if image not in images:
                images[image] = png_content(path.read_bytes(), image)
    if missing := sorted(rows.keys() - covered.keys()):
        raise ValueError("Add these features to Cutkind Help: " + ", ".join(missing))
    return covered, images


def git(*args):
    return subprocess.check_output(["git", *args], cwd=ROOT)


def check_updates(base, rows, covered, images):
    previous = json.loads(git("show", f"{base}:{GUIDE}"))
    old_rows = features(git("show", f"{base}:{PARITY}").decode())
    old_files = git("ls-tree", "-rz", "--name-only", base, "shared/help").decode().split("\0")
    old_images = {png_content(git("show", f"{base}:{path}"), path)
                  for path in old_files if path.endswith(".png")}
    changes = git("diff", "--no-renames", "--name-only", "-z", base, "--").decode().split("\0")
    changes += git("ls-files", "--others", "--exclude-standard", "-z").decode().split("\0")
    errors = set()
    for platform, roots in SOURCES.items():
        # A renamed topic or a copied set of steps does not count as new instructions.
        old_steps = {" ".join(step.split()) for topic in previous for step in instructions(topic, platform)}
        updated = False
        for name, topic in covered.items():
            image = screenshot(topic, platform)
            text_changed = any(" ".join(step.split()) not in old_steps for step in instructions(topic, platform))
            fresh = images[image] not in old_images
            if text_changed and fresh:
                updated = True
            state = rows[name][platform]
            before = old_rows.get(name, {}).get(platform)
            if state == before or (before is None and state == "No"):
                continue
            if not text_changed:
                errors.add(f"Update the {platform} steps in {topic['id']} for {name!r}")
            if not fresh:
                errors.add(f"Capture a new {image} for {name!r}")
        if not updated and any(path.startswith(roots) for path in changes):
            errors.add(f"{platform} app code changed. Update the steps and screenshot in the same Help topic.")
    if errors:
        raise ValueError("\n" + "\n".join(sorted(errors)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", help="Compare feature descriptions and instructions to a Git revision")
    args = parser.parse_args()
    topics = json.loads((ROOT / GUIDE).read_text())
    rows = features((ROOT / PARITY).read_text())
    covered, images = check(topics, rows)
    if args.base:
        base = git("rev-parse", "--verify", "--end-of-options", args.base + "^{commit}").decode().strip()
        if git("ls-tree", "--name-only", base, GUIDE):
            check_updates(base, rows, covered, images)
    print(f"Cutkind Help covers {len(rows)} features in {len(topics)} topics on all three platforms.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, IndexError, OSError, zlib.error) as error:
        raise SystemExit(f"Help check failed: {error}")

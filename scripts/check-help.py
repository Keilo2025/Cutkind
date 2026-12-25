#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Check offline Help against Cutkind's feature register and an optional prior revision."""
import argparse
import json
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
GUIDE = "shared/help/content/guide.json"
PARITY = "docs/PLATFORM-PARITY.md"
PLATFORMS = ("mac", "ios", "android")


def features(text):
    rows = {}
    table = text.split("| Feature | Mac |", 1)[1].split("\n\n", 1)[0]
    for line in table.splitlines()[2:]:
        name, mac, ios, android, _status = (cell.strip() for cell in line.strip("|").split("|"))
        name = re.sub(r"\[([^\]]+)\]\([^)]+\)", r"\1", name)
        if not name or name in rows:
            raise ValueError(f"Empty or duplicate feature {name!r}")
        rows[name] = dict(zip(PLATFORMS, (mac, ios, android)))
    return rows


def local(entry, platform):
    if platform in entry:
        return entry[platform]
    if platform != "mac" and "mobile" in entry:
        return entry["mobile"]
    return entry.get("all")


def instructions(topic, platform):
    return [value for step in topic["steps"] if (value := local(step, platform))]


def check(topics, rows, previous=None):
    ids = set()
    covered = {}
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
            image = local(topic["image"], platform)
            if not image or not re.fullmatch("[a-z0-9-]+", image):
                raise ValueError(f"{key} needs a screenshot for {platform}")
            path = ROOT / "shared/help" / platform / (image + ".png")
            if not path.is_file() or not path.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"):
                raise ValueError(f"{key} needs a PNG at {path.relative_to(ROOT)}")
    if missing := sorted(rows.keys() - covered.keys()):
        raise ValueError("Add these features to Cutkind Help: " + ", ".join(missing))

    if previous:
        old_rows, old_topics = previous
        for name, topic in covered.items():
            old = old_topics.get(topic["id"])
            if not old:
                continue
            for platform, state in rows[name].items():
                before = old_rows.get(name, {}).get(platform)
                if state == before or (before is None and state == "No"):
                    continue
                if instructions(topic, platform) == instructions(old, platform):
                    raise ValueError(f"Update the {platform} steps in {topic['id']} for {name!r}")


def at_revision(revision, path):
    return subprocess.check_output(["git", "show", f"{revision}:{path}"], cwd=ROOT, text=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", help="Compare feature descriptions and instructions to a Git revision")
    args = parser.parse_args()
    topics = json.loads((ROOT / GUIDE).read_text())
    rows = features((ROOT / PARITY).read_text())
    previous = None
    if args.base:
        base = subprocess.check_output(["git", "rev-parse", "--verify", args.base + "^{commit}"],
                                       cwd=ROOT, text=True).strip()
        if subprocess.check_output(["git", "ls-tree", "--name-only", base, GUIDE], cwd=ROOT):
            previous = (features(at_revision(base, PARITY)),
                        {t["id"]: t for t in json.loads(at_revision(base, GUIDE))})
    check(topics, rows, previous)
    print(f"Cutkind Help covers {len(rows)} features in {len(topics)} topics on all three platforms.")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, IndexError) as error:
        raise SystemExit(f"Help check failed: {error}")

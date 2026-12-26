# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise Help policy with two real Git revisions in an isolated test repository."""
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/check-help.py"
GUIDE = "shared/help/content/guide.json"
PARITY = "docs/PLATFORM-PARITY.md"


def png(value, note=None):
    def chunk(key, data):
        return struct.pack(">I", len(data)) + key + data + struct.pack(">I", zlib.crc32(key + data))

    metadata = chunk(b"tEXt", b"Comment\0" + note) if note else b""
    header = struct.pack(">IIBBBBB", 16, 16, 8, 2, 0, 0, 0)
    pixels = (b"\0" + bytes([value]) * 48) * 16
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + metadata
            + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))


class HelpPolicy(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.git("init", "-q")
        self.parity = ("| Feature | Mac | iPhone and iPad | Android | Status |\n"
                       "| --- | --- | --- | --- | --- |\n"
                       "| Cut | Yes | Yes | Yes | Open |\n")
        self.topic = {"id": "cut", "title": "Cut clips", "covers": ["Cut"],
                      "caption": "Trim window", "image": {"all": "cut"},
                      "steps": [{"all": step} for step in ("Select", "Trim", "Apply")]}
        self.write(PARITY, self.parity)
        self.write(GUIDE, json.dumps([self.topic]))
        for n, platform in enumerate(("mac", "ios", "android")):
            self.write(f"shared/help/{platform}/cut.png", png(n))
        self.git("add", ".")
        self.git("-c", "user.name=Guide", "-c", "user.email=guide@example.test",
                 "-c", "commit.gpgsign=false", "commit", "-qm", "Existing Help")

    def git(self, *args):
        subprocess.run(["git", *args], cwd=self.root, env=self.env, check=True)

    def write(self, name, data):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data.encode() if isinstance(data, str) else data)

    def verify(self, error=None):
        self.write(GUIDE, json.dumps([self.topic]))
        self.git("add", ".")
        result = subprocess.run([sys.executable, "-I", "-", "--base", "HEAD"],
                                input=SCRIPT.read_text(), capture_output=True, text=True,
                                cwd=self.root, env=self.env)
        if error:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(error, result.stderr)
        else:
            self.assertEqual(result.returncode, 0, result.stderr)

    def test_status_and_test_edits(self):
        self.write(PARITY, self.parity.replace("Open", "Done"))
        self.write("ios/Tests/Example.swift", "// test")
        self.verify()

    def test_feature_requires_both_steps_and_its_own_screenshot(self):
        self.write(PARITY, self.parity + "| Snap | Yes | No | No | Open |\n")
        self.verify("Add these features")
        self.topic["covers"].append("Snap")
        self.write("shared/help/mac/unused.png", png(4))
        self.verify("Update the mac steps")
        self.topic["steps"].append({"mac": "Enable snapping"})
        self.verify("Capture a new shared/help/mac/cut.png")
        self.write("shared/help/mac/cut.png", png(5))
        self.verify()

    def test_cloned_topic_and_renamed_image_do_not_count(self):
        self.write(PARITY, self.parity.replace("| Yes | Yes | Yes |", "| Yes | New | Yes |"))
        self.topic["id"] = "renamed"
        self.topic["image"]["ios"] = "renamed"
        self.write("shared/help/ios/renamed.png", png(1, b"changed metadata"))
        self.verify("Update the ios steps")
        self.topic["steps"].append({"ios": "Drag to snap"})
        self.verify("Capture a new shared/help/ios/renamed.png")

    def test_undeclared_source_changes_require_platform_updates(self):
        self.write("android/app/src/main/java/Editor.kt", "class Editor")
        self.write("qml/Tool.qml", "Item {}")
        self.verify("android app code changed")
        self.topic["steps"].append({"all": "Drag the handles"})
        self.write("shared/help/android/cut.png", png(6))
        self.verify("mac app code changed")
        self.write("shared/help/mac/cut.png", png(7))
        self.verify()

    def test_screenshot_alone_is_insufficient(self):
        self.write("ios/Cutkind/Panel.swift", "struct Panel {}")
        self.write("shared/help/ios/cut.png", png(6))
        self.verify("ios app code changed")

    def test_screenshot_from_another_platform_does_not_qualify(self):
        self.write(PARITY, self.parity + "| Fade | Yes | No | No | Open |\n")
        self.write("shared/help/mac/other.png", png(8))
        self.topic["covers"].append("Fade")
        self.topic["steps"].append({"mac": "Set fade length"})
        self.topic["image"]["ios"] = "other"
        self.write("shared/help/ios/other.png", png(9))
        self.verify("Capture a new shared/help/mac/cut.png")

    def test_missing_or_truncated_png(self):
        image = "shared/help/ios/cut.png"
        (self.root / image).unlink()
        self.verify("needs a PNG")
        self.write(image, png(1)[:-12])
        self.verify("Incomplete screenshot")


if __name__ == "__main__":
    unittest.main()

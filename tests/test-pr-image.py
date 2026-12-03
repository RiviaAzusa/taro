import os
import shutil
import struct
import subprocess
import tempfile
import unittest
import zlib
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "scripts/pr-image"


def chunk(kind, data):
    return (
        struct.pack(">I", len(data))
        + kind
        + data
        + struct.pack(">I", zlib.crc32(kind + data))
    )


def write_png(path, pixels):
    header = struct.pack(">IIBBBBB", len(pixels) // 3, 1, 8, 2, 0, 0, 0)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(b"\0" + pixels))
        + chunk(b"IEND", b"")
    )


class PRImageTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.directory = Path(directory.name)
        gh = self.directory / "gh"
        gh.write_text("#!/bin/sh\necho 'unexpected gh call' >&2\nexit 99\n")
        gh.chmod(0o755)
        self.env = dict(os.environ, PATH=f"{self.directory}{os.pathsep}{os.environ['PATH']}")

    def check(self, *args):
        result = subprocess.run(
            [SCRIPT, "--check-only", *args], env=self.env, capture_output=True, text=True
        )
        self.assertNotIn("unexpected gh call", result.stderr)
        return result

    def test_rejects_one_or_two_colors(self):
        for colors, pixels in [(1, b"\xff" * 9), (2, b"\x00" * 6 + b"\xff" * 3)]:
            with self.subTest(colors=colors):
                image = self.directory / "blank.png"
                write_png(image, pixels)
                result = self.check(image)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(f"distinctColors={colors}", result.stderr)
                self.assertEqual(self.check("--allow-blank", image).returncode, 0)

    def test_accepts_three_colors(self):
        image = self.directory / "valid.png"
        write_png(image, bytes.fromhex("ff0000 00ff00 0000ff"))
        result = self.check(image)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stderr, "")

    def test_warns_on_duplicate_content(self):
        first = self.directory / "before.png"
        second = self.directory / "after.png"
        write_png(first, bytes.fromhex("ff0000 00ff00 0000ff"))
        shutil.copyfile(first, second)
        result = self.check(first, second)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("warning", result.stderr)
        self.assertIn("SHA256", result.stderr)
        self.assertIn(first.name, result.stderr)
        self.assertIn(second.name, result.stderr)


if __name__ == "__main__":
    unittest.main()

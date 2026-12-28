"""Run against the production editor bundle in a system WKWebView."""

import json
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBE = ROOT / ".agents/skills/verification/scripts/bridge-probe"
SPACE = ["--key", "49", " "]
ENTER = ["--key", "36", "\r"]
BULLET = ["--key", "27", "-", *SPACE]
HASH = ["--key", "20", "#"]
HEADING = [*HASH, *HASH, *SPACE]


def probe(*actions):
    output = subprocess.check_output([
        PROBE, ROOT / "editor/dist", *actions,
        "--eval", """Array.from(document.querySelectorAll('.tiptap p, .tiptap h2'),
            e => [e.parentElement.tagName, e.tagName, e.textContent, e.offsetTop])""",
    ])
    return json.loads(output)


class MarkdownTyping(unittest.TestCase):
    def test_space_converts_before_composition(self):
        self.assertEqual(probe(*BULLET)["evalResult"][0][0], "LI")
        self.assertEqual(probe(*HEADING)["evalResult"][0][1], "H2")

    def test_heading(self):
        result = probe(*HEADING, "--ime", "dong", "东方")
        self.assertEqual(result["evalResult"][0][1:3], ["H2", "东方"])
        self.assertEqual(result["markdown"], "## 东方")

    def test_heading_before_existing_text(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "title.md"
            path.write_text("已有标题", encoding="utf-8")
            result = probe("--markdown", path, *HEADING)
            self.assertEqual(result["evalResult"][0][1:3], ["H2", "已有标题"])
            self.assertEqual(result["markdown"], "## 已有标题")

    def test_ordered_list(self):
        result = probe("--key", "18", "1", "--key", "47", ".", *SPACE,
                       "--ime", "yi", "一", *ENTER, "--ime", "er", "二")
        self.assertEqual(result["markdown"], "1. 一\n2. 二")

    def test_prefix_before_existing_text(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "prefix.md"
            path.write_text("已有文字", encoding="utf-8")
            for keys, prefix, parent in [
                (["--key", "18", "1", "--key", "47", ".", *SPACE], "1. ", "LI"),
                (BULLET, "- ", "LI"),
                (["--key", "47", ">", *SPACE], "> ", "BLOCKQUOTE"),
                (["--key", "33", "[", *SPACE, "--key", "30", "]", *SPACE], "- [ ] ", "DIV"),
            ]:
                with self.subTest(prefix=prefix):
                    result = probe("--markdown", path, *keys)
                    self.assertEqual(result["evalResult"][0][:3], [parent, "P", "已有文字"])
                    self.assertEqual(result["markdown"], prefix + "已有文字")

    def test_number_existing_lines(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "lines.md"
            path.write_text("第一行\n第二行", encoding="utf-8")
            result = probe("--markdown", path, "--key", "18", "1", "--key", "47", ".", *SPACE,
                           "--eval", 'getSelection().collapse(document.querySelector(".tiptap > p").firstChild, 0)',
                           "--key", "19", "2", "--key", "47", ".", *SPACE)
            self.assertEqual(result["markdown"], "1. 第一行\n2. 第二行")
            self.assertEqual([row[0] for row in result["evalResult"]], ["LI", "LI"])

    def test_list_continuation_after_prefix(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "list.md"
            path.write_text("第一项", encoding="utf-8")
            result = probe("--markdown", path, "--key", "18", "1", "--key", "47", ".", *SPACE,
                           "--eval", "getSelection().modify('move', 'forward', 'lineboundary')",
                           *ENTER, "--ime", "er", "二")
            self.assertEqual(result["markdown"], "1. 第一项\n2. 二")
            self.assertEqual([row[0] for row in result["evalResult"]], ["LI", "LI"])

    def test_literal_nonbreaking_space(self):
        result = probe("--key", "27", "-", "--key", "49", "\u00a0")
        self.assertEqual(result["markdown"], "-\u00a0")

    def test_backspace_restores_marker(self):
        result = probe(*BULLET, "--key", "51", "\x7f")
        self.assertEqual(result["markdown"], "- ")

    def test_list_continuation_and_reload(self):
        for keys, expected in [
            (["--ime", "jia", "甲", *ENTER, "--ime", "yi", "乙"], "- 甲\n- 乙"),
            (["--key", "0", "a", *ENTER, "--key", "11", "b"], "- a\n- b"),
        ]:
            with self.subTest(keys=keys), tempfile.TemporaryDirectory() as directory:
                result = probe(*BULLET, *keys)
                self.assertEqual(result["markdown"], expected)
                rows = result["evalResult"]
                self.assertEqual([row[0] for row in rows], ["LI", "LI"])
                path = Path(directory) / "list.md"
                path.write_text(result["markdown"], encoding="utf-8")
                self.assertEqual(probe("--markdown", path)["evalResult"], rows)


if __name__ == "__main__":
    unittest.main()

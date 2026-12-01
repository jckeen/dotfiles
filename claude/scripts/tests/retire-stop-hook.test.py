#!/usr/bin/env python3
"""Behavior of retire-stop-hook.py against real files in a throwaway HOME."""

import importlib.util
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / "retire-stop-hook.py"
COMMAND = "cd $CLAUDE_PROJECT_DIR && npm test 2>&1 | tail -20"
TARGET = {"type": "command", "command": COMMAND, "async": True}

spec = importlib.util.spec_from_file_location("retire_stop_hook", SCRIPT)
assert spec and spec.loader
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


@unittest.skipUnless(sys.platform.startswith("linux"), "renameat2 is Linux only")
class RetireStopHook(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        root = Path(self.temp.name).resolve()
        self.home = root / "home"
        self.home.mkdir()
        self.checkout = root / "checkout"
        (self.checkout / ".claude").mkdir(parents=True)
        self.settings = self.checkout / ".claude/settings.local.json"
        self.state = self.home / ".local/state/dotfiles/settings-edits"
        self.doc = {
            "permissions": {"allow": ["Bash(npm test:*)"], "note": "café"},
            "hooks": {
                "PreToolUse": [{"matcher": "Bash", "hooks": [dict(TARGET)]}],
                "Stop": [
                    {
                        "matcher": "",
                        "hooks": [
                            {"type": "command", "command": "printf stop-probe"},
                            dict(TARGET),
                        ],
                    },
                    {"hooks": [dict(TARGET)]},
                    {"hooks": [{"type": "command", "command": COMMAND}]},
                    {"hooks": [{"type": "command", "command": COMMAND + " ", "async": True}]},
                ],
            },
        }
        self.write(self.doc)

    def write(self, doc):
        self.settings.write_text(json.dumps(doc, indent=2, ensure_ascii=False) + "\n")

    def read(self):
        return json.loads(self.settings.read_text())

    def run_tool(self, *args):
        env = dict(os.environ, HOME=str(self.home))
        env.pop("XDG_STATE_HOME", None)
        return subprocess.run(
            [sys.executable, str(SCRIPT), *args], env=env, text=True, capture_output=True
        )

    def preview(self):
        done = self.run_tool("--checkout", str(self.checkout))
        self.assertEqual(done.returncode, 0, done.stderr)
        found = re.search(r"--expect-sha256 ([0-9a-f]{64})", done.stdout)
        return found.group(1) if found else None

    def apply(self, sha):
        return self.run_tool("--checkout", str(self.checkout), "--apply", "--expect-sha256", sha)

    def applied_record(self):
        done = self.apply(self.preview())
        self.assertEqual(done.returncode, 0, done.stderr)
        return re.search(r"^record: (.+)$", done.stdout, re.M).group(1)

    def test_preview_writes_nothing(self):
        before = self.settings.read_bytes()
        self.assertTrue(self.preview())
        self.assertEqual(self.settings.read_bytes(), before)
        self.assertFalse((self.home / ".local").exists())

    def test_apply_twice_then_roll_back(self):
        self.settings.chmod(0o640)
        original = self.settings.read_bytes()
        sha = self.preview()
        record = self.applied_record()
        expected = json.loads(original)
        stop = expected["hooks"]["Stop"]
        stop[0]["hooks"].pop()
        del stop[1]
        self.assertEqual(self.read(), expected)
        self.assertIn("café", self.settings.read_text())
        self.assertEqual(stat.S_IMODE(self.settings.stat().st_mode), 0o640)
        self.assertEqual(stat.S_IMODE(os.stat(record).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(self.state.stat().st_mode), 0o700)
        self.assertEqual(os.listdir(self.settings.parent), [self.settings.name])

        after = (self.settings.read_bytes(), self.settings.stat().st_ino)
        again = self.apply(sha)
        self.assertEqual(again.returncode, 0, again.stderr)
        self.assertEqual((self.settings.read_bytes(), self.settings.stat().st_ino), after)

        self.assertEqual(self.run_tool("--rollback", record).returncode, 0)
        self.assertEqual(self.settings.read_bytes(), original)
        self.assertEqual(self.run_tool("--rollback", record).returncode, 0)
        self.assertEqual(self.settings.read_bytes(), original)

    def test_an_emptied_stop_event_is_dropped(self):
        self.write({"hooks": {"Stop": [{"hooks": [TARGET]}]}, "x": 1})
        self.applied_record()
        self.assertEqual(self.read(), {"hooks": {}, "x": 1})

    def test_rollback_keeps_later_edits(self):
        record = self.applied_record()
        later = self.read()
        later["added"] = {"kept": True}
        later["hooks"]["Stop"].append({"hooks": [{"type": "command", "command": "new"}]})
        self.write(later)
        done = self.run_tool("--rollback", record)
        self.assertEqual(done.returncode, 0, done.stderr)
        doc = self.read()
        self.assertEqual(doc["added"], {"kept": True})
        stop = doc["hooks"]["Stop"]
        self.assertEqual(stop[:4], self.doc["hooks"]["Stop"])
        self.assertEqual(stop[4], {"hooks": [{"type": "command", "command": "new"}]})
        before = self.settings.read_bytes()
        self.assertEqual(self.run_tool("--rollback", record).returncode, 0)
        self.assertEqual(self.settings.read_bytes(), before)

    def test_changed_since_preview_is_refused(self):
        sha = self.preview()
        self.doc["edited"] = True
        self.write(self.doc)
        done = self.apply(sha)
        self.assertEqual(done.returncode, 1)
        self.assertIn("changed since the preview", done.stderr)
        self.assertEqual(self.read(), self.doc)

    def test_a_save_racing_the_write_survives(self):
        raw = self.settings.read_bytes()
        racing = b'{"saved": "by someone else"}\n'
        self.settings.write_bytes(racing)
        with self.assertRaises(tool.Refused):
            tool.replace_checked(self.settings, b"{}", 0o600, tool.digest(raw))
        self.assertEqual(self.settings.read_bytes(), racing)
        self.assertEqual(os.listdir(self.settings.parent), [self.settings.name])

    def test_nothing_to_remove_succeeds(self):
        self.write({"hooks": {}})
        self.assertIsNone(self.preview())
        self.assertEqual(self.apply("0" * 64).returncode, 0)
        self.settings.unlink()
        self.assertIsNone(self.preview())
        self.assertEqual(self.apply("0" * 64).returncode, 0)

    def test_unusable_settings_are_refused_untouched(self):
        for raw in (
            b"{",
            b"[]",
            b"\xff",
            b'{"a": 1, "a": 2}',
            b'{"a": NaN}',
            b'{"hooks": []}',
            b'{"hooks": {"Stop": {}}}',
            b'{"hooks": {"Stop": [{"hooks": null}]}}',
        ):
            with self.subTest(raw=raw):
                self.settings.write_bytes(raw)
                done = self.apply("0" * 64)
                self.assertEqual(done.returncode, 1)
                self.assertTrue(done.stderr.startswith("retire-stop-hook: "), done.stderr)
                self.assertNotIn("Traceback", done.stderr)
                self.assertEqual(self.settings.read_bytes(), raw)

    def test_symlinked_settings_are_refused(self):
        real = self.checkout / "real.json"
        self.settings.rename(real)
        self.settings.symlink_to(real)
        done = self.apply("0" * 64)
        self.assertEqual(done.returncode, 1)
        self.assertIn("symlink", done.stderr)

    def test_apply_needs_the_previewed_hash(self):
        self.assertEqual(self.run_tool("--checkout", str(self.checkout), "--apply").returncode, 2)


if __name__ == "__main__":
    unittest.main()

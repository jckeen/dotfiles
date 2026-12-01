#!/usr/bin/env python3
"""Behavior of retire-stop-hook.py against real files in a throwaway HOME."""

import importlib.util
import json
import os
from pathlib import Path
import re
import stat
import struct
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
        self.extra = {}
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

    def env(self):
        """For every child process: nothing inherited may say where to write or look."""
        kept = {k: v for k, v in os.environ.items() if not k.startswith(("XDG_", "GIT_"))}
        return dict(kept, HOME=str(self.home), GIT_CONFIG_GLOBAL="/dev/null", **self.extra)

    def run_tool(self, *args):
        return subprocess.run([str(SCRIPT), *args], env=self.env(), text=True, capture_output=True)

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
        read = tool.read_regular(self.settings)
        racing = b'{"saved": "by someone else"}\n'
        self.settings.write_bytes(racing)
        with self.assertRaises(tool.Refused):
            tool.replace_checked(self.settings, b"{}", read)
        self.assertEqual(self.settings.read_bytes(), racing)
        self.assertEqual(os.listdir(self.settings.parent), [self.settings.name])

    def racing_exchange(self, *saves):
        """Run the real exchange, with one save landing just before each call."""
        real = tool.exchange
        pending = list(saves)

        def exchange(one, two):
            if pending:
                fresh = self.checkout / "fresh"
                fresh.write_bytes(pending.pop(0))
                os.replace(fresh, two)
            real(one, two)

        tool.exchange = exchange
        self.addCleanup(setattr, tool, "exchange", real)

    def versions(self):
        return {p.read_bytes() for p in self.settings.parent.rglob("*") if p.is_file()}

    def git_sees(self):
        subprocess.run(["git", "init", "-q", self.checkout], env=self.env(), check=True)
        done = subprocess.run(
            ["git", "-C", self.checkout, "ls-files", "-o", "--exclude-standard"],
            env=self.env(),
            text=True,
            capture_output=True,
            check=True,
        )
        return done.stdout.split()

    def test_a_second_save_during_the_undo_survives(self):
        read = tool.read_regular(self.settings)
        self.racing_exchange(b'{"save": "A"}', b'{"save": "B"}')
        with self.assertRaises(tool.Refused):
            tool.replace_checked(self.settings, b"{}", read)
        self.assertIn(b'{"save": "B"}', self.versions())
        self.assertEqual(self.git_sees(), [".claude/settings.local.json"])

    def test_an_interruption_after_the_exchange_keeps_the_save(self):
        read = tool.read_regular(self.settings)
        self.racing_exchange(b'{"save": "A"}')
        raced = tool.exchange

        def interrupted(one, two):
            raced(one, two)
            raise KeyboardInterrupt

        tool.exchange = interrupted
        with self.assertRaises(KeyboardInterrupt):
            tool.replace_checked(self.settings, b"{}", read)
        self.assertIn(b'{"save": "A"}', self.versions())
        self.assertEqual(self.git_sees(), [".claude/settings.local.json"])

    def test_a_save_that_only_tightens_permissions_survives(self):
        self.settings.chmod(0o644)
        read = tool.read_regular(self.settings)
        self.settings.chmod(0o600)
        with self.assertRaises(tool.Refused):
            tool.replace_checked(self.settings, b"{}", read)
        self.assertEqual(stat.S_IMODE(self.settings.stat().st_mode), 0o600)
        self.assertEqual(self.settings.read_bytes(), read.raw)

    def test_an_inherited_acl_is_not_put_on_the_settings(self):
        # user::rwx, user:65534:rwx, group::r-x, mask::rwx, other::---
        entries = ((1, 7, -1), (2, 7, 65534), (4, 5, -1), (16, 7, -1), (32, 0, -1))
        acl = struct.pack("<I", 2) + b"".join(
            struct.pack("<HHI", tag, perm, who & 0xFFFFFFFF) for tag, perm, who in entries
        )
        self.settings.chmod(0o640)
        try:
            os.setxattr(self.settings.parent, "system.posix_acl_default", acl)
        except OSError as error:
            self.skipTest(f"no ACLs here: {error}")
        original = self.settings.read_bytes()
        record = self.applied_record()
        self.assertEqual(os.listxattr(self.settings), [])
        self.assertEqual(stat.S_IMODE(self.settings.stat().st_mode), 0o640)
        done = self.run_tool("--rollback", record)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.settings.read_bytes(), original)

    def test_a_copy_with_other_metadata_is_not_published(self):
        read = tool.read_regular(self.settings)
        write_new = tool.write_new
        self.addCleanup(setattr, tool, "write_new", write_new)

        def looser(directory, prefix, raw, mode, group):
            return write_new(directory, prefix, raw, 0o666, group)

        tool.write_new = looser
        with self.assertRaises(tool.Refused):
            tool.replace_checked(self.settings, b"{}", read)
        self.assertEqual(tool.read_regular(self.settings), read)
        self.assertEqual(os.listdir(self.settings.parent), [self.settings.name])

    def test_a_hard_linked_file_is_refused(self):
        os.link(self.settings, self.checkout / "other-name")
        done = self.apply(self.preview())
        self.assertEqual(done.returncode, 1)
        self.assertIn("hard links", done.stderr)

    def test_the_printed_undo_command_runs_as_printed(self):
        self.home = self.home / "with space"
        self.home.mkdir()
        original = self.settings.read_bytes()
        done = self.apply(self.preview())
        undo = re.search(r"^undo: +(.+)$", done.stdout, re.M).group(1)
        subprocess.run(["sh", "-c", undo], env=self.env(), check=True, capture_output=True)
        self.assertEqual(self.settings.read_bytes(), original)

    def test_a_record_in_an_enclosing_worktree_is_hidden_from_git(self):
        service = self.checkout / "service"
        (service / ".claude").mkdir(parents=True)
        self.settings = self.settings.rename(service / ".claude/settings.local.json")
        self.extra = {"XDG_STATE_HOME": str(self.checkout / "state")}
        whole, self.checkout = self.checkout, service
        record = Path(self.applied_record())
        self.checkout = whole
        self.assertIn(whole, record.parents)
        self.assertNotIn(str(record.relative_to(whole)), self.git_sees())
        self.assertFalse([name for name in self.git_sees() if "edit-" in name])

    def test_every_copy_is_written_after_its_ignore_rule_is_durable(self):
        synced = set()
        fsync, write_new = tool.os.fsync, tool.write_new

        def recording_fsync(fd):
            fsync(fd)
            info = os.fstat(fd)
            synced.add((info.st_ino, info.st_size if stat.S_ISREG(info.st_mode) else None))

        def checked(directory, *args):
            for path in (directory / ".gitignore", directory, directory.parent):
                info = path.stat()
                size = info.st_size if path.is_file() else None
                self.assertIn((info.st_ino, size), synced, path)
            return write_new(directory, *args)

        self.addCleanup(setattr, tool.os, "fsync", fsync)
        self.addCleanup(setattr, tool, "write_new", write_new)
        before = os.environ.get("XDG_STATE_HOME")
        self.addCleanup(
            lambda: (
                os.environ.pop("XDG_STATE_HOME")
                if before is None
                else os.environ.update(XDG_STATE_HOME=before)
            )
        )
        os.environ["XDG_STATE_HOME"] = str(self.home / "state")
        sha = self.preview()
        tool.os.fsync, tool.write_new = recording_fsync, checked
        tool.apply(self.settings, COMMAND, sha)

    def test_rollback_tells_true_from_one(self):
        self.write({"hooks": {"Stop": [{"hooks": [dict(TARGET, **{"async": 1}), TARGET]}]}})
        record = self.applied_record()
        self.write(dict(self.read(), later=1))
        self.assertEqual(self.run_tool("--rollback", record).returncode, 0)
        flags = [h["async"] for h in self.read()["hooks"]["Stop"][0]["hooks"]]
        self.assertEqual([type(flag) for flag in flags], [int, bool])

    def test_a_damaged_record_is_refused(self):
        record = Path(self.applied_record())
        before = self.settings.read_bytes()
        sound = json.loads(record.read_text())
        for change in (
            {"original": "not JSON"},
            {"original": "{}"},
            {"command": "other"},
            {"command": 3},
            {"after_sha256": "0" * 64},
            {"settings": "/etc/passwd"},
        ):
            with self.subTest(change=change):
                record.write_text(json.dumps(dict(sound, **change)))
                self.assertEqual(self.run_tool("--rollback", str(record)).returncode, 1)
                self.assertEqual(self.settings.read_bytes(), before)

    def test_unencodable_text_is_refused_untouched(self):
        raw = self.settings.read_bytes().replace(b'"caf\xc3\xa9"', b'"\\ud800"')
        self.settings.write_bytes(raw)
        done = self.apply(tool.digest(raw))
        self.assertEqual(done.returncode, 1)
        self.assertNotIn("Traceback", done.stderr)
        self.assertEqual(self.settings.read_bytes(), raw)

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
            b'{"a": 1e400}',
            b'{"a": -0}',
            b'{"a": 1e-99999999999999999999}',
            b'{"a": 0.10000000000000000001}',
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

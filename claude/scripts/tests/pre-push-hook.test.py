#!/usr/bin/env python3
"""Exercise githooks/pre-push with local Git and a stubbed scanner."""

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
ZERO = "0" * 40


class PrePushHookTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.hook = ROOT / "githooks/pre-push"
        self.calls = self.root / "calls"
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:/usr/bin:/bin",
            CALLS=str(self.calls),
        )
        for key in list(self.env):
            if key.startswith(("BASH_FUNC_", "GIT_")) or key == "GITLEAKS_SKIP":
                del self.env[key]
        self.command("git", ["init", "-qb", "main"])
        self.command("git", ["config", "user.email", "test@example.test"])
        self.command("git", ["config", "user.name", "test"])
        (self.repo / "code.txt").write_text("base\n")
        self.command("git", ["add", "code.txt"])
        self.command("git", ["commit", "-qm", "base"])
        self.base = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.command("git", ["switch", "-qc", "feature"])
        (self.repo / "code.txt").write_text("changed\n")
        self.command("git", ["commit", "-qam", "change"])
        self.head = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.write(
            self.bin / "gitleaks",
            """#!/bin/bash
printf 'scan\\n' >> "$CALLS"
exit "${SCAN_RC:-0}"
""",
        )

    def write(self, path, content):
        path.write_text(content)
        path.chmod(0o755)

    def command(self, exe, args, stdin=None):
        return subprocess.run(
            [exe, *args],
            cwd=self.repo,
            env=self.env,
            input=stdin,
            text=True,
            capture_output=True,
            timeout=15,
        )

    def events(self):
        return self.calls.read_text().splitlines() if self.calls.exists() else []

    def ref(self, sha=None, name="feature"):
        return f"refs/heads/{name} {sha or self.head} refs/heads/{name} {self.base}\n"

    def run_hook(self, refs=None):
        return self.command("bash", [str(self.hook)], self.ref() if refs is None else refs)

    def test_annotated_tag_must_lead_to_a_commit(self):
        self.command("git", ["tag", "-a", "release", "-m", "release", self.head])
        good = self.command("git", ["rev-parse", "refs/tags/release"]).stdout.strip()
        result = self.run_hook(f"refs/tags/release {good} refs/tags/release {ZERO}\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.events(), ["scan"])
        blob = self.command("git", ["rev-parse", "HEAD:code.txt"]).stdout.strip()
        self.command("git", ["tag", "-a", "blob", "-m", "non-commit", blob])
        tag = self.command("git", ["rev-parse", "refs/tags/blob"]).stdout.strip()
        refs = f"refs/tags/blob {tag} refs/tags/blob {ZERO}\n"
        self.assertNotEqual(self.run_hook(refs).returncode, 0)
        # A local replacement cannot stand in for the object Git would send.
        replaced = self.command("git", ["replace", tag, good])
        self.assertEqual(replaced.returncode, 0, replaced.stderr)
        self.assertNotEqual(self.run_hook(refs).returncode, 0)
        self.assertEqual(self.events(), ["scan"])

    def test_hook_scans_each_outgoing_ref(self):
        result = self.run_hook(self.ref() + self.ref(self.base, "other"))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.events(), ["scan", "scan"])

    def test_skipped_or_missing_scanner_does_not_block(self):
        self.env["GITLEAKS_SKIP"] = "1"
        self.assertEqual(self.run_hook().returncode, 0)
        del self.env["GITLEAKS_SKIP"]
        (self.bin / "gitleaks").unlink()
        result = self.run_hook()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("gitleaks not found", result.stderr)
        self.assertEqual(self.events(), [])

    def test_deletion_is_not_scanned(self):
        self.assertEqual(self.run_hook(self.ref(ZERO)).returncode, 0)
        self.assertEqual(self.events(), [])

    def test_scanner_failure_still_blocks(self):
        self.env["SCAN_RC"] = "1"
        self.assertNotEqual(self.run_hook().returncode, 0)


if __name__ == "__main__":
    unittest.main()

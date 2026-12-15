"""Exercise git-hygiene and the scheduled wrapper without live services."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SHELL = sys.argv.pop(1)
BASH3 = subprocess.check_output([SHELL, "-c", 'echo "${BASH_VERSINFO[0]}"']).strip() == b"3"
ROOT = Path(__file__).resolve().parents[3]


def snapshot(root):
    return {
        p.relative_to(root): os.readlink(p) if p.is_symlink() else p.read_bytes()
        for p in root.rglob("*")
        if p.is_symlink() or p.is_file()
    }


class Containment(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="branch pause ")
        self.addCleanup(temp.cleanup)
        self.home = home = Path(temp.name).resolve()
        self.scan = home / "dev"
        self.repo = repo = self.scan / "sample"
        self.scan.mkdir()
        self.log = home / ".local/state/hygiene"
        self.log.mkdir(parents=True)
        self.report = self.log / "last-prune.tsv"
        self.report.write_bytes(b"earlier recovery\n")
        (self.log / "deletions.tsv").write_bytes(b"previous run\n")
        self.env = dict(
            HOME=str(home),
            PATH=f"{home}:{Path(SHELL).parent}:/usr/bin:/bin",
            GIT_CEILING_DIRECTORIES=str(home),
            GIT_ALLOW_PROTOCOL="file",
            GIT_TEMPLATE_DIR="",
            TMPDIR=str(home),
            HYGIENE_REPORT=str(self.report),
            HYGIENE_MIN_AGE_HOURS="0",
            HYGIENE_SCRIPT_DIR=str(home),
            GIT_AUTHOR_NAME="Test",
            GIT_AUTHOR_EMAIL="test@example.org",
            GIT_COMMITTER_NAME="Test",
            GIT_COMMITTER_EMAIL="test@example.org",
        )
        for tool in ("gh", "curl"):
            self.tool(tool, 'touch "$HOME/contact"; exit 1')
        self.tool("gh-bootstrap.sh", 'echo "sample — 1 drift: merge policy"')
        shutil.copy2(ROOT / "git-hygiene.sh", home / "git-hygiene.sh")
        origin = home / "origin"
        self.git("init", "-q", "-b", "main", origin, cwd=home)
        self.git("commit", "-qm", "root", "--allow-empty", cwd=origin)
        self.git("clone", "-q", origin, repo, cwd=home)
        self.tip = self.git("rev-parse", "HEAD").strip()
        for branch in ("merged", "gone", "recent", "nested/topic", "main-copy"):
            self.git("branch", branch)
        self.git("push", "-qu", "origin", "gone")
        self.git("branch", "-D", "gone", cwd=origin)
        self.git("worktree", "add", "-q", "-b", "busy", self.scan / "linked")
        self.git("checkout", "-qb", "unique")
        self.git("commit", "-qm", "local", "--allow-empty")
        self.git("checkout", "-q", "main")
        self.assertTrue((repo / ".git/logs/refs/heads/merged").is_file())
        self.assertTrue((repo / ".git/refs/remotes/origin/gone").is_file())

    def tool(self, name, body):
        file = self.home / name
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o700)

    def git(self, *args, cwd=None):
        return subprocess.check_output(
            ["git", *args], cwd=cwd or self.repo, env=self.env, text=True
        )

    def invoke(self, *args, cron=False, **env):
        script = ROOT / ("claude/scripts/hygiene-cron.sh" if cron else "git-hygiene.sh")
        before = snapshot(self.scan)
        recovery = {p: p.read_bytes() for p in self.log.glob("*.tsv")}
        proc = subprocess.run(
            [SHELL, script, *args],
            input="y\ny\n",
            cwd=self.home,
            env={**self.env, **env},
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(before, snapshot(self.scan))
        self.assertEqual(recovery, {p: p.read_bytes() for p in self.log.glob("*.tsv")})
        self.assertFalse((self.home / "contact").exists())
        return proc

    def test_manual(self):
        unique = self.git("rev-parse", "unique").strip()
        self.assertNotEqual(unique, self.tip)
        self.git("pack-refs", "--all")
        for mode in ("audit", "clean", "prune"):
            for options in ([], ["--yes"], ["--dry-run"], ["--yes", "--dry-run"]):
                with self.subTest(mode=mode, options=options):
                    p = self.invoke(
                        mode, self.scan, *options, *(["--gh"] if mode == "prune" else [])
                    )
                    live = mode != "audit" and "--dry-run" not in options
                    self.assertEqual(p.returncode, 2 if live else 0, p.stderr)
                    self.assertIn("deletion paused", p.stdout)
                    if live:
                        self.assertIn("audit", p.stderr)
                        continue
                    self.assertIn(self.tip, p.stdout)
                    for name in ("merged", "busy", "unique", "gone", "nested/topic"):
                        oid = unique if name == "unique" else self.tip
                        record = f"  {oid} 'refs/heads/{name}'"
                        self.assertEqual(p.stdout.splitlines().count(record), 2, p.stdout)
                    self.assertNotRegex(p.stdout, "would delete|eligible|deleted |safely dead")

    def test_incomplete_history_and_redirects(self):
        (self.repo / ".git/shallow").write_text(self.tip + "\n")
        (self.repo / ".git/info").mkdir(exist_ok=True)
        (self.repo / ".git/info/grafts").write_text(self.tip + "\n")
        self.git("config", "fetch.bundleURI", (self.home / "unavailable").as_uri())
        self.git("symbolic-ref", "refs/remotes/origin/main", "refs/heads/merged")
        self.git("symbolic-ref", "refs/heads/reverse", "refs/remotes/origin/main")
        (self.repo / "dirty").touch()
        p = self.invoke("clean", self.scan, "--yes")
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("deletion paused", p.stdout)

    def test_mixed_repositories(self):
        broken = self.scan / "bad"
        broken.mkdir()
        (broken / ".git").write_text("gitdir: missing")
        trace = self.home / "trace"
        p = self.invoke("prune", "--dry-run", GIT_TRACE=str(trace))
        self.assertNotEqual(p.returncode, 0)
        self.assertIn("unavailable", p.stderr)
        self.assertIn(self.tip, p.stdout)
        self.assertFalse(trace.exists())

    def test_no_contact_or_checkout_inspection_during_refusal(self):
        self.tool("git", 'touch "$HOME/contact"; exit 9')
        for mode in ("clean", "prune"):
            self.assertEqual(self.invoke(mode, "--yes").returncode, 2)

    def test_errors(self):
        for args in (
            ["audit", "clean"],
            ["audit", ""],
            ["", self.scan],
            ["clean", "--gh"],
            ["prune", "--bad"],
            [self.scan, self.scan],
            [self.home / "missing"],
        ):
            self.assertNotEqual(self.invoke(*args).returncode, 0)
        for key in (
            "GIT_DIR",
            "GIT_WORK_TREE",
            "GIT_INDEX_FILE",
            "GIT_CONFIG_COUNT",
            "GIT_SHALLOW_FILE",
        ):
            p = self.invoke("audit", **{key: "private-value"})
            self.assertNotEqual(p.returncode, 0)
            self.assertIn(key, p.stderr)
            self.assertNotIn("private-value", p.stderr)
        for failure in ("echo partial; exit 9", "echo warning >&2; exit 0"):
            self.tool("git", failure)
            p = self.invoke("audit")
            self.assertNotEqual(p.returncode, 0)
            self.assertNotIn("partial", p.stdout)

    @unittest.skipIf(BASH3, "systemd runner uses Bash mapfile")
    def test_timer(self):
        for value in ("0", "1"):
            p = self.invoke(cron=True, HYGIENE_DELETE=value, HYGIENE_GH_CHECK="1")
            self.assertEqual(p.returncode, 0, p.stderr)
            self.assertIn("deletion paused", (self.log / "cron.log").read_text())
            self.assertIn(self.tip, (self.log / "cron.log").read_text())
            self.assertIn("sample", (self.log / "status.json").read_text())
        self.tool("git", "exit 9")
        self.assertNotEqual(self.invoke(cron=True).returncode, 0)
        self.assertIn("inventory failed", (self.log / "cron.log").read_text())


if __name__ == "__main__":
    unittest.main()

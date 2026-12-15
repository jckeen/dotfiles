"""Exercise git-hygiene and the scheduled wrapper without live services."""

from datetime import datetime
from itertools import product
import json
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
        # Exercise literal shell metacharacters and, where supported, raw path bytes.
        prefix = "branch pause ' [x] $(x) "
        if sys.platform.startswith("linux"):
            prefix += os.fsdecode(b"\xff")
        # HOME is a single PATH entry for fake tools. A separator in
        # TMPDIR (or its symlink target) would change command lookup.
        base = Path(tempfile.gettempdir()).resolve()
        if os.pathsep in str(base):
            base = Path("/tmp").resolve()
        self.assertNotIn(os.pathsep, str(base))
        self.assertNotIn(os.pathsep, str(Path(SHELL).parent))
        temp = tempfile.TemporaryDirectory(prefix=prefix, dir=base)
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
        file.write_text("#!/bin/sh\n" + body + "\n", encoding="utf-8")
        file.chmod(0o700)

    def git(self, *args, cwd=None):
        return subprocess.check_output(
            ["git", *args], cwd=cwd or self.repo, env=self.env, text=True, errors="surrogateescape"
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
            errors="surrogateescape",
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

    def test_local_includes_without_global_config(self):
        self.git("config", "--local", "include.path", "~/optional")
        for path in (self.home / ".gitconfig", self.home / ".config/git/config"):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"invalid global config\n")
        optional = self.home / "optional"
        for contents in (None, b"[test]\nvalue = local\n", b"invalid local config\n"):
            with self.subTest(contents=contents):
                if contents is not None:
                    optional.write_bytes(contents)
                result = self.invoke("audit")
                if contents == b"invalid local config\n":
                    self.assertEqual(result.returncode, 1)
                    self.assertIn("inventory unavailable", result.stderr)
                else:
                    self.assertEqual(result.returncode, 0, result.stderr)
                    self.assertIn(self.tip, result.stdout)

    def test_log_initialization_stops_timer(self):
        self.tool("gh-bootstrap.sh", 'touch "$HOME/contact"')
        self.tool("git-hygiene.sh", 'touch "$HOME/contact"; echo leaked')
        log = self.log / "cron.log"
        for failure in ("open", "write", "mkdir"):
            with self.subTest(failure=failure):
                if failure == "open":
                    log.mkdir()
                elif failure == "write":
                    if not Path("/dev/full").exists():
                        continue
                    log.symlink_to("/dev/full")
                else:
                    self.tool("mkdir", "exit 9")
                try:
                    result = self.invoke(cron=True)
                    self.assertNotEqual(result.returncode, 0)
                    self.assertEqual(result.stdout, "")
                    self.assertFalse((self.log / "status.json").exists())
                finally:
                    if log.is_dir():
                        log.rmdir()
                    else:
                        log.unlink(missing_ok=True)

    def test_retired_settings(self):
        for mode in ("audit", "clean", "prune"):
            for flags in ([], ["--dry-run"]):
                with self.subTest(mode=mode, flags=flags):
                    p = self.invoke(mode, *flags, HYGIENE_MIN_AGE_HOURS="unused")
                    live = mode != "audit" and not flags
                    self.assertEqual(p.returncode, 2 if live else 0, p.stderr)
                    if not live:
                        self.assertIn(self.tip, p.stdout)

    def test_output_failure_stops_scan(self):
        # Redirect only after the shell banner. The first observation fits
        # in Python's usual buffer, so waiting for interpreter exit is too late.
        visits = self.home / "visits"
        self.tool("git", f'pwd >> "${{HOME:?}}/visits"; echo "{self.tip}\trefs/heads/a"')
        for sink in ("pipe", "full"):
            if sink == "full" and not Path("/dev/full").exists():
                continue
            with self.subTest(sink=sink):
                visits.write_text("")
                self.tool(
                    "python3",
                    """exec "$INTERPRETER" -IBS -c '
import os, sys
if os.environ["SINK"] == "pipe":
    reader, fd = os.pipe()
    os.close(reader)
else:
    fd = os.open("/dev/full", os.O_WRONLY)
os.dup2(fd, 1)
os.execv(sys.executable, [sys.executable, *sys.argv[1:]])
' "$@"
""",
                )
                p = self.invoke("audit", INTERPRETER=sys.executable, SINK=sink)
                self.assertEqual(p.returncode, 74, p.stderr)
                self.assertNotIn("inventory unavailable", p.stderr)
                self.assertNotIn("Traceback", p.stderr)
                self.assertIn("output", p.stderr)
                self.assertEqual(visits.read_bytes(), os.fsencode(self.scan / "linked") + b"\n")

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

    @unittest.skipUnless(Path("/dev/full").exists(), "requires /dev/full")
    def test_banner_failure(self):
        self.tool("git", 'touch "$HOME/contact"; exit 9')
        with open("/dev/full", "wb") as sink:
            p = subprocess.run(
                [SHELL, self.home / "git-hygiene.sh", "audit"],
                cwd=self.home,
                env=self.env,
                stdout=sink,
                stderr=subprocess.PIPE,
                timeout=15,
            )
        self.assertEqual(p.returncode, 74)
        self.assertFalse((self.home / "contact").exists())

    @unittest.skipIf(BASH3, "systemd runner uses Bash mapfile")
    def test_timer_transient_output_failure(self):
        # Limit only audit output. The timer can still write to its own log.
        helper = self.home / "claude/scripts/worktree-lifecycle.py"
        helper.parent.mkdir(parents=True)
        helper.write_text('print("{}")\n')
        (self.home / "git-hygiene.sh").rename(self.home / "audit")
        self.tool("git-hygiene.sh", 'export LIMIT_AUDIT=yes\nexec "$HOME/audit" "$@"')
        self.tool(
            "python3",
            """if [ -z "$LIMIT_AUDIT" ]; then exec "$REAL" "$@"; fi
exec "$REAL" -IBS -c '
import os, resource, signal, sys
signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
limit = os.fstat(1).st_size + int(os.environ["SPACE"])
resource.setrlimit(resource.RLIMIT_FSIZE, (limit, limit))
os.execv(sys.executable, [sys.executable, *sys.argv[1:]])
' "$@"
""",
        )
        # A single broken repository makes the short diagnostic the last
        # write. A subsequent failed write must not mask a missed short one.
        broken = self.home / "broken"
        (broken / "sample").mkdir(parents=True)
        (broken / "sample/.git").write_bytes(b"gitdir: missing")
        expiry = self.log / "retired-worktrees.json"
        for stream, space in product(("stdout", "stderr"), ("0", "5")):
            with self.subTest(stream=stream, space=space):
                root = broken if stream == "stderr" else self.scan
                expiry.write_bytes(b"previous")
                result = self.invoke(
                    cron=True, REAL=sys.executable, SPACE=space, HYGIENE_DEV_DIR=str(root)
                )
                self.assertEqual(expiry.read_bytes(), b"previous")
                self.assertEqual(result.returncode, 74)
                self.assertEqual(json.loads((self.log / "worktrees.json").read_bytes()), {})

    def check_status(self, root, names):
        status = json.loads((self.log / "status.json").read_bytes().decode("utf-8"))
        datetime.strptime(status["checked_at"], "%Y-%m-%dT%H:%M:%SZ")
        self.assertEqual(status["dev_dir"], os.fsencode(root).decode("utf-8", "replace"))
        self.assertEqual(status["drift_count"], len(names))
        self.assertEqual(status["drifted_repos"], names)

    @unittest.skipIf(BASH3, "systemd runner uses Bash mapfile")
    def test_timer_json(self):
        root = self.home / 'quote" slash\\test\nline\ttab'
        root.mkdir()
        self.tool("gh-bootstrap.sh", """printf '%s — 1 drift: policy\\n' "$NAME" """)
        raw = b'sample"\\test\t\xff'
        p = self.invoke(cron=True, HYGIENE_DEV_DIR=str(root), NAME=os.fsdecode(raw))
        self.assertEqual(p.returncode, 0, p.stderr)
        self.check_status(root, [raw.decode("utf-8", "replace")])
        self.tool("gh-bootstrap.sh", "echo clean")
        self.tool("date", "exit 9")
        self.assertEqual(self.invoke(cron=True).returncode, 0)
        self.check_status(self.scan, [])

    @unittest.skipIf(BASH3, "systemd runner uses Bash mapfile")
    def test_status_failure(self):
        status = self.log / "status.json"
        status.write_bytes(b"previous")
        for command in ("echo partial; exit 9", "exit 0"):
            self.tool("python3", command)
            self.assertEqual(self.invoke(cron=True).returncode, 74)
            self.assertEqual(status.read_bytes(), b"previous")
        (self.home / "python3").unlink()
        status.unlink()
        status.mkdir()
        self.assertEqual(self.invoke(cron=True).returncode, 74)
        status.rmdir()
        if Path("/dev/full").exists():
            status.symlink_to("/dev/full")
            self.assertEqual(self.invoke(cron=True).returncode, 74)

    @unittest.skipIf(BASH3, "systemd runner uses Bash mapfile")
    def test_timer(self):
        helper = self.home / "claude/scripts/worktree-lifecycle.py"
        helper.parent.mkdir(parents=True)
        archive = self.log / "worktree-archive"
        archive.mkdir()
        recovery = archive / "recovery.json"
        recovery.write_text("previous recovery")
        helper.write_text("""
import json, os, sys
from pathlib import Path

home = Path.home()
root = home / "dev"
archive = home / ".local/state/hygiene/worktree-archive"
args = sys.argv[1:]
if args == ["inventory", "--root", str(root)]:
    folder = root
elif args == ["expire", "--root", str(root), "--archive-dir", str(archive),
              "--older-than", "30d", "--trust-process-manager"]:
    folder = archive
else:
    (home / "contact").touch()
    sys.exit(2)
print(json.dumps({"run": os.environ["RUN"], "entries": sorted(p.name for p in folder.iterdir())}))
if args[0] == os.environ["FAIL_REPORT"]:
    (home / "failed-report").write_text(os.environ["RUN"])
    sys.exit(1)
""")
        reports = {
            "inventory": (self.log / "worktrees.json", ["linked", "sample"]),
            "expire": (self.log / "retired-worktrees.json", ["recovery.json"]),
        }
        for branch_error in (False, True):
            if branch_error:
                self.tool("git", "exit 9")
            for deletion, failure in product(("0", "1"), ("", "inventory", "expire")):
                with self.subTest(branch_error=branch_error, deletion=deletion, failure=failure):
                    run = f"{branch_error}-{deletion}-{failure}"
                    for path, _ in reports.values():
                        path.write_text("previous")
                    log = self.log / "cron.log"
                    log.write_text("")
                    (self.log / "status.json").write_text("previous")
                    p = self.invoke(
                        cron=True,
                        HYGIENE_DELETE=deletion,
                        HYGIENE_GH_CHECK="1",
                        RUN=run,
                        FAIL_REPORT=failure,
                    )
                    self.assertEqual(p.returncode, int(branch_error), p.stderr)
                    messages = log.read_bytes()
                    self.assertIn(b"deletion paused", messages)
                    self.assertIn(
                        b"branch inventory failed" if branch_error else self.tip.encode(), messages
                    )
                    self.assertEqual(recovery.read_text(), "previous recovery")
                    self.check_status(self.scan, ["sample"])
                    for action, (path, entries) in reports.items():
                        if action == failure:
                            self.assertEqual((self.home / "failed-report").read_text(), run)
                            self.assertEqual(path.read_text(), "previous")
                            self.assertIn(b"previous snapshot retained", messages)
                        else:
                            self.assertEqual(
                                json.loads(path.read_text()), {"entries": entries, "run": run}
                            )
                        self.assertFalse(Path(str(path) + ".tmp").exists())


if __name__ == "__main__":
    unittest.main()

"""Exercise git-hygiene and the scheduled wrapper without live services."""

from datetime import datetime, timezone
import hashlib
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
timer = unittest.skipUnless(
    sys.platform.startswith("linux") and not BASH3, "Linux timer requires Bash 4 or later"
)
ROOT = Path(__file__).resolve().parents[3]


CLEAN = dict(
    delete_branch_on_merge=True,
    allow_auto_merge=True,
    allow_update_branch=True,
    allow_squash_merge=True,
    allow_merge_commit=False,
    allow_rebase_merge=False,
    squash_merge_commit_title="PR_TITLE",
    squash_merge_commit_message="PR_BODY",
)


def response(name="sample", **changes):
    return json.dumps({**CLEAN, "full_name": f"org/{name}", **changes}).encode()


def records(*rows):
    n = str(len(rows)).encode()
    fields = [b"gh-bootstrap", b"1", n]
    for state, name, count in rows:
        fields.extend((state, name, str(count).encode()))
    fields.extend((b"end", n))
    for key in (b"clean", b"drift", b"skipped", b"error"):
        fields.append(str(sum(state == key for state, _, _ in rows)).encode())
    return b"\0".join(fields) + b"\0"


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
        self.cron = ROOT / "claude/scripts/hygiene-cron.sh"
        self.record_args = ["--check", "--all", self.scan, "--records"]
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
        self.fake_records(records((b"drift", b"sample", 1)))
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

    def recovery_files(self):
        return {
            p: os.readlink(p) if p.is_symlink() else p.read_bytes() for p in self.log.glob("*.tsv")
        }

    def invoke(self, *args, cron=False, **env):
        script = self.cron if cron else ROOT / "git-hygiene.sh"
        before = snapshot(self.scan)
        recovery = self.recovery_files()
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
        self.assertEqual(recovery, self.recovery_files())
        self.assertFalse((self.home / "contact").exists())
        return proc

    def test_launcher_uses_physical_siblings(self):
        physical = self.home / "suites\n"
        physical.mkdir()
        script = Path(__file__).with_name("git-hygiene-prune.test.sh")
        shutil.copy(script, physical)
        link = self.home / "launcher"
        link.symlink_to(Path(physical.name) / script.name)
        (physical / "hygiene-containment.py").write_text("import sys; print(sys.argv[1])")
        (physical / "hygiene-supervisor.test.py").write_text("print('supervisor')")
        expected = [SHELL] + (["supervisor"] if sys.platform.startswith("linux") else [])
        (self.home / "relative").symlink_to(physical, target_is_directory=True)
        for entry in (link.name, f"relative/{script.name}", f"{physical.name}/{script.name}"):
            with self.subTest(entry=entry):
                output = subprocess.check_output(
                    [SHELL, entry], cwd=self.home, env=dict(self.env, CDPATH="."), text=True
                )
                self.assertEqual(output.splitlines(), expected)

    def test_live_refusal_precedes_inventory_checks(self):
        self.tool("git", 'touch "$HOME/contact"; exit 9')
        for mode in ("clean", "prune"):
            for root, env in (
                (self.scan, {"GIT_DIR": str(self.home / "absent")}),
                (self.home / "missing", {}),
            ):
                with self.subTest(mode=mode, root=root):
                    live = self.invoke(mode, root, "--yes", **env)
                    self.assertEqual(live.returncode, 2)
                    self.assertIn("deletion paused", live.stdout)
                    self.assertEqual(self.invoke(mode, root, "--dry-run", **env).returncode, 1)
        self.assertEqual(self.invoke("clean", "--gh").returncode, 1)

    def test_default_root_requires_home(self):
        self.tool("mkdir", 'touch "$TMPDIR/contact"; exit 1')
        del self.env["HOME"]
        for env in ({}, {"HOME": ""}):
            self.env.update(env)
            self.assertIn("HOME", self.invoke("audit").stderr)
            if sys.platform == "linux" and not BASH3:
                self.assertEqual(self.invoke(cron=True).returncode, 74)
            self.assertEqual(self.invoke("clean").returncode, 2)

    def test_closed_diagnostics(self):
        cmd = [SHELL, "-c", 'exec "$@" 2>&-', "test", SHELL, ROOT / "git-hygiene.sh"]
        self.env["PATH"] = str(self.home)  # Includes no Python for the normal audit.
        self.assertEqual(self.invoke("audit").returncode, 127)
        for args in (["clean"], ["audit", "prune"], ["audit", self.home / "missing"], ["audit"]):
            result = subprocess.run([*cmd, *args], env=self.env, capture_output=True, timeout=5)
            self.assertEqual(result.returncode, 74)
        (self.home / "python3").touch()
        denied = subprocess.run([*cmd, "audit"], env=self.env, capture_output=True, timeout=5)
        self.assertEqual(denied.returncode, 74)

    def test_decimal_settings_counts(self):
        (self.home / "jq").symlink_to(shutil.which("jq"))
        status = self.log / "status.json"
        now = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        data = dict(checked_at=now, drifted_repos=["org/one"], skipped_repos=["org/two"])
        for count in ("1.0", "10e-1"):
            raw = json.dumps(data)[:-1] + f', "drift_count":{count}, "skipped_count":{count}}}'
            status.write_text(raw)
            with self.subTest(count=count):
                self.assertEqual(self.read_summary("C"), b"drifted: 1\nskipped: 1\n")
                self.assertEqual(self.read_summary("C", "--json"), raw.encode())
            for mode in ("--text", "--cli", "--reminder"):
                with self.subTest(count=count, mode=mode):
                    summary = self.read_summary("C", mode)
                    self.assertIn(b"1 repo(s) drifted", summary)
                    self.assertIn(b"org/one", summary)
        status.write_text(json.dumps(dict(data, drift_count=1.5, skipped_count=1)))
        self.assertEqual(self.read_summary("C"), b"settings unavailable\n")

        data.update(drifted_repos=[f"org/repo{i}" for i in range(8000)], drift_count=8000)
        status.write_text(json.dumps(dict(data, skipped_count=1)))
        limit = 'ulimit -f 0 && exec "$@"'
        launch = [SHELL, "-c", limit, "test", SHELL, ROOT / "hygiene-status.sh"]
        summary = subprocess.check_output([*launch, "--status"], env=self.env)
        self.assertEqual(summary, b"drifted: 8000\nskipped: 1\n")
        self.assertIn(b"org/repo7999", self.read_summary("C", "--text"))

    def test_manual(self):
        unique = self.git("rev-parse", "unique").strip()
        self.assertNotEqual(unique, self.tip)
        self.git("tag", "origin/main", "unique")
        self.git("tag", "unique", "main")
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

    @timer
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
        self.tool("git", f'cd "$2" && pwd >> "$HOME/visits"; echo "{self.tip}\trefs/heads/a"')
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
        invalid = [("audit", "clean"), ("audit", ""), ("", self.scan), ("clean", "--gh")]
        for args in invalid + [
            ("prune", "--bad"),
            (self.scan, self.scan),
            (self.home / "missing",),
        ]:
            self.assertNotEqual(self.invoke(*args).returncode, 0)
        for key in "GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT GIT_SHALLOW_FILE".split():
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

    @timer
    def test_timer_transient_output_failure(self):
        # Limit only audit output. The timer can still write to its own log.
        self.worktree_helper()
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
                (self.log / "worktrees.json").write_bytes(b"previous")
                result = self.invoke(
                    cron=True, REAL=sys.executable, SPACE=space, HYGIENE_DEV_DIR=str(root)
                )
                self.assertEqual(expiry.read_bytes(), b"previous")
                self.assertEqual(result.returncode, 74)
                inventory = (self.log / "worktrees.json").read_bytes()
                if stream == "stderr":
                    self.assertEqual(inventory, b"previous")  # Discovery also failed.
                else:
                    self.assertIn("worktrees", json.loads(inventory))

    def fake_records(self, data, code=0):
        (self.home / "records").write_bytes(data)
        self.tool(
            "gh-bootstrap.sh",
            """if [ "$#" != 4 ] || [ "$1" != --check ] || [ "$2" != --all ] ||
   [ "$3" != "${HYGIENE_DEV_DIR:-$HOME/dev}" ] || [ "$4" != --records ]; then
    touch "$HOME/contact"; exit 2
fi
cat "$HOME/records"
"""
            + ("kill -TERM $$" if code is None else f"exit {code}"),
        )

    def bootstrap(self, *args, **env):
        proc = subprocess.run(
            [SHELL, self.home / "gh-bootstrap.sh", *args],
            cwd=self.home,
            env={**self.env, **env},
            capture_output=True,
            timeout=10,
        )
        self.assertFalse((self.home / "contact").exists(), proc)
        return proc

    def producer(self):
        shutil.copy2(ROOT / "gh-bootstrap.sh", self.home / "gh-bootstrap.sh")
        # Keep the real file-only branch inventory separate from origin lookups.
        (self.home / "local-git").symlink_to(shutil.which("git", path=self.env["PATH"]))
        self.tool(
            "git",
            r"""
case "$*" in
  "-C "*' --git-dir=.git '*" for-each-ref "*) exec "$HOME/local-git" "$@" ;;
esac
if [ "$1" = -C ]; then
    name=$(basename "$2")
    case "$name" in linked|sample) ;; *) touch "$HOME/contact"; exit 2 ;; esac
    shift 2
    if [ "$1" = --git-dir=.git ]; then shift; fi
    case "$GIT_CASE" in
        absent) [ "$*" = remote ] && exit 0; exit 2 ;;
        broken) [ "$*" = remote ] && exit 0; exit 9 ;;
    esac
    case "$*" in
        "remote get-url origin") printf 'git@github.com:org/%s.git\n' "$name"; exit 0 ;;
        "config --show-scope --null --get-all remote.origin.url") printf 'local\0git@github.com:org/%s.git\0' "$name"; exit 0 ;;
    esac
fi
touch "$HOME/contact"; exit 2
""",
        )
        self.tool(
            "gh",
            r"""
if [ "$1" = auth ] && [ "$2" = status ]; then
    if [ "$*" = "auth status --hostname github.com" ] || [ "$HUMAN" = yes ]; then
        exit "${AUTH:-0}"
    fi
fi
if [ "$1" = api ]; then
    printf '%s\n' "$2" >> "$HOME/queries"
    case "$2" in
        repos/org/linked|repos/org/sample)
            if [ "$GIT_CASE" = absent ]; then touch "$HOME/contact"; exit 2; fi
            file="$HOME/${2##*/}.json"
            if [ "$#" = 4 ] && [ "$3" = --hostname ] && [ "$4" = github.com ]; then
                cat "$file" || exit 2
            elif [ "$#" = 4 ] && [ "$3" = --jq ] && [ "$HUMAN" = yes ]; then
                jq -r "$4" "$file" || exit 2
            else
                touch "$HOME/contact"; exit 2
            fi
            if [ "$2" = repos/org/sample ]; then exit "${API:-0}"; fi
            exit 0 ;;
    esac
fi
touch "$HOME/contact"; exit 2
""",
        )
        (self.home / "jq").symlink_to(shutil.which("jq"))
        for name in ("linked", "sample"):
            (self.home / f"{name}.json").write_bytes(response(name))

    @unittest.skipIf(BASH3, "gh-bootstrap uses Bash associative arrays")
    def test_settings_use_selected_github_origins(self):
        self.producer()
        (self.home / "git").unlink()  # Real Git against the private checkout and its worktree.
        queries = self.home / "queries"
        self.git(
            "remote", "add", "origin", "git@github.com:org/linked.git", cwd=self.home / "origin"
        )
        for url in (
            "git@github.com:org/sample.git",
            "ssh://git@github.com/org/sample",
            "https://github.com/org/sample.git",
        ):
            with self.subTest(url=url):
                self.git("remote", "set-url", "origin", url)
                self.git("config", "--global", "trace2.perfTarget", self.report)
                args = self.record_args
                result = self.bootstrap(*args, GH_HOST="example.org", GIT_TRACE=str(self.report))
                (self.home / ".gitconfig").unlink()
                self.assertEqual(self.report.read_bytes(), b"earlier recovery\n")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, records(*[(b"clean", b"org/sample", 0)] * 2))
        for url in (
            "/srv/mirrors/org/sample.git",
            "https://example.org/org/sample.git",
            "https://github.com.example.org/org/sample.git",
            "https://github.com/org/sample?ref=test",
            "https://github.com/org/sub/sample.git",
            "https://github.com/org/../sample",
            "https://github.com/org/sample.git",
        ):
            with self.subTest(unsupported=url):
                self.git("remote", "set-url", "origin", url)
                if url == "https://github.com/org/sample.git":
                    self.git("config", "url.git@github.com:org/linked.git.insteadOf", url)
                queries.write_bytes(b"")
                result = self.bootstrap(*self.record_args)
                self.assertEqual(queries.read_bytes(), b"")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(
                    result.stdout, records((b"skipped", b"linked", 0), (b"skipped", b"sample", 0))
                )

    @unittest.skipIf(BASH3, "gh-bootstrap uses Bash associative arrays")
    def test_origin_without_fetch_url(self):
        self.producer()
        (self.home / "git").unlink()
        self.git("remote", "set-url", "origin", "https://github.com/org/sample.git")
        for name, value in (
            ("pushurl", "https://github.com/org/linked.git"),
            ("fetch", "+refs/heads/*:refs/remotes/origin/*"),
        ):
            repo = self.scan / name
            self.git("init", "-q", repo)
            self.git("config", "remote.origin." + name, value, cwd=repo)
        inherited = self.scan / "global"
        self.git("init", "-q", inherited)
        config = self.home / "global-only"
        self.git("config", "--file", config, "remote.origin.url", "git@github.com:org/linked")
        self.git("config", "--global", "includeIf.gitdir:**/global/.git.path", config)
        rewrite = "url.https://github.com/org/linked.git.insteadOf"
        self.git("config", rewrite, "origin", cwd=self.scan / "fetch")
        clean = (b"clean", b"org/sample", 0)
        result = self.bootstrap(*self.record_args)
        self.assertEqual(result.returncode, 0, result.stderr)
        fetch, inherited_row, push = ((b"skipped", n, 0) for n in b"fetch global pushurl".split())
        self.assertEqual(result.stdout, records(fetch, inherited_row, clean, push, clean))
        self.assertEqual((self.home / "queries").read_bytes(), b"repos/org/sample\n" * 2)
        self.tool(
            "git",
            r"""if [ "$2" = "$HOME/dev/pushurl" ]; then
    if [ "$5" = get-url ]; then exit 2; fi
    if [ "$BAD_LIST" = yes ] && [ "$#" = 4 ]; then printf '\norigin\n'; exit 0; fi
fi
exec "$HOME/local-git" "$@" """,
        )
        self.assertEqual(self.bootstrap(*self.record_args).stdout, result.stdout)
        bad = self.bootstrap(*self.record_args, BAD_LIST="yes")
        self.assertNotEqual(bad.returncode, 0)
        self.assertEqual(bad.stdout, b"")

    @timer
    def test_timer_rejects_git_overrides(self):
        self.producer()
        (self.home / "git").unlink()
        self.git("remote", "set-url", "origin", "https://github.com/org/sample.git")
        self.git(
            "remote", "add", "origin", "git@github.com:org/linked.git", cwd=self.home / "origin"
        )
        queries = self.home / "queries"
        status = self.log / "status.json"
        for override in (
            {"GIT_DIR": str(self.home / "origin/.git")},
            {"GIT_WORK_TREE": str(self.home / "origin")},
            {
                "GIT_CONFIG_COUNT": "1",
                "GIT_CONFIG_KEY_0": "remote.origin.url",
                "GIT_CONFIG_VALUE_0": "git@github.com:org/linked.git",
            },
        ):
            with self.subTest(override=override):
                queries.write_bytes(b"")
                status.write_bytes(b"previous")
                self.assertNotEqual(self.invoke(cron=True, **override).returncode, 0)
                self.assertEqual(queries.read_bytes(), b"")
                self.assertEqual(status.read_bytes(), b"previous")

    @unittest.skipIf(BASH3, "gh-bootstrap uses Bash associative arrays")
    @unittest.skipUnless(Path("/dev/full").exists(), "requires /dev/full")
    def test_producer_stops_on_output_failure(self):
        self.producer()
        queries = self.home / "queries"
        with open("/dev/full", "wb") as sink:
            for stream, expected in (("stdout", b""), ("stderr", b"repos/org/linked\n")):
                with self.subTest(stream=stream):
                    queries.write_bytes(b"")
                    dest = {"stdout": subprocess.PIPE, "stderr": subprocess.PIPE, stream: sink}
                    result = subprocess.run(
                        [SHELL, self.home / "gh-bootstrap.sh", *self.record_args],
                        cwd=self.home,
                        env=self.env,
                        timeout=10,
                        **dest,
                    )
                    self.assertEqual(result.returncode, 74)
                    self.assertEqual(queries.read_bytes(), expected)
                    self.assertFalse((self.home / "contact").exists())

    @unittest.skipIf(BASH3, "gh-bootstrap uses Bash associative arrays")
    def test_records_check_only(self):
        # GH is still the contact sentinel. Even authentication would fail this test.
        shutil.copy2(ROOT / "gh-bootstrap.sh", self.home / "gh-bootstrap.sh")
        for args in (["--all", self.scan, "--records"], ["--check", "--records"]):
            with self.subTest(args=args):
                (self.home / "contact").unlink(missing_ok=True)
                self.assertEqual(self.bootstrap(*args).returncode, 2)

    @unittest.skipIf(BASH3, "gh-bootstrap uses Bash associative arrays")
    def test_records(self):
        self.producer()
        (self.home / "linked.json").write_bytes(b'{"full_name":"ORG/Linked","id":1}')
        sample = self.home / "sample.json"
        flipped = {k: not v for k, v in CLEAN.items() if isinstance(v, bool)}
        for row, state, count in (
            (response(), b"clean", 0),
            (response(allow_auto_merge=False), b"drift", 1),
            (
                response(
                    **flipped,
                    squash_merge_commit_title="COMMIT_OR_PR_TITLE",
                    squash_merge_commit_message="COMMIT_MESSAGES",
                ),
                b"drift",
                8,
            ),
        ):
            with self.subTest(count=count):
                sample.write_bytes(row)
                result = self.bootstrap(*self.record_args)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(
                    result.stdout,
                    records((b"skipped", b"org/linked", 0), (state, b"org/sample", count)),
                )
        human = self.bootstrap(*self.record_args[:-1], HUMAN="yes")
        self.assertEqual(human.returncode, 0)
        self.assertIn(b"8 drift:", human.stdout)
        self.assertIn(b"skipped", human.stdout)
        self.assertNotIn(b"\0", human.stdout)
        self.assertEqual(self.bootstrap(*self.record_args, AUTH="1").returncode, 2)
        partial = self.bootstrap(*self.record_args, API="1")
        self.assertEqual(partial.returncode, 1)
        self.assertEqual(
            partial.stdout, records((b"skipped", b"org/linked", 0), (b"error", b"org/sample", 0))
        )
        absent = self.bootstrap(*self.record_args, GIT_CASE="absent")
        self.assertEqual((absent.returncode, absent.stdout), (0, records()))
        with self.subTest(fault="get-url error with empty remote list"):
            self.assertNotEqual(self.bootstrap(*self.record_args, GIT_CASE="broken").returncode, 0)
        self.assertNotEqual(
            self.bootstrap("--check", "--all", self.home / "missing", "--records").returncode, 0
        )
        for row in (
            b"",
            b"null",
            b"[]",
            b"{}",
            b'{"full_name":"org/sample","allow_auto_merge":true}',
            response()[:-1],
            response() * 2,
            response(squash_merge_commit_title="???"),
            response(full_name="org/other"),
            response(allow_auto_merge=None),
            response(allow_auto_merge=1),
            response(allow_auto_merge="true"),
            response(**{k: str(CLEAN[k]).lower() for k in flipped}),
            response().replace(b"true", b'true, "delete_branch_on_merge": true', 1),
            response().replace(b"PR_BODY", b"\xff"),
        ):
            with self.subTest(row=row):
                sample.write_bytes(row)
                self.assertEqual(self.bootstrap(*self.record_args).returncode, 1)

    @timer
    def test_timer_keeps_status_on_drift_failure(self):
        # #1015. Never turn a failed or partial scan into fresh clean settings.
        reports = self.report_fixtures()
        self.producer()
        (self.home / "linked.json").write_bytes(response("linked", allow_auto_merge=False))
        status = self.log / "status.json"
        for fault in ({"AUTH": "1"}, {"API": "1"}, {"GIT_CASE": "broken"}):
            with self.subTest(fault=fault):
                status.write_bytes(b"previous")
                for name in ("worktrees", "retired-worktrees"):
                    (self.log / f"{name}.json").write_bytes(b"previous")
                (self.log / "cron.log").write_bytes(b"")
                result = self.invoke(cron=True, **fault)
                self.assertEqual(result.returncode, 1)
                self.assertEqual(status.read_bytes(), b"previous")
                self.assertIn(self.tip.encode(), (self.log / "cron.log").read_bytes())
                for path, expected in reports.values():
                    self.assertEqual(json.loads(path.read_bytes()), expected)
        self.assertEqual(self.invoke(cron=True).returncode, 0)
        self.check_status(self.scan, ["org/linked"])

    @timer
    def test_incomplete_records(self):
        status = self.log / "status.json"
        status.write_bytes(b"previous")
        (self.home / "gh-bootstrap.sh").unlink()
        self.assertEqual(self.invoke(cron=True).returncode, 1)
        self.assertEqual(status.read_bytes(), b"previous")
        data = records((b"drift", b"one", 1), (b"clean", b"two", 0))
        for bad in (
            b"",
            b"one \xe2\x80\x94 1 drift: policy\n",
            data[:-1],
            data.split(b"clean")[0],
            data + b"extra",
            data.replace(b"one", b""),
            data.replace(b"clean", b"unknown"),
            records((b"clean", b"one", 1)),
            records((b"drift", b"one", 9)),
            records((b"drift", b"one", 0)),
            data.replace(b"gh-bootstrap", b"other"),
            data.replace(b"end", b"broken"),
            data.replace(b"\x001\x00", b"\x0001\x00", 1),
            data.replace(b"end\x002", b"end\x003"),
            records((b"error", b"one", 0)),
        ):
            with self.subTest(bad=bad):
                status.write_bytes(b"previous")
                self.fake_records(bad)
                self.assertEqual(self.invoke(cron=True).returncode, 1)
                self.assertEqual(status.read_bytes(), b"previous")
        for code in (1, 2, 74, 120, None):
            with self.subTest(code=code):
                self.fake_records(data, code)
                status.write_bytes(b"previous")
                self.assertEqual(self.invoke(cron=True).returncode, 74 if code in (74, 120) else 1)
                self.assertEqual(status.read_bytes(), b"previous")

    def read_summary(self, locale, mode="--status"):
        return subprocess.check_output(
            [SHELL, ROOT / "hygiene-status.sh", mode],
            cwd=self.home,
            env={**self.env, "LC_ALL": locale},
            timeout=10,
        )

    def test_status_without_decoder(self):
        (self.log / "status.json").write_bytes(b"{}")
        for body in (None, "exit 1", "exit 0", r"printf '0\t0\t2026-12-15T00:00:00Z\n'"):
            if body:
                self.tool("jq", body)
            result = subprocess.check_output(
                [SHELL, ROOT / "hygiene-status.sh", "--status"],
                env={**self.env, "PATH": str(self.home)},
            )
            self.assertEqual(result, b"settings unavailable\n")

    @timer
    def test_scheduled_audit_requires_git_even_without_repositories(self):
        root = self.home / "empty"
        root.mkdir()
        (self.home / "python3").symlink_to(sys.executable)
        git = self.home / "git"
        for linked in (False, True):
            if linked:
                (root / "excluded").symlink_to(self.repo)
            for mode in ("missing", "nonexecutable", "available"):
                with self.subTest(linked=linked, mode=mode):
                    git.unlink(missing_ok=True)
                    if mode != "missing":
                        self.tool("git", ': > "$HOME/contact"')
                        if mode == "nonexecutable":
                            git.chmod(0o600)
                    result = self.invoke("--scheduled-audit", root, PATH=str(self.home))
                    self.assertEqual(result.returncode, 40 if mode == "available" else 1)

    def test_audit_without_exported_path(self):
        del self.env["PATH"]
        for mode in ("audit", "--scheduled-audit"):
            result = self.invoke(mode, self.scan)
            self.assertEqual(result.returncode, 1, result.stderr)
            self.assertIn("PATH", result.stderr)
            self.assertNotIn("Traceback", result.stderr)

    @timer
    def test_audit_relative_path(self):
        for name in ("git", "python3"):
            (self.home / name).symlink_to(shutil.which(name))
        for mode, code in (("audit", 0), ("--scheduled-audit", 40)):
            with self.subTest(mode=mode):
                result = self.invoke(mode, self.scan, PATH=".")
                self.assertEqual(result.returncode, code)
                self.assertIn(self.tip, result.stdout)

    @timer
    def test_unsearchable_scan_root(self):
        root = self.home / "restricted"
        root.mkdir(mode=0o400)
        self.addCleanup(root.chmod, 0o700)
        if os.access(root, os.X_OK):
            self.skipTest("user can search restricted directories")
        self.worktree_helper()
        reports = [self.log / name for name in ("worktrees.json", "retired-worktrees.json")]
        for path in reports:
            path.write_bytes(b"previous")
        self.assertEqual(self.invoke(cron=True, HYGIENE_DEV_DIR=str(root)).returncode, 74)
        for path in reports:
            self.assertEqual(path.read_bytes(), b"previous")
        self.assertEqual(self.invoke("--scheduled-audit", root).returncode, 1)

    @timer
    def test_git_launcher_failures_stop_expiry(self):
        target, _ = self.report_fixtures()["expire"]
        target.write_bytes(b"previous")
        for code in (None, 74, 120, 124, 125, 126, 127, 137, 143):
            with self.subTest(code=code):
                self.tool("git", "kill -TERM $$" if code is None else f"exit {code}")
                self.assertEqual(self.invoke(cron=True).returncode, 74)
                self.assertFalse((self.home / "expire").exists())
                self.assertEqual(target.read_bytes(), b"previous")

    @timer
    def test_incomplete_audit_preserves_expiry(self):
        target, _ = self.report_fixtures()["expire"]
        target.write_bytes(b"prior")
        script = self.home / "git-hygiene.sh"
        script.unlink()
        for code in (None, 0, 1, 124, 126):
            with self.subTest(code=code):
                if code is not None:
                    self.tool(script.name, f"exit {code}")
                self.assertNotEqual(self.invoke(cron=True).returncode, 0)
                self.assertFalse((self.home / "expire").exists())
                self.assertEqual(target.read_bytes(), b"prior")

    def test_status_legacy_and_damaged_cache(self):
        (self.home / "jq").symlink_to(shutil.which("jq"))
        status = self.log / "status.json"
        (self.log / "retired-worktrees.json").write_bytes(b'{"retired":0}')
        legacy = dict(drifted_repos=[], drift_count=0)
        legacy["checked_at"] = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        status.write_text(json.dumps(legacy))
        self.assertEqual(
            self.read_summary("C"), b"settings clean (checked 0h ago)\nretired worktrees: 0\n"
        )
        for broken in (
            b"",
            b"not json",
            status.read_bytes()[:-1],
            json.dumps(dict(legacy, skipped_count=0, skipped_repos=["fork"])).encode(),
        ):
            with self.subTest(broken=broken):
                status.write_bytes(broken)
                self.assertEqual(
                    self.read_summary("C"), b"settings unavailable\nretired worktrees: 0\n"
                )

    def check_status(self, root, names, skipped=()):
        status = json.loads((self.log / "status.json").read_bytes().decode("utf-8"))
        datetime.strptime(status["checked_at"], "%Y-%m-%dT%H:%M:%SZ")
        self.assertEqual(status["dev_dir"], os.fsencode(root).decode("utf-8", "replace"))
        self.assertEqual(status["drift_count"], len(names))
        self.assertEqual(status["drifted_repos"], names)
        self.assertEqual(status["skipped_count"], len(skipped))
        self.assertEqual(status["skipped_repos"], list(skipped))

    @timer
    def test_timer_json(self):
        root = self.home / 'quote" slash\\test\nline\ttab'
        root.mkdir()
        # Homebrew jq may be outside the fixture's minimal PATH.
        (self.home / "jq").symlink_to(shutil.which("jq"))
        raw = [b'\xffsample"\\test\t\xff', b'"prefix\nline\r\\n\x1b[31m', "μ".encode()]
        drift = [(b"drift", name, 1) for name in raw]
        skipped = (b"skipped", b"org/fork", 0)
        for locale in ("C", "C.UTF-8"):
            for items in (drift, []):
                with self.subTest(locale=locale, items=items):
                    self.fake_records(records(*items, skipped))
                    p = self.invoke(cron=True, HYGIENE_DEV_DIR=str(root), LC_ALL=locale)
                    self.assertEqual(p.returncode, 0, p.stderr)
                    self.check_status(
                        root,
                        [name.decode("utf-8", "replace") for _, name, _ in items],
                        ["org/fork"],
                    )
                    self.assertEqual(
                        self.read_summary(locale, "--json"), (self.log / "status.json").read_bytes()
                    )
                    output = self.read_summary(locale)
                    self.assertEqual(output, (b"drifted: 3\n" if items else b"") + b"skipped: 1\n")
        self.fake_records(records())
        self.tool("date", "exit 9")
        self.assertEqual(self.invoke(cron=True).returncode, 0)
        self.check_status(self.scan, [])

    @timer
    def test_status_failure(self):
        status = self.log / "status.json"
        status.write_bytes(b"previous")
        for command in ("echo partial; exit 9", "exit 0"):
            self.tool(
                "python3",
                'case "$3" in */status.json) ' + command + ' ;; *) exec "$REAL" "$@" ;; esac',
            )
            (self.log / "cron.log").write_bytes(b"")
            self.assertEqual(self.invoke(cron=True, REAL=sys.executable).returncode, 74)
            self.assertIn(b"hygiene status", (self.log / "cron.log").read_bytes())
            self.assertEqual(status.read_bytes(), b"previous")
        (self.home / "python3").unlink()
        temporary = self.log / "status.json.tmp"
        temporary.write_bytes(b"retain")
        self.assertEqual(self.invoke(cron=True).returncode, 74)
        self.assertEqual(temporary.read_bytes(), b"retain")
        self.assertEqual(status.read_bytes(), b"previous")
        temporary.unlink()
        with status.open("rb") as previous:
            self.assertEqual(self.invoke(cron=True).returncode, 0)
            self.assertEqual(previous.read(), b"previous")
        self.assertEqual(json.loads(status.read_bytes())["drift_count"], 1)
        status.unlink()
        status.mkdir()
        self.assertEqual(self.invoke(cron=True).returncode, 74)
        status.rmdir()
        if Path("/dev/full").exists():
            status.symlink_to("/dev/full")
            self.assertEqual(self.invoke(cron=True).returncode, 74)

    @timer
    def test_timer_rejects_complete_output_from_stalled_helpers(self):
        reports = self.report_fixtures()
        # Use the real supervisor with a shorter deadline for this installation.
        self.tool(
            "python3",
            """case "$2" in
  */hygiene_reports.py)
    shift
    exec "$REAL" -IBS -c '
import functools, pathlib, runpy, sys
sys.argv.pop(0)
sys.path.append(str(pathlib.Path(sys.argv[0]).parent))
import hygiene_supervisor
hygiene_supervisor.run = functools.partial(hygiene_supervisor.run, timeout=0.6)
runpy.run_path(sys.argv[0], run_name="__main__")
' "$@" ;;
  *) exec "$REAL" "$@" ;;
esac""",
        )
        self.tool(
            "gh-bootstrap.sh",
            'cat "$HOME/records"; if [ "$FAILED_STAGE" = settings ]; then sleep 4; fi',
        )
        self.check_rejected_stage(reports, "stall")

    @timer
    def test_oversized_diagnostics_preserve_reports(self):
        self.tool(
            "gh-bootstrap.sh",
            'cat "$HOME/records"; if [ "$FAILED_STAGE" = settings ]; then head -c 5000000 /dev/zero >&2; fi',
        )
        self.check_rejected_stage(self.report_fixtures(), "oversized")
        self.assertEqual((self.log / "cron.log").read_bytes().count(b"capture limit"), 3)

    def check_rejected_stage(self, reports, fault):
        self.tool("git-hygiene.sh", 'touch "$HOME/audit"; exit 40')
        status = self.log / "status.json"
        for stage in ("settings", "inventory", "expire"):
            with self.subTest(stage=stage):
                (self.home / "audit").unlink(missing_ok=True)
                status.write_bytes(b"previous")
                for path, _ in reports.values():
                    path.write_bytes(b"previous")
                result = self.invoke(
                    cron=True, REAL=sys.executable, FAILED_STAGE=stage, FAULT=fault
                )
                self.assertEqual(result.returncode, int(stage == "settings"))
                self.assertTrue((self.home / "audit").exists())
                self.assertEqual(status.read_bytes() == b"previous", stage == "settings")
                for name, (path, expected) in reports.items():
                    if stage == name:
                        self.assertEqual(path.read_bytes(), b"previous")
                    else:
                        self.assertEqual(json.loads(path.read_bytes()), expected)

    @timer
    def test_missing_helper_preserves_and_reports_both_snapshots(self):
        inventory = self.log / "worktrees.json"
        expiry = self.log / "retired-worktrees.json"
        inventory.write_bytes(b"previous inventory")
        expiry.write_bytes(b"previous expiry")
        result = self.invoke(cron=True)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(inventory.read_bytes(), b"previous inventory")
        self.assertEqual(expiry.read_bytes(), b"previous expiry")
        log = (self.log / "cron.log").read_bytes()
        self.assertIn(b"worktree inventory unavailable", log)
        self.assertIn(b"worktree expire unavailable", log)
        self.assertIn(self.tip.encode(), log)

    def worktree_helper(self):
        helper = self.home / "claude/scripts/worktree-lifecycle.py"
        helper.parent.mkdir(parents=True)
        shutil.copy2(ROOT / "claude/scripts/worktree-lifecycle.py", helper)
        return helper

    def report_fixtures(self):
        # Capture both real reports before substituting failures at the timer boundary.
        helper = self.worktree_helper()
        archive = self.log / "worktree-archive"
        reports = {}
        files = {"inventory": "worktrees.json", "expire": "retired-worktrees.json"}
        for action, filename in files.items():
            args = [action, "--root", str(self.scan)]
            if action == "expire":
                args += ["--archive-dir", str(archive)]
                args += ["--older-than", "30d", "--trust-process-manager"]
            raw = subprocess.check_output(
                [sys.executable, helper, *args], cwd=self.home, env=self.env, timeout=10
            )
            (self.home / f"{action}.args").write_text(json.dumps(args))
            (self.home / f"{action}.out").write_bytes(raw)
            decoded = json.dumps(json.loads(raw), ensure_ascii=False)
            expected = json.loads(
                decoded.encode("utf-8", "surrogateescape").decode("utf-8", "replace")
            )
            reports[action] = (self.log / filename, expected)
        helper.write_text(r"""import json, os, sys
from pathlib import Path

home = Path.home()
action = sys.argv[1]
if action not in ("inventory","expire") or sys.argv[1:] != json.loads((home / (action + ".args")).read_text()):
    (home / "contact").touch()
    sys.exit(2)
(home / action).touch()
fault = os.environ.get("FAULT") if os.environ.get("FAILED_STAGE") == action else ""
data = (home / (action + ".out")).read_bytes()
if fault in ("counts", "identity", "scope"):
    report = json.loads(data)
    if fault == "counts":
        report["retained"] += 1
    elif action == "inventory":
        report["worktrees"][0]["owner" if fault == "identity" else "pr"] = True
    elif fault == "identity":
        report["archive_dir"] += "/other"
    else:
        report["older_than_days"] += 1
    data = json.dumps(report).encode()
elif fault in ("encoding", "nan", "null", "object", "scalar"):
    data = {"encoding": b'"\xff"', "nan": b'{"count":NaN}', "null": b"null",
            "object": b"{}", "scalar": b'"success"'}[fault]
sys.stdout.buffer.write(data)
if fault == "oversized":
    sys.stdout.flush()
    sys.stderr.buffer.write(b"x" * 5000000)
if fault == "stall":
    import time
    sys.stdout.flush()
    time.sleep(4)
if fault.isdigit():
    sys.exit(int(fault))
if action == os.environ.get("FAIL_REPORT"):
    (home / "failed-report").write_text(os.environ["RUN"])
    sys.exit(1)
""")
        return reports

    def check_report_identity(self, action, report, target, valid):
        (self.home / f"{action}.out").write_text(json.dumps(report))
        target.write_bytes(b"previous")
        result = self.invoke(cron=True)
        if valid:
            self.assertEqual(result.returncode, 0)
            display = json.dumps(report, ensure_ascii=False).encode("utf-8", "surrogateescape")
            self.assertEqual(
                json.loads(target.read_bytes()), json.loads(display.decode("utf-8", "replace"))
            )
        else:
            self.assertEqual(result.returncode, 74)
            self.assertEqual(target.read_bytes(), b"previous")

    @timer
    def test_release_identity(self):
        target, _ = self.report_fixtures()["inventory"]
        # Linked checkouts can live outside the scan root, with literal whitespace.
        row = dict(
            path=str(self.home / "linked\n "),
            head=self.tip,
            owner="team A",
            pr=1,
            reason="released",
            disposition="released",
        )
        report = dict(errors=[], retained=0, released=1)
        for change in (
            {},
            {"head": "a" * 64},
            {"path": ""},
            {"path": "relative"},
            {"owner": "  "},
            {"head": "a"},
            {"head": "x" * 40},
            {"head": "0" * 40},
            {"pr": -1},
        ):
            with self.subTest(change=change):
                valid = not change or change == {"head": "a" * 64}
                self.check_report_identity(
                    "inventory", dict(report, worktrees=[row | change]), target, valid
                )
        # An unborn primary has no release identity.
        primary = dict(
            path=str(self.repo), head="0" * 40, owner=None, reason="primary", disposition="primary"
        )
        self.check_report_identity(
            "inventory", dict(report, released=0, worktrees=[primary]), target, True
        )

    def quarantine_fixture(self, folder):
        checkout = folder / "worktree"
        checkout.mkdir(parents=True)
        (checkout / ".git").write_text("gitdir: fixture\n")
        (folder / "recovery.json").write_text("{}")

    def expiry_report(self, root, rows):
        live = [r for r in rows if r["disposition"] != "kept"]
        return dict(
            archive_dir=str(root),
            applied=False,
            older_than_days=30,
            errors=[],
            entries=rows,
            kept=len(rows) - len(live),
            retired=len(live),
            expired=0,
            retained=sum(r["disposition"] == "retained" for r in live),
            expirable=sum(r["disposition"] == "expirable" for r in live),
            oldest_days=max(
                (r["age_days"] for r in live if r["age_days"] is not None), default=None
            ),
        )

    def quarantine_row(self, folder, path, age):
        return dict(
            archive=str(folder),
            kind="quarantine",
            path=str(path),
            reason="retired",
            pr=1,
            age_days=age,
            disposition="expirable",
        )

    def orphan_row(self, archive, reason):
        return dict(
            archive=str(archive),
            kind="orphan-registration",
            reason=reason,
            path=None,
            pr=None,
            age_days=None,
            disposition="retained",
        )

    @timer
    def test_expiry_identity(self):
        target, _ = self.report_fixtures()["expire"]
        root = self.log / "worktree-archive"
        root.mkdir(mode=0o700)
        (root / "alias").symlink_to(self.repo)
        row = self.quarantine_row(root / "retired.01", self.home / "old", 30)
        report = self.expiry_report(root, [row])
        folder = Path(row["archive"])
        self.quarantine_fixture(folder)
        self.check_report_identity("expire", dict(report, entries=[row]), target, True)
        # A valid-looking claim cannot replace the report when the evidence
        # is missing, has the wrong type or redirects to another location.
        checkout = folder / "worktree"
        for part in (folder, checkout, checkout / ".git", folder / "recovery.json"):
            saved = self.home / "saved"
            part.rename(saved)
            try:
                for kind in ("absent", "link", "wrong type", "fifo"):
                    with self.subTest(part=part, kind=kind):
                        if kind == "link":
                            part.symlink_to(saved)
                        elif kind == "wrong type":
                            if saved.is_dir():
                                part.touch()
                            else:
                                part.mkdir()
                        elif kind == "fifo":
                            os.mkfifo(part)
                        self.check_report_identity(
                            "expire", dict(report, entries=[row]), target, False
                        )
                    if part.is_dir() and not part.is_symlink():
                        part.rmdir()
                    else:
                        part.unlink(missing_ok=True)
            finally:
                saved.rename(part)
        for change in (
            {"pr": 0},
            {"pr": -1},
            {"path": "relative"},
            {"archive": str(root)},
            {"archive": str(root) + "-other/a"},
            {"archive": str(root / ".." / "a")},
            {"archive": str(root / "a" / "b")},
            {"archive": str(root / "alias")},
        ):
            with self.subTest(change=change):
                self.check_report_identity(
                    "expire", dict(report, entries=[row | change]), target, False
                )
        # The helper resolves its archive argument. Even a report rooted at
        # the correct symlink target cannot authorize a redirected archive.
        redirected = self.home / "redirected"
        root.rename(redirected)
        root.symlink_to(redirected)
        try:
            self.check_report_identity(
                "expire",
                dict(
                    report,
                    archive_dir=str(redirected),
                    entries=[dict(row, archive=str(redirected / folder.name))],
                ),
                target,
                False,
            )
        finally:
            root.unlink()
            redirected.rename(root)
        # Orphan registrations report a parent anywhere under the archive.
        orphan = self.orphan_row(root / "a" / "nested", "missing record")
        self.check_report_identity("expire", self.expiry_report(root, [orphan]), target, True)

    @timer
    def test_inventory_checkout_conflicts(self):
        target, _ = self.report_fixtures()["inventory"]
        row = dict(
            path=str(self.scan / "linked"),
            head=self.tip,
            owner="team",
            pr=1,
            reason="released",
            disposition="released",
        )
        primary = dict(
            path=str(self.repo), head=self.tip, owner=None, reason="", disposition="primary"
        )
        stale = dict(row, disposition="retained", reason="HEAD changed")

        def check(rows, valid):
            report = dict(
                errors=[],
                worktrees=rows,
                retained=sum(r["disposition"] == "retained" for r in rows),
                released=sum(r["disposition"] == "released" for r in rows),
            )
            with self.subTest(rows=rows):
                self.check_report_identity("inventory", report, target, valid)

        for rows in (
            [row, row],
            [row, dict(row, path="/" + row["path"])],
            [dict(row, path=row["path"] + "\ud800")],
            [dict(row, path=row["path"] + "é"), dict(row, path=row["path"] + "\udcc3\udca9")],
            [dict(row, path=row["path"] + "\udcfe"), dict(stale, path=row["path"] + "\udcff")],
            [dict(row, path=row["path"] + "\ufffd"), dict(row, path=row["path"] + "\udcfe")],
            [dict(stale, path="/old\udcfe"), dict(stale, path="/old\udcff")],
            [dict(primary, path="/old\ufffd"), dict(stale, path="/old\udcfe")],
            [row, dict(row, owner="other", pr=2)],
            [stale, row],
            [row, stale],
            [dict(primary, path=row["path"]), row],
            [row, dict(primary, path=row["path"])],
        ):
            check(rows, False)
        check([dict(row, path=row["path"] + "\udcfe")], True)
        # Distinct repositories can both list an old checkout path.
        old = dict(primary, path=str(self.home / "old"), disposition="retained")
        check([primary, primary, old, old, row], True)

    @timer
    def test_expiry_entry_conflicts(self):
        target, _ = self.report_fixtures()["expire"]
        root = self.log / "worktree-archive"
        root.mkdir(mode=0o700)
        for name in ("entry", "entryé", "entry\udcfe", "child\udcfe", "child\udcff"):
            self.quarantine_fixture(root / name)
        row = self.quarantine_row(root / "entry", self.repo, 55)
        orphan = self.orphan_row(row["archive"], "unmatched")
        kept = dict(row, kind="recovery-files", disposition="kept")

        def check(rows, valid):
            report = self.expiry_report(root, rows)
            with self.subTest(rows=rows):
                self.check_report_identity("expire", report, target, valid)

        check([row, row], False)
        check([row, dict(row, archive="/" + row["archive"])], False)
        check([dict(row, archive=row["archive"] + "\ud800")], False)
        check([dict(row, archive=row["archive"] + "\udcfe")], True)
        check(
            [
                dict(row, archive=row["archive"] + "é"),
                dict(row, archive=row["archive"] + "\udcc3\udca9"),
            ],
            False,
        )
        for suffix in ("\udcff", "\ufffd"):
            check(
                [
                    dict(row, archive=row["archive"] + "\udcfe"),
                    dict(kept, archive=row["archive"] + suffix),
                ],
                False,
            )
        child = dict(row, archive=str(root / "child\udcff"))
        parent = dict(orphan, archive=str(root / "child\udcfe"))
        other = dict(kept, archive=str(root / "other"))
        check([child, parent], False)
        check([parent, child], False)
        check([parent, dict(orphan, archive=str(root / "child\ufffd"))], False)
        check([dict(row, path="/old\udcfe"), dict(other, path="/old\udcff")], False)
        check([child, dict(other, path=parent["archive"])], False)
        check([child, dict(other, path=str(root).replace("\udcff", "\udcfe"))], False)
        check([parent, parent, dict(child, archive=parent["archive"]), other], True)
        check([kept, row], False)
        check([dict(orphan, path=row["path"], pr=1, age_days=55)], False)
        check([dict(orphan, path=row["path"], pr=1)], False)
        check([orphan, row, orphan, dict(kept, archive=str(root / "old"))], True)

    @timer
    def test_timer_does_not_fetch_promised_tree(self):
        self.worktree_helper()
        origin = self.home / "origin"
        (origin / "file").write_text("local evidence")
        self.git("add", "file", cwd=origin)
        self.git("commit", "-qm", "nonempty tree", cwd=origin)
        self.git("config", "uploadpack.allowFilter", "true", cwd=origin)
        self.git("config", "uploadpack.allowAnySHA1InWant", "true", cwd=origin)
        tree = self.git("rev-parse", "HEAD^{tree}", cwd=origin).strip()
        clone = self.scan / "partial"
        self.git("clone", "-q", "--filter=tree:0", "--no-checkout", origin.as_uri(), clone)

        # Reach the real expiry cleanliness check with a promised tree.
        # Keep the checkout empty so setup itself never demands the tree.
        root = self.log / "worktree-archive"
        root.mkdir(mode=0o700)
        archive = root / "old"
        archive.mkdir()
        checkout = archive / "worktree"
        self.git("worktree", "add", "-q", "--detach", "--no-checkout", checkout, "HEAD", cwd=clone)
        lock = "retained quarantine: " + str(archive)
        self.git("worktree", "lock", "--reason", lock, checkout, cwd=clone)
        admin = Path(self.git("rev-parse", "--absolute-git-dir", cwd=checkout).removesuffix("\n"))
        head = self.git("rev-parse", "HEAD", cwd=checkout).strip()
        identity = dict(head=head, github_repo="test/task", pr=1)
        release = admin / "worktree-release.json"
        release.write_text(json.dumps(dict(identity, schema=1, owner="team")))
        release.chmod(0o600)
        files = {}
        for name in ("repository.bundle", "worktree-metadata.tar"):
            (archive / name).write_bytes(b"fixture")
            files[name] = hashlib.sha256(b"fixture").hexdigest()
        record = dict(
            identity,
            files=files,
            quarantine=str(checkout),
            git_metadata=str(admin),
            path="/retired",
            retired_at="2001-01-01T00:00:00+00:00",
        )
        (archive / "recovery.json").write_text(json.dumps(record))

        def missing():
            return (
                "?" + tree
                in self.git(
                    "rev-list", "--objects", "--missing=print", "HEAD", cwd=clone
                ).splitlines()
            )

        self.assertTrue(missing())
        self.assertEqual(self.invoke("audit", self.scan).returncode, 0)
        self.assertTrue(missing())
        before = snapshot(root)
        result = self.invoke(cron=True, GIT_NO_LAZY_FETCH="0")
        self.assertEqual(result.returncode, 0)
        self.assertEqual(snapshot(root), before)
        self.assertTrue(missing())
        report = json.loads((self.log / "retired-worktrees.json").read_bytes())
        (entry,) = report["entries"]
        self.assertEqual((entry["kind"], entry["disposition"]), ("quarantine", "retained"))
        self.assertIn("git could not verify evidence", entry["reason"])
        # The same object is retrievable from this disposable file-only origin.
        self.assertIn("file", self.git("ls-tree", "-r", "HEAD", cwd=checkout))
        self.assertFalse(missing())

    @timer
    def test_real_worktree_discovery_errors(self):
        self.worktree_helper()
        log = self.log / "cron.log"
        inventory = self.log / "worktrees.json"
        expiry = self.log / "retired-worktrees.json"
        for complete in (True, False):
            with self.subTest(complete=complete):
                override = {"GIT_DIR": str(self.home / "origin/.git")} if complete else {}
                if not complete:
                    broken = self.scan / "broken"
                    broken.mkdir()
                    (broken / ".git").write_text("gitdir: missing")
                    archive = self.log / "worktree-archive"
                    archive.mkdir(mode=0o700)
                    (archive / "old").mkdir()
                inventory.write_bytes(b"prior inventory")
                expiry.write_bytes(b"prior expiry")
                log.write_bytes(b"")
                result = self.invoke(cron=True, **override)
                self.assertEqual(result.returncode, 74 if complete else 1)
                with self.subTest(report="inventory"):
                    self.assertEqual(inventory.read_bytes(), b"prior inventory")
                with self.subTest(report="expire"):
                    self.assertEqual(expiry.read_bytes(), b"prior expiry")
                self.check_status(self.scan, ["sample"])
                messages = log.read_bytes()
                self.assertIn(
                    b"branch inventory incomplete" if complete else b"branch inventory failed",
                    messages,
                )
                if not complete:
                    self.assertIn(self.tip.encode(), messages)
                for action in (b"inventory",) if complete else (b"inventory", b"expire"):
                    self.assertIn(b"worktree " + action + b" unavailable", messages)

    @timer
    def test_partial_report_validation(self):
        reports = self.report_fixtures()
        error = dict(repo=str(self.repo), reason="discovery failed")
        for action, (target, _) in reports.items():
            payload = self.home / f"{action}.out"
            original = payload.read_bytes()
            report = json.loads(original)
            log = self.log / "cron.log"
            other = "inventory" if action == "expire" else "expire"
            sibling, expected = reports[other]
            with self.subTest(action=action):
                try:
                    with self.subTest(fault="field name"):
                        self.check_report_identity(
                            action, dict(report, future={"key\udcff": 1}), target, False
                        )
                    self.check_report_identity(action, dict(report, errors=[{}]), target, False)
                    self.check_report_identity(
                        action, dict(report, errors=[error], retained=-1), target, False
                    )
                    payload.write_text(json.dumps(dict(report, errors=[error])))
                    target.write_bytes(b"previous")
                    sibling.write_bytes(b"old")
                    log.write_bytes(b"")
                    self.assertEqual(self.invoke(cron=True).returncode, 0)
                    self.assertEqual(target.read_bytes(), b"previous")
                    self.assertEqual(json.loads(sibling.read_bytes()), expected)
                    self.assertIn(f"worktree {action} unavailable".encode(), log.read_bytes())
                    self.assertNotIn(b"wrote " + os.fsencode(target), log.read_bytes())
                finally:
                    payload.write_bytes(original)

    @timer
    def test_timer_real_worktree_reports(self):
        self.git("config", "--global", "trace2.eventTarget", self.report)
        self.worktree_helper()
        archive = self.log / "worktree-archive"
        archive.mkdir(mode=0o700)
        (archive / "orphan").mkdir()
        result = self.invoke(
            cron=True, GIT_TRACE=str(self.report), GIT_TRACE2_EVENT=str(self.log / "deletions.tsv")
        )
        self.assertEqual(result.returncode, 0)
        inventory = json.loads((self.log / "worktrees.json").read_bytes())
        expiry = json.loads((self.log / "retired-worktrees.json").read_bytes())
        for report in (inventory, expiry):
            json.dumps(report, ensure_ascii=False).encode("utf-8")
            self.assertFalse(report["errors"])
        self.assertEqual(
            {w["path"] for w in inventory["worktrees"]},
            {os.fsencode(p).decode("utf-8", "replace") for p in (self.repo, self.scan / "linked")},
        )
        self.assertEqual(expiry["archive_dir"], os.fsencode(archive).decode("utf-8", "replace"))
        self.assertFalse(expiry["applied"])
        self.assertEqual(len(expiry["entries"]), 1)

    @timer
    def test_timer_refuses_recovery_aliases(self):
        self.worktree_helper()
        for name, ledger, kind in product(
            ("cron.log", "status.json", "worktrees.json", "retired-worktrees.json"),
            ("last-prune.tsv", "deletions.tsv"),
            ("hard", "link", "reverse", "dangling"),
        ):
            if kind in ("hard", "link") and name in ("worktrees.json", "retired-worktrees.json"):
                continue
            with self.subTest(name=name, ledger=ledger, kind=kind):
                output = self.log / name
                recovery = self.log / ledger
                output.unlink(missing_ok=True)
                recovery.unlink(missing_ok=True)
                if kind in ("reverse", "dangling"):
                    recovery.symlink_to(output)
                    if kind == "reverse":
                        output.write_bytes(b"history")
                else:
                    recovery.write_bytes(b"history")
                    if kind == "hard":
                        os.link(recovery, output)
                    else:
                        output.symlink_to(recovery)
                try:
                    result = self.invoke(cron=True)
                    self.assertEqual(result.returncode, 74)
                    if kind == "dangling":
                        self.assertFalse(os.path.lexists(output))
                    else:
                        self.assertEqual(recovery.read_bytes(), b"history")
                finally:
                    recovery.unlink()
                    recovery.write_bytes(b"history")
                    output.unlink(missing_ok=True)

    @timer
    def test_report_publication_failure(self):
        reports = self.report_fixtures()
        # Failure to publish a report must stop subsequent scans.
        self.tool("git-hygiene.sh", 'touch "$HOME/audit"; exit 40')
        faults = (
            "tmpdir file link publish 74 120 encoding nan object null scalar counts identity scope"
        )
        for action, fault in product(("inventory", "expire"), faults.split()):
            with self.subTest(action=action, fault=fault):
                for stage in ("inventory", "audit", "expire"):
                    (self.home / stage).unlink(missing_ok=True)
                log = self.log / "cron.log"
                log.write_bytes(b"")
                inventory = self.log / "worktrees.json"
                expiry = self.log / "retired-worktrees.json"
                target = inventory if action == "inventory" else expiry
                for path in (inventory, expiry):
                    path.write_bytes(b"previous")
                temp = Path(str(target) + ".tmp")
                if fault == "publish":
                    target.unlink()
                    target.mkdir()
                    (target / "sentinel").write_bytes(b"preserve")
                elif fault == "link":
                    temp.symlink_to(target)
                elif fault == "file":
                    temp.write_bytes(b"abandoned")
                elif fault == "tmpdir":
                    temp.mkdir()
                try:
                    result = self.invoke(cron=True, FAILED_STAGE=action, FAULT=fault)
                    self.assertTrue((self.home / action).exists())
                    self.assertEqual(result.returncode, 74)
                    self.assertNotIn(b"wrote " + os.fsencode(target), log.read_bytes())
                    if fault == "publish":
                        self.assertEqual(snapshot(target), {Path("sentinel"): b"preserve"})
                    else:
                        self.assertEqual(target.read_bytes(), b"previous")
                        if fault == "link":
                            self.assertEqual(os.readlink(temp), str(target))
                        elif fault == "file":
                            self.assertEqual(temp.read_bytes(), b"abandoned")
                        elif fault == "tmpdir":
                            self.assertTrue(temp.is_dir())
                    if action == "inventory":
                        self.assertFalse((self.home / "audit").exists())
                        self.assertFalse((self.home / "expire").exists())
                        self.assertEqual(expiry.read_bytes(), b"previous")
                    else:
                        self.assertTrue((self.home / "audit").exists())
                        self.assertEqual(
                            json.loads(inventory.read_bytes()), reports["inventory"][1]
                        )
                finally:
                    for path in (temp, target):
                        if path.is_dir() and not path.is_symlink():
                            shutil.rmtree(path)
                        else:
                            path.unlink(missing_ok=True)

    @timer
    def test_timer(self):
        install = self.home / "timer\n"
        install.mkdir()
        for name in (self.cron.name, "hygiene_reports.py", "hygiene_supervisor.py"):
            shutil.copy2(self.cron.with_name(name), install)
        self.cron = install / self.cron.name
        archive = self.log / "worktree-archive"
        archive.mkdir(mode=0o700)
        recovery = archive / "recovery.json"
        recovery.write_text("previous recovery")
        reports = self.report_fixtures()
        for branch_error in (0, 9, 128):
            if branch_error:
                self.tool("git", f"exit {branch_error}")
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
                    self.assertEqual(p.returncode, int(bool(branch_error)), p.stderr)
                    messages = log.read_bytes()
                    self.assertIn(b"deletion paused", messages)
                    self.assertIn(
                        b"branch inventory failed" if branch_error else self.tip.encode(), messages
                    )
                    self.assertEqual(recovery.read_text(), "previous recovery")
                    self.check_status(self.scan, ["sample"])
                    for action, (path, expected) in reports.items():
                        if action == failure:
                            self.assertEqual((self.home / "failed-report").read_text(), run)
                            self.assertEqual(path.read_text(), "previous")
                            self.assertIn(b"previous snapshot retained", messages)
                        else:
                            self.assertEqual(json.loads(path.read_text()), expected)
                        self.assertFalse(Path(str(path) + ".tmp").exists())


if __name__ == "__main__":
    unittest.main()

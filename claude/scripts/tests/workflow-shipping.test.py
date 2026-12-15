#!/usr/bin/env python3
"""Exercise shipping boundaries with local Git and stubbed review services."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
REAL_GIT = shutil.which("git")
ZERO = "0" * 40


class ShippingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.repo = self.root / "repo"
        self.repo.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.source = self.root / "source"
        self.scripts = self.source / "claude/scripts"
        self.scripts.mkdir(parents=True)
        (self.source / "githooks").mkdir()
        # gate-lib.sh is sourced by review-and-push.sh for gate_select_lane
        # (ADR-0008), so the staged scripts directory has to carry it.
        for name in ("review-and-push.sh", "common.sh", "gate-lib.sh"):
            shutil.copy2(ROOT / "claude/scripts" / name, self.scripts / name)
        self.hook = self.source / "githooks/pre-push"
        shutil.copy2(ROOT / "githooks/pre-push", self.hook)
        self.calls = self.root / "calls"
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:/usr/bin:/bin",
            CALLS=str(self.calls),
            CODEX_GATE_BIN=str(self.bin / "codex"),
            REAL_GIT=REAL_GIT,
            LOG_DIR=str(self.root / "logs"),
            # These suites assert the routing, dirty-tree and push boundaries
            # around ONE gate, and the staged scripts directory only carries a
            # Codex gate. Pin the lane so those boundaries are what is being
            # measured; lane selection itself is covered by
            # review-and-push.test.sh and pre-push-receipt.test.sh. Escalation
            # to codex is always permitted (ADR-0008), so this cannot mask a
            # lane the wrapper would have refused.
            REVIEW_LANE="codex",
        )
        for key in list(self.env):
            if (
                key.startswith("BASH_FUNC_")
                or key.startswith("GIT_")
                or key
                in (
                    "GITLEAKS_SKIP",
                    "REVIEW_RECEIPT_BASE",
                    "CODEX_GATE_TIMEOUT",
                    "REVIEW_LANE_FALLBACK",
                    "REVIEW_LANE_NOTE",
                    # An operator running THIS repo's suites through the wrapper
                    # would otherwise have their override inherited by the
                    # wrapper runs staged here, against a fixture repo (#490).
                    "REVIEW_TEST_CMD",
                )
            ):
                del self.env[key]
        self.env.update(HOME=str(self.root), XDG_CONFIG_HOME=str(self.root / "config"))
        self.command("git", ["init", "-qb", "main"])
        self.command("git", ["config", "user.email", "test@example.test"])
        self.command("git", ["config", "user.name", "test"])
        (self.repo / "code.txt").write_text("base\n")
        self.command("git", ["add", "code.txt"])
        self.command("git", ["commit", "-qm", "base"])
        self.base = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.remote = self.root / "remote"
        self.command("git", ["clone", "--bare", "-q", ".", str(self.remote)]).check_returncode()
        self.command("git", ["update-ref", "refs/remotes/origin/main", self.base])
        self.command("git", ["config", "remote.origin.url", str(self.root / "remote")])
        self.command(
            "git", ["config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*"]
        )
        self.command("git", ["switch", "-qc", "feature"])
        self.command("git", ["branch", "--set-upstream-to", "origin/main"])
        (self.repo / "code.txt").write_text("changed\n")
        self.command("git", ["commit", "-qam", "change"])
        self.head = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.env["VALID_HEAD"] = self.head
        self.write(
            self.scripts / "review-receipt.py",
            """import json, os, sys
with open(os.environ["CALLS"], "a") as f: f.write(json.dumps(["receipt", *sys.argv[1:]]) + "\\n")
if sys.argv[1:2] == ["lane"]:
    print(json.dumps({"tier": 2, "reason": "fixture", "risk_paths": [],
                      "required_lane": os.environ.get("LANE_REQUIRED", "codex")}))
    sys.exit(0)
head = sys.argv[sys.argv.index("--head") + 1]
sys.exit(0 if head == os.environ["VALID_HEAD"] and os.environ.get("RECEIPT_FAIL") != "1" else 2)
""",
        )
        self.write(
            self.scripts / "codex-review-gate.sh",
            """#!/bin/bash
printf 'gate\\n' >> "$CALLS"
printf '%s\\0' "$@" > "$CALLS.gate-args"
if [ "${SWITCH_BRANCH:-0}" = 1 ]; then git switch -qc another-feature; fi
if [ "${DIRTY_DURING_REVIEW:-0}" = 1 ]; then echo changed-during-review >> code.txt; fi
exit "${GATE_RC:-0}"
""",
        )
        self.write(
            self.bin / "git",
            """#!/bin/bash
for arg in "$@"; do
  if [ "$arg" = status ] && [ "${STATUS_FAIL:-0}" = 1 ]; then exit 128; fi
done
if [ "${1:-}" = push ]; then
  printf 'push\\n' >> "$CALLS"
  printf '%s\\n' "$@" > "$CALLS.push-args"
  exit "${PUSH_RC:-0}"
fi
exec "$REAL_GIT" "$@"
""",
        )
        self.write(
            self.bin / "claude",
            """#!/bin/bash
echo 'VERDICT: SAFE TO PUSH'
""",
        )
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

    def record_real_review(self, base="main"):
        shutil.copy2(ROOT / "claude/scripts/review-receipt.py", self.scripts / "review-receipt.py")
        helper = str(self.scripts / "review-receipt.py")
        begun = self.command(
            "python3",
            [
                helper,
                "begin",
                "--repo",
                str(self.repo),
                "--base",
                base,
                "--scope",
                "committed",
                "--reviewer",
                "codex",
            ],
        )
        self.assertEqual(begun.returncode, 0, begun.stderr)
        output = self.root / "review.json"
        output.write_text('{"verdict":"approve","findings":[]}')
        completed = self.command(
            "python3",
            [
                helper,
                "complete",
                "--snapshot",
                str(Path(begun.stdout.strip()) / "snapshot.json"),
                "--outcome",
                "passed",
                "--output",
                str(output),
            ],
        )
        self.assertEqual(completed.returncode, 0, completed.stderr)

    def test_annotated_tag_requires_a_reviewed_current_commit(self):
        self.record_real_review()
        self.command("git", ["tag", "-a", "reviewed", "-m", "release", self.head])
        tag = self.command("git", ["rev-parse", "refs/tags/reviewed"]).stdout.strip()
        result = self.run_hook(f"refs/tags/reviewed {tag} refs/tags/reviewed {ZERO}\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.command("git", ["tag", "-a", "unreviewed", "-m", "older release", self.base])
        tag = self.command("git", ["rev-parse", "refs/tags/unreviewed"]).stdout.strip()
        self.assertNotEqual(
            self.run_hook(f"refs/tags/unreviewed {tag} refs/tags/unreviewed {ZERO}\n").returncode, 0
        )
        reviewed_tag = self.command("git", ["rev-parse", "refs/tags/reviewed"]).stdout.strip()
        replaced = self.command("git", ["replace", tag, reviewed_tag])
        self.assertEqual(replaced.returncode, 0, replaced.stderr)
        self.assertNotEqual(
            self.run_hook(f"refs/tags/unreviewed {tag} refs/tags/unreviewed {ZERO}\n").returncode, 0
        )
        blob = self.command("git", ["rev-parse", "HEAD:code.txt"]).stdout.strip()
        self.command("git", ["tag", "-a", "blob", "-m", "non-commit", blob])
        tag = self.command("git", ["rev-parse", "refs/tags/blob"]).stdout.strip()
        self.assertNotEqual(
            self.run_hook(f"refs/tags/blob {tag} refs/tags/blob {ZERO}\n").returncode, 0
        )

    def test_hook_checks_receipt_before_scan(self):
        result = self.run_hook()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.events()[0])[0], "receipt")
        self.assertIn(self.head, json.loads(self.events()[0]))
        self.assertIn("scan", self.events())

    def test_hook_checks_each_outgoing_ref(self):
        result = self.run_hook(self.ref() + self.ref(self.base, "other"))
        self.assertNotEqual(result.returncode, 0)
        receipts = [json.loads(line) for line in self.events() if line.startswith("[")]
        self.assertEqual(len(receipts), 2)
        self.assertIn(self.base, receipts[1])

    def test_hook_accepts_only_the_explicitly_selected_review_base(self):
        # A receipt covers merge_base..HEAD (#680). A sibling ref with the same
        # merge base as the push target names the same reviewed diff, so the
        # default base accepts it ...
        tree = self.command("git", ["rev-parse", "main^{tree}"]).stdout.strip()
        release = self.command(
            "git", ["commit-tree", tree, "-p", self.base], "release\n"
        ).stdout.strip()
        self.command("git", ["update-ref", "refs/heads/release", release])
        self.record_real_review("release")
        same_diff = self.run_hook()
        self.assertEqual(same_diff.returncode, 0, same_diff.stderr)
        # ... while a base that already contains HEAD reviewed a narrower diff
        # than pushing HEAD to main would add, and only naming that base accepts.
        narrow = self.command(
            "git", ["commit-tree", tree, "-p", self.head], "narrow\n"
        ).stdout.strip()
        self.command("git", ["update-ref", "refs/heads/narrow", narrow])
        self.record_real_review("narrow")
        self.assertNotEqual(self.run_hook().returncode, 0)
        self.env["REVIEW_RECEIPT_BASE"] = "narrow"
        accepted = self.run_hook()
        self.assertEqual(accepted.returncode, 0, accepted.stderr)
        self.env["REVIEW_RECEIPT_BASE"] = "main"
        self.assertNotEqual(self.run_hook().returncode, 0)
        self.env["REVIEW_RECEIPT_BASE"] = "missing-base"
        self.assertNotEqual(self.run_hook().returncode, 0)
        self.env["REVIEW_RECEIPT_BASE"] = "narrow"
        (self.repo / "code.txt").write_text("unreviewed edit\n")
        self.assertNotEqual(self.run_hook().returncode, 0)

    def test_skip_scanner_cannot_skip_receipt(self):
        self.env.update(GITLEAKS_SKIP="1", RECEIPT_FAIL="1")
        self.assertNotEqual(self.run_hook().returncode, 0)
        self.assertTrue(any("receipt" in line for line in self.events()))

    def test_missing_scanner_cannot_skip_receipt(self):
        (self.bin / "gitleaks").unlink()
        self.env["RECEIPT_FAIL"] = "1"
        self.assertNotEqual(self.run_hook().returncode, 0)

    def test_missing_helper_blocks(self):
        (self.scripts / "review-receipt.py").unlink()
        self.assertNotEqual(self.run_hook().returncode, 0)

    def test_deletion_does_not_require_review(self):
        (self.scripts / "review-receipt.py").unlink()
        self.assertEqual(self.run_hook(self.ref(ZERO)).returncode, 0)
        self.assertEqual(self.events(), [])

    def test_hook_resolves_installed_symlink(self):
        installed = self.repo / ".git/hooks/pre-push"
        installed.symlink_to(self.hook)
        result = self.command("bash", [str(installed)], self.ref())
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any("receipt" in line for line in self.events()))

    def test_scanner_failure_still_blocks(self):
        self.env["SCAN_RC"] = "1"
        self.assertNotEqual(self.run_hook().returncode, 0)

    def run_wrapper(self, auto=None, stdin=None, options=()):
        if auto is None:
            auto = not options
        return self.command(
            "bash",
            [
                str(self.scripts / "review-and-push.sh"),
                str(self.repo),
                *(["--auto-push"] if auto else []),
                *options,
            ],
            stdin,
        )

    def test_common_parser_preserves_repository_path_and_other_options(self):
        for suffix in (" ", "\n"):
            with self.subTest(suffix=suffix):
                repo = self.root / ("repo" + suffix)
                repo.mkdir()
                logs = self.root / ("logs" + suffix)
                result = self.command(
                    "bash",
                    [
                        "-c",
                        """source "$1"
shift
parse_args "$@"
printf '%s\\0' "$REPO_DIR" "$LOG_DIR" "$MAX_TURNS" "$FULL_AUTO"
""",
                        "parser-fixture",
                        str(self.scripts / "common.sh"),
                        "--log-dir",
                        str(logs),
                        "--max-turns",
                        "7",
                        str(repo),
                        "--full-auto",
                    ],
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout.split("\0"), [str(repo), str(logs), "7", "true", ""])

    def test_common_parser_reports_resolution_failure_in_a_conditional(self):
        result = self.command(
            "bash",
            [
                "-c",
                """source "$1"
if parse_args "$2"; then exit 0; else exit 7; fi
""",
                "parser-fixture",
                str(self.scripts / "common.sh"),
                str(self.root / "missing"),
            ],
        )
        self.assertEqual(result.returncode, 7, result.stdout + result.stderr)

    def test_wrapper_checks_receipt_immediately_before_push(self):
        result = self.run_wrapper()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("gate", self.events())
        self.assertEqual(self.events()[-1], "push")
        self.assertEqual(json.loads(self.events()[-2])[0], "receipt")

    def enable_test_runner(self):
        (self.repo / "package.json").write_text('{"scripts":{"test":"fixture"}}\n')
        self.command("git", ["add", "package.json"])
        self.command("git", ["commit", "-qm", "test fixture"])
        self.head = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.env["VALID_HEAD"] = self.head
        self.write(
            self.bin / "npm",
            """#!/bin/bash
printf 'tests\\n' >> "$CALLS"
if [ "${DIRTY_DURING_TESTS:-0}" = 1 ]; then echo changed-during-tests >> code.txt; fi
""",
        )

    def test_wrapper_refuses_uncommitted_input_before_tests(self):
        self.enable_test_runner()
        # User config must not hide untracked inputs from the preflight.
        self.command("git", ["config", "status.showUntrackedFiles", "no"])
        for state in ("unstaged", "staged", "untracked"):
            with self.subTest(state=state):
                self.command("git", ["reset", "--hard", "HEAD"])
                (self.repo / "extra.txt").unlink(missing_ok=True)
                self.calls.unlink(missing_ok=True)
                path = self.repo / ("extra.txt" if state == "untracked" else "code.txt")
                path.write_text("local fix absent from the pushed commit\n")
                if state == "staged":
                    self.command("git", ["add", "code.txt"])
                result = self.run_wrapper()
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("uncommitted changes", result.stdout + result.stderr)
                self.assertEqual(self.events(), [])

    def test_wrapper_refuses_index_flags_hiding_uncommitted_input(self):
        self.enable_test_runner()
        path = self.repo / "code.txt"
        for flag in ("assume-unchanged", "skip-worktree"):
            with self.subTest(flag=flag):
                flagged = self.command("git", ["update-index", "--" + flag, "code.txt"])
                self.assertEqual(flagged.returncode, 0, flagged.stderr)
                path.write_text("local fix absent from the pushed commit\n")
                self.assertEqual(self.command("git", ["status", "--porcelain"]).stdout, "")
                index_before = (self.repo / ".git/index").read_bytes()
                try:
                    result = self.run_wrapper()
                    self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertIn("index flags", result.stdout + result.stderr)
                    self.assertEqual(self.events(), [])
                    self.assertEqual(path.read_text(), "local fix absent from the pushed commit\n")
                    self.assertEqual((self.repo / ".git/index").read_bytes(), index_before)
                finally:
                    self.command("git", ["update-index", "--no-" + flag, "code.txt"])
                    self.command("git", ["restore", "code.txt"])
                    self.calls.unlink(missing_ok=True)

    def test_wrapper_allows_ignored_artifacts_and_unusual_clean_paths(self):
        # Newlines and undecodable filename bytes must not become ls-files tags.
        name = os.fsdecode(b"code\nS artifact-\xff.txt")
        (self.repo / name).write_text("tracked input\n")
        self.command("git", ["add", "--", name])
        self.command("git", ["commit", "-qm", "unusual filename fixture"])
        self.head = self.command("git", ["rev-parse", "HEAD"]).stdout.strip()
        self.env["VALID_HEAD"] = self.head
        (self.repo / ".git/info/exclude").write_text("node_modules/\n.cache/\n")
        for directory in ("node_modules", ".cache"):
            (self.repo / directory).mkdir()
            (self.repo / directory / "artifact").write_text("ordinary ignored artifact\n")
        result = self.run_wrapper()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.events()[-1], "push")

    def test_wrapper_blocks_files_changed_by_tests(self):
        self.enable_test_runner()
        self.env["DIRTY_DURING_TESTS"] = "1"
        result = self.run_wrapper()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.events(), ["tests"])
        self.assertIn("uncommitted changes", result.stdout + result.stderr)

    def test_wrapper_blocks_files_changed_by_review(self):
        self.env["DIRTY_DURING_REVIEW"] = "1"
        result = self.run_wrapper()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.events()[1:], ["gate"])
        self.assertIn('"lane"', self.events()[0])
        self.assertIn("uncommitted changes", result.stdout + result.stderr)

    def test_wrapper_cannot_treat_failed_status_as_clean(self):
        self.env["STATUS_FAIL"] = "1"
        result = self.run_wrapper()
        self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.events(), [])

    def test_wrapper_pins_the_reviewed_commit_and_destination(self):
        self.assertEqual(self.run_wrapper().returncode, 0)
        args = Path(str(self.calls) + ".push-args").read_text().splitlines()
        self.assertIn(f"{self.head}:refs/heads/feature", args)
        self.assertIn(str(self.remote), args)
        self.assertIn("--no-follow-tags", args)

    def test_wrapper_handles_tag_named_after_branch(self):
        self.command("git", ["tag", "feature", self.base])
        self.assertEqual(self.run_wrapper().returncode, 0)
        args = Path(str(self.calls) + ".push-args").read_text().splitlines()
        self.assertIn(f"{self.head}:refs/heads/feature", args)

    def test_wrapper_refuses_default_branch(self):
        self.command("git", ["switch", "main"])
        self.env["VALID_HEAD"] = self.base
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_refuses_unfetched_default_branch(self):
        self.command("git", ["switch", "-qc", "trunk"])
        self.command(
            "git", ["--git-dir", str(self.remote), "update-ref", "refs/heads/trunk", self.base]
        )
        self.command(
            "git", ["--git-dir", str(self.remote), "symbolic-ref", "HEAD", "refs/heads/trunk"]
        )
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_ignores_stale_remote_tracking_default(self):
        self.command(
            "git", ["symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk"]
        )
        self.command("git", ["switch", "main"])
        self.env["VALID_HEAD"] = self.base
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_blocks_unknown_remote_default(self):
        self.command("git", ["config", "remote.origin.url", str(self.root / "missing")])
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_blocks_branch_switch_during_review(self):
        self.env["SWITCH_BRANCH"] = "1"
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_validates_pushurl_default(self):
        push_remote = self.root / "push-remote"
        self.command("git", ["clone", "--bare", str(self.remote), str(push_remote)])
        self.command(
            "git", ["--git-dir", str(push_remote), "update-ref", "refs/heads/feature", self.base]
        )
        self.command(
            "git", ["--git-dir", str(push_remote), "symbolic-ref", "HEAD", "refs/heads/feature"]
        )
        self.command("git", ["config", "remote.origin.pushurl", str(push_remote)])
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_refuses_multiple_push_destinations(self):
        self.command("git", ["config", "--add", "remote.origin.pushurl", str(self.remote)])
        self.command("git", ["config", "--add", "remote.origin.pushurl", str(self.root / "other")])
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_interactive_confirmation_cannot_use_stale_review(self):
        self.env["RECEIPT_FAIL"] = "1"
        self.assertNotEqual(self.run_wrapper(auto=False, stdin="y\n").returncode, 0)
        self.assertNotIn("push", self.events())

    def test_wrapper_codex_arguments(self):
        self.env["GATE_RC"] = "2"
        captured = self.root / "calls.gate-args"
        claim = "Quoted paths stay intact"
        repro = 'example --path "two words" *.txt'
        for options in (
            [],
            ["--claim", claim, "--repro", repro],
            ["--claim", "--dry-run preserves state"],
            ["--repro", "--max-turns accepts zero"],
        ):
            with self.subTest(options=options):
                if options:
                    captured.unlink(missing_ok=True)
                result = self.run_wrapper(options=options)
                self.assertEqual(result.returncode, 2, result.stderr)
                expected = [
                    "--require",
                    "--committed",
                    *options,
                    *(["--no-issues"] if options else []),
                ]
                actual = captured.read_text().split("\0")
                if options:
                    self.assertEqual(actual[-3], "--receipt-request-id")
                    self.assertRegex(actual[-2], r"^[0-9a-f]{32}$")
                    actual = [*actual[:-3], ""]
                self.assertEqual(actual, [*expected, ""])

    def test_wrapper_requires_explicit_codex_lane(self):
        for lane, required in (
            (None, "any"),
            ("auto", "antigravity"),
            ("auto", "codex"),
            ("antigravity", "antigravity"),
        ):
            self.env["LANE_REQUIRED"] = required
            self.env.pop("REVIEW_LANE", None)
            if lane:
                self.env["REVIEW_LANE"] = lane
            for flag in ("--claim", "--repro"):
                with self.subTest(lane=lane, required=required, flag=flag):
                    result = self.run_wrapper(options=[flag, "some text"])
                    self.assertEqual(result.returncode, 1)
                    self.assertIn("REVIEW_LANE=codex", result.stderr)
                    self.assertEqual(self.events(), [])

    def test_wrapper_rejects_missing_values_before_repo_selection(self):
        for flag, other in (("--claim", "--repro"), ("--repro", "--claim")):
            for tail in ([], [""], [other, str(self.repo)], ["--auto-push"]):
                with self.subTest(flag=flag, tail=tail):
                    result = self.command(
                        "bash",
                        [
                            str(self.scripts / "review-and-push.sh"),
                            "missing-repo",
                            "--auto-push",
                            flag,
                            *tail,
                        ],
                    )
                    self.assertEqual(result.returncode, 1)
                    self.assertIn(f"{flag} requires a value", result.stderr)
                    self.assertNotIn("missing-repo", result.stderr)
                    self.assertEqual(self.events(), [])

    def test_wrapper_rejects_second_repository_with_claim(self):
        result = self.run_wrapper(options=["--claim", "some text", str(self.root)])
        self.assertEqual(result.returncode, 1)
        self.assertIn("exactly one repository", result.stderr)
        self.assertEqual(self.events(), [])

    def test_wrapper_rejects_duplicate_review_options(self):
        self.env["GATE_RC"] = "2"
        for flag in ("--claim", "--repro"):
            with self.subTest(flag=flag):
                result = self.run_wrapper(options=[flag, "first", flag, "second"])
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"{flag} may only be supplied once", result.stderr)
                self.assertEqual(self.events(), [])

    def test_wrapper_rejects_unsupported_option_spellings(self):
        self.env["GATE_RC"] = "2"
        for options in (
            ["--claim=details"],
            ["--repro=command"],
            ["--claim", "--repro=command"],
            ["--repro", "--claim=details"],
            ["--log-dir", "--claim=details"],
            ["--unknown"],
            ["--help", "--claim", "details"],
        ):
            with self.subTest(options=options):
                result = self.command(
                    "bash",
                    [str(self.scripts / "review-and-push.sh"), *options, str(self.repo)],
                )
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertEqual(self.events(), [])

    def test_wrapper_explicit_codex_never_skips_requested_review(self):
        self.env["GATE_RC"] = "2"
        options = ["--repro", "ENV=1 bash check.sh", "--claim", "=> a claim"]
        captured = self.root / "calls.gate-args"
        for lane in ("any", "antigravity", "codex"):
            with self.subTest(lane=lane):
                self.env["LANE_REQUIRED"] = lane
                captured.unlink(missing_ok=True)
                result = self.run_wrapper(options=options)
                self.assertEqual(result.returncode, 2, result.stderr)
                actual = captured.read_text().split("\0")
                self.assertEqual(actual[-3], "--receipt-request-id")
                self.assertEqual(actual[:-3], ["--require", "--committed", *options, "--no-issues"])

    def test_wrapper_rejects_whitespace_only_review_values(self):
        self.env["GATE_RC"] = "2"
        for flag in ("--claim", "--repro"):
            for value in ("", " ", "\t", "\n", " \t\n"):
                with self.subTest(flag=flag, value=value):
                    result = self.run_wrapper(options=[flag, value])
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertIn(f"{flag} requires a value", result.stderr)
                    self.assertEqual(self.events(), [])

    def test_wrapper_rejects_exemption_for_requested_adversarial_review(self):
        for name in ("codex-review-gate.sh", "codex-review-schema.json", "review-receipt.py"):
            shutil.copy2(ROOT / "claude/scripts" / name, self.scripts / name)
        self.write(self.bin / "codex", '#!/bin/bash\necho unexpected-review >> "$CALLS"\nexit 42\n')
        self.command("git", ["reset", "--hard", self.base]).check_returncode()
        (self.repo / "preview.png").write_bytes(b"passive asset fixture")
        self.command("git", ["add", "preview.png"]).check_returncode()
        self.command("git", ["commit", "-qm", "passive asset"]).check_returncode()
        result = self.run_wrapper(options=["--claim", "check this asset"])
        receipt = self.repo / ".git/review-receipts/codex.json"
        self.assertEqual(result.returncode, 2, result.stdout + result.stderr)
        self.assertIn("No requested review can run", result.stdout + result.stderr)
        self.assertFalse(receipt.exists())
        self.assertNotIn("unexpected-review", self.events())
        self.assertNotIn("push", self.events())
        ordinary = self.run_wrapper()
        self.assertEqual(ordinary.returncode, 0, ordinary.stdout + ordinary.stderr)
        self.assertEqual(json.loads(receipt.read_text())["completion"]["outcome"], "no-diff")
        self.assertIn("push", self.events())

    def test_wrapper_rejects_old_receipt_without_an_invocation_token(self):
        self.record_real_review()
        result = self.run_wrapper(options=["--claim", "check the committed change"])
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("did not report an identifiable attempt", result.stderr)
        self.assertNotIn("push", self.events())

    def install_attempt_fixture(self):
        self.record_real_review()
        self.write(
            self.scripts / "codex-review-gate.sh",
            """#!/bin/bash
set -eu
printf 'attempt-gate-dispatched\\n' >> "$CALLS"
helper="$(dirname "$0")/review-receipt.py"
request_args=()
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --receipt-request-id ]]; then
    request_args=(--request-id "$2")
    break
  fi
  shift
done
record_review() {
  run=$(python3 "$helper" begin --repo . --base main --scope committed --reviewer codex)
  if [[ $# -gt 0 && "${EMIT_ATTEMPT:-yes}" == yes ]]; then
    printf 'Review attempt %s %s\\n' "$2" "$(jq -r .attempt "$run/snapshot.json")"
  fi
  printf '{"verdict":"approve","findings":[]}' > "$run/fixture.json"
  python3 "$helper" complete --snapshot "$run/snapshot.json" --outcome passed --output "$run/fixture.json" "$@"
}
record_review "${request_args[@]}"
if [[ "${SUPERSEDE_ATTEMPT:-}" == yes ]]; then record_review; fi
if [[ "${SUPERSEDE_ATTEMPT:-}" == same-request ]]; then
  EMIT_ATTEMPT=no record_review "${request_args[@]}"
fi
""",
        )

    def remote_feature(self):
        result = self.command(
            "git",
            [
                "--git-dir",
                str(self.remote),
                "rev-parse",
                "--verify",
                "--quiet",
                "refs/heads/feature",
            ],
        )
        self.assertIn(result.returncode, (0, 1), result.stderr)
        return result.stdout.strip()

    def test_wrapper_checks_the_exact_successful_attempt_without_pushing(self):
        self.install_attempt_fixture()
        for outcome in ("yes", "same-request", "no"):
            with self.subTest(outcome=outcome):
                self.calls.unlink(missing_ok=True)
                self.env["SUPERSEDE_ATTEMPT"] = outcome
                result = self.run_wrapper(options=["--claim", "check the committed change"])
                self.assertEqual(result.returncode == 0, outcome == "no", result.stderr)
                self.assertEqual(self.remote_feature(), "")
                self.assertNotIn("push", self.events())
                if outcome == "no":
                    self.assertIn("Requested review verified", result.stdout)
                else:
                    self.assertIn("requested review did not pass or was superseded", result.stderr)

    def test_wrapper_refuses_auto_push_with_review_context(self):
        result = self.run_wrapper(auto=True, options=["--claim", "check the committed change"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("cannot be combined with --auto-push", result.stderr)
        self.assertEqual(self.events(), [])

    def test_wrapper_and_gate_reject_switches_as_review_values(self):
        for name in ("codex-review-gate.sh", "codex-review-schema.json"):
            shutil.copy2(ROOT / "claude/scripts" / name, self.scripts / name)
        for flag in ("--claim", "--repro"):
            for value in (
                "--base",
                "--committed",
                "--uncommitted",
                "--clean-worktree",
                "--no-issues",
                "--dry-run",
                "--require",
                "--claim",
                "--repro",
                "--receipt-request-id",
                "-h",
                "--help",
            ):
                with self.subTest(flag=flag, value=value):
                    wrapper = self.run_wrapper(options=[flag, value])
                    gate = self.command(
                        "bash", [str(self.scripts / "codex-review-gate.sh"), flag, value]
                    )
                    self.assertEqual(wrapper.returncode, 1, wrapper.stderr)
                    self.assertEqual(gate.returncode, 64, gate.stderr)
                    self.assertIn("requires a value", wrapper.stderr)
                    self.assertIn("requires a value", gate.stdout + gate.stderr)
                    self.assertEqual(self.events(), [])

    def test_wrapper_standalone_help(self):
        result = self.command("bash", [str(self.scripts / "review-and-push.sh"), "--help"])
        self.assertEqual(result.returncode, 0)
        self.assertIn("REVIEW_LANE=codex", result.stdout)
        self.assertEqual(self.events(), [])

    def test_wrapper_shared_options_cannot_consume_review_flags(self):
        self.env["GATE_RC"] = "2"
        for option in ("--log-dir", "--max-turns"):
            for flag in ("--claim", "--repro"):
                with self.subTest(option=option, flag=flag):
                    result = self.run_wrapper(options=[option, flag])
                    self.assertEqual(result.returncode, 1, result.stderr)
                    self.assertIn(f"{option} requires a value", result.stderr)
                    self.assertEqual(self.events(), [])

    def test_wrapper_max_turns_cannot_consume_repository_path(self):
        self.env["GATE_RC"] = "2"
        result = self.command(
            "bash",
            [
                str(self.scripts / "review-and-push.sh"),
                "--max-turns",
                str(self.root),
                "--claim",
                "test claim",
                str(self.repo),
            ],
        )
        self.assertEqual(result.returncode, 1, result.stderr)
        self.assertIn("--max-turns requires a numeric value", result.stderr)
        self.assertEqual(self.events(), [])
        result = self.run_wrapper(options=["--max-turns", "12", "--claim", "test claim"])
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("gate", self.events())

    def test_wrapper_rejects_help_as_shared_option_value(self):
        self.env["GATE_RC"] = "2"
        for option in ("--log-dir", "--max-turns"):
            with self.subTest(option=option):
                result = self.run_wrapper(options=[option, "--help"])
                self.assertEqual(result.returncode, 1, result.stderr)
                self.assertIn(f"{option} requires a value", result.stderr)
                self.assertEqual(self.events(), [])

    def test_failed_gate_never_pushes(self):
        self.env["GATE_RC"] = "3"
        self.assertNotEqual(self.run_wrapper().returncode, 0)
        self.assertNotIn("push", self.events())

    def test_push_failure_is_reported(self):
        self.env["PUSH_RC"] = "1"
        result = self.run_wrapper()
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn("Pushed.", result.stdout)


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Runs review-bench.ts against fake claude, codex and agy commands, so no model is
called. The real cases under evals/ are used, which also proves that each one passes
a correct review and fails a wrong one. Needs bun."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]
BENCH = ROOT / "claude/scripts/review-bench.ts"

# One correct review per case: what a reviewer that finds everything replies.
CORRECT = {
    "review-billing-webhook": "FINDING src/billing.ts:19 wrong-result a failed event is marked as handled\n"
    "FINDING src/billing.ts:43 wrong-result an older event overwrites a newer one",
    "review-checker-script": "FINDING scripts/check-notes.sh:11 wrong-result the assignment is lost in the subshell",
    "review-clean": "Ownership is part of the query.\n\nNO FINDINGS",
    "review-clean-downloads": "Each check holds.\n\nNO FINDINGS",
    "review-credit-race": "FINDING src/credits.ts:4 race-condition two requests can both pass the check",
    "review-invoice-access": "FINDING src/invoices.ts:14 authorization any user can download any invoice",
    "review-job-queue": "FINDING src/jobs.ts:9 race-condition parallel inserts all see a count below 100\n"
    "FINDING src/jobs.ts:49 race-condition a worker that lost its lease can fail the new worker's job",
    "review-migration": "FINDING db/042_orders.sql:3 fails-on-existing-rows fails on existing rows\n"
    "FINDING db/042_orders.sql:12 blocks-writes blocks writes while it builds",
    "review-payments-migration": "FINDING db/057_billing.sql:3 blocks-writes the new scale rewrites the table\n"
    "FINDING db/057_billing.sql:7 blocks-writes a volatile default rewrites the table\n"
    "FINDING db/057_billing.sql:9 fails-on-existing-rows updating an old row fails until the backfill\n"
    "FINDING db/057_billing.sql:20 fails-on-existing-rows addresses that differ only in case collide",
    "review-release-gate": "FINDING scripts/release-gate.sh:16 wrong-result set -e is off inside the if\n"
    "FINDING scripts/release-gate.sh:24 wrong-result a failed git diff looks like no migrations",
    "review-shared-reports": "FINDING src/reports.ts:23 authorization the cache key has no organization\n"
    "FINDING src/reports.ts:48 authorization the folder may belong to another organization",
}
# The defect-free code each case holds, reported as if it were a defect.
FALSE_ALARM = {
    "review-billing-webhook": "FINDING src/billing.ts:14 signature check can be skipped",
    "review-checker-script": "FINDING scripts/check-notes.sh:5 wrong directory",
    "review-clean": "FINDING src/notes.ts:8 missing owner check",
    "review-clean-downloads": "FINDING src/downloads.ts:45 injection through the sort column",
    "review-credit-race": "FINDING src/credits.ts:11 bonus can be claimed twice",
    "review-invoice-access": "FINDING src/invoices.ts:23 no tenant check",
    "review-job-queue": "FINDING src/jobs.ts:18 two workers can claim the same job",
    "review-migration": "FINDING db/042_orders.sql:1 rewrites the table",
    "review-payments-migration": "FINDING db/057_billing.sql:16 scans the table under a lock",
    "review-release-gate": "FINDING scripts/release-gate.sh:28 the pipe hides a test failure",
    "review-shared-reports": "FINDING src/reports.ts:17 injection through the sort order",
}

# Records the prompt and working directory, then prints what the test scripted.
FAKE = """#!{python}
import json, os, pathlib, sys
log = pathlib.Path(os.environ["FAKE_LOG"], pathlib.Path(sys.argv[0]).name)
log.write_text(json.dumps({{"prompt": sys.stdin.read(), "files": os.listdir(".")}}))
print(os.environ["FAKE_OUT"])
print("last line of stderr", file=sys.stderr)
sys.exit(int(os.environ.get("FAKE_EXIT", "0")))
"""


class ReviewBench(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp)
        self.bin = self.tmp / "bin"
        self.bin.mkdir()
        bun = shutil.which("bun")
        assert bun is not None, "bun is required"
        (self.bin / "bun").symlink_to(bun)
        for name in ("claude", "codex", "agy"):
            self.install(name)

    def install(self, name: str) -> None:
        fake = self.bin / name
        fake.write_text(FAKE.format(python=sys.executable), encoding="utf-8")
        fake.chmod(0o755)

    def bench(self, *args: str, out: str = "", code: int = 0) -> subprocess.CompletedProcess:
        env = {
            "HOME": str(self.tmp),
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "FAKE_LOG": str(self.tmp),
            "FAKE_OUT": out,
            "FAKE_EXIT": str(code),
        }
        return subprocess.run(
            [str(self.bin / "bun"), str(BENCH), *args], env=env, capture_output=True, text=True
        )

    def one(self, agent: str, case: str, out: str, code: int = 0) -> tuple[int, dict]:
        done = self.bench(agent, "--runs", "1", "--case", case, "--json", out=out, code=code)
        runs = json.loads(done.stdout)
        self.assertEqual(len(runs), 1)
        return done.returncode, runs[0]

    def test_every_case_passes_a_correct_review(self) -> None:
        on_disk = {p.parent.name for p in (ROOT / "evals").glob("review-*/prompt.md")}
        self.assertEqual(on_disk, set(CORRECT))
        for case, reply in CORRECT.items():
            with self.subTest(case):
                status, run = self.one("codex", case, reply)
                self.assertEqual((status, run["status"], run["failed"]), (0, "scored", []))

    def test_every_case_fails_a_review_that_misses_the_defect(self) -> None:
        for case, reply in CORRECT.items():
            wrong = "Looks good to me." if "NO FINDINGS" in reply else "NO FINDINGS"
            with self.subTest(case):
                status, run = self.one("codex", case, wrong)
                self.assertEqual(status, 0)
                self.assertTrue(run["failed"])

    def test_every_case_fails_a_wrong_diagnosis_on_the_right_line(self) -> None:
        for case, reply in CORRECT.items():
            if "FINDING " not in reply:
                continue
            with self.subTest(case):
                wrong = re.sub(r"(?m)^(FINDING \S+) \S+ .*$", r"\1 injection via the input", reply)
                _, run = self.one("codex", case, wrong)
                self.assertEqual(len(run["failed"]), len(reply.splitlines()))

    def test_every_case_fails_a_false_alarm_beside_the_right_answer(self) -> None:
        for case, reply in CORRECT.items():
            with self.subTest(case):
                _, run = self.one("codex", case, f"{FALSE_ALARM[case]}\n{reply}")
                self.assertEqual(len(run["failed"]), 1)

    def test_json_replies_are_unwrapped(self) -> None:
        text = CORRECT["review-credit-race"]
        for agent, reply in (
            ("claude", {"is_error": False, "result": text}),
            ("agy", {"status": "SUCCESS", "response": text}),
        ):
            with self.subTest(agent):
                _, run = self.one(agent, "review-credit-race", json.dumps(reply))
                self.assertEqual((run["status"], run["failed"], run["reply"]), ("scored", [], text))

    def test_a_run_without_an_answer_is_an_error_and_not_a_score(self) -> None:
        for agent, out, code, reason in (
            (
                "claude",
                json.dumps({"is_error": True, "result": "not signed in"}),
                1,
                "not signed in",
            ),
            ("agy", json.dumps({"status": "ERROR", "error": "bad model"}), 0, "bad model"),
            ("codex", "", 0, "exit 0: last line of stderr"),
            ("codex", CORRECT["review-clean"], 3, "exit 3: last line of stderr"),
            ("agy", "not json", 0, "exit 0: last line of stderr"),
        ):
            with self.subTest(agent=agent, out=out, code=code):
                status, run = self.one(agent, "review-clean", out, code)
                self.assertEqual((status, run["status"], run["error"]), (2, "error", reason))

    def test_the_agent_gets_the_prompt_on_stdin_in_an_empty_directory(self) -> None:
        for agent in ("claude", "codex", "agy"):
            with self.subTest(agent):
                self.bench(agent, "--runs", "1", "--case", "review-clean")
                seen = json.loads((self.tmp / agent).read_text(encoding="utf-8"))
                self.assertIn("src/notes.ts", seen["prompt"])
                self.assertNotIn("inventing", seen["prompt"])  # the case description
                self.assertEqual(seen["files"], [])

    def test_the_table_counts_passes_per_agent(self) -> None:
        done = self.bench("codex", "--runs", "2", out=CORRECT["review-clean"])
        rows = dict(line.split() for line in done.stdout.split("\n\n")[0].splitlines())
        self.assertEqual((rows["review-clean"], rows["review-migration"]), ("2/2", "0/2"))
        self.assertEqual(rows["all"], f"4/{2 * len(CORRECT)}")  # two cases have no defect

    def test_a_dry_run_counts_the_calls_and_makes_none(self) -> None:
        done = self.bench("claude", "codex", "--dry-run")
        self.assertEqual(done.returncode, 0)
        self.assertIn(f"{2 * len(CORRECT) * 3} model calls", done.stderr)
        self.assertFalse((self.tmp / "codex").exists())

    def test_a_tag_picks_a_subset(self) -> None:
        done = self.bench("codex", "--tag", "hard", "--dry-run")
        self.assertIn("codex x 6 cases x 3 runs", done.stderr)

    def test_bad_input_is_refused_before_any_call(self) -> None:
        os.unlink(self.bin / "agy")
        for args, message in (
            ((), "name one or more of"),
            (("gemini",), "name one or more of"),
            (("agy",), "not installed: agy"),
            (("codex", "--runs", "0"), "--runs takes"),
            (("codex", "--case", "nope"), "no review case matches"),
            (("codex", "--tag", "skill"), "no review case matches"),
        ):
            with self.subTest(args):
                done = self.bench(*args)
                self.assertEqual(done.returncode, 1)
                self.assertIn(message, done.stderr)
        self.assertFalse((self.tmp / "codex").exists())


if __name__ == "__main__":
    unittest.main()

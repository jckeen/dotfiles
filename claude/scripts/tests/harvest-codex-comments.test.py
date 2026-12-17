#!/usr/bin/env python3
"""Exercise the per-PR consolidated harvest against a stateful fake gh; never contacts GitHub.

The fake keeps its issues in a JSON state file, so consecutive runs of the
script see what earlier runs filed, exactly as the workflow's close-time and
late-review runs see each other's issues on the real tracker.
"""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
SCRIPT = SCRIPTS / "harvest-codex-comments.sh"
BOT = "chatgpt-codex-connector[bot]"
LABEL_ERROR = {"resource": "Issue", "field": "labels", "code": "invalid"}
TITLE_ERROR = {"resource": "Issue", "field": "title", "code": "missing_field"}
PR_MARKER = "<!-- codex-review-pr:example/repo#1 -->"

GH = r"""#!/usr/bin/env python3
import json, os, pathlib, sys
args = sys.argv[1:]
config = json.loads(pathlib.Path(os.environ["HARVEST_FIXTURE"]).read_text())
state_path = pathlib.Path(os.environ["HARVEST_STATE"])
state = json.loads(state_path.read_text()) if state_path.exists() else {"issues": [], "next": 100}
VALUED = {"-X", "--method", "-f", "-F", "--jq", "-H", "--input"}
method, fields, jq, endpoint, i = "GET", [], None, None, 1
payload = None
while i < len(args):
    a = args[i]
    if a in VALUED:
        v = args[i + 1]
        if a in ("-X", "--method"):
            method = v
        elif a in ("-f", "-F"):
            fields.append(v)
        elif a == "--jq":
            jq = v
        elif a == "--input" and v == "-":
            payload = json.load(sys.stdin)
        i += 2
        continue
    if not a.startswith("-") and endpoint is None:
        endpoint = a
    i += 1
if (fields or payload is not None) and method == "GET" and endpoint != "graphql":
    method = "POST"
kv = {}
for f in fields:
    k, _, v = f.partition("=")
    kv.setdefault(k, []).append(v)
for k, v in (payload or {}).items():
    kv["labels[]" if k == "labels" else k] = v if isinstance(v, list) else [v]

def log(kind, **extra):
    with open(os.environ["HARVEST_POSTS"], "a") as fh:
        fh.write(json.dumps({"kind": kind, "method": method, "endpoint": endpoint,
                             "args": args, **extra}) + "\n")

def save():
    state_path.write_text(json.dumps(state))

def tsv(s):
    return s.replace("\\", "\\\\").replace("\t", "\\t").replace("\n", "\\n").replace("\r", "\\r")

def find(num):
    return next((x for x in state["issues"] if x["number"] == num), None)

base = "repos/example/repo/"
if endpoint.endswith("/comments") and "/pulls/" in endpoint:
    if config.get("comments_fail"):
        sys.exit(1)
    if "comments_raw" in config:
        sys.stdout.write(config["comments_raw"])
        sys.exit(config.get("comments_exit", 0))
    default = [{"id": 123, "path": "file.sh", "line": 1, "position": 1,
                "user": {"login": "chatgpt-codex-connector[bot]"}, "body": "Review finding"}]
    print(json.dumps(config.get("comments", default)))
elif endpoint == base + "pulls/1":
    print(config.get("title", "Fix the thing"))
elif "issues?" in endpoint:
    if config.get("prefetch_fail"):
        sys.exit(1)
    lines = [config["existing"]] if config.get("existing") else []
    # The REST list is newest-first (sort=created, direction=desc by default).
    for x in reversed(state["issues"]):
        lines.append("\t".join([str(x["number"]), x["state"], "-", tsv(x["body"])]))
    print("\n".join(lines))
elif endpoint == "graphql":
    print("\n".join(str(c) for c in config.get("resolved", [])))
elif endpoint == base + "issues" and method == "POST":
    labels = kv.get("labels[]", [])
    labeled = bool(labels)
    log("create", labeled=labeled, labels=labels, title=kv["title"][0], body=kv["body"][0])
    status = config.get("status", 201) if labeled else 201
    body = config.get("body") if labeled else None
    exit_code = config.get("exit", 0 if status == 201 else 1) if labeled else 0
    if config.get("reject_label") in labels:
        status, exit_code = 422, 1
        body = {"errors": [{"resource": "Label", "field": "name", "code": "invalid"}]}
    elif config.get("lose_codex_only") and labels == ["codex-finding"]:
        sys.exit(1)  # transport failure after the request: outcome unknown
    if status == 201 and exit_code == 0:
        num = state["next"]
        state["next"] += 1
        url = "https://example.test/issues/%d" % num
        state["issues"].append({"number": num, "state": "open", "body": kv["body"][0],
                                "labels": labels})
        save()
        if body is None or body == {}:
            body = {"html_url": url, "number": num}
    elif body is None:
        body = {}
    if "--include" in args and status is not None:
        sys.stdout.write(f"HTTP/2.0 {status} Response\r\nContent-Type: application/json\r\n\r\n")
    if jq is not None and status == 201:
        print(body["html_url"])
    else:
        print(body if isinstance(body, str) else json.dumps(body))
    sys.exit(exit_code)
elif endpoint.startswith(base + "issues/") and endpoint.endswith("/labels"):
    num = int(endpoint.split("/")[-2])
    log("label", number=num, labels=kv.get("labels[]", []))
    find(num)["labels"] += kv.get("labels[]", [])
    save()
    print("[]")
elif endpoint.startswith(base + "issues/") and method == "PATCH":
    num = int(endpoint.split("/")[-1])
    log("patch", number=num, fields=kv)
    issue = find(num)
    if "body" in kv:
        issue["body"] = kv["body"][0]
    if "state" in kv:
        issue["state"] = kv["state"][0]
    save()
    print(json.dumps({"html_url": "https://example.test/issues/%d" % num}))
elif endpoint.startswith(base + "issues/") and method == "GET":
    if config.get("get_body_fail"):
        sys.exit(1)
    issue = find(int(endpoint.split("/")[-1]))
    if jq and "labels" in jq:
        print("\n".join(issue["labels"]))
    else:
        print(config.get("live_body", issue["body"]))
else:
    raise SystemExit("Unexpected gh call: " + repr(args))
"""


def comment(cid, path="file.sh", line=1, body="Review finding", **extra):
    return {
        "id": cid,
        "path": path,
        "line": line,
        "position": 1,
        "user": {"login": BOT},
        "body": body,
        **extra,
    }


class Harness:
    def __init__(self, root):
        self.root = Path(root)
        gh = self.root / "gh"
        gh.write_text(GH)
        gh.chmod(0o755)
        self.fixture = self.root / "fixture.json"
        self.state = self.root / "state.json"
        self.posts = self.root / "posts.jsonl"

    def run(self, *extra, script=SCRIPT, cdpath="", startup=None, timeout=30, **config):
        """Run the script once; return (write calls made by THIS run, result)."""
        budget = config.pop("budget", 60000)
        self.fixture.write_text(json.dumps(config))
        if self.posts.exists():
            self.posts.unlink()
        env = {
            **os.environ,
            "PATH": str(self.root) + os.pathsep + os.environ["PATH"],
            "CDPATH": cdpath,
            "REAL_JQ": shutil.which("jq"),
            "HARVEST_FIXTURE": str(self.fixture),
            "HARVEST_STATE": str(self.state),
            "HARVEST_POSTS": str(self.posts),
            "HARVEST_BODY_BUDGET": str(budget),
        }
        if startup:
            env["BASH_ENV"] = str(startup)
        result = subprocess.run(
            ["bash", "--", str(script), "--repo", "example/repo", "--pr", "1", *extra],
            env=env,
            cwd=self.root,
            capture_output=True,
            text=True,
            timeout=timeout,
        )
        if result.returncode != 0:
            raise AssertionError(result.stderr)
        calls = (
            [json.loads(line) for line in self.posts.read_text().splitlines()]
            if self.posts.exists()
            else []
        )
        return calls, result

    def issues(self):
        return json.loads(self.state.read_text())["issues"] if self.state.exists() else []

    def seed(self, *issues):
        self.state.write_text(json.dumps({"issues": list(issues), "next": 100}))


class HarvestTests(unittest.TestCase):
    def harness(self):
        temp = tempfile.TemporaryDirectory(prefix="harvest-test-")
        self.addCleanup(temp.cleanup)
        return Harness(temp.name)

    # ── issue creation transport (label retry semantics) ─────────────────
    def run_case(self, status, body, *, extra=(), **config):
        return self.harness().run(*extra, status=status, body=body, **config)

    def test_success_creates_once(self):
        calls, result = self.run_case(201, {"html_url": "https://example.test/issues/1"})
        self.assertEqual([c["labeled"] for c in calls], [True])
        self.assertIn("filed: https://example.test/issues/1", result.stdout)

    def test_label_validation_retries_unlabeled(self):
        for error in [LABEL_ERROR, {"resource": "Label", "field": "name", "code": "invalid"}]:
            with self.subTest(error=error):
                calls, result = self.run_case(
                    422, {"message": "Validation Failed", "errors": [error]}
                )
                self.assertEqual([c["labeled"] for c in calls], [True, False])
                self.assertIn("filed: https://example.test/issues/100", result.stdout)

    def test_ambiguous_or_other_failure_never_retries(self):
        cases = [
            (None, "", {}),
            (201, {"html_url": "https://example.test/issues/1"}, {"exit": 1}),
            (403, {"errors": [LABEL_ERROR]}, {}),
            (422, {"errors": [TITLE_ERROR]}, {}),
            (422, {"errors": [LABEL_ERROR, TITLE_ERROR]}, {}),
            (422, {"message": "Validation Failed"}, {}),
            (422, {"errors": []}, {}),
            (422, "truncated json", {}),
            (None, {"status": "422", "errors": [LABEL_ERROR]}, {}),
        ]
        for status, body, config in cases:
            with self.subTest(status=status, body=body, config=config):
                calls, result = self.run_case(status, body, **config)
                self.assertEqual([c["labeled"] for c in calls], [True])
                self.assertIn("could not file", result.stderr)
                self.assertIn("0 new item(s) tracked, 1 left for the next run", result.stdout)

    def test_dry_run_and_existing_marker_never_post(self):
        for config in [
            {"extra": ["--dry-run"]},
            {"existing": "7\topen\t-\t<!-- codex-comment-id:example/repo#1:123 -->"},
        ]:
            with self.subTest(config=config):
                calls, _ = self.run_case(201, {}, **config)
                self.assertEqual(calls, [])

    # ── #556: one consolidated issue per PR ──────────────────────────────
    def test_one_issue_per_pr_with_full_comment_bodies(self):
        long_body = (
            "**<sub><sub>![P1 Badge](https://img.shields.io/badge/P1-orange)</sub></sub>"
            "  Quote the path**\n\n" + "x" * 400 + "\n\nSecond paragraph survives."
        )
        comments = [
            comment(123, body=long_body),
            comment(456, path="lib/other.py", line=42, body="![P2 Badge](x) Minor nit"),
            comment(789, body="Outdated", line=None),
        ]
        h = self.harness()
        calls, result = h.run(comments=comments, title="Add the widget")
        self.assertEqual([c["kind"] for c in calls], ["create"], result.stderr)
        create = calls[0]
        self.assertEqual(create["title"], "Codex review of #1: Add the widget")
        body = create["body"]
        self.assertIn("x" * 400, body)  # full body, not a 200/280-char excerpt
        self.assertIn("Second paragraph survives.", body)
        self.assertIn("- [ ] **[P1]** `file.sh:1`", body)
        self.assertIn("- [ ] **[P2]** `lib/other.py:42`", body)
        self.assertIn("https://github.com/example/repo/pull/1#discussion_r123", body)
        self.assertIn("<!-- codex-comment-id:example/repo#1:123 -->", body)
        self.assertIn("<!-- codex-comment-id:example/repo#1:456 -->", body)
        self.assertNotIn("codex-comment-id:example/repo#1:789", body)  # outdated skipped
        self.assertIn(PR_MARKER, body)
        self.assertEqual(len(h.issues()), 1)

    def test_rerun_is_idempotent_and_new_comments_append(self):
        """The workflow's close-time and late-review runs use the same script:
        whichever runs second must neither re-file nor duplicate items."""
        h = self.harness()
        first = [comment(123)]
        calls, _ = h.run(comments=first)
        self.assertEqual([c["kind"] for c in calls], ["create"])
        calls, result = h.run(comments=first)  # a later run, nothing new
        self.assertEqual(calls, [], result.stdout)
        later = first + [comment(456, body="Late finding\nwith two lines")]
        calls, _ = h.run(comments=later)  # a comment landed after the first harvest
        self.assertEqual([c["kind"] for c in calls], ["patch"])
        self.assertEqual(calls[0]["number"], 100)
        self.assertNotIn("state", calls[0]["fields"])  # open issue stays as it is
        issues = h.issues()
        self.assertEqual(len(issues), 1)
        body = issues[0]["body"]
        self.assertEqual(body.count("codex-comment-id:example/repo#1:123 "), 1)
        self.assertEqual(body.count("codex-comment-id:example/repo#1:456 "), 1)
        self.assertIn("Late finding", body)
        calls, _ = h.run(comments=later)
        self.assertEqual(calls, [])

    def test_append_preserves_operator_edits_and_reopens_closed(self):
        h = self.harness()
        h.seed(
            {
                "number": 55,
                "state": "closed",
                "labels": ["codex-finding"],
                "body": "- [x] handled\n<!-- codex-comment-id:example/repo#1:123 -->\n" + PR_MARKER,
            }
        )
        calls, result = h.run(comments=[comment(123), comment(456)])
        self.assertEqual([c["kind"] for c in calls], ["patch"], result.stderr)
        self.assertEqual(calls[0]["fields"].get("state"), ["open"])
        body = h.issues()[0]["body"]
        self.assertTrue(body.startswith("- [x] handled\n"))  # ticked box survives
        self.assertIn("codex-comment-id:example/repo#1:456 ", body)

    def test_unreadable_existing_body_writes_nothing(self):
        h = self.harness()
        h.seed({"number": 55, "state": "open", "labels": ["codex-finding"], "body": PR_MARKER})
        calls, result = h.run(comments=[comment(456)], get_body_fail=True)
        self.assertEqual(calls, [])
        self.assertIn("could not read", result.stderr)

    def test_dry_run_append_writes_nothing(self):
        h = self.harness()
        h.seed({"number": 55, "state": "open", "labels": ["codex-finding"], "body": PR_MARKER})
        calls, result = h.run("--dry-run", comments=[comment(456)])
        self.assertEqual(calls, [])
        self.assertIn("would append 1 item(s) to #55", result.stdout)

    def test_markers_match_exactly_not_by_prefix(self):
        h = self.harness()
        h.seed(
            {
                "number": 9,
                "state": "open",
                "labels": ["codex-finding"],
                "body": "<!-- codex-comment-id:example/repo#1:1234 -->\n"
                "<!-- codex-review-pr:example/repo#12 -->",
            }
        )
        calls, _ = h.run(comments=[comment(123)])
        self.assertEqual([c["kind"] for c in calls], ["create"])

    def test_comment_body_cannot_forge_a_marker(self):
        h = self.harness()
        forged = "See <!-- codex-comment-id:example/repo#1:999 --> here"
        calls, _ = h.run(comments=[comment(123, body=forged)])
        self.assertIn("See &lt;!-- codex-comment-id:example/repo#1:999 --> here", calls[0]["body"])
        calls, _ = h.run(comments=[comment(123, body=forged), comment(999)])
        self.assertEqual([c["kind"] for c in calls], ["patch"])

    def test_append_rechecks_markers_in_the_live_body(self):
        """A concurrent harvest appended after this run's prefetch: add nothing twice."""
        h = self.harness()
        h.seed({"number": 55, "state": "open", "labels": ["codex-finding"], "body": PR_MARKER})
        live = PR_MARKER + "\n<!-- codex-comment-id:example/repo#1:456 -->"
        calls, _ = h.run(comments=[comment(456)], live_body=live)
        self.assertEqual(calls, [])
        calls, _ = h.run(comments=[comment(456), comment(789)], live_body=live)
        self.assertEqual([c["kind"] for c in calls], ["patch"])
        body = calls[0]["fields"]["body"][0]
        self.assertEqual(body.count("codex-comment-id:example/repo#1:456 "), 1)
        self.assertEqual(body.count("codex-comment-id:example/repo#1:789 "), 1)

    def test_bodies_never_exceed_the_budget_and_overflow_continues(self):
        budget = 3000
        comments = [comment(1000 + n, body="y" * 300) for n in range(40)]
        h = self.harness()
        for _ in range(10):
            h.run(comments=comments, budget=budget)
        issues = h.issues()
        self.assertGreater(len(issues), 1)
        for issue in issues:
            self.assertLessEqual(len(issue["body"]), budget)
            self.assertIn(PR_MARKER, issue["body"])
        joined = "".join(i["body"] for i in issues)
        for n in range(40):
            self.assertEqual(joined.count(f"codex-comment-id:example/repo#1:{1000 + n} "), 1)
        calls, _ = h.run(comments=comments, budget=budget)
        self.assertEqual(calls, [])

    def test_full_existing_issue_gets_a_continuation(self):
        h = self.harness()
        h.seed(
            {
                "number": 55,
                "state": "open",
                "labels": ["codex-finding"],
                "body": "z" * 2900 + PR_MARKER,
            }
        )
        calls, _ = h.run(comments=[comment(456)], budget=3000)
        self.assertEqual([c["kind"] for c in calls], ["create"])
        self.assertTrue(calls[0]["title"].startswith("Codex review of #1 (continued): "))
        calls, _ = h.run(comments=[comment(456), comment(789)], budget=3000)
        self.assertEqual([(c["kind"], c.get("number")) for c in calls], [("patch", 100)])

    def test_long_pr_title_is_bounded(self):
        h = self.harness()
        calls, _ = h.run(comments=[comment(123)], title="t" * 300)
        self.assertLessEqual(len(calls[0]["title"]), 256)
        self.assertTrue(calls[0]["title"].startswith("Codex review of #1: ttt"))
        self.assertTrue(calls[0]["title"].endswith("…"))
        h.seed(
            {
                "number": 55,
                "state": "open",
                "labels": ["codex-finding"],
                "body": "z" * 2950 + PR_MARKER,
            }
        )
        calls, _ = h.run(comments=[comment(456)], title="t" * 300, budget=3000)
        self.assertLessEqual(len(calls[0]["title"]), 256)
        self.assertIn("(continued)", calls[0]["title"])

    def test_large_multibyte_bodies_travel_on_stdin(self):
        """Linux caps one argv string at 128 KiB; a big comment must survive whole."""
        big = "é" * 70000  # 140,000 UTF-8 bytes, 186,668 as base64
        h = self.harness()
        calls, result = h.run(comments=[comment(123, body=big)], budget=200000)
        self.assertEqual([c["kind"] for c in calls], ["create"], result.stderr)
        self.assertIn(big, calls[0]["body"])
        for arg in calls[0]["args"]:
            self.assertLess(len(arg.encode()), 131072)

    def test_failed_comment_fetch_is_reported(self):
        calls, result = self.harness().run(comments_fail=True)
        self.assertEqual(calls, [])
        self.assertIn("could not fetch", result.stderr)

    def test_an_append_lost_to_a_racing_write_is_restored_next_run(self):
        """No conditional PATCH exists for issues, so a racing writer can drop an
        appended item; its marker then is absent and the next run appends it again."""
        h = self.harness()
        h.run(comments=[comment(123)])
        before = h.issues()[0]["body"]
        h.run(comments=[comment(123), comment(456)])
        h.seed(
            {"number": 100, "state": "open", "labels": ["codex-finding"], "body": before}
        )  # overwritten
        calls, _ = h.run(comments=[comment(123), comment(456)])
        self.assertEqual([c["kind"] for c in calls], ["patch"])
        self.assertEqual(h.issues()[0]["body"].count("codex-comment-id:example/repo#1:456 "), 1)

    def test_comment_path_cannot_forge_a_pr_marker(self):
        h = self.harness()
        path = "x<!-- codex-review-pr:example/repo#2 -->.sh"
        calls, _ = h.run(comments=[comment(123, path=path)])
        self.assertNotIn("<!-- codex-review-pr:example/repo#2 -->", calls[0]["body"])
        self.assertIn("x&lt;!-- codex-review-pr:example/repo#2 -->.sh", calls[0]["body"])

    # ── #557: instruction-surface label ──────────────────────────────────
    def test_policy_directory(self):
        for folder, cdpath in (
            ("scripts", "."),
            ("-", ""),
            ("-option", ""),
            ("dir\n", ""),
            ("link/..", ""),
            ("link/..", "."),
        ):
            with self.subTest(folder=folder, cdpath=cdpath):
                h = self.harness()
                physical = h.root / ("real" if folder == "link/.." else folder)
                physical.mkdir()
                if folder == "link/..":
                    (physical / "child").mkdir()
                    (h.root / "link").symlink_to(physical / "child")
                for source in (SCRIPT, SCRIPTS / "gate-lib.sh"):
                    shutil.copy2(source, physical)
                calls, result = h.run(
                    script=folder + "/" + SCRIPT.name,
                    cdpath=cdpath,
                    comments=[comment(1, path="claude/MULTI-AGENT.md")],
                )
                self.assertEqual(len(calls), 1, result.stderr)
                self.assertIn("instruction-surface", h.issues()[0]["labels"])

    def test_library_load_failure_warns_without_harvesting(self):
        for failure in (
            "exit 0",
            "exit 7",
            "return 1",
            "set +e; return 1",
            "false\n:",
            "if (",
            "fifo",
            "directory",
        ):
            with self.subTest(failure=failure):
                h = self.harness()
                script = shutil.copy2(SCRIPT, h.root)
                library = h.root / "gate-lib.sh"
                if failure == "fifo":
                    os.mkfifo(library)
                elif failure == "directory":
                    library.mkdir()
                else:
                    library.write_text('gate_issue_prefetch() { GATE_ISSUE_INDEX=""; }\n' + failure)
                calls, result = h.run("--quiet", script=script, timeout=5)
                self.assertEqual(calls, [])
                self.assertEqual(result.stderr.count("could not load gate-lib.sh"), 1)

    def test_partial_policy_install(self):
        h = self.harness()
        script = shutil.copy2(SCRIPT, h.root)
        calls, result = h.run(script=script)
        self.assertEqual(calls, [])
        self.assertIn("could not load", result.stderr)
        # An older installation has issue prefetch but no shared classifier.
        (h.root / "gate-lib.sh").write_text('gate_issue_prefetch() { GATE_ISSUE_INDEX=""; }\n')
        calls, result = h.run(script=script)
        self.assertEqual(len(calls), 1, result.stderr)
        self.assertIn("instruction-surface", h.issues()[0]["labels"])

    def test_failed_policy_lookup_requires_human_review(self):
        h = self.harness()
        script = shutil.copy2(SCRIPT, h.root)
        (h.root / "gate-lib.sh").write_text(
            'gate_issue_prefetch() { GATE_ISSUE_INDEX=""; }\n'
            "gate_codex_instruction_surface() { return 2; }\n"
        )
        calls, result = h.run(script=script)
        self.assertEqual(len(calls), 1, result.stderr)
        self.assertIn("instruction-surface", h.issues()[0]["labels"])

    def test_unavailable_dedup_never_writes(self):
        for library in (
            "GATE_ISSUE_INDEX=''",
            "gate_issue_prefetch() { exit 0; }",
            'gate_issue_prefetch() { GATE_ISSUE_INDEX=""; }\n'
            "gate_codex_instruction_surface() { exit 7; }",
            "gate_issue_prefetch() { return 1; }",
            "gate_issue_prefetch() { :; }",
        ):
            with self.subTest(library=library):
                h = self.harness()
                script = shutil.copy2(SCRIPT, h.root)
                (h.root / "gate-lib.sh").write_text(library + "\n")
                calls, result = h.run(script=script)
                self.assertEqual(calls, [])
                self.assertIn("could not", result.stderr)
        calls, result = self.harness().run(prefetch_fail=True)
        self.assertEqual(calls, [])
        self.assertIn("could not pre-fetch", result.stderr)

    def test_partial_install_rejects_stale_dedup(self):
        for inherited, library in (
            ('gate_issue_prefetch() { GATE_ISSUE_INDEX=""; }\nreadonly -f gate_issue_prefetch', ""),
            ('readonly GATE_ISSUE_INDEX=""', "gate_issue_prefetch() { :; }"),
        ):
            with self.subTest(inherited=inherited):
                h = self.harness()
                script = shutil.copy2(SCRIPT, h.root)
                (h.root / "gate-lib.sh").write_text(library + "\n")
                startup = h.root / "startup"
                startup.write_text(inherited + "\n")
                calls, result = h.run(script=script, startup=startup)
                self.assertEqual(calls, [])
                self.assertIn("could not", result.stderr)

    def test_missing_line_anchors_abort_before_writes(self):
        for key in ("line", "position"):
            with self.subTest(missing=key):
                row = comment(2)
                del row[key]
                calls, result = self.harness().run(comments=[comment(1), row])
                self.assertEqual(calls, [])
                self.assertIn("could not", result.stderr)
        file_comment = comment(3, subject_type="file")
        del file_comment["line"], file_comment["position"]
        calls, result = self.harness().run(comments=[file_comment])
        self.assertEqual(len(calls), 1, result.stderr)
        self.assertIn("codex-comment-id:example/repo#1:3", calls[0]["body"])

    def test_path_boundaries(self):
        for path, guarded in (
            ("notes\nclaude/MULTI-AGENT.md", False),
            ("claude/MULTI-AGENT.md\n", False),
            ("notes\n/claude/MULTI-AGENT.md", True),
            ("\r\t/AGENTS.md", True),
            ("AGENTS.md\r", False),
            ("x\U0001f600", False),
            (r"x\udcff", False),
            ("notes\\nclaude/MULTI-AGENT.md", False),
        ):
            with self.subTest(path=path):
                calls, result = self.harness().run(comments=[comment(1, path=path)])
                self.assertEqual(len(calls), 1, result.stderr)
                self.assertEqual("instruction-surface" in calls[0]["labels"], guarded)
                display = re.sub(r"[\r\n\t]", " ", path).replace("\\", "\\\\")
                self.assertIn(f"`{display}:1`", calls[0]["body"])

    def test_incomplete_comment_pages(self):
        page = json.dumps([comment(1)])
        for bad in [
            "",
            "{}",
            page + "\n{",
            *(
                page + "\n" + json.dumps([comment(2, path=path)])
                for path in (
                    None,
                    "",
                    1,
                    False,
                    {},
                    "AGENTS.md\0extra",
                    "x\udcff",
                    "x\ufffd",
                    "x\ud800",
                )
            ),
        ]:
            with self.subTest(bad=bad):
                calls, result = self.harness().run(comments_raw=bad)
                self.assertEqual(calls, [])
                self.assertIn("could not", result.stderr)
                self.assertNotIn("no " + BOT, result.stdout)
        calls, result = self.harness().run(comments_raw=page, comments_exit=1)
        self.assertEqual(calls, [])
        self.assertIn("could not fetch", result.stderr)
        h = self.harness()
        pages = page + "\n[]\n" + json.dumps([comment(2, path="AGENTS.md")])
        calls, _ = h.run(comments_raw=pages)
        self.assertIn("instruction-surface", calls[0]["labels"])
        self.assertIn("file.sh:1", calls[0]["body"])
        self.assertIn("AGENTS.md:1", calls[0]["body"])
        self.assertEqual(h.run(comments_raw=pages)[0], [])
        calls, result = self.harness().run(comments=[])
        self.assertEqual(calls, [])
        self.assertIn("no " + BOT, result.stdout)

    def test_invalid_member_aborts_all_pages(self):
        page = json.dumps([comment(1)]) + "\n"
        for member in [
            None,
            False,
            {},
            {"user": None},
            {k: v for k, v in comment(2).items() if k != "user"},
            *(comment(2, user=u) for u in [[], {}, {"login": 1}, {"login": ""}, {"login": "x\n"}]),
            comment("2"),
            comment(0),
            comment(2.5),
            comment(2, body=None),
            comment(2, body={}),
            comment(2, line=False),
            comment(2, position="1"),
            comment(2, original_line=[]),
            comment(2, subject_type="thread"),
        ]:
            with self.subTest(member=member):
                calls, result = self.harness().run(comments_raw=page + json.dumps([member]))
                self.assertEqual(calls, [])
                self.assertIn("could not fetch", result.stderr)

    def test_nullable_authors_and_anchors(self):
        calls, result = self.harness().run(
            comments=[
                comment(1, user=None),
                comment(2, user={"login": "human"}),
                comment(3, line=None, original_line=3, position=None, subject_type="line"),
                comment(4, line=None, original_line=None, position=None, subject_type="file"),
            ]
        )
        self.assertEqual(len(calls), 1, result.stderr)
        self.assertIn("skipping outdated comment 3", result.stdout)
        self.assertEqual(
            re.findall(r"codex-comment-id:example/repo#1:(\d+)", calls[0]["body"]), ["4"]
        )

    def test_incomplete_comment_decode(self):
        for fault in ('"$REAL_JQ" "$@"; exit 9', """ "$REAL_JQ" "$@" | sed '$d'"""):
            with self.subTest(fault=fault):
                h = self.harness()
                jq = h.root / "jq"
                jq.write_text("#!/bin/sh\n" + fault + "\n")
                jq.chmod(0o755)
                calls, result = h.run(comments=[comment(1), comment(2, path="AGENTS.md")])
                self.assertEqual(calls, [])
                self.assertIn("could not", result.stderr)
                self.assertNotIn("no " + BOT, result.stdout)

    def test_instruction_surface_label(self):
        cases = [
            ("AGENTS.md", True),
            ("agents/skills/x/SKILL.md", True),
            ("claude/skills/x/SKILL.md", True),
            ("antigravity/skills/y/SKILL.md", True),
            ("claude/agents", True),
            ("nested/claude/agents/repo-scout.md", True),
            ("claude/AgentPack.md", True),
            ("claude/AGENTPACK.yaml", True),
            ("claude/agentpack-meta.json", True),
            ("claude/MULTI-AGENT.md", True),
            (".claude/agentpack-meta.json", True),
            (".claude/MULTI-AGENT.md", True),
            ("nested/claude/agentpack-meta.json", True),
            ("nested/claude/MULTI-AGENT.md", True),
            ("agents/canon", True),
            ("agents/canon/CANON.md", True),
            ("nested/agents/canon/fragments/shared.md", True),
            (".agents/canon", True),
            (".agents/canon/fragments/shared.md", True),
            ("claude/agentpack-meta.json.old", False),
            ("claude/MULTI-AGENT.md.bak", False),
            ("claude/notes/MULTI-AGENT.md", False),
            ("agents/canonical/notes.md", False),
            ("agents/notes/canon.md", False),
            ("other/agentpack-meta.json", False),
            ("claude/CLAUDE.md", True),
            ("antigravity", True),
            ("antigravity/GEMINI.md", True),
            ("claude/scripts/common.sh", True),
            ("claude/agents/notes/repo-scout.md", False),
            ("claude/scripts/common.sh.bak", False),
            ("claude/skillset/notes.md", False),
            ("claude/scripts/foo.sh", False),
        ]
        for path, expected in cases:
            with self.subTest(path=path):
                calls, _ = self.harness().run(comments=[comment(123, path=path)])
                self.assertEqual(len(calls), 1)
                self.assertIn("codex-finding", calls[0]["labels"])
                self.assertEqual("instruction-surface" in calls[0]["labels"], expected)

    def test_instruction_surface_label_added_on_append(self):
        h = self.harness()
        h.seed({"number": 55, "state": "open", "labels": ["codex-finding"], "body": PR_MARKER})
        calls, _ = h.run(comments=[comment(456, path="AGENTS.md")])
        self.assertEqual([c["kind"] for c in calls], ["patch", "label"])
        self.assertEqual(calls[1]["labels"], ["instruction-surface"])

    def test_failed_label_is_repaired_on_a_later_run(self):
        h = self.harness()
        h.seed(
            {
                "number": 55,
                "state": "open",
                "labels": ["codex-finding"],
                "body": PR_MARKER + "\n<!-- codex-comment-id:example/repo#1:456 -->",
            }
        )
        calls, _ = h.run(comments=[comment(456, path="AGENTS.md")])
        self.assertEqual([c["kind"] for c in calls], ["label"])
        calls, _ = h.run(comments=[comment(456, path="AGENTS.md")])
        self.assertEqual(calls, [])

    def test_failed_label_is_repaired_after_the_comment_goes_obsolete(self):
        # The comment was filed but its label write failed; it has since gone
        # outdated or its thread was resolved. The repair must still happen.
        tracked = PR_MARKER + "\n<!-- codex-comment-id:example/repo#1:456 -->"
        for case, extra in (
            ("outdated", {"comments": [comment(456, path="AGENTS.md", line=None)]}),
            ("resolved", {"comments": [comment(456, path="AGENTS.md")], "resolved": [456]}),
        ):
            with self.subTest(case):
                h = self.harness()
                h.seed(
                    {"number": 55, "state": "open", "labels": ["codex-finding"], "body": tracked}
                )
                calls, _ = h.run(**extra)
                self.assertEqual(
                    [(c["kind"], c["labels"]) for c in calls], [("label", ["instruction-surface"])]
                )

    def test_untracked_obsolete_surface_comment_does_not_label(self):
        # Never filed, so it must not pull an existing PR issue into review.
        for case, extra in (
            ("outdated", {"comments": [comment(456, path="AGENTS.md", line=None)]}),
            ("resolved", {"comments": [comment(456, path="AGENTS.md")], "resolved": [456]}),
        ):
            with self.subTest(case):
                h = self.harness()
                h.seed(
                    {"number": 55, "state": "open", "labels": ["codex-finding"], "body": PR_MARKER}
                )
                calls, _ = h.run(**extra)
                self.assertEqual(calls, [])

    def test_rejected_surface_label_keeps_codex_finding(self):
        h = self.harness()
        calls, _ = h.run(
            comments=[comment(123, path="AGENTS.md")], reject_label="instruction-surface"
        )
        self.assertEqual(
            [c["labels"] for c in calls],
            [["codex-finding", "instruction-surface"], ["codex-finding"]],
        )
        self.assertEqual(h.issues()[0]["labels"], ["codex-finding"])
        calls, _ = h.run(comments=[comment(123, path="AGENTS.md")])
        self.assertEqual(
            [(c["kind"], c["labels"]) for c in calls], [("label", ["instruction-surface"])]
        )

    def test_ambiguous_codex_finding_retry_never_creates_again(self):
        calls, result = self.harness().run(
            comments=[comment(123, path="AGENTS.md")],
            reject_label="instruction-surface",
            lose_codex_only=True,
        )
        self.assertEqual(len([c for c in calls if c["kind"] == "create"]), 2)
        self.assertIn("could not file", result.stderr)

    def test_labels_are_repaired_on_every_issue_of_the_pr(self):
        h = self.harness()
        h.seed(
            {
                "number": 55,
                "state": "open",
                "labels": [],
                "body": PR_MARKER + "\n<!-- codex-comment-id:example/repo#1:456 -->",
            },
            {
                "number": 56,
                "state": "open",
                "labels": ["codex-finding"],
                "body": PR_MARKER + "\n<!-- codex-comment-id:example/repo#1:789 -->",
            },
        )
        calls, _ = h.run(comments=[comment(456, path="AGENTS.md"), comment(789)])
        got = sorted((c["number"], sorted(c["labels"])) for c in calls if c["kind"] == "label")
        self.assertEqual(
            got, [(55, ["codex-finding", "instruction-surface"]), (56, ["instruction-surface"])]
        )
        self.assertEqual([c for c in calls if c["kind"] != "label"], [])


HOOK = SCRIPTS.parent / "hooks" / "PreMergeCodexHarvest.hook.sh"


WORKFLOW = SCRIPTS.parents[1] / ".github/workflows/harvest-codex-comments.yml"


def workflow_expr(text, key):
    """The folded `key: >-` block of the harvest job, joined into one line."""
    lines = text.splitlines()
    start = next(i for i, ln in enumerate(lines) if ln.strip() == f"{key}: >-")
    indent = len(lines[start]) - len(lines[start].lstrip())
    body = []
    for ln in lines[start + 1 :]:
        if ln.strip() and len(ln) - len(ln.lstrip()) <= indent:
            break
        body.append(ln.strip())
    return " ".join(b for b in body if b)


def evaluate(expr, context):
    """Evaluate the subset of the Actions expression language the job `if` uses
    (context paths, string and null literals, ==, !=, &&, ||, parentheses).
    A missing property is null, as in Actions."""

    def lookup(path):
        node = context
        for part in path.split("."):
            if not isinstance(node, dict) or part not in node:
                return None
            node = node[part]
        return node

    tokens = re.findall(r"'[^']*'|&&|\|\||==|!=|\(|\)|null|true|false|[A-Za-z_][\w.\-]*", expr)
    if "".join(tokens) != re.sub(r"\s+", "", expr):
        raise ValueError(f"unsupported expression: {expr}")
    py = []
    for t in tokens:
        if t == "&&":
            py.append(" and ")
        elif t == "||":
            py.append(" or ")
        elif t in ("==", "!=", "(", ")"):
            py.append(f" {t} ")
        elif t == "null":
            py.append(" None ")
        elif t in ("true", "false"):
            py.append(f" {t.title()} ")
        elif t.startswith("'"):
            py.append(repr(t[1:-1]))
        else:
            py.append(f"lookup({t!r})")
    # eval is safe here: every token was matched by the whitelist above and
    # rebuilt from fixed operators, repr()'d literals and lookup() calls, so
    # the string holds no name but lookup and runs with no builtins.
    return bool(eval("".join(py), {"__builtins__": {}}, {"lookup": lookup}))


class WorkflowTriggerTests(unittest.TestCase):
    """#617: the bot often reviews after a fast auto-merge, so a review it
    submits on a merged PR must start a harvest; nothing else may."""

    REPO = "example/repo"
    MERGED_AT = "2026-10-19T00:00:00Z"

    def setUp(self):
        import yaml

        self.text = WORKFLOW.read_text()
        # BaseLoader keeps the Actions key "on" and checkout inputs as strings.
        self.workflow = yaml.load(self.text, Loader=yaml.BaseLoader)
        self.cond = workflow_expr(self.text, "if")

    def eligible(self, event, pr, review_login=None, head_repo=REPO):
        head = {"repo": {"full_name": head_repo} if head_repo else None}
        payload = {"pull_request": dict(pr, number=7, head=head)}
        if review_login is not None:
            payload["review"] = {"user": {"login": review_login}}
        github = {"event_name": event, "repository": self.REPO, "event": payload}
        return evaluate(self.cond, {"github": github})

    def test_triggers(self):
        self.assertEqual(
            self.workflow["on"],
            {
                "pull_request": {"types": ["closed"]},
                "pull_request_review": {"types": ["submitted"]},
            },
        )

    def test_close_event_harvests_merged_same_repo_prs_only(self):
        merged = {"state": "closed", "merged": True, "merged_at": self.MERGED_AT}
        self.assertTrue(self.eligible("pull_request", merged))
        unmerged = {"state": "closed", "merged": False, "merged_at": None}
        self.assertFalse(self.eligible("pull_request", unmerged))
        self.assertFalse(self.eligible("pull_request", merged, head_repo="fork/repo"))
        self.assertFalse(self.eligible("pull_request", merged, head_repo=None))

    def test_late_bot_review_on_merged_pr_harvests(self):
        # A review payload's pull_request is GitHub's "simple pull request":
        # it has merged_at but no `merged` field.
        merged = {"state": "closed", "merged_at": self.MERGED_AT}
        self.assertTrue(self.eligible("pull_request_review", merged, BOT))

    def test_other_reviews_never_harvest(self):
        merged = {"state": "closed", "merged_at": self.MERGED_AT}
        self.assertFalse(self.eligible("pull_request_review", merged, "jckeen"))
        self.assertFalse(self.eligible("pull_request_review", merged, "chatgpt-codex-connector"))
        self.assertFalse(self.eligible("pull_request_review", merged, BOT, head_repo="fork/repo"))
        # Open PRs are codex-findings.yml's; a closed, unmerged PR has nothing to harvest.
        self.assertFalse(
            self.eligible("pull_request_review", {"state": "open", "merged_at": None}, BOT)
        )
        self.assertFalse(
            self.eligible("pull_request_review", {"state": "closed", "merged_at": None}, BOT)
        )

    def test_concurrency_group_gates_on_the_job_if_verbatim(self):
        group = re.search(r'group: "harvest-codex-comments-\$\{\{ (.*) \}\}"', self.text)
        self.assertIsNotNone(group)
        self.assertIn(
            f"({self.cond}) && format('pr-{{0}}', github.event.pull_request.number)",
            group.group(1),
        )
        self.assertIn("|| format('skip-{0}', github.run_id)", group.group(1))
        self.assertIn("cancel-in-progress: false", self.text)

    def test_token_scopes_and_checkout_are_unchanged(self):
        scopes = {"contents": "read", "issues": "write", "pull-requests": "read"}
        self.assertEqual(self.workflow["permissions"], scopes)
        job = self.workflow["jobs"]["harvest"]
        self.assertEqual(job.get("permissions", self.workflow["permissions"]), scopes)
        checkouts = [
            step for step in job["steps"] if step.get("uses", "").startswith("actions/checkout@")
        ]
        self.assertEqual(len(checkouts), 1)
        inputs = checkouts[0]["with"]
        self.assertEqual(inputs["ref"], "${{ github.event.pull_request.merge_commit_sha }}")
        self.assertEqual(inputs["persist-credentials"], "false")

    def test_no_event_text_is_interpolated_into_shell(self):
        run = self.text.split("run: |", 1)[1]
        self.assertNotIn("${{", run)
        self.assertNotRegex(
            self.text, r"github\.event\.(review|comment)\.body|pull_request\.(title|body)"
        )

    def test_no_unverifiable_backstop_claim(self):
        readme = (SCRIPTS / "README.md").read_text()
        row = next(
            ln for ln in readme.splitlines() if ln.startswith("| `harvest-codex-comments.sh`")
        )
        for name, text in (
            ("workflow", self.text),
            ("script", SCRIPT.read_text()),
            ("README row", row),
        ):
            with self.subTest(surface=name):
                self.assertNotRegex(text.lower(), r"backstop|nightly|docs-steward")


class PreMergeHookTests(unittest.TestCase):
    """#555: under --auto the hook runs before the bot has reviewed, so it says so.

    #593: exit-0 stderr reaches only the debug log, so the hook reports on stdout
    as one JSON object: systemMessage for the user, additionalContext for Claude.
    """

    def run_hook(self, command, harvester_output='echo "stub harvester $*"'):
        with tempfile.TemporaryDirectory(prefix="harvest-hook-test-") as temp:
            home = Path(temp)
            stub = home / ".claude" / "scripts" / "harvest-codex-comments.sh"
            stub.parent.mkdir(parents=True)
            stub.write_text(f"#!/usr/bin/env bash\n{harvester_output}\n")
            stub.chmod(0o755)
            payload = json.dumps({"tool_input": {"command": command}, "cwd": temp})
            return subprocess.run(
                ["bash", str(HOOK)],
                input=payload,
                env={**os.environ, "HOME": temp},
                capture_output=True,
                text=True,
                timeout=30,
            )

    def message(self, result):
        """Parse the hook's stdout JSON, assert its shape, and return the message."""
        out = json.loads(result.stdout)
        self.assertEqual(set(out), {"systemMessage", "hookSpecificOutput"})
        self.assertEqual(
            out["hookSpecificOutput"],
            {"hookEventName": "PreToolUse", "additionalContext": out["systemMessage"]},
        )
        return out["systemMessage"]

    def test_auto_merge_prints_close_time_note_and_still_harvests(self):
        result = self.run_hook("gh pr merge 42 --auto --squash")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        msg = self.message(result)
        self.assertIn("stub harvester --pr 42 --quiet", msg)
        self.assertIn("close-time harvest", msg)
        self.assertEqual(msg.count("\n"), 1)  # the note is one line

    def test_plain_merge_has_no_note(self):
        result = self.run_hook("gh pr merge 42 --squash")
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        msg = self.message(result)
        self.assertEqual(msg, "stub harvester --pr 42 --quiet")

    def test_harvester_stderr_is_reported(self):
        result = self.run_hook("gh pr merge 42", 'echo "harvest failed" >&2')
        self.assertEqual((result.returncode, result.stderr), (0, ""))
        self.assertEqual(self.message(result), "harvest failed")

    def test_nothing_to_report_is_silent(self):
        result = self.run_hook("gh pr merge 42 --squash", "true")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))

    def test_auto_note_alone_when_harvester_is_quiet(self):
        result = self.run_hook("gh pr merge --auto --squash", "true")
        self.assertEqual(result.returncode, 0)
        self.assertTrue(self.message(result).startswith("PreMergeCodexHarvest: --auto"))

    def test_other_commands_are_ignored(self):
        result = self.run_hook("gh pr view 42 --json title")
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Run real health checkers against isolated pre-retirement installations."""

from contextlib import ExitStack, contextmanager, redirect_stdout
import importlib.util
import io
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[3]
LINKS = {
    "claude": [(".claude/skills/fable-mode/SKILL.md", "claude/skills/fable-mode/SKILL.md")],
    "codex": [
        (".codex/skills/fable-mode/SKILL.md", "agents/skills/fable-mode/SKILL.md"),
        (
            ".codex/skills/fable-mode/agents/openai.yaml",
            "agents/skills/fable-mode/agents/openai.yaml",
        ),
        (".agents/skills/fable-mode", "agents/skills/fable-mode"),
    ],
    "antigravity": [(".gemini/config/skills/fable-mode", "agents/skills/fable-mode")],
}


def link_to(destination, source):
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.symlink_to(source)


def snapshot(root):
    result = {}
    for parent, dirs, files in os.walk(root):
        for name in dirs + files:
            path = Path(parent) / name
            relative = str(path.relative_to(root))
            result[relative] = (
                ("link", os.readlink(path))
                if path.is_symlink()
                else (("dir",) if path.is_dir() else ("file", path.read_bytes()))
            )
    return result


def fixture_state(root, pins=None):
    """Include the common root, never descend through links or read special files."""
    state = {}

    def visit(path):
        info = path.lstat()
        mode = info.st_mode
        identity = (mode, info.st_dev, info.st_ino)
        if stat.S_ISDIR(mode):
            # Keep the inode allocated even if the checker removes and recreates it.
            if pins is not None:
                fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
                pins.callback(os.close, fd)
            state[path] = identity
            for child in path.iterdir():
                visit(child)
        elif stat.S_ISLNK(mode):
            state[path] = (
                *identity,
                info.st_nlink,
                info.st_ctime_ns,
                os.readlink(os.fsencode(path)),
            )
        elif stat.S_ISREG(mode):
            if pins is not None:
                data = pins.enter_context(path.open("rb")).read()
            else:
                data = path.read_bytes()
            state[path] = (*identity, info.st_nlink, data)
        else:
            raise AssertionError(f"Unexpected special file {path}")

    visit(root)
    return state


def check_state(test, actual, expected):
    test.assertEqual(set(actual), set(expected))
    for path, entry in expected.items():
        test.assertEqual(actual[path], entry, path)


def check_report(test, result, runtime, errors, repairs=()):
    test.assertEqual(result.returncode, int(bool(errors)), result.stdout)
    test.assertEqual(result.stderr, "")
    lines = result.stdout.split("\n")
    expected = [*errors, "[ERR] 1 error(s) found."] if errors else []
    test.assertEqual(
        [line for line in lines if line.startswith(("[ERR]", "PRESERVED  "))], expected
    )
    successes = list(repairs)
    if not errors:
        config = {
            "claude": "Claude",
            "codex": "Codex public",
            "antigravity": "Antigravity public",
        }[runtime]
        successes.append(f"[OK] All good. {config} config is in sync.")
        if repairs and runtime == "claude":
            successes.append("[OK] Self-healed 1 missing link(s).")
        elif repairs:
            successes.append(f"[OK] Cleaned up {len(repairs)} item(s).")
    test.assertCountEqual([line for line in lines if line.startswith("[OK]")], successes)
    for line in lines:
        if line.startswith("[WARN]"):
            test.assertEqual(runtime, "claude", line)
            test.assertRegex(line, r"^\[WARN\] (TOOL  |[0-9]+ CLI tool\(s\) missing \(advisory;)")


def _checker_env(base, home):
    """Build an isolated subprocess environment for health-checker fixtures."""
    return {
        **os.environ,
        "HOME": str(home),
        "TMPDIR": str(base),
        "DOTFILES_DEV_DIR": str(base / "no-dev"),
        "CODEX_MEMORY_REPO": str(base / "no-memory"),
        "AGY_MEMORY_REPO": str(base / "no-memory"),
        "AGY_BIN_DIR": str(base / "no-bin"),
        "AGY_PROC_DIR": str(base / "no-proc"),
        "AGY_MOUNTINFO_FILE": str(base / "no-mountinfo"),
    }


def load_retirement_helper(repo):
    spec = importlib.util.spec_from_file_location(
        "retirement", repo / "claude/scripts/retired-skill-links.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


@contextmanager
def fixture(runtime):
    with tempfile.TemporaryDirectory(prefix="retired-skill-test-") as temp:
        # macOS temporary roots can traverse /var -> /private/var. Use the real
        # path so incidental platform links do not trigger the ancestry guard.
        base = Path(temp).resolve()
        repo, home = base / "dotfiles", base / "home"
        repo.mkdir()
        home.mkdir()
        for name in [f"check-{runtime}.sh", "lib-checks.sh", "lib-symlinks.sh"]:
            shutil.copy2(REPO / name, repo / name)
        helpers = [
            Path("claude/scripts") / name
            for name in ("retired-skill-links.sh", "retired-skill-links.py")
        ]
        for helper in helpers:
            if (REPO / helper).exists():
                (repo / helper).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(REPO / helper, repo / helper)
        if runtime == "claude":
            (repo / "claude").mkdir(exist_ok=True)
            (repo / "claude/nolink.txt").write_text("nolink.txt\n")
            (home / ".claude").mkdir()
            for helper in helpers:
                if (repo / helper).exists():
                    link_to(home / ".claude/scripts" / helper.name, repo / helper)
        else:
            (repo / runtime).mkdir()
            names = ["AGENTS.md"] if runtime == "codex" else ["GEMINI.md", "hooks.json"]
            destination = home / (".codex" if runtime == "codex" else ".gemini/config")
            destination.mkdir(parents=True)
            for name in names:
                (repo / runtime / name).write_text("{}\n")
                link_to(destination / name, repo / runtime / name)
            if runtime == "antigravity":
                (destination / "mcp_config.json").write_text('{"mcpServers":{}}\n')
        for dest, source in LINKS[runtime]:
            link_to(home / dest, repo / source)

        def run(*args):
            return subprocess.run(
                ["bash", str(repo / f"check-{runtime}.sh"), *args],
                env=_checker_env(base, home),
                text=True,
                capture_output=True,
                timeout=15,
            )

        yield repo, home, run


@contextmanager
def document_fixture():
    with fixture("claude") as (repo, home, run):
        for dest, _ in LINKS["claude"]:
            (home / dest).unlink()
        link_to(home / ".claude/FABLE.md", repo / "claude/FABLE.md")
        yield repo, home, run


class RemovedHarvestTests(unittest.TestCase):
    REMOVED = (
        "hooks/PreMergeCodexHarvest.hook.sh",
        "scripts/harvest-codex-comments.sh",
        "scripts/fleet-codex-review.sh",
    )

    def test_launch_heal_removes_links_of_the_removed_harvest(self):
        with fixture("claude") as (repo, home, run):
            for name in self.REMOVED:
                link_to(home / ".claude" / name, repo / "claude" / name)
            self.assertEqual(run().returncode, 1)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            for name in self.REMOVED:
                self.assertFalse((home / ".claude" / name).is_symlink(), name)


class RemovedHookTests(unittest.TestCase):
    REMOVED = (
        "StripProjectPermissions.hook.ts",
        "RetroProposalsReminder.hook.sh",
        "PrePushStaleSHACheck.hook.ts",
    )

    def test_launch_heal_removes_links_of_removed_hooks(self):
        with fixture("claude") as (repo, home, run):
            hooks = home / ".claude/hooks"
            for name in self.REMOVED:
                link_to(hooks / name, repo / "claude/hooks" / name)
            self.assertEqual(run().returncode, 1)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            for name in self.REMOVED:
                self.assertFalse((hooks / name).is_symlink(), name)


class RemovedAgentTests(unittest.TestCase):
    REMOVED = (
        "code-simplifier dependency-doctor growth-strategist launch-operator package-scout "
        "perf-accessibility product-strategist repo-scout sme-evals sme-mods test-writer "
        "trust-safety ux-reviewer sme-context sme-models sme-skills sme-workflows"
    ).split()

    def test_launch_heal_removes_links_of_removed_agents(self):
        with fixture("claude") as (repo, home, run):
            agents = home / ".claude/agents"
            for name in self.REMOVED:
                link_to(agents / f"{name}.md", repo / "claude/agents" / f"{name}.md")
            self.assertEqual(run().returncode, 1)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(os.listdir(agents), [])


class RemovedScriptTests(unittest.TestCase):
    REMOVED = (
        "check-ci-efficiency.py check-deployed-orphans.sh fix-issues.sh full-review.sh "
        "health-check.sh migrate-operator-queue.sh overnight.sh resolve-changelog.py "
        "retire-stop-hook.py test-coverage.sh "
        "antigravity-review-gate.sh codex-review-gate.sh codex-review-schema.json common.sh "
        "gate-lib.sh review-and-push.sh review-multipart.py review-receipt.py"
    ).split()

    def test_launch_heal_removes_links_of_removed_scripts(self):
        with fixture("claude") as (repo, home, run):
            scripts = home / ".claude/scripts"
            for name in self.REMOVED:
                link_to(scripts / name, repo / "claude/scripts" / name)
            self.assertEqual(run().returncode, 1)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(
                sorted(os.listdir(scripts)), ["retired-skill-links.py", "retired-skill-links.sh"]
            )


class RemovedSkillTests(unittest.TestCase):
    REMOVED = (
        "branch-hygiene changelog claude-server commit-push-pr decompose drift-sweep "
        "fix-issue jj kickoff log-error antigravity-review review-gates review simplify"
    ).split()

    def test_launch_heal_removes_links_of_removed_skills_only(self):
        with fixture("claude") as (repo, home, run):
            own = home / ".claude/skills/review"
            for name in self.REMOVED[:-2]:
                link_to(home / ".claude/skills" / name, repo / "claude/skills" / name)
            # The layout before #592: a real directory holding a file link.
            old = Path("skills/simplify/SKILL.md")
            link_to(home / ".claude" / old, repo / "claude" / old)
            # The user's own skill under a removed name is theirs to keep.
            own.mkdir()
            (own / "SKILL.md").write_text("mine\n")
            self.assertEqual(run().returncode, 1)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(os.listdir(home / ".claude/skills/review"), ["SKILL.md"])
            for name in self.REMOVED:
                if name != "review":
                    self.assertFalse((home / ".claude/skills" / name).is_symlink(), name)
            self.assertFalse((home / ".claude" / old).is_symlink())


class DocumentRetirementTests(unittest.TestCase):
    def test_plain_audit_reports_document_without_changes(self):
        with document_fixture() as (_, home, run):
            before = snapshot(home)
            result = run()
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("ORPHAN  FABLE.md", result.stdout)
            self.assertEqual(snapshot(home), before)

    def test_missing_python_explains_only_eligible_heal(self):
        with document_fixture() as (repo, home, run):
            tools = repo.parent / "bin"
            tools.mkdir()
            for name in ("bash", "dirname", "basename", "readlink", "find", "sed", "awk", "sort"):
                (tools / name).symlink_to(shutil.which(name))
            with patch.dict(os.environ, {"PATH": str(tools)}):
                before = snapshot(home)
                hint = "python3 missing; restore python3 on PATH and retry --heal"
                audit = run()
                self.assertEqual(audit.returncode, 1, audit.stdout + audit.stderr)
                self.assertNotIn(hint, audit.stdout)
                result = run("--heal")
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(f".claude/FABLE.md ({hint})", result.stdout)
                self.assertIn("ORPHAN  FABLE.md", result.stdout)
                self.assertEqual(snapshot(home), before)
                (repo / "claude/FABLE.md").write_text("restored document")
                restored = run("--heal")
                self.assertEqual(restored.returncode, 0, restored.stdout + restored.stderr)
                self.assertNotIn(hint, restored.stdout)

    def test_normal_heal_removes_only_retired_document_and_is_idempotent(self):
        with document_fixture() as (_, home, run):
            before = snapshot(home)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("RETIRED  .claude/FABLE.md", result.stdout)
            del before[".claude/FABLE.md"]
            self.assertEqual(snapshot(home), before)
            result = run("--heal")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(snapshot(home), before)

    def test_healthy_document_replacements_are_preserved_and_pass(self):
        for kind in ("file", "directory", "custom-link"):
            with self.subTest(kind=kind), document_fixture() as (repo, home, run):
                destination = home / ".claude/FABLE.md"
                destination.unlink()
                if kind == "file":
                    destination.write_text("operator-owned document\n")
                elif kind == "directory":
                    destination.mkdir()
                    (destination / "private.txt").write_text("operator-owned directory\n")
                else:
                    (repo / "custom").mkdir()
                    (repo / "custom/FABLE.md").write_text("operator-owned target\n")
                    destination.symlink_to(repo / "custom/FABLE.md")
                before_home, before_repo = snapshot(home), snapshot(repo)
                result = run("--heal")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(snapshot(home), before_home)
                self.assertEqual(snapshot(repo), before_repo)

    def test_dangling_document_links_are_reported_and_preserved(self):
        for kind, target in (
            ("custom-link", "custom/FABLE.md"),
            ("near-match", "claude/FABLE.md.old"),
            ("newline-target", "claude/FABLE.md\n"),
        ):
            with self.subTest(kind=kind), document_fixture() as (repo, home, run):
                destination = home / ".claude/FABLE.md"
                destination.unlink()
                destination.symlink_to(repo / target)
                before = snapshot(home)
                result = run("--heal")
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn("ORPHAN  FABLE.md", result.stdout)
                self.assertEqual(snapshot(home), before)

    def test_other_orphans_beside_a_document_replacement_are_preserved(self):
        with document_fixture() as (repo, home, run):
            destination = home / ".claude/FABLE.md"
            destination.unlink()
            destination.write_text("operator-owned document\n")
            link_to(home / ".claude/other-retired.md", repo / "claude/other-retired.md")
            before = snapshot(home)
            result = run("--heal")
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("ORPHAN  other-retired.md", result.stdout)
            self.assertEqual(snapshot(home), before)

    def test_restored_document_sources_are_preserved(self):
        # The symlink kinds keep their target inside repo, so snapshot(repo)
        # covers the target's bytes as well as the link's pathname.
        for kind, healthy in (
            ("file", True),
            ("directory", True),
            ("symlink", True),
            ("dangling-symlink", False),
        ):
            with self.subTest(kind=kind), document_fixture() as (repo, home, run):
                source = repo / "claude/FABLE.md"
                if kind == "file":
                    source.write_text("restored document\n")
                elif kind == "directory":
                    source.mkdir()
                else:
                    target = repo / "restored-document"
                    if kind == "symlink":
                        target.write_text("restored document target\n")
                    source.symlink_to(target)
                before_home, before_repo = snapshot(home), snapshot(repo)
                result = run("--heal")
                if healthy:
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                else:
                    self.assertNotEqual(result.returncode, 0, result.stdout)
                    self.assertIn("ORPHAN  FABLE.md", result.stdout)
                self.assertEqual(snapshot(home), before_home)
                self.assertEqual(snapshot(repo), before_repo)

    def test_symlinked_document_ancestors_are_not_traversed(self):
        for boundary in ("destination", "source"):
            with self.subTest(boundary=boundary), document_fixture() as (repo, home, run):
                directory = home / ".claude" if boundary == "destination" else repo / "claude"
                external = home.parent / "external"
                directory.rename(external)
                directory.symlink_to(external)
                before_home, before_external = snapshot(home), snapshot(external)
                run("--heal")
                self.assertEqual(snapshot(home), before_home)
                self.assertEqual(snapshot(external), before_external)

    def test_document_heals_when_only_the_skills_root_is_symlinked(self):
        """A symlinked ~/.claude/skills must not gate a top-level link (issue #400)."""
        with document_fixture() as (_, home, run):
            skills = home / ".claude/skills"
            external = home.parent / "external-skills"
            skills.rename(external)
            skills.symlink_to(external)
            before_home, before_external = snapshot(home), snapshot(external)
            result = run("--heal", "--strict")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("RETIRED  .claude/FABLE.md", result.stdout)
            del before_home[".claude/FABLE.md"]
            self.assertEqual(snapshot(home), before_home)
            self.assertEqual(snapshot(external), before_external)

    def test_document_restored_during_capture_keeps_the_link(self):
        with document_fixture() as (repo, home, _):
            helper = load_retirement_helper(repo)
            destination, source = home / ".claude/FABLE.md", repo / "claude/FABLE.md"
            rename = os.rename

            def capture_then_restore_document(*args, **kwargs):
                rename(*args, **kwargs)
                source.write_text("restored document\n")

            with patch.object(helper.os, "rename", side_effect=capture_then_restore_document):
                result = helper.retire(str(destination), str(source), str(source))
            self.assertEqual(result, 1)
            self.assertEqual(os.readlink(destination), str(source))
            self.assertEqual(destination.read_text(), "restored document\n")
            self.assertEqual(list(destination.parent.glob(".retired-skill-*")), [])


class AntigravityCleanupTests(unittest.TestCase):
    # The existing orphan scan is line-oriented, so keep HOME independent of TMPDIR.
    @patch.object(tempfile, "tempdir", "/tmp")
    def test_fix_reports_command_and_filesystem_outcomes(self):
        cases = {
            "writable": None,
            "missing python": None,
            "empty python": None,
            "shell function": None,
            "hashed rm": None,
            "removed then swapped": '/bin/rm "$1" && dir=${1%/*} && mv "$dir" "$dir.saved" && mkdir "$dir"',
            "missing parent": 'dir=${1%/*}; mv "$dir" "$dir.saved"',
            "late swap": 'touch "$HOME/attempted"',
            "denied": "exit 1",
            "no-op": "exit 0",
            "inaccessible": 'chmod 000 "${1%/*}"',
            "redirected": 'dir=${1%/*}; mv "$dir" "$dir.saved" && mkdir "$dir"',
            "replaced": '/bin/rm "$@" && : > "$1"',
            "removed but failed": '/bin/rm "$@"; exit 1',
            "mixed": 'case "$1" in */fable-mode) exit 1 ;; *) exec /bin/rm "$@" ;; esac',
        }
        for case, command in cases.items():
            with self.subTest(case=case), fixture("antigravity") as (repo, home, run):
                dest, source = LINKS["antigravity"][0]
                if case == "mixed":
                    link_to(home / ".gemini/config/other", repo / "other")
                expected = snapshot(home)
                parent = (home / dest).parent
                mode = parent.stat().st_mode
                with tempfile.TemporaryDirectory() as tools:
                    if command:
                        fake = Path(tools) / "rm"
                        fake.write_text(f"#!/bin/sh\n{command}\n")
                        fake.chmod(0o755)
                    env = {"PATH": f"{tools}:{os.environ['PATH']}"}
                    if case == "missing python":
                        for name in (
                            "bash",
                            "awk",
                            "dirname",
                            "find",
                            "readlink",
                            "jq",
                            "stat",
                            "rm",
                        ):
                            (Path(tools) / name).symlink_to(shutil.which(name))
                        env["PATH"] = tools
                    elif case == "empty python":
                        (Path(tools) / "python3").symlink_to(shutil.which("true"))
                    elif case in ("shell function", "hashed rm"):
                        startup = Path(tools) / "startup"
                        startup.write_text(
                            "hash -p /bin/false rm\n"
                            if case == "hashed rm"
                            else "rm() { return 1; }\n"
                        )
                        env["BASH_ENV"] = str(startup)
                    elif case == "late swap":
                        # The previous verifier sampled the old parent and then
                        # looked for the leaf through an empty replacement.
                        fake_stat = Path(tools) / "stat"
                        fake_stat.write_text("""#!/bin/sh
/usr/bin/stat "$@" || exit 1
dir="$HOME/.gemini/config/skills"
if test -e "$HOME/attempted" && test ! -d "$dir.saved"; then
    mv "$dir" "$dir.saved" && mkdir "$dir"
fi
""")
                        fake_stat.chmod(0o755)
                    try:
                        with patch.dict(os.environ, env, clear=True):
                            result = run("--fix", "--strict")
                    finally:
                        if case == "inaccessible":
                            parent.chmod(mode)
                    if case == "late swap":
                        (home / "attempted").unlink()
                    saved = parent.with_suffix(".saved")
                    if case in ("missing parent", "redirected", "removed then swapped"):
                        self.assertTrue(saved.is_dir())
                    if saved.is_dir():
                        if case != "missing parent":
                            parent.rmdir()
                        saved.rename(parent)

                records = []
                if case in ("writable", "removed but failed", "removed then swapped"):
                    del expected[dest]
                if case == "replaced":
                    expected[dest] = ("file", b"")
                if case == "mixed":
                    del expected[".gemini/config/other"]
                    records.append(f"[OK] CLEANED  other (removed orphaned link -> {repo}/other)")
                if case == "writable":
                    records.extend(
                        [
                            f"[OK] CLEANED  skills/fable-mode (removed orphaned link -> {repo / source})",
                            "[OK] Cleaned up 1 item(s).",
                        ]
                    )
                else:
                    records.extend(
                        [
                            "[ERR] FAILED  could not confirm removal of skills/fable-mode",
                            "[ERR] 1 error(s) found.",
                        ]
                    )
                self.assertEqual(result.returncode, 0 if case == "writable" else 1, result.stdout)
                self.assertEqual(snapshot(home), expected)
                actual = [
                    line
                    for line in result.stdout.split("\n")
                    if line.startswith(("[ERR]", "[OK] CLEANED", "[OK] Cleaned up"))
                ]
                self.assertCountEqual(actual, records)


class RetirementTests(unittest.TestCase):
    def test_install_executable_policy_does_not_dirty_helper(self):
        with fixture("claude") as (repo, _, _):
            subprocess.run(["git", "init", "-q", str(repo)], check=True)
            subprocess.run(["git", "-C", str(repo), "config", "core.fileMode", "true"], check=True)
            helper = repo / "claude/scripts/retired-skill-links.sh"
            subprocess.run(["git", "-C", str(repo), "add", str(helper)], check=True)
            enumeration = subprocess.run(
                [
                    "bash",
                    "-c",
                    'source "$1/lib-symlinks.sh"; symlink_enumerate "$1/claude" "$1/destination"',
                    "mode-test",
                    str(repo),
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            for line in enumeration.stdout.splitlines():
                source, _, _, flags = line.split("\t")
                if flags == "executable":
                    path = Path(source)
                    path.chmod(path.stat().st_mode | 0o111)
            result = subprocess.run(
                ["git", "-C", str(repo), "diff", "--exit-code", "--", str(helper)],
                capture_output=True,
                text=True,
            )
            self.assertEqual(result.returncode, 0, result.stdout)

    def test_relative_arguments_are_preserved_without_hanging(self):
        for relative in ["destination", "source", "bundle"]:
            with self.subTest(relative=relative), fixture("claude") as (repo, home, _):
                destination = home / LINKS["claude"][0][0]
                source = str(repo / LINKS["claude"][0][1])
                bundle = str(repo / "claude/skills/fable-mode")
                candidate = str(destination)
                if relative == "destination":
                    candidate = os.path.relpath(destination, home.parent)
                elif relative == "source":
                    source = "missing-source"
                    destination.unlink()
                    destination.symlink_to(source)
                else:
                    bundle = "missing-bundle"
                try:
                    result = subprocess.run(
                        [
                            "bash",
                            "-c",
                            'source "$1"; HEAL=1; FIXED=0; ERRORS=0; '
                            'green() { :; }; red() { :; }; heal_retired_skill_link "$2" "$3" "$4"',
                            "relative-test",
                            str(repo / "claude/scripts/retired-skill-links.sh"),
                            candidate,
                            source,
                            bundle,
                        ],
                        cwd=home.parent,
                        text=True,
                        capture_output=True,
                        timeout=3,
                    )
                except subprocess.TimeoutExpired:
                    self.fail(f"helper hung with relative {relative}")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(destination.is_symlink())

    def test_relative_home_does_not_hang_or_retire_links(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (repo, home, _):
                try:
                    subprocess.run(
                        ["bash", str(repo / f"check-{runtime}.sh"), "--heal", "--strict"],
                        env=_checker_env(repo.parent, home.name),
                        cwd=home.parent,
                        capture_output=True,
                        text=True,
                        timeout=3,
                    )
                except subprocess.TimeoutExpired:
                    self.fail(f"{runtime} checker hung with relative HOME")
                for dest, _ in LINKS[runtime]:
                    self.assertTrue((home / dest).is_symlink())

    def test_healthy_claude_symlink_root_keeps_existing_audit_behavior(self):
        for flags in [("--strict",), ("--heal", "--strict")]:
            with self.subTest(flags=flags), fixture("claude") as (_, home, run):
                for dest, _ in LINKS["claude"]:
                    (home / dest).unlink()
                destination = home / ".claude"
                external = home.parent / "external"
                destination.rename(external)
                destination.symlink_to(external)
                before = snapshot(external)
                result = run(*flags)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(snapshot(external), before)

    def test_claude_missing_links_are_not_healed_through_symlinked_root(self):
        with fixture("claude") as (_, home, run):
            destination = home / ".claude"
            external = home.parent / "external"
            destination.rename(external)
            destination.symlink_to(external)
            (external / "scripts/retired-skill-links.sh").unlink()
            before = snapshot(external)
            run("--heal", "--strict")
            self.assertEqual(snapshot(external), before)

    def test_strict_reports_without_changing_links(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (_, home, run):
                before = snapshot(home)
                result = run("--strict")
                self.assertNotEqual(result.returncode, 0, result.stdout)
                if runtime == "codex":
                    for dest, _ in LINKS[runtime]:
                        label = dest.removeprefix(".codex/")
                        if label.startswith(".agents/skills/"):
                            label = label.replace(".agents/skills/", "user-skills/", 1)
                        self.assertIn(f"ORPHAN  {label} ->", result.stdout)
                else:
                    self.assertIn("ORPHAN", result.stdout)
                self.assertEqual(snapshot(home), before)

    def test_heal_removes_exact_retired_links_and_is_idempotent(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (_, home, run):
                result = run("--heal", "--strict")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                for dest, _ in LINKS[runtime]:
                    self.assertFalse((home / dest).is_symlink(), dest)
                after = snapshot(home)
                result = run("--heal", "--strict")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(snapshot(home), after)

    def check_replacement_heal(self, runtime, home, run, retired, errors=()):
        with ExitStack() as pins:
            expected = fixture_state(home.parent, pins)
            repairs = []
            for dest, _ in retired:
                del expected[home / dest]
                repairs.append(f"[OK] RETIRED  {dest} (removed known retired link)")
            result = run("--heal", "--strict")
            check_report(self, result, runtime, errors, repairs)
            check_state(self, fixture_state(home.parent), expected)

    @patch.object(tempfile, "tempdir", "/tmp")
    def test_custom_files_directories_and_unknown_links_survive(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (repo, home, run):
                destination = home / LINKS[runtime][0][0]
                if destination.name == "SKILL.md":
                    destination = destination.parent
                else:
                    destination.unlink()
                    destination.mkdir()
                sentinel = destination / ".ignored-private" / "notes.txt"
                sentinel.parent.mkdir()
                sentinel.write_text("untracked operator content\n")
                unknown = destination / "custom-link"
                unknown.symlink_to(repo / "agents/skills/fable-mode/unknown.md")
                # Only Claude audits the unknown link inside this custom directory.
                errors = []
                if runtime == "claude":
                    errors.append(
                        f"[ERR] ORPHAN  skills/fable-mode/custom-link -> {os.readlink(unknown)} "
                        "(source removed from dotfiles)"
                    )
                retired = LINKS[runtime] if runtime != "antigravity" else []
                self.check_replacement_heal(runtime, home, run, retired, errors)

    def test_unexpected_targets_are_preserved(self):
        for runtime in LINKS:
            for target in [
                "other/skills/fable-mode",
                "agents/skills/fable-mode-extra",
                "antigravity/skills/fable-mode",
            ]:
                with (
                    self.subTest(runtime=runtime, target=target),
                    fixture(runtime) as (repo, home, run),
                ):
                    destination = home / LINKS[runtime][0][0]
                    destination.unlink()
                    destination.symlink_to(repo / target)
                    run("--heal", "--strict")
                    self.assertTrue(destination.is_symlink())
                    self.assertEqual(os.readlink(destination), str(repo / target))

    def test_target_trailing_newlines_are_not_stripped_before_comparison(self):
        for runtime in LINKS:
            for suffix in ["\n", "\n\n"]:
                with (
                    self.subTest(runtime=runtime, suffix=suffix),
                    fixture(runtime) as (repo, home, run),
                ):
                    for dest, source in LINKS[runtime]:
                        link = home / dest
                        link.unlink()
                        link.symlink_to(str(repo / source) + suffix)
                    before = snapshot(home)
                    result = run("--heal", "--strict")
                    self.assertEqual(snapshot(home), before)
                    if runtime == "codex":
                        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                        self.assertNotIn("ORPHAN", result.stdout)
                        fixed = run("--fix", "--strict")
                        self.assertEqual(fixed.returncode, 0, fixed.stdout + fixed.stderr)
                        self.assertEqual(snapshot(home), before)
                    else:
                        self.assertNotEqual(result.returncode, 0, result.stdout)

    def test_codex_fix_preserves_custom_top_level_targets(self):
        with fixture("codex") as (repo, home, run):
            for dest, _ in LINKS["codex"]:
                (home / dest).unlink()
            for name in ("AGENTS.local.md", "MEMORY.md"):
                target = repo.parent / "no-memory" / name
                link_to(home / ".codex" / name, str(target) + "\n")
            before = snapshot(home)
            result = run("--fix", "--strict")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertEqual(snapshot(home), before)

    def test_codex_reports_managed_skill_links_with_newline_names(self):
        with fixture("codex") as (repo, home, run):
            for dest, _ in LINKS["codex"]:
                (home / dest).unlink()
            for dest, source in [
                (".codex/skills/custom/SKILL.md", "agents/skills/custom/SKILL.md"),
                (".agents/skills/custom", "agents/skills/custom"),
            ]:
                link_to(home / (dest + "\n"), str(repo / source) + "\n")
            before = snapshot(home)
            result = run("--heal", "--strict")
            self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
            self.assertEqual(result.stdout.count("ORPHAN  "), 2, result.stdout)
            self.assertEqual(snapshot(home), before)

    def test_failed_readlink_cannot_authorize_retirement(self):
        with fixture("claude") as (repo, home, _):
            link = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            result = subprocess.run(
                [
                    "bash",
                    "-c",
                    'source "$1"; HEAL=1; FIXED=0; ERRORS=0; '
                    "green() { :; }; red() { :; }; "
                    'readlink() { printf "%s\\n" "$READLINK_TEST_TARGET"; return 1; }; '
                    'heal_retired_skill_link "$2" "$3" "$4"',
                    "readlink-failure-test",
                    str(repo / "claude/scripts/retired-skill-links.sh"),
                    str(link),
                    str(source),
                    str(source.parent),
                ],
                env={**os.environ, "READLINK_TEST_TARGET": str(source)},
                text=True,
                capture_output=True,
                timeout=3,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(link.is_symlink())

    def test_newline_named_symlink_ancestors_are_not_traversed(self):
        for runtime in LINKS:
            for boundary in ["source", "home"]:
                with (
                    self.subTest(runtime=runtime, boundary=boundary),
                    fixture(runtime) as (repo, home, _),
                ):
                    command_repo, command_home = repo, home
                    alias = repo.parent / (boundary + "\n")
                    if boundary == "home":
                        alias.symlink_to(home)
                        command_home = alias
                    else:
                        alias.symlink_to(repo.parent)
                        command_repo = alias / repo.name
                        for dest, entry in snapshot(home).items():
                            if entry[0] == "link":
                                path = home / dest
                                path.unlink()
                                path.symlink_to(str(command_repo) + entry[1][len(str(repo)) :])
                    before = snapshot(home)
                    subprocess.run(
                        ["bash", str(command_repo / f"check-{runtime}.sh"), "--heal", "--strict"],
                        env=_checker_env(repo.parent, command_home),
                        text=True,
                        capture_output=True,
                        timeout=3,
                    )
                    self.assertEqual(snapshot(home), before)

    def test_antigravity_environment_is_isolated(self):
        # Process inspection is normally dormant with no old binaries. Exercise
        # each override at the environment boundary, even for dormant checks.
        with tempfile.TemporaryDirectory() as temp:
            base = Path(temp).resolve()
            expected = {
                "AGY_BIN_DIR": str(base / "no-bin"),
                "AGY_PROC_DIR": str(base / "no-proc"),
                "AGY_MOUNTINFO_FILE": str(base / "no-mountinfo"),
            }
            with patch.dict(os.environ, {key: str(base / key) for key in expected}):
                env = _checker_env(base, base / "home")
            self.assertEqual({key: env[key] for key in expected}, expected)

    # Keep the line-oriented diagnostic fixtures independent of the host TMPDIR.
    @patch.object(tempfile, "tempdir", "/tmp")
    def test_reintroduced_sources_are_not_retired(self):
        for runtime in LINKS:
            with (
                self.subTest(runtime=runtime),
                fixture(runtime) as (repo, home, run),
                ExitStack() as pins,
            ):
                source = repo / LINKS[runtime][0][1]
                bundle = source.parent if source.suffix else source
                (bundle / "notes").mkdir(parents=True)
                (bundle / "SKILL.md").write_text("Restored source\n")
                nested = bundle / "notes/extra"
                nested.write_bytes(b"Preserve me\n")
                nested.chmod(0o640)
                if runtime == "codex":
                    # Codex installs individual files. Keep this one healthy.
                    link_to(home / ".codex/skills/fable-mode/notes/extra", nested)
                expected = fixture_state(home.parent, pins)
                result = run("--heal", "--strict")
                actual = fixture_state(home.parent)
                errors, repairs = [], []
                if runtime == "codex":
                    # The bundle and SKILL.md exist again, but the YAML is still missing.
                    yaml = repo / LINKS[runtime][1][1]
                    errors.append(
                        f"[ERR] ORPHAN  skills/fable-mode/agents/openai.yaml -> {yaml} (managed source removed)"
                    )
                elif runtime == "claude":
                    # #592 moves the intact legacy directory into the archive,
                    # replacing only its old location with a new bundle link.
                    repairs.append("[OK] HEALED  skills/fable-mode (created missing symlink)")
                    installed = home / ".claude/skills/fable-mode"
                    archive = home / ".claude/.migrated-skill-dirs"
                    self.assertTrue(stat.S_ISDIR(actual.pop(archive)[0]))
                    (saved,) = [path for path in actual if path.parent == archive]
                    self.assertRegex(saved.name, r"^fable-mode\.[0-9]{8}T[0-9]{6}Z\.[0-9]+\Z")
                    expected[saved] = expected.pop(installed)
                    expected[saved / "SKILL.md"] = expected.pop(installed / "SKILL.md")
                    mode, _, _, count, _, target = actual.pop(installed)
                    self.assertTrue(stat.S_ISLNK(mode))
                    self.assertEqual((count, target), (1, os.fsencode(bundle)))
                check_report(self, result, runtime, errors, repairs)
                check_state(self, actual, expected)

    def test_real_files_at_historical_destinations_survive(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (_, home, run):
                destination = home / LINKS[runtime][0][0]
                destination.unlink()
                destination.write_text("operator-owned replacement\n")
                # Only the remaining managed links are eligible for retirement.
                self.check_replacement_heal(runtime, home, run, LINKS[runtime][1:])

    def test_real_file_replacing_checked_symlink_survives(self):
        with fixture("claude") as (repo, home, _):
            destination = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            replacement = home / "operator-replacement"
            replacement.write_text("operator-owned replacement during readlink\n")
            result = subprocess.run(
                [
                    "bash",
                    "-c",
                    'source "$1"; HEAL=1; FIXED=0; ERRORS=0; '
                    'green() { printf "%s\\n" "$*"; }; red() { printf "%s\\n" "$*"; }; '
                    'readlink() { command readlink "$1"; mv -- "$REPLACEMENT" "$1"; }; '
                    'heal_retired_skill_link "$2" "$3" "$4"',
                    "replacement-test",
                    str(repo / "claude/scripts/retired-skill-links.sh"),
                    str(destination),
                    str(source),
                    str(source.parent),
                ],
                env={**os.environ, "REPLACEMENT": str(replacement)},
                capture_output=True,
                text=True,
                timeout=3,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertTrue(destination.is_file(), result.stdout)
            self.assertEqual(
                destination.read_text(), "operator-owned replacement during readlink\n"
            )
            self.assertNotIn("RETIRED", result.stdout)

    def test_replacement_at_capture_is_restored(self):
        for kind in ("file", "symlink"):
            with self.subTest(kind=kind), fixture("claude") as (repo, home, _):
                helper = load_retirement_helper(repo)
                destination = home / LINKS["claude"][0][0]
                source = repo / LINKS["claude"][0][1]
                replacement = home / "replacement"
                if kind == "file":
                    replacement.write_text("replacement at capture\n")
                else:
                    replacement.symlink_to("operator-selected-target")
                rename = os.rename

                def replace_then_capture(
                    *args, replacement=replacement, destination=destination, rename=rename, **kwargs
                ):
                    os.replace(replacement, destination)
                    rename(*args, **kwargs)

                with patch.object(helper.os, "rename", side_effect=replace_then_capture):
                    result = helper.retire(str(destination), str(source), str(source.parent))
                self.assertEqual(result, 1)
                if kind == "file":
                    self.assertEqual(destination.read_text(), "replacement at capture\n")
                else:
                    self.assertEqual(os.readlink(destination), "operator-selected-target")
                self.assertEqual(list(destination.parent.glob(".retired-skill-*")), [])

    def test_restore_collision_preserves_both_files_and_reports_recovery(self):
        with fixture("claude") as (repo, home, _):
            helper = load_retirement_helper(repo)
            destination = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            replacement = home / "replacement"
            replacement.write_text("first replacement\n")
            rename = os.rename

            def replace_capture_then_replace_again(*args, **kwargs):
                os.replace(replacement, destination)
                rename(*args, **kwargs)
                destination.write_text("second replacement\n")

            output = io.StringIO()
            with (
                patch.object(helper.os, "rename", side_effect=replace_capture_then_replace_again),
                redirect_stdout(output),
            ):
                result = helper.retire(str(destination), str(source), str(source.parent))
            self.assertEqual(result, 2)
            self.assertEqual(destination.read_text(), "second replacement\n")
            retained = list(destination.parent.glob(".retired-skill-*/entry"))
            self.assertEqual(len(retained), 1)
            self.assertEqual(retained[0].read_text(), "first replacement\n")
            self.assertEqual(retained[0].parent.stat().st_mode & 0o777, 0o700)
            self.assertIn(str(retained[0]), output.getvalue())

    def test_directory_replacing_link_is_retained_with_its_contents(self):
        with fixture("claude") as (repo, home, _):
            helper = load_retirement_helper(repo)
            destination = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            rename = os.rename

            def replace_with_directory_then_capture(*args, **kwargs):
                destination.unlink()
                destination.mkdir()
                (destination / "private.txt").write_text("operator directory content\n")
                rename(*args, **kwargs)

            output = io.StringIO()
            with (
                patch.object(helper.os, "rename", side_effect=replace_with_directory_then_capture),
                redirect_stdout(output),
            ):
                result = helper.retire(str(destination), str(source), str(source.parent))
            self.assertEqual(result, 2)
            retained = list(destination.parent.glob(".retired-skill-*/entry"))
            self.assertEqual(len(retained), 1)
            self.assertEqual(
                (retained[0] / "private.txt").read_text(), "operator directory content\n"
            )
            self.assertIn(str(retained[0]), output.getvalue())

    def test_parent_replacement_cannot_redirect_capture(self):
        with fixture("claude") as (repo, home, _):
            helper = load_retirement_helper(repo)
            destination = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            external = home / "external"
            external.mkdir()
            (external / destination.name).write_text("external operator file\n")
            original = home / "original-parent"
            rename = os.rename

            def replace_parent_then_capture(*args, **kwargs):
                rename(destination.parent, original)
                destination.parent.symlink_to(external)
                rename(*args, **kwargs)

            with patch.object(helper.os, "rename", side_effect=replace_parent_then_capture):
                result = helper.retire(str(destination), str(source), str(source.parent))
            self.assertEqual(result, 0)
            self.assertEqual(destination.read_text(), "external operator file\n")
            self.assertEqual(list(original.iterdir()), [])

    def test_bundle_restored_during_capture_keeps_the_link(self):
        with fixture("claude") as (repo, home, _):
            helper = load_retirement_helper(repo)
            destination = home / LINKS["claude"][0][0]
            source = repo / LINKS["claude"][0][1]
            rename = os.rename

            def capture_then_restore_bundle(*args, **kwargs):
                rename(*args, **kwargs)
                source.parent.mkdir(parents=True)
                source.write_text("restored source\n")

            with patch.object(helper.os, "rename", side_effect=capture_then_restore_bundle):
                result = helper.retire(str(destination), str(source), str(source.parent))
            self.assertEqual(result, 1)
            self.assertEqual(os.readlink(destination), str(source))
            self.assertEqual(destination.read_text(), "restored source\n")
            self.assertEqual(list(destination.parent.glob(".retired-skill-*")), [])

    def test_symlinked_source_roots_never_trigger_retirement(self):
        for runtime in LINKS:
            with self.subTest(runtime=runtime), fixture(runtime) as (repo, home, run):
                source_root = repo / ("claude/skills" if runtime == "claude" else "agents/skills")
                external = repo / "external-skills"
                external.mkdir()
                source_root.parent.mkdir(parents=True, exist_ok=True)
                source_root.symlink_to(external)
                run("--heal", "--strict")
                for dest, _ in LINKS[runtime]:
                    self.assertTrue((home / dest).is_symlink())

    def test_inaccessible_source_ancestors_are_not_treated_as_absent(self):
        for runtime in LINKS:
            for restored in [False, True]:
                with (
                    self.subTest(runtime=runtime, restored=restored),
                    fixture(runtime) as (repo, home, run),
                ):
                    source_root = repo / (
                        "claude/skills" if runtime == "claude" else "agents/skills"
                    )
                    source_root.mkdir(parents=True)
                    if restored:
                        bundle = source_root / "fable-mode"
                        bundle.mkdir()
                        (bundle / "SKILL.md").write_text("restored operator source\n")
                    source_root.chmod(0)
                    try:
                        if os.access(source_root, os.X_OK):
                            self.skipTest("permission-denied fixture requires an unprivileged user")
                        result = run("--heal", "--strict")
                        self.assertNotEqual(result.returncode, 0, result.stdout)
                        for dest, _ in LINKS[runtime]:
                            self.assertTrue((home / dest).is_symlink(), dest)
                    finally:
                        source_root.chmod(0o700)
                    if restored:
                        self.assertEqual(
                            (bundle / "SKILL.md").read_text(), "restored operator source\n"
                        )

    @patch.object(tempfile, "tempdir", "/tmp")
    def test_symlinked_ancestors_are_never_traversed_for_healing(self):
        roots = {
            "claude": [".claude", ".claude/skills", ".claude/skills/fable-mode"],
            "codex": [
                ".codex",
                ".codex/skills",
                ".codex/skills/fable-mode",
                ".agents",
                ".agents/skills",
            ],
            "antigravity": [".gemini", ".gemini/config", ".gemini/config/skills"],
        }
        for runtime, paths in roots.items():
            for path in paths:
                with (
                    self.subTest(runtime=runtime, path=path),
                    fixture(runtime) as (repo, home, run),
                ):
                    destination = home / path
                    external = home.parent / "external"
                    destination.rename(external)
                    destination.symlink_to(external)
                    refusals = {
                        ".codex": ("~/.codex", "runtime root"),
                        ".agents": ("canonical user-skill parent", "~/.agents root"),
                        ".agents/skills": ("canonical user-skill root", "skills root"),
                        ".gemini": ("~/.gemini", "runtime parent"),
                        ".gemini/config": ("~/.gemini/config", "runtime root"),
                    }
                    errors, repairs = [], []
                    if path in refusals:
                        label, reason = refusals[path]
                        errors = [
                            f"[ERR] UNSAFE  {label} is a directory symlink -> {external}",
                            f"[ERR]         Refusing to audit or clean through a symlinked {reason}.",
                        ]
                    elif path == ".gemini/config/skills":
                        errors = [
                            f"[ERR] UNSAFE  skills is a managed directory symlink -> {external}",
                            "[ERR]         Managed skill ancestors must be real directories.",
                        ]
                    with ExitStack() as pins:
                        expected = fixture_state(home.parent, pins)
                        # A redirected Codex root stops all healing. Below it,
                        # only links in the unaffected sibling tree are retired.
                        if runtime == "codex" and path != ".codex":
                            for dest, src in LINKS[runtime]:
                                if dest.split("/")[0] != path.split("/")[0]:
                                    link = expected.pop(home / dest)
                                    self.assertTrue(stat.S_ISLNK(link[0]))
                                    self.assertEqual(link[-1], os.fsencode(repo / src))
                                    repairs.append(
                                        f"[OK] RETIRED  {dest} (removed known retired link)"
                                    )
                        result = run("--heal", "--strict")
                        check_report(self, result, runtime, errors, repairs)
                        check_state(self, fixture_state(home.parent), expected)


if __name__ == "__main__":
    unittest.main()

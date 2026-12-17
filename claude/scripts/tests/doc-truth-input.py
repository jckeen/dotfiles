"""Exercise the standalone vendored checker in disposable worktrees."""

import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest

CHECKER = Path(__file__).resolve().parents[1] / "check-doc-truth.sh"


class InputTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name).resolve()
        self.tools = self.repo / "bin"
        self.tools.mkdir()
        self.env = dict(
            HOME=str(self.repo),
            PATH=os.pathsep.join((str(self.tools), os.environ["PATH"])),
            GIT_CONFIG_NOSYSTEM="1",
            GIT_CONFIG_GLOBAL=os.devnull,
            LC_ALL="C",
        )
        self.shell = shutil.which(os.environ.get("DOC_TRUTH_BASH3") or "bash")
        self.assertIsNotNone(self.shell)
        for name in ("git", "grep"):
            target = shutil.which(name)
            self.assertIsNotNone(target)
            self.env["REAL_" + name.upper()] = str(Path(target).absolute())
        self.git("init", "-q", "--template=")
        shutil.copy2(CHECKER, self.repo / "checker")
        self.contract = self.repo / ".doc-contract"
        self.contract.write_bytes(b"SOURCE *.md\nBANNED forbidden\n")
        self.doc = self.repo / "a.md"
        self.doc.write_bytes(b"safe\n")
        self.git("add", "a.md")

    def git(self, *args):
        subprocess.run(["git", *args], env=self.env, cwd=self.repo, check=True)

    def tool(self, name, body):
        target = self.tools / name
        target.write_text("#!/bin/sh\n" + body + "\n")
        target.chmod(0o700)
        self.assertTrue(os.access(target, os.X_OK), "fixture needs executable storage")

    def check(self, rc, *diagnostics, timeout=5, contract=None):
        with subprocess.Popen(
            [self.shell, "./checker", *([contract] if contract else [])],
            env=self.env,
            cwd=self.repo,
            start_new_session=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        ) as child:
            try:
                out, err = child.communicate(timeout=timeout)
            except subprocess.TimeoutExpired:
                os.killpg(child.pid, signal.SIGKILL)
                child.communicate()
                self.fail("checker blocked")
        self.assertEqual(child.returncode, rc, (out, err))
        self.assertEqual(b"doc-truth: OK" in out, rc == 0, (out, err))
        for expected in diagnostics:
            self.assertIn(expected, err)
        return out, err

    def test_unreadable_and_undeclared_are_independent(self):
        self.contract.write_bytes(b"LIVING docs/*.md\n")
        self.doc.unlink()
        self.doc.symlink_to("missing")
        _, err = self.check(1, "a.md — coverage".encode(), "a.md — unreadable".encode())
        self.assertIn(b"2 violation(s)", err)

    def test_unreadable_history_and_fragment_each_report_read_failure(self):
        self.doc.unlink()
        self.doc.symlink_to("gone")
        fragment = self.repo / "changelog.d/entry.md"
        fragment.parent.mkdir()
        fragment.symlink_to("gone")
        self.git("add", str(fragment))
        self.contract.write_bytes(b"HISTORICAL a.md\nLIVING changelog.d/*.md\n")
        _, err = self.check(
            1,
            "a.md — unreadable".encode(),
            "changelog.d/entry.md — unreadable".encode(),
            b"2 violation(s)",
        )
        self.assertNotIn(b"banner", err)

    def test_input_size_limit(self):
        with self.doc.open("wb") as file:
            file.truncate(33 * 1024 * 1024)
        self.check(1, b"size outside supported range")

    def test_device_is_not_an_empty_document(self):
        self.doc.unlink()
        self.doc.symlink_to(os.devnull)
        self.check(1, b"expected a regular file")

    def test_contract_does_not_end_at_literal_end_marker(self):
        self.contract.write_bytes(b"SOURCE *.md\nENDwrong\nBANNED forbidden\n")
        self.doc.write_bytes(b"forbidden")
        self.check(1, b"unknown keyword ENDwrong", "a.md:1 — banned".encode())

    def test_fifo_targets_cannot_block_even_when_content_rules_are_exempt(self):
        pipe = self.repo / "pipe"
        os.mkfifo(pipe)
        self.doc.unlink()
        self.doc.symlink_to(pipe)
        self.assertTrue(self.doc.is_fifo())
        self.contract.write_bytes(b"SOURCE *.md")
        self.check(1, b"unreadable")
        self.contract.unlink()
        self.contract.symlink_to(pipe)
        self.check(1, b"unreadable")

    def test_change_after_staging(self):
        self.doc.unlink()
        self.doc.mkdir()
        self.contract.write_bytes(b"HISTORICAL *.md")
        _, err = self.check(1, b"unreadable")
        self.assertNotIn(b"banner", err)
        self.doc.rmdir()
        self.doc.write_bytes(b"forbidden")
        self.contract.write_bytes(b"SOURCE *.md\nBANNED forbidden")
        self.check(1, "a.md:1 — banned".encode())

    def test_pattern_locale_matches_the_invoking_shell(self):
        self.git("mv", "a.md", "é.md")
        (self.repo / "é.md").write_bytes(b"[x](missing)")
        self.contract.write_bytes(b"SOURCE ?.md\nLIVING *.md")
        self.env.pop("LC_ALL")
        self.env["LANG"] = "C"
        for ctype in (None, "", "C", "C.UTF-8", "en_US.UTF-8"):
            with self.subTest(ctype=ctype):
                if ctype is None:
                    self.env.pop("LC_CTYPE", None)
                else:
                    self.env["LC_CTYPE"] = ctype
                matched = subprocess.run(
                    [self.shell, "-c", '[[ "$1" == ?.md ]]', "probe", "é.md"],
                    env=self.env,
                    capture_output=True,
                )
                self.assertIn(matched.returncode, (0, 1))
                if matched.returncode:
                    self.check(1, b"dead-ref")
                else:
                    self.check(0)

    def test_nested_matcher_runs_the_selected_bash(self):
        selected = self.tools / "selected-bash"
        selected.symlink_to(Path(self.shell).resolve())
        self.shell = str(selected)
        self.tool("bash", "exit 46")
        self.doc.write_bytes(b"forbidden")
        self.check(1, "a.md:1 — banned".encode())

    def test_oversized_guard_preserves_other_diagnostics(self):
        self.contract.write_bytes(b"LIVING *.md\nBANNED " + b"a" * 150000)
        self.doc.write_bytes(b"[broken](missing)")
        self.check(1, b"BANNED expression exceeds", b"dead-ref")

    def test_globs_larger_than_argument_space(self):
        self.contract.write_bytes(
            b"SOURCE docs/missing/*.md\n" * 100000 + b"LIVING *.md\nSOURCE *.md"
        )
        self.doc.write_bytes(b"[x](missing)")
        self.check(1, b"dead-ref", timeout=30)

    def test_many_unterminated_openers(self):
        self.contract.write_bytes(b"LIVING *.md")
        self.doc.write_bytes(b"](" * 100000 + b"\n[link](missing)\n")
        self.check(1, "a.md:2 — dead-ref".encode())

    def test_binary_input(self):
        for body in (b"histor\0ical point-in-time", b"[r\0]: existing", b"[x](existing\0missing)"):
            with self.subTest(body=body):
                self.doc.write_bytes(body)
                self.check(1, b"binary")
        self.doc.write_bytes(b"ok")
        self.contract.write_bytes(b"SOURCE *.md\nBANNED forbid\0den\n")
        self.check(1, b"binary")

    def test_failing_inventory(self):
        self.tool("git", 'if [ "$1" = ls-files ]; then exit 9; fi\nexec "$REAL_GIT" "$@"')
        self.check(1, b"ls-files")

    def test_truncated_inventory_even_on_record_boundary(self):
        self.doc.write_bytes(b"forbidden")
        self.tool("git", 'if [ "$*" = "ls-files -z" ]; then exit 0; fi\nexec "$REAL_GIT" "$@"')
        self.check(1, b"inventory")

    def test_contract_and_document_share_the_original_input(self):
        first = b"SOURCE *.md\nBANNED ^# first$\n# first\n"
        second = b"SOURCE *.md\nBANNED ^# second$\n# second\n"
        alias = self.repo / "other"
        (self.repo / "sub").mkdir()
        # The first regex validation occurs after reading the contract.
        self.tool(
            "grep",
            """
if [ "$1" = -iE ] && [ -e next ]; then
    if [ "$CHANGE" = replace ]; then mv next a.md || exit 9
    else cat next > a.md && rm next || exit 9
    fi
fi
exec "$REAL_GREP" "$@"
""",
        )
        for kind in ("a.md", "./a.md", "sub/../a.md", str(self.doc), "symlink", "hardlink"):
            for change in ("replace", "rewrite"):
                with self.subTest(kind=kind, change=change):
                    alias.unlink(missing_ok=True)
                    argument = kind
                    if kind == "symlink":
                        alias.symlink_to(self.doc)
                        argument = str(alias)
                    elif kind == "hardlink":
                        os.link(self.doc, alias)
                        argument = str(alias)
                    self.env["CHANGE"] = change
                    for body in (first, second):
                        self.doc.write_bytes(body)
                        self.check(1, "a.md:3 — banned".encode(), contract=argument)
                    self.doc.write_bytes(first)
                    (self.repo / "next").write_bytes(second)
                    _, err = self.check(1, "a.md:3 — banned".encode(), contract=argument)
                    self.assertIn(b"^# first$", err)
                    self.assertEqual(self.doc.read_bytes(), second)

    def test_replacement_at_contract_open_is_refused(self):
        # Insert a real rename between alias discovery and the open syscall.
        self.doc.write_bytes(b"SOURCE *.md\n")
        (self.repo / "next").write_bytes(b"SOURCE *.md\n# new version\n")
        self.env["INTERPRETER"] = sys.executable
        self.tool(
            "python3",
            """exec "$INTERPRETER" -IBS -c '
import os, sys
def replace(event, args):
    if event == "open" and args[0] in ("a.md", b"a.md") and os.path.exists("next"):
        os.replace("next", "a.md")
sys.addaudithook(replace)
program = sys.argv.pop(3)
del sys.argv[1:3]
exec(program)
' "$@"
""",
        )
        self.check(1, b"changed before read", contract="a.md")
        self.assertIn(b"new version", self.doc.read_bytes())

    def test_alias_lookup_failure_preserves_other_diagnostics(self):
        self.doc.write_bytes(b"SOURCE other*.md\nBANNED forbidden\n")
        (self.repo / "other.md").write_bytes(b"forbidden")
        self.git("add", "other.md")
        self.env["INTERPRETER"] = sys.executable
        self.tool(
            "python3",
            """exec "$INTERPRETER" -IBS -c '
import os, sys
real = os.stat
def transient(path,*a,**kw):
    if path == b"a.md":
        os.stat = real
        raise PermissionError("temporary denial")
    return real(path,*a,**kw)
os.stat = transient
program = sys.argv.pop(3)
del sys.argv[1:3]
exec(program)
' "$@"
""",
        )
        self.check(
            1,
            "a.md — coverage".encode(),
            "a.md — unreadable".encode(),
            b"temporary denial",
            "other.md:1 — banned".encode(),
            b"3 violation(s)",
            contract="./a.md",
        )

    def test_late_alias_is_not_a_second_read(self):
        self.tool(
            "grep",
            'if [ "$1" = -iE ]; then ln -sf .doc-contract a.md || exit 9; fi\nexec "$REAL_GREP" "$@"',
        )
        self.check(1, "a.md — unreadable".encode(), b"changed before read")
        self.assertTrue(self.doc.samefile(self.contract))

    def test_sibling_with_same_name_is_still_read(self):
        sibling = self.repo / "docs/a.md"
        sibling.parent.mkdir()
        sibling.write_bytes(b"safe\nforbidden\n")
        self.git("add", "docs/a.md")
        self.doc.write_bytes(b"SOURCE *.md\nBANNED ^forbidden$")
        self.check(1, "docs/a.md:2 — banned".encode(), contract="a.md")

    def test_shared_contract_content_resolves_links_from_each_document(self):
        self.doc.write_bytes(b"LIVING *.md\n# [x](present)\n")
        (self.repo / "present").touch()
        alias = self.repo / "docs/rules.md"
        alias.parent.mkdir()
        alias.symlink_to("../a.md")
        self.git("add", "docs/rules.md")
        self.check(1, "docs/rules.md:2 — dead-ref".encode(), b"1 violation(s)", contract="a.md")

    def test_source_changed_between_guards(self):
        self.doc.write_bytes(b"safe\nforbidden\n")
        self.contract.write_bytes(b"SOURCE *.md\nBANNED unused\nBANNED forbidden")
        self.tool("grep", 'case "$1" in -n*) echo safe > a.md ;; esac\nexec "$REAL_GREP" "$@"')
        self.check(1, "a.md:2 — banned".encode())
        self.assertEqual(self.doc.read_bytes(), b"safe\n")

    def test_fifo_swap_after_inventory(self):
        pipe = self.repo / "pipe"
        os.mkfifo(pipe)
        self.tool(
            "git",
            'if [ "$1" = ls-files ]; then ln -sf pipe a.md || exit 99; fi\nexec "$REAL_GIT" "$@"',
        )
        self.check(1, "a.md — unreadable".encode())
        self.assertTrue(self.doc.is_fifo())

    def test_startup_variables_do_not_select_glob_engine(self):
        startup = self.repo / "startup"
        startup.write_text("BASH=/bin/true\n")
        self.env["BASH_ENV"] = str(startup)
        self.doc.write_bytes(b"forbidden")
        self.check(1, "a.md:1 — banned".encode())

    def test_exported_function_cannot_change_tier(self):
        self.env["BASH_FUNC_printf%%"] = "() { builtin printf 0; }"
        self.contract.write_bytes(b"SOURCE docs/*.md\nLIVING *.md")
        self.doc.write_bytes(b"[x](missing)")
        self.check(1, "a.md:1 — dead-ref".encode())

    def test_missing_python(self):
        self.env["PATH"] = str(self.tools)
        self.check(1, b"python3")

    def native_space(self, char):
        native = subprocess.run(
            [self.shell, "-c", '[[ "$1" == [[:space:]] ]]', "space", char],
            env=self.env,
            capture_output=True,
        )
        self.assertIn(native.returncode, (0, 1))
        return native.returncode == 0

    def test_locale_contract_spacing(self):
        self.doc.write_bytes(b"forbidden")
        space = "\u2003"
        for locale in ("C", "C.UTF-8", "en_US.UTF-8"):
            self.env["LC_ALL"] = locale
            recognized = self.native_space(space)
            for ending in ("", "\n", "\r\n"):
                with self.subTest(locale=locale, ending=ending):
                    self.contract.write_bytes(
                        f"SOURCE *.md\nBANNED forbidden{space}{ending}".encode()
                    )
                    if not recognized:
                        self.check(0)
                    else:
                        self.check(1, b"matches /forbidden/")
                        self.contract.write_bytes(
                            f"{space}# note\nLIVING{space}a.md{space}\nBANNED:LIVING{space}forbidden{space}{ending}".encode()
                        )
                        self.check(1, "a.md:1 — banned".encode(), b"1 violation(s)")

    def test_long_whitespace_does_not_hide_later_rules(self):
        self.env["LC_ALL"] = "C.UTF-8"
        self.doc.write_bytes(b"forbidden")
        spaces = b" " * 100_000
        self.contract.write_bytes(
            b"#"
            + spaces * 10
            + b"\nSOURCE unused*"
            + spaces
            + b"x\nSOURCE unused*\xff"
            + spaces
            + b"\nSOURCE"
            + spaces
            + b"*.md\nBANNED forbidden"
        )
        self.check(1, b"matches /forbidden/", b"1 violation(s)", timeout=10)

    def test_byte_fallback_is_local_to_one_contract_line(self):
        self.doc.write_bytes(b"blocked\xff\nforbidden")
        self.contract.write_bytes(
            b"SOURCE *.md\nBANNED blocked\xff  \nBANNED forbidden" + "\u2003".encode()
        )
        self.env.pop("LC_ALL")
        for key in ("LANG", "LC_CTYPE", "LC_ALL"):
            with self.subTest(key=key):
                self.env[key] = "C.UTF-8"
                count = 2 if self.native_space("\u2003") else 1
                _, err = self.check(1, b"matches /blocked\xff/", f"{count} violation(s)".encode())
                self.assertEqual(b"matches /forbidden/" in err, count == 2)
                del self.env[key]

    def test_incomplete_character_never_eats_a_record_boundary(self):
        self.env["LC_ALL"] = "C.UTF-8"
        for suffix in (b"\xc3", b"\xe2\x80", b"\xf0\x9f\x8c", b"\xff"):
            with self.subTest(suffix=suffix):
                self.contract.write_bytes(b"SOURCE unused*" + suffix + b"\nSOURCE *.md")
                self.check(0)
                self.doc.write_bytes(b"blocked" + suffix)
                self.contract.write_bytes(b"SOURCE *.md\nBANNED blocked" + suffix)
                self.check(1, b"matches /blocked" + suffix + b"/")

    def test_grep_passes_must_cover_every_line_together(self):
        for option, line in (("-niE", 3), ("-nviE", 4)):
            with self.subTest(option=option):
                self.tool(
                    "grep",
                    f"""if [ "$1" = {option} ]; then
    head -n 2 | "$REAL_GREP" "$@"
    exit $?
fi
exec "$REAL_GREP" "$@"
""",
                )
                self.doc.write_bytes(b"forbidden\nsafe\nforbidden\nsafe\n")
                self.check(1, f"a.md — scan-error — incomplete grep output at line {line}".encode())
                # A shorter pass can omit a suffix selected entirely by its complement.
                if option == "-niE":
                    self.doc.write_bytes(b"safe\nsafe\nsafe")
                    self.check(0)
                else:
                    self.doc.write_bytes(b"safe\nsafe\nforbidden")
                    self.check(1, "a.md:3 — banned".encode(), b"1 violation(s)")

    def test_scan_consumption(self):
        self.doc.write_bytes(b"safe\n" * 8192 + b"forbidden\n")
        for command in ("exit 2", "exit 1", "kill -KILL $$"):
            with self.subTest(command=command):
                self.tool(
                    "grep",
                    'case " $* " in *" -n"*) ' + command + ' ;; esac\nexec "$REAL_GREP" "$@"',
                )
                self.check(1, "a.md — scan-error".encode())

    def test_live_content_with_ere_and_shell_patterns(self):
        self.env["BASHOPTS"] = "nocasematch"
        self.contract.write_bytes(b"HISTORICAL A.md*\nSOURCE [a-z].md\nBANNED ^F[[:alpha:]]+$")
        self.doc.write_bytes(b"\n\nforbidden")
        self.check(1, "a.md:3 — banned".encode())

    def test_short_read_regular_file(self):
        source = Path("/proc/self/mem")
        if not source.is_file():
            self.skipTest("requires procfs")
        self.doc.unlink()
        self.doc.symlink_to(source)
        self.check(1, b"unreadable")

    def test_trailing_blanks_and_missing_final_newline(self):
        self.contract.write_bytes(b"SOURCE *.md\nBANNED ^$")
        self.doc.write_bytes(b"text\n\n")
        self.check(1, "a.md:2 — banned".encode())
        self.doc.write_bytes(b"text")
        self.check(0)


if __name__ == "__main__":
    unittest.main()

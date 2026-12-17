"""Exercise sync through the real shell with disposable plugin state and a recording CLI."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SYNC = Path(__file__).resolve().parents[1] / "sync-plugins.sh"
REMOVALS = "# removed: old@m\n# removed: other@m\n"
PROJECT = "# [per-project]\nfirst@m\nsecond@m\n"


class SyncTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.manifest = self.root / "claude/plugins.txt"
        self.manifest.parent.mkdir()
        self.manifest.write_text(REMOVALS + PROJECT)
        self.profile = self.root / ".claude"
        self.registry = self.profile / "plugins/installed_plugins.json"
        self.registry.parent.mkdir(parents=True)
        self.registry.write_text(
            json.dumps({"plugins": {name: [{"scope": "user"}] for name in ("first@m", "second@m")}})
        )
        self.settings = self.profile / "settings.json"
        self.settings.write_text("{}")
        self.tools = self.root / "tools"
        self.tools.mkdir()
        self.shell_options = []
        self.sync = SYNC
        self.calls = self.root / "calls"
        self.cli = self.tools / "claude"
        self.cli.write_text('#!/bin/sh\nprintf "%s\\n" "$*" >> "$HOME/calls"\n')
        self.cli.chmod(0o700)
        for name in ("bash", "env", "dirname", "cat", "grep", "awk", "tail", "tr", "readlink"):
            (self.tools / name).symlink_to(shutil.which(name))
        self.python = self.tools / "python3"
        self.python.symlink_to(sys.executable)

    def check(self, *warnings, calls=(), success=False, locale="C", xdg=None):
        self.calls.write_text("")
        result = subprocess.run(
            [self.tools / "bash", *self.shell_options, self.sync],
            cwd=self.root,
            env=dict(
                LC_ALL=locale,
                HOME=str(self.root),
                **({"XDG_CONFIG_HOME": str(xdg)} if xdg else {}),
                DOTFILES_DIR=str(self.root),
                PATH=str(self.tools),
            ),
            capture_output=True,
            text=True,
            timeout=5,
            stdin=subprocess.DEVNULL,
        )
        self.assertEqual(result.returncode, 0 if success else 1, result)
        for text in warnings:
            self.assertIn(text, result.stderr, result)
        self.assertEqual(self.calls.read_text().splitlines(), list(calls), result)
        return result

    @unittest.skipIf(os.geteuid() == 0, "root can bypass directory permissions")
    def test_denied_ancestor(self):
        for directory in (self.profile, self.registry.parent):
            self.manifest.write_text(REMOVALS)
            directory.chmod(0)
            try:
                self.check("old@m", "other@m")
                self.manifest.write_text(REMOVALS + PROJECT)
                if directory == self.profile:
                    self.check("old@m", "other@m", "settings.json")
                else:
                    self.cli.unlink()
                    self.check("old@m", "other@m", "CLI")
            finally:
                directory.chmod(0o700)

    def test_independent_failures(self):
        self.registry.write_text("{")
        self.settings.write_text("[]")
        self.check("old@m", "other@m", "settings.json")
        self.settings.write_text('{"enabledPlugins":{"first@m":true}}')
        with self.cli.open("a") as file:
            file.write("exit 2\n")
        self.check("old@m", "other@m", calls=["plugin disable --scope user first@m"])

    def test_invalid_settings(self):
        for data in (
            b"[]",
            b'{"enabledPlugins":null}',
            b'{"enabledPlugins":{"first@m":1}}',
            b'{"enabledPlugins":{"first@m":null}}',
            b'{"other":NaN}',
            "{}".encode("utf-16"),
            b"\xef\xbb\xbf{}",
            b" " * (1024 * 1024) + b"{}",
        ):
            with self.subTest(prefix=data[:40]):
                self.settings.write_bytes(data)
                self.check("settings.json")
        self.settings.unlink()
        self.settings.symlink_to("missing")
        self.check("settings.json")

    def test_ambiguous_manifest_refused_before_cli(self):
        self.save_selection()
        self.registry.write_text('{"plugins":{"old@m":[{}],"other@m":[{}]}}')
        for python in (True, False):
            if not python:
                self.python.unlink()
            for locale in ("C", "C.UTF-8"):
                for text in (
                    "#\u2003[Per-Project]\na@m",
                    "\ufeff# [per-project]\na@m",
                    "# [per-project]\na@m\u2003",
                    "a@openai-codex\u00a0",
                    "#\u3000removed: first@m\na@m",
                    "a @m",
                    "a@\0m",
                    "# note\0text",
                    "# comment\x01",
                    "# [per-project]\n#\u00a0[global]\na@m",
                    "# removed: old@m\u2028",
                ):
                    with self.subTest(python=python, locale=locale, text=text):
                        self.manifest.write_text(text + "\n" + REMOVALS)
                        self.check("manifest", "old@m", "other@m", locale=locale)
                self.manifest.write_text("# Unicode — 日本語\n# [GLOBAL] — x\r\n a@m\t# 🦊")
                self.check(calls=["plugin install a@m"], success=True, locale=locale)

    def test_unicode_comments_preserve_scope(self):
        self.manifest.write_text("# removed: a@m\n# [Per-Project] — 日本語\r\na@m # note ➜")
        for locale in ("C", "C.UTF-8"):
            self.check(
                calls=["plugin install a@m", "plugin disable --scope user a@m"],
                success=True,
                locale=locale,
            )

    def test_unicode_prose_does_not_set_scope_or_block_global_fallback(self):
        self.save_selection()
        self.shell_options = ["-O", "nocasematch", "-O", "extglob"]
        for python in (True, False):
            if not python:
                self.python.unlink()
            for locale in ("C", "C.UTF-8"):
                with self.subTest(python=python, locale=locale):
                    self.manifest.write_text(
                        "# [GLOBAL] (unlike [per-project])\r\n#\u00a0[notes]\n"
                        "# → [per-project]\n#\u2003[global notes]\n# 日本語\nnew@m"
                    )
                    self.check(calls=["plugin install new@m"], success=True, locale=locale)

    def test_duplicate_entries_do_not_repeat_actions(self):
        self.settings.write_text('{"enabledPlugins":{"first@m":true}}')
        self.manifest.write_text("# [Per-Project]\nfirst@m\nfirst@m # still active\n")
        self.check(calls=["plugin disable --scope user first@m"], success=True)
        self.manifest.write_text(
            "new@m\nnew@m\n# [per-project]\nother@m\n#\u00a0[notes]\nother@m\n"
        )
        self.check(
            calls=[
                "plugin install new@m",
                "plugin install other@m",
                "plugin disable --scope user other@m",
            ],
            success=True,
        )

    def test_conflicting_scopes_block_all_actions_and_report_removals(self):
        for first, second in (("GLOBAL", "Per-Project"), ("per-project", "global")):
            with self.subTest(first=first):
                self.manifest.write_text(
                    f"# [{first}]\nfirst@m\n# [{second}]\nfirst@m\n" + REMOVALS
                )
                self.check("manifest", "old@m", "other@m")

    def save_selection(self, data=b"services=claude,codex\n"):
        selection = self.root / ".config/dotfiles/services"
        selection.parent.mkdir(parents=True, exist_ok=True)
        selection.write_bytes(data)
        return selection

    def test_selection_last_assignment_and_aliases(self):
        selection = self.save_selection()
        target = self.root / "saved"
        selection.rename(target)
        selection.symlink_to(target)
        self.manifest.write_text("new@m\nskip@openai-codex\n")
        for python in (True, False):
            if not python:
                self.python.unlink()
            with self.subTest(python=python):
                target.write_bytes(b"services=all\r\n services = CLAUDE-code, agy # chosen")
                self.check(calls=["plugin install new@m"], success=True)
                target.write_text("services=codex\n")
                self.check(success=True)
                target.write_bytes(b"services=claude\n# trailing\x00\n")
                self.check("selection")

    def test_selection_recovery_preserves_choices(self):
        self.manifest.write_text("new@m\nskip@openai-codex\n")
        xdg = self.root / "custom"
        selection = xdg / "dotfiles/services"
        selection.parent.mkdir(parents=True)
        for data in (b"services=bogus\n", b"services=claude\n# damaged\x00\n"):
            with self.subTest(data=data):
                selection.write_bytes(data)
                result = self.check(
                    "/custom/dotfiles/services", "back up", "services=", "only", "retry", xdg=xdg
                )
                self.assertNotIn("--select-services", result.stderr)
                self.assertEqual(selection.read_bytes(), data)
                backup = self.root / "services.backup"
                shutil.copyfile(selection, backup)
                selection.write_text("services=claude\n")
                self.check(calls=["plugin install new@m"], success=True, xdg=xdg)
                self.assertEqual(backup.read_bytes(), data)

    @unittest.skipIf(os.geteuid() == 0, "root can bypass directory permissions")
    def test_hidden_selection_cannot_authorize_sync(self):
        selection = self.save_selection(b"services=codex\n")
        for python in (True, False):
            if not python:
                self.python.unlink()
            for path in (selection, selection.parent, selection.parent.parent):
                with self.subTest(path=path, python=python):
                    mode = path.stat().st_mode
                    path.chmod(0)
                    try:
                        result = self.check(
                            "selection", "old@m", "other@m", "access", "/.config/dotfiles/services"
                        )
                        self.assertNotIn("plugin scopes", result.stderr)
                    finally:
                        path.chmod(mode)
                    self.check(success=True)

    def test_unknown_selection_preserves_pending_names(self):
        self.manifest.write_text(REMOVALS + "# removed: skip@openai-codex\n# removed: a@m\na@m\n")
        config = self.root / ".config"
        config.symlink_to("missing")
        self.check("selection", "old@m", "other@m", "skip@openai-codex")
        config.unlink()
        config.touch()
        self.check("selection", "old@m", "other@m", "skip@openai-codex")
        config.unlink()
        selection = self.save_selection()
        selection.unlink()
        os.mkfifo(selection)
        self.check("selection", "old@m", "other@m", "skip@openai-codex")
        selection.unlink()
        self.check(calls=["plugin install a@m"], success=True)

    def test_saved_selection_replaced_during_open(self):
        self.save_selection(b"services=codex\n")
        self.on_open("services", 'Path(".config/dotfiles/services").write_text("services=all")')
        self.check("selection", "old@m", "other@m")
        self.assertEqual((self.root / ".config/dotfiles/services").read_text(), "services=all")

    def test_failed_selection_reader_never_grants_default(self):
        self.manifest.write_text("new@m\n" + REMOVALS)
        self.python.unlink()
        for command in (
            "exit 0",
            "printf absent",
            r"printf 'Sservices=all\000\n'",
            r"printf 'S16:services=all\n'",
            f'"{sys.executable}" "$@"; exit 8',
        ):
            with self.subTest(command=command):
                self.python.write_text("#!/bin/sh\n" + command + "\n")
                self.python.chmod(0o700)
                self.check("selection", "old@m", "other@m")

    def test_truncated_whitespace_filter_cannot_hide_last_assignment(self):
        self.manifest.write_text("new@m\n" + REMOVALS)
        self.save_selection(b"services=all\nservices=codex\n")
        tr = self.tools / "tr"
        real = tr.resolve()
        tr.unlink()
        tr.write_text(f"""#!/bin/sh
if [ "$1" = -d ]; then
  if [ -e "$HOME/first" ]; then cat >/dev/null; exit 0; fi
  : > "$HOME/first"
fi
exec "{real}" "$@"
""")
        tr.chmod(0o700)
        self.check("selection", "old@m", "other@m")

    def test_failed_selection_cat_without_python(self):
        self.python.unlink()
        self.manifest.write_text("new@m\n")
        self.save_selection(b"services=all\nservices=codex\n")
        cat = self.tools / "cat"
        real = cat.resolve()
        cat.unlink()
        cat.write_text(f"""#!/bin/sh
case "$2" in */services) printf 'services=all\\n'; exit 8;; esac
exec "{real}" "$@"
""")
        cat.chmod(0o700)
        self.check("selection")

    def fake_state(self, command):
        # Supply genuine selection evidence so malformed state responses
        # still exercise registry and settings validation.
        self.python.write_text(
            f'#!/bin/sh\nif [ "$3" = --selection ]; then exec "{sys.executable}" "$@"; fi\n'
            + command
            + "\n"
        )
        self.python.chmod(0o700)

    def test_missing_python(self):
        self.python.unlink()
        self.registry.unlink()
        self.settings.unlink()
        self.check("old@m", "other@m", "python3", "selection")
        self.manifest.write_text("global@m")
        self.check("selection", "python3")
        self.save_selection()
        self.manifest.write_text(REMOVALS + PROJECT)
        self.check("old@m", "other@m", "python3", "settings.json")
        self.manifest.write_text("global@m")
        self.check(calls=["plugin install global@m"], success=True)

    def test_failed_interpreter(self):
        self.python.unlink()
        for command in (
            "exit 0",
            "printf K1100:K00",
            r"printf 'K110:K00:end\n'",
            r"printf 'K1100:K0:end\n'",
            f'"{sys.executable}" "$@"; exit 8',
            f'"{sys.executable}" "$@"; kill -TERM $$',
        ):
            with self.subTest(command=command):
                self.fake_state(command)
                self.check("old@m", "other@m", "settings.json")

    def test_failed_manifest_reader(self):
        cat = self.tools / "cat"
        real = cat.resolve()
        cat.unlink()
        cat.write_text(f'#!/bin/sh\n"{real}" "$@"\nexit 8\n')
        cat.chmod(0o700)
        self.check("manifest", "old@m", "other@m")

    def test_incomplete_manifest_filter(self):
        tr = self.tools / "tr"
        tr.unlink()
        tr.write_text('#!/bin/sh\nwhile IFS= read -r line; do echo "$line"; done\n')
        tr.chmod(0o700)
        self.check("manifest", "old@m", "other@m")

    def test_failed_filter_after_complete_response(self):
        tr = self.tools / "tr"
        tr.unlink()
        real = shutil.which("tr")
        tr.write_text(f"""#!/bin/sh
if [ "$1" = "-c" ]; then cat; exit 8; fi
exec "{real}" "$@"
""")
        tr.chmod(0o700)
        self.check("old@m", "other@m", "settings.json")

    def test_malformed_frame_cannot_authorize_removal(self):
        # If Bash loses the NUL or trailing line breaks, the result can
        # incorrectly mark old@m as installed even on a fresh machine.
        self.python.unlink()
        self.registry.unlink()
        self.settings.unlink()
        for frame in (
            r"K11\00010:K00:end\n",
            r"K1110:K00:end\000\n",
            r"K1110:K00:end",
            r"K1110:K00:end\n\n",
        ):
            with self.subTest(frame=frame):
                self.fake_state(f"printf '{frame}'\n")
                self.check("old@m", "other@m", "settings.json")

    def test_removal_only_responses(self):
        self.shell_options = ["-O", "nocasematch", "-O", "extglob"]
        self.python.unlink()
        for frame in (
            "K1:F:end",
            "K1:U:end",
            "K0:U:end",
            "k1:k:end",
            "K1:K:END",
            r"K1:K:end\377",
            "K1:K:end\\nextra",
            "K10:K:end",
        ):
            with self.subTest(frame=frame):
                self.manifest.write_text("# removed: old@m\n" * (2 if frame == "K10:K:end" else 1))
                self.fake_state(f"printf '{frame}\\n'\n")
                self.check("old@m")

    def test_excess_bits_after_deduplication(self):
        self.manifest.write_text("# [per-project]\nold@m\nold@m\n")
        self.python.unlink()
        for frame in ("K10:K0:end", "K1:K10:end"):
            with self.subTest(frame=frame):
                self.fake_state(f"printf '{frame}\\n'\n")
                self.check("settings.json")

    def test_manifest_matching_is_literal(self):
        self.shell_options = ["-O", "nocasematch", "-O", "extglob"]
        self.registry.write_text('{"plugins":{"old@m":[{}],"Old@m":[{}]}}')
        self.manifest.write_text("# REMOVED: old@m\n")
        self.check(success=True)
        self.manifest.write_text("# removed: old@m\nOld@m\n")
        self.check(
            calls=["plugin install Old@m", "plugin uninstall --scope user old@m"], success=True
        )
        self.manifest.write_text("# removed: old@m\n" * 2)
        self.check(calls=["plugin uninstall --scope user old@m"], success=True)
        self.manifest.write_text("# removed: old@m\nold@m\n")
        self.check(success=True)

    def test_symlink_and_unrelated_keys(self):
        self.registry.write_text(
            json.dumps(
                {"plugins": {name: [{}] for name in ("first@m", "second@m", "unrelated\nold@m")}}
            )
        )
        self.settings.unlink()
        target = self.root / "linked"
        self.settings.symlink_to(target)
        target.write_text(
            json.dumps(
                {"enabledPlugins": {"elsewhere": None, "other\nsecond@m": True, "first@m": True}}
            )
        )
        self.check(calls=["plugin disable --scope user first@m"], success=True)

    def test_pending_removals_survive_settings_and_cli_failures(self):
        self.registry.write_text('{"plugins":{"old@m":[{}],"other@m":[{}]}}')
        self.settings.write_text("null")
        self.check("old@m", "other@m", "settings.json")
        self.settings.write_text("{}")
        self.cli.unlink()
        self.check("old@m", "other@m", "CLI")

    def on_open(self, name, action):
        self.python.unlink(missing_ok=True)
        launcher = self.root / "launch.py"
        launcher.write_text(f"""
import os, runpy, sys
from pathlib import Path
def swap(event, args):
    if event == "open" and args[0] == {name!r}:
        {action}
sys.addaudithook(swap)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")
""")
        self.python.write_text(f'#!/bin/sh\nshift\nexec "{sys.executable}" -IBS launch.py "$@"\n')
        self.python.chmod(0o700)

    def test_change_before_open_invalidates_both_inputs(self):
        for path in (self.registry, self.settings):
            for action in ("write_bytes(b'')", "unlink()"):
                with self.subTest(file=path.name, action=action):
                    target = self.root / ("linked-" + path.name)
                    path.unlink()
                    path.symlink_to(target)
                    target.write_text('{"plugins":{"first@m":[{}]}}')
                    self.on_open(path.name, f"Path({target.name!r}).{action}")
                    self.check("old@m", "other@m", "settings.json")
                    self.assertFalse(target.exists() and target.stat().st_size > 0)
            path.unlink()
            path.write_text('{"plugins":{}}')

    def test_scope_marker_never_reaches_cli(self):
        self.manifest.write_text("# [per-project]\n__scope_end__@market")
        self.check(
            calls=[
                "plugin install __scope_end__@market",
                "plugin disable --scope user __scope_end__@market",
            ],
            success=True,
        )

    @unittest.skipIf(os.geteuid() == 0, "root can bypass file permissions")
    def test_stable_registry_denial_preserves_settings_check(self):
        self.settings.write_text('{"enabledPlugins":{"first@m":true}}')
        self.registry.chmod(0)
        self.check(
            "old@m",
            "other@m",
            calls=[
                "plugin disable --scope user first@m",
                "plugin install first@m",
                "plugin disable --scope user first@m",
                "plugin install second@m",
                "plugin disable --scope user second@m",
            ],
        )

    def test_scope_failure_reports_every_pending_removal(self):
        self.manifest.write_text(REMOVALS + REMOVALS + PROJECT)
        awk = self.tools / "awk"
        awk.unlink()
        for command in (None, "exit 8", "exit 0", "echo first@m"):
            with self.subTest(command=command):
                if command:
                    awk.write_text("#!/bin/sh\n" + command + "\n")
                    awk.chmod(0o700)
                self.check("old@m", "other@m")

    def test_scope_disagreement_with_complete_output_blocks_every_action(self):
        # A complete-looking scope stream can still omit a real project ID.
        awk = self.tools / "awk"
        real = awk.resolve()
        awk.unlink()
        awk.write_text(f'#!/bin/sh\n"{real}" "$@" | grep -vx first@m\n')
        awk.chmod(0o700)
        self.registry.write_text('{"plugins":{"old@m":[{}],"other@m":[{}]}}')
        self.check("manifest", "old@m", "other@m")

    def test_selection_must_match_every_active_decision(self):
        selection = self.root / ".config/dotfiles/services"
        selection.parent.mkdir(parents=True)
        selection.write_text("services=claude\n")
        # Deselection must never turn an active ID into a pending removal.
        self.registry.write_text('{"plugins":{"skip@openai-codex":[{}]}}')
        self.manifest.write_text(
            "# removed: skip@openai-codex\nnew@m\nskip@openai-codex\n" + REMOVALS
        )
        self.check(calls=["plugin install new@m"], success=True)

        checkout = self.root / "checkout"
        self.sync = checkout / "claude/scripts" / SYNC.name
        self.sync.parent.mkdir(parents=True)
        for name in (SYNC.name, "checker-lib.sh", "sync-plugin-state.py"):
            shutil.copy2(SYNC.parent / name, self.sync.parent / name)
        shutil.copy2(SYNC.parents[2] / "lib-checks.sh", checkout)
        services = SYNC.parents[2] / "lib-services.sh"
        for output in (
            "!",
            "new@m !",
            "new@m new@m old@m other@m !",
            "new@m skip@openai-codex old@m other@m !",
            "! new@m old@m other@m !",
        ):
            with self.subTest(output=output):
                (checkout / services.name).write_text(
                    services.read_text()
                    + f"\nservices_filter_plugins() {{ cat >/dev/null; printf '%s\\n' {output}; }}\n"
                )
                self.check("manifest", "old@m", "other@m")

    def test_removals_respect_selected_services(self):
        selection = self.root / ".config/dotfiles/services"
        selection.parent.mkdir(parents=True)
        selection.write_text("services=claude\n")
        self.registry.write_text('{"plugins":{"skip@openai-codex":[{}],"old@m":[{}]}}')
        removed = "# removed: skip@openai-codex\n"
        self.manifest.write_text(removed + REMOVALS)
        self.check(calls=["plugin uninstall --scope user old@m"], success=True)
        self.manifest.write_text(removed)
        self.check(success=True)
        selection.write_text("services=claude,codex\n")
        self.check(calls=["plugin uninstall --scope user skip@openai-codex"], success=True)
        selection.write_text("services=claude\n")
        self.python.unlink()
        self.check(success=True)
        self.manifest.write_text(removed + "new@m\n")
        self.check(calls=["plugin install new@m"], success=True)

    def test_registry_changes_while_settings_open(self):
        self.on_open(
            "settings.json", 'Path(".claude/plugins/installed_plugins.json").write_bytes(b"")'
        )
        for exists in (True, False):
            with self.subTest(exists=exists):
                if exists:
                    self.registry.write_text('{"plugins":{"old@m":[{}]}}')
                else:
                    self.registry.unlink()
                self.check("old@m", "other@m", "settings.json")
                self.assertEqual(self.registry.read_bytes(), b"")

    def test_profile_changes_while_registry_opens(self):
        self.on_open(
            "installed_plugins.json", 'os.rename(".claude", "original"); os.mkdir(".claude")'
        )
        self.check("old@m", "other@m", "settings.json")
        self.assertTrue((self.root / "original/plugins/installed_plugins.json").is_file())

    def test_absent_or_unusable_ancestor(self):
        self.profile.rename(self.root / "saved")
        self.manifest.write_text(REMOVALS)
        self.check(success=True)
        self.profile.symlink_to("missing")
        self.check("old@m", "other@m")
        self.profile.unlink()
        self.profile.write_text("not a directory")
        self.check("old@m", "other@m")


if __name__ == "__main__":
    unittest.main()

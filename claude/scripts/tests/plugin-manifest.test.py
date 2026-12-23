#!/usr/bin/env python3
"""The cloud plugin (.claude-plugin/) points at files that live elsewhere in the
repo, and nothing local loads it, so a moved skill would only fail in a cloud
session. Resolve every path the manifests name. Run directly.

Running this file also runs claude/scripts/tests/review-bench.test.py, which checks
the review cases in the plugin's evals/ directory."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[3]
PLUGIN = json.loads((ROOT / ".claude-plugin/plugin.json").read_text(encoding="utf-8"))
MARKET = json.loads((ROOT / ".claude-plugin/marketplace.json").read_text(encoding="utf-8"))


class PluginManifest(unittest.TestCase):
    def test_skills_resolve(self) -> None:
        self.assertTrue(PLUGIN["skills"])
        for path in PLUGIN["skills"]:
            with self.subTest(path):
                self.assertTrue((ROOT / path / "SKILL.md").is_file())

    def test_agents_resolve(self) -> None:
        self.assertTrue(PLUGIN["agents"])
        for path in PLUGIN["agents"]:
            with self.subTest(path):
                self.assertTrue((ROOT / path).is_file())

    def test_hook_commands_are_executable(self) -> None:
        commands = [
            hook["command"]
            for groups in PLUGIN["hooks"].values()
            for group in groups
            for hook in group["hooks"]
        ]
        self.assertTrue(commands)
        for command in commands:
            with self.subTest(command):
                match = re.fullmatch(r'"\$\{CLAUDE_PLUGIN_ROOT\}"/(\S+)', command)
                self.assertIsNotNone(match)
                self.assertTrue(os.access(ROOT / match[1], os.X_OK))

    def test_marketplace_lists_the_plugin(self) -> None:
        self.assertEqual(
            [(entry["name"], entry["source"]) for entry in MARKET["plugins"]],
            [(PLUGIN["name"], "./")],
        )

    def test_review_cases(self) -> None:
        suite = ROOT / "claude/scripts/tests/review-bench.test.py"
        done = subprocess.run([sys.executable, str(suite)], capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stderr)


if __name__ == "__main__":
    unittest.main()

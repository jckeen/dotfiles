## 2026-12-15 — fix: verify documentation inputs before checking their contents

- The standalone doc-contract checker now requires Python 3.9 or newer.
  ADR 0011 explains how to prepare a receiving repository before upgrading.
- Check each worktree input once, reject unreadable or inconsistent files
  even on exempt paths, and verify that grep results cover the whole input.
  An unreadable path still receives its own coverage diagnostic when undeclared.

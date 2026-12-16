## 2026-12-15 — fix(plugins): verify user state before sync (#894)

- Sync reports pending removals it cannot evaluate and fails when it cannot
  verify selected per-project settings. Inaccessible directories and broken
  links no longer count as absent files.
- Python 3 is required for these checks, including on a fresh machine.
  Global-only installs retain the fallback to the Claude CLI.
- Sync processes duplicate entries once and refuses conflicting scopes,
  ambiguous directives and malformed IDs before calling the CLI. Unicode
  prose in comments, including bracketed notes, remains supported.

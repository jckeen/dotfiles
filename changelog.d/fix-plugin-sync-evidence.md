## 2026-12-15 — fix(plugins): verify user state before sync (#894)

- Sync reports pending removals it cannot evaluate and fails when it cannot
  verify selected per-project settings. Inaccessible directories and broken
  links no longer count as absent files. Sync leaves plugins for deselected
  services installed, even when the manifest marks them removed.
- Registry and settings reads are limited to 1 MiB per file. A null
  `enabledPlugins` map or null setting for a selected per-project plugin
  fails the enablement check.
- Python 3 is required for these checks, including on a fresh machine.
  Sync also requires Python to confirm a missing service selection before
  defaulting to all services. Without Python, global-only installs require
  an explicit readable selection saved by setup.
- Sync processes duplicate entries once and refuses conflicting scopes,
  ambiguous directives and malformed IDs before calling the CLI. Unicode
  prose in comments, including bracketed notes, remains supported.

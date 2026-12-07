## 2026-12-07 — fix(check): memory findings and debug/latest no longer block the launcher (#817, #818)

- **Why**: `cc` refused to start whenever the health audit found a memory-link
  problem, for example after a checkout was renamed, and the WRONG message
  told the user to run `setup.sh`, which can do harm in that case.
- **Memory-link findings are advisory (`lib-checks.sh`)**: a MISSING, WRONG,
  NOT LINKED or BROKEN memory link still prints a `[WARN]` line, but adds to
  neither the error nor the warning count, and `check_claude_memory_links`
  always returns 0. The WRONG message no longer suggests `setup.sh`.
- **Exact-path exemptions in `check-claude.sh`**: in both the orphan and the
  broken-link sweep, a dangling `~/.claude/debug/latest` (owned by Claude
  Code) is skipped, and a dangling `~/.claude/projects/KEY/memory` prints one
  `[WARN]` and counts nothing; a link the memory audit already reported is
  not printed again, and `--fix` never removes one. Any other dangling link,
  including other entries under `projects/`, keeps its severity.
- **`setup.sh --check` / `--repair`** no longer count memory-link findings as
  errors. The private repo's own `bootstrap.sh --check` is unchanged.
- **Docs**: the README gains an "Operating assumptions" section (one user,
  one machine, `setup.sh` run by hand and never twice at once, no hostile
  local user; review scope follows it). The README and `CLAUDE-GUIDE.md`
  now say a memory finding is a warning, not a launch blocker.
- **Tests**: `launcher-regressions.test.py` now expects WRONG, MISSING and
  NOT LINKED memory findings to pass with a `[WARN]`, and covers dangling
  `debug/latest` and `projects/KEY/memory` links (exit 0) against a dangling
  `projects/KEY/other` link (still fails) under `check-claude.sh`,
  `check-claude.sh --heal` and `setup.sh --check`.

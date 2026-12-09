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
  not printed again (`check_claude_memory_links` starts that list empty, so
  nothing inherited from the environment hides a warning), and `--fix` never
  removes one. Any other dangling link,
  including other entries under `projects/`, keeps its severity.
- **`setup.sh --check` / `--repair`** no longer count memory-link findings as
  errors. The private repo's own `bootstrap.sh --check` is unchanged and
  keeps its own exit code: when it fails, the setup audit still fails.
- **Docs**: the README gains an "Operating assumptions" section: one user
  on one machine, no hostile local user, `setup.sh` run by hand, a repair
  `cc` may start on its own, and several launchers running at once. It
  says the launch stops only on what `check-claude.sh --heal` still reports
  after healing and names the three findings that never stop it. The memory section says a
  private `bootstrap.sh --check` keeps its own exit code. `CLAUDE-GUIDE.md`
  matches.
- **Tests**: `launcher-regressions.test.py` now expects WRONG, MISSING and
  NOT LINKED memory findings to pass with a `[WARN]` under `check-claude.sh`
  and `setup.sh --check`. Dangling `debug/latest` and `projects/KEY/memory`
  links exit 0 under `check-claude.sh`, `check-claude.sh --heal` and
  `setup.sh --check`; a dangling `projects/KEY/other` link still fails
  `check-claude.sh` and `check-claude.sh --heal`. Under `--fix` and
  `--fix --heal` every exempt link keeps its target, `debug/latest` included
  while it points into dotfiles where the orphan sweep would delete it, and
  a non-exempt orphan is still cleaned.
- **The exemption does not depend on output**: `advisory_link` returns 0
  once the path shape matches, so a failed write cannot send an exempt link
  to the `--fix` removal branch.
- **Portability**: the broken-link sweep in `check-claude.sh` no longer uses
  the GNU-only `find -xtype`; it lists links and tests each target, so it
  also runs on stock macOS (#839).

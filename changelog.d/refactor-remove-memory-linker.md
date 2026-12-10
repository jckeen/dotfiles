## 2026-12-10 — refactor(setup): remove the project-memory linker and link audit (#817, #818, #819)

- **Why**: `setup.sh` computed Claude Code's project key to replace each
  `~/.claude/projects/KEY/memory` with a symlink into `claude-memory`. The key
  was wrong for some paths (#818), the remove-and-relink step was racy (#819),
  and a renamed checkout made the audit fail (#817). Claude Code's own
  `autoMemoryDirectory` setting does the job without any of that.
- **Removed**: `link_project_memory` and its loop and project-key code in
  `setup.sh`; `check_claude_memory_links`, `_check_one_claude_memory_link` and
  `MEMORY_LINKS_REPORTED` in `lib-checks.sh`; their calls in `setup.sh`'s
  health audit and in `check-claude.sh`, with the empty "Checking memory
  repo..." heading. `setup.sh` now manages nothing under `~/.claude/projects`
  and adds no replacement writer or audit.
- **Kept**: `check-claude.sh` still rejects an invalid `DOTFILES_DEV_DIR`. A
  dangling `~/.claude/projects/ONE_DIR/memory` link left by an older setup
  still prints one `[WARN]`, counts nothing and is never removed by `--fix`;
  `debug/latest` is still skipped. Existing memory links keep working and are
  left alone. The private `bootstrap.sh` handling and `sync-memory` are
  unchanged.
- **Manual step** (README, private memory repos section): for a new checkout
  or a fresh machine, create the checkout's `.claude/settings.local.json` with
  an `autoMemoryDirectory` pointing at `claude-memory/NAME/memory`, and make
  sure the file is git-ignored.
- **Tests**: `launcher-regressions.test.py` now runs setup in a temp HOME over
  a real `projects/KEY/memory` directory holding a file and an existing memory
  link, and asserts that setup, `--check`, `--repair`, `--dry-run --repair`
  and the launcher health check leave the whole `projects/` tree unchanged,
  also after `DOTFILES_DEV_DIR` switches companion repos. The tests of the
  MISSING, WRONG and NOT LINKED memory findings are gone with the audit; the
  dangling-link and `--fix` exemption tests remain. `setup-services.test.sh`
  drops the check-claude memory-finding case and checks instead that
  `check-claude.sh` refuses a relative `DOTFILES_DEV_DIR`.

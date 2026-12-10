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
  counts nothing and is never removed by `--fix`; it prints one `[WARN]` when
  the checker's sweeps reach it (every directory on the path from `~/.claude`
  to the link is a real directory), and behind a symlinked directory it is not
  reported.
  `debug/latest` is still skipped. Existing memory links keep working and are
  left alone. The private `bootstrap.sh` handling and `sync-memory` are
  unchanged.
- **Manual step** (README, private memory repos section): for a new checkout
  or a fresh machine, point `autoMemoryDirectory` in the checkout's
  `.claude/settings.local.json` at `NAME/memory` inside the `claude-memory`
  repo `sync-memory` publishes (beside the dotfiles checkout, or under
  `DOTFILES_DEV_DIR` when set). Merge the checkout's current memory directory
  into the store by hand first, including `MEMORY.md` entries and files that
  differ; add the key to an existing file rather than replacing it; make sure
  the file is git-ignored; check from a worktree if you depend on worktrees
  reading the main checkout's setting; and note that while
  `permissions.blockReadsOutsideWorkingDirectories` is on, a local settings
  file outside a git repository, or tracked by git, does not set the memory
  directory.
- **Tests**: `launcher-regressions.test.py` runs setup in a temp HOME over
  three prior states: a real `projects/KEY/memory` directory holding a file, a
  memory link that already has the target the linker computed, and a git
  checkout with populated companion memory and no entry. Setup, `--check`,
  `--repair`, `--dry-run --repair`, `--dry-run --yes` and the launcher health
  check must leave the `projects/` tree unchanged (entry type, inode, mtime,
  link target and file bytes, plus the bytes of the directory the existing
  memory link points at), keep the new project's entry absent, and print
  none of the removed audit's or linker's messages, also after
  `DOTFILES_DEV_DIR` switches companion repos. The dangling-link and `--fix`
  exemption tests remain, and a new case pins that a dangling memory link
  under a symlinked `projects` directory exits 0 with no error and no report.
  `setup-services.test.sh` drops the check-claude memory-finding case and
  checks, from one invocation, that `check-claude.sh` exits non-zero on a
  relative `DOTFILES_DEV_DIR`, names it, and does not reach the orphan sweep.

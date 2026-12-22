## 2026-12-22 — chore: remove scripts and shell commands nobody runs

- Removed ten scripts with no caller, with their tests and CI steps: check-ci-efficiency.py, check-deployed-orphans.sh, full-review.sh, migrate-operator-queue.sh, overnight.sh, fix-issues.sh, health-check.sh, test-coverage.sh, resolve-changelog.py and retire-stop-hook.py.
- Trimmed claude/scripts/common.sh to the defaults and argument parsing that review-and-push.sh uses.
- Removed shell commands: cct, wt-claude, cc-pane, cc-tab, cc-multi, sessions, ledger, codex-update, dotfiles-update, claude-server, claude-rc, za to ze, z0, gwl, gwa and gwr. To update, run git -C ~/dev/dotfiles pull && ~/dev/dotfiles/setup.sh.
- The status line no longer writes ledger rows, since nothing reads them. Existing files under ~/.claude/ledger/ are left alone.
- tmux, .tmux.conf and lib-tmux.sh stay, because rc-start and hand-run sessions use them.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 10 leftover links in ~/.claude/scripts. Without that they would fail the launch check.

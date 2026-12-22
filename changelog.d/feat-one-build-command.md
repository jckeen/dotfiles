## 2026-12-22 — feat: make orchestrate the one build command

- `/orchestrate` now covers a change from request to pull request: understand, plan, branch, build, test, review once, changelog, commit, PR, handoff. It sizes the task first, so a small change skips the written plan. It calls Claude Code's own `/code-review`, `/simplify` and `/security-review` instead of local copies.
- Removed 12 Claude skills with no use in 90 days: `branch-hygiene`, `changelog`, `claude-server`, `commit-push-pr`, `decompose`, `drift-sweep`, `fix-issue`, `jj`, `kickoff`, `log-error`, `review` and `simplify`. The useful parts of `changelog`, `commit-push-pr`, `decompose`, `fix-issue` and `kickoff` moved into `/orchestrate`. The local `simplify` had replaced the built-in one. Codex and Antigravity keep their copies in `agents/skills`.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 12 leftover links. Without that they would fail the launch check.
- `check-skill-parity.sh` compares artifact headings for `handoff` only, since `changelog` no longer has a Claude side.

## 2026-12-22 — chore: stop filing issues from Codex bot comments

- Removed the harvest: its workflow, `harvest-codex-comments.sh` and the `PreMergeCodexHarvest` hook. The bot's comments stay on the pull request; read them before merging with `codex-threads.sh list --pr N`. A comment that arrives after a merge is no longer filed: 12 of 81 did in October, none in November or December.
- Removed `codex-review.yml` and `fleet-codex-review.sh`. No rule required their status, and every recent run started by a pull request had failed at startup.
- `codex-findings.yml` still labels open pull requests that have unanswered bot threads.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 3 leftover links. If your own `~/.claude/settings.json` registers `PreMergeCodexHarvest.hook.sh`, delete that entry.

## 2026-12-21 — docs(canon): a shorter global instruction file for Claude Code

- Three rule changes, the next three bullets, need the operator's approval
  before this lands.
- **Optional nits are no longer filed as issues.** Once required reviews,
  blocking threads and CI are clear, optional P2/P3 findings are listed in the
  pull request. The shared block for Codex and Antigravity and the shared
  `orchestrate` skill say the same. The harvest script, its workflow and its
  pre-merge hook are unchanged and still file issues.
- **The standing order on filing issues is narrower.** An agent files, without
  asking, only for a real defect that a review or audit confirmed and that a
  realistic user or input could cause. Findings on the same script or test kit
  go into its one open issue. It was one issue per distinct finding.
- **Long checks may run in the background.** A check that needs longer than 10
  minutes may run there if the agent waits for its result before finishing. The
  old rule required the foreground for every check.
- `agents/canon/fragments/claude.md` is a condensed rewrite and no longer
  includes canon blocks. Codex and Antigravity keep their full blocks. Its
  opening says that a standing order in the private memory repo wins where it
  grants what this file restricts.
- New skill `stacked-prs` holds the full `gh stack` mechanics, including when
  the private standing order can allow the commands that push without asking.
- New skill `ci-cost` holds the CI-cost detail. It is not a path-scoped rule
  because Claude Code 2.1.354 did not load a symlinked file from the rules
  directory of the home configuration, and setup installs by symlink.
- The cloud brief says that skills and agents reach a cloud session only
  through a plugin on the account.

## 2026-12-21 — fix(drift-sweep): the sweep reports branches and worktrees, it does not delete (#828, #852)

- Both copies of the skill (`claude/skills/drift-sweep` and
  `agents/skills/drift-sweep`) now only inventory ghost worktrees
  (`git worktree list --porcelain`) and local branches
  (`git for-each-ref refs/heads/`), read-only. They delete nothing and
  recommend no deletion command. The Claude copy used to delete branches listed
  by `git branch --merged`, which a stale local default branch could decide.
- The closing summary always carries that inventory. This supersedes the prune
  line in ADR 0005.

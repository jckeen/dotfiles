## 2026-12-21 — fix(drift-sweep): the sweep reports branches and worktrees, it does not delete (#828, #852)

- Both copies of the skill (`claude/skills/drift-sweep` and
  `agents/skills/drift-sweep`) now only inventory ghost worktrees
  (`git worktree list --porcelain`) and local branches
  (`git for-each-ref refs/heads/`), read-only. They delete nothing and
  recommend no deletion command. The Claude copy used to delete branches listed
  by `git branch --merged`, which a stale local default branch could decide.
- The closing summary always carries that inventory. This supersedes the prune
  line in ADR 0005.

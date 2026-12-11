## 2026-12-10 — fix(hygiene): audit reports eligibility on cached refs, not a deletion verdict (#826)

- **`git-hygiene.sh`**: `audit` no longer prints `safely deletable` for a
  passing branch. It classifies against cached remote-tracking refs without
  refreshing them, and those refs can be stale, so the line now reads
  `eligible on cached refs (clean/prune re-verify after a fetch)` and keeps
  the classification reason. `clean` and `prune` output and deletion
  behaviour are unchanged.
- Tests: `claude/scripts/tests/git-hygiene-prune.test.sh` asserts the new label
  with its reason for the ancestor and cherry-equivalent branches, the
  branch-specific `kept` reason for rejected, unique-patch and recent
  branches, and that audit never prints `safely deletable`. With origin set to
  a remote transport and `gh` set to a shim that both record every call and
  fail, audit still classifies every branch and neither is called.

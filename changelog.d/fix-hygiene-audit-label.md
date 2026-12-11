## 2026-12-10 — fix(hygiene): audit reports eligibility on cached refs, not a deletion verdict (#826)

- **`git-hygiene.sh`**: `audit` no longer prints `safely deletable` for a
  passing branch. It works from cached remote refs without fetching, which can
  be stale, so the line now reads `eligible on cached refs (clean/prune
  re-verify after a fetch)` and keeps the classification reason. `clean` and
  `prune` output and deletion behaviour are unchanged.
- Tests: `claude/scripts/tests/git-hygiene-prune.test.sh` asserts the new label
  with its reason for the ancestor and cherry-equivalent branches, the
  branch-specific `kept` reason for rejected and recent branches, that audit
  never prints `safely deletable`, and that audit makes no contact with a
  recording remote transport or the `gh` shim.

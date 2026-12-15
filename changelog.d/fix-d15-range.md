## 2026-12-15 — test: verify the offending commit in lint diagnostics

- Commit-format fixtures stop on failed commit creation and base lookups.
  Automatic, single-range and two-endpoint failures must identify the
  correct commit and subject. The tests also require the revert
  case to have traversed one commit.

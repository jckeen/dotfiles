## 2026-12-15 — test: verify the offending commit in lint diagnostics

- Commit-format fixtures stop on failed commit creation and base lookups.
  They verify the reported ID alongside its subject and require the revert
  case to have traversed one commit.

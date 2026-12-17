## 2026-12-14 — fix: keep Git diagnostics separate from commit lint input (#856)

- Commit-format linting reads commit IDs from Git's standard output.
  Git errors and trace messages stay on standard error.

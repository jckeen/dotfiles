## 2026-12-14 — fix: resolve the automatic commit lint base by exact ref (#735, #855)

- Commit linting without a supplied range falls back from the remote default
  to the matching local branch, then to the current commit when both refs
  are absent. A ref lookup error stops linting with a diagnostic.

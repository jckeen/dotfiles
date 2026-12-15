## 2026-12-14 — test: preserve path bytes in cron fixture assertions (#956)

- The cron fixture checks the exact prune command and worktree helper arguments
  when temporary paths contain bytes outside UTF-8.

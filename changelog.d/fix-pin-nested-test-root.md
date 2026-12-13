## 2026-12-12 — fix: keep the nested review-and-push test on its fixture (#937)

- The test passes the nested directory directly to the wrapper and keeps
  the fixture root unchanged for cleanup. A read-only `REPO_ROOT` in the
  test shell could previously redirect both operations to a caller's paths.

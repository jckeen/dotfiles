## 2026-12-15 — test: cover review wrapper fixture setup failures (#964)

- Exercise failed fixture setup in private checkouts and verify that the test
  runner replays the exact active temporary paths. Check that setup stops even
  when stderr is closed.

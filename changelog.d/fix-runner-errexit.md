## 2026-12-14 — fix: report suite results with inherited errexit (#966)

- The test runner replays failed suite output and continues to later suites
  when heartbeat cleanup returns a signal status.

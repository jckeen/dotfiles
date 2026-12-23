## 2026-12-23 — fix: load the auth skill before a new entry point is written

- The `auth-boundary` description now starts with the work that should load it, and
  says that the request need not mention auth. In a test that loaded only the
  plugin, Claude loaded the skill in 0 of 3 runs that asked for a new route before
  this change and in 3 of 3 after it.

## 2026-12-25 — fix: load the orchestrate skill before a plan is written

- The `orchestrate` description now starts with the work that should load it, and
  says that a plan-only request or a missing repo still counts. In a test that
  loaded only the plugin, Claude loaded the skill in 1 of 3 runs that asked for a
  plan before this change and in 5 of 5 after it.

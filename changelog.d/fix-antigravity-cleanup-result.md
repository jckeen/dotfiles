## 2026-12-15 — fix(antigravity): report failed orphan cleanup (#1008)

- `check-antigravity.sh --fix` reports an error and exits unsuccessfully if
  removal fails or the destination still exists. Only confirmed removals
  count toward the cleanup total.

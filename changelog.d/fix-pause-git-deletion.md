## 2026-12-15 — fix: pause branch deletion pending exclusive access

- Live clean and prune return status 2. Audit and dry runs report local
  refs without fetching or predicting eligibility. Failed diagnostic writes
  return 74, including when Python cannot start.
- The timer validates machine-readable settings and worktree reports,
  preserves recovery logs and requires a completed audit before expiry
  reporting. Incomplete checks retain prior snapshots.
- Status distinguishes skipped and unavailable settings from a clean
  check and handles large reports without temporary files.
- Install the scripts, both Python modules and the updated Linux service
  together. Reload the user service manager to limit writes to state.
- Tests follow launcher symlinks and ignore CDPATH when locating suites.

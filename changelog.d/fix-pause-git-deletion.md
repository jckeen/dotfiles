## 2026-12-15 — fix: pause branch deletion pending exclusive access

- Live clean and prune return status 2. Audit and dry runs show local
  refs and object IDs without fetching or predicting deletion eligibility.
  Python 3 runs Git from the caller's directory. The timer checks for Git
  even on empty scans and requires read and search access to the root.
- The settings check verifies GitHub origins and uses machine-readable
  records. Unsupported origins including those lacking a fetch URL are
  skipped. Failed checks retain prior results. Status distinguishes skips
  and unavailable settings from a clean check.
- The Linux timer bounds reporting stages and protects recovery logs.
  It validates report identities and quarantine evidence before atomic
  publication. Partial worktree discovery retains prior reports. Expiry
  reporting requires a completed audit. Publication failures stop the run.
- Install the updated scripts, both sibling Python modules and the user
  unit together. Reload the user service manager to limit writes to state.
- Status handles large reports without temporary files. Failed branch diagnostics return 74.
- The test launcher follows its symlinks and ignores CDPATH when locating the Python suites.

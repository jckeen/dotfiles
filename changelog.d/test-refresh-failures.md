## 2026-12-14 — test: cover origin refresh failures in preview and unattended scans (#959)

- Exercise failed fetches and default-branch lookups with `--dry-run` and
  `--yes` separately. Check that each scan reports the skipped repository,
  preserves its candidate branch, and completes after inspecting a later clone.

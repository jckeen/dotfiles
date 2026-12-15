## 2026-12-14 — fix: preserve plugin choices during setup (#974, #975)

- Setup skips plugin changes if the installed list or scope extraction
  fails. A successful empty inventory still permits installation.
- Long installed and per-project lists no longer cause setup to reinstall
  an existing plugin or miss a newly installed plugin's user-scope disable.
- Setup keeps one manifest snapshot and refreshes the installed inventory after
  marketplace registration and before another install when the list is stale.

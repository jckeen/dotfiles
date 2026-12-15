## 2026-12-14 — fix: validate explicit commit range endpoints (#926)

- Commit format checks resolve each explicit endpoint to one unambiguous
  commit before constructing the range. Timestamped reflog entries and
  genuine empty intervals still work.

## 2026-12-16 — fix: preserve bootstrap checker diagnostics (#1033)

- The gate test now reports the checker error when seeding an approval fails,
  escaping invalid UTF-8 bytes instead of masking the failure with a TypeError.

## 2026-12-14 — fix: read inline plugin comments on CRLF lines (#971)

- The startup check now ignores inline comments in the plugin manifest
  with either Windows or Unix line endings. An annotation no longer
  makes an installed plugin appear missing or changes its scope warning.

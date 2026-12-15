## 2026-12-14 — fix: scan Markdown links and banned patterns byte by byte (#893)

- The doc-contract checker uses the C locale for link scans and banned
  regexes. Invalid UTF-8 bytes remain visible to those scans, and banned
  regexes use ASCII case folding.

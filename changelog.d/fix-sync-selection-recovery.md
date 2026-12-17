## 2026-12-16 — fix: explain how to recover a rejected service selection (#1026)

- Plugin sync identifies the selection path and explains how to check access,
  back up a damaged file and restore only the intended services. It no longer
  suggests rerunning setup, which can retain the same invalid bytes.

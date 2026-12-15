## 2026-12-14 — test: keep launcher project keys short (#978)

- The companion lookup fixture uses a private checkout under `/tmp` so a
  long temporary home path no longer inflates the project directory names.

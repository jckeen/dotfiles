## 2026-12-12 — test: check temporary directories in both review gate suites (#929)

- The Codex and Antigravity test suites now stop if an allocation returns
  an empty path or a path that does not name a directory, even when Bash
  reports success. The Codex suite also checks the resolved shim directory.

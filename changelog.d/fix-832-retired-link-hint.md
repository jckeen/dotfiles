## 2026-12-16 — fix: explain why a retired link was kept without Python (#832)

- When an eligible historical link cannot be retired because `python3` is
  missing, the health checkers name the link and suggest restoring Python
  on PATH and retrying `--heal`. The orphan audit and exit status are unchanged.

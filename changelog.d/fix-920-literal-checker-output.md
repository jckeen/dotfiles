## 2026-12-12 — fix: preserve backslashes in checker messages (#920)

- Claude, Codex and Antigravity now print paths containing literal `\t`
  and `\c` without inserting tabs or cutting off the rest of the message.

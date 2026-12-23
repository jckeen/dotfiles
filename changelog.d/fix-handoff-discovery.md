## 2026-12-22 — fix: handoff notes reach sessions started in the projects folder

- `HandoffReminder.hook.sh` looked for a note named after the current folder, so a session started in `~/dev` never saw one. In the projects folder (`PROJECTS_DIR`, default `~/dev`, even if it has a stray `.git`) or outside any repo it now lists the three newest notes of the last 7 days. That list is skipped in headless sessions, as in the sibling reminders.
- Inside a project repo it still names that project's newest note. In both cases a file name with characters outside letters, digits, dot, dash and underscore is never printed.
- Both handoff skills and the Codex instructions now record the exact launcher with the session id (`cx resume ID` or `cxw resume ID`), because the two accounts keep separate sessions, and advise against `--last`.

## 2026-12-22 — fix(antigravity): deny the sign-in token files, load the handoff once, tidy the launcher

- `antigravity/permissions.json` denies `read_file` on `antigravity-oauth-token`, `antigravity-oauth-token-unified` and `antigravity-oauth-token-unified-session`. The `~/.gemini/` read grant covered them. The next `agy` launch applies the denies through `check-antigravity.sh --heal`.
- The handoff hook runs on `SessionStart` instead of before every model call, and emits `systemMessage` in place of the deprecated `ephemeralMessage`.
- A session started in the projects folder (`PROJECTS_DIR`, default `~/dev`) or outside a repo gets the names of up to three handoff notes from the last 7 days. Names with characters outside letters, digits, dot, dash and underscore are left out. In a repo subfolder the hook now finds the repo's note.
- `agy acp`, `agentview`, `conversations`, `login`, `logout`, `server` and `usage` go straight to the binary. `--resume` and `-r` are handled like `--conversation`. One-shot `-p`, `--print` and `--prompt` runs no longer get `--remote-control`.

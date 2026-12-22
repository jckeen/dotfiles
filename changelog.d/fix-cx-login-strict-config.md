## 2026-12-22 — fix: make cxw login work

- `cx` and `cxw` no longer add `--strict-config` to `login`, `logout`, `mcp`, `plugin` and other management commands. Codex refuses the flag there, so `cxw login` always failed. Sessions, `exec` and `review` still use it.

## 2026-12-16 — feat: cxw launches Codex on a second (work) account

- `cxw` runs `cx` with `CODEX_HOME` at `~/.codex-work` (or
  `CODEX_WORK_HOME`), so a work ChatGPT login and its usage stay separate.
  `codex/link-codex-profile.sh` links the shared instructions, hooks, rules,
  skills and plugins back to `~/.codex` and seeds `config.toml` once; it
  never overwrites a real file. Wiring runs after the cx health preflight,
  and every step accepts a concurrent launch having done it first. Sessions
  stay per account. Sign in with `cxw login`. Tests:
  `codex/tests/codex-profile.test.sh`, run from `claude-profile.test.sh`.

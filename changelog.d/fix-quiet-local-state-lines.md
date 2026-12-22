## 2026-12-22 — fix: cx and agy start without a list of files that are fine

- `check-codex.sh` and `check-antigravity.sh` no longer print a "LOCAL … keep it private" line for every normal runtime file at each launch. The lines never found a problem or changed the result. A symlinked `config.toml` is still an error.

## 2026-12-12 — fix: stop prompted cleanup after a branch deletion error (#890)

- Prompted `git-hygiene.sh clean` and `prune` now stop with a nonzero status
  when `git branch -D` fails. The branch may already be gone and the script
  does not roll back any changes. Avoid automatic retries and check the
  repository before running cleanup again.
- `--yes`, `--dry-run` and confirmation input handling are unchanged.

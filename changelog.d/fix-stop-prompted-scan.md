## 2026-12-12 — fix: stop prompted cleanup after a failed remote refresh (#890)

- `git-hygiene.sh clean` and `prune` now stop with status 1 if `git fetch`
  or `git remote set-head` fails during prompted cleanup. Earlier deletions,
  report entries and any partial fetch updates remain in place.
- `--yes` and `--dry-run` still skip the affected repository and continue.
  This change leaves confirmation input handling unchanged.

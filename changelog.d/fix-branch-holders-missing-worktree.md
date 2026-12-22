## 2026-12-22 — fix: retiring a worktree works beside a missing one

- `worktree-lifecycle.py` can delete a merged branch again when some other registered worktree's directory is gone. It reads that worktree's metadata from the repository instead of running Git inside the missing directory. Closes #933.

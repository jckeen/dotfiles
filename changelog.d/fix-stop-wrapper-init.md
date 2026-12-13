## 2026-12-12 — fix: stop review-and-push tests when fixture setup fails

- The suite now exits if either directory in the newline case cannot be
  created, a fixture's `git init` fails, or Git cannot add the lane's
  `origin` before the seed push. The failure message lists temporary
  directories that may remain. These checks only cover command failures.
  A successful command can still target the wrong directory.

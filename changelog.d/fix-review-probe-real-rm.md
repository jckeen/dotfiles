## 2026-12-22 — fix(tests): run the review-and-push setup probes inside Claude sessions

- `review-fixture-failures.py` resolves the recorder's real `rm` from the system's standard utility path instead of the caller's `PATH`. Claude Code puts its own `rm` wrapper first on `PATH`, and that wrapper runs the next `rm` it finds, which inside the probe is the recorder itself. Nothing was deleted and `review-and-push.test.sh` failed in every Claude session. The recorder still limits deletes to the test's own folder.
- `secret-scan` is now a required check on `main`, and `docs/BRANCH_PROTECTION.md` lists it.

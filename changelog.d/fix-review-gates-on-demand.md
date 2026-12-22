## 2026-12-21 — fix(gates): a push needs the secret scan, not a review receipt

- `githooks/pre-push` no longer requires a review receipt. It still scans outgoing commits with gitleaks, honours `GITLEAKS_SKIP=1`, and refuses a ref that does not lead to a commit. `REVIEW_RECEIPT_BASE` had no other reader and is gone. The review gates stay available on demand, and `review-and-push.sh` still checks the receipt of the review it ran.
- `codex-review-gate.sh` prints low findings and no longer files them as GitHub issues by default. `--file-issues` turns filing on; `--no-issues` is still accepted. A `--dry-run` previews the posts only together with `--file-issues`.
- Both `commit-push-pr` skills run a review only when the user asks or the change is high-risk (auth, secrets, payments, destructive operations, schemas, trust boundaries). `MULTI-AGENT.md` now matches the current rules on optional nits and long checks.
- Tests: `pre-push-receipt.test.sh` now pushes through the real hook and the real gitleaks to a local bare origin, so its CI step installs the gitleaks version `setup.sh` pins. The `workflow-shipping` suites drop the cases that asserted the old requirement.

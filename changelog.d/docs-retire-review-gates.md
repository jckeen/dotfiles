## 2026-12-22 — docs: retire the local review gates

- A push has needed only the secret scan since 2026-12-21, so the instructions no longer send work through the local Codex and Antigravity gates or their receipts.
- Ordinary changes get `/code-review`. A risk surface (auth, payments, secrets, migrations, destructive code) gets `/security-review` plus an independent review from a different model family before merge, by default `codex review --base origin/main`. Its exit code is not a verdict, so read the findings. Claude reviews work that Codex built, and a fix for a P0 or P1 is reviewed again.
- A change of a few lines to a risk surface needs that review, not the full Large plan.
- Removed the skills `review-gates` and `antigravity-review`. The step they held that is still needed, reading the Codex bot's threads with `codex-threads.sh list --pr N` before merging, moved into the instructions and the orchestrate skills.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 2 leftover links. Without that they would fail the launch check.
- ADR-0008 is marked historical.

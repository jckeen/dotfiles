## 2026-12-22 — chore: delete the local review gates

- Deleted `codex-review-gate.sh`, `antigravity-review-gate.sh`, `gate-lib.sh`, `review-receipt.py`, `review-multipart.py`, `codex-review-schema.json`, `review-and-push.sh`, `common.sh`, `.codex-review-ignore` and `.review-test`, with the tests that only covered them. Use `codex review --base origin/main` instead.
- The pre-push secret scan is unchanged. Its five hook tests moved from `workflow-shipping.test.py` to `pre-push-hook.test.py` and still run in CI beside the test that pushes a fake secret at the real gitleaks.
- CI keeps every job and required check name, including the `receipts` and `gates` shards. Gone are the gate suites, the property tests, the gate schema check in `python-lint` and the macOS gate run in `smoke-install`.
- `agy-inject-handoff.sh` no longer looks for `ANTIGRAVITY_GATE`, which only the gate set.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 8 leftover links in `~/.claude/scripts`. Without that they would fail the launch check.
- Any script or repo outside dotfiles that calls these paths under `~/.claude/scripts` stops working once this is pulled.

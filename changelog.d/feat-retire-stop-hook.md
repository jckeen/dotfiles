## 2026-12-01 — feat(scripts): retire an asynchronous Stop hook from one checkout

- Added `claude/scripts/retire-stop-hook.py`. It previews and removes one exact `async` command handler from a checkout's `.claude/settings.local.json`, keeps the original in a private record, and can put the handler back without dropping later edits. The case behind it: a Stop hook that started a full Vitest run after every coordinator response, until the runs and the coordinator stalled inside one memory budget.
- The write is an atomic exchange checked afterwards, so a save that lands during the edit is restored instead of lost. `retire-stop-hook.test.py` runs from `setup-dry-run.test.sh`, which CI already runs.

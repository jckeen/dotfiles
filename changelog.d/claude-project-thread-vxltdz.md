## 2026-12-23 — feat: measure whether the skills and reviewers help

- `evals/` holds test cases for the skills and agents in the keen-toolkit plugin.
  `claude plugin eval .` runs each one with and without the plugin and shows the
  difference.
- `claude/scripts/review-bench.ts` gives Claude, Codex and Antigravity the same code
  with known defects and counts what each one finds and what it wrongly reports.
- Neither runs in CI, because each run is a paid model call. CI tests the scoring
  with fake agents.
- First comparison, 2026-12-23: Claude, Codex and Antigravity each passed all 15 of
  their runs, so the five review cases are too easy to rank them.
- First skill test, the same day: every case scored the same with and without the
  plugin. `auth-boundary` fired in 0 of 3 runs that should use it, `orchestrate` in
  1 of 3 and `autonomous-run` in 3 of 3.

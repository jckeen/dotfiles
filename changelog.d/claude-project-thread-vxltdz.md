## 2026-12-23 — feat: measure whether the skills and reviewers help

- `evals/` holds test cases for the skills and agents in the keen-toolkit plugin.
  `claude plugin eval .` runs each one with and without the plugin and shows the
  difference.
- `claude/scripts/review-bench.ts` gives Claude, Codex and Antigravity the same code
  with known defects and counts what each one finds and what it wrongly reports.
- Neither runs in CI, because each run is a paid model call. CI tests the scoring
  with fake agents.
- First comparison, 2026-12-23: Claude, Codex and Antigravity each passed all 15 of
  their runs, so the five review cases are too easy to rank them. The skill cases
  have not been run.

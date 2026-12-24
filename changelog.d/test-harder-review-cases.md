## 2026-12-24 — test: add harder review cases

- `evals/` gains six review cases, tagged `hard`, because Claude, Codex and Antigravity
  all passed every run of the first five. Five hold two to four defects beside code
  that only looks wrong, and one has no defect.
- `review-bench.ts --tag hard` runs only those, and `--json` now includes each reply.
- First comparison, 2026-12-24, 54 runs: every agent found every defect planted on
  purpose. Codex also found a real one that was not: a `not valid` check rejects updates
  to old rows until the backfill. Claude and Antigravity reported it in 0 of 3 runs, so
  it now counts as a planted defect. Three Antigravity runs gave no answer.
- That run also showed two loose prompts, which are now tightened. The changed cases have
  not been run again.

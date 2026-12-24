## 2026-12-24 — test: add harder review cases

- `evals/` gains six review cases, tagged `hard`, because Claude, Codex and Antigravity
  all passed every run of the first five. Five hold two or three defects beside code
  that only looks wrong, and one has no defect.
- `review-bench.ts --tag hard` runs only those, and `--json` now includes each reply.
- No agent has been scored on them yet.

## 2026-12-10 — fix(gates): the Antigravity gate pins a model agy still offers (#810)

- **`claude/scripts/antigravity-review-gate.sh`**: the default model pin is now
  `Gemini 4 Neon (High)`. The old default, `Gemini 4 Argon (High)`, left the
  `agy models` list by 2026-12-01. agy rejected it on every run, so a run with
  no `ANTIGRAVITY_GATE_MODEL` or `--model` exited 0 with no review and no
  receipt. `agy models` listed the new label on 2026-12-10. A rejected pin
  still exits 0 without `--require` and 3 with it, and an empty
  `ANTIGRAVITY_GATE_MODEL` still turns pinning off.
- **`claude/scripts/gate-lib.sh`**: the example labels in the model-check
  comments name the new default.
- Tests: `claude/scripts/tests/antigravity-review-gate.test.sh` now checks
  that the gate passes exactly one `--model`, followed by the default label,
  and that an explicit `--model` with a different label replaces it. The
  fixtures that stand for the default use the new label and its slug.

## 2026-12-16 — test: run doc-truth input fixtures once (#865)

- The doc-truth shell suite now owns the Python input fixtures. Run
  `claude/scripts/run-tests.sh doc-truth` for both, or
  `python3 -IB claude/scripts/tests/doc-truth-input.py` for only the input cases.

## 2026-12-10 — test(retirement): FABLE.md replacement tests assert status and source bytes (#833)

- **`claude/scripts/tests/retired-skill-links.test.py`**: the FABLE.md
  replacement test is split by outcome. A regular file, a directory and a
  custom link whose target exists must leave `check-claude.sh --heal` at exit
  0 with home and repo unchanged; before, an extra orphan forced a non-zero
  status, so a checker that failed on a healthy replacement still passed. A
  dangling custom link, a near-match and a newline target must exit non-zero,
  report `ORPHAN  FABLE.md` and survive. The extra-orphan case keeps a test of
  its own.
- The restored-source test now asserts the expected exit status for each kind
  and snapshots the repo as well as home, so a heal that rewrites the restored
  source or its symlink target fails the test. Test-only change: no checker
  behaviour moved.

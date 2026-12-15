## 2026-12-14 — test: verify branch tips after a prompted deletion lock failure (#969)

- Check that all three branch tips in the first repository survive the lock
  refusal during prompted `clean` and `prune`. The test also checks the
  later repository and the absence of a deletion report.

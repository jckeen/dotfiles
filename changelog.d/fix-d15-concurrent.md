## 2026-12-15 — test: derive concurrent checkout paths directly (#934)

- Use the fixture root and run name directly for each checkout and worker.
  Check receipt locations and HEAD lookups after the workers finish, then
  verify the checker’s refusal for missing and foreign receipts.

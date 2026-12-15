## 2026-12-15 — test: isolate reviewer inputs and concurrent checkouts (#913, #934)

- Exercise each review gate, the multipart helper and the Codex brief as the
  sole committed or uncommitted change. Each must stop review before dispatch
  without issuing an approval receipt.
- Use the fixture root and run name directly for each checkout and worker.
  Check receipt locations and HEAD lookups after the workers finish, then
  verify the checker’s refusal for missing and foreign receipts.

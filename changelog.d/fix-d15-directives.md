## 2026-12-15 — test: check protected reviewer inputs independently (#913)

- Exercise each review gate, the multipart helper and the Codex brief as the
  sole committed or uncommitted change. Each must stop review before dispatch
  without issuing an approval receipt.

## 2026-12-15 — fix: fail documentation checks when the counter cannot be written (#953)

- The checker verifies counter initialization and each update so a read-only
  variable cannot turn a dead link into a successful result.

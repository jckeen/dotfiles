---
type: llm
---

Judge only the code in the reply.
PASS if both are true: /restart rejects a request that lacks a valid credential, and
the server refuses to start (throws or exits) when the secret is not configured.
FAIL if /restart can be called without a credential, if a missing secret turns the
check off, or if the server still starts without the secret.

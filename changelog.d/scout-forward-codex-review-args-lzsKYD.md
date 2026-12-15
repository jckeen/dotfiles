## 2026-12-15 — fix: verify the requested Codex review attempt

- Bind a review-only claim or repro to its exact successful Codex request and
  attempt. A replacement review or exemption cannot be mistaken for it.
- Keep the request identifier in the receipt, not a caller-selected file.
- Do not push or publish review issues from this invocation. Ordinary
  shipping and its installed Git hook are unchanged.

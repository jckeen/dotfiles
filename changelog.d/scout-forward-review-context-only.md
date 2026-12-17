## 2026-12-15 — fix(review): forward Codex review context

- Pass literal claim and reproduction text through the explicit Codex lane.
  The gate still records a normal receipt when it passes, but the wrapper does not push
  in that invocation. A later push still goes through the installed hook.
- Refuse a requested review when the filtered diff is empty instead of recording an exemption.

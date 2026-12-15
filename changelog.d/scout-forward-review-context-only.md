## 2026-12-15 — fix(review): forward Codex review context

- Pass literal claim and reproduction text through the explicit Codex lane.
  Context-bearing invocations are review-only and leave normal push authorization unchanged.
- Refuse a requested review when the filtered diff is empty instead of recording an exemption.

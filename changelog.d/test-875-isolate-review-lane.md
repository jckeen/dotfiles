## 2026-12-16 — test: isolate review lane fixtures from the calling shell (#875)

- `claude/scripts/tests/review-and-push.test.sh` now clears inherited lane
  settings before exercising default routing and explicit per-case overrides.

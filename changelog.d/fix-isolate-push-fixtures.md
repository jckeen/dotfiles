## 2026-12-12 — test: isolate review-and-push fixtures (#875, #907)

- The wrapper suite stops if a temporary directory or repository cannot be
  created. A failed allocation used to let Git run in the caller's directory.
- The suite clears inherited Git routing and review lane settings before
  creating fixtures. Individual cases still supply their own overrides.

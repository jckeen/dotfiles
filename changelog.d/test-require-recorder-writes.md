## 2026-12-15 — test: fail review fixtures when gate recording fails (#947)

- All simulated review gates confirm that their invocation was recorded
  before returning the configured result. Recorder failures stop the lane
  fixture before it interprets the record as an absent dispatch.

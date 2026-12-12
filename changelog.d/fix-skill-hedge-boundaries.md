## 2026-12-12 — fix: match complete availability words in skill references (#901)

- The skill checker now flags a disabled or missing skill followed by
  conditions such as `if available_count is zero` or `if enabledByDefault
  is false`. A complete phrase such as `if available` still qualifies the
  reference.

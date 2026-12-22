## 2026-12-21 — fix(hooks): operator reminders stay out of headless sessions

- OperatorQueueReminder, RetroProposalsReminder and HygieneStatus print
  nothing when CLAUDE_CODE_ENTRYPOINT starts with sdk-, which is how
  `claude -p` and the Agent SDK identify themselves. PluginDriftCheck drops
  its install advice there and always runs its mod scan, because a cloned
  repo's .env can set the variable. In the
  30 days before this change, 869 of 897 sessions were headless, and the
  operator queue alone added about 7.4 million characters to them.
- The operator queue script's --refresh, --find and --scope modes still run
  there. Interactive sessions see the same reminders as before.

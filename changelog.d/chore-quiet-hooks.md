## 2026-12-22 — chore(hooks): quieter hooks

- Removed StripProjectPermissions, RetroProposalsReminder and
  PrePushStaleSHACheck with their tests. Claude Code combines permission rules
  from every level and a deny always wins, so stripping project rules only
  deleted a project's own allow, ask and deny rules. "Don't ask again" approvals
  saved in a project now persist. `check-claude.sh --heal`, which `cc` runs,
  removes the leftover links.
- `/session-retro --review` works without the reminder and no longer writes a
  `.last-reviewed` marker.
- PluginDriftCheck reports at session start only and keeps no state. A mod
  installed mid-session is named at the next start. A leftover UserPromptSubmit
  registration prints nothing.
- UnlandedWorkReminder prints its interactive message only when the message, the
  HEAD commit or the git status listing differs from the last one shown for the
  session, checkout and event. A clean checkout resets that, and anything it
  cannot compute, read or write means it prints. Autonomous
  blocking is unchanged.
- The settings template filters conventional-commit.sh with
  `Bash(*git*commit*)`, which skips other Bash commands but still covers
  `/usr/bin/git commit` and `bash -c`.
- If you copied the old settings template, remove the RetroProposalsReminder,
  StripProjectPermissions and PrePushStaleSHACheck entries, and the
  UserPromptSubmit entry for PluginDriftCheck, from your own `settings.json`.
  `setup.sh` never edits that file, and Claude would otherwise report missing
  commands.

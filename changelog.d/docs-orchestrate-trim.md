## 2026-12-07 — docs(orchestrate): drop version notes and two steps written for older models

- Fork mode: the bullet no longer states which release turned it on by default or how to turn it off. It keeps what a fork is for, and says a subagent's result may arrive as a later message.
- Effort: removed the sentence describing the per-call `effort` field and its release. The Agent tool's own description says how the field behaves, so the skill no longer restates it.
- Removed the background-command timeout figures and the step that told the model to summarize itself at phase boundaries.

## 2026-12-07 — docs(orchestrate): drop version notes and two steps written for older models

- Fork mode: the bullet no longer states which release turned it on by default or how to turn it off. It keeps what a fork is for, and says a subagent's result may arrive as a later message.
- Effort: the per-call `effort` note no longer cites a release. Effort for one delegation goes on the Agent call when the tool offers it, and an agent definition is never edited to change one run.
- Removed the background-command timeout figures and the step that told the model to summarize itself at phase boundaries.

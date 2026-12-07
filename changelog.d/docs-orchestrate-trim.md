## 2026-12-07 — docs(orchestrate): drop version notes and two steps written for older models

- Fork mode: the bullet no longer states which release turned it on by default or how to turn it off. It keeps what a fork is for, and says a subagent's result may arrive as a later message.
- Effort: the per-call `effort` note no longer cites a release. Effort for one delegation is requested on the Agent call when the tool offers it; the runtime's own settings decide the level and can override both the call and the agent definition. An agent definition is never edited to change one run.
- Removed the background-command timeout figures and the step that told the model to summarize itself at phase boundaries.

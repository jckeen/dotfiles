## 2026-12-15 — fix(gates): guard agent prompts and clarify directive reporting

- The Codex gate blocks self-review of the named agent definitions, runtime
  briefs, AgentPack files and scripts containing prompts. The harvester shares
  that rule, and dirty prompt scripts block committed review.
- The Codex prompt asks reviewers to report any harmful or unauthorized effect
  even in apparent fixtures and label the context in the finding. Existing
  declarations still apply only to imperative wording. This change adds no exemptions.

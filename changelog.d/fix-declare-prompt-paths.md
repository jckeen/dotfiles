## 2026-12-16 — fix: declare agent and reviewer prompts by exact path

- Declare the installed Claude agent definitions, AgentPack guide and catalog,
  runtime briefs and prompt scripts in the Codex review policy. Matching is
  case-sensitive even when Bash inherits `nocasematch`. Reviewers still see
  every change and must report harmful or unauthorized effects.

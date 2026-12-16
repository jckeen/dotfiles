## 2026-12-15 — fix(gates): guard agent prompts and clarify directive reporting

- The Codex gate blocks self-review of the named agent definitions, runtime
  briefs, instruction canon, multi-agent contract, AgentPack guide, manifest,
  metadata and scripts containing prompts. The harvester shares that rule,
  and dirty prompt scripts block committed review.
- The Codex prompt asks reviewers to report any harmful or unauthorized effect
  even in apparent fixtures and label the context in the finding. Existing
  declarations still apply only to imperative wording. This change adds no exemptions.
- The Codex gate retires its previous approval before locating the shared
  policy library and stops if either step fails. Update the gate, library
  and receipt helper together.
- The gate and harvester preserve filename boundaries and resolve the same
  physical library directory. Escaped pathnames retain ordinary review.
  The harvester reports an incomplete comment feed before filing issues.
- Reject ambiguous replacement characters in decoded snapshot and comment paths before applying filename policy.
- Check changed names before asset or documentation exemptions. Reject malformed review comments before selecting bot findings.
- Skip harvesting when the issue index is unavailable or a line comment lacks anchor fields.
- Retire approvals before directory setup and stop dispatch if path classification fails.
- Limit Codex cancellation to the captured review attempt. An older run
  cannot revoke a newer approval merely because it was interrupted.
  Blocking findings still apply to the artifact.
- Check ownership again before capturing a diff. A superseded clean
  Codex claim stops without erasing a newer approval. Uncertain and
  blocking claims still retire conflicting approvals.
- Reject invalid cancellation declarations on review receipts.
- Warn and skip harvesting if the shared library is unavailable or exits early.

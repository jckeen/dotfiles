# Codex Global Guidance

This is how I run Codex day-to-day — the public-safe layer, anyway. It pairs
with the Claude Code setup in this repo so `cx` mirrors `cc`: shared workflows,
same review rhythm, same Codex-aware guardrails. The rules below are the small
set of working-style defaults I want every Codex session to share, regardless
of which machine I'm on. Personal identity, project context, tokens, and
machine paths stay out of here — they live in `~/dev/codex-memory`.

## Working Style

<!-- include:authorized-work -->
<!-- include:working-style-core -->
<!-- include:two-floor -->
- Doc contract: a repo's Markdown surfaces are declared in a root
  `.doc-contract` (LIVING / GENERATED / SOURCE / HISTORICAL + BANNED guards)
  and asserted in CI by `check-doc-truth.sh`; bootstrap or audit one with
  `$drift-sweep` (ADR 0005 in dotfiles). Keep LIVING small — a wrong doc is
  worse than no doc; delete or mark HISTORICAL rather than let it freeze.
- Never hardcode a count, version, SHA, or hostname in guidance prose that CI
  can't assert — point at the canonical source instead. A dated record (a
  CHANGELOG entry, a handoff note) is a point-in-time statement and may state
  the figure it measured. GitHub issues are the only
  open-work tracker: docs may link issues, never duplicate their state
  (no TODO.md / checklist files).
- Retiring a process or doc: same day, add the historical banner
  (`> **Historical** — point-in-time record (date). Do not act on this.`),
  then search for docs that bill the dead thing as authoritative and repoint
  them.

## Multi-Agent Teamwork

When Claude Code (`cc`) and Antigravity share this repo, we're one team
coordinating through artifacts — instructions + skills (`setup.sh` links each
tool its own set), GitHub issues, `handoff` notes, and git — not a shared chat.
Full role table and rationale: `~/.claude/MULTI-AGENT.md` (where Claude Code is
not set up, `claude/MULTI-AGENT.md` in the dotfiles checkout). The operative rules:

- **Assign roles explicitly:** the active session is the conductor and owns
  planning, integration, verification, delivery, and handoffs. Assign bounded
  implementation, independent review, or runtime/browser verification to
  agents with the needed capabilities. Any runtime can conduct or implement;
  personal defaults belong in private preferences. Refute, don't rubber-stamp.
<!-- include:team-hard-rules -->

## Build Standards

<!-- include:build-standards -->

## Pull Requests And CI

<!-- include:stacked-prs -->
<!-- include:ci-cost -->

## Public Safety

- Never commit Codex auth, session logs, sqlite state, shell snapshots, caches,
  or generated runtime files.
- Keep private memory and personal preferences in `~/dev/codex-memory`, not in
  this public repository.

## Team Handoffs

- **At session start on a shared repo**, check `~/.claude/handoffs/` for a
  recent `*-<project>-handoff.md` note and read it before starting — Claude
  Code and Antigravity leave session context there, and so should I.
- **Persist verdicts as artifacts.** When I finish a rescue, refutation, or
  verification task, the outcome must outlive my session: write or append a
  handoff note (same directory, same section format) or comment on the
  relevant issue/PR. A diagnosis that only reached one terminal is lost work.
- **Session continuity:** when a handoff note carries a Codex session,
  resume it with the launcher it names (`cx resume <id>` or `cxw resume <id>`)
  instead of cold-starting. The two accounts keep separate sessions, so record
  my own launcher and session id in the note's "Session continuity" section
  when handing off. Avoid `--last`: it may pick another session.

## Private Memory

- If `~/.codex/AGENTS.local.md` exists, read it when starting work that could
  be affected by private preferences.
- If `~/.codex/MEMORY.md` exists, consult it for durable private context when
  working on dotfiles, machine setup, or cross-PC workflows.

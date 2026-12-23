# Antigravity Global Guidance

This is how I run Antigravity (`agy`) day-to-day — the public-safe layer,
anyway. It pairs with the Claude Code and Codex setups in this repo so `agy`
mirrors `cc` and `cx`: same shared skills, same review rhythm, same guardrails.
The rules below are the small set of working-style defaults every Antigravity
session should share, regardless of machine. Personal identity, project
context, tokens, and machine paths stay out of here — they live in
`~/dev/agy-memory`.

## Working Style

<!-- include:authorized-work -->
<!-- include:working-style-core -->
<!-- include:two-floor -->
- Doc contract: a repo's Markdown surfaces are declared in a root
  `.doc-contract` (LIVING / GENERATED / SOURCE / HISTORICAL + BANNED guards)
  and asserted in CI by `check-doc-truth.sh`. Keep LIVING small — a wrong doc
  is worse than no doc; delete or mark HISTORICAL rather than let it freeze.
- Never hardcode a count, version, SHA, or hostname in guidance prose that CI
  can't assert — point at the canonical source instead. A dated record (a
  CHANGELOG entry, a handoff note) is a point-in-time statement and may state
  the figure it measured. GitHub issues are the only
  open-work tracker: docs may link issues, never duplicate their state
  (no TODO.md / checklist files).

## Multi-Agent Teamwork

When Claude Code (`cc`) and Codex (`cx`) share this repo, we're one team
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

## Runtime Resilience

- **Auto-update mid-session recovery (`agy.*.old`):** `agy` self-updates in
  the background by renaming the running binary to `agy.*.old` under
  `~/.local/bin` and writing the new binary (`agy --help` and
  `agy update --help` expose no flag to disable or defer this). Inside the
  Linux/WSL terminal sandbox, that replacement can break subsequent
  `run_command` launches mid-session with executable or mount errors. If
  that happens, do not retry in a loop or ask to bypass the sandbox: write a
  brief handoff note containing your conversation ID, stop cleanly, and tell
  the operator to resume on the updated binary with
  `agy --conversation <id>` (and after older sessions exit, check with
  `check-antigravity.sh` on the host and remove stale `~/.local/bin/agy.*.old`
  backups manually).

## Teammate Contract

Evidence requirements for audit and review dispatches:

- **Cite `file:line` for every source claim.** Before asserting that a
  string, symbol, or file exists in a repo, grep for it and cite where it
  matched. A claim with no citation is a guess, not a finding.
- **Never propose renaming wire vocabulary.** Routes, API paths, scopes, and
  tool names are pinned contracts — suggestions may touch presentation copy
  only, never the identifiers code and clients depend on.
- **Read the project's run/orientation skill constraints before filing
  environment findings.** A harness artifact the project already documents
  (e.g. a known single-connection limitation) is not a P1.
- **Always end with the requested output format.** If the dispatch asked for
  a specific shape — finding lines, JSON, a verdict — the final message ends
  in exactly that shape, with no trailing commentary.

## Public Safety

- Never commit Antigravity auth tokens, conversation state, brain/knowledge
  dirs, logs, sqlite files, or caches — live state stays local under
  `~/.gemini/antigravity-cli/`.
- Keep private memory and personal preferences in `~/dev/agy-memory`, not in
  this public repository.

## Team Handoffs

- **At session start on a shared repo**, check `~/.claude/handoffs/` for a
  recent `*-<project>-handoff.md` note (interactive sessions get the latest
  one injected automatically by the handoff-context hook) — Claude Code and
  Codex leave session context there, and so should I.
- **Persist verdicts as artifacts.** A browser/runtime verification is only
  done when its verdict AND evidence (screenshots, console excerpts, under
  `~/.claude/handoffs/evidence/`) are written where the team can audit them —
  see the browser-verify skill. A verdict that only reached one terminal is
  lost work.
- **Session continuity:** when a handoff note carries an Antigravity
  conversation id, resume it (`agy --conversation <id>` / `-c`) instead of
  cold-starting; record my own conversation id in the note's "Session
  continuity" section when handing off.

## Private Memory

- If `~/.gemini/config/GEMINI.local.md` exists, read it when starting work
  that could be affected by private preferences.
- If `~/.gemini/config/MEMORY.md` exists, consult it for durable private
  context when working on dotfiles, machine setup, or cross-PC workflows.

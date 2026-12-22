<!-- GENERATED FILE (ADR-0007) — do not edit directly.
     Sources: agents/canon/CANON.md + agents/canon/fragments/antigravity.md
     Regenerate: claude/scripts/gen-instruction-files.sh -->

# Antigravity Global Guidance

This is how I run Antigravity (`agy`) day-to-day — the public-safe layer,
anyway. It pairs with the Claude Code and Codex setups in this repo so `agy`
mirrors `cc` and `cx`: same shared skills, same review rhythm, same guardrails.
The rules below are the small set of working-style defaults every Antigravity
session should share, regardless of machine. Personal identity, project
context, tokens, and machine paths stay out of here — they live in
`~/dev/agy-memory`.

## Working Style

- Proceed with clear, in-scope work and honor explicit requests and applicable
  standing authorizations. Ask when missing information prevents progress or
  an action requires approval that has not already been given.
- Treat the worktree as shared with the user; do not revert changes you did not
  make unless explicitly asked.
- Read the surrounding code before changing behavior.
- Prefer the repository's existing patterns over new abstractions.
- Keep edits scoped to the requested behavior.
- Verify meaningful changes with the smallest useful test or static check.
- Report any test you could not run.
- A test asserts behavior: call the code and check its result. Never assert on
  source text, or only that a mock was called. Use the lowest test level that
  proves the change, and a fake over a mock.
- Prefer the real engine or parser over a hand-rolled regex or grammar scanner
  in tests: let the target runtime evaluate or parse the artifact (for
  example, PostgreSQL `PREPARE` and `pg_locks` instead of regex-scanning SQL)
  so grammar edge cases cannot slip past the test.
- Two-floor grounding (ADR-0006): an adopt/skip verdict on an external
  technology must clear a *project floor* (a verified local fact) and an
  *external floor* (a verified source) — neither compensating for the other.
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
coordinating through artifacts — instructions + skills (loaded identically via
the AgentPack), GitHub issues, `handoff` notes, and git — not a shared chat.
Full role table and rationale: `../claude/MULTI-AGENT.md`. The operative rules:

- **Assign roles explicitly:** the active session is the conductor and owns
  planning, integration, verification, delivery, and handoffs. Assign bounded
  implementation, independent review, or runtime/browser verification to
  agents with the needed capabilities. Any runtime can conduct or implement;
  personal defaults belong in private preferences. Refute, don't rubber-stamp.
- **One owner of the working tree at a time** — never edit the same files as
  another agent concurrently. Use a separate worktree, or sequence the edits.
- **Verification is adversarial, not an echo chamber** — three agents agreeing
  can be one blind spot voted thrice. When handed a "verify X" task, try to
  break it; report the disagreement rather than confirming by default.
- **Review independence:** a fresh context reduces inherited assumptions;
  high-risk changes also require a reviewer from a different model family
  before merge. By default that is `codex review --base origin/main`, whose
  exit code is not a verdict: read the findings. Work that Codex built is
  reviewed by Claude instead.
  Record the actual reviewer evidence; a requested model label alone does not
  establish the model used, and a text-diff review is not browser evidence.
- **Handoff payload:** a handoff to me should carry the *claim to disprove* and
  the *exact repro command*. If it doesn't, ask for them before "reviewing."
- **Selected services are authoritative.** The operator's agent-service
  selection (`setup.sh --show-services`; machine-local at
  `$XDG_CONFIG_HOME/dotfiles/services`, all three when unset) bounds which
  runtimes you assign roles, handoffs, and reviews to. When a step needs a
  capability that only an unselected runtime provides, report it as unavailable
  and stop for the operator. Do not install, sign in to, or launch that runtime
  to fill the gap, and do not drop the required review. Ownership,
  verification, and independent-review rules still apply: with one selected
  runtime, independent review is a fresh-context session or subagent of that
  runtime, and the verdict says so.
- **Proportional pre-build critique and post-build escalation:** add independent
  pre-build design critique (across selected services, or a fresh-context
  subagent when one runtime is selected) before implementing Tier-3 changes (`>3` files
  across module boundaries, schemas/migrations, or auth/trust/gate boundaries),
  while single-agent planning suffices for smaller changes; this never alters or
  exempts any required or task-requested review. Re-run affected checks and
  required reviews after every fix. If blocking P0/P1 findings or unapproved
  required reviews remain unresolved after 2 fix rounds, stop as blocked and
  escalate to the operator rather than merging; once all required reviews,
  blocking threads, and CI checks are clear, list optional non-blocking P2/P3
  findings in the pull request, file no issues for them, and merge.
- **Verification and delivery ownership:** never finish with a verification
  test or required review unresolved. Run checks in the foreground
  (`BASH_DEFAULT_TIMEOUT_MS=600000`); one that needs longer than 10 minutes may
  run in the background if you wait for its result before finishing. Then
  either commit/push or record an explicit blocker handoff before stopping.

## Build Standards

- **Build standards hold in every language (ADR-0010).** Each is enforced by
  lint where the repo has a rule for it and by review where it has none; the
  repo's config holds the numbers.
  - *Size budget:* where the repo's config sets a line budget, a file over it
    may not grow. A change that would grow it extracts just enough of the
    code it is editing to keep the file at its current length; that
    extraction is part of the change, and any wider split is its own change.
    No configured budget, no size rule.
  - *Contracts at the boundary:* data entering the application from outside
    (a request, a webhook, model output, a file, the environment) is validated
    once, where it enters, by the language's contract mechanism: a runtime
    schema with the static type derived from it, where the language has one.
    Internal calls and data already validated are not boundaries.
  - *Explicit state:* a feature with a lifecycle models it as a tagged union
    or a transition table, never as loose booleans or one type with many
    optional fields. A feature with no lifecycle gets no state machine.
  - *Pure core, injected edges:* domain logic takes its dependencies and the
    current time as arguments instead of importing network, disk, database or
    clock. Adapters and orchestration, whose job is the I/O, live in their
    own modules.
  - *No type escape hatches:* no `any`-equivalent and no unchecked cast.
    Narrow with a check or a parse.
  - *Fakes over mocks:* test domain behaviour against an in-memory
    implementation of the port, not by spying on which method was called.
    Rules about who may import what belong in the linter, not the test runner.
  - *Ratchet:* in a repo that has recorded its baseline, existing violations
    may only decrease and a new file meets every rule. In one that has not,
    new files and new functions meet these; an edit inside existing code
    follows that code's current shape, and nothing existing is rewritten to
    conform.

## Stacked Pull Requests

- **Independent pull requests off the default branch are the default.** When
  one change depends on another that is still open, first try to land the
  lower one on the default branch on its own, complete and unused (behind a
  flag, or as a new implementation nothing calls yet). Stack only when that
  is not possible, and at most three layers deep. A stack is GitHub's native
  one, made with the `gh stack` extension
  (`gh extension install github/gh-stack`).
  - *Merge* a stack with `gh stack merge --yes`, not `gh pr merge`. Where the
    base has a merge queue, each layer becomes a queue entry with a build of
    its own.
  - *Land the whole stack at once.* When a lower layer lands alone, GitHub
    replaces the commits of the layers above it, so a review of an old
    head no longer counts and any layer that needs a review needs it
    again. After that, do not run `gh stack sync`: once the layer has no
    unpushed commits, fetch and reset it to the remote head.
  - *Publishing layers:* `gh stack push`, `submit` and `sync` push every
    branch of the stack in one push. Pushing needs no review. Where a layer
    does get one (on request, or a high-risk change), check out that layer to
    run it: a review covers only the checked-out head. A rebase gives
    every layer above it a new head, so a layer that needs a review needs it
    again before it merges.
  - *Force-pushes:* those three commands push with a lease and may rewrite
    the remote branches, and a lease does not protect commits someone else
    added to a branch. Treat each such run as a force-push, under the same
    confirmation rule as any other.

## CI Cost

- **Hosted CI minutes are a budget, in every repo.** The target: the full
  suite runs once per merge and every other run is cheap. With a merge queue
  that one run is the queue's. Without one it is the pull request's required
  run, and the default branch may skip a job only when that same job already
  passed on the identical tree; a job the pull request did not run (one that
  needs protected secrets, or runs only on the default branch) still runs
  there. When the task is CI, apply the measures: cancel
  superseded pull-request runs, group routine dependency updates, and skip a
  job only by a path rule, behind one always-running required check that
  fails unless every job passed or was skipped by that rule. When the task is
  something else, change no CI: file an issue. Required checks, branch
  protection and merge queues are the operator's decision: propose, never
  change. Never save minutes by weakening what gates a merge.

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

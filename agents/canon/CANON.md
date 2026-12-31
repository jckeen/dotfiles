# Canonical shared agent rules (ADR-0007)

This file is the single source for the rules every agent on this config —
Claude Code, Codex, Antigravity, and cloud sessions of either — must
agree on word-for-word. Native import mechanisms are not universal (only Claude
Code resolves `@` imports; Codex and Antigravity have none — evidence in
ADR-0007), so the instruction files are **generated build artifacts**:

- `claude/CLAUDE.md`, `codex/AGENTS.md`, `antigravity/GEMINI.md` and the root
  `AGENTS.md` are built by `claude/scripts/gen-instruction-files.sh` from the
  per-tool skeletons in `agents/canon/fragments/` plus the shared blocks below.
  The generator's target map is the authoritative list.
- Edit a shared rule HERE (once), per-tool voice in the fragment, then
  regenerate and commit both. CI (`check-agent-parity.sh`) fails when a
  generated file is hand-edited or stale.
- The root `AGENTS.md` is the short brief a cloud agent reads from the checkout
  itself, so it carries only the rules that survive without session history. Its
  concepts are not held in phrase parity with the three local files; byte
  currency against `fragments/cloud.md` is what CI asserts.

The Claude fragment is a condensed version in its own words and includes no
block, so a change to a block here does not reach `claude/CLAUDE.md`: change
`fragments/claude.md` as well. `check-agent-parity.sh` asserts only that each
concept is present there.

Each block is delimited by `<!-- canon:ID -->` … `<!-- /canon:ID -->`; a
fragment pulls it in with a line of the exact form `<!-- include:ID -->`.
Prose outside blocks (like this preamble) is never emitted.

## Authorized work (Codex, Antigravity)

<!-- canon:authorized-work -->
- Proceed with clear, in-scope work and honor explicit requests and applicable
  standing authorizations. Ask when missing information prevents progress or
  an action requires approval that has not already been given.
<!-- /canon:authorized-work -->

## Core working style (Codex, Antigravity)

Claude Code phrases the same rules in its own fragment (Working style +
Verification sections); the parity RULES in `check-agent-parity.sh` assert
the concepts stay present in all three generated files.

<!-- canon:working-style-core -->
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
<!-- /canon:working-style-core -->

## Two-floor grounding (Codex, Antigravity; ADR-0006, #219)

<!-- canon:two-floor -->
- Two-floor grounding (ADR-0006): an adopt/skip verdict on an external
  technology must clear a *project floor* (a verified local fact) and an
  *external floor* (a verified source) — neither compensating for the other.
<!-- /canon:two-floor -->

## Multi-agent hard rules (Codex, Antigravity)

The lane contract from `claude/MULTI-AGENT.md`: one owner of the working
tree, adversarial verification, and the claim-to-disprove handoff payload.
Claude Code carries the same ownership and verification rules in its fragment.

<!-- canon:team-hard-rules -->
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
  human review threads, and CI checks are clear, list optional non-blocking P2/P3
  findings in the pull request, file no issues for them, and go to the merge
  decision below.
- **Merge decision:** every pull request gets a review from a separate agent that
  did not write it. That reviewer and an advisor (a second fresh agent on the
  strongest model available, given the diff and the review) each record merge or
  don't merge in the pull request, for its current head. Two yeses are the
  permission to merge once required reviews, human review threads and CI are
  clear. Ask the operator instead when they disagree, when either could not run,
  or when the change has a database migration for a live, heavily used system,
  changes live settings or adds spending.
- **Codex bot threads:** before merging, read them with
  `~/.claude/scripts/codex-threads.sh list --pr N` and fix the real ones. An
  unresolved bot thread does not block a merge by itself; human review threads
  and required reviews do.
- **Verification and delivery ownership:** never finish with a verification
  test or required review unresolved. Run checks in the foreground; one that
  needs longer than 10 minutes may run in the background if you wait for its
  result before finishing. Then either commit/push or record an explicit
  blocker handoff before stopping.
<!-- /canon:team-hard-rules -->

## CI cost (Codex, Antigravity)

The short form. The detail is the `ci-cost` skill, maintained in
`claude/skills/ci-cost/SKILL.md` and copied to `agents/skills/` by the generator.
Name the skill in the text: Codex does not show the model skill descriptions.

<!-- canon:ci-cost -->
- **Hosted CI minutes are a budget, in every repo:** one full suite per merge.
  Before a CI task (a workflow edit, CI time, cost or duplicate runs), load the
  `ci-cost` skill. When the task is something else, change no CI: file an issue.
  Required checks, branch protection, merge queues and CI gates are the
  operator's decision: propose, never change. Never save minutes by weakening
  what gates a merge.
<!-- /canon:ci-cost -->

## Stacked pull requests (Codex, Antigravity)

The short form. The detail is the `stacked-prs` skill, maintained in
`claude/skills/stacked-prs/SKILL.md` and copied the same way.

<!-- canon:stacked-prs -->
- **Independent pull requests off the default branch are the default.** Land a
  dependency first, unused or behind a flag. Only when that is not possible,
  stack, at most three layers deep. Load the `stacked-prs` skill before any
  `gh stack` command, and before opening, rebasing, updating or merging a pull
  request based on another open one.
- **`gh stack push`, `submit` and `sync` are force-pushes** of every branch in
  the stack: confirm with the operator before each run.
<!-- /canon:stacked-prs -->

## Build standards (Codex, Antigravity, cloud; ADR-0010)

The shape of the code, in every language. The numbers live in each repo's lint
config, never here. Which shapes a tool can check and which need a reviewer is
in ADR-0010.

<!-- canon:build-standards -->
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
<!-- /canon:build-standards -->

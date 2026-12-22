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
  blocking threads, and CI checks are clear, list optional non-blocking P2/P3
  findings in the pull request, file no issues for them, and merge.
- **Verification and delivery ownership:** never finish with a verification
  test or required review unresolved. Run checks in the foreground
  (`BASH_DEFAULT_TIMEOUT_MS=600000`); one that needs longer than 10 minutes may
  run in the background if you wait for its result before finishing. Then
  either commit/push or record an explicit blocker handoff before stopping.
<!-- /canon:team-hard-rules -->

## CI cost (Codex, Antigravity)

Claude Code carries the short form in its fragment and loads the detail from
`claude/skills/ci-cost/SKILL.md`. Change both together.

<!-- canon:ci-cost -->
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
<!-- /canon:ci-cost -->

## Stacked pull requests (Codex, Antigravity)

Claude Code carries the short form in its fragment and loads the detail from
`claude/skills/stacked-prs/SKILL.md`. Change both together.

<!-- canon:stacked-prs -->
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

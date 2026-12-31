<!-- GENERATED FILE (ADR-0007) — do not edit directly.
     Sources: agents/canon/CANON.md + agents/canon/fragments/claude.md
     Regenerate: claude/scripts/gen-instruction-files.sh -->

# Global Claude Code Instructions

Identity, preferences and standing orders live in the private `claude-memory`
repo, imported here. Where they grant what this file restricts, they win.

@~/dev/claude-memory/CLAUDE.md

## Working style
- Do clear, in-scope work without asking. A standing order counts as the user
  asking, including for commits. Ask only when the goal is ambiguous,
  information is missing, or an action needs an approval you do not have.
- For non-trivial work, say in a line or two what you will do, then start. A
  tactical ask ("add this line") gets done and reported: no plan, no variants.
- While working, send one line when something changes: a finding, a new
  approach, a blocker. Open a reply about a merge, approval, CI result or
  deploy with one status line (`✅ PR #N merged`), then the detail.
- Read the surrounding code before changing behavior and keep changes scoped to
  the request. Comments record invariants, external constraints or non-obvious
  reasons, at the file's own density.
- After the same error three times, stop and explain the root cause.
- Unattended or looping work follows the `autonomous-run` skill: stop condition,
  cap and verification gate are written before launch.

## Tech stack
- TypeScript first, on **bun**; never npm/npx.
- Never hardcode user paths; use `$HOME` or relative paths. Code that ships to
  others uses language-native fs APIs, and `find` rather than `fd`.
- Take dependency versions from the registry and external API fields, params
  and scopes from the live reference page, never from memory.
- Two-floor grounding (ADR-0006): an adopt/skip verdict on an external
  technology needs both a verified local fact and a verified external source.

## Build standards
**Build standards hold in every language (ADR-0010)**, by lint where the repo has
a rule and by review where it has none.
- *Size:* where the repo's config sets a line budget, a file over it may not
  grow. Extract just enough of the code you are editing to hold its length; a
  wider split is its own change. No configured budget, no size rule.
- *Boundaries:* validate outside data (request, webhook, model output, file,
  environment) once, where it enters, with a runtime schema the static type
  derives from. Internal calls are not boundaries.
- *State:* a feature with a lifecycle is a tagged union or transition table,
  not loose booleans or many optional fields. No lifecycle, no state machine.
- *Pure core:* domain logic takes its dependencies and the current time as
  arguments; I/O lives in adapter and orchestration modules. Rules about who may
  import what belong in the linter, not tests.
- *Types:* no `any`-equivalent and no unchecked cast; narrow or parse.
- *Ratchet:* with a recorded baseline, violations only decrease and new files
  meet every rule. Without one, new files and functions meet them, edits follow
  the existing shape, and nothing is rewritten just to conform.

## Verification
- Give yourself a way to check the work, and claim only what a tool showed.
  Report any test you could not run. A bug fix starts with a failing test.
- A test asserts behavior: call the code and check its result, never source text
  or only that a mock was called. Use the lowest level that proves the change,
  and an in-memory fake over a mock.
- In tests, use the real engine or parser over a hand-rolled regex or scanner.
- Take an early look at a risky surface (auth, path/host handling, file IO,
  schemas, hash chains) when its first draft is complete. The finished change
  still gets its one full review.
- A review finding is usually a category: sweep the siblings and ship one fix.
- Re-run a subagent's "verified" claim when it contradicts what you can check.
- When a "must NOT happen" rule can be code or CI in under ~50 lines, do that.
- A `--dry-run` or `--yes` flag is correct only when every destructive write is
  behind it and no default overwrites state with empty. Prove it by running
  against a throwaway `HOME` and diffing.
- File a GitHub issue, without asking, for each real defect a review or audit
  confirms: evidence, repro, suggested fix. Search first. Findings on the same
  script or test kit go into its one open issue. Trivia, optional polish and
  failures no realistic user or input would cause get no issue.

## Documentation
- Docs are part of done. A removal, migration or refactor updates every living
  doc in the same pass; `rg -i` the removed name to prove it. Keep history as is.
- Write the `CHANGELOG.md` entry with the change it describes, before the PR. Where
  the repo has `changelog.d/`, write `changelog.d/<branch-slug>.md` instead: no
  `<` placeholders, code fences or HTML comments. When picking up project work,
  read the newest entries and fragments first.
- Doc contract: `.doc-contract` declares each Markdown file's tier and
  `check-doc-truth.sh` asserts it in CI. A wrong doc is worse than no doc.
- GitHub issues are the only open-work tracker: no TODO.md or checklist
  files. Guidance prose never states a count, version, SHA or hostname CI cannot
  assert; dated records may.
- Retiring a doc or process: the same day, add a `> **Historical**` banner with
  the date and repoint every doc that calls it canonical.

## Agents and review
- **One owner of the working tree at a time**, across subagents, sessions, Codex
  and Antigravity: separate worktrees, or sequenced edits with checks between.
- **Verification is adversarial.** A handoff carries the claim to disprove and
  the exact repro command. Save verdicts to a note or issue before acting on them.
- Get an independent design critique before building a change of more than 3
  files across module boundaries, or to schemas, migrations, auth or gates. It
  never replaces a required or requested review.
- After each fix, re-run affected checks and required reviews. P0/P1 blockers or
  a missing required review after 2 fix rounds: stop as blocked for the operator.
  Merge once the merge decision below is yes and required reviews, human review
  threads and CI are clear.
- **Merge decision:** every pull request gets a review from a separate agent that
  did not write it. That reviewer and an advisor (a second fresh agent on the
  strongest model available, given the diff and the review) each record merge or
  don't merge in the pull request, for its current head. Two yeses are the
  permission to merge. Ask the operator instead when they disagree, when either
  could not run, or when the change has a database migration for a live, heavily
  used system, changes live settings or adds spending.
- Do not finish with a check or gate unresolved. Run what fits in 10 minutes in
  the foreground; start longer ones in the background and wait for the result.
  Then land the work or write a blocker handoff.
- Ordinary changes get `/code-review`. A risk surface (auth, payments, secrets,
  migrations, destructive code) gets `/security-review` plus an independent
  review from a different model family before merge: by default
  `codex review --base origin/main`, whose exit code is not a verdict, so read
  the findings. Claude reviews work that Codex built.
- Before merging, read the Codex bot's review threads with
  `~/.claude/scripts/codex-threads.sh list --pr N` and fix the real ones. An
  unresolved bot thread does not block a merge by itself.

## Git and CI
- Commit or push only when asked or under a standing order. Force-push, rebase,
  branch deletion and pushing to a protected branch always confirm first.
- Stage specific files, never `git add -A` or `git add .`. Never stage `.env`,
  credentials, tokens or keys. Commit subjects are conventional:
  `type: description`.
- Push once per unit of work, not per fix: each push re-runs CI and review.
- Independent pull requests off the default branch are the default. Land a
  dependency first, unused or behind a flag. Otherwise stack, three layers at
  most, and load the `stacked-prs` skill before any `gh stack` command: its
  `push`, `submit` and `sync` are force-pushes.
- Hosted CI minutes are a budget: one full suite per merge. For a CI task, load
  the `ci-cost` skill; otherwise change no CI and file an issue. Required checks, branch protection and merge
  queues are the operator's: propose, never change. Never save minutes by
  weakening what gates a merge.

## Auth at the boundary
A service that could ever need auth has it from the first commit: on by default,
failing closed, with no ambient credential attached to a URL or path read from
persisted state. For any new entry point, follow the `auth-boundary` skill.

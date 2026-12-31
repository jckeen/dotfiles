---
name: orchestrate
description: Load before writing any plan for a feature, fix or new project, even if the user wants only the plan, says not to build yet, or there is no repo to look at, and before carrying a change from request to open pull request. Gives the steps, sized to the task — understand, plan with pass-or-fail criteria, branch, build, test, review once, changelog, PR, handoff. Also use when the user says 'orchestrate', 'go all-in', 'max effort', 'fix issue N', 'build this end to end', 'plan this out first', 'start a new project' or 'scaffold a repo'. Not for questions, one-line edits, or reviewing or shipping work that is already finished.
argument-hint: >-
  [plan] [time budget e.g. 10m] [task or issue number]
---

# Orchestrate: build a change end to end

Carry the task from request to a verified pull request: $ARGUMENTS

Re-read "Before you call it done" at the end before you report.

## Size it first

Say the size in one line, then run the steps that size needs.

| Size | Looks like | Steps |
|---|---|---|
| Small | One place to change, obvious approach | 1, 3 to 7, 8 |
| Normal | Several files, one area | All, one agent |
| Large | Independent areas, a new design, or a risk surface | All, with a written plan, parallel agents and independent review |

A risk surface is auth, secrets, payments, destructive operations, schemas or a
public trust boundary. A change of a few lines to one needs the review in
step 6, not the full Large plan.

- `/orchestrate plan TASK` stops after step 2 and shows the plan.
- A time budget (`/orchestrate 10m TASK`) sets depth and how wide to go
  parallel. Hitting it is a report, not a retry.
- An issue number means: read it with `gh issue view N` and link it in the PR.

## 1. Understand

- Read the request or issue, the code it touches and the nearby tests. Send
  broad searches to a subagent so they do not fill this context.
- Check the skills list, and use a listed skill when it adds a real constraint.
- Ask only when the goal is unclear or a needed fact is missing. Otherwise state
  your assumption and go on.

## 2. Plan (Normal and Large)

- Write acceptance criteria that each pass or fail on their own: "a sign-in
  with a bad password returns 401", not "auth works". Hold the work to them.
- Name the one fact or approach that would make this better than a rote pass,
  and do that thing.
- Large work also gets the parts, the files each may touch, what must land
  first, and the open questions. Get an independent design critique before
  building across module boundaries, or on schemas, migrations, auth or gates.
- Stop for the user's answer when they asked for a plan, the goal is ambiguous,
  or the step cannot be undone. Otherwise show the plan and continue.
- A plan longer than about a hundred lines that a person will read is easier as
  an HTML page than as terminal Markdown.

## 3. Branch

Work on a branch off the default branch, in a worktree when another session or
agent may be using the checkout. Never build on the default branch.

For a new project, start with a README, a `.gitignore` and a source folder, use
`/init` for `CLAUDE.md`, and make the first commit. Ask before creating a
GitHub repo.

## 4. Build

- A bug starts with a failing test that reproduces it.
- New work starts with one slice that runs end to end, then grows.
- Make the smallest change that meets the criteria. Leave unrelated code alone.
- On a risk surface, take an early look at the first complete draft. It does not
  replace the full review in step 6.

**Parallel agents** pay off only for independent parts:

- Finish and commit what the parts share (a type, a migration) first.
- Give agents that edit code `isolation: "worktree"` so they work on isolated
  copies, launch them in one message, and merge the results after. Those
  worktrees start from the remote default branch unless `worktree.baseRef` is
  `head`, so when the parts depend on this branch, tell each agent to run
  `git merge --ff-only TASK-BRANCH` first and to commit its work at the end.
- Every brief says: the goal as something observable, the files it may touch and
  what not to change, the context it must not rediscover (paths, signatures,
  patterns), how to tell it is done, and the file to write its report to. For
  verification or rescue work, add the claim to disprove and an exact repro
  command.
- Name the specific failure to check for ("run `--dry-run` against a throwaway
  HOME and diff it"), not "verify it works".
- Set `model` on the call, or it inherits this session's price: `haiku` or
  `sonnet` for searching and reading logs, `haiku` for a tightly scoped fix,
  `sonnet` for multi-file work. Planning, review and judgment stay on the
  session's model. Raise effort before changing model, and honor a model the
  user names.
- Plain subagents are the default. Named teammates cost several times more and
  are for parts that must talk to each other.
- One step repeated over many items (10 or more files, every route, a backlog)
  suits a dynamic workflow. It needs the user's explicit opt-in, so say what it
  would do and roughly cost, and wait for the yes. Try a slice first.
- To wait, use Monitor for streams and a background command for one long job.
  Set a cap before any loop; the `autonomous-run` skill has the rules.

## 5. Test

Run the affected tests, lint and type checks, then use the change the way a user
would. Never claim done without evidence: test output, a screenshot, a diff.
Check every result in a parallel batch, since one failure among successes is
easy to miss.

## 6. Review once

Review the finished change once, not after every edit. Write the docs,
generated files and changelog entry from step 7 first. For a risk surface, also
commit locally after `/simplify` and before the reviews in item 3: they read
committed changes, so uncommitted work looks like an empty diff. Commit a fix
before reviewing it again.

1. `/simplify` when the change is more than a few lines. It edits the code, so
   run it first and repeat the affected tests.
2. `/code-review` for bugs. Skip it for docs-only and trivial changes.
3. `/security-review` for a risk surface, plus an independent review from a
   different model family than the one that built it, before merge. By default
   that is `codex review --base origin/main` (use the PR's base branch). Its exit
   code is not a verdict, so read the findings. Claude reviews work that Codex
   built. Record who actually reviewed; a fresh context is not a different
   family. If none is available, open the PR as a draft, say that review is
   missing, and do not merge.

Fix what is real and re-run the affected tests. After fixing a P0 or P1, or on a
risk surface, review the fix too. If blockers remain after two rounds, stop and
report. List optional polish in the PR and do not loop on it.

A push needs only the secret scan, not a review.

## 7. Changelog, commit, PR

- Update the docs the change makes wrong, regenerate generated files, and write
  the changelog entry with the change, before the PR. Where the repo keeps
  `changelog.d/`, that is `changelog.d/BRANCH-SLUG.md` (each `/` becomes `-`): a
  `## YYYY-MM-DD — type: summary` heading, then `- ` bullets, with no code
  fences, HTML comments or `<` placeholders. Run
  `claude/scripts/assemble-changelog.sh --check` if the repo has it. Otherwise
  add the entry to `CHANGELOG.md`.
- Typing `/orchestrate TASK`, or asking for an issue to be fixed or a PR, is the
  request to commit, push and open the PR. If this skill loaded any other way
  and no standing order covers it, stop here with the change ready and ask.
- Stage files by name, never `git add -A`, and never secrets or runtime state.
  Use a `type: description` subject.
- Push the branch once and run `gh pr create`. The body says what changed, why,
  how it was tested and which review ran, or that none did. Repeat the keyword
  for each issue ("Closes #1, closes #2"), because GitHub closes only the first
  number in a list.
- Watch CI to a result and fix failures. Before merging, read the Codex bot's
  threads with `~/.claude/scripts/codex-threads.sh list --pr N`, or with `gh`
  where that script is not installed. Fix the real ones, and never resolve one
  without a reply. An unresolved bot thread does not block a merge by itself;
  human review threads and required reviews do.
- Before merging any pull request, docs-only ones included, get the merge
  decision: a separate agent that did not write the change reviews it, then that
  reviewer and an advisor (a second fresh agent on the strongest model available,
  given the diff and the review) each record merge or don't merge in the pull
  request, for its current head. Two yeses are the permission to merge. Ask the
  user instead when they disagree, when either could not run, or when the change
  has a database migration for a live, heavily used system, changes live
  settings or adds spending.
- Never force-push, bypass hooks or
  push to the default branch.

## 8. Hand off

- Remove the task's worktree only after its work has landed and you have
  permission; otherwise say where it is and who owns it.
- `/handoff`, if available, when the session is ending, work is unfinished, or
  the user's standing orders ask for it.

## Before you call it done

- Each acceptance criterion is met, with the evidence that shows it.
- Tests, review and CI have results, and anything you could not run is named.
- Docs and changelog match what shipped.
- The report starts with the outcome, then says what the user needs to do.

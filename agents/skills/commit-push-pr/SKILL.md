---
name: commit-push-pr
description: Commit current work, push the branch, and create a GitHub pull request with a concise title, body, and verification notes.
---

# Commit, Push, PR

Use when the user asks to commit, push, open a PR, ship the current branch, or
make a pull request.

## Workflow

1. Inspect state:
   - `git status --short`
   - `git diff --staged`
   - `git diff`
2. Determine which files belong to the requested change. Leave unrelated user
   changes alone.
3. Finish simplification, intended documentation, changelog, and generated-file
   updates. Run the smallest useful verification affected by the final changes.
4. Stage only relevant files.
5. Commit with a conventional message:
   - `feat: ...`
   - `fix: ...`
   - `docs: ...`
   - `refactor: ...`
   - `test: ...`
   - `chore: ...`
6. Review when the user asks for one or the change is high-risk: authentication,
   authorization, secrets, payments, destructive operations, schemas,
   migrations, or public trust boundaries. Otherwise skip to step 7: the review
   in step 11 is then the only one.
   - A high-risk change needs a reviewer from a different model family than the
     implementer before it merges. By default that is
     `codex review --base origin/main` (use the PR's base branch). Claude
     reviews work that Codex built; a fresh Codex reviewer of Codex work
     supplies context independence only.
   - Review the committed change. The reviewer's exit code is not a verdict, so
     read the findings. A review that could not run is a missing review, not an
     approval.
   - Fix real findings in a follow-up commit and repeat affected verification.
     After fixing a P0 or P1, review again.
   - Record who actually reviewed. A model label alone does not prove which
     model ran, and a text-diff review is not runtime/browser verification.
7. Push the current non-default branch, setting upstream if needed.
   `git push` itself needs only the secret scan.
8. Create a PR with `gh pr create`:
   - title under 70 characters
   - body covering what changed, why, and how it was tested
   - issue links such as `Fixes #123` when applicable, with the keyword
     repeated for every issue the PR closes (`Closes #1, closes #2`): GitHub
     closes only the first number of a `Closes #1, #2` list
9. Inspect `gh pr checks` and report pending or failed checks. Require
    the required CI checks, and any review that applied, to be green
    before enabling auto-merge (see ADR-0003).
10. Before merging, read the Codex bot's review threads with
    `~/.claude/scripts/codex-threads.sh list --pr N`. Fix the real ones and
    never resolve one without a reply. An unresolved bot thread does not block a
    merge by itself; human review threads and required reviews do.
11. Get the merge decision. A separate agent that did not write the change
    reviews it. That reviewer and an advisor (a second fresh agent on the
    strongest model available, given the diff and the review) each record merge
    or don't merge in the pull request, for its current head. Two yeses are the
    permission to merge, or to enable auto-merge, once required reviews, human
    review threads and CI are clear. When they disagree, when either could not
    run, or when the change has a database migration for a live, heavily used
    system, changes live settings or adds spending, return the PR URL and ask
    the user instead of merging.

## Safety

- Never stage secrets or generated runtime state.
- Never revert unrelated work.
- Never push implementation directly to a default or protected branch.
- Never force-push, bypass hooks, or amend published history under this skill.
- If verification fails, stop and fix or report the failure before pushing.

## Worktree disposition

Finish delivery by recording the disposition of every task worktree. Follow
`claude/scripts/README.md` → Worktree lifecycle for the shared release,
preview, and retirement commands. Stop its reviewer/runtime processes first
and run lifecycle commands from outside the target worktree.

After verified integration, retire released worktrees only when the user or
applicable standing authorization permits cleanup. Archive recovery data and
review evidence before moving the directory into retained, locked quarantine.
Retirement does not delete the quarantine or reclaim its disk space.
Preserve primary/current/locked
worktrees, unique work, dirty/untracked/ignored content, and stashes. Never use
branch names or commit subjects as merge evidence.

If the PR is pending, record a release for the exact completed artifact when
appropriate, retain the worktree with its owner and PR, and give the next
session the retirement command. A later merge does not grant deletion rights.
The hygiene timer inventories these releases but never removes worktrees.
Unknown ownership or unavailable remote evidence means retained with a reason.

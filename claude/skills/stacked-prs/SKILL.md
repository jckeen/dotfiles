---
name: stacked-prs
description: Mechanics for GitHub stacked pull requests (when to stack, publishing and merging layers, when to review again, force-push rules). Use before running any `gh stack` command, and before opening, rebasing, updating or merging a pull request that is based on another open pull request.
---

# Stacked pull requests

In the dotfiles repo, edit `claude/skills/stacked-prs/SKILL.md`. The copy under
`agents/skills/` is generated from it by `claude/scripts/gen-instruction-files.sh`.

## When to stack

Independent pull requests off the default branch are the default. When one
change depends on another that is still open, first try to land the lower one on
the default branch on its own, complete and unused (behind a flag, or as a new
implementation nothing calls yet). Stack only when that is not possible, and at
most three layers deep.

A stack is GitHub's native one, made with the `gh stack` extension
(`gh extension install github/gh-stack`).

## Force-pushes and permission

`gh stack push`, `submit` and `sync` push with a lease and may rewrite the
remote branches, and a lease does not protect commits someone else added to a
branch. Treat each such run as a force-push: confirm with the operator first,
under the same rule as any other.

Codex and Antigravity always ask. In Claude Code one exception can apply. The
operator's private standing order in
`claude-memory/CLAUDE.md` can allow `gh stack sync`, `push` and `submit`
without asking, only on a stack whose every branch the session itself created.
Read the order before relying on it and meet every condition it sets, such as
fetching first and finding each remote branch absent or still at the commit this
session last pushed. If the order is not loaded, or any condition is unmet or
unknown, ask.

## Publishing layers

- `gh stack push`, `submit` and `sync` push every branch of the stack in one
  push.
- Pushing needs no review. Where a layer does get one (on request, or a
  high-risk change), check out that layer to run it: a review covers only
  the checked-out head.
- A rebase gives every layer above it a new head, so a layer that needs a review
  needs it again before it merges.

## Merging

- Merge a stack with `gh stack merge --yes`, not `gh pr merge`. Where the base
  has a merge queue, each layer becomes a queue entry with a build of its own.
- Land the whole stack at once. When a lower layer lands alone, GitHub replaces
  the commits of the layers above it, so a review of an old head no longer
  counts and any layer that needs a review needs it again.
- After a lower layer has landed alone, do not run `gh stack sync`: once the
  layer has no unpushed commits, fetch and reset it to the remote head.

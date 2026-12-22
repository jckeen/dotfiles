---
name: stacked-prs
description: Mechanics for GitHub stacked pull requests (when to stack, publishing and merging layers, review receipts, force-push rules). Use before running any `gh stack` command, and before opening, rebasing, updating or merging a pull request that is based on another open pull request.
---

# Stacked pull requests

The Codex and Antigravity copy of these rules is the `stacked-prs` block in
`agents/canon/CANON.md` in the dotfiles repo. Change both together.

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

One exception can apply. The operator's private standing order in
`claude-memory/CLAUDE.md` can allow `gh stack sync`, `push` and `submit`
without asking, only on a stack whose every branch the session itself created.
Read the order before relying on it and meet every condition it sets, such as
fetching first and finding each remote branch absent or still at the commit this
session last pushed. If the order is not loaded, or any condition is unmet or
unknown, ask.

## Publishing layers

- `gh stack push`, `submit` and `sync` push every branch of the stack in one
  push.
- Where a pre-push hook checks review receipts, which accept only the
  checked-out head, push one layer at a time instead: check out the layer, run
  its required review, push that branch alone.
- A rebase gives every layer above it a new head, so each needs its review again
  before it is pushed.

## Merging

- Merge a stack with `gh stack merge --yes`, not `gh pr merge`. Where the base
  has a merge queue, each layer becomes a queue entry with a build of its own.
- Land the whole stack at once. When a lower layer lands alone, GitHub replaces
  the commits of the layers above it, so a review receipt for an old head no
  longer matches and those layers need their required review again.
- After a lower layer has landed alone, do not run `gh stack sync`: once the
  layer has no unpushed commits, fetch and reset it to the remote head.

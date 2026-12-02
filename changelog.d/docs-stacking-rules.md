## 2026-12-01 — docs(canon): when to stack pull requests, and how to land a stack

- Added the shared rule block `stacked-prs` to `agents/canon/CANON.md` and the three local instruction files. Independent pull requests stay the default; a dependent change first tries to land its lower part on the default branch unused, and a stack is for when that is not possible, at most three layers deep, merged with `gh stack merge` and landed whole.
- The rule rests on two trials in a repo with a merge queue: `gh pr merge` refused a stacked pull request there, a whole stack entered the queue as one entry per layer, each with a build of its own, and landing the lower layer alone made GitHub replace the upper layer's commit, which voided its review receipt.
- Where a pre-push hook checks review receipts (they accept only the checked-out head), a stack is published one layer at a time, each after its own review, and a rebase sends every layer above it back to review.
- The `gh stack` commands that push count as force-pushes under the normal confirmation rule: a lease does not protect commits someone else added to a branch the session created.

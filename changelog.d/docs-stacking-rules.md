## 2026-12-01 — docs(canon): when to stack pull requests, and how to land a stack

- Added the shared rule block `stacked-prs` to `agents/canon/CANON.md` and the three local instruction files. Independent pull requests stay the default; a dependent change first tries to land its lower part on the default branch unused, and a stack is for when that is not possible, at most three layers deep, merged with `gh stack merge` and landed whole.
- The rule rests on two trials in a repo with a merge queue: `gh pr merge` refused a stacked pull request there, a whole stack entered the queue as one entry per layer, each with a build of its own, and landing the lower layer alone made GitHub replace the upper layer's commit, which voided its review receipt.
- By the owner's ruling, the `gh stack` commands that push (`sync`, `push`, `submit`) may rewrite the branches of a stack the session itself created without asking. Every other force-push still confirms first.

## 2026-12-01 — docs(canon): when to stack pull requests, and how to land a stack

- Added the shared rule block `stacked-prs` to `agents/canon/CANON.md` and the three local instruction files. Independent pull requests stay the default; a stack is for a change that depends on an open one, at most three layers deep, merged with `gh stack merge` and landed whole.
- The rule rests on two trials in a repo with a merge queue: `gh pr merge` refused a stacked pull request, a whole stack entered the queue as one entry and one build per layer, and landing a lower layer alone made GitHub replace the upper layer's commit, which voided its review receipt.
- By the owner's ruling, `gh stack sync` and `gh stack rebase` may force-push stack branches the session itself created without asking. Every other force-push still confirms first.

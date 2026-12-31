## 2026-12-31 — docs(canon): a reviewer and an advisor decide on merging

- Every pull request, in every repo, now gets a review from an agent that did not write it. That reviewer and an advisor each record merge or don't merge, and two yeses are the permission to merge. This replaces asking the operator for each merge.
- The operator still decides when the two disagree, when either could not run, and on database migrations, live settings changes and new spending.
- The advisor is a second fresh agent on the strongest model available, not Claude Code's built-in advisor tool, which its documentation says turns off for subscriptions on 2027-01-05.
- Risk surfaces keep their security review and their review from a different model family. Changes to instruction files, CI and git hooks still land only after the operator has read the diff.

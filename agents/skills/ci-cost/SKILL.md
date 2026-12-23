---
name: ci-cost
description: Rules for spending hosted CI minutes (one full suite per merge, when a job may be skipped, which measures to apply). Use before adding or editing a GitHub Actions workflow, or when the task is about CI time, cost or duplicate runs.
---

# CI cost

Hosted CI minutes are a budget, in every repo.

In the dotfiles repo, edit `claude/skills/ci-cost/SKILL.md`. The copy under
`agents/skills/` is generated from it by `claude/scripts/gen-instruction-files.sh`.

- The target: the full suite runs once per merge and every other run is cheap.
  With a merge queue that one run is the queue's. Without one it is the pull
  request's required run.
- The default branch may skip a job only when that same job already passed on the
  identical tree. A job the pull request did not run (one that needs protected
  secrets, or runs only on the default branch) still runs there.
- When the task is CI, apply the measures: cancel superseded pull-request runs,
  group routine dependency updates, and skip a job only by a path rule, behind
  one always-running required check that fails unless every job passed or was
  skipped by that rule.
- When the task is something else, change no CI: file an issue.
- Required checks, branch protection and merge queues are the operator's
  decision: propose, never change. Never save minutes by weakening what gates a
  merge.

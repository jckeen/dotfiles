## 2026-12-22 — chore: remove agents with no recorded use

- Removed 13 agents: code-simplifier, dependency-doctor, growth-strategist, launch-operator, package-scout, perf-accessibility, product-strategist, repo-scout, sme-evals, sme-mods, test-writer, trust-safety and ux-reviewer. The pack now has 12.
- The agent pack review now has two phases: architecture and implementation review, then launch hardening. test-architect hands its plan to an implementing agent.
- For mods, use the bundled plugin-authoring skill. For evals, check the current docs for claude plugin eval.
- `check-claude.sh --heal`, which `cc` runs at launch, removes the 13 leftover links. Without that they would fail the launch check.

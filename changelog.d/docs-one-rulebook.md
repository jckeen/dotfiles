## 2026-12-22 — docs: one rulebook for bot threads, review, changelog and handoff timing

- Codex bot review threads have one rule everywhere: read them before merging and fix the real ones. An unresolved bot thread does not block a merge by itself. Human review threads and required reviews still do.
- A risk surface gets an early look at its first complete draft, and the finished change still gets one full review.
- A changelog entry is written with the change it describes, before the PR. The handoff skill only fills in what is missing.
- Both orchestrate skills hand off when the session is ending, work is unfinished, or the user's standing orders ask for it.
- `MULTI-AGENT.md` and the Codex and Antigravity files no longer say every tool loads the same instructions and skills through the AgentPack. They say what `setup.sh` links, and the path to `MULTI-AGENT.md` now resolves from where they are installed.
- The CI-cost and stacked-PR detail moved out of the always-loaded Codex and Antigravity files into the `ci-cost` and `stacked-prs` skills. The short form stays: when to load each by name, that `gh stack push`, `submit` and `sync` are force-pushes to confirm first, and that required checks, branch protection and CI gates are never changed or weakened.
- `gen-instruction-files.sh` copies those two skills from `claude/skills/` to `agents/skills/`, and its `--check` mode catches a stale copy. A symlink was not an option: `setup.sh` refuses a skill file that links out of its bundle.
- Dropped the Claude-only `BASH_DEFAULT_TIMEOUT_MS` setting from the shared rules. The 10-minute foreground rule stays.

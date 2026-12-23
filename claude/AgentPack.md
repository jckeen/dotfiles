# Agent Pack — Multi-Agent Orchestra

A team of 8 specialized subagents, each running in its own isolated context. Spawn the relevant agents in parallel — they investigate independently and report back without polluting each other's context.

Most agents carry no `model:` pin and inherit the session model; the orchestrator can still pass a model per run. The exceptions are deliberate: `security-reviewer`, `schema-reviewer`, and `qa-lead` set `effort: high`, because their value is in the edge cases a lower effort skips (the key overrides the session level, so it raises a medium session and lowers an xhigh or max one; there is no floor key).

## The Team

### Review agents (read-only)

| Agent | Focus | When to use |
|-------|-------|-------------|
| `frontend-architect` | Components, state, rendering, maintainability | After frontend implementation |
| `backend-architect` | Schema, APIs, queries, data integrity | After backend implementation |
| `content-reviewer` | Microcopy, tone, empty states, error messages | After building user-facing features |
| `qa-lead` | Edge cases, bad input, error states, mobile | Before any release |
| `schema-reviewer` | DB schema, migrations, data integrity, query patterns | After schema changes, before running migrations |
| `security-reviewer` | In-context app-logic flaws: broken authz/IDOR, trust boundaries, business logic (generic patterns → soundcheck plugin where the project enables it) | After implementation, before merge |
| `test-architect` | Test suite design: tests that assert source text or mock calls instead of behaviour, tests that cannot fail, pure logic covered only through slow integration paths, string-matching gates propped up by tests | After tests are written or changed, before merge; when a suite is slow or brittle |
| `agent-native-review` | Agent-consumed surfaces: verification affordances, subagent context parity, primitive tool design, instruction drift | After changing skills, hooks, agent definitions, or instruction files |

For Claude Code questions use the built-in `claude-code-guide` agent; for models and prices, the bundled `claude-api` skill.

## How to invoke

Ask Claude to spawn agents by name:

- **Single agent:** "Use the qa-lead agent to review this feature"
- **Multiple in parallel:** "Run frontend-architect, backend-architect, and qa-lead on this project"
- **Full review:** "Run the full agent pack review on this project" (spawns all relevant agents)
- **Phase-based:** "Run a Phase 1 review" (see workflow below)

Each agent runs in its own context window, reads the codebase fresh, and reports back findings. The main thread synthesizes results.

## Coordination Rules

### When to parallelize

**Safe to run in parallel (read-only review):**
- All review agents can run simultaneously — they don't edit, just report
- Investigation and research tasks
- Reviews of independent subsystems

**Must run sequentially (when agents edit code):**
- Edits to shared files
- Changes where one agent's output affects another's input
- Fixes to interdependent systems

### Orchestration patterns

**Pattern A: Parallel review, apply in main thread**
1. Spawn relevant agents in parallel (read-only investigation)
2. Collect all findings in the main thread
3. Prioritize and apply fixes sequentially
4. Verify (lint, test, build) after each batch

**Pattern B: Staged rounds**
1. Round 1 (parallel): Independent changes with no shared files
2. Verify
3. Round 2 (parallel): Changes that depend on Round 1
4. Verify

**Pattern C: Worktree isolation**
For risky parallel edits, spawn agents with `isolation: "worktree"` — each gets its own branch. Review and merge sequentially.

### Anti-patterns

- Do NOT spawn agents that all edit the same files simultaneously
- Do NOT let agents commit independently when changes are interdependent
- Do NOT skip verification between rounds
- Do NOT have agents guess at schema or API shapes — they must read the actual code

## Recommended Workflow

The two phases below cover the code-review lifecycle.

### Phase 1 — Architecture and implementation review
**Agents:** frontend-architect, backend-architect, schema-reviewer, content-reviewer, security-reviewer, agent-native-review (when skills, hooks, agents or instruction files changed)
**Goal:** Is it built clean, secure, and simple?
**Mode:** All parallel (read-only review). Apply fixes sequentially.

### Phase 2 — Launch hardening
**Agents:** qa-lead, test-architect
**Goal:** Make sure it works and is ready to ship, and that the tests saying so would fail if it broke. Hand `test-architect`'s remediation plan to an implementing agent.
**Mode:** All parallel (review), then apply fixes in dependency order.

Complete simplification, documentation, and generated-file updates before
rerunning affected verification and reviewing the final artifact. Applying any
recommendation after that review invalidates approval and requires a fresh
review. Read-only review reports do not authorize
shipping later edits. For high-risk changes, use a reviewer from a different
model family than the implementer and record its actual identity evidence.

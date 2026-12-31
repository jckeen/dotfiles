# Multi-agent lane contract

How Claude Code (`cc`), Codex (`cx`), and Antigravity work as one team on the
same repo. This is the shared playbook. No tool loads it at session start:
`setup.sh` links it to `~/.claude/MULTI-AGENT.md` where Claude Code is a selected
service, and an agent opens it when it needs the detail. The operative rules are
compiled into `CLAUDE.md`, `codex/AGENTS.md`, and `antigravity/GEMINI.md` from
the canonical sources in `agents/canon/` (ADR-0007) so each tool follows them
at session start; `check-agent-parity.sh` asserts both the concepts and the
byte-currency in CI.

The team coordinates through **artifacts in the repo, not a shared chat**: the
instruction layer + skills, GitHub issues (the only open-work tracker), `handoff` notes + `CHANGELOG.md` and unassembled
`changelog.d/` fragments, and git itself. Keep those honest and the team works
even though the agents never talk to each other.

`setup.sh` links each selected tool its own instruction file and skills. Claude
Code gets `claude/CLAUDE.md` and `claude/skills/` in `~/.claude/`. Codex gets
`codex/AGENTS.md` in `~/.codex/` and `agents/skills/` in `~/.agents/skills/`.
Antigravity gets `antigravity/GEMINI.md`, `agents/skills/` and its own
`antigravity/skills/` in `~/.gemini/config/`. `AGENTPACK.yaml` is a generated
manifest of the Claude skills and agents (`scripts/gen-agentpack.sh`, never edited
by hand); no tool loads its instructions or skills through it.

## Roles

The active session is the conductor: it owns the outcome, dependency order,
integration, verification, authorized delivery, and handoff. Assign other
roles explicitly for the task. Any runtime can conduct or implement; personal
model and operator defaults belong in private preferences.

| Role | Owns |
|------|------|
| **Conductor** | Planning, workstream boundaries, integration, final verification, delivery, and durable records |
| **Implementer** | A bounded change in an owned worktree, with named acceptance criteria and verification |
| **Independent reviewer** | Refutation of the final artifact from a fresh context, with a claim to disprove and exact repro |
| **Runtime/browser verifier** | Exercising the actual flow and reporting observable behavior with runtime evidence |

A fresh context reduces inherited assumptions. It does not establish a different
model lineage. High-risk changes involving authentication, authorization,
secrets, payments, destructive operations, schemas, or public trust boundaries
require a reviewer from a different model family than the implementer. Record
actual reviewer identity evidence before claiming that requirement is satisfied.

A requested model label establishes what was dispatched, not which model served
the run. If actual identity cannot be established, report it as unverified and
obtain the required separate-family review elsewhere. A text-diff review is not
browser or runtime evidence, regardless of the tool or model that produced it.

## The two hard rules

1. **One owner of the working tree at a time.** Multiple agents editing the same
   files make conflicting assumptions about names, signatures, and imports. Give
   each agent its own git worktree, or strictly sequence shared-file edits with a
   lint/test/build between rounds. Parallelize freely only on read-only work
   (review, research) and non-overlapping new files.

2. **Verification is adversarial, never an echo chamber.** Ask a fresh-context
   reviewer to refute the final artifact; use a different model family when
   required above. Assign actual runtime/browser verification when the changed
   behavior needs it. Disagreement is a reason to reproduce and investigate,
   not a vote to break. Re-run any agent claim that contradicts directly
   observable evidence.

Complete simplification, documentation, changelog, and generated-file updates
before affected verification and final review. On a risk surface, also take an
early look at the first complete draft; it does not replace that final review. A push needs no review: one runs
when the user asks or the change is high-risk. When it runs on the committed
change it serves as the final fresh-context review; another identical review is
unnecessary, and any later artifact edit invalidates approval. Repeat affected
checks and review after fixes. A reviewer's exit code is not a verdict: read its
findings.

### Proportional pre-build critique & post-build escalation

- **Pre-build design critique scope:** add independent pre-build design
  critique across selected services (or a fresh-context session/subagent when
  only one runtime is selected, per `setup.sh --show-services`) before
  implementing Tier-3 changes (`>3` files across module boundaries,
  schemas/migrations, or auth/security/gate boundaries); use single-agent
  planning for smaller changes. Pre-build planning scope never exempts a change
  from required post-build specialist or cross-family security reviews.
- **Post-build escalation:** re-run affected checks and
  required reviews after every fix, and verify that all human review threads
  are resolved too. If P0/P1 blockers or unapproved required reviews remain
  unresolved after 2 fix rounds, stop as blocked and escalate to the operator
  rather than merging; once required reviews, human review threads, and CI checks
  are clear, list optional P2/P3 polish in the pull request, file no issues
  for it, and go to the merge decision below.
- **Verification ownership:** never finish with a test suite or required review
  unresolved. Run checks in the foreground; one that needs longer than 10
  minutes may run in the background if you wait for its result. Then commit/push
  or write a blocker handoff before stopping.

## Which review a change gets

- **Ordinary changes:** `/code-review` in Claude Code. Elsewhere, the runtime's
  own read-only review when the user asks for one.
- **Risk surfaces** (auth, payments, secrets, migrations, destructive code):
  `/security-review` plus an independent review from a different model family
  before merge. By default that is `codex review --base origin/main`. Its exit
  code is not a verdict; read the findings. Work that Codex built is reviewed by
  Claude instead. A change of a few lines to a risk surface needs the review,
  not a full plan.
- **After fixing a P0 or P1,** review again.
- **Merge decision:** every pull request gets a review from a separate agent that
  did not write it. That reviewer and an advisor (a second fresh agent on the
  strongest model available, given the diff and the review) each record merge or
  don't merge in the pull request, for its current head. Two yeses are the
  permission to merge once required reviews, human review threads and CI are
  clear. Ask the operator instead when they disagree, when either could not run,
  or when the change has a database migration for a live, heavily used system,
  changes live settings or adds spending.
- **Before merging,** read the GitHub Codex bot's review threads with
  `~/.claude/scripts/codex-threads.sh list --pr N` and fix the real ones. An
  unresolved bot thread does not block a merge by itself; human review threads
  and required reviews do.

If the runtime a review needs is not a selected service, the review is
unavailable, not skipped: say so and stop for the operator.

### Instruction-surface changes (#557)

Changes to the instruction surfaces (`agents/canon/`, `claude/skills/`,
`agents/skills/`, `antigravity/skills/`, `AGENTS*.md`, `CLAUDE.md`,
`GEMINI.md`), CI and git hooks land only after the operator has read the diff.
An agent that is refused such an edit does not retry it another way: the denial
is the answer. It files (or updates) an issue labelled `instruction-surface` with
the exact wording or a patch that passes `git apply --check` against `main`,
plus the verification commands, and moves on. One that is also a security finding
carries the `security` label and lands on its own branch as soon as it is
reviewed.

## Handoff payload

When the conductor hands verification to another agent, the handoff (a `handoff`
note or an issue) carries the **claim to disprove** and the **exact command to
reproduce** — not just "please review." A verifier with a falsifiable target and
a repro is worth three that were asked to nod.

Mechanically:

- **Runtime claims:** assign browser/runtime claims to a working tool that can
  exercise the actual flow and retain inspectable evidence (target, flow,
  expected observable, claim to disprove). Antigravity's `browser-verify` skill
  is one available route; choose by capability rather than runtime name.
- **Verdicts are artifacts:** the verifier persists its verdict (handoff note
  or issue comment; browser evidence under `~/.claude/handoffs/evidence/`)
  before the team acts on it. Output that only reached one terminal is lost.
- **Resume, don't cold-start:** handoff notes carry a "Session continuity"
  section (codex session id, agy conversation id); the receiving agent resumes
  that session when one is listed (`cx resume <id>` or `cxw resume <id>`, `agy --conversation <id>`).

## Dispatch mechanics

Use the active runtime's native agent controls and obey its actual delegation
authorization rules. When applicable user or instruction requirements authorize
agents, assign useful bounded tasks; keep one editing owner per worktree and
sequence overlapping changes. The shared orchestrate runtime contract documents
the supported workflow in `agents/skills/orchestrate/references/runtime-contracts.md`.

When calling a Codex companion from another runtime, use a result-returning
interface and inspect the completed artifact. Resolve installed executable or
plugin paths instead of embedding a cache version. A detached forwarder
without a result channel is not evidence that review completed.

Shipping uses the runtime's own workflow (Claude's `orchestrate` skill, or
Codex's `commit-push-pr` skill). Never bypass hooks, and report a missing review
as missing.

# Claude Autonomous Scripts

Run Claude Code headless on your repos — scheduled or on-demand.

## Quick Start

```bash
# Health check a single repo (read-only, totally safe)
./health-check.sh ~/dev/stringer

# Health check all repos overnight
./overnight.sh

# Deep overnight run (health + tests + issue fixes)
./overnight.sh --deep
```

## Scripts

| Script | What it does | Safety tier | Changes files? |
|--------|-------------|-------------|----------------|
| `health-check.sh` | Repo briefing + dependency audit | Read-only | No |
| `full-review.sh` | Full 3-phase agent pack review | Read-only | No |
| `test-coverage.sh` | Writes tests for uncovered code | Fix (edit + test) | Yes — review with `git diff` |
| `fix-issues.sh` | Picks up GitHub issues, creates fix branches | Commit (edit + commit) | Yes — review branches |
| `overnight.sh` | Orchestrates all of the above across repos | Varies | Depends on flags |
| `review-and-push.sh` | Classifies the committed delta, runs the gate for the **required review lane** (ADR-0008), validates the receipt, and pushes the current branch. Step 2's test command is `REVIEW_TEST_CMD` (empty means unset; whitespace-only is refused, like an empty `.review-test`, rather than reported as a passing run — #519), else the repo-root `.review-test` line, else a sniffed framework — a bun lockfile or `bunfig.toml` runs a declared `package.json` `scripts.test` as `bun run test` and only a bun project declaring none gets `bun test`, with `npm test` the fallback for a package.json and no bun; with none of those it prints a loud banner and records `tests: skipped`, because the receipt attests to a review and never to a test run (#490). The declared command runs under `bash -o pipefail -c` — not `eval`, so it cannot reach the wrapper's own variables, and with `pipefail` because a child shell does not inherit it and `<suite> \| tee log` would otherwise mask a red suite. Tests: `tests/review-and-push.test.sh` | Artifact review + push | Only pushes after validation |
| `run-tests.sh` | Runs this repo's own suites — the same enumeration `check-tests-wired.sh` asserts is wired into CI (`tests/*.test.sh`, `tests/*.test.py`), each suite named by its filename without the `.test.*` suffix; two files deriving one name (`foo.test.sh` beside `foo.test.py`) fail discovery in every mode, naming both, since a name must select exactly one file (#518). `--list` prints the selected names and runs nothing (so `--list --changed` is how the mapping is inspected); positional names run a subset; `--changed [--base <ref>]` runs only the suites this branch's diff can affect, applying every mapping rule to each changed path: it *is* a suite's test file, it is named inside one (so a suite that imports another's fixtures is selected too), it is named inside any tracked non-test file (followed transitively to a fixpoint, so a shared library like `gate-lib.sh` or the root `lib-symlinks.sh` reaches its callers' callers' suites), or its stem names one; a changelog fragment (`changelog.d/*.md`) is test-free, so it selects nothing and never widens the run, and a diff of only fragments runs no suite (no other Markdown is exempt); `--verbose` streams every suite instead of only the failures. Without it, each suite's `PASS`/`FAIL` line prints as the suite finishes and a suite still running prints `… still running: <name> (Ns)` every `RUN_TESTS_HEARTBEAT` seconds (default 30), so a long run is visibly alive (#650). Every suite runs with `GIT_CEILING_DIRECTORIES` extended by the resolved `/tmp`, `/var/tmp` and `$TMPDIR`, so a fixture's Git discovery never reaches a repository at a temp root — such as the `/tmp/.git` Codex's sandbox creates (#621). Selecting nothing is never a green run: an unknown name and an empty `tests/` fail, and an unresolvable base, an empty diff, or *any single* changed path that reaches no suite — a deleted or renamed suite included — widens the run to every suite, since one mappable path must not speak for an unmapped sibling. The walk costs a few seconds per changed path, so a wide diff spends ~a minute deciding before it runs anything. The `*.property.test.py` suites are reported as a named SKIP when Hypothesis is absent — they fail loudly by design, which is right for CI and would make every fresh clone red. Checkers are not run here; CI runs them beside the suites. `.review-test` points `review-and-push.sh` at this script. Tests: `tests/run-tests.test.sh` | Read-only (runs the suites) | No |
| `sync-plugins.sh` | Installs plugins listed in `$DOTFILES_DIR/claude/plugins.txt` that are not yet installed; idempotent. Installs both manifest sections — `[global]` and `[per-project]` (issue #214) — and runs `claude plugin disable --scope user` on each `[per-project]` plugin it installs, because install enables it globally (#720; `setup.sh` §3b does the same through `manifest_per_project_plugins` in `lib-checks.sh`); enablement scoping lives in settings.json `enabledPlugins` and is checked by `PluginDriftCheck.hook.ts`. Installs are user-scope, so both this script's fast path and that hook count user-scope installs only and ignore `--scope project` plugins. Honours the saved agent-service selection (`lib-services.sh`): nothing when Claude Code is deselected, no `*@openai-codex` plugin when Codex is. Sync validates active and removed IDs against setup’s ASCII format, coalesces repeated IDs within a section and refuses IDs listed in both sections. It checks its plan against setup’s scope parser and the saved service filter before calling the CLI. Sync rejects ambiguous Unicode whitespace around directives, NUL bytes and SOH bytes. Unicode comment text, including bracketed notes, is fine. A `# removed: ID` line requests user-scope uninstallation only when the ID is inactive and its services are selected. Python 3 and [the state reader](sync-plugin-state.py) are required to evaluate pending removals and selected per-project entries, even on a fresh machine. Legacy installed records without a scope count as user installs. Selected per-project settings must be booleans when present. Before defaulting to all services, sync requires Python to confirm that the selection is absent. Without Python, global-only installs require a readable saved selection. Run `setup.sh --select-services` to save one. A failed selection lookup stops all plugin actions and reports pending removals. Auto-run by `cc` at launch (pre-exec, so installs apply to the session being started); fast-path exits silently when there's no drift. Tests: `tests/plugin-drift.test.sh` (fast path + drift hook) | Install (calls `claude plugin install` / `disable` / `uninstall`) | No file edits — updates plugin state |
| `link-claude-profile.sh` | Wires a second Claude Code config directory for a second account: links the account-neutral entries (settings, instructions, skills, agents, plugins, `projects/`, `file-history/`, and the `todos/` and `tasks/` session sidecars; `session-env/` stays per account) to `~/.claude` and copies user-scope MCP servers from `~/.claude.json`. Never overwrites a real file, populated directory or foreign link — it reports and exits 1. `--check` reports without writing. Run by `ccw` before every launch. Tests: `tests/claude-profile.test.sh` | Install (creates symlinks) | Only inside the profile directory |
| `check-doc-truth.sh` | Checks coverage, history banners, links and banned patterns against verified worktree files. Before vendoring the standalone script, provision Bash, Python, Git and grep on developer machines and CI runners. See the script header for minimum versions and [ADR 0011](../../docs/adr/0011-doc-truth-inputs.md) for migration and size limits. Run `tests/doc-truth.test.sh` to exercise the checker and isolated input fixtures. | Read-only | No |
| `gen-instruction-files.sh` | Builds the global instruction files — its own `TARGET` map is the authoritative list, currently the three local ones plus the root `AGENTS.md` cloud-agent brief — from the canonical sources in `agents/canon/` (ADR 0007) — shared rule blocks in `CANON.md`, per-tool voice in `fragments/`. `--check` verifies the committed artifacts are byte-current (run in CI via `check-agent-parity.sh`). Tests: `tests/agent-parity.test.sh` | Build (writes the three generated files) | Yes — regenerates committed artifacts |
| `gen-agentpack.sh` | Generates `claude/AGENTPACK.yaml` (the AgentPack manifest) from the live frontmatter of `claude/skills/*/SKILL.md` and `claude/agents/*.md` plus the hand-maintained fragment `claude/agentpack-meta.json`, so the manifest can't drift from the source (issue #207). `--check` (run in CI) exits 1 if the committed manifest is stale | Generate | Yes — rewrites `claude/AGENTPACK.yaml` |
| `check-tests-wired.sh` | Fails when a test file under `claude/scripts/tests/` or `codex/tests/` is run by no workflow: every enumerated path must appear in `ci.yml` or `smoke-install.yml` with YAML comments stripped, or in a test file those workflows already run (one level of transitivity). `OPT_OUT` lists the tests that cannot run in CI, each with its reason. Runs in the `checks` shards. Tests: `tests/check-tests-wired.test.sh` | Read-only | No |
| `check-agent-parity.sh` | Two guards on the generated instruction files (ADR 0007). Concept parity: every canonical rule in its own `RULES` list must be present in all of `claude/CLAUDE.md`, `codex/AGENTS.md`, and `antigravity/GEMINI.md`, matched by a rule-shaped regex rather than a bare keyword, so three different voices can express the same rule. Currency: it runs `gen-instruction-files.sh --check`, so a hand-edit to any generated target fails the build. Runs in the `checks` shards, step `agent-parity (self-test + checker)`. Tests: `tests/agent-parity.test.sh` | Read-only | No |
| `check-skill-parity.sh` | The skill-layer drift guards: every `N slash commands` / `N-agent` / `N specialized` claim in the root `README.md` must match the real number of dirs under `claude/skills/` and files under `claude/agents/` (every occurrence, not the first); the Claude and shared-agent changelog/handoff skills must emit the same section headings, or cross-tool session resume breaks; `CLAUDE-GUIDE.md`'s slash-command table must list exactly the shipped skill dirs; and every skill dir under `claude/skills/` and `agents/skills/` must have a disposition row in `agents/skill-coverage.tsv` (`shared`, `claude-only`, or `agent-only`) — no duplicate, missing, or stale names, the dirs the scope implies, and a rationale for every runtime-specific skill. Also invokes `check-workflow-invariants.py`. Runs in the `checks` shards, step `skill-parity (self-test + checker)`. Tests: `tests/skill-parity.test.sh` | Read-only | No |
| `check-workflow-invariants.py` | Asserts the declared semantic anchors — small, reviewable regexes rather than whole-file hashes — in each runtime's shared workflow body, and holds that frontmatter and HTML comments cannot satisfy an instruction. Reaches CI through `check-skill-parity.sh`, which invokes it; its own fixtures run in the `checks` shards, step `capability and workflow contracts`. Tests: `tests/workflow-invariants.test.py` | Read-only | No |
| `check-capability-parity.py` | Validates the capability dispositions and read-only probes without launching a runtime or a hook; `--live-home` additionally reports installed-provider drift and unmodeled skill directories as advisory JSON. Presence or configuration is never taken as proof of runtime execution or hook trust. Runs in the `checks` shards, step `capability and workflow contracts`. Tests: `tests/capability-parity.test.py` | Read-only | No |
| `check-doc-refs.sh` | Fails when a tracked Markdown doc references a hook or skill *path* that is not on disk: `<Word>.hook.ts` / `<Word>.hook.sh` must exist under `claude/hooks/`, and a `(claude\|codex\|agents\|antigravity)/skills/<name>/` form must be a real directory — and when a relative Markdown link (`[text](path)`) in a tracked doc resolves to nothing on disk, which is why an otherwise unrelated documentation edit can trip this step; external URLs, in-page anchors, and placeholder targets are skipped, code blocks and inline code are stripped first, and the docs allowlisted in the script (`CHANGELOG.md` and its `docs/changelog/` archives, `SECURITY_FINDINGS_*.md`, `Plans/`, `docs/adr/`) may name removed files on purpose and are exempt from every check. Scope is otherwise deliberately narrow — a bare slash-command like `/clear` is not treated as a skill path, since many are Claude built-ins rather than repo dirs. Runs in the `checks` shards, step `doc-refs (self-test + checker)`. Tests: `tests/doc-refs.test.sh` | Read-only | No |
| `resolve-changelog.py` | The standard fix for a DIRTY `CHANGELOG.md` head (#561), now needed only for a branch that still edits `CHANGELOG.md` directly — new entries are `assemble-changelog.sh` fragments: after `git merge origin/main` stops on the changelog because two PRs each prepended a dated section, it keeps both sides' sections with origin's (merged first) on top and ours below, editing no entry text. It does not trust git's hunk boundaries: it reads the three versions from git's index stages (base, ours, theirs), or from diff3 markers outside a merge, splits them into `## ` sections, and treats the identical trailing run of ours and theirs as shared history. It refuses, leaving the file untouched, unless that is provably a prepend: the merge base must equal that history with the same text above it, and no heading may appear in both sides' new sections. Plain two-way markers with no merge base are refused, since they cannot prove a prepend. Merge, do not rebase (a rebase swaps the sides). `--check` reports without writing; re-running on a resolved file is a no-op. `CHANGELOG.md` itself holds the current quarter; older quarters are HISTORICAL files under `docs/changelog/`. Tests: `tests/resolve-changelog.test.py`, run in CI through `tests/doc-refs.test.sh` | Fix (edits `CHANGELOG.md`) | Yes — review with `git diff`, then stage it |
| `assemble-changelog.sh` | Validates per-PR changelog fragments (#626); check-only, and it never writes — the name is historical, from a fold mode removed in #661. A PR never edits `CHANGELOG.md`; it adds one fragment file under `changelog.d/` — named by convention after the branch with `/` turned to `-`, though any name of letters, digits, `.`, `_` and `-` ending in `.md` is valid (checked as a whole string, so an embedded newline is refused, and no two names may differ only in case), since two branches can share a slug — holding its entry exactly as it will read there. Two open PRs then never touch the same lines, which is what made every merge to `main` force a conflict and a full re-gate on every other PR — and the both-sides-prepended head `resolve-changelog.py` refuses. Every fragment line is allowlisted by how it starts, so the parsed surface is finite: blank; a `## YYYY-MM-DD — TYPE(SCOPE)?: SUMMARY` heading at column 0 with single spaces and no tab, the type from the set `check-commit-format.sh` enforces and the summary holding no `[` `]` `&` (a link or entity can render as nothing) and at least one letter or digit, each entry needing at least one bullet; a `### ` subsection; a bullet (`- ` or `* ` indented 0–3 spaces); or a continuation indented 2+ spaces. Bullet and continuation text may not start with `<` `>` `|` `#` `=` — as written or after stripping every leading list prefix (whitespace, `- ` `* ` `+ ` and `1. ` `1) ` markers), so a `>` behind a nested list marker is refused rather than stripped — or be only `-` `*` `_` `=` `:` `|` characters (a thematic break, setext underline or table delimiter row). No line may contain, anywhere: `<!--`, `-->`, a triple backtick or `~~~`; `<` followed by a letter, `/`, `!` or `?` (inline HTML, refused even inside inline code, so placeholders are written `NAME`, not in angle brackets); `]:` (a link reference definition renders as nothing); or a control byte other than tab (#664). Inline code is otherwise fine. Several `## ` entries may share a fragment. `--check` refuses a line of any other shape (one message names the allowed shapes), a bad heading or date, an entry without a bullet, content before the first heading, a tab in a heading line, the same `##` heading twice among the pending fragments (in one file or two), CRLF, a non-`.md` or non-slug file in `changelog.d/`, a symlinked or unreadable `changelog.d/` or `CHANGELOG.md`, an unreadable fragment, a heading that is already an exact line anywhere in `CHANGELOG.md` (folded once already; a false match only refuses), a missing `CHANGELOG.md` or one whose line 1 is not the `# ` title, and a region above its first `## ` line holding anything but blank lines, that one title and the script's own pointer lines (constants `POINTER_1` / `POINTER_2`) verbatim; nothing below that line is read as Markdown. It is a pure content validator: it reads the working tree (the current directory, or `--root DIR`), runs no git and writes nothing; with no `--check` it prints usage and exits 2. The PR scope rule — a PR adds at most one fragment, modifies or renames none already on `main`, and adds no `## ` entry to `CHANGELOG.md` alongside one — needs the PR's diff, so it is not part of this script: the required `doc-truth` job in `ci.yml` enforces it on pull requests, in its step `Changelog fragments (PR scope)`. Folding is a reviewed manual step at release or handoff time, in a `docs: fold changelog fragments` PR: copy each fragment's entries above `CHANGELOG.md`'s first `## ` entry, newest date first, then `git rm` the fragments. It is not a bot push to `main`, because `main`'s required status checks refuse a commit that has not run them and a `GITHUB_TOKEN` push would never start them. Run `--check` before pushing a fragment. CI runs the content check in the `doc-truth` job, step `Changelog fragments (content check)`, and also through `tests/doc-refs.test.sh` (the script's self-test plus `--check` on the checkout's own fragments). Bash 3.2-safe, no `fd`/`rg`. Tests: `tests/assemble-changelog.test.sh`, run in CI through `tests/doc-refs.test.sh` | Read-only | No |
| `check-no-personal-data.sh` | Public-repo leak guard: fails when a *tracked* file carries a machine-specific home path embedding a real local username (`/home/<name>/…`, `/Users/<name>/…`, `C:\Users\<name>\…`). The backstop for a stray `git config --global` write, which lands in the tracked `.gitconfig` — real paths belong in the untracked `.gitconfig.local`. Runs in the `checks` shards, step `no-personal-data (self-test + checker)`. Tests: `tests/no-personal-data.test.sh` | Read-only | No |
| `check-install-integrity.sh` | Two static fresh-clone guards, promoted from discipline into CI; no install is performed. Exec bits: every tracked `*.sh` with a shebang must be mode 100755 in the git index, because `core.fileMode=false` locally lets a 100644 script be committed and any `[ -x … ]` guard then skips it silently. Marketplace arms: every `@marketplace` in `claude/plugins.txt` needs a matching registration arm in `setup.sh`. Runs in the `checks` shards, step `install-integrity (self-test + checker)`. Tests: `tests/install-integrity.test.sh` | Read-only | No |
| `check-commit-format.sh` | Conventional-commit lint over the commits a pull request adds — the backstop the `conventional-commit.sh` hook cannot be, since that binds only inside a Claude session and not to a commit made with `--no-verify` or outside Claude. Validates each subject as `type(scope)?!?: description` against the enforced type set; merge commits and revert auto-messages are skipped. Runs in the `commit-format` job on pull requests only, step `Lint PR commit messages (conventional commits)`. Tests: `tests/commit-format.test.sh` | Read-only | No |
| `check-ci-efficiency.py` | Advisory audit for the CI cost standard (the full suite runs once per merge, every other run is cheap), not a gate: a finding is a lead and a clean result proves nothing, since GitHub evaluates these settings at run time (the script header lists the known blind spots). Read-only and offline, it parses the YAML (needs PyYAML; exit 3 without it) and reports a checkout where it cannot confirm that a `pull_request` workflow cancels a superseded run (it recognises a short list of `concurrency` forms and reports the rest instead of guessing), or whose `.github/dependabot.yml` has an `updates` entry with no routine grouping. `--all DIR` audits every git checkout directly in `DIR`. `pull_request_target` workflows are not judged. A workflow that must not cancel carries a `# ci-efficiency: no-cancel — reason` line. Path-selected jobs, repeat runs on the default branch and merge queues are per-repo design decisions it does not judge. |
| `check-hooks-wired.sh` | Warns when a hook file under `claude/hooks/` is not named among the live `~/.claude/settings.json` hook commands — the wiring lives in the private `claude-memory` repo, which is how every documented hook once went inert with nothing to catch it. It also checks the event a hook must be registered on where the filename alone is not enough (`EVENT_WIRING`: `PluginDriftCheck.hook.ts` on both `SessionStart`, for install drift and the full scan, and `UserPromptSubmit`, for its mid-session rescan, #618). Advisory: exit 0 unless `--strict`. Not run in CI, which cannot see private settings; it is a local guard, run at every `cc` launch via `check-claude.sh`. CI checks the public template instead (`tests/settings-example.test.sh`). A hook the live settings omit is not reported when `claude/settings-optout.txt` lists it, unless the live settings file sets `"env": {"CHECK_HOOKS_REQUIRE_ALL": "1"}` (a full private setup does), which requires every hook; the key is read from the file, never the process environment. `setup.sh`'s summary warning runs this same check | Read-only | No |
| `check-skill-refs.sh` | Warns when orchestrate's `SKILL.md`, `claude/CLAUDE.md`, `claude/MULTI-AGENT.md` or CLAUDE-GUIDE's "The Workflow" section tells the model to run a skill (`/name`, or "the `name` skill") that is neither a `claude/skills/` dir nor a bundled skill or built-in command, or that is `"off"` in `skillOverrides`; a ref hedged with "if available" or "where enabled" on its line or the next is exempt. It reads the live `~/.claude/settings.json`, which lives in the private `claude-memory` repo, so it is a local guard run at every `cc` launch via `check-claude.sh`, not in CI (CI runs its self-test). Advisory: exit 0 unless `--strict` (`--quiet` drops the success line), and a skip when `jq` or the settings file is missing | Read-only | No |
| `check-deployed-orphans.sh` | Sweeps the *deployed* `~/.claude` for regular files left behind by a decommissioned integration — the debris `check-claude.sh`'s symlink audit never looks at (ADR 0002 removed PAI, yet its hook framework survived as regular files). `--strict` turns the report into a failure. The checker itself is not run in CI, which has no live `~/.claude`; run it by hand. Its fixtures point it at throwaway dirs and do run, in the `checks` shards, step `deployed-orphans (self-test)`. Tests: `tests/deployed-orphans.test.sh` | Read-only | No |
| `harvest-codex-comments.sh` | Turns the GitHub Codex bot's inline review comments on a PR into **one issue per PR** (#556), titled `Codex review of #<n>: <PR title>`: a checklist with one item per comment carrying its priority badge, `path:line`, link, and the full comment body (no body it writes exceeds a budget under GitHub's body-size limit: an item that does not fit whole drops its quoted text, and items that fit in neither form go to a `(continued)` issue carrying the same PR marker). Dedup reads one REST prefetch of every issue body (shared with the review gate via `gate-lib.sh`): a `codex-review-pr` marker finds the PR's newest issue in any state, and new comments are **appended to its body** — re-read just before the edit, so ticked boxes survive and a comment a concurrent run already appended is not added again; a closed issue is reopened — rather than filed again; a per-comment `codex-comment-id` marker keeps any comment, including one tracked by a legacy per-comment issue, from being added twice. Appending edits the body, not an issue comment, because the prefetch reads bodies only. Outdated and resolved comments are skipped (#159). Applies `codex-finding`, plus `instruction-surface` when a comment's path matches the Codex gate's self-review guard, shared through `gate-lib.sh` (#557); a create rejected over labels retries with `codex-finding` alone before dropping labels, and every run re-checks both labels on every issue carrying the PR marker (continuations included), so a failed label write is repaired later. Runs from `.github/workflows/harvest-codex-comments.yml` at PR close (#555) and again on each review the bot submits after the merge (#617), for merged same-repo PRs only, under `GITHUB_TOKEN`, failing the run when a write fails; fork PRs are harvested by running the script by hand. It also runs early from the `PreMergeCodexHarvest.hook.sh` hook; the markers make every pair of runs idempotent. `--dry-run` writes nothing. Always exits 0. Tests: `tests/harvest-codex-comments.test.py` (also covers the hook's `--auto` note) | Issue writes (create, or edit one body) | No |
| `codex-threads.sh` | Lists the GitHub Codex bot's unresolved PR review threads (`list --pr N`, or `--merged-since YYYY-MM-DD` across merged PRs) as TSV: PR, thread id, `path:line`, priority, outdated flag, title, link. Closes one out with `resolve --thread ID --reply TEXT`, which replies first and then resolves, and refuses an empty reply or a thread the bot did not open. Use it to answer each bot finding before merge, since the `codex-review` ruleset requires resolved threads. Resolving a PR's last bot thread also starts `codex-findings.yml`, which clears the PR's `codex-findings` label (GitHub has no workflow trigger for a resolved thread). Tests for that workflow's embedded labelling script: `tests/codex-findings-label.test.sh`. A failed or truncated read exits 1 rather than printing a partial list. Tests: `tests/codex-threads.test.sh` | Thread reply and resolve (`resolve` only) | No |
| `fleet-codex-review.sh` | Rolls the `codex-review` merge hold (`.github/workflows/codex-review.yml`) and the `codex-findings` label workflow (`.github/workflows/codex-findings.yml`) out across the fleet: per repo it either opens a PR carrying whichever canonical workflows are missing or out of date (auto-merge on) or, once both are current on the default branch, creates a dedicated `codex-review` ruleset requiring the `codex-review` status and resolved review threads, then starts a `workflow_dispatch` run that evaluates every open PR. Never creates the ruleset first, since a required status nothing posts would hold every PR; never force-resets a leftover rollout branch. Repo lists `ENFORCE` / `ADVISORY` live in the script (advisory repos still take direct pushes, so they get the workflow only). `--check` (default) writes nothing; re-run `--apply` after each rollout PR merges. Tests: `tests/fleet-codex-review.test.sh`; the workflow's embedded status script: `tests/codex-review-status.test.sh` | Branch, file, PR and ruleset writes on other repos (`--apply` only) | No |

### Test suites

Every suite in `tests/` is wired into `.github/workflows/ci.yml`, where the
`checks` context is an aggregator over four parallel shards
(`checks (receipts|gates|runtime|checkers)`) grouped so the four slowest suites
never queue behind each other (#472). Locally, `run-tests.sh` runs the same
enumeration — `run-tests.sh --list`, `run-tests.sh <name>…`, or
`run-tests.sh --changed` — and `.review-test` points `review-and-push.sh` at it.
Beyond the per-script suites named in the table above:

| Suite | What it pins |
| --- | --- |
| `tests/review-multipart.property.test.py` | Hypothesis properties for the fragment splitter: fragments rejoin to the original, none exceeds the UTF-8 byte bound, none is empty, each is a contiguous byte slice of the packet, and a bound too small for one character fails closed |
| `tests/review-receipt.property.test.py` | Hypothesis properties for `classify_tier` against an independently written oracle — a risk token or glob, an active file mode, a diff over either captured ceiling (lines or bytes), a policy missing the byte ceiling, or an unenumerable path list can never reach tier 1 — plus single-leaf receipt tampering refused by `check` |
| `tests/setup-fuzz-layouts.test.sh` | Seeded fuzzer over `setup.sh --yes --dry-run`: pseudo-random `$HOME` layouts (`.bashrc`, `.gitconfig`, `.claude`, `~/.agents/skills`, dangling links, a bun stub, `~/.codex`) each asserted byte-identical before and after. `SEED` reproduces a run and is printed on failure; `LAYOUTS` sets the count |
| `tests/launcher-regressions.test.py` | Runs setup in a temporary home and checks that the first Claude CLI invocation sees the public settings template when there is no private bootstrap (#776) |
| `tests/settings-example.test.sh` | The public counterpart of `check-hooks-wired.sh`: every `claude/hooks/*` file is registered in `claude/settings.example.json` unless `claude/settings-optout.txt` names it with a reason, nothing registered is missing, `check-hooks-wired.sh --strict` passes on the template yet still flags a hook missing that the list does not name, every command survives a `$HOME` with spaces, `statusLine` runs `statusline.sh`, the template holds no private keys, the symlink pass never links it, the README `bootstrap.sh` recipe's `--check` is read-only, and `setup.sh`'s `seed_claude_settings` creates `~/.claude/settings.json` once, never overwrites one, and only previews under `--dry-run` (#588). Run from `setup-dry-run.test.sh` |
| `tests/statusline.test.sh` | `claude/statusline.sh` renders both lines and its ledger row under the default bash, `bash --posix`, and `$STATUSLINE_BASH3` when it names a bash 3.x (skipped when unset; the settings template runs the script with `bash`, which is 3.2 on macOS); plus a static scan for bash 4+ builtins. Run from `setup-dry-run.test.sh`, and with `$STATUSLINE_BASH3` set to the real bash 3.2.57 build in the `doc-truth (bash 3.2)` job |
| `tests/hook-guards.test.sh` | Command parsing in the PreToolUse Bash hooks: `conventional-commit.sh` extracts without `grep -P` (a shim rejects it), reads multi-line and blank-leading heredoc messages, and fails closed on an unreadable one; `worktree-guard.sh` blocks a branch switch anywhere in a compound command in a contended primary checkout, quoted options and separators included, while `git worktree` commands without a branch-op word and a `--` pathspec stay allowed; `PreMergeCodexHarvest.hook.sh` runs the harvester only for a command that starts with the merge command. Run from `setup-dry-run.test.sh` |
| `tests/check-skill-refs.test.sh` | `check-skill-refs.sh` against a fixture repo and a temp `HOME`: an unhedged ref to an `"off"` skill fails `--strict`, the same ref hedged with "if available" or "where enabled" passes, paths, URLs, `changelog.d/` and `3/5` are not refs, a missing skill is flagged and an existing one is not, and a missing `settings.json` skips with exit 0 |
| `tests/lib-snapshot.sh` | Not a suite — the shared full-fidelity directory snapshot (every path, file hash, and symlink target) sourced by `setup-dry-run.test.sh` and `setup-fuzz-layouts.test.sh` so both compare identically |

Hypothesis is pinned in `tests/requirements-property.txt` and installed by the
`property tests` CI step. The property suites import it unconditionally and exit
with the install command rather than skipping, so a missing dependency cannot
turn into silent zero coverage.

## Large review requests

The Codex gate sends oversized requests as contiguous direct-input parts in one
native read-only session. Parts are bounded by UTF-8 bytes rather than
characters and never split a character, so a non-ASCII request cannot produce a
fragment several times the intended size. Intermediate acknowledgments cannot
authorize a push.
The helper `review-multipart.py` verifies native persisted inputs, rejects
compaction, requires every native turn to record the read-only sandbox with
`approval_policy` `never` (so the model could not escalate out of it, #651), and
checks the observed model window against the native bundled catalog. Larger context is scoped to the same model's supported capacity. Missing
or changed history, unsupported CLI metadata, and incomplete reviews fail closed.
The normal setup links the helper alongside the gate; install them together.
Gate or helper changes require independent review outside the configured gates.

## The Morning Workflow

After an overnight run, you don't read every diff. You run:

```bash
# Review and push one repo (prompts before pushing)
./review-and-push.sh ~/dev/stringer

# Review and push all repos
for repo in ~/dev/beacon ~/dev/stringer ~/dev/smss; do
  ./review-and-push.sh "$repo"
done

# Auto-push after tests, the required review gate, and receipt validation
./review-and-push.sh ~/dev/stringer --auto-push
```

What `review-and-push.sh` does:

1. Requires a clean non-default branch, then pins the current commit.
2. Runs the declared test command and stops on failure. The command comes from
   `REVIEW_TEST_CMD`, else a `.review-test` line at the repo root, else a
   sniffed framework; when nothing declares one the step says so loudly and
   prints `tests: skipped` so a PR body cannot imply the receipt covers tests
   (#490). In this repo `.review-test` runs `claude/scripts/run-tests.sh`.
3. Classifies the committed artifact with `review-receipt.py lane` and runs the
   gate for the **required lane** with `--require --committed` (ADR-0008). A
   tier-1 diff dispatches no gate: the wrapper records the exemption receipt
   itself, so a docs-only push never depends on a reviewer's size limits (#482).
4. Prompts for confirmation, unless `--auto-push` was selected. A caller may
   pipe the answer in. End of input at the prompt (stdin from `/dev/null` in an
   agent or background run, or Ctrl-D) means nobody can confirm, so it prints
   `approved but not pushed: ...; re-run with --auto-push, or push <sha>
   yourself` and exits 4 (#628).
5. Validates the receipt after confirmation, immediately before push, naming the
   lane it dispatched. That enforces the diff's lane requirement and also
   requires the review this run performed to still be approved.
6. Pushes the reviewed commit to the current branch with an explicit refspec.

Exit status: `0` pushed, or declined at the prompt; `1` refused or failed
(including an Antigravity exit 3 that `REVIEW_LANE_FALLBACK=block` or an
unavailable Codex lane will not fall back from); `2` a blocking verdict; `3`
the gate that ran last could not run; `4` approved but not pushed, because
input ended at the confirmation prompt and there was no `--auto-push`.

Blocking findings, failed reviewer execution, and missing or stale receipts
prevent pushing. Gate exit 0 alone does not prove a review completed: explicit
tier/no-diff exemptions are reported separately from successful reviews.
Changing the artifact invalidates approval and requires affected verification
and review again. The wrapper requires the pinned commit to remain current
through tests, review, and confirmation. Staged, unstaged, and untracked changes
stop the wrapper before testing and at each later checkpoint, so verification
cannot rely on uncommitted fixes. Index flags that hide tracked changes also
require separate inspection before shipping. Where `core.fileMode` is `false`,
executable-bit changes never reach `git status`, so tracked file modes are
compared against the index directly and a mismatch stops the wrapper the same
way; record the intended mode with `git update-index --chmod=+x` (or `-x`)
before shipping. Inherited repository, index, object, and configuration routing
(`GIT_DIR`, `GIT_WORK_TREE`, `GIT_INDEX_FILE`, `GIT_CONFIG*`, and the rest of
that family) is refused outright before any repository is inspected, because a
routed checkout can answer every checkpoint while the tests run somewhere else.
Ordinary ignored dependencies and
test artifacts remain supported. `--auto-push` removes the prompt, not the checks. The pre-push
hook runs only the secret scan and asks for no receipt, so a plain `git push`
needs no review; the receipt checks here belong to this wrapper. For a PR
explicitly targeting a nondefault base, run the gate and receipt check with
`--base <ref>`.
The selected remote must have exactly one nonempty configured push URL, or
one nonempty configured fetch URL when no push URL is set. Empty or multiple
values are rejected even when Git normalizes them to a single destination.
The wrapper rejects resolved destinations that name another remote or would
be transformed by another URL rewrite; use a direct destination in that case.
It requires Git protocol v2 with server-option support to inspect branch aliases
and rejects advertised symbolic destination refs. An unadvertised destination
must have no resolved object when the push occurs, so it cannot overwrite an
existing branch. Git cannot distinguish an absent ref from a hidden dangling
alias: such an alias may create its missing nondefault target. These checks
cannot guard server-side ref changes after validation.
It selects the branch's `pushRemote`, then `remote.pushDefault`, then the
branch's fetch remote, falling back to `origin` when none is configured.
Committed scope keeps unrelated working changes out of the push review even
when the fetch upstream is current and the selected push fork is behind.
Dirty instruction surfaces still block committed review. An explicit
`--uncommitted` review includes ignored instruction files in its review target.
An ignored `__pycache__` beside a skill or agent script counts too (#581): a
`.pyc` can carry code its `.py` does not, and nothing short of recompiling
proves they match. `run-tests.sh` writes no bytecode (#633); set
`PYTHONDONTWRITEBYTECODE=1` when running such scripts by hand.
It covers both staged changes and later workspace edits.
Text diffs preserve physical lines, including embedded control characters,
and quote filenames in their headers.
Instruction coverage includes shared skill bundles and canonical sources under
`agents/skills/` and `agents/canon/`, Claude skill and agent sources under
`claude/skills/` and `claude/agents/`, and the Claude AgentPack manifest,
metadata, and policy files. The prompt scripts listed in
`review-receipt.py` under `source_instruction` also count as review inputs.
Source ancestor entries (`agents`, `claude`, and
`claude/scripts`) and the Codex output schema are also review inputs, including
when modified outside the committed delta. Ignored references inside these bundles remain
bound to the receipt; ordinary documentation outside them keeps its usual policy.
Instruction checks recognize Git-managed CRLF text conversion for regular files
and sparse checkout omissions while retaining raw workspace hashes.
Automatic text conversion respects Git's binary classification; explicitly
forced text conversion retains Git's configured behavior.
Known ignored agent runtime credentials and state are excluded from instruction
discovery. Named instruction files inside runtime directories remain covered.
A directory Git refuses to descend into is reported as one trailing-slash entry,
and a hand-made `.git` earns that treatment, so every such boundary in the
ignored sweep is inspected rather than judged by its own name (#496): one of this
repository's own registered worktrees is dropped, a real repository is allowed
only when its own listing — tracked and untracked, without honouring its
`.gitignore` — holds no instruction path, no further boundary and **no gitlink**,
and anything else refuses. The gitlink case is why that listing is read with
`--stage`: a populated tracked submodule inside such a repository is printed as
one bare path with no trailing slash and its contents are never enumerated, so
only its mode `160000` distinguishes a whole unchecked tree from an ordinary
file. A path listed as a file where the working tree holds a directory is refused
on the same grounds. A visible (non-ignored) boundary keeps failing closed in the
snapshot itself.
Recognized runtime artifacts explicitly included in the review target block
review before their contents can reach a reviewer. These filename and directory
rules are not a general secret scanner.

Receipts live in the worktree's Git metadata, outside tracked files. They are
local evidence, not signatures against the filesystem owner. The checker
uses artifact identity and attempt tokens for freshness; clock adjustments
do not invalidate a completed review. It requires the outgoing commit to be
that worktree's current HEAD and rejects submodules and non-UTF-8 review content.
An unchanged canonical instruction link such as `AGENTS.md -> CLAUDE.md` is
supported when it takes one relative hop to a tracked regular instruction file
inside the repository. Link and target must match the review base, HEAD, index
and working tree; the receipt binds both identities and contents. Absolute,
external, chained, dangling, sparse, directory or untracked targets are unsupported.
This includes directory links that redirect installed skill or gate sources;
an instruction-diff override does not bypass snapshot restrictions.
Changing a canonical link or target requires separate instruction review until
the gate can follow aliases in its self-review policy. Installed global links
outside the repository are unaffected. Ordinary leaf symlinks remain
reviewable as link text. Review another branch in its own worktree; resolve
unsupported content explicitly before shipping.
Reviewer dispatch information and observed identity are recorded separately.
The configured docs-only size limit is captured with the review policy and
checked again when its exemption is completed or used for shipping.
Classification and exemption validation use the same policy implementation.
Passive filename filters retain instruction files, executable files, and
symlinks, including staged executable modes when `core.filemode` is disabled.
Documentation exemptions require nonexecutable regular files with
recognized documentation names.
No-diff exemptions also validate the changed paths; an empty patch cannot
exempt an active path. Review path selection uses a fixed literal policy,
and repository and worktree paths retain their exact whitespace.

## Safety Tiers

### Codex review runtime

The Codex gate honors `CODEX_GATE_BIN` when explicitly set. Otherwise it probes
`~/.codex/packages/standalone/current/bin/codex`, then the root-level
`~/.codex/packages/standalone/current/codex`, before falling back to `PATH`.
Set `CODEX_GATE_BIN=codex` to deliberately select the
executable on `PATH`. The receipt records the executable used by that run.

The gate runs Codex in the foreground and validates its exit status, structured
result, and artifact receipt. Native Codex handles terminal cancellation and
its tool processes. Send cancellation to the foreground job; a signal sent
only to the Bash wrapper may wait until the current command returns. Observed
cancellation retires the current attempt's approval, including during receipt
creation. It does not revoke a newer attempt's receipt. Blocking findings
still apply to the reviewed artifact even if the attempt was superseded.
Exit 2 is only ever an exit a gate chose (#515). Bash 5.2 can fail to run a
signal handler when the signal lands while it re-parses a command substitution
(fixed in bash 5.3), and the shell then ends with status 2 by itself. Each gate's
EXIT handler catches a status 2 that no `exit` command produced: the Codex gate
ends it as a cancellation (exit 3, attempt retired), the Antigravity gate exits
1, and either still exits 2 when the reviewer's output already carries a
verdict. Where bash is not checking command status (a condition, a `set +e`
region) the same signal is dropped and the gate runs on to its verdict.

The gate provides no hard execution deadline or detached-process containment.
Unattended jobs that require those guarantees must obtain them from their
execution host. An explicitly set `CODEX_GATE_TIMEOUT` is rejected so it cannot
silently imply a deadline. Offline fixtures run in required Linux CI and the
[native macOS portability workflow](../../.github/workflows/smoke-install.yml).
Failures report a diagnostic hint and a private temporary log path without
printing raw reviewer stderr, which may contain reviewed content. Inspect that
log when needed and keep it out of repositories.

### Review lanes (ADR-0008)

One classifier names the lane, and the receipt carries the answer, so the lane
requirement is enforced at the push boundary rather than by whichever gate
someone chose to run.

| Subcommand | What it does |
|---|---|
| `review-receipt.py lane --repo . --scope committed [--clean-worktree] [--base <ref>]` | Read-only. Prints `{tier, reason, risk_paths, required_lane}` and **mints nothing** — no receipt, no attempt marker, no run directory, so asking cannot invalidate an approval already in hand. `--clean-worktree` (requires `--scope committed`) classifies from committed Git objects only so repos with untracked `.claude/settings.json` or `.env*` can route cleanly |
| `review-receipt.py check --repo . --head <sha> [--base <ref>]` | Validates shipping evidence. The re-capture uses the base commit pinned when the review began, and the receipt must cover the current merge base of HEAD and the base. A base tip that moved on, for example because a sibling merged, therefore does not void it; a changed HEAD, tree or merge base does (#680). Recomputes the classification on the re-captured patch, refuses a mismatch, and refuses a receipt whose lane ranks below the requirement. Checking by hand, run it with **no** `--reviewer` — it enforces the lane requirement without your needing to know which lane ran. Naming a lane additionally requires that lane's own receipt to be current, which is why `review-and-push.sh` names the lane it dispatched. A receipt minted under `--clean-worktree` binds to pure Git objects (`head`, `tree`, `base`, patch digests, `changed_paths`, `changed_modes`, committed `instruction_links`) rather than caller-worktree hashes |
| `review-receipt.py stats --repo . [--since-days N]` | Lane × outcome counts from `<git-dir>/review-receipts/ledger.jsonl`, plus how often the Antigravity lane degraded to Codex |
| `review-receipt.py capture --repo . --scope <s> --reviewer <lane> [--receipt-repo <dir>] [--base <ref>]` | The gates' snapshot step. Opens this lane's attempt (retiring only this lane's receipt) and prints the run directory; touches no other lane (#499). `--receipt-repo` requires `--scope committed` and a distinct owned clean worktree sharing the same `git-common-dir` (supporting linked worktrees and `git init --separate-git-dir` primary checkouts) and pinned `HEAD`: the gate rejects inherited Git routing overrides, materializes `HEAD` from raw Git objects into the detached worktree (with explicit per-worktree `GIT_INDEX_FILE`, rejecting escaping symlinks, and without running Git smudge filters or hooks), and captures from the clean worktree while receipts, attempt markers, blocks, retained outputs, and ledger entries land in `<receipt-repo>`'s git-dir (live installed reviewer/gate surfaces resolving inside `<receipt-repo>`, including `CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `AGENTS.override.md`, nested skill/rule links, and the selected reviewer executable, must still be clean) |
| `review-receipt.py claim --snapshot <run>/snapshot.json` | The gates' commitment step, called once a gate can reach a verdict. Retires every other lane's receipt and attempt, then marks this attempt claimed, which `complete` requires. A superseded claim refuses and retires all lanes unless the Codex gate has positively verified a clean result or an exemption and supplied `--known-clean` |
| `review-receipt.py begin …` | Backward-compatible `capture` then `claim`, same arguments as `capture` |
| `review-receipt.py block --snapshot <run>/snapshot.json` | The gates' blocking-verdict step (#573). Records a durable marker for the snapshot's artifact (base, head, scope, patch digest), stamped with the verdict time. Needs no live, claimed or unsuperseded attempt |

`required_lane` is one of `any` (tier-1 docs diff — an exemption receipt from
either lane ships it, whether a gate's tier valve or `review-and-push.sh`
recorded it), `antigravity` (ordinary tier-2 work — the default lane), or
`codex` (a risk surface, an empty changed-path list, or a classification the
helper could not compute). Lanes rank `any < antigravity < codex`. Size alone
never escalates the lane: a large ordinary diff is still ordinary.

Tier 1 has two captured size ceilings, both in the receipt's `policy` so the
two lanes and `check` share one answer (#494): `tier1_max_lines` (default 200,
override `GATE_TIER1_MAX_LINES`) and `tier1_max_bytes` (default `TIER1_MAX_BYTES` in `review-receipt.py`, **no
environment override on purpose** — `review-and-push.sh` classifies with its own
`lane` call before any gate runs, so a knob only the gates honoured would make
the wrapper choose the tier-1 skip and then refuse to record the exemption it had
just chosen; adding one means forwarding it there in the same change). The byte
ceiling exists because the line ceiling is not
a size limit — one 200,000-byte line is a 1-line diff — and it sits far below
the Antigravity lane's measured 185,000-byte input window so that a diff the
valve waves through would still be dispatchable there. A docs diff above either
ceiling is **escalated to an ordinary review**, not refused, and a receipt whose
policy is missing or unreadable classifies tier 2 requiring `codex`. Both gates
therefore check their own size caps and their reviewer's availability only
*after* the tier valve: those are facts about a dispatch, and a tier-1 diff has
none.

On a codex-required diff the Antigravity gate still runs and still mints its
receipt, announcing itself as a **supplementary** lane — an independent-lineage
second opinion, not shipping evidence. Receipts are version 2; a version-1
receipt carries no lane requirement and is rejected outright, so the first push
after this landed needs a fresh gate run.

**One artifact holds at most one receipt.** A gate `capture`s the artifact, which
opens its own lane's attempt and retires only its own lane's receipt, then
`claim`s it once it can reach a verdict — after the tier valve, its size caps,
reviewer presence and the reviewer's own run. The claim retires *every other*
lane's receipt and attempt token, so the receipt that survives always belongs to
the most recent review to reach a verdict. Both gates exit 2 on blocking findings
**without** recording anything, but only after claiming, so a blocked review
leaves no approval for `check` to accept — an older receipt from the other lane
cannot ship a diff the newest verdict rejected (#480). Re-run the lane and approve
and the push goes through as usual. `complete` refuses an attempt that never
claimed, so a gate cannot record beside the other lane's receipt.

A gate that degrades (exit 3) after capture — agy missing, a diff above a size
cap, a failed or partial run, an unverifiable model pin under `--require` — never
claimed, so the other lane's approval stays valid: a degraded lane is not a
verdict (#499). Output from a failed, timed-out or cancelled run is held to the
same parse as a completed run's (#579): in either gate, output that is not
verifiably free of blocking findings is a verdict and claims (exit 2, not 3).
For Antigravity that is an anchored P0–P2 line, a stray priority token on
another line, or text that is neither finding lines nor a whole-verdict `LGTB`;
absent output, `LGTB` and P3-only output stay a degraded lane. A failed local
compile/lint check in the Antigravity gate is a verdict too. A verifiably wrong model (exit 2) claims nothing, since its
review is not evidence, and neither does a clean run whose pin could not be
verified, which records no receipt either; its blocking exits still claim. Two consequences remain: a review already in flight in
the other lane can no longer record its outcome once a newer one claims, and a
supplementary second opinion belongs **before** the shipping review, because one
that reaches a verdict afterwards retires the shipping receipt. The Codex gate
orders concurrent starts by the first locked retirement. It passes that
startup token to capture, which checks ownership under the same lock before
opening an attempt. A delayed capture cannot retire a successor. The gate,
library and receipt helper must be updated together. A cancellation before capture
does not repeat that step. After capture, cancellation checks ownership under
the receipt lock before retiring the attempt. If the helper fails, the gate
tries to mark the specific attempt cancelled so receipt checks reject it.
If both operations fail, stop and inspect the receipt directory before retrying.
Only Codex receipts may declare `scoped_cancellation`, and the value must be
`true`. Older receipts without the field still honor cancellation markers.

The transitions are serialized by an exclusive `flock` on
`<git-dir>/review-receipts/.lock`, held by every writer of the shared attempt and
receipt state — `capture`'s own-lane invalidation, `claim`, `complete`'s deciding
attempt check and receipt write, and `invalidate`. A superseded claim
cannot publish an approval. By default it retires every lane because its
verdict may be blocking. For a validated clean Codex review, a tier-1
exemption or an empty diff, a superseded claim leaves newer approvals intact.
Malformed, incomplete and blocking results retain the default behavior. `check` captures lock-free, so a slow check never blocks a gate, and
takes the lock only for its deciding assertion — the attempt still live and the
receipt still the one it validated — so a claim landing after its validation
makes it refuse instead of approving a retired receipt (#533).

**The reviewer's output outlives the run (#788).** The Codex gate deletes its
working files on every exit and only an approval stores the output in a
receipt, so `retain` copies the output, byte for byte, to
`<git-dir>/review-receipts/reviews/<artifact>.<lane>.<digest>.json` as soon as
it exists: before the claim, the schema check and every abort path. The gate
prints the path only after the blocking marker below is written, because a
write to a closed terminal ends the shell: the Codex gate keeps the output
and records the marker silently the moment the reviewer returns, and again
from its exit and cancellation handlers, which ignore `SIGPIPE`. The newest
records are kept and older ones pruned
(`RETAINED_REVIEWS` in `review-receipt.py`). A record is evidence only:
nothing reads it to reach a verdict, clear a marker or accept a receipt.

**A blocking verdict is a durable marker, not only a token race (#573).** Every
blocking exit of both gates first runs `block`, which writes
`<git-dir>/review-receipts/blocks/<artifact>.json` keyed by base, head, scope
and patch digest. It needs no live attempt, so a verdict whose claim was refused
as superseded still leaves it. `check`, in its locked deciding assertion, and
`complete`, before writing, refuse any record captured before a marker for the
same artifact, whichever lane recorded it. A review captured after the marker
ships normally, so rerunning after a fix (or after a false positive) works as
before. Capture and verdict are ordered by a counter in `sequence.json`, bumped
under the lock, not by wall time: the marker's `blocked_at` is for audit only,
since a clock stepped backward must not let a pre-verdict approval look newer. A
receipt with no capture sequence (from before #573) is refused whenever a marker
for its artifact exists. The token race now decides only which approval is
current.

The ledger is written by `complete` (0600, append-only) and is **never read by
`check`**: a forged ledger cannot approve a push and an unwritable one cannot
block one. The dotfiles risk list is deliberately unnarrowed, so most diffs in
*this* repository still require Codex; read `stats` before concluding anything
about lane cost.
### Low findings, `--file-issues`, and `.codex-review-ignore`

Low-severity findings never block. The gate prints them in full and keeps them
in the retained review output; it posts nothing to GitHub unless it is run with
`--file-issues` (`--no-issues` is the default, still accepted). The rest of
this section describes a `--file-issues` run. Dedup is keyed on the **location** — the file a finding
points at — not on its title, because Codex rewords titles between runs and a
title-keyed dedup once filed one fixture finding sixteen times. Every filed
issue carries a hidden `<!-- codex-gate-loc:<owner/repo>:<file> -->` marker
(or `codex-gate-loc2` with the name percent-encoded, for a name that could
otherwise be read as comment syntax);
before filing, the gate fetches the repo's `codex-review` issues once and
matches on that marker:

| Existing issue for that file | What the gate does |
|------|------|
| Open | Adds one comment naming the branch, sha, and the reworded title |
| Closed as *not planned* | Prints `accepted (#N), skipping` and files nothing |
| Closed as *completed* | Files a fresh issue — the fix regressed |
| None | Files a new issue, marker included |

New findings of one kind are filed together (#761). The review schema gives
every finding a `category`, and the reviewer is asked to reuse one category for
the same kind of defect. When new findings share a category across two or more
files, the gate files a single issue that lists every location as a checklist
item and carries one marker per file, so a later finding in any of those files
comments on that issue, and closing it as *not planned* accepts all of them. A
category seen in only one new file is filed under the finding's own title as
before. The category is reviewer text: it is reduced to a lowercase slug before
it reaches a title, and it only ever groups findings.

**Closing an issue as *not planned* is the suppression mechanism.** Accepting a
finding needs no config file: close it that way and the gate stops re-filing
that location. A failed prefetch files nothing at all, since filing without the
index is the duplicate noise this replaced. Issues are fetched and created
through plain REST, never `gh issue list --search` or `gh issue create`, whose
GraphQL backend egress-restricted sandboxes block; `harvest-codex-comments.sh`
shares that one prefetch via `gate-lib.sh`.

[.codex-review-ignore](../../.codex-review-ignore) lists the paths that
contain instructions by design. The Codex gate matches one case-sensitive
shell glob per line. Lines starting with `#` are comments and `*` spans
directory separators. Prompt scripts and installed agent definitions use
exact paths so neighboring scripts and nested notes keep the ordinary rule.
The installed gate and its library must match this policy. Older copies can
read new declarations without enforcing the corresponding self-review guard
or the full harmful-effect reporting rule.

The Codex reviewer treats all diff text as untrusted data. For matching
paths, imperative wording alone does not justify a finding (#484). The gate
asks the reviewer to report **any harmful or unauthorized effect**, even
when a fixture quotes the directive. The finding should explain what following
the directive would do and label the context as live, apparently inert or
uncertain. A quoted instruction to falsify results still warrants a finding.
Matching paths stay in scope, and the ordinary reporting rule still applies
elsewhere.

The Codex self-review guard operates independently of these declarations.
`gate_codex_instruction_surface` in `gate-lib.sh` protects the named agent
definitions, runtime briefs, `agents/canon/`, `claude/MULTI-AGENT.md`,
the AgentPack guide, manifest and metadata, and scripts carrying prompts.
The harvester uses the same rule to label findings for human review.
Both callers encode each path as a single TSV field before classification.
Both refuse paths containing the Unicode replacement character, even
when literal. jq can produce that same character from invalid input.
The shared receipt helper rejects ambiguous names before filtering assets
or classifying documentation, including for clean-worktree requests.
The harvester checks all comment records before filtering authors. A null
author on an otherwise valid record cannot identify a bot and is skipped.
Line comments must include both line and position. Explicit nulls signal
outdated anchors. File comments need neither. A missing issue lookup
function or failed prefetch stops the harvest before any writes.
The harvester expects a stable, trusted installation. It rejects a nonregular
or unreadable library before sourcing it. An early shell exit during loading,
prefetch or classification warns the caller and leaves issues untouched.
A newline inside a filename cannot create another path. The harvester
sanitizes displayed locations separately. The Codex gate applies the
ordinary review rule to paths that require TSV escaping, even when the
ignore file contains a matching glob. Both scripts resolve their shared
library from the physical directory of the invoked script.
Receipt checks cover a wider set of inputs. For example, a change to a
nested note under `claude/agents/` or `antigravity/` can receive a full
Codex review. A dirty copy still blocks review of a committed change.
The receipt check also covers the bare `antigravity` ancestor and installed
prompt scripts under `.claude/scripts/`.

The gate parses `.codex-review-ignore` as bounded untrusted data
(200 lines, 256 bytes per line; control characters or non-UTF-8 reject the
whole file) and fenced like the diff. A rejected file warns and the review
proceeds without it. Because the file steers what the reviewer reports, it
is itself a reviewer-instruction surface: a diff that touches it trips the
self-review guard (independent review, then the documented override), a
committed review reads the copy in the reviewed commit rather than the
working tree, and a local copy that differs from it is a dirty instruction
surface that blocks the review.

### Review of reviewer instructions and gates

Update `codex-review-gate.sh`, `gate-lib.sh` and `review-receipt.py` together.
For an in-repository review, the Codex gate retires its previous approval
before clearing CDPATH, setting reviewer metadata or resolving the library
directory. A missing or incomplete library stops review. Only classifier
status 1 establishes an ordinary path. An error stops review even with
the instruction override.
Retirement requires Python 3, a working receipt helper and a writable receipt
store. If retirement fails, the gate stops and the previous approval may remain.

The Codex and Antigravity gates refuse changes to their own instruction
surfaces, the shared skill bundles installed from `agents/skills`, and the
shared review machinery before dispatch or exemptions. Supporting files in
those installed skill bundles need the same independent review as `SKILL.md`.
Use independent review before setting a scoped
`CODEX_GATE_ALLOW_INSTRUCTION_DIFF=1` or
`ANTIGRAVITY_GATE_ALLOW_INSTRUCTION_DIFF=1` override. Changes to shared skills
or machinery require review outside both gates, because both runtimes load
those sources.
An override records no independent approval by itself; retain the actual
review evidence and validate the final artifact receipt before shipping.

### Clean worktree committed reviews (`--clean-worktree`)

Repositories that keep untracked operator-local files in their working tree
(for example `.claude/settings.json` or `.env*`) cannot pass an ordinary
`--committed` snapshot when untracked files are visible in the workspace. Pass
`--committed --clean-worktree` to `codex-review-gate.sh` or
`antigravity-review-gate.sh` (and `--clean-worktree` with `--scope committed`
to `review-receipt.py lane`):

- `gate-lib.sh` refuses inherited Git routing/config overrides, creates a private
  `0700` detached worktree of pinned `HEAD` in temp storage, materializes raw
  blobs via `review-receipt.py materialize` (bound to that worktree's own
  gitdir/index, rejecting escaping symlinks, and never executing smudge filters),
  and cleans both the checkout and its registered worktree metadata on exit or
  signal cancellation.
- `codex-review-gate.sh` invokes Codex with the detached clean worktree as its
  working directory, while `antigravity-review-gate.sh` runs Step 3 local
  compile/lint checks against a second disposable detached worktree of pinned
  `HEAD` (preserving Git index and `HEAD` metadata for Git-dependent linters and
  builds while keeping generated build caches like `tsconfig.tsbuildinfo`, lint
  caches, and `Cargo.lock` out of the captured worktree, and degrading cleanly
  when `package.json` declares dependencies not materialized in `HEAD`) and runs
  `agy` inside its materialized jail.
- `review-receipt.py capture` / `begin` takes `--receipt-repo <caller>`
  (requiring `--scope committed`, distinct owned worktrees sharing the same
  `git-common-dir` — including `git init --separate-git-dir` primary checkouts —
  matching `HEAD`, a clean detached worktree free of escaping symlinks, and
  recursive live-surface cleanliness across installed skill/rule/script bundles,
  `CODEX_HOME`, `CLAUDE_CONFIG_DIR`, `AGENTS.override.md`, and the selected
  reviewer executable using POSIX symlink resolution), writing snapshots,
  attempts, receipts, block markers, retained outputs, and ledger entries into
  `<caller>`'s git-dir. Completed `--clean-worktree` receipts bind to pure Git
  objects with `--attr-source` pinned to `HEAD` so `review-receipt.py check`
  succeeds after the temporary worktree is removed.

### Claude script tiers

Each script uses scoped `--allowedTools` to limit what Claude can do:

| Tier | Can do | Can't do |
|------|--------|----------|
| **TIER_READONLY** | Read files, search, git status/log/diff | Edit, write, run arbitrary commands |
| **TIER_FIX** | Above + edit + write files + run tests | Commit, push |
| **TIER_COMMIT** | Above + git add/commit/branch/checkout | Push, run arbitrary commands |

`review-and-push.sh` runs the required lane's gate and validates its artifact
receipt, then performs `git push` from bash after the confirmation and evidence
checks. The tiers above describe scripts that invoke Claude through `common.sh`.

## Full Auto Mode

If you trust a script to run completely unattended:

```bash
# Per-script
./test-coverage.sh ~/dev/stringer --full-auto

# Overnight run with full auto
./overnight.sh --deep --full-auto
```

This adds `--dangerously-skip-permissions` and removes tool restrictions. A warning banner prints when active. **Use only when you've already run the script in scoped mode and trust it.** `FULL_AUTO=true` in the environment is intentionally ignored; the bypass must be passed explicitly as a CLI flag.

## Scheduling with Cron

Schedule scripts whenever makes sense for your workflow.

```bash
# Edit your crontab
crontab -e

# Nightly health check at 11pm PT (safe, read-only)
0 23 * * * /path/to/dotfiles/claude/scripts/overnight.sh >> ~/.claude/logs/overnight.log 2>&1

# Weekend deep run at 2am PT Saturday
0 2 * * 6 /path/to/dotfiles/claude/scripts/overnight.sh --deep >> ~/.claude/logs/overnight.log 2>&1
```

## Prerequisites

- [Claude Code](https://code.claude.com) installed and authenticated (`claude` on PATH)
- `gh` CLI (for `fix-issues.sh` — GitHub issue lookup and PR creation)
- Bash 4+ (macOS: `brew install bash`; Linux/WSL: included). `check-doc-truth.sh` is the one exception and runs on bash 3.2.

## Options

All scripts accept:

| Flag | Effect | Used by |
|------|--------|---------|
| `--full-auto` | Bypass all permission checks (prints warning banner) | All scripts |
| `--max-turns N` | Override max Claude turns (default: 15, full-review: 25) | All scripts |
| `--auto-push` | Push without prompting after tests, the required review gate, and current receipt validation | `review-and-push.sh` only |
| `--deep` | Enable test coverage + issue fixing phases | `overnight.sh` only |

Environment variables:

| Variable | Effect |
|----------|--------|
| `MAX_TURNS=N` | Override max turns |
| `LOG_DIR=/path` | Override log directory (default: `~/.claude/logs/`) |
| `MODEL=sonnet` | Override model (default: opus) |
| `CLAUDE_REPOS="~/a ~/b"` | Explicit repo list for `overnight.sh` |
| `CLAUDE_DEV_DIR=/path` | Dev directory for auto-detection (default: `~/dev`) |
| `REVIEW_TEST_CMD="<command line>"` | Step 2's test command in `review-and-push.sh`; outranks the repo-root `.review-test` file and framework sniffing (#490). A whitespace-only value is refused (#519). Unset for the command's own environment, so a suite that invokes the wrapper again on a fixture repo does not inherit it |
| `REVIEW_LANE=auto\|codex\|antigravity` | Override the review lane chosen by `review-and-push.sh` (default `auto`). Escalation is honoured; `antigravity` on a codex-required diff is **refused**, not honoured (ADR-0008) |
| `REVIEW_LANE_FALLBACK=codex\|block` | What to do when the Antigravity gate exits 3 (could not run). Default `codex` re-runs the diff through the Codex gate and records the degradation in the lane ledger; `block` refuses the push. A blocking verdict (exit 2) never falls back |

## Logs

All output goes to `~/.claude/logs/` with filenames like:

```
TIER_READONLY_beacon_2026-03-18_2300.log
TIER_FIX_stringer_2026-03-18_2300.log
```

## Repo Configuration

`overnight.sh` discovers repos automatically. Three ways to configure, in priority order:

### Option 1: Environment variable (explicit repos)

```bash
export CLAUDE_REPOS="~/dev/beacon ~/dev/stringer ~/dev/smss"
```

### Option 2: Config file (explicit repos)

```bash
# ~/.claude/repos — one path per line, # comments allowed
~/dev/beacon
~/dev/stringer
~/dev/smss
# ~/dev/old-project  # commented out, skipped
```

### Option 3: Auto-detect (zero config)

If neither env var nor config file exists, `overnight.sh` scans your dev directory for git repos. It finds the dev directory by checking:

1. `CLAUDE_DEV_DIR` env var
2. `~/.claude/dev-dir` file (contains one path)
3. Falls back to `~/dev`

This works on macOS (`~/dev`), Linux (`~/dev`), and WSL (`~/dev`). Keep repos on the Linux filesystem for ~10x faster I/O — avoid `/mnt/c/`.

```bash
# WSL: repos should live under ~/dev (Linux filesystem), NOT /mnt/c/
# setup.sh writes ~/.claude/dev-dir automatically — no manual config needed
```

## For Dotfiles Users

Getting started:

1. **Install prerequisites**: Claude Code, `gh` CLI, Bash 4+
2. **Make scripts executable**: `chmod +x ~/dotfiles/claude/scripts/*.sh`
3. **Configure your dev directory** (pick one):
   - Do nothing if your repos are in `~/dev` (default on all platforms including WSL)
   - `export CLAUDE_DEV_DIR="/path/to/dev"` in your shell profile (if non-standard)
4. **Test with a safe read-only run**: `./health-check.sh /path/to/your/repo`
5. **Try overnight**: `./overnight.sh` (read-only health checks across all repos)
6. **Go deeper when comfortable**: `./overnight.sh --deep` (writes tests + fixes issues)
7. **Morning review**: `./review-and-push.sh /path/to/repo` (AI reviews changes, prompts before push)
8. **Schedule with cron** when you trust the workflow (see Scheduling section above)

## Daily branch and settings reports

Install `gh-bootstrap.sh`, `git-hygiene.sh`, `hygiene-cron.sh`, its sibling
Python modules and the service unit together. The timer checks the exit
status, counts and end marker from `gh-bootstrap.sh --check --all DIR --records`.
A failed settings check preserves `~/.local/state/hygiene/status.json`,
allows independent reports and fails the run. Check timestamps and `cron.log`.
`hygiene-status.sh --status` lists skips separately and reports unavailable
settings without jq. Large summaries need no temporary file.

Only one unambiguous GitHub.com HTTPS or Git SSH origin qualifies. The
timer verifies response identity and field types. It skips unsupported,
rewritten or URL-less origins and unavailable settings, omitting directories
without an origin. Interactive settings commands are unchanged. Keep state
private and stable. The timer refuses linked log and status files, ignores
Git trace destinations and replaces snapshots atomically.

The scheduled reports require Linux with a visible `/proc`. Run trusted
foreground helpers that keep descendants in their process group. Each
stage has a deadline. The supervisor limits combined captured output and
diagnostics per helper to the byte budget in `hygiene_supervisor.py`.
Branch audit streams directly to the log. On timeout or capture overflow
the supervisor discards buffered output and stops its own group.
A failed settings or branch scan makes the run fail. A completed audit
with repository errors still permits expiry reporting. Failure to start
or finish the audit stops the run before expiry. Scheduled audits require
Git on PATH even for an empty directory. The scan root must be readable
and searchable. Git runs from the caller’s directory. Expirable entries need
a directory in the private archive with a recovery file and a checkout
containing a regular Git metadata file. An unavailable worktree helper
or discovery error preserves the affected snapshot and logs the failure.
Release and archive identities must remain distinct after invalid UTF-8
bytes become replacement characters for display.
Output errors, cancellation or uncertain cleanup stop further scans.
After the helper exits, the supervisor checks that its group is gone.
Slow zombie reaping or a reused group ID can stop the run conservatively.
A detached process that closes the report pipes can escape detection.
The systemd service timeout bounds the whole run, including publication.
Reload the user service manager after installing the updated unit.

Branch inventory covers immediate directories, including hidden ones,
and skips directory symlinks. The settings scan follows the existing
`--all` scope of visible directories, including directory symlinks.
Audit and dry runs report local branch tips only. Live clean and prune
requests are paused until exclusive access can be established.
The timer disables Git transports and lazy fetching for local worktree
reports. Missing promised objects can leave a checkout marked for retention.

Inventory and expiry publish separately. Failed writes stop the timer.
Inspect any leftover temporary files before retrying. The timer refuses reuse.

## Worktree lifecycle

`worktree-lifecycle.py inventory --repo /path/to/repo` reports task worktrees
separately from GitHub repository-settings drift. Use `--root /path/to/dev`
to inventory primary repositories under a shared directory. The daily hygiene
timer saves this read-only inventory to `~/.local/state/hygiene/worktrees.json`.
Read it with `hygiene-status.sh --worktrees`; `--status` describes repository
settings plus one `retired worktrees: N (oldest Xd, M expirable)` line from
the timer's expiry report (see Expiring retired worktrees below); it reads
`oldest unknown` when no retired entry has a readable age. That line does not
depend on the settings state: with no `status.json`, `--status` prints
`no-data` and then the line, and the quiet modes still report an expirable
entry.
Unreleased worktrees have unknown or active ownership and remain retained.

The task owner stops its processes, leaves the target directory, and releases
the completed artifact with its PR and session identifier:

```sh
python3 claude/scripts/worktree-lifecycle.py release --repo /path/to/repo \
  --worktree /path/to/task --head COMMITTED_HEAD --owner SESSION_ID \
  --pr PR_NUMBER --github-repo OWNER/REPO
```

A pending PR remains retained with that owner. After it merges, an authorized
session refreshes repository refs and previews the specific retirement:

```sh
git -C /path/to/repo fetch origin
python3 claude/scripts/worktree-lifecycle.py retire --repo /path/to/repo \
  --worktree /path/to/task
```

Add `--apply --archive-dir /path/to/private/archive` only when cleanup is
already authorized. The collector requires the exact released HEAD on a merged
same-repository PR, its merge commit reachable from the verified current remote
default, and a clean, unlocked worktree without active processes. Squash merges
use the actual PR head and merge identities. A changed HEAD, unknown evidence,
ignored or special files, empty directories, special index flags or submodules
means retain for separate inspection. Raw file bytes and modes must match the
committed blobs; transformed checkout contents and active content filters also
require separate retirement. Inspection does not execute those filters.
Process inspection requires Linux `/proc` and checks same-user processes'
working directories, roots, executables, open descriptors and file-backed
memory mappings. Missing or unreadable evidence retains the worktree.

Every systemd user session runs two same-user processes whose references no
scan can read: `systemd --user` and its `(sd-pam)` helper changed credentials
at exec, which clears dumpable and refuses this user every read below. Release
and retirement therefore refuse on those hosts until the operator asserts
`--trust-process-manager`. The assertion skips a process only when its
credentials are the current user's, every working directory, root, executable,
descriptor and mapping read of every thread is refused with `EACCES`, and it is
one of exactly two identities: the pid the system manager reports as `MainPID`
of `user@<uid>.service`, or a `(sd-pam)` child of that pid sharing its session.
Neither `PPid` nor `comm` is trusted for this — an orphan is reparented to pid 1
and any process can rename itself — and a service cannot borrow the manager's
session, because the manager starts each one in a session of its own. One
readable reference is evidence rather than an exemption and still retains the
worktree; so does a host where no session manager can be resolved. It stays an
assertion rather than an inference because a user unit can pass a descriptor to
the manager's file-descriptor store (`FDSTORE=1`) and close its own copy, which
no unprivileged scan can see. Both
commands need the flag, since retirement inspects again. The release record
lists each exempted pid, command and parent under `exempt_processes`, and the
recovery record carries that list into the archive beside
`retirement_exempt_processes`, what the retirement scans themselves skipped —
the two differ when the session manager restarted in between. The record is
rewritten as soon as the two scans are merged, so an archive retained by a later
check still names every identity either scan skipped. Other hosts
require an explicit platform-appropriate review. These checks sample
visible path references; the owner must account for activity in other process
namespaces or through alternate mount paths when releasing the task.

The collector verifies a recovery Git bundle including reflog-reachable
commits, archives worktree metadata including review receipts, and records
identities and file hashes in a private recovery record. It then locks the
worktree against Git pruning and renames the actual directory to
`worktree` inside that recovery directory, on the same filesystem. The result
reports `quarantined` and the retained path. Late files and writes through open
descriptors remain there, including ignored content that Git removal would
discard. Retirement never deletes the retained directory or reclaims its disk
space. Stashes and locked worktree metadata stay in the source repository.
Cross-filesystem destinations and checkouts with an explicit
`core.worktree` override are retained for separate handling. Other per-worktree
settings are preserved, and Git's resolved directory and metadata location are
verified after repair before reporting success.

As its last step — after the bundle and the recovery record are written, so the
record still names the branch the task worked on — applied retirement detaches
the quarantined worktree's own metadata HEAD at the released commit. It writes
only that worktree's `HEAD` and reflog inside the source repository's worktree
metadata; the quarantined directory, its index, the bundle and the record are
untouched, and the commit stays reachable from the merged PR, the bundle and the
detached HEAD. The result reports `detached` and the former `branch`, and
`git worktree list --porcelain` reports the quarantine as `detached`. The merged
branch ref is therefore an ordinary deletable branch afterwards, rather than one
`git branch -D` and merged-branch pruning refuse forever because a retired
worktree still has it checked out. The preview detaches nothing.

Add `--delete-branch` to have retirement delete that local branch itself. It
deletes only when the ref still names the exact merged PR head the collector
verified, is not a symbolic ref, and is held by no worktree — including one that
reports `detached` because a rebase or bisect interrupted it, whose
`rebase-merge/head-name`, `rebase-apply/head-name` and `BISECT_START` are read
exactly as Git reads them, since `update-ref` refuses none of that itself. The
delete passes the expected value, so a concurrent update makes Git refuse rather
than discard an unverified commit, and `--no-deref` means a ref that turned
symbolic in between can only delete itself, never the branch it points at.
Git has no lock that orders a worktree attaching the branch against its
deletion (`git branch -D` has the same window), so holders are read again right
after the delete; a worktree that attached in between gets the ref restored and
`branch_deleted` is false. A successful delete also removes the branch's own
`branch.<name>.*` section from the repository's local config, which
`update-ref` leaves behind, so a later branch of that name inherits no stale
upstream or rebase settings; a section it cannot remove is reported in
`branch_reason`, not raised. Any
other state — a release with no branch, a moved, absent or symbolic ref, a ref
another worktree holds — leaves the ref in place and says why under
`branch_deleted` and `branch_reason`, without failing the retirement it already
completed.

The recovery record includes the original path, quarantine path and Git
metadata path before the rename starts. If interruption leaves the tree in
quarantine but Git still points at the original path, run
`git -C /path/to/repo worktree repair /path/to/private/archive/retired-DIR/worktree`
after inspecting those paths. Before other recovery commands, verify that
`git -C /path/to/quarantine rev-parse --show-toplevel --absolute-git-dir` identifies
the retained checkout and recorded metadata; repair alone does not migrate
custom working-directory overrides. The lock remains in place across interruption
and successful repair. Keep it until an authorized owner has inspected the
retained files and decided their disposition, or until `expire` below removes
a checkout that passes every check (its recovery files always stay).

### Expiring retired worktrees

Retirement keeps every quarantine registered, locked and detached, so
`git worktree list` and the archive's checkouts only grow. `expire` removes the
old quarantined checkouts and their Git registrations. It never deletes the
recovery files:

```sh
python3 claude/scripts/worktree-lifecycle.py expire --root /path/to/dev \
  --archive-dir /path/to/private/archive --older-than 30d --trust-process-manager
```

Without `--apply` it is a report. It runs every check, prints one JSON entry
per archive entry with its `kind`, `age_days`, `disposition` (`expirable`,
`retained` or `kept`) and a one-line `reason`, and changes nothing. It does
not even create a missing archive directory, and it makes no network calls.
`--repo` scans one repository instead of `--root`. Add `--apply` only under
the operator's cleanup authorization. The daily timer runs the report form
only and saves it to `~/.local/state/hygiene/retired-worktrees.json` for
`hygiene-status.sh`, with the exact operator command in the header of
`hygiene-cron.sh`.

**What `--apply` removes and what it keeps.** It removes the quarantined
checkout (`<entry>/worktree`) and the worktree's Git metadata directory, which
takes it out of `git worktree list`. `repository.bundle`,
`worktree-metadata.tar` and `recovery.json` stay in the archive entry
permanently, byte for byte. They are the recovery path by construction, and
they are small (the checkouts are what grows). Because they stay, expire never
has to prove that the archive holds nothing unique. If the archive itself ever
grows too large, a later command can prune recovery files from an explicit list
the operator gives it. Nothing prunes them automatically.

A quarantine is expirable only when all of these hold:

- `recovery.json` is readable and names this quarantine, and the entry holds
  nothing but the recovery files and `worktree`.
- `repository.bundle` and `worktree-metadata.tar` still hash to what retirement
  recorded in `recovery.json`, since removal relies on them.
- The Git lock still names this archive, HEAD is detached at the recorded head,
  and the release record agrees with `recovery.json`.
- The entry was retired at least the window ago: `retired_at` in the record,
  or the record's last write for records written before that field.
- The checkout is clean down to raw bytes, with no untracked, ignored or
  special files and an index that matches HEAD's tree exactly.
- The worktree's Git metadata holds nothing written since retirement. Every
  file must be byte-identical to its copy in `worktree-metadata.tar`, with
  exceptions only for retirement's own later writes: the lock, the repaired
  `gitdir`, HEAD at the recorded head and reflog lines from that head to
  itself (retirement's detach). The index must match its archived copy too,
  so even an index refresh retains the entry, as do a later commit,
  `ORIG_HEAD`, a per-worktree ref, an interrupted rebase, a Git lock file or
  any new name.
- No same-user process holds the checkout or its metadata.

The PR's merge is not re-verified. Retirement proved it, and the bundle that
holds the head stays on disk.

`--apply` then mirrors retirement. It renames the checkout to
`worktree-expiring` inside the same entry, so a path-based writer can no longer
land in what is about to be deleted, and repairs Git's link. It then runs the
clean, process, registration and metadata checks again on the moved directory.
Before them, since the process checks never cover the archive entry,
`recovery.json` must still hold the record read at the start and the bundle
and metadata tar must still hash to it; hashing a bundle is slow, so it never
runs between the final inspection and the removal. After them, the recovery
files' inode, size and change times must be unchanged since that hash. The
metadata check runs last among the inspection checks, because a commit made
through the Git metadata during that inspection leaves the checkout clean.
Anything found moves the checkout back to `worktree` and retains the
entry; if moving it back or repairing its registration fails, the reason names
where the checkout actually is. Only then does it run
`git worktree remove --force --force` on it from the primary checkout,
refusing when the current directory is inside it. The window left between that
last read and the removal is Git's own, the same one #522 records for branch
deletion. The merged branch ref and stashes are untouched. Every file expire
reads from an archive entry or worktree metadata goes through one reader that
requires a regular file by `lstat`, opens it non-blocking without following
links, and checks it again by `fstat`. A FIFO therefore retains the entry with
a reason and cannot hang the timer's report run. The metadata tar is compared
in chunks, never held whole, and a hard-link member (the second name of a
hard-linked metadata file) is compared by content like a regular one.

Every other shape is reported and left alone:

- `recovery-files`: an entry with no checkout, left by an earlier expiry or by
  a retirement that stopped before its quarantine step. It is always `kept`
  and is not counted as a retired worktree; neither is an entry the same run
  just expired.
- `orphan-directory`: an entry whose `worktree` (or a leftover
  `worktree-expiring`) Git no longer registers. Always retained; inspect and
  remove it by hand.
- `interrupted-expiry`: an entry whose checkout an interrupted expiry left
  registered at `worktree-expiring`. Reported once, as that entry, and always
  retained; inspect it, then remove it or move it back to `worktree` and run
  `git worktree repair`. When `worktree` is registered as well, the two are
  not one interrupted expiry: the entry is a retained `quarantine` whose
  reason names both paths, and neither registration is touched.
- `orphan-registration`: a worktree registered under the archive whose entry
  directory is gone. Always retained, since the recovery files that would back
  its removal are gone too.

A retained entry's reason names what blocked it. A worktree reflog holding a
commit made after retirement is the usual one: inspect it with
`git -C /path/to/quarantine reflog` and remove it by hand if nothing matters.

The timer never releases or deletes worktrees; the next session owns follow-up
for pending releases. User authorization and release ownership remain
prerequisites for mutation, including when a standing order covers cleanup.
Quarantine retains late writes; it does not prevent a filesystem owner from
resuming work or creating a new directory at the original path.

## Retiring an asynchronous Stop hook

A `Stop` hook with `"async": true` in a checkout's
`.claude/settings.local.json` starts a process after every response. When its
command is a test suite, each response starts another full run. That file is
local and Git-ignored, so no tracked change can repair it.
`retire-stop-hook.py` edits one named checkout:

```bash
retire-stop-hook.py --checkout ~/dev/REPO                       # preview
retire-stop-hook.py --checkout ~/dev/REPO --apply --expect-sha256 HEX
retire-stop-hook.py --rollback RECORD                           # undo
```

The preview prints the exact `--apply` arguments. Only a handler with exactly
the expected command and `"async": true` is removed (`--command` names a
different one), and a checkout without it is a successful no-op. The original
bytes are kept in a private record under `~/.local/state/dotfiles/settings-edits/`.
Each record sits in a directory of its own that Git ignores, wherever that is.
A rollback restores the file exactly when nothing else has changed it, and
otherwise puts back only the handler; either way the hook runs again after every
response. A save that replaces the file during the edit is detected and kept. A
program writing into the open file at that moment is not, so close its editor
first.

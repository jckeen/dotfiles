# Claude Scripts

Helper scripts and repo checks. `check-doc-truth.sh` is the one script here that
runs on bash 3.2.

## Scripts

| Script | What it does | Safety tier | Changes files? |
|--------|-------------|-------------|----------------|
| `run-tests.sh` | Runs this repo's own suites — the same enumeration `check-tests-wired.sh` asserts is wired into CI (`tests/*.test.sh`, `tests/*.test.py`), each suite named by its filename without the `.test.*` suffix; two files deriving one name (`foo.test.sh` beside `foo.test.py`) fail discovery in every mode, naming both, since a name must select exactly one file (#518). `--list` prints the selected names and runs nothing (so `--list --changed` is how the mapping is inspected); positional names run a subset; `--changed [--base <ref>]` runs only the suites this branch's diff can affect, applying every mapping rule to each changed path: it *is* a suite's test file, it is named inside one (so a suite that imports another's fixtures is selected too), it is named inside any tracked non-test file (followed transitively to a fixpoint, so a shared library like the root `lib-symlinks.sh` reaches its callers' callers' suites), or its stem names one; a changelog fragment (`changelog.d/*.md`) is test-free, so it selects nothing and never widens the run, and a diff of only fragments runs no suite (no other Markdown is exempt); `--verbose` streams every suite instead of only the failures. Without it, each suite's `PASS`/`FAIL` line prints as the suite finishes and a suite still running prints `… still running: <name> (Ns)` every `RUN_TESTS_HEARTBEAT` seconds (default 30), so a long run is visibly alive (#650). Every suite runs with `GIT_CEILING_DIRECTORIES` extended by the resolved `/tmp`, `/var/tmp` and `$TMPDIR`, so a fixture's Git discovery never reaches a repository at a temp root — such as the `/tmp/.git` Codex's sandbox creates (#621). Selecting nothing is never a green run: an unknown name and an empty `tests/` fail, and an unresolvable base, an empty diff, or *any single* changed path that reaches no suite — a deleted or renamed suite included — widens the run to every suite, since one mappable path must not speak for an unmapped sibling. The walk costs a few seconds per changed path, so a wide diff spends ~a minute deciding before it runs anything. The `*.property.test.py` suites are reported as a named SKIP when Hypothesis is absent — they fail loudly by design, which is right for CI and would make every fresh clone red. Checkers are not run here; CI runs them beside the suites. Tests: `tests/run-tests.test.sh` | Read-only (runs the suites) | No |
| `sync-plugins.sh` | Installs plugins listed in `$DOTFILES_DIR/claude/plugins.txt` that are not yet installed; idempotent. Installs both manifest sections — `[global]` and `[per-project]` (issue #214) — and runs `claude plugin disable --scope user` on each `[per-project]` plugin it installs, because install enables it globally (#720; `setup.sh` §3b does the same through `manifest_per_project_plugins` in `lib-checks.sh`); enablement scoping lives in settings.json `enabledPlugins` and is checked by `PluginDriftCheck.hook.ts`. Installs are user-scope, so both this script's fast path and that hook count user-scope installs only and ignore `--scope project` plugins. Honours the saved agent-service selection (`lib-services.sh`): nothing when Claude Code is deselected, no `*@openai-codex` plugin when Codex is. Sync validates active and removed IDs against setup’s ASCII format, coalesces repeated IDs within a section and refuses IDs listed in both sections. It checks its plan against setup’s scope parser and the saved service filter before calling the CLI. Sync rejects ambiguous Unicode whitespace around directives, NUL bytes and SOH bytes. Unicode comment text, including bracketed notes, is fine. A `# removed: ID` line requests user-scope uninstallation only when the ID is inactive and its services are selected. Python 3 and [the state reader](sync-plugin-state.py) are required to evaluate pending removals and selected per-project entries, even on a fresh machine. Legacy installed records without a scope count as user installs. Selected per-project settings must be booleans when present. Before defaulting to all services, sync requires Python to confirm that the selection is absent. Without Python, global-only installs require a readable saved selection. Run `setup.sh --select-services` to save one. A failed selection lookup stops all plugin actions and reports pending removals. Auto-run by `cc` at launch (pre-exec, so installs apply to the session being started); fast-path exits silently when there's no drift. Tests: `tests/plugin-drift.test.sh` (fast path + drift hook) | Install (calls `claude plugin install` / `disable` / `uninstall`) | No file edits — updates plugin state |
| `link-claude-profile.sh` | Wires a second Claude Code config directory for a second account: links the account-neutral entries (settings, instructions, skills, agents, plugins, `projects/`, `file-history/`, and the `todos/` and `tasks/` session sidecars; `session-env/` stays per account) to `~/.claude` and copies user-scope MCP servers from `~/.claude.json`. Never overwrites a real file, populated directory or foreign link — it reports and exits 1. `--check` reports without writing. Run by `ccw` before every launch. Tests: `tests/claude-profile.test.sh` | Install (creates symlinks) | Only inside the profile directory |
| `check-doc-truth.sh` | Checks coverage, history banners, links and banned patterns against verified worktree files. Before vendoring the standalone script, provision Bash, Python, Git and grep on developer machines and CI runners. See the script header for minimum versions and [ADR 0011](../../docs/adr/0011-doc-truth-inputs.md) for migration and size limits. Run `tests/doc-truth.test.sh` to exercise the checker and isolated input fixtures. | Read-only | No |
| `gen-instruction-files.sh` | Builds the global instruction files — its own `TARGET` map is the authoritative list, currently the three local ones plus the root `AGENTS.md` cloud-agent brief — from the canonical sources in `agents/canon/` (ADR 0007) — shared rule blocks in `CANON.md`, per-tool voice in `fragments/`. Also copies the `ci-cost` and `stacked-prs` skills from `claude/skills/` to `agents/skills/` for Codex and Antigravity. `--check` verifies the committed artifacts are byte-current (run in CI via `check-agent-parity.sh`). Tests: `tests/agent-parity.test.sh` | Build (writes the generated files) | Yes — regenerates committed artifacts |
| `gen-agentpack.sh` | Generates `claude/AGENTPACK.yaml` (the AgentPack manifest) from the live frontmatter of `claude/skills/*/SKILL.md` and `claude/agents/*.md` plus the hand-maintained fragment `claude/agentpack-meta.json`, so the manifest can't drift from the source (issue #207). `--check` (run in CI) exits 1 if the committed manifest is stale | Generate | Yes — rewrites `claude/AGENTPACK.yaml` |
| `check-tests-wired.sh` | Fails when a test file under `claude/scripts/tests/` or `codex/tests/` is run by no workflow: every enumerated path must appear in `ci.yml` or `smoke-install.yml` with YAML comments stripped, or in a test file those workflows already run (one level of transitivity). `OPT_OUT` lists the tests that cannot run in CI, each with its reason. Runs in the `checks` shards. Tests: `tests/check-tests-wired.test.sh` | Read-only | No |
| `check-agent-parity.sh` | Two guards on the generated instruction files (ADR 0007). Concept parity: every canonical rule in its own `RULES` list must be present in all of `claude/CLAUDE.md`, `codex/AGENTS.md`, and `antigravity/GEMINI.md`, matched by a rule-shaped regex rather than a bare keyword, so three different voices can express the same rule. Currency: it runs `gen-instruction-files.sh --check`, so a hand-edit to any generated target fails the build. Runs in the `checks` shards, step `agent-parity (self-test + checker)`. Tests: `tests/agent-parity.test.sh` | Read-only | No |
| `check-skill-parity.sh` | The skill-layer drift guards: every `N slash commands` / `N-agent` / `N specialized` claim in the root `README.md` must match the real number of dirs under `claude/skills/` and files under `claude/agents/` (every occurrence, not the first); the Claude and shared-agent changelog/handoff skills must emit the same section headings, or cross-tool session resume breaks; `CLAUDE-GUIDE.md`'s slash-command table must list exactly the shipped skill dirs; and every skill dir under `claude/skills/` and `agents/skills/` must have a disposition row in `agents/skill-coverage.tsv` (`shared`, `claude-only`, or `agent-only`) — no duplicate, missing, or stale names, the dirs the scope implies, and a rationale for every runtime-specific skill. Also invokes `check-workflow-invariants.py`. Runs in the `checks` shards, step `skill-parity (self-test + checker)`. Tests: `tests/skill-parity.test.sh` | Read-only | No |
| `check-workflow-invariants.py` | Asserts the declared semantic anchors — small, reviewable regexes rather than whole-file hashes — in each runtime's shared workflow body, and holds that frontmatter and HTML comments cannot satisfy an instruction. Reaches CI through `check-skill-parity.sh`, which invokes it; its own fixtures run in the `checks` shards, step `capability and workflow contracts`. Tests: `tests/workflow-invariants.test.py` | Read-only | No |
| `check-capability-parity.py` | Validates the capability dispositions and read-only probes without launching a runtime or a hook; `--live-home` additionally reports installed-provider drift and unmodeled skill directories as advisory JSON. Presence or configuration is never taken as proof of runtime execution or hook trust. Runs in the `checks` shards, step `capability and workflow contracts`. Tests: `tests/capability-parity.test.py` | Read-only | No |
| `check-doc-refs.sh` | Fails when a tracked Markdown doc references a hook or skill *path* that is not on disk: `<Word>.hook.ts` / `<Word>.hook.sh` must exist under `claude/hooks/`, and a `(claude\|codex\|agents\|antigravity)/skills/<name>/` form must be a real directory — and when a relative Markdown link (`[text](path)`) in a tracked doc resolves to nothing on disk, which is why an otherwise unrelated documentation edit can trip this step; external URLs, in-page anchors, and placeholder targets are skipped, code blocks and inline code are stripped first, and the docs allowlisted in the script (`CHANGELOG.md` and its `docs/changelog/` archives, `SECURITY_FINDINGS_*.md`, `Plans/`, `docs/adr/`) may name removed files on purpose and are exempt from every check. Scope is otherwise deliberately narrow — a bare slash-command like `/clear` is not treated as a skill path, since many are Claude built-ins rather than repo dirs. Runs in the `checks` shards, step `doc-refs (self-test + checker)`. Tests: `tests/doc-refs.test.sh` | Read-only | No |
| `assemble-changelog.sh` | Validates per-PR changelog fragments (#626); check-only, and it never writes — the name is historical, from a fold mode removed in #661. A PR never edits `CHANGELOG.md`; it adds one fragment file under `changelog.d/` — named by convention after the branch with `/` turned to `-`, though any name of letters, digits, `.`, `_` and `-` ending in `.md` is valid (checked as a whole string, so an embedded newline is refused, and no two names may differ only in case), since two branches can share a slug — holding its entry exactly as it will read there. Two open PRs then never touch the same lines, which is what made every merge to `main` force a conflict on every other PR. Every fragment line is allowlisted by how it starts, so the parsed surface is finite: blank; a `## YYYY-MM-DD — TYPE(SCOPE)?: SUMMARY` heading at column 0 with single spaces and no tab, the type from the set `check-commit-format.sh` enforces and the summary holding no `[` `]` `&` (a link or entity can render as nothing) and at least one letter or digit, each entry needing at least one bullet; a `### ` subsection; a bullet (`- ` or `* ` indented 0–3 spaces); or a continuation indented 2+ spaces. Bullet and continuation text may not start with `<` `>` `|` `#` `=` — as written or after stripping every leading list prefix (whitespace, `- ` `* ` `+ ` and `1. ` `1) ` markers), so a `>` behind a nested list marker is refused rather than stripped — or be only `-` `*` `_` `=` `:` `|` characters (a thematic break, setext underline or table delimiter row). No line may contain, anywhere: `<!--`, `-->`, a triple backtick or `~~~`; `<` followed by a letter, `/`, `!` or `?` (inline HTML, refused even inside inline code, so placeholders are written `NAME`, not in angle brackets); `]:` (a link reference definition renders as nothing); or a control byte other than tab (#664). Inline code is otherwise fine. Several `## ` entries may share a fragment. `--check` refuses a line of any other shape (one message names the allowed shapes), a bad heading or date, an entry without a bullet, content before the first heading, a tab in a heading line, the same `##` heading twice among the pending fragments (in one file or two), CRLF, a non-`.md` or non-slug file in `changelog.d/`, a symlinked or unreadable `changelog.d/` or `CHANGELOG.md`, an unreadable fragment, a heading that is already an exact line anywhere in `CHANGELOG.md` (folded once already; a false match only refuses), a missing `CHANGELOG.md` or one whose line 1 is not the `# ` title, and a region above its first `## ` line holding anything but blank lines, that one title and the script's own pointer lines (constants `POINTER_1` / `POINTER_2`) verbatim; nothing below that line is read as Markdown. It is a pure content validator: it reads the working tree (the current directory, or `--root DIR`), runs no git and writes nothing; with no `--check` it prints usage and exits 2. The PR scope rule — a PR adds at most one fragment, modifies or renames none already on `main`, and adds no `## ` entry to `CHANGELOG.md` alongside one — needs the PR's diff, so it is not part of this script: the required `doc-truth` job in `ci.yml` enforces it on pull requests, in its step `Changelog fragments (PR scope)`. Folding is a reviewed manual step at release or handoff time, in a `docs: fold changelog fragments` PR: copy each fragment's entries above `CHANGELOG.md`'s first `## ` entry, newest date first, then `git rm` the fragments. It is not a bot push to `main`, because `main`'s required status checks refuse a commit that has not run them and a `GITHUB_TOKEN` push would never start them. Run `--check` before pushing a fragment. CI runs the content check in the `doc-truth` job, step `Changelog fragments (content check)`, and also through `tests/doc-refs.test.sh` (the script's self-test plus `--check` on the checkout's own fragments). Bash 3.2-safe, no `fd`/`rg`. Tests: `tests/assemble-changelog.test.sh`, run in CI through `tests/doc-refs.test.sh` | Read-only | No |
| `check-no-personal-data.sh` | Public-repo leak guard: fails when a *tracked* file carries a machine-specific home path embedding a real local username (`/home/<name>/…`, `/Users/<name>/…`, `C:\Users\<name>\…`). The backstop for a stray `git config --global` write, which lands in the tracked `.gitconfig` — real paths belong in the untracked `.gitconfig.local`. Runs in the `checks` shards, step `no-personal-data (self-test + checker)`. Tests: `tests/no-personal-data.test.sh` | Read-only | No |
| `check-install-integrity.sh` | Two static fresh-clone guards, promoted from discipline into CI; no install is performed. Exec bits: every tracked `*.sh` with a shebang must be mode 100755 in the git index, because `core.fileMode=false` locally lets a 100644 script be committed and any `[ -x … ]` guard then skips it silently. Marketplace arms: every `@marketplace` in `claude/plugins.txt` needs a matching registration arm in `setup.sh`. Runs in the `checks` shards, step `install-integrity (self-test + checker)`. Tests: `tests/install-integrity.test.sh` | Read-only | No |
| `check-commit-format.sh` | Conventional-commit lint over the commits a pull request adds — the backstop the `conventional-commit.sh` hook cannot be, since that binds only inside a Claude session and not to a commit made with `--no-verify` or outside Claude. Validates each subject as `type(scope)?!?: description` against the enforced type set; merge commits and revert auto-messages are skipped. Runs in the `commit-format` job on pull requests only, step `Lint PR commit messages (conventional commits)`. Tests: `tests/commit-format.test.sh` | Read-only | No |
| `check-hooks-wired.sh` | Warns when a hook file under `claude/hooks/` is not named among the live `~/.claude/settings.json` hook commands — the wiring lives in the private `claude-memory` repo, which is how every documented hook once went inert with nothing to catch it. It also checks the event a hook must be registered on where the filename alone is not enough (`EVENT_WIRING`: `PluginDriftCheck.hook.ts` on `SessionStart`, the only event it reports on). Advisory: exit 0 unless `--strict`. Not run in CI, which cannot see private settings; it is a local guard, run at every `cc` launch via `check-claude.sh`. CI checks the public template instead (`tests/settings-example.test.sh`). A hook the live settings omit is not reported when `claude/settings-optout.txt` lists it, unless the live settings file sets `"env": {"CHECK_HOOKS_REQUIRE_ALL": "1"}` (a full private setup does), which requires every hook; the key is read from the file, never the process environment. `setup.sh`'s summary warning runs this same check | Read-only | No |
| `check-skill-refs.sh` | Warns when orchestrate's `SKILL.md`, `claude/CLAUDE.md`, `claude/MULTI-AGENT.md` or CLAUDE-GUIDE's "The Workflow" section tells the model to run a skill (`/name`, or "the `name` skill") that is neither a `claude/skills/` dir nor a bundled skill or built-in command, or that is `"off"` in `skillOverrides`; a ref hedged with "if available" or "where enabled" on its line or the next is exempt. It reads the live `~/.claude/settings.json`, which lives in the private `claude-memory` repo, so it is a local guard run at every `cc` launch via `check-claude.sh`, not in CI (CI runs its self-test). Advisory: exit 0 unless `--strict` (`--quiet` drops the success line), and a skip when `jq` or the settings file is missing | Read-only | No |
| `review-bench.ts` | Sends the `review` cases under `evals/` to `claude`, `codex` and `agy`, and counts which known defects each one finds and which safe code it wrongly reports. It applies the cases' regex checks to the final reply, so scoring needs no judge model. A run that gives no answer is an error (exit 2), never a score. `--tag hard` runs only the harder cases, and `--json` includes each reply. `--dry-run` prints the number of model calls and makes none. Tests: `tests/review-bench.test.py`, run in CI through `tests/plugin-manifest.test.py` | Read-only (real model calls) | No |
| `codex-threads.sh` | Lists the GitHub Codex bot's unresolved PR review threads (`list --pr N`, or `--merged-since YYYY-MM-DD` across merged PRs) as TSV: PR, thread id, `path:line`, priority, outdated flag, title, link. Closes one out with `resolve --thread ID --reply TEXT`, which replies first and then resolves, and refuses an empty reply or a thread the bot did not open. Use it to answer each bot finding before merge: nothing blocks the merge on an open thread or files an issue for it afterwards. Resolving a PR's last bot thread also starts `codex-findings.yml`, which clears the PR's `codex-findings` label (GitHub has no workflow trigger for a resolved thread). Tests for that workflow's embedded labelling script: `tests/codex-findings-label.test.sh`. A failed or truncated read exits 1 rather than printing a partial list. Tests: `tests/codex-threads.test.sh` | Thread reply and resolve (`resolve` only) | No |

### Test suites

Every suite in `tests/` is wired into `.github/workflows/ci.yml`, where the
`checks` context is an aggregator over four parallel shards
(`checks (receipts|gates|runtime|checkers)`) grouped so slow suites do not queue
behind each other (#472). Locally, `run-tests.sh` runs the same
enumeration — `run-tests.sh --list`, `run-tests.sh <name>…`, or
`run-tests.sh --changed`.
Beyond the per-script suites named in the table above:

| Suite | What it pins |
| --- | --- |
| `tests/setup-fuzz-layouts.test.sh` | Seeded fuzzer over `setup.sh --yes --dry-run`: pseudo-random `$HOME` layouts (`.bashrc`, `.gitconfig`, `.claude`, `~/.agents/skills`, dangling links, a bun stub, `~/.codex`) each asserted byte-identical before and after. `SEED` reproduces a run and is printed on failure; `LAYOUTS` sets the count |
| `tests/launcher-regressions.test.py` | Runs setup in a temporary home and checks that the first Claude CLI invocation sees the public settings template when there is no private bootstrap (#776) |
| `tests/settings-example.test.sh` | The public counterpart of `check-hooks-wired.sh`: every `claude/hooks/*` file is registered in `claude/settings.example.json` unless `claude/settings-optout.txt` names it with a reason, nothing registered is missing, `check-hooks-wired.sh --strict` passes on the template yet still flags a hook missing that the list does not name, every command survives a `$HOME` with spaces, `statusLine` runs `statusline.sh`, the template holds no private keys, the symlink pass never links it, the README `bootstrap.sh` recipe's `--check` is read-only, and `setup.sh`'s `seed_claude_settings` creates `~/.claude/settings.json` once, never overwrites one, and only previews under `--dry-run` (#588). Run from `setup-dry-run.test.sh` |
| `tests/statusline.test.sh` | `claude/statusline.sh` renders both lines under the default bash, `bash --posix`, and `$STATUSLINE_BASH3` when it names a bash 3.x (skipped when unset; the settings template runs the script with `bash`, which is 3.2 on macOS); plus a static scan for bash 4+ builtins. Run from `setup-dry-run.test.sh`, and with `$STATUSLINE_BASH3` set to the real bash 3.2.57 build in the `doc-truth (bash 3.2)` job |
| `tests/hook-guards.test.sh` | A project's `.env` and `bunfig.toml` never reach the `*.hook.ts` hooks (#892), and command parsing in the PreToolUse Bash hooks: `conventional-commit.sh` extracts without `grep -P` (a shim rejects it), reads multi-line and blank-leading heredoc messages, and fails closed on an unreadable one; `worktree-guard.sh` blocks a branch switch anywhere in a compound command in a contended primary checkout, quoted options and separators included, while `git worktree` commands without a branch-op word and a `--` pathspec stay allowed. Run from `setup-dry-run.test.sh` |
| `tests/check-skill-refs.test.sh` | `check-skill-refs.sh` against a fixture repo and a temp `HOME`: an unhedged ref to an `"off"` skill fails `--strict`, the same ref hedged with "if available" or "where enabled" passes, paths, URLs, `changelog.d/` and `3/5` are not refs, a missing skill is flagged and an existing one is not, and a missing `settings.json` skips with exit 0 |
| `tests/lib-snapshot.sh` | Not a suite — the shared full-fidelity directory snapshot (every path, file hash, and symlink target) sourced by `setup-dry-run.test.sh` and `setup-fuzz-layouts.test.sh` so both compare identically |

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
commits, archives worktree metadata, and records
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

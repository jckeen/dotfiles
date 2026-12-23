#!/usr/bin/env bash
# agent-parity.test.sh — fixture tests for check-agent-parity.sh and
# gen-instruction-files.sh (ADR-0007).
# Builds throwaway repos under mktemp, COPIES the real checker + generator into
# each fixture (both resolve REPO_ROOT from their own location, so the copies
# root on the fixture), writes canon sources, generates the three instruction
# files, runs the checker, and asserts exit code + an output fragment. Run
# directly; exit 1 on any failure. Mirrors doc-truth.test.sh.
set -uo pipefail

# shellcheck source=claude/scripts/checker-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../checker-lib.sh"
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
REAL_CHECKER="$SCRIPT_DIR/../check-agent-parity.sh"
REAL_GEN="$SCRIPT_DIR/../gen-instruction-files.sh"
LIB="$SCRIPT_DIR/../checker-lib.sh"

pass=0
failed=0
R=""

# new_repo — fresh fixture repo with copies of the checker, generator, and lib
# at the paths they expect (claude/scripts/), so REPO_ROOT resolves to $R.
new_repo() {
  R="$(mktemp -d)"
  git -C "$R" init -q
  mkdir -p "$R/claude/scripts" "$R/codex" "$R/antigravity" \
    "$R/agents/canon/fragments"
  cp "$REAL_CHECKER" "$R/claude/scripts/check-agent-parity.sh"
  cp "$REAL_GEN" "$R/claude/scripts/gen-instruction-files.sh"
  cp "$LIB" "$R/claude/scripts/checker-lib.sh"
  chmod +x "$R/claude/scripts/check-agent-parity.sh" \
    "$R/claude/scripts/gen-instruction-files.sh"
  # Empty canon (no shared blocks): fragments then pass through verbatim.
  printf '%s\n' '# Canon (fixture)' > "$R/agents/canon/CANON.md"
  # Sources of the skills the generator copies to agents/skills/.
  w claude/skills/ci-cost/SKILL.md '# CI cost (fixture)'
  w claude/skills/stacked-prs/SKILL.md '# Stacked pull requests (fixture)'
}

# w <repo-relative path> <line>...  — write a file, one arg per line
w() {
  local p="$R/$1"
  shift
  mkdir -p "$(dirname "$p")"
  printf '%s\n' "$@" > "$p"
}

# gen — run the generator inside the fixture; returns its exit code and
# leaves stderr in $R/gen.err for message assertions.
gen() {
  (cd "$R" && ./claude/scripts/gen-instruction-files.sh > /dev/null 2> "$R/gen.err")
}

# gen_check — same, in --check mode (compare only, never write). Its exit code
# and stderr are what the currency contract is asserted on.
gen_check() {
  (cd "$R" && ./claude/scripts/gen-instruction-files.sh --check > /dev/null 2> "$R/gen.err")
}

# check <name> <expected-exit> [<required output fragment>]
check() {
  local name="$1" want="$2" frag="${3:-}"
  local out rc
  out="$(cd "$R" && ./claude/scripts/check-agent-parity.sh 2>&1)"
  rc=$?
  local ok=1
  [[ "$rc" -eq "$want" ]] || ok=0
  if [[ -n "$frag" ]] && ! grep -qF -- "$frag" <<<"$out"; then ok=0; fi
  if [[ "$ok" -eq 1 ]]; then
    pass=$((pass + 1))
    echo "ok   - $name"
  else
    failed=$((failed + 1))
    echo "FAIL - $name (want rc=$want frag='$frag'; got rc=$rc)"
    echo "$out" | sed 's/^/      | /'
  fi
  rm -rf "$R"
}

# assert <name> <condition-exit-code(0=pass)> — direct assertion helper for
# generator-only cases (no checker run).
assert() {
  local name="$1" rc="$2"
  if [[ "$rc" -eq 0 ]]; then
    pass=$((pass + 1))
    echo "ok   - $name"
  else
    failed=$((failed + 1))
    echo "FAIL - $name"
  fi
  rm -rf "$R"
}

# Lines crafted to satisfy every RULES regex in check-agent-parity.sh:
#   scoped-edits            -> "changes scoped to the request"
#   read-before-change      -> "read the surrounding code before"
#   verify-changes          -> "way to check the work" / "smallest useful test"
#   report-unrun-tests      -> "test you could not run"
#   no-commit-secrets       -> "never commit ... secret"
#   private-memory-split    -> "claude-memory"
#   doc-contract            -> "doc-contract"
#   one-owner-worktree      -> "one owner of the working tree"
#   adversarial-verification-> "verification is adversarial"
#   handoff-claim-repro     -> "claim to disprove"
#   two-floor-grounding     -> "two-floor grounding"
#   ci-cost                 -> "CI minutes are a budget"
#   stacked-prs             -> "Independent pull requests off the default branch are the default"
#   build-standards         -> "build standards hold in every language"
#   tests-assert-behavior   -> "a test asserts behavior"
#   real-engine-tests       -> "real engine or parser over ... hand-rolled regex"
claude_frag() {
  w agents/canon/fragments/claude.md \
    '# Claude global rules' \
    '- Keep changes scoped to the request.' \
    '- Read the surrounding code before changing behavior.' \
    '- Give yourself a way to check the work: run the smallest useful test.' \
    '- Report any test you could not run.' \
    '- Never commit secrets, tokens, or credentials.' \
    '- Private context lives in the claude-memory repo.' \
    '- A doc-contract is asserted in CI by check-doc-truth.' \
    '- One owner of the working tree at a time.' \
    '- Verification is adversarial, not an echo chamber.' \
    '- A handoff carries the claim to disprove and the exact repro command.' \
    '- Two-floor grounding: a project floor plus an external floor.' \
    '- Hosted CI minutes are a budget, in every repo.' \
    '- Independent pull requests off the default branch are the default.' \
    '- Build standards hold in every language.' \
    '- A test asserts behavior: call the code and check its result.' \
    '- Prefer the real engine or parser over a hand-rolled regex scanner in tests.'
}

# Antigravity side, same concepts in a different voice.
gemini_frag() {
  w agents/canon/fragments/antigravity.md \
    '# Antigravity global rules' \
    '- Keep edits scoped to the requested behavior.' \
    '- Read the surrounding code before changing it.' \
    '- Verify your changes with the smallest useful check.' \
    '- Report any test that could not be run.' \
    '- Never commit secrets, auth tokens, or credentials.' \
    '- Private notes live in the agy-memory and claude-memory repos.' \
    '- Respect the doc-contract enforced by check-doc-truth.' \
    '- One owner of the working tree at a time; use a separate worktree.' \
    '- Verification is adversarial: try to break the claim.' \
    '- Ask for the claim to disprove and the exact repro command.' \
    '- Two-floor grounding: verify a project floor and an external floor.' \
    '- Hosted CI minutes are a budget, in every repo.' \
    '- Independent pull requests off the default branch are the default.' \
    '- Build standards hold in every language.' \
    '- A test asserts behavior: call the code and check its result.' \
    '- Prefer the real engine or parser over a hand-rolled regex scanner in tests.'
}

# Codex side, same concepts in a third voice. $1 optionally names a rule
# label to OMIT (for the per-rule drift cases).
codex_frag() {
  local omit="${1:-}"
  local lines=('# Codex global rules')
  [[ "$omit" == scoped-edits ]] \
    || lines+=('- Keep the change scope tight: edits scoped to the request only.')
  [[ "$omit" == read-before-change ]] \
    || lines+=('- Read the surrounding code before you edit it.')
  [[ "$omit" == verify-changes ]] \
    || lines+=('- Verify meaningful changes with the smallest useful check.')
  [[ "$omit" == report-unrun-tests ]] \
    || lines+=('- Report any test you could not run.')
  [[ "$omit" == no-commit-secrets ]] \
    || lines+=('- Never commit secrets or API tokens to the repo.')
  [[ "$omit" == private-memory-split ]] \
    || lines+=('- Personal notes live in the codex-memory and claude-memory repos.')
  [[ "$omit" == doc-contract ]] \
    || lines+=('- Respect the doc-contract enforced by check-doc-truth.')
  [[ "$omit" == one-owner-worktree ]] \
    || lines+=('- One owner of the working tree at a time.')
  [[ "$omit" == adversarial-verification ]] \
    || lines+=('- Verification is adversarial, never an echo chamber.')
  [[ "$omit" == handoff-claim-repro ]] \
    || lines+=('- A handoff carries the claim to disprove and the repro command.')
  [[ "$omit" == two-floor-grounding ]] \
    || lines+=('- Two-floor grounding: a project floor and an external floor.')
  [[ "$omit" == ci-cost ]] \
    || lines+=('- Hosted CI minutes are a budget, in every repo.')
  [[ "$omit" == stacked-prs ]] \
    || lines+=('- Independent pull requests off the default branch are the default.')
  [[ "$omit" == build-standards ]] \
    || lines+=('- Build standards hold in every language.')
  [[ "$omit" == tests-assert-behavior ]] \
    || lines+=('- A test asserts behavior, never source text or a mock call.')
  [[ "$omit" == real-engine-tests ]] \
    || lines+=('- Prefer the real engine or parser over a hand-rolled regex or grammar scanner.')
  w agents/canon/fragments/codex.md "${lines[@]}"
}

# The root AGENTS.md cloud-agent brief. It is a generator target but is NOT held
# to the RULES phrase list, so the fixture fragment carries no concepts — that
# absence is itself the assertion that check 1 does not reach it.
cloud_frag() {
  w agents/canon/fragments/cloud.md \
    '# Repository guidance for cloud agents' \
    '- One pull request per finding.'
}

all_frags() {
  claude_frag
  gemini_frag
  codex_frag "${1:-}"
  cloud_frag
}

# --- Case 1: all files complete → pass ---------------------------------------
new_repo
all_frags
gen
check "all files carry all concepts passes" 0 "agent-parity"

# --- Case 2: concept dropped from one side → drift fail ----------------------
new_repo
all_frags doc-contract
gen
check "concept missing from one side fails as drift" 1 "doc-contract"

# --- Case 3/4: a generated file absent entirely → missing-file fail ----------
new_repo
claude_frag
gemini_frag
gen 2> /dev/null # fails: codex fragment missing, so codex/AGENTS.md never built
check "absent codex/AGENTS.md fails as missing" 1 "missing"

new_repo
claude_frag
codex_frag
gen 2> /dev/null
check "absent antigravity/GEMINI.md fails as missing" 1 "missing"

# --- Case 5: tightened regex — a bare keyword no longer satisfies a rule ----
# Old pattern matched the word "scope" anywhere; the sentence below contains
# "scope"/"scoped" talk but not the rule, and must now fail scoped-edits.
new_repo
all_frags scoped-edits
{
  echo '- The scope of this project is intentionally wide in scoped areas.'
} >> "$R/agents/canon/fragments/codex.md"
gen
check "bare 'scope' keyword no longer satisfies scoped-edits" 1 "scoped-edits"

# --- Cases 6-9: each lane-contract / two-floor rule can fail independently ---
for rule in one-owner-worktree adversarial-verification handoff-claim-repro \
  two-floor-grounding ci-cost stacked-prs build-standards tests-assert-behavior real-engine-tests; do
  new_repo
  all_frags "$rule"
  gen
  check "missing $rule fails as drift" 1 "$rule"
done

# Bare keywords ("regex", "parser") without the rule phrase do not satisfy real-engine-tests.
new_repo
all_frags real-engine-tests
{
  echo '- Write a parser test and keep regex checks fast.'
} >> "$R/agents/canon/fragments/codex.md"
gen
check "bare 'regex' and 'parser' keywords do not satisfy real-engine-tests" 1 "real-engine-tests"

# --- Case 10: hand-edit to a generated file → currency fail ------------------
new_repo
all_frags
gen
echo '- Sneaky hand-edited rule.' >> "$R/codex/AGENTS.md"
check "hand-edit to generated file fails currency check" 1 "stale or hand-edited"

# --- Case 11: canon edit without regeneration → currency fail ----------------
new_repo
all_frags
gen
echo '- New rule added to fragment but never regenerated.' \
  >> "$R/agents/canon/fragments/claude.md"
check "canon edit without regeneration fails currency check" 1 "stale or hand-edited"

# --- Case 12: include expansion — canon block lands in the output ------------
new_repo
w agents/canon/CANON.md \
  '# Canon (fixture)' \
  '<!-- canon:canary -->' \
  '- Canary rule from the canon block.' \
  '<!-- /canon:canary -->'
all_frags
printf '%s\n' '<!-- include:canary -->' >> "$R/agents/canon/fragments/codex.md"
gen
grep -qF -- '- Canary rule from the canon block.' "$R/codex/AGENTS.md"
assert "include marker expands to canon block content" $?

# --- Case 13: unknown include id → generator fails ---------------------------
new_repo
all_frags
printf '%s\n' '<!-- include:no-such-block -->' \
  >> "$R/agents/canon/fragments/codex.md"
! gen
assert "unknown canon block id fails generation" $?

# --- Case 14: canon block included by no fragment → generator fails ----------
new_repo
w agents/canon/CANON.md \
  '# Canon (fixture)' \
  '<!-- canon:orphan -->' \
  '- Orphaned shared rule reaching no agent.' \
  '<!-- /canon:orphan -->'
all_frags
! gen
assert "orphaned canon block fails generation" $?

# --- Case 15: malformed marker (trailing space) → generator fails loudly -----
# `<!-- include:canary -->␠` doesn't parse as a marker; without the leak guard
# it would ship literally in the instruction file with rc=0 — a shared rule
# silently reaching no agent (ADR-0007's named worst failure mode).
new_repo
w agents/canon/CANON.md \
  '# Canon (fixture)' \
  '<!-- canon:canary -->' \
  '- Canary rule from the canon block.' \
  '<!-- /canon:canary -->'
all_frags
printf '%s\n' '<!-- include:canary -->' >> "$R/agents/canon/fragments/codex.md"
printf '%s\n' '<!-- include:canary --> ' >> "$R/agents/canon/fragments/claude.md"
gen
[[ $? -ne 0 ]] && grep -q 'unexpanded' "$R/gen.err"
assert "trailing-space include marker fails generation loudly" $?

# --- Case 16: include marker inside a canon block → generator fails ----------
# Only fragment lines are expanded; a marker inside a block's content would
# otherwise be emitted literally into the shipped file.
new_repo
w agents/canon/CANON.md \
  '# Canon (fixture)' \
  '<!-- canon:canary -->' \
  '- Canary rule from the canon block.' \
  '<!-- include:smuggled -->' \
  '<!-- /canon:canary -->'
all_frags
printf '%s\n' '<!-- include:canary -->' >> "$R/agents/canon/fragments/codex.md"
gen
[[ $? -ne 0 ]] && grep -q 'unexpanded' "$R/gen.err"
assert "include marker inside a canon block fails generation loudly" $?

# --- Case 17: generator is idempotent -----------------------------------------
new_repo
all_frags
gen
h1="$(cat "$R/claude/CLAUDE.md" "$R/codex/AGENTS.md" "$R/antigravity/GEMINI.md" "$R/AGENTS.md" | sha256sum)"
gen
h2="$(cat "$R/claude/CLAUDE.md" "$R/codex/AGENTS.md" "$R/antigravity/GEMINI.md" "$R/AGENTS.md" | sha256sum)"
[[ "$h1" == "$h2" ]]
assert "running the generator twice changes nothing" $?

# --- Case 18: the root AGENTS.md is a generator target -----------------------
# The cloud-agent brief. It is built from fragments/cloud.md, and it is
# the ONLY target outside the RULES phrase list — so its enforcement rests
# entirely on the currency check, which these two cases pin.
new_repo
all_frags
gen
grep -qF -- '- One pull request per finding.' "$R/AGENTS.md" \
  && grep -qF -- 'GENERATED FILE' "$R/AGENTS.md"
assert "root AGENTS.md is generated from fragments/cloud.md with the banner" $?

new_repo
all_frags
gen
echo '- Sneaky hand-edited cloud rule.' >> "$R/AGENTS.md"
check "hand-edit to the root AGENTS.md fails currency check" 1 "stale or hand-edited"

# --- Case 19: a missing cloud fragment fails generation ----------------------
new_repo
claude_frag
gemini_frag
codex_frag
gen 2> /dev/null
grep -q 'fragments/cloud.md' "$R/gen.err"
assert "a missing cloud fragment fails generation by name" $?

# --- Case 20: a huge stale diff must not abort the --check loop (#443) --------
# The diff preview was `sed … | head -20`, which makes sed the pipe WRITER:
# once a diff outgrew the pipe buffer, head closed the read end, sed died of
# SIGPIPE, pipefail propagated 141 and set -e ended --check inside the loop.
# Later targets were then never compared and the operator saw a bare exit 141
# instead of the stale list. Same shape as #422. `claude` is the first tool in
# TOOLS, so the oversized diff lands on the first iteration and a second,
# later target proves the loop survived it.
new_repo
all_frags
gen
seq 1 200000 > "$R/claude/CLAUDE.md" # diff far larger than the 64 KiB pipe buffer
echo '- Sneaky hand-edited rule.' >> "$R/antigravity/GEMINI.md"
gen_check
rc=$?
[[ "$rc" -eq 1 ]] \
  && grep -qF -- 'stale or hand-edited' "$R/gen.err" \
  && grep -qF -- 'claude/CLAUDE.md' "$R/gen.err" \
  && grep -qF -- 'antigravity/GEMINI.md' "$R/gen.err"
assert "a huge stale diff still reports every stale target" $?

# --- Case 21: shared skills are copied from claude/skills to agents/skills ----
# agents/skills cannot hold a link out of its bundle (setup.sh refuses it), so
# Codex and Antigravity get a generated copy, held current like the other targets.
new_repo
all_frags
gen
cmp -s "$R/claude/skills/ci-cost/SKILL.md" "$R/agents/skills/ci-cost/SKILL.md" \
  && cmp -s "$R/claude/skills/stacked-prs/SKILL.md" "$R/agents/skills/stacked-prs/SKILL.md"
assert "shared skills are copied byte for byte into agents/skills" $?

new_repo
all_frags
gen
echo '- Hand-edited copy.' >> "$R/agents/skills/stacked-prs/SKILL.md"
check "hand-edit to a copied skill fails currency check" 1 "agents/skills/stacked-prs/SKILL.md"

new_repo
all_frags
gen
rm "$R/claude/skills/ci-cost/SKILL.md"
! gen && grep -qF 'claude/skills/ci-cost/SKILL.md' "$R/gen.err"
assert "a missing shared skill source fails generation by name" $?

echo "---"
echo "$pass passed, $failed failed"
[[ "$failed" -eq 0 ]]

#!/usr/bin/env bash
# skill-parity.test.sh — fixture tests for check-skill-parity.sh.
# Builds throwaway git repos under mktemp, copies the checker INTO the fixture
# (it resolves REPO_ROOT from its own location, not cwd), runs it, asserts exit
# code + an output fragment. Run directly; exit 1 on any failure. Mirrors
# install-integrity.test.sh.
set -uo pipefail

# shellcheck source=claude/scripts/checker-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../checker-lib.sh"
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
CHECKER="$SCRIPT_DIR/../check-skill-parity.sh"
LIB="$SCRIPT_DIR/../checker-lib.sh"

pass=0
failed=0
R=""

# new_repo — fresh mktemp git repo with the checker copied in at the same
# repo-relative path the real repo uses, so REPO_ROOT resolves to $R.
new_repo() {
  R="$(mktemp -d)"
  git -C "$R" init -q
  git -C "$R" config user.email t@t.test
  git -C "$R" config user.name test
  mkdir -p "$R/claude/scripts" "$R/claude/skills" "$R/agents/skills"
  cp "$CHECKER" "$R/claude/scripts/check-skill-parity.sh"
  cp "$LIB" "$R/claude/scripts/checker-lib.sh"
  cp "$SCRIPT_DIR/../check-workflow-invariants.py" "$R/claude/scripts/"
  chmod +x "$R/claude/scripts/check-skill-parity.sh"
}

# skill_files — populate a changelog+handoff skill pair under a side.
# usage: skill_files <side> <changelog-extra-headings-off?>  (kept simple below)

# write_skill <side> <skill> <heading>...  — write a SKILL.md with given headings
write_skill() {
  local side="$1" skill="$2"
  shift 2
  local p="$R/$side/skills/$skill/SKILL.md"
  mkdir -p "$(dirname "$p")"
  {
    printf '# %s skill\n\n' "$skill"
    local h
    for h in "$@"; do
      printf '### %s\n\nbody\n\n' "$h"
    done
  } > "$p"
}

# write_guide <skill>... — CLAUDE-GUIDE.md whose Slash Commands table lists
# exactly the given skills (plus non-slash tables the parser must ignore).
write_guide() {
  {
    printf '# Guide\n\n## Slash Commands\n\n| Command | Use |\n|---------|-----|\n'
    local s
    for s in "$@"; do
      printf '| `/%s` | use %s |\n' "$s" "$s"
    done
    printf '\n## Shell Commands\n\n| Command | Use |\n|---------|-----|\n| `cc` | launch |\n'
  } > "$R/CLAUDE-GUIDE.md"
}

# scaffold_good — README claiming N, exactly the changelog+handoff skill dirs,
# a matching "N-agent" claim + agent files, a CLAUDE-GUIDE table listing the
# same skills, and both sides' SKILL.md with all required headings.
scaffold_good() {
  printf '# Dotfiles\n\nProvides 2 slash commands and a 1-agent review orchestra.\n' > "$R/README.md"
  mkdir -p "$R/agents"
  printf 'changelog\tshared\nhandoff\tshared\n' > "$R/agents/skill-coverage.tsv"
  cat > "$R/agents/workflow-invariants.json" <<'JSON'
{"version":1,"workflows":{
  "changelog":{"record-change":{"description":"Record completed work","claude":["What changed"],"agents":["What changed"]}},
  "handoff":{"carry-context":{"description":"Carry completed work to the next session","claude":["What we did"],"agents":["What we did"]}}
}}
JSON
  write_guide changelog handoff
  # one agent file to match the "1-agent" claim
  mkdir -p "$R/claude/agents"
  printf '# reviewer\n' > "$R/claude/agents/reviewer.md"
  # exactly two skill dirs under claude/skills: changelog + handoff
  write_skill claude changelog "What changed" "Decisions made" "Known issues"
  write_skill agents changelog "What changed" "Decisions made" "Known issues"
  write_skill claude handoff "What we did" "Where we left off" "Key decisions made" \
    "Open issues" "Next steps" "Context for next session" "Operator-action queue"
  write_skill agents handoff "What we did" "Where we left off" "Key decisions made" \
    "Open issues" "Next steps" "Context for next session" "Operator-action queue"
}

# check <name> <expected-exit> [<required output fragment>]
check() {
  local name="$1" want="$2" frag="${3:-}"
  local out rc
  out="$("$R/claude/scripts/check-skill-parity.sh" 2>&1)"
  rc=$?
  local ok=1
  [ "$rc" -eq "$want" ] || ok=0
  if [ -n "$frag" ] && ! grep -qF -- "$frag" <<<"$out"; then ok=0; fi
  if [ "$ok" -eq 1 ]; then
    pass=$((pass + 1))
    echo "ok   - $name"
  else
    failed=$((failed + 1))
    echo "FAIL - $name (want rc=$want frag='$frag'; got rc=$rc)"
    echo "$out" | sed 's/^/      | /'
  fi
  rm -rf "$R"
}

# --- Case 1: GOOD — count matches, both pairs shaped correctly → exit 0 ------
new_repo
scaffold_good
check "good: count matches + shapes present passes" 0 "skill-parity: OK"

# --- Case 2: BAD (count) — README claims 3 but only 2 skill dirs → exit 1 ----
new_repo
scaffold_good
printf '# Dotfiles\n\nProvides 3 slash commands for daily use.\n' > "$R/README.md"
check "bad count: README claim mismatches skill dirs fails" 1 "README claims"

# --- Case 3: BAD (missing heading) — drop a required heading from a pair -----
new_repo
scaffold_good
# shared-agent handoff loses "### Open issues"
write_skill agents handoff "What we did" "Where we left off" "Key decisions made" \
  "Next steps" "Context for next session" "Operator-action queue"
check "bad shape: missing heading fails" 1 "missing heading"

# --- Case 4: BAD (agent count) — README says 1-agent but two agent files ------
new_repo
scaffold_good
printf '# scout\n' > "$R/claude/agents/scout.md"   # now 2 agents, claim still 1
check "bad agent count: README claim mismatches agent files fails" 1 "but claude/agents/ has 2"

# --- Case 5: BAD (guide omits a skill) — table drops handoff → exit 1 ---------
new_repo
scaffold_good
write_guide changelog   # handoff dir exists but the guide table lost its row
check "bad guide table: skill missing from CLAUDE-GUIDE fails" 1 \
  "missing from CLAUDE-GUIDE.md's Slash Commands table"

# --- Case 6: BAD (guide lists a non-skill) — e.g. a built-in like /verify -----
new_repo
scaffold_good
write_guide changelog handoff verify   # /verify has no claude/skills/ dir
check "bad guide table: non-skill row in CLAUDE-GUIDE fails" 1 \
  "claude/skills/verify/ does not exist"

# --- Case 7: BAD (guide missing entirely) → exit 1 ----------------------------
new_repo
scaffold_good
rm "$R/CLAUDE-GUIDE.md"
check "bad guide: missing CLAUDE-GUIDE.md fails" 1 "CLAUDE-GUIDE.md missing"

# --- Case 8: BAD (guide present, section missing) — the pipefail regression ---
# A guide with no parseable table must produce the [ERR] guard, not silently
# kill the whole script with zero output (grep under set -euo pipefail).
new_repo
scaffold_good
printf '# Guide\n\n## Shell Commands\n\n| Command | Use |\n|---------|-----|\n| `cc` | launch |\n' \
  > "$R/CLAUDE-GUIDE.md"
check "bad guide: no Slash Commands section fails loudly, not silently" 1 \
  "no parseable '## Slash Commands' table"

# --- Case 9: GOOD (commented-out row ignored) — HTML comments are stripped ----
new_repo
scaffold_good
printf '\n<!--\n| `/retired-skill` | gone |\n-->\n<!-- | `/also-gone` | inline comment | -->\n' \
  >> "$R/CLAUDE-GUIDE.md"
check "good guide: commented-out table rows are ignored" 0 "skill-parity: OK"

# --- Case 10: BAD (partial count bump) — a non-first stale claim still fails --
# One agent file; README's "N-agent" claim agrees but a later "N specialized"
# mention is stale. A first-match-only checker would pass this.
new_repo
scaffold_good
printf '# Dotfiles\n\nProvides 2 slash commands and a 1-agent review orchestra.\nAlso ships 2 specialized review agents.\n' \
  > "$R/README.md"
check "bad partial bump: stale 'N specialized' claim fails" 1 "but claude/agents/ has 1"

# --- Case 11: BAD (partial count bump, skills) — second claim stale -----------
new_repo
scaffold_good
printf '# Dotfiles\n\nProvides 2 slash commands and a 1-agent review orchestra.\nElsewhere: 3 slash commands.\n' \
  > "$R/README.md"
check "bad partial bump: stale second 'N slash commands' claim fails" 1 \
  "README claims '3 slash commands'"

# --- Case 12: BAD (coverage) — every workflow needs an explicit disposition --
new_repo
scaffold_good
grep -v '^handoff' "$R/agents/skill-coverage.tsv" > "$R/agents/skill-coverage.tsv.tmp"
mv "$R/agents/skill-coverage.tsv.tmp" "$R/agents/skill-coverage.tsv"
check "bad coverage: unclassified Claude/shared skill fails" 1 \
  "missing from agents/skill-coverage.tsv"

# The existing entry point must enforce the adjacent semantic contract too.
new_repo
scaffold_good
rm "$R/agents/workflow-invariants.json"
check "bad invariants: missing semantic contract fails" 1 \
  "workflow invariant contract"

echo "---"
echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]

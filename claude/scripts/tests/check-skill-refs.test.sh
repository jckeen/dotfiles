#!/usr/bin/env bash
# check-skill-refs.test.sh — check-skill-refs.sh against a fixture repo and a
# temp HOME: an unhedged ref to an "off" skill fails --strict, the same ref
# hedged with "if available" or "where enabled" passes, paths/URLs/fractions
# never count as refs, and a missing settings.json is a skip (exit 0).
# Run directly; exit 1 on any failure.
set -uo pipefail

# shellcheck source=claude/scripts/checker-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../checker-lib.sh"
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

pass=0
failed=0
ok()   { pass=$((pass + 1));   echo "ok   - $1"; }
fail() { failed=$((failed + 1)); echo "FAIL - $1"; }

command -v jq >/dev/null 2>&1 || { echo "check-skill-refs: jq is required" >&2; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
R="$T/repo"
mkdir -p "$R/claude/scripts" "$R/claude/skills/orchestrate" "$R/claude/skills/changelog" "$T/fake-home/.claude"
cp "$REPO_ROOT/claude/scripts/check-skill-refs.sh" "$REPO_ROOT/claude/scripts/checker-lib.sh" "$R/claude/scripts/"
printf '{"skillOverrides": {"changelog": "off"}}\n' >"$T/fake-home/.claude/settings.json"
ORCH="$R/claude/skills/orchestrate/SKILL.md"
run() { HOME="$T/fake-home" "$R/claude/scripts/check-skill-refs.sh" --strict >"$T/out" 2>&1; }

printf '# x\n\n1. Log it with `/changelog`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "unhedged ref to an off skill fails --strict"
else fail "unhedged ref to an off skill fails --strict"; cat "$T/out"; fi

printf '# x\n\n1. Log it (`/changelog` if\n   available).\n' >"$ORCH"
if run; then ok "ref hedged with 'if available' passes"
else fail "ref hedged with 'if available' passes"; cat "$T/out"; fi

printf '# x\n\n7. **Changelog** — `/changelog` where enabled\n' >"$ORCH"
if run; then ok "ref hedged with 'where enabled' passes"
else fail "ref hedged with 'where enabled' passes"; cat "$T/out"; fi

for condition in 'if available_count is zero' 'if enabledByDefault is false' 'where it is enabled2' 'if availablex'; do
  printf '/changelog %s.\n' "$condition" >"$ORCH" || exit 1
  rc=0
  run || rc=$?
  if [ "$rc" -eq 1 ] && grep -Fq 'changelog — off in skillOverrides' "$T/out"; then
    ok "identifier in '$condition' leaves the disabled skill flagged"
  else
    fail "identifier in '$condition' leaves the disabled skill flagged (exit $rc)"
    cat "$T/out"
  fi
done

printf 'Where they are ENABLED, `/changelog` records changes.\n' >"$ORCH" || exit 1
if run && grep -Fq 'skill refs OK' "$T/out"; then ok "a complete mixed-case hedge still covers the following ref"
else fail "a complete mixed-case hedge still covers the following ref"; cat "$T/out"; fi

for word in skillfully skillet skillset skill2 skill_name; do
  printf 'Use `bash` %s.\n' "$word" >"$ORCH" || exit 1
  if run && grep -Fq 'skill refs OK' "$T/out"; then
    ok "'$word' is not the named-reference keyword"
  else
    fail "'$word' is not the named-reference keyword"
    cat "$T/out"
  fi
done

printf '%s\n' 'Use the `bash` skill, then use the `changelog` skill.' >"$ORCH" || exit 1
rc=0
run || rc=$?
if [ "$rc" -eq 1 ] && grep -Fq 'bash — no such skill' "$T/out" \
  && grep -Fq 'changelog — off in skillOverrides' "$T/out"; then
  ok "complete named references still flag missing and disabled skills"
else
  fail "complete named references still flag missing and disabled skills (exit $rc)"
  cat "$T/out"
fi

printf '%s\n' 'Use the `changelog` skill (if available).' >"$ORCH" || exit 1
if run && grep -Fq 'skill refs OK' "$T/out"; then
  ok "a hedge immediately after a named reference still exempts it"
else
  fail "a hedge immediately after a named reference still exempts it"
  cat "$T/out"
fi

printf '%s\n' 'Use Codex'"'"'s `changelog` skill.' >"$ORCH" || exit 1
if run && grep -Fq 'skill refs OK' "$T/out"; then
  ok "another runtime's possessive still exempts a complete named reference"
else
  fail "another runtime's possessive still exempts a complete named reference"
  cat "$T/out"
fi

printf '# x\n\nSee `/home/you/x`, https://code.claude.com/docs/en/hooks, changelog.d/, 3/5 and ~/.claude/skills.\n' >"$ORCH"
if run; then ok "paths, URLs and fractions are not refs"
else fail "paths, URLs and fractions are not refs"; cat "$T/out"; fi

printf '# x\n\nRun `/nosuch` and `/orchestrate`.\n' >"$ORCH"
if ! run && grep -q 'nosuch — no such skill' "$T/out" && ! grep -q 'orchestrate —' "$T/out"; then
  ok "missing skill flagged, existing skill not"
else fail "missing skill flagged, existing skill not"; cat "$T/out"; fi

printf '# x\n\n1. Run `/changelog`.\n2. Run `/simplify` if available.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a hedge in the next sentence does not cover an unhedged off ref"
else fail "a hedge in the next sentence does not cover an unhedged off ref"; cat "$T/out"; fi

printf '# x\n\nLog it with `/changelog`. Then simplify (`/simplify` if available).\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "two sentences on one line are judged separately"
else fail "two sentences on one line are judged separately"; cat "$T/out"; fi

printf '# x\n\n- Record the work with `/changelog`\n  where it is enabled, then stop.\n' >"$ORCH"
if run; then ok "a hedge wrapped onto the next line of the same sentence still exempts"
else fail "a hedge wrapped onto the next line of the same sentence still exempts"; cat "$T/out"; fi

printf '# x\n\n3. Review with `/changelog` (the `review` skill if available).\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a hedged parenthetical does not exempt the mandatory ref before it"
else fail "a hedged parenthetical does not exempt the mandatory ref before it"; cat "$T/out"; fi

printf '# x\n\nRun `/orchestrate`,`/nosuch`.\n' >"$ORCH"
if ! run && grep -q 'nosuch — no such skill' "$T/out"; then ok "a ref right after a comma is still seen"
else fail "a ref right after a comma is still seen"; cat "$T/out"; fi

printf '# x\n\nUse `/changelog` after Codex'"'"'s review.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "another runtime named elsewhere in the clause does not exempt the ref"
else fail "another runtime named elsewhere in the clause does not exempt the ref"; cat "$T/out"; fi

printf '# x\n\nThen run Codex'"'"'s `/changelog` skill on the result.\n' >"$ORCH"
if run; then ok "a ref the other runtime's possessive names directly is exempt"
else fail "a ref the other runtime's possessive names directly is exempt"; cat "$T/out"; fi

printf '# x\n\nIf available, run `/changelog` on the branch.\n' >"$ORCH"
if run; then ok "a hedge at the start of the sentence covers the ref after it"
else fail "a hedge at the start of the sentence covers the ref after it"; cat "$T/out"; fi

printf '# x\n\nRun `/changelog` (if available), then stop.\n' >"$ORCH"
if run; then ok "a hedge in parentheses right after the ref covers it"
else fail "a hedge in parentheses right after the ref covers it"; cat "$T/out"; fi

printf '# x\n\nRun Codex'"'"'s `/changelog` and then our `/changelog`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a possessive covers one occurrence, not the name"
else fail "a possessive covers one occurrence, not the name"; cat "$T/out"; fi

printf '# x\n\nAfter Codex'"'"'s review, run our `/changelog`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a possessive with no ref inside it covers nothing"
else fail "a possessive with no ref inside it covers nothing"; cat "$T/out"; fi

printf '# x\n\nRun Codex'"'"'s `/review` if available, then `/changelog`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a hedge after an already-covered ref does not carry to the next"
else fail "a hedge after an already-covered ref does not carry to the next"; cat "$T/out"; fi

printf '# x\n\nRun `/changelog`, then use a cached report if available.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a hedge in a later clause does not reach back across the comma"
else fail "a hedge in a later clause does not reach back across the comma"; cat "$T/out"; fi

printf '# x\n\nRun `/changelog` and, if available, `/orchestrate`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out" && ! grep -q 'orchestrate —' "$T/out"; then ok "a hedge after a comma covers the ref that follows it, not the one before"
else fail "a hedge after a comma covers the ref that follows it, not the one before"; cat "$T/out"; fi

printf '# x\n\nRun `/orchestrate` and, if available, `/changelog`.\n' >"$ORCH"
if run; then ok "the ref after a mid-sentence hedge is covered"
else fail "the ref after a mid-sentence hedge is covered"; cat "$T/out"; fi

printf '# x\n\nRun `/changelog` and attach a screenshot if available.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a hedge about something else in the same clause does not cover the ref"
else fail "a hedge about something else in the same clause does not cover the ref"; cat "$T/out"; fi

printf '# x\n\nLog — `/changelog`, then attach a screenshot if available.\n' >"$ORCH"
if ! LC_ALL=C.UTF-8 run && grep -q 'changelog — off' "$T/out"; then ok "multibyte text before the ref does not shift the offsets under a UTF-8 locale"
else fail "multibyte text before the ref does not shift the offsets under a UTF-8 locale"; cat "$T/out"; fi

printf '# x\n\nIf available, attach a screenshot but always run `/changelog`.\n' >"$ORCH"
if ! run && grep -q 'changelog — off' "$T/out"; then ok "a leading hedge does not reach a ref past other words"
else fail "a leading hedge does not reach a ref past other words"; cat "$T/out"; fi

printf '# x\n\n- If available, run `/changelog`.\n1. If available, use `/changelog` too.\n' >"$ORCH"
if run; then ok "a leading hedge works inside a bullet or numbered item"
else fail "a leading hedge works inside a bullet or numbered item"; cat "$T/out"; fi

# The guide selects only its Workflow section. Both it and the next file
# must emit the same diagnostics and line numbers with Windows newlines.
for ending in LF CRLF; do
  eol=$'\n'
  if [ "$ending" = CRLF ]; then eol=$'\r\n'; fi
  printf '%s%s' '# Guide' "$eol" '## The Workflow' "$eol" '- Run /changelog.' "$eol" \
    '## Other' "$eol" '- Ignore /outside.' "$eol" >"$R/CLAUDE-GUIDE.md" || exit 1
  printf '%s%s' '# Next' "$eol" '- Run /nosuch.' "$eol" >"$R/claude/MULTI-AGENT.md" || exit 1
  rc=0
  run || rc=$?
  if [ "$rc" -eq 1 ] && grep -Fq 'CLAUDE-GUIDE.md:3: changelog — off' "$T/out" \
    && grep -Fq 'claude/MULTI-AGENT.md:2: nosuch — no such skill' "$T/out" \
    && ! grep -Fq 'outside' "$T/out"; then
    ok "$ending guide and following file report both findings at original lines"
  else
    fail "$ending guide and following file (exit $rc)"
    cat "$T/out"
  fi
  if [ "$ending" = LF ]; then cp "$T/out" "$T/lf" || exit 1; fi
done
if cmp -s "$T/lf" "$T/out"; then ok 'LF and CRLF findings match'
else fail 'LF and CRLF findings differ'; fi

rm "$T/fake-home/.claude/settings.json"
if run && grep -q 'skipping' "$T/out"; then ok "missing settings.json skips with exit 0"
else fail "missing settings.json skips with exit 0"; cat "$T/out"; fi

echo "check-skill-refs: $pass passed, $failed failed"
[ "$failed" -eq 0 ]

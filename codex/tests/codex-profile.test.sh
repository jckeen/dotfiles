#!/usr/bin/env bash
# codex-profile.test.sh — a second-account Codex home shares the default
# instructions through links, keeps its login and sessions to itself, never
# overwrites anything, and cxw launches cx on it.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
LINK="$REPO_ROOT/codex/link-codex-profile.sh"

pass=0
failed=0

ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
fail() { failed=$((failed + 1)); echo "FAIL - $1"; }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
REAL_PATH="$PATH"

new_home() {
  export HOME="$ROOT/$1"
  BASE="$HOME/.codex"
  PROFILE="$HOME/.codex-work"
  mkdir -p "$BASE/skills/s" "$BASE/rules" "$BASE/sessions" "$HOME/.claude"
  echo '# rules' > "$BASE/AGENTS.md"
  echo '{}' > "$BASE/hooks.json"
  echo 'model = "m"' > "$BASE/config.toml"
  echo '{"tokens":"personal"}' > "$BASE/auth.json"
}

# ── fresh profile ────────────────────────────────────────────────────────
new_home fresh
if "$LINK" "$PROFILE" >/dev/null 2>&1; then ok "fresh profile wires"; else fail "fresh profile wires"; fi
linked=1
for name in AGENTS.md hooks.json skills rules; do
  [ "$(readlink "$PROFILE/$name" 2>/dev/null)" = "$BASE/$name" ] || linked=0
done
[ "$linked" -eq 1 ] && ok "shared entries link to ~/.codex" || fail "shared entries link to ~/.codex"
[ ! -e "$PROFILE/auth.json" ] && ok "login is not shared" || fail "login is not shared"
[ ! -e "$PROFILE/sessions" ] && ok "sessions are not shared" || fail "sessions are not shared"
[ ! -e "$PROFILE/plugins" ] && [ ! -L "$PROFILE/plugins" ] \
  && ok "an entry the default home lacks is not linked" \
  || fail "an entry the default home lacks is not linked"
[ -f "$PROFILE/config.toml" ] && [ ! -L "$PROFILE/config.toml" ] \
  && [ "$(cat "$PROFILE/config.toml")" = 'model = "m"' ] \
  && ok "config.toml is seeded as a regular file" || fail "config.toml is seeded as a regular file"
[ "$(stat -c %a "$PROFILE")" = 700 ] && ok "profile is private" || fail "profile is private"

echo 'model = "work"' > "$PROFILE/config.toml"
before="$(ls -la "$PROFILE")"
"$LINK" "$PROFILE" >/dev/null 2>&1; rerun=$?
after="$(ls -la "$PROFILE")"
[ "$rerun" -eq 0 ] && [ "$before" = "$after" ] && ok "re-run is a no-op" || fail "re-run is a no-op"
[ "$(cat "$PROFILE/config.toml")" = 'model = "work"' ] \
  && ok "the profile's own config.toml is kept" || fail "the profile's own config.toml is kept"
"$LINK" --check "$PROFILE" >/dev/null 2>&1 && ok "--check passes a wired profile" \
  || fail "--check passes a wired profile"

# ── nothing is overwritten ───────────────────────────────────────────────
new_home conflict
mkdir -p "$PROFILE/rules" "$PROFILE/skills"
echo own > "$PROFILE/AGENTS.md"
echo kept > "$PROFILE/rules/r"
"$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 1 ] && ok "a real file in the way exits 1" || fail "a real file in the way exits 1 (rc=$rc)"
[ "$(cat "$PROFILE/AGENTS.md")" = own ] && [ "$(cat "$PROFILE/rules/r")" = kept ] \
  && ok "real files are left alone" || fail "real files are left alone"
[ "$(readlink "$PROFILE/skills")" = "$BASE/skills" ] \
  && ok "an empty directory yields to the link" || fail "an empty directory yields to the link"

new_home check
"$LINK" --check "$PROFILE" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 1 ] && [ ! -e "$PROFILE" ] && ok "--check writes nothing" || fail "--check writes nothing"

# ── refused targets ──────────────────────────────────────────────────────
new_home refuse
for bad in "$BASE" "$HOME/./.codex" "$BASE/sub" "$HOME" relative; do
  "$LINK" "$bad" >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 2 ] && ok "refuses $bad" || fail "refuses $bad (rc=$rc)"
done
[ ! -e "$BASE/AGENTS.md/AGENTS.md" ] && [ -f "$BASE/AGENTS.md" ] \
  && ok "default home untouched" || fail "default home untouched"

# ── cxw ──────────────────────────────────────────────────────────────────
new_home launcher
mkdir -p "$ROOT/dev"
ln -s "$REPO_ROOT" "$ROOT/dev/dotfiles"
echo "$ROOT/dev" > "$HOME/.claude/dev-dir"
unset CODEX_HOME CODEX_WORK_HOME _DEV_DIR_CACHE DOTFILES_DEV_DIR CODEX_MEMORY_REPO AGY_MEMORY_REPO
# shellcheck source=../../.bash_aliases
source "$REPO_ROOT/.bash_aliases"
export PATH="$REAL_PATH"
# shellcheck disable=SC2120  # called by cxw with its args, not directly from this file
cx() { echo "home=${CODEX_HOME:-unset} child=$(sh -c 'echo "${CODEX_HOME:-unset}"') args=$*"; }

out="$(cxw login 2>&1)"
[ "$out" = "home=$PROFILE child=$PROFILE args=login" ] \
  && ok "cxw runs cx on the work home with its args" || fail "cxw runs cx on the work home with its args ($out)"
[ -L "$PROFILE/AGENTS.md" ] && ok "cxw wires the profile first" || fail "cxw wires the profile first"
cxw >/dev/null 2>&1
[ -z "${CODEX_HOME:-}" ] && ok "cxw leaves the shell on the default account" \
  || fail "cxw leaves the shell on the default account"

out="$(CODEX_WORK_HOME="$HOME/.codex-other" cxw 2>&1)"
[ "$out" = "home=$HOME/.codex-other child=$HOME/.codex-other args=" ] \
  && ok "CODEX_WORK_HOME overrides the directory" || fail "CODEX_WORK_HOME overrides the directory ($out)"

rm "$PROFILE/AGENTS.md"
echo own > "$PROFILE/AGENTS.md"
out="$(cxw 2>&1)"; cxw_rc=$?
[ "$cxw_rc" -eq 1 ] && [[ "$out" != *"home="* ]] && ok "cxw refuses an unwired profile" \
  || fail "cxw refuses an unwired profile ($out)"

echo "# $pass passed, $failed failed"
[ "$failed" -eq 0 ]

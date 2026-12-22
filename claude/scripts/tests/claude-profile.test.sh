#!/usr/bin/env bash
# claude-profile.test.sh — a second-account profile shares the default config
# through links, never overwrites anything, and ccw launches cc on it.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
LINK="$SCRIPT_DIR/../link-claude-profile.sh"

pass=0
failed=0

ok()   { pass=$((pass + 1)); echo "ok   - $1"; }
fail() { failed=$((failed + 1)); echo "FAIL - $1"; }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
REAL_PATH="$PATH"

new_home() {
  export HOME="$ROOT/$1"
  BASE="$HOME/.claude"
  PROFILE="$HOME/.claude-work"
  mkdir -p "$BASE/skills" "$BASE/projects/-p/memory" "$BASE/plugins"
  echo '{"hooks":{}}' > "$BASE/settings.json"
  echo '# rules' > "$BASE/CLAUDE.md"
  echo 'secret' > "$BASE/.credentials.json"
  echo '{"mcpServers":{"github":{"type":"http","url":"https://example.invalid/mcp"}},"oauthAccount":{"emailAddress":"base"}}' \
    > "$HOME/.claude.json"
}

# ── fresh profile ────────────────────────────────────────────────────────
new_home fresh
if "$LINK" "$PROFILE" >/dev/null 2>&1; then ok "fresh profile wires"; else fail "fresh profile wires"; fi
linked=1
for name in settings.json CLAUDE.md skills plugins projects; do
  [ "$(readlink "$PROFILE/$name" 2>/dev/null)" = "$BASE/$name" ] || linked=0
done
[ "$linked" -eq 1 ] && ok "shared entries link to ~/.claude" || fail "shared entries link to ~/.claude"
[ -d "$PROFILE/projects/-p/memory" ] && ok "memory is reachable through the profile" \
  || fail "memory is reachable through the profile"
[ ! -e "$PROFILE/.credentials.json" ] && [ ! -L "$PROFILE/.credentials.json" ] \
  && ok "credentials are not shared" || fail "credentials are not shared"
[ ! -e "$PROFILE/agents" ] && [ ! -L "$PROFILE/agents" ] \
  && ok "an entry the default profile lacks is not linked" \
  || fail "an entry the default profile lacks is not linked"
[ "$(jq -c '.mcpServers | keys' "$PROFILE/.claude.json")" = '["github"]' ] \
  && ok "MCP servers are copied" || fail "MCP servers are copied"
[ "$(jq -r '.oauthAccount // "none"' "$PROFILE/.claude.json")" = "none" ] \
  && ok "account state is not copied" || fail "account state is not copied"

before="$(ls -la "$PROFILE"; cat "$PROFILE/.claude.json")"
"$LINK" "$PROFILE" >/dev/null 2>&1; rerun=$?
after="$(ls -la "$PROFILE"; cat "$PROFILE/.claude.json")"
[ "$rerun" -eq 0 ] && [ "$before" = "$after" ] && ok "re-run is a no-op" || fail "re-run is a no-op"
"$LINK" --check "$PROFILE" >/dev/null 2>&1 && ok "--check passes a wired profile" \
  || fail "--check passes a wired profile"

# ── state dirs the default profile has not created yet ───────────────────
new_home unborn
rmdir "$BASE/plugins"
rm -rf "$BASE/projects"
"$LINK" "$PROFILE" >/dev/null 2>&1
shared=1
for name in plugins projects file-history; do
  [ -d "$BASE/$name" ] && [ "$(readlink "$PROFILE/$name" 2>/dev/null)" = "$BASE/$name" ] || shared=0
done
[ "$shared" -eq 1 ] && ok "state dirs are created in ~/.claude and linked" \
  || fail "state dirs are created in ~/.claude and linked"
new_home unborn-check
rm -rf "$BASE/projects"
"$LINK" --check "$PROFILE" >/dev/null 2>&1
[ ! -e "$BASE/projects" ] && [ ! -e "$BASE/file-history" ] && ok "--check does not create state dirs" \
  || fail "--check does not create state dirs"

# ── session sidecars (#591) ──────────────────────────────────────────────
# A session resumed on the other account needs its todos and tasks, which are
# account-neutral; session-env can carry account-bound environment, so it stays
# per profile.
new_home sidecars
mkdir -p "$BASE/todos" "$BASE/tasks" "$BASE/session-env/s1"
echo '[]' > "$BASE/todos/s1.json"
"$LINK" "$PROFILE" >/dev/null 2>&1
[ "$(readlink "$PROFILE/todos" 2>/dev/null)" = "$BASE/todos" ] \
  && [ "$(readlink "$PROFILE/tasks" 2>/dev/null)" = "$BASE/tasks" ] \
  && [ -f "$PROFILE/todos/s1.json" ] \
  && ok "todos and tasks are shared" || fail "todos and tasks are shared"
[ ! -e "$PROFILE/session-env" ] && [ ! -L "$PROFILE/session-env" ] \
  && ok "session-env stays per account" || fail "session-env stays per account"
new_home sidecars-unborn
"$LINK" "$PROFILE" >/dev/null 2>&1
[ -d "$BASE/todos" ] && [ -d "$BASE/tasks" ] \
  && [ "$(readlink "$PROFILE/todos" 2>/dev/null)" = "$BASE/todos" ] \
  && [ "$(readlink "$PROFILE/tasks" 2>/dev/null)" = "$BASE/tasks" ] \
  && ok "todos and tasks are created in ~/.claude and linked" \
  || fail "todos and tasks are created in ~/.claude and linked"
rm -rf "$BASE/tasks"
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports a removed tasks dir"; else ok "--check reports a removed tasks dir"; fi
[ ! -e "$BASE/tasks" ] && ok "--check does not recreate tasks" || fail "--check does not recreate tasks"
new_home sidecars-private
mkdir -p "$PROFILE/todos"
echo '[]' > "$PROFILE/todos/own.json"
if "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "a populated private todos dir is drift"; else ok "a populated private todos dir is drift"; fi
[ -f "$PROFILE/todos/own.json" ] && [ ! -L "$PROFILE/todos" ] \
  && ok "a populated private todos dir is kept" || fail "a populated private todos dir is kept"

# ── without jq the MCP servers cannot be compared, so it is not "wired" ──
new_home nojq
NOJQ="$ROOT/nojq-bin"
mkdir -p "$NOJQ"
for tool in bash sh mkdir chmod rmdir ln readlink mktemp mv rm env basename dirname; do
  ln -s "$(command -v "$tool")" "$NOJQ/$tool"
done
if PATH="$NOJQ" "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "missing jq is drift"; else ok "missing jq is drift"; fi
[ -L "$PROFILE/settings.json" ] && ok "links are still made without jq" || fail "links are still made without jq"

# ── MCP sync preserves the profile's own account state ───────────────────
echo '{"oauthAccount":{"emailAddress":"work"},"mcpServers":{}}' > "$PROFILE/.claude.json"
"$LINK" "$PROFILE" >/dev/null 2>&1
[ "$(jq -r '.oauthAccount.emailAddress' "$PROFILE/.claude.json")" = "work" ] \
  && [ "$(jq -c '.mcpServers | keys' "$PROFILE/.claude.json")" = '["github"]' ] \
  && ok "MCP sync keeps the profile's account state" || fail "MCP sync keeps the profile's account state"

# ── nothing is overwritten ───────────────────────────────────────────────
new_home occupied
mkdir -p "$PROFILE/projects/-x" "$PROFILE/skills"
echo 'transcript' > "$PROFILE/projects/-x/a.jsonl"
echo '{"own":true}' > "$PROFILE/settings.json"
if "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "real entries refuse"; else ok "real entries refuse"; fi
[ "$(cat "$PROFILE/projects/-x/a.jsonl")" = "transcript" ] && [ ! -L "$PROFILE/projects" ] \
  && ok "a populated directory is kept" || fail "a populated directory is kept"
[ "$(cat "$PROFILE/settings.json")" = '{"own":true}' ] && ok "a real file is kept" || fail "a real file is kept"
[ -L "$PROFILE/skills" ] && ok "an empty directory yields to the link" \
  || fail "an empty directory yields to the link"

new_home foreign
mkdir -p "$PROFILE" "$HOME/elsewhere"
ln -s "$HOME/elsewhere" "$PROFILE/skills"
if "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "a foreign link refuses"; else ok "a foreign link refuses"; fi
[ "$(readlink "$PROFILE/skills")" = "$HOME/elsewhere" ] && ok "a foreign link is kept" \
  || fail "a foreign link is kept"

# ── account state stays this profile's own file ──────────────────────────
new_home state-link
"$LINK" "$PROFILE" >/dev/null 2>&1
rm "$PROFILE/.claude.json"
ln -s "$HOME/.claude.json" "$PROFILE/.claude.json"
if "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "a linked .claude.json is drift"; else ok "a linked .claude.json is drift"; fi
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports a linked .claude.json"; else ok "--check reports a linked .claude.json"; fi
echo '{"mcpServers":{},"oauthAccount":{"emailAddress":"other"}}' > "$HOME/other.json"
ln -sfn "$HOME/other.json" "$PROFILE/.claude.json"
"$LINK" "$PROFILE" >/dev/null 2>&1
[ "$(readlink "$PROFILE/.claude.json")" = "$HOME/other.json" ] \
  && [ "$(jq -c '.mcpServers' "$HOME/other.json")" = '{}' ] \
  && ok "a linked .claude.json is neither replaced nor written through" \
  || fail "a linked .claude.json is neither replaced nor written through"

# ── a shared state dir removed after wiring ──────────────────────────────
new_home state-gone
"$LINK" "$PROFILE" >/dev/null 2>&1
rm -rf "$BASE/projects"
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports a removed state dir"; else ok "--check reports a removed state dir"; fi
[ ! -e "$BASE/projects" ] && ok "--check does not recreate it" || fail "--check does not recreate it"
"$LINK" "$PROFILE" >/dev/null 2>&1 && [ -d "$BASE/projects" ] && "$LINK" --check "$PROFILE" >/dev/null 2>&1 \
  && ok "a re-run recreates it" || fail "a re-run recreates it"

# ── a concurrent launcher made the link first ────────────────────────────
new_home race
RACE="$ROOT/race-bin"
mkdir -p "$RACE"
# Stands in for losing the race: the link exists (made by the other launcher)
# and this ln fails because of it.
printf '#!/usr/bin/env bash\n"%s" "$@" 2>/dev/null; echo "ln: File exists" >&2; exit 1\n' "$(command -v ln)" > "$RACE/ln"
chmod +x "$RACE/ln"
if PATH="$RACE:$REAL_PATH" "$LINK" "$PROFILE" >/dev/null 2>&1; then ok "a link made by a concurrent run is accepted"
else fail "a link made by a concurrent run is accepted"; fi
new_home race-wrong
printf '#!/usr/bin/env bash\n"%s" -sn /nonexistent "${@: -1}"; exit 1\n' "$(command -v ln)" > "$RACE/ln"
if PATH="$RACE:$REAL_PATH" "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "a wrong link made by a concurrent run is drift"
else ok "a wrong link made by a concurrent run is drift"; fi

# ── --check never writes ─────────────────────────────────────────────────
new_home check
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports a missing profile"; else ok "--check reports a missing profile"; fi
[ ! -e "$PROFILE" ] && ok "--check creates nothing" || fail "--check creates nothing"
mkdir -p "$PROFILE/skills"
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports drift"; else ok "--check reports drift"; fi
[ -d "$PROFILE/skills" ] && [ ! -L "$PROFILE/skills" ] && [ ! -e "$PROFILE/.claude.json" ] \
  && [ ! -L "$PROFILE/settings.json" ] && ok "--check changes nothing" || fail "--check changes nothing"

# ── refused targets ──────────────────────────────────────────────────────
new_home guard
for target in "$BASE" "$BASE/sub" "$HOME" "$ROOT" "relative/dir" ""; do
  "$LINK" "$target" >/dev/null 2>&1
  [ $? -eq 2 ] && ok "refuses target '${target:-<empty>}'" || fail "refuses target '${target:-<empty>}'"
done
# Aliases of the default directory must not reach the linking loop.
mkdir -p "$BASE/file-history"
ln -s "$HOME" "$HOME/alias"
for target in "$HOME/./.claude" "$HOME/alias/.claude" "$HOME/alias/.claude/sub" "$HOME/x/../.claude" "$HOME/." "$HOME/nope/.claude-work"; do
  "$LINK" "$target" >/dev/null 2>&1
  [ $? -eq 2 ] && ok "refuses target '${target#"$HOME"/}'" || fail "refuses target '${target#"$HOME"/}'"
done
[ -d "$BASE/skills" ] && [ ! -L "$BASE/skills" ] && [ -d "$BASE/file-history" ] && [ ! -L "$BASE/file-history" ] \
  && [ ! -L "$BASE/settings.json" ] && ok "refused targets leave ~/.claude untouched" \
  || fail "refused targets leave ~/.claude untouched"
"$LINK" "$HOME/alias/.claude-work" >/dev/null 2>&1
[ "$(readlink "$HOME/.claude-work/skills" 2>/dev/null)" = "$BASE/skills" ] \
  && ok "a profile reached through a symlinked parent wires the real directory" \
  || fail "a profile reached through a symlinked parent wires the real directory"

# ── an entry only this profile has ───────────────────────────────────────
new_home private
mkdir -p "$PROFILE/rules" "$PROFILE/commands"
echo 'private' > "$PROFILE/rules/own.md"
if "$LINK" "$PROFILE" >/dev/null 2>&1; then fail "a profile-only entry is drift"; else ok "a profile-only entry is drift"; fi
[ "$(cat "$PROFILE/rules/own.md")" = "private" ] && ok "a profile-only entry is kept" || fail "a profile-only entry is kept"
[ ! -e "$PROFILE/commands" ] && ok "an empty profile-only directory is removed" \
  || fail "an empty profile-only directory is removed"
if "$LINK" --check "$PROFILE" >/dev/null 2>&1; then fail "--check reports a profile-only entry"; else ok "--check reports a profile-only entry"; fi
mkdir -p "$BASE/rules"
mv "$PROFILE/rules/own.md" "$BASE/rules/"
"$LINK" "$PROFILE" >/dev/null 2>&1 && [ -f "$PROFILE/rules/own.md" ] && [ -L "$PROFILE/rules" ] \
  && ok "moving it to ~/.claude resolves the drift" || fail "moving it to ~/.claude resolves the drift"
rm -rf "$BASE/rules"
"$LINK" "$PROFILE" >/dev/null 2>&1 && ok "a link whose shared entry was later removed is not drift" \
  || fail "a link whose shared entry was later removed is not drift"

new_home guard2
mkdir -p "$HOME/real"
ln -s "$HOME/real" "$HOME/.claude-link"
"$LINK" "$HOME/.claude-link" >/dev/null 2>&1
[ $? -eq 2 ] && ok "refuses a symlinked profile dir" || fail "refuses a symlinked profile dir"

# ── ccw ──────────────────────────────────────────────────────────────────
new_home launcher
mkdir -p "$ROOT/dev"
ln -s "$REPO_ROOT" "$ROOT/dev/dotfiles"
echo "$ROOT/dev" > "$BASE/dev-dir"
unset CLAUDE_CONFIG_DIR CLAUDE_WORK_CONFIG_DIR _DEV_DIR_CACHE DOTFILES_DEV_DIR CODEX_MEMORY_REPO AGY_MEMORY_REPO
# shellcheck source=../../../.bash_aliases
source "$REPO_ROOT/.bash_aliases"
export PATH="$REAL_PATH"
# shellcheck disable=SC2120  # called by ccw with its args, not directly from this file
cc() { echo "dir=${CLAUDE_CONFIG_DIR:-unset} child=$(sh -c 'echo "${CLAUDE_CONFIG_DIR:-unset}"') args=$*"; }

out="$(ccw dotfiles -c 2>&1)"
[ "$out" = "dir=$PROFILE child=$PROFILE args=dotfiles -c" ] \
  && ok "ccw runs cc on the work profile with its args" || fail "ccw runs cc on the work profile with its args ($out)"
[ -L "$PROFILE/settings.json" ] && ok "ccw wires the profile first" || fail "ccw wires the profile first"
ccw >/dev/null 2>&1
[ -z "${CLAUDE_CONFIG_DIR:-}" ] && ok "ccw leaves the shell on the default account" \
  || fail "ccw leaves the shell on the default account"

out="$(CLAUDE_WORK_CONFIG_DIR="$HOME/.claude-other" ccw 2>&1)"
[ "$out" = "dir=$HOME/.claude-other child=$HOME/.claude-other args=" ] \
  && ok "CLAUDE_WORK_CONFIG_DIR overrides the directory" || fail "CLAUDE_WORK_CONFIG_DIR overrides the directory ($out)"

rm "$PROFILE/settings.json"
echo '{"own":true}' > "$PROFILE/settings.json"
out="$(ccw 2>&1)"; ccw_rc=$?
[ "$ccw_rc" -eq 1 ] && [[ "$out" != *"dir="* ]] && ok "ccw refuses an unwired profile" \
  || fail "ccw refuses an unwired profile ($out)"

# ── cc re-wires after its preflight repaired ~/.claude ───────────────────
new_home repaired
mkdir -p "$ROOT/dev" "$ROOT/shim"
echo "$ROOT/dev" > "$BASE/dev-dir"
rm "$BASE/settings.json"
printf '%s\n' '#!/usr/bin/env bash' \
  '[ -L "$CLAUDE_CONFIG_DIR/settings.json" ] && echo launched-wired || echo launched-unwired' \
  > "$ROOT/shim/claude"
chmod +x "$ROOT/shim/claude"
unset _DEV_DIR_CACHE
unset -f cc
# shellcheck source=../../../.bash_aliases
source "$REPO_ROOT/.bash_aliases"
export PATH="$ROOT/shim:$REAL_PATH"
_launcher_reloaded() { return 1; }
_check_critical_symlinks() { :; }
# Stands in for the preflight's repair of a missing default settings file.
_agent_preflight() { _agent_shifted=0; _agent_resuming=1; echo '{}' > "$HOME/.claude/settings.json"; }
out="$(cd "$ROOT" && ccw 2>&1)"
[[ "$out" == *"launched-wired"* ]] && ok "an entry repaired by the preflight is linked before launch" \
  || fail "an entry repaired by the preflight is linked before launch ($out)"
_agent_preflight() {
  _agent_shifted=0; _agent_resuming=1
  mkdir -p "$HOME/.claude-work/rules"; echo x > "$HOME/.claude-work/rules/own.md"
}
out="$(cd "$ROOT" && ccw 2>&1)"; ccw_rc=$?
[ "$ccw_rc" -eq 1 ] && [[ "$out" != *"launched"* ]] && ok "drift found at launch time refuses" \
  || fail "drift found at launch time refuses ($out)"
_agent_preflight() { _agent_shifted=0; _agent_resuming=1; }
out="$(cd "$ROOT" && cc 2>&1)"
[[ "$out" == *"launched-unwired"* ]] && ok "plain cc does not touch profiles" || fail "plain cc does not touch profiles ($out)"
export PATH="$REAL_PATH"

# ── statusline badge ─────────────────────────────────────────────────────
json='{"model":{"display_name":"M"},"cwd":"/"}'
line="$(printf '%s' "$json" | CLAUDE_CONFIG_DIR="$HOME/.claude-work" bash "$REPO_ROOT/claude/statusline.sh" 2>/dev/null | head -1)"
[[ "$line" == *"◆ work"* ]] && ok "statusline names the profile" || fail "statusline names the profile"
for dir in "" "$HOME/.claude" "$HOME/.claude/"; do
  line="$(printf '%s' "$json" | CLAUDE_CONFIG_DIR="$dir" bash "$REPO_ROOT/claude/statusline.sh" 2>/dev/null | head -1)"
  [[ "$line" != *"◆"* ]] && ok "no badge on the default account ('$dir')" || fail "no badge on the default account ('$dir')"
done

# ── cxw, the Codex sibling of ccw ────────────────────────────────────────
# CI runs this suite; it carries the Codex one, whose directory the test
# wiring does not enumerate for shell suites.
if out="$(bash "$REPO_ROOT/codex/tests/codex-profile.test.sh" 2>&1)"; then
  ok "codex-profile suite (cxw) passes"
else
  fail "codex-profile suite (cxw) passes"
  printf '%s\n' "$out" | grep -E '^(FAIL|#)' || printf '%s\n' "$out" | tail -5
fi

echo ""
echo "claude-profile: $pass passed, $failed failed"
[ "$failed" -eq 0 ]

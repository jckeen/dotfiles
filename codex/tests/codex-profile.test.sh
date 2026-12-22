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

ROOT="$(mktemp -d)" && [ -n "$ROOT" ] && [ -d "$ROOT" ] || { echo "FAIL - cannot create a test root" >&2; exit 1; }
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
[ "$(ls -ld "$PROFILE" | cut -c1-10)" = drwx------ ] && ok "profile is private" || fail "profile is private"

# Names, link targets and the config's content: what a re-run could change.
state() {
  local e
  for e in "$PROFILE"/* "$PROFILE"/.[!.]*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    printf '%s -> %s\n' "${e##*/}" "$(readlink "$e")"
  done
  cat "$PROFILE/config.toml"
}
echo 'model = "work"' > "$PROFILE/config.toml"
before="$(state)"
"$LINK" "$PROFILE" >/dev/null 2>&1; rerun=$?
after="$(state)"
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

# ── the login is the profile's own ───────────────────────────────────────
for kind in symlink hardlink; do
  new_home "auth-$kind"
  "$LINK" "$PROFILE" >/dev/null 2>&1
  if [ "$kind" = symlink ]; then ln -s "$BASE/auth.json" "$PROFILE/auth.json"; else ln "$BASE/auth.json" "$PROFILE/auth.json"; fi
  "$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
  "$LINK" --check "$PROFILE" >/dev/null 2>&1; crc=$?
  [ "$rc" -eq 1 ] && [ "$crc" -eq 1 ] && ok "a $kind auth.json is refused" \
    || fail "a $kind auth.json is refused (rc=$rc check=$crc)"
done
new_home auth-own
"$LINK" "$PROFILE" >/dev/null 2>&1
echo '{"tokens":"work"}' > "$PROFILE/auth.json"
"$LINK" --check "$PROFILE" >/dev/null 2>&1 && ok "the profile's own auth.json passes" \
  || fail "the profile's own auth.json passes"

new_home newline
"$LINK" "$HOME/.codex-work
" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 2 ] && [ ! -e "$PROFILE" ] && ok "a path with a newline is refused and nothing is created" \
  || fail "a path with a newline is refused and nothing is created (rc=$rc)"

# ── concurrent first launches serialize ──────────────────────────────────
new_home concurrent
pids=()
for i in 1 2 3 4 5 6; do "$LINK" "$PROFILE" >"$ROOT/concurrent.$i" 2>&1 & pids+=($!); done
crc=0
for pid in "${pids[@]}"; do wait "$pid" || crc=1; done
[ "$crc" -eq 0 ] && "$LINK" --check "$PROFILE" >/dev/null 2>&1 \
  && [ -z "$(find "$PROFILE" -name '.config.toml.*')" ] \
  && ok "concurrent first launches all succeed and leave a wired profile" \
  || fail "concurrent first launches all succeed and leave a wired profile ($(cat "$ROOT"/concurrent.*))"

for kind in dangling directory; do
  new_home "agents-$kind"
  rm "$BASE/AGENTS.md"
  if [ "$kind" = dangling ]; then ln -s "$HOME/nowhere" "$BASE/AGENTS.md"; else mkdir "$BASE/AGENTS.md"; fi
  "$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
  [ "$rc" -eq 1 ] && [ ! -L "$PROFILE/AGENTS.md" ] && ok "a $kind default AGENTS.md is refused" \
    || fail "a $kind default AGENTS.md is refused (rc=$rc)"
done

new_home noagents
rm "$BASE/AGENTS.md"
"$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 1 ] && ok "a missing default AGENTS.md is drift" || fail "a missing default AGENTS.md is drift (rc=$rc)"

# ── cxw ──────────────────────────────────────────────────────────────────
# The real cx runs, with its preflight stubbed and codex replaced by a shim
# that reports the home it was given and whether the rules reached it.
new_home launcher
mkdir -p "$ROOT/dev" "$ROOT/shim"
ln -s "$REPO_ROOT" "$ROOT/dev/dotfiles"
echo "$ROOT/dev" > "$HOME/.claude/dev-dir"
printf '%s\n' '#!/usr/bin/env bash' \
  '# Like the real CLI, which rejects the flag for sign-in.' \
  'if [ "${1:-}" = --strict-config ]; then' \
  '  case "${2:-}" in login|logout) echo "--strict-config is not supported for $2"; exit 1 ;; esac' \
  '  shift' \
  'fi' \
  'wired=no; [ -L "$CODEX_HOME/AGENTS.md" ] && wired=yes' \
  'echo "home=${CODEX_HOME:-unset} wired=$wired args=$*"' > "$ROOT/shim/codex"
chmod +x "$ROOT/shim/codex"
unset CODEX_HOME CODEX_WORK_HOME _DEV_DIR_CACHE DOTFILES_DEV_DIR AGY_MEMORY_REPO
export CODEX_MEMORY_REPO="$ROOT/no-codex-memory"
# shellcheck source=../../.bash_aliases
source "$REPO_ROOT/.bash_aliases"
export PATH="$ROOT/shim:$REAL_PATH"
_launcher_reloaded() { return 1; }
_agent_preflight() { _agent_shifted=0; _agent_resuming=1; }

out="$(cd "$ROOT" && cxw login 2>&1)"
[ "$out" = "home=$PROFILE wired=yes args=login" ] \
  && ok "cxw runs codex on the wired work home with its args" \
  || fail "cxw runs codex on the wired work home with its args ($out)"
(cd "$ROOT" && cxw >/dev/null 2>&1)
cxw >/dev/null 2>&1
[ -z "${CODEX_HOME:-}" ] && ok "cxw leaves the shell on the default account" \
  || fail "cxw leaves the shell on the default account"
out="$(cd "$ROOT" && cx 2>&1)"
[ "$out" = "home=unset wired=no args=" ] && ok "plain cx does not touch the profile" \
  || fail "plain cx does not touch the profile ($out)"

out="$(cd "$ROOT" && CODEX_WORK_HOME="$HOME/.codex-other" cxw 2>&1)"
[ "$out" = "home=$HOME/.codex-other wired=yes args=" ] \
  && ok "CODEX_WORK_HOME overrides the directory" || fail "CODEX_WORK_HOME overrides the directory ($out)"

out="$(cd "$ROOT" && CODEX_HOME="$PROFILE" cxw 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && [[ "$out" != *"home="* ]] && ok "cxw refuses a shell already on another home" \
  || fail "cxw refuses a shell already on another home ($out)"
out="$(cd "$ROOT" && readonly CODEX_HOME="$HOME/.codex" && cxw 2>&1)"; rc=$?
[ "$rc" -eq 1 ] && [[ "$out" != *"home="* ]] && ok "cxw refuses a readonly CODEX_HOME it cannot switch" \
  || fail "cxw refuses a readonly CODEX_HOME it cannot switch ($out)"
out="$(cd "$ROOT" && CODEX_HOME="$HOME/.codex" cxw 2>&1)"
[ "$out" = "home=$PROFILE wired=yes args=" ] && ok "cxw accepts CODEX_HOME at the default home" \
  || fail "cxw accepts CODEX_HOME at the default home ($out)"

# Stands in for the preflight's repair of a missing default AGENTS.md.
rm -rf "$PROFILE" "$BASE/AGENTS.md"
_agent_preflight() { _agent_shifted=0; _agent_resuming=1; echo '# rules' > "$HOME/.codex/AGENTS.md"; }
out="$(cd "$ROOT" && cxw 2>&1)"
[ "$out" = "home=$PROFILE wired=yes args=" ] \
  && ok "an entry repaired by the preflight is linked before launch" \
  || fail "an entry repaired by the preflight is linked before launch ($out)"
_agent_preflight() { _agent_shifted=0; _agent_resuming=1; }

# Remote Control advice names the work home, which is gone once cxw returns.
out="$(_codex_shared_server_status() { return 3; }; CODEX_HOME="$PROFILE" _codex_ensure_remote_control 2>&1)"
[[ "$out" == *"CODEX_HOME=$PROFILE codex remote-control start --json"* ]] \
  && ok "Remote Control advice names the work home" || fail "Remote Control advice names the work home ($out)"
out="$(_codex_shared_server_status() { return 3; }; _codex_ensure_remote_control 2>&1)"
[[ "$out" == *": codex remote-control start --json"* ]] \
  && ok "Remote Control advice on the default account is unchanged" \
  || fail "Remote Control advice on the default account is unchanged ($out)"

rm "$PROFILE/AGENTS.md"
echo own > "$PROFILE/AGENTS.md"
out="$(cd "$ROOT" && cxw 2>&1)"; cxw_rc=$?
[ "$cxw_rc" -eq 1 ] && [[ "$out" != *"home="* ]] && ok "cxw refuses an unwired profile" \
  || fail "cxw refuses an unwired profile ($out)"
export PATH="$REAL_PATH"

echo "# $pass passed, $failed failed"
[ "$failed" -eq 0 ]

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

# ── account state is never an alias ──────────────────────────────────────
for entry in auth.json sessions state_5.sqlite .credentials.json; do
  new_home "alias-$entry"
  "$LINK" "$PROFILE" >/dev/null 2>&1
  [ -e "$BASE/$entry" ] || echo x > "$BASE/$entry"
  ln -s "$BASE/$entry" "$PROFILE/$entry"
  "$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
  "$LINK" --check "$PROFILE" >/dev/null 2>&1; crc=$?
  [ "$rc" -eq 1 ] && [ "$crc" -eq 1 ] && ok "a linked $entry is refused" \
    || fail "a linked $entry is refused (rc=$rc check=$crc)"
done

# ── config.toml must be a regular file on both sides ─────────────────────
new_home cfgdir
mkdir -p "$PROFILE/config.toml"
"$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
"$LINK" --check "$PROFILE" >/dev/null 2>&1; crc=$?
[ "$rc" -eq 1 ] && [ "$crc" -eq 1 ] && [ -d "$PROFILE/config.toml" ] \
  && ok "a config.toml directory is refused and left alone" \
  || fail "a config.toml directory is refused and left alone (rc=$rc check=$crc)"

new_home cfglink
echo 'model = "elsewhere"' > "$HOME/other.toml"
rm "$BASE/config.toml"; ln -s "$HOME/other.toml" "$BASE/config.toml"
"$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
[ "$rc" -eq 1 ] && [ ! -e "$PROFILE/config.toml" ] \
  && ok "a linked default config is not seeded" || fail "a linked default config is not seeded (rc=$rc)"
[ -z "$(find "$PROFILE" -name '.config.toml.*')" ] \
  && ok "no staging file is left behind" || fail "no staging file is left behind"

# ── nested and hard-linked account state ─────────────────────────────────
new_home nested
"$LINK" "$PROFILE" >/dev/null 2>&1
mkdir -p "$PROFILE/sessions/2026" "$BASE/sessions/2026"
echo r > "$BASE/sessions/2026/rollout.jsonl"
ln -s "$BASE/sessions/2026/rollout.jsonl" "$PROFILE/sessions/2026/rollout.jsonl"
"$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
"$LINK" --check "$PROFILE" >/dev/null 2>&1; crc=$?
[ "$rc" -eq 1 ] && [ "$crc" -eq 1 ] && ok "a nested session link is refused" \
  || fail "a nested session link is refused (rc=$rc check=$crc)"

for entry in auth.json config.toml; do
  new_home "hard-$entry"
  ln "$BASE/$entry" "$PROFILE.tmp" 2>/dev/null; mkdir -p "$PROFILE"; mv "$PROFILE.tmp" "$PROFILE/$entry"
  "$LINK" "$PROFILE" >/dev/null 2>&1; rc=$?
  "$LINK" --check "$PROFILE" >/dev/null 2>&1; crc=$?
  [ "$rc" -eq 1 ] && [ "$crc" -eq 1 ] && ok "a hard-linked $entry is refused" \
    || fail "a hard-linked $entry is refused (rc=$rc check=$crc)"
done

new_home helperlinks
"$LINK" "$PROFILE" >/dev/null 2>&1
mkdir -p "$PROFILE/tmp/arg0/codex-arg0x"
ln -s /bin/true "$PROFILE/tmp/arg0/codex-arg0x/apply_patch"
"$LINK" --check "$PROFILE" >/dev/null 2>&1 && ok "Codex helper links under tmp/ are allowed" \
  || fail "Codex helper links under tmp/ are allowed"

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
  'shift  # --strict-config' \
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

rm "$PROFILE/AGENTS.md"
echo own > "$PROFILE/AGENTS.md"
out="$(cd "$ROOT" && cxw 2>&1)"; cxw_rc=$?
[ "$cxw_rc" -eq 1 ] && [[ "$out" != *"home="* ]] && ok "cxw refuses an unwired profile" \
  || fail "cxw refuses an unwired profile ($out)"
export PATH="$REAL_PATH"

echo "# $pass passed, $failed failed"
[ "$failed" -eq 0 ]

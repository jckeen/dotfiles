#!/usr/bin/env bash
# link-codex-profile.sh — wire a second Codex home (a "profile") so a second
# ChatGPT account runs with this machine's setup.
#
# Codex keeps one login per home directory and selects the directory with
# CODEX_HOME. This script links the account-neutral instruction and extension
# entries of a profile back to ~/.codex, so the profile differs from the
# default one in its login (auth.json) and its own runtime state.
#
# Sessions are not shared: Codex indexes threads in sqlite databases
# (state_*.sqlite, thread_history_*.sqlite) beside the rollout files, and two
# homes writing one set of databases is not a layout Codex supports. A session
# started under cx therefore resumes under cx, and one started under cxw
# under cxw. memories/ stays per account for the same reason (memories_*.sqlite).
#
# config.toml is seeded, not linked: Codex and the codex-memory bootstrap
# rewrite it in place (project trust, portable defaults), and a rename would
# replace a link with a private copy anyway. After the first run the profile's
# config.toml is its own; cx re-applies the portable defaults on every launch.
#
# Each link targets ~/.codex/<name>, never the dotfiles or memory repo
# directly, so ~/.codex stays the single wiring check-codex.sh has to heal.
#
# Threat model: the second account is a second usage pool, not a security
# boundary. Both homes belong to one operator, and anyone who can write to
# either already has both logins, so this script does not try to prove that
# arbitrary pre-existing state is unshared. It guards the mistakes that would
# put work on the wrong pool: wiring the default home itself, or an auth.json
# that is a link rather than the profile's own login.
#
# Initialization holds a lock directory inside the profile, so two launches
# racing on a fresh profile never see each other's half-made links or seed.
#
# cxw runs this from inside cx, after the launch preflight has healed ~/.codex,
# so the sources here are the repaired ones.
#
# Usage: link-codex-profile.sh [--check] <absolute-profile-dir>
#   --check   report drift without changing anything
# Exit: 0 wired, 1 drift it will not repair (a real file or foreign link in
# the way — nothing is ever overwritten), 2 usage.
# Tests: codex/tests/codex-profile.test.sh (run in CI from claude-profile.test.sh)

set -uo pipefail

SHARED="AGENTS.md AGENTS.local.md MEMORY.md hooks.json rules skills plugins"
# A session without the global rules is not a working setup, so a missing
# source here is drift rather than "nothing to share yet".
REQUIRED=" AGENTS.md "

CHECK=0
PROFILE=""
for arg in "$@"; do
  case "$arg" in
    --check) CHECK=1 ;;
    -*) echo "link-codex-profile: unknown flag $arg" >&2; exit 2 ;;
    *) PROFILE="$arg" ;;
  esac
done

BASE="$HOME/.codex"
case "$PROFILE" in
  /*) ;;
  *) echo "Usage: link-codex-profile.sh [--check] <absolute-profile-dir>" >&2; exit 2 ;;
esac
# Compare physical paths: "$HOME/./.codex" or a symlinked parent would pass a
# lexical test and then have the loop below link ~/.codex onto itself.
leaf="$(basename "$PROFILE")"
parent="$(cd -P "$(dirname "$PROFILE")" 2>/dev/null && pwd -P)" || parent=""
if [ -z "$parent" ] || [ "$leaf" = "." ] || [ "$leaf" = ".." ] || [ "$leaf" = "/" ]; then
  echo "link-codex-profile: $PROFILE must name a directory under an existing parent" >&2
  exit 2
fi
PROFILE="${parent%/}/$leaf"
if [ ! -d "$BASE" ]; then
  echo "link-codex-profile: $BASE does not exist — run codex (or setup.sh) once first" >&2
  exit 1
fi
BASE_REAL="$(cd -P "$BASE" && pwd -P)"
for base in "$BASE" "$BASE_REAL"; do
  case "$PROFILE/" in
    "$base/"*)
      echo "link-codex-profile: $PROFILE is the default Codex home (or inside it)" >&2
      exit 2
      ;;
  esac
  # An ancestor such as $HOME would have its ordinary entries (~/skills,
  # ~/rules) treated as profile state and replaced by links.
  case "$base/" in
    "$PROFILE/"*)
      echo "link-codex-profile: $PROFILE contains the default Codex home" >&2
      exit 2
      ;;
  esac
done
# The string tests above miss a second name for the same directory (a
# case-insensitive volume, a bind mount), so compare identity as well, for the
# profile and each ancestor that exists, before anything is written.
d="$PROFILE"
while :; do
  if [ "$d" -ef "$BASE" ]; then
    echo "link-codex-profile: $PROFILE is the default Codex home (or inside it)" >&2
    exit 2
  fi
  [ "$d" = "/" ] && break
  d="$(dirname "$d")"
done
d="$BASE"
while :; do
  if [ "$d" -ef "$PROFILE" ]; then
    echo "link-codex-profile: $PROFILE contains the default Codex home" >&2
    exit 2
  fi
  [ "$d" = "/" ] && break
  d="$(dirname "$d")"
done
if [ -L "$PROFILE" ]; then
  echo "link-codex-profile: $PROFILE is a symlink — a profile must be a real directory" >&2
  exit 2
fi

rc=0
drift() { echo "  $1" >&2; rc=1; }
tmp=""
lock=""
# An interrupted run leaves no staging file or lock behind.
trap '[ -n "$tmp" ] && rm -f "$tmp"; [ -n "$lock" ] && rmdir "$lock" 2>/dev/null' EXIT

if [ ! -d "$PROFILE" ]; then
  if [ "$CHECK" -eq 1 ]; then
    drift "MISSING  $PROFILE"
    exit "$rc"
  fi
  # mkdir -p tolerates a concurrent launch creating it first.
  mkdir -p "$PROFILE" && chmod 700 "$PROFILE" || { drift "cannot create $PROFILE"; exit "$rc"; }
fi

# mkdir is atomic, so it serializes concurrent launches. A lock older than a
# minute outlived a killed run (wiring takes well under a second).
if [ "$CHECK" -eq 0 ]; then
  tries=0
  until mkdir "$PROFILE/.link-lock" 2>/dev/null; do
    if [ -n "$(find "$PROFILE/.link-lock" -maxdepth 0 -mmin +1 2>/dev/null)" ]; then
      rmdir "$PROFILE/.link-lock" 2>/dev/null
      continue
    fi
    tries=$((tries + 1))
    if [ "$tries" -ge 100 ]; then
      drift "LOCKED  $PROFILE/.link-lock is held by another launch — retry in a moment"
      exit "$rc"
    fi
    sleep 0.1
  done
  lock="$PROFILE/.link-lock"
fi

for name in $SHARED; do
  src="$BASE/$name"
  dst="$PROFILE/$name"
  # A required source must resolve to a readable file: a dangling link or a
  # directory would wire a profile that has no rules.
  case "$REQUIRED" in
    *" $name "*)
      if { [ -e "$src" ] || [ -L "$src" ]; } && { [ ! -f "$src" ] || [ ! -r "$src" ]; }; then
        drift "UNREADABLE  $src is not a readable file — check-codex --heal repairs the default home"
        continue
      fi
      ;;
  esac
  if [ ! -e "$src" ] && [ ! -L "$src" ]; then
    case "$REQUIRED" in
      *" $name "*) drift "MISSING  $src — check-codex --heal repairs the default home"; continue ;;
    esac
    # Nothing to share until the default home has it — but a copy that exists
    # only here would make the two accounts behave differently.
    if [ -L "$dst" ] && [ "$(readlink "$dst")" = "$src" ]; then continue; fi
    if [ -d "$dst" ] && [ ! -L "$dst" ] && [ "$CHECK" -eq 0 ]; then
      rmdir "$dst" 2>/dev/null || true
    fi
    if [ -e "$dst" ] || [ -L "$dst" ]; then
      drift "PRIVATE  $dst exists only in this profile, not in $src — decide which account it belongs to"
    fi
    continue
  fi
  if [ -L "$dst" ]; then
    [ "$(readlink "$dst")" = "$src" ] || drift "WRONG  $dst -> $(readlink "$dst") (expected $src)"
    continue
  fi
  # Codex may create an empty skills/ or rules/ on first run; an empty one
  # holds nothing to lose, so it yields to the link. rmdir refuses anything else.
  if [ -d "$dst" ] && [ "$CHECK" -eq 0 ]; then
    rmdir "$dst" 2>/dev/null || true
  fi
  if [ -e "$dst" ]; then
    drift "NOT SHARED  $dst is a real $([ -d "$dst" ] && echo directory || echo file), so $src is not linked — compare the two before changing either"
    continue
  fi
  if [ "$CHECK" -eq 1 ]; then
    drift "MISSING  $dst -> $src"
  else
    # A concurrent launcher may have made the same link after the checks above.
    ln -sn "$src" "$dst" 2>/dev/null || [ "$(readlink "$dst" 2>/dev/null)" = "$src" ] \
      || drift "cannot link $dst"
  fi
done

# The login is what selects the usage pool, so it must be this profile's own.
if [ -L "$PROFILE/auth.json" ]; then
  drift "LINKED  $PROFILE/auth.json is a link to $(readlink "$PROFILE/auth.json") — this profile must hold its own login"
fi

# Seed config.toml once (MCP servers, features, trust) — see the header.
cfg="$PROFILE/config.toml"
if [ -L "$cfg" ] || { [ -e "$cfg" ] && [ ! -f "$cfg" ]; }; then
  drift "NOT OWN  $cfg is not a regular file"
elif [ ! -e "$cfg" ] && { [ -e "$BASE/config.toml" ] || [ -L "$BASE/config.toml" ]; }; then
  if [ -L "$BASE/config.toml" ] || [ ! -f "$BASE/config.toml" ]; then
    # check-codex.sh rejects a linked live config; copying it would freeze
    # whatever it pointed at into the profile.
    drift "UNSAFE  $BASE/config.toml is not a regular file — not seeding $cfg"
  elif [ "$CHECK" -eq 1 ]; then
    drift "MISSING  $cfg (would be seeded from $BASE/config.toml)"
  else
    # Copy whole into a private temp, then publish with ln, which refuses an
    # existing target: a failed copy is never visible as the config, and a
    # config already there is never replaced.
    tmp="$(umask 077 && mktemp "$PROFILE/.config.toml.XXXXXX")" || tmp=""
    if [ -z "$tmp" ] || ! cp "$BASE/config.toml" "$tmp"; then
      drift "cannot seed $cfg"
    elif ! ln "$tmp" "$cfg" 2>/dev/null && { [ -L "$cfg" ] || [ ! -f "$cfg" ]; }; then
      drift "cannot seed $cfg"
    fi
    [ -n "$tmp" ] && rm -f "$tmp"
    tmp=""
  fi
fi

exit "$rc"

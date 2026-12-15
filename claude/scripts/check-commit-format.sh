#!/usr/bin/env bash
# check-commit-format.sh — server-side conventional-commit lint for PR commits.
#
# The conventional-commit.sh PreToolUse hook enforces format only inside a Claude
# session — `git commit --no-verify`, a commit made outside Claude, or any other
# tool bypasses it entirely. This script is the backstop the hook can't be: a CI
# gate over the commits a PR actually adds, so malformed history can't reach main.
#
# Validates each commit subject against:  type(scope)?!?: description
#   type ∈ feat|fix|refactor|chore|docs|test|style|perf|build|ci|revert
# Merge commits and revert auto-messages are skipped.
#
# Usage:
#   check-commit-format.sh                 # lint from the default branch, or just HEAD
#   check-commit-format.sh <base>..<head>  # explicit range (CI passes this)
#   check-commit-format.sh <base> <head>   # two-arg form

set -euo pipefail

TYPES='feat|fix|refactor|chore|docs|test|style|perf|build|ci|revert'
# type, optional (scope), optional !, ": ", then a non-empty description.
SUBJECT_RE="^(${TYPES})(\([a-z0-9._/-]+\))?!?: .+"

default_range_error() {
  printf '✖ check-commit-format: %s\n' "$1" >&2
  exit 1
}

# A missing ref allows fallback. Git reports other lookup errors separately.
has_exact_ref() {
  local status=0
  git show-ref --exists "$1" >/dev/null 2>&1 || status=$?
  case "$status" in
    0) return 0 ;;
    2) return 1 ;;
    129) default_range_error "automatic base selection requires git show-ref --exists; pass an explicit range." ;;
    *) default_range_error "cannot inspect $1." ;;
  esac
}

exact_commit() {
  local oid kind
  if ! oid="$(git show-ref --verify --hash "$1")" || [[ ! "$oid" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
    default_range_error "cannot resolve $1 to an object ID."
  fi
  if ! kind="$(git cat-file -t "$oid")" || [ "$kind" != commit ]; then
    default_range_error "$1 does not point to a readable commit."
  fi
  printf '%s\n' "$oid"
}

default_range() {
  local selector=refs/remotes/origin/HEAD remote=refs/remotes/origin/main ref base tip
  if has_exact_ref "$selector"; then
    remote="$(git symbolic-ref --quiet --no-recurse "$selector")" ||
      default_range_error "$selector must be a symbolic ref."
    if [ "${remote#refs/remotes/origin/}" = "$remote" ] || [ "$remote" = "$selector" ] ||
      ! git check-ref-format "$remote"; then
      default_range_error "$selector must name a branch under refs/remotes/origin/."
    fi
  fi

  tip="$(exact_commit HEAD)" || return 1
  for ref in "$remote" "refs/heads/${remote#refs/remotes/origin/}"; do
    if has_exact_ref "$ref"; then
      base="$(exact_commit "$ref")" || return 1
      printf '%s..%s\n' "$base" "$tip"
      return 0
    fi
  done
  echo "check-commit-format: no base branch found; linting HEAD only." >&2
  printf '%s^!\n' "$tip"
}

# --- Resolve the commit range ---------------------------------
if [[ $# -eq 2 ]]; then
  RANGE="$1..$2"
elif [[ $# -eq 1 ]]; then
  RANGE="$1"
else
  RANGE="$(default_range)"
fi

# --- Collect commit hashes in the range -----------------------
# Fail CLOSED: if the range can't be resolved (bad SHA, shallow checkout, ref
# fetch failure), git rev-list errors — we must NOT swallow that into an empty
# "nothing to lint" pass, or a CI checkout glitch would silently disable the gate.
set +e
commits_raw="$(git rev-list --no-merges "$RANGE" 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 0 ]]; then
  echo "✖ check-commit-format: cannot resolve range '$RANGE' — failing closed." >&2
  echo "  git: $commits_raw" >&2
  exit 1
fi
mapfile -t commits < <(printf '%s\n' "$commits_raw" | grep -v '^[[:space:]]*$' || true)
if [[ "${#commits[@]}" -eq 0 ]]; then
  echo "check-commit-format: no commits in range ($RANGE) — nothing to lint."
  exit 0
fi

bad=0
for sha in "${commits[@]}"; do
  subject="$(git log -1 --format=%s "$sha")"
  # Skip revert auto-messages git itself generates.
  [[ "$subject" == Revert\ * ]] && continue
  if [[ ! "$subject" =~ $SUBJECT_RE ]]; then
    if [[ "$bad" -eq 0 ]]; then
      echo "✖ Non-conventional commit subject(s) in $RANGE:" >&2
      echo "  Expected: type(scope)?: description   (type ∈ ${TYPES//|/, })" >&2
      echo "" >&2
    fi
    bad=$((bad + 1))
    printf '  %s  %s\n' "${sha:0:9}" "$subject" >&2
  fi
done

if [[ "$bad" -ne 0 ]]; then
  echo "" >&2
  echo "Reword the listed commits on your topic branch and check again." >&2
  exit 1
fi

echo "check-commit-format: OK — ${#commits[@]} commit(s) in $RANGE are conventional."

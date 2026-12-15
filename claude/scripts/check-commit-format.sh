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
#   check-commit-format.sh <base>..<head>  # explicit range
#   check-commit-format.sh <base> <head>   # CI form, required for searches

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

# Git can warn about ambiguous names and still return an object ID. Trace
# output is disabled only for endpoint validation, where stderr is checked
# alongside stdout. Traversal retains the caller's Git trace settings.
resolve_commit_endpoint() (
  local endpoint="$1" oid trace || return 1
  for trace in "${!GIT_TRACE@}"; do unset "$trace" || return 1; done
  export GIT_TRACE2=0 GIT_TRACE2_EVENT=0 GIT_TRACE2_PERF=0 || return 1
  if ! oid="$(git -c core.warnAmbiguousRefs=true rev-parse --verify --end-of-options "$endpoint" 2>&1)" ||
     [[ ! "$oid" =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; then
    printf '%s\n' "$oid" >&2
    return 1
  fi
  # Peeling the original expression can turn invalid reflog syntax into a
  # valid commit. Peel only the single object Git has already resolved.
  git rev-parse --verify --end-of-options "${oid}^{commit}"
)

cannot_resolve_range() {
  echo "✖ check-commit-format: cannot resolve range '$RANGE' — failing closed." >&2
  exit 1
}

# --- Resolve the commit range ---------------------------------
if [[ $# -eq 2 ]]; then
  RANGE="$1..$2"
  start="$1" end="$2"
elif [[ $# -eq 1 ]]; then
  RANGE="$1"
  # A search can contain the delimiter. Separate arguments disambiguate it.
  case "$RANGE" in
    :/* | *..:/* | *'^{/'* | ..* | *.. | *...* | *..*..*) cannot_resolve_range ;;
    *..*) ;;
    *) cannot_resolve_range ;;
  esac
  # Two dots inside a revision expression can belong to the expression.
  if git rev-parse --verify --quiet --end-of-options "$RANGE" >/dev/null 2>&1; then
    cannot_resolve_range
  fi
  start="${RANGE%%..*}" end="${RANGE#*..}"
elif [[ $# -eq 0 ]]; then
  RANGE="$(default_range)"
else
  echo "Usage: check-commit-format.sh [BASE..HEAD | BASE HEAD]" >&2
  exit 2
fi

revision_args=("$RANGE")
if [[ $# -ne 0 ]]; then
  start_oid="$(resolve_commit_endpoint "$start")" || cannot_resolve_range
  end_oid="$(resolve_commit_endpoint "$end")" || cannot_resolve_range
  revision_args=("$start_oid..$end_oid" --)
fi

# --- Collect commit hashes in the range -----------------------
# Fail CLOSED: if the range can't be resolved (bad SHA, shallow checkout, ref
# fetch failure), git rev-list errors — we must NOT swallow that into an empty
# "nothing to lint" pass, or a CI checkout glitch would silently disable the gate.
# Keep Git diagnostics, including trace output, on stderr.
if ! commits_raw="$(git rev-list --no-merges "${revision_args[@]}")"; then
  echo "✖ check-commit-format: cannot resolve range '$RANGE' — failing closed." >&2
  exit 1
fi
if [[ -z "$commits_raw" ]]; then
  echo "check-commit-format: no commits in range ($RANGE) — nothing to lint."
  exit 0
fi
mapfile -t commits <<< "$commits_raw"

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

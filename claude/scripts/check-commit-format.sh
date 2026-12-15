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
#   check-commit-format.sh                 # lint origin/main..HEAD (best-effort)
#   check-commit-format.sh <base>..<head>  # explicit range
#   check-commit-format.sh <base> <head>   # CI form, required for searches

set -euo pipefail

TYPES='feat|fix|refactor|chore|docs|test|style|perf|build|ci|revert'
# type, optional (scope), optional !, ": ", then a non-empty description.
SUBJECT_RE="^(${TYPES})(\([a-z0-9._/-]+\))?!?: .+"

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
  base="$(git symbolic-ref --quiet refs/remotes/origin/HEAD 2>/dev/null | sed 's@^refs/remotes/origin/@@')"
  [[ -z "$base" ]] && base="main"
  if git rev-parse --verify --quiet "origin/$base" >/dev/null; then
    RANGE="origin/$base..HEAD"
  elif git rev-parse --verify --quiet "$base" >/dev/null; then
    RANGE="$base..HEAD"
  else
    echo "check-commit-format: no base branch found; linting HEAD only." >&2
    RANGE="HEAD~1..HEAD"
  fi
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
set +e
commits_raw="$(git rev-list --no-merges "${revision_args[@]}" 2>&1)"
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

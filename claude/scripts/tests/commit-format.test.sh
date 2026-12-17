#!/usr/bin/env bash
# commit-format.test.sh — fixture tests for check-commit-format.sh.
# Builds throwaway git repos under mktemp, makes empty commits with known
# subjects, then runs the REAL checker with cwd set to the fixture repo and
# asserts exit code + an output fragment. The checker operates on the current
# git repo (git rev-list/git log), so it is run in-place — not copied. Run
# directly; exit 1 on any failure. Mirrors install-integrity.test.sh.
set -uo pipefail

resolve_script_path() {
  local target="$1" dir
  while [[ -L "$target" ]]; do
    dir="$(cd -P "$(dirname "$target")" && pwd)"
    target="$(readlink "$target")"
    [[ "$target" != /* ]] && target="$dir/$target"
  done
  cd -P "$(dirname "$target")" && pwd
}
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
REAL_CHECKER="$SCRIPT_DIR/../check-commit-format.sh"

# Do not carry a caller's Git directory or config into disposable repositories.
git_env_vars="$(git rev-parse --local-env-vars)" || exit 1
while IFS= read -r git_env_var; do
  unset "$git_env_var" || exit 1
done <<< "$git_env_vars"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

pass=0
failed=0
R=""

new_repo() {
  R="$(mktemp -d)" && [ -n "$R" ] || exit 1
  git -C "$R" init -q --template= || exit 1
  git -C "$R" config user.email t@t.test || exit 1
  git -C "$R" config user.name test || exit 1
}

# commit <subject> — empty commit with the given subject verbatim.
commit() {
  local subject
  git -C "$R" commit --allow-empty -q -m "$1" || return 1
  subject="$(git -C "$R" log -1 --format=%s HEAD)" || return 1
  [[ "$subject" == "$1" ]]
}

# check <name> <expected-exit> [<required output fragment>] -- <checker args...>
check() {
  # A bad base can short-circuit before the checker looks at HEAD.
  git -C "$R" rev-parse --verify 'HEAD^{commit}' >/dev/null || exit 1
  check_result "$@"
}

check_result() {
  local name="$1" want="$2" frag="${3:-}"
  shift 3
  [[ "${1:-}" == "--" ]] && shift
  local out rc
  out="$(cd "$R" && "$REAL_CHECKER" "$@" 2>&1)"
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

# Check the same diagnostic for automatic, range and CI invocations.
check_offender() {
  local subject="$1" offender advice status=0
  shift
  offender="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
  [[ "$offender" =~ ^[0-9a-f]{40}([0-9a-f]{24})?$ ]] || exit 1
  advice="$(cd "$R" && "$REAL_CHECKER" "$@" 2>&1)" || status=$?
  if [[ "$status" -ne 1 || "$advice" != *"Non-conventional"* || "$advice" != *$'\n'"  ${offender:0:9}  $subject"$'\n'* ||
        "$advice" != *"Reword the listed commits"* || "$advice" == *"git rebase -i"* ]]; then
    printf 'FAIL - expected rewording advice for the listed commit, got:\n%s\n' "$advice"
    failed=$((failed + 1))
  else
    echo "ok   - offending commit and advice ($# arguments)"
    pass=$((pass + 1))
  fi
}

new_topic_repo() {
  new_repo
  git -C "$R" symbolic-ref HEAD refs/heads/topic || exit 1
}

# Check the installed Git rather than claiming an automatic range on a
# version that cannot distinguish an absent ref from other lookup errors.
new_topic_repo
probe_status=0
git -C "$R" show-ref --exists HEAD >/dev/null 2>&1 || probe_status=$?
if [ "$probe_status" -eq 129 ]; then
  check_result "older Git requests an explicit range" 1 "pass an explicit range" --
else
  check_result "unborn HEAD has no commit to lint" 1 "cannot resolve HEAD to an object ID" --

  new_topic_repo
  commit "chore: root" || exit 1
  check "missing default lints one conventional root commit" 0 "OK — 1 commit(s)" --

  new_topic_repo
  commit "unformatted root subject" || exit 1
  check_offender "unformatted root subject"
  rm -rf "$R"

  new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" branch main || exit 1
  commit "feat: first" || exit 1
  commit "fix: second" || exit 1
  git -C "$R" update-ref refs/heads/refs/remotes/origin/main HEAD || exit 1
  check "missing remote default falls back to the exact local branch" 0 "OK — 2 commit(s)" --

  new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" update-ref refs/tags/refs/heads/main HEAD || exit 1
  commit "feat: first" || exit 1
  commit "fix: second" || exit 1
  check "a tag cannot stand in for an absent local branch" 0 "OK — 1 commit(s)" --

  new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" update-ref refs/remotes/origin/trunk HEAD || exit 1
  git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/trunk || exit 1
  commit "feat: first" || exit 1
  git -C "$R" branch trunk || exit 1
  commit "fix: second" || exit 1
  check "remote selector takes precedence over the corresponding local branch" 0 "OK — 2 commit(s)" --

  new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" branch main || exit 1
  check "a real default already at HEAD produces an empty range" 0 "nothing to lint" --

  new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" update-ref refs/remotes/origin/HEAD HEAD || exit 1
  check "an existing direct origin HEAD is invalid" 1 "must be a symbolic ref" --

  # This fault requires a loose ref file.
  GIT_DEFAULT_REF_FORMAT=files new_topic_repo
  commit "chore: base" || exit 1
  git -C "$R" branch main || exit 1
  mkdir -p "$R/.git/refs/remotes/origin" || exit 1
  printf 'invalid ref record\n' > "$R/.git/refs/remotes/origin/main" || exit 1
  check "an unreadable remote branch prevents local fallback" 1 "cannot inspect refs/remotes/origin/main" --
fi

# --- Case 1: all-conventional range passes ----------------------------------
new_repo
commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
commit "feat: add x" || exit 1
commit "fix(scope): y" || exit 1
head="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
# Sanity: base..HEAD must contain exactly the two later commits.
n="$(git -C "$R" rev-list --count "$base..HEAD")" || exit 1
[ "$n" -eq 2 ] || { echo "FAIL - setup: expected 2 commits in range, got $n"; failed=$((failed + 1)); }
check "good: conventional subjects pass with two commit IDs" 0 "OK — 2 commit(s)" -- "$base" "$head"

# --- Case 2: non-conventional subject fails ---------------------------------
new_repo
commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
commit "added stuff" || exit 1
n="$(git -C "$R" rev-list --count "$base..HEAD")" || exit 1
[ "$n" -eq 1 ] || { echo "FAIL - setup: expected 1 commit in range, got $n"; exit 1; }
check_offender "added stuff" "$base..HEAD"
check_offender "added stuff" "$base" HEAD
head="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
check_offender "added stuff" "$base" "$head"
rm -rf "$R"

# --- Case 3: revert auto-message is skipped ---------------------------------
new_repo
commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
commit 'Revert "feat: x"' || exit 1
check "skip-revert: revert auto-message passes" 0 "OK — 1 commit(s)" -- "$base" HEAD

# --- Case 4: empty range is a clean pass ------------------------------------
new_repo
commit "chore: init" || exit 1
check "empty-range: nothing to lint passes" 0 "nothing to lint" -- HEAD HEAD

# Explicit syntax and endpoint semantics are tested against real Git data.
new_repo || exit 1
commit "feat: initial" || exit 1
git -C "$R" tag initial HEAD || exit 1
check "a search containing two dots is not accepted in single-argument form" \
  1 "failing closed" -- ':/^feat..initial'

new_repo || exit 1
commit "feat: initial" || exit 1
check "two arguments must resolve separately before constructing a range" \
  1 "failing closed" -- ':/^feat' initial

new_repo || exit 1
commit "feat: initial" || exit 1
commit "chore: follow up" || exit 1
check "an explicitly delimited search endpoint resolves to one commit" \
  0 "OK — 1 commit(s)" -- ':/^feat..initial' HEAD

new_repo || exit 1
commit "chore: init" || exit 1
commit "feat: update" || exit 1
check "tree is not a commit endpoint" 1 "failing closed" -- HEAD~1 'HEAD^{tree}'

new_repo || exit 1
printf '%s\n' 'fixture content' > "$R/blob" || exit 1
git -C "$R" add -- blob || exit 1
commit "chore: init" || exit 1
check "blob is not a commit endpoint" 1 "failing closed" -- 'HEAD:blob' HEAD

new_repo || exit 1
commit "chore: init" || exit 1
git -C "$R" branch fixture-base || exit 1
commit "feat: update" || exit 1
git -C "$R" tag fixture-base HEAD || exit 1
git -C "$R" config core.warnAmbiguousRefs false || exit 1
check "branch and tag sharing a short name are ambiguous" \
  1 "failing closed" -- fixture-base HEAD

new_repo || exit 1
GIT_AUTHOR_DATE='2025-01-01T00:00:00Z' GIT_COMMITTER_DATE='2025-01-01T00:00:00Z' \
  commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
GIT_AUTHOR_DATE='2026-01-01T00:00:00Z' GIT_COMMITTER_DATE='2026-01-01T00:00:00Z' \
  commit "feat: update" || exit 1
reflog='HEAD@{2025-06-01 00:00:00 +0000}'
[[ "$(git -C "$R" rev-parse --verify "$reflog")" == "$base" ]] || exit 1
check "timestamped reflog endpoint resolves before traversal" \
  0 "OK — 1 commit(s)" -- "$reflog..HEAD"

new_repo || exit 1
commit "chore: init" || exit 1
commit "feat: update" || exit 1
check "a reflog expression that expands to multiple revisions is rejected" \
  1 "failing closed" -- 'HEAD@{0}^!' HEAD

new_repo || exit 1
commit "chore: init" || exit 1
check "single-argument empty interval is valid" 0 "nothing to lint" -- HEAD..HEAD

new_repo || exit 1
commit "chore: init" || exit 1
check "omitted interval endpoint is rejected" 1 "failing closed" -- ..HEAD

# --- Case 5: unresolvable base fails closed ---------------------------------
new_repo
commit "chore: init" || exit 1
check "fail-closed: bogus base SHA fails" 1 "failing closed" \
  -- deadbeefdeadbeefdeadbeefdeadbeefdeadbeef HEAD

# Git traces to stderr even when a traversal succeeds.
new_repo
commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
commit "feat: add fixture" || exit 1
GIT_TRACE=1 check "explicit range lints exactly one commit with tracing enabled" \
  0 "OK — 1 commit(s)" -- "$base" HEAD

new_repo
commit "chore: init" || exit 1
base="$(git -C "$R" rev-parse --verify HEAD)" || exit 1
commit "feat: add fixture" || exit 1
git -C "$R" update-ref refs/remotes/origin/main "$base" || exit 1
git -C "$R" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main || exit 1
if [ "$probe_status" -eq 129 ]; then
  GIT_TRACE=1 check "traced automatic range on older Git requests explicit endpoints" 1 "pass an explicit range" --
else
  GIT_TRACE=1 check "remote default lints exactly one commit with tracing enabled" \
    0 "OK — 1 commit(s)" --
fi

new_repo
commit "chore: init" || exit 1
LC_ALL=C check "failed traversal preserves Git's diagnostic" 1 "fatal:" \
  -- deadbeefdeadbeefdeadbeefdeadbeefdeadbeef HEAD

echo "---"
echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]

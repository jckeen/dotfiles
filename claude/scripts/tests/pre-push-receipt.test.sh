#!/usr/bin/env bash
# pre-push-receipt.test.sh — what githooks/pre-push does to a real git push.
#
# The hook depends on the secret scan alone: a push needs no review receipt.
# Each case pushes through the real hook with the real gitleaks to a local bare
# origin under mktemp, so nothing here reaches the network or runs a reviewer.
# gitleaks must be installed (./setup.sh installs it): without it the blocking
# case cannot be shown, so the suite fails rather than skips.
# Run directly; exit 1 on any failure.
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
HOOK="$SCRIPT_DIR/../../../githooks/pre-push"
[[ -f "$HOOK" ]] || HOOK="$SCRIPT_DIR/../../githooks/pre-push"
[[ -f "$HOOK" ]] || { echo "SKIP-FAIL: cannot locate githooks/pre-push" >&2; exit 1; }
command -v gitleaks >/dev/null || { echo "SKIP-FAIL: gitleaks is not installed" >&2; exit 1; }

pass=0
failed=0
R=""
ORIGIN=""
OUT=""
RC=0

# A throwaway HOME so no real Git or tool config is consulted.
FAKE_HOME="$(mktemp -d)"
export HOME="$FAKE_HOME"
export GIT_CONFIG_GLOBAL="$FAKE_HOME/gitconfig"
export GIT_CONFIG_SYSTEM=/dev/null
: > "$GIT_CONFIG_GLOBAL"
unset GITLEAKS_SKIP
trap 'rm -rf -- "$FAKE_HOME" "$R" "$ORIGIN"' EXIT

assert() {
  local name="$1" cond="$2"
  if eval "$cond"; then
    pass=$((pass + 1))
    echo "ok   - $name"
  else
    failed=$((failed + 1))
    echo "FAIL - $name (condition: $cond)"
    sed 's/^/      | /' <<<"$OUT"
  fi
}

# new_repo <file content> — a repo on `feature` with one committed change and a
# bare origin, with the real pre-push hook installed the way setup.sh installs
# it (a symlink).
new_repo() {
  R="$(mktemp -d)"
  ORIGIN="$(mktemp -d)"
  git -C "$ORIGIN" init -q --bare -b main
  git -C "$R" init -q -b main
  git -C "$R" config user.email t@t.test
  git -C "$R" config user.name test
  echo "base line" > "$R/code.txt"
  git -C "$R" add code.txt
  git -C "$R" commit -qm init
  git -C "$R" remote add origin "$ORIGIN"
  git -C "$R" push -q origin main
  git -C "$R" checkout -qb feature
  printf '%s\n' "$1" > "$R/widget.ts"
  git -C "$R" add widget.ts
  git -C "$R" commit -qm "fixture change"
  ln -sf "$HOOK" "$R/.git/hooks/pre-push"
}

# push [git push args...] — defaults to pushing the feature branch.
push() {
  [ "$#" -gt 0 ] || set -- feature
  OUT="$(git -C "$R" push origin "$@" 2>&1)"
  # shellcheck disable=SC2034  # RC is read inside the eval'd assert conditions.
  RC=$?
}

on_origin() { git -C "$ORIGIN" rev-parse --verify --quiet refs/heads/feature >/dev/null; }

cleanup() { rm -rf "$R" "$ORIGIN"; R=""; ORIGIN=""; }

# Shaped like a GitHub token, so gitleaks' own rule fires. Joined at run time:
# written out whole, this file would trip the scan it tests.
FAKE_SECRET="$(printf '%s_%s' ghp 'R7kQ2mZx9LbT4vWc8NpY3sHd6JfG1aEu5oKi')"

# ── A commit nobody reviewed ships ────────────────────────────────────
new_repo "const widget = 1;"
push
assert "a commit with no receipt pushes" "[ \"\$RC\" -eq 0 ] && on_origin"
assert "the commit was scanned" "grep -qF 'no leaks found' <<<\"\$OUT\""
assert "no receipt was recorded along the way" "[ ! -e '$R/.git/review-receipts' ]"

# ── Deleting a remote ref still works ─────────────────────────────────
push --delete feature
assert "a remote ref can be deleted" "[ \"\$RC\" -eq 0 ] && ! on_origin"
cleanup

# ── A secret is blocked before it leaves the machine ──────────────────
new_repo "const t = \"$FAKE_SECRET\";"
push
assert "a commit holding a secret is BLOCKED" \
  "[ \"\$RC\" -ne 0 ] && grep -qF 'BLOCKED: gitleaks found potential secrets' <<<\"\$OUT\""
assert "nothing reached the origin" "! on_origin"
assert "the secret is not echoed" "! grep -qF '$FAKE_SECRET' <<<\"\$OUT\""

# The same commit with the escape hatch: only the scan stood in its way.
export GITLEAKS_SKIP=1
push
unset GITLEAKS_SKIP
assert "GITLEAKS_SKIP=1 skips the scan and says so" \
  "[ \"\$RC\" -eq 0 ] && grep -qF 'gitleaks scan skipped' <<<\"\$OUT\" && on_origin"
cleanup

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]

#!/usr/bin/env bash
# setup-worktree-guard.test.sh — setup.sh must refuse to publish $HOME links
# from a linked git worktree. Managed links resolve against the checkout that
# runs setup.sh, so a temporary worktree leaves ~/.claude pointing at a path
# that is deleted when the branch lands (two ~/.claude/scripts links dangled
# at /tmp/trnn-gate-*/ this way). Clones the repo into a scratch dir so the
# real worktree list is never touched, copies setup.sh and its tmux helper into
# both checkouts so an uncommitted change is what gets tested, and asserts:
# refusal + zero $HOME writes from the linked worktree, the documented
# override proceeds, and the main checkout is unaffected.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

pass=0
failed=0
ok()   { pass=$((pass + 1));   echo "ok   - $1"; }
fail() { failed=$((failed + 1)); echo "FAIL - $1"; }

ROOT="$(mktemp -d)"
trap 'rm -rf "$ROOT"' EXIT
TESTHOME="$ROOT/home"
MAIN="$ROOT/main"
WT="$ROOT/linked"
mkdir -p "$TESTHOME" "$ROOT/empty-dev"
export DOTFILES_DEV_DIR="$ROOT/empty-dev"
unset CODEX_MEMORY_REPO AGY_MEMORY_REPO XDG_CONFIG_HOME DOTFILES_SERVICES

git clone -q "$REPO_ROOT" "$MAIN"
git -C "$MAIN" worktree add -q --detach "$WT" HEAD
cp "$REPO_ROOT/setup.sh" "$REPO_ROOT/lib-tmux.sh" "$MAIN/"
cp "$REPO_ROOT/setup.sh" "$REPO_ROOT/lib-tmux.sh" "$WT/"

snapshot() { (cd "$1" && find . -mindepth 1 | sort); }
before="$(snapshot "$TESTHOME")"

out="$(HOME="$TESTHOME" "$WT/setup.sh" --yes --dry-run 2>&1)"
rc=$?
if [ "$rc" -ne 0 ] && grep -q 'refusing to run setup.sh from a linked git worktree' <<< "$out"; then
  ok "linked worktree is refused with a clear error (exit $rc)"
else
  fail "linked worktree was not refused (exit $rc):"
  sed 's/^/      | /' <<< "$out"
fi
if grep -Fq "Run $MAIN/setup.sh instead" <<< "$out"; then
  ok "refusal names the main checkout's setup.sh"
else
  fail "refusal does not point at the main checkout"
fi
if [ "$(snapshot "$TESTHOME")" = "$before" ]; then
  ok "refused run made zero writes under \$HOME"
else
  fail "refused run wrote under \$HOME"
fi

out="$(HOME="$TESTHOME" "$WT/setup.sh" --check 2>&1)"
if ! grep -q 'refusing to run setup.sh' <<< "$out"; then
  ok "--check stays usable from a linked worktree (read-only)"
else
  fail "--check was refused from a linked worktree"
fi

# A read-only flag anywhere in argv must not exempt a mutating action that
# dispatches first.
out="$(HOME="$TESTHOME" "$WT/setup.sh" --repair --show-services 2>&1)"
if grep -q 'refusing to run setup.sh' <<< "$out" && [ "$(snapshot "$TESTHOME")" = "$before" ]; then
  ok "--repair --show-services is still refused from a linked worktree"
else
  fail "--repair --show-services bypassed the linked-worktree guard"
fi

out="$(HOME="$TESTHOME" DOTFILES_ALLOW_LINKED_WORKTREE=1 "$WT/setup.sh" --yes --dry-run 2>&1)"
if ! grep -q 'refusing to run setup.sh' <<< "$out" && grep -q 'Mode: DRY-RUN' <<< "$out"; then
  ok "DOTFILES_ALLOW_LINKED_WORKTREE=1 overrides the guard"
else
  fail "override did not proceed past the guard"
fi

out="$(HOME="$TESTHOME" "$MAIN/setup.sh" --yes --dry-run 2>&1)"
if ! grep -q 'refusing to run setup.sh' <<< "$out" && grep -q 'Mode: DRY-RUN' <<< "$out"; then
  ok "main checkout is not refused"
else
  fail "main checkout was refused:"
  sed 's/^/      | /' <<< "$out" | head -5
fi

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]

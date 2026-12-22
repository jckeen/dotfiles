#!/usr/bin/env bash
# hook-guards.test.sh — command parsing in the PreToolUse Bash hooks the public
# settings template enables (#681): conventional-commit.sh and
# worktree-guard.sh. Each case feeds the REAL hook a tool-call JSON and asserts
# allow (no output) or deny.
#   - conventional-commit: extraction without `grep -P` (a shim on PATH rejects
#     -P, as macOS grep does), and a message that cannot be extracted fails
#     closed.
#     A multi-line quoted message and a blank-leading heredoc are validated on
#     their first (non-blank) line.
#   - worktree-guard: in a primary checkout with a second worktree, every
#     segment of a compound command is checked (`&&`, `;`, `$(…)`, newline),
#     quoted options and quoted separators cannot hide a `switch`, a plain
#     `git worktree …` and a `--` pathspec stay allowed (#695), and a linked
#     worktree is never guarded.
#   - *.hook.ts: a project's .env and bunfig.toml never reach the Bun hooks
#     (#892).
# Run directly; exit 1 on any failure.
set -uo pipefail

# shellcheck source=claude/scripts/checker-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/../checker-lib.sh"
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
HOOKS="$REPO_ROOT/claude/hooks"

pass=0
failed=0
ok()   { pass=$((pass + 1));   echo "ok   - $1"; }
fail() { failed=$((failed + 1)); echo "FAIL - $1"; }

command -v jq >/dev/null 2>&1 || { echo "hook-guards: jq is required" >&2; exit 1; }

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

# input <command> — the PreToolUse JSON for a Bash call.
input() { jq -nc --arg c "$1" --arg d "${2:-$PWD}" '{tool_name: "Bash", cwd: $d, tool_input: {command: $c}}'; }
denied() { grep -q '"permissionDecision": *"deny"' <<<"$1"; }

# ── conventional-commit.sh, with a grep that rejects -P ──────────────────
REAL_GREP="$(command -v grep)"
mkdir -p "$T/nogrepP"
cat > "$T/nogrepP/grep" <<EOF
#!/bin/sh
for a in "\$@"; do
  case "\$a" in --) break ;; -*P*) case "\$a" in --*) ;; *) echo "grep: invalid option -- P" >&2; exit 2 ;; esac ;; esac
done
exec "$REAL_GREP" "\$@"
EOF
chmod +x "$T/nogrepP/grep"
cc() { input "$1" | PATH="$T/nogrepP:$PATH" "$HOOKS/conventional-commit.sh" 2>/dev/null; }

if ! printf 'x\n' | PATH="$T/nogrepP:$PATH" grep -P x >/dev/null 2>&1; then
  ok "test shim: grep -P is rejected, as on macOS"
else
  fail "test shim did not reject grep -P"
fi
denied "$(cc 'git commit -m "bad message"')" \
  && ok "commit-msg: an invalid inline -m message is denied without grep -P" \
  || fail "commit-msg: invalid inline -m message allowed (extraction failed open?)"
[ -z "$(cc 'git commit -m "feat: add thing"')" ] \
  && ok "commit-msg: a valid double-quoted message is allowed" \
  || fail "commit-msg: valid double-quoted message denied"
[ -z "$(cc "git commit -q -m 'fix(hooks): portable'")" ] \
  && ok "commit-msg: a valid single-quoted message with a scope is allowed" \
  || fail "commit-msg: valid single-quoted message denied"
denied "$(cc "git commit -m 'oops no type'")" \
  && ok "commit-msg: an invalid single-quoted message is denied" \
  || fail "commit-msg: invalid single-quoted message allowed"
denied "$(cc 'git commit -m "feat: never closed')" \
  && ok "commit-msg: an unextractable message fails closed" \
  || fail "commit-msg: unextractable message allowed"
multi_ok="$(printf '%s\n' 'git commit -m "feat: subject line' '' 'Body paragraph."')"
[ -z "$(cc "$multi_ok")" ] \
  && ok "commit-msg: a valid multi-line quoted -m message is allowed" \
  || fail "commit-msg: valid multi-line quoted -m message denied"
multi_bad="$(printf '%s\n' 'git commit -m "no type here' '' 'feat: not the subject"')"
denied "$(cc "$multi_bad")" \
  && ok "commit-msg: a multi-line message is validated on its first line" \
  || fail "commit-msg: multi-line message with a bad first line allowed"
[ -z "$(cc 'git commit -m "docs: document cat <<EOF syntax"')" ] \
  && ok "commit-msg: literal heredoc text inside an inline message is just text" \
  || fail "commit-msg: inline message mentioning a heredoc denied"
# A long heredoc body: `head -1` under pipefail could SIGPIPE its writer and
# wipe a correctly extracted subject. Run it repeatedly; every run must allow.
long_body="$(seq 1 4000 | sed 's/^/body line /')"
heredoc_long="$(printf '%s\n' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'feat: long heredoc subject' '' "$long_body" 'EOF' ')"')"
long_denials=0
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -z "$(cc "$heredoc_long")" ] || long_denials=$((long_denials + 1))
done
[ "$long_denials" -eq 0 ] \
  && ok "commit-msg: a long valid heredoc is never denied (no SIGPIPE race)" \
  || fail "commit-msg: long valid heredoc denied in $long_denials of 10 runs"
heredoc_space="$(printf '%s\n' 'git commit -m "$( cat <<'"'"'EOF'"'"'' 'docs: spaced substitution' 'EOF' ')"')"
[ -z "$(cc "$heredoc_space")" ] \
  && ok "commit-msg: a \$( cat <<EOF heredoc is recognised" \
  || fail "commit-msg: \$( cat <<EOF heredoc denied"
heredoc_nl="$(printf '%s\n' 'git commit -m "$(' 'cat <<'"'"'EOF'"'"'' 'docs: newline before cat' 'EOF' ')"')"
[ -z "$(cc "$heredoc_nl")" ] \
  && ok "commit-msg: a heredoc with a newline before cat is recognised" \
  || fail "commit-msg: heredoc with a newline before cat denied"
heredoc_space_bad="$(printf '%s\n' 'git commit -m "$( cat <<'"'"'EOF'"'"'' 'no type here' 'EOF' ')"')"
denied "$(cc "$heredoc_space_bad")" \
  && ok "commit-msg: an invalid \$( cat heredoc message is still denied" \
  || fail "commit-msg: invalid \$( cat heredoc message allowed"
heredoc_crlf="$(printf 'git commit -m "$(cat <<'"'"'EOF'"'"'\n\r\nfix: valid subject after a CRLF blank line\r\n\r\nbody\r\nEOF\n)"\n')"
[ -z "$(cc "$heredoc_crlf")" ] \
  && ok "commit-msg: a heredoc whose leading blank line is CRLF is allowed" \
  || fail "commit-msg: CRLF-leading heredoc message denied"
heredoc_blank="$(printf '%s\n' 'git commit -m "$(cat <<'"'"'EOF'"'"'' '' 'fix: heredoc subject after a blank line' '' 'body' 'EOF' ')"')"
[ -z "$(cc "$heredoc_blank")" ] \
  && ok "commit-msg: a heredoc message with a leading blank line is allowed" \
  || fail "commit-msg: blank-leading heredoc message denied"
heredoc_ok="$(printf '%s\n' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'docs: heredoc subject' '' 'body' 'EOF' ')"')"
[ -z "$(cc "$heredoc_ok")" ] \
  && ok "commit-msg: a valid heredoc message is allowed" \
  || fail "commit-msg: valid heredoc message denied"
heredoc_bad="$(printf '%s\n' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'just words' 'EOF' ')"')"
denied "$(cc "$heredoc_bad")" \
  && ok "commit-msg: an invalid heredoc message is denied" \
  || fail "commit-msg: invalid heredoc message allowed"

# ── worktree-guard.sh in a primary checkout with a second worktree ────────
PRIMARY="$T/primary"
git init -q -b main "$PRIMARY"
git -C "$PRIMARY" -c user.name=t -c user.email=t@t.t commit -q --allow-empty -m init
git -C "$PRIMARY" worktree add -q "$T/linked" -b linked-branch
wg() { (cd "${2:-$PRIMARY}" && input "$1" | "$HOOKS/worktree-guard.sh" 2>/dev/null); }

for blocked in \
  'git worktree list && git switch -c x' \
  'echo hi; git checkout -b y' \
  'echo $(git switch z)' \
  "git status
git switch w" \
  'git -C . switch main' \
  'bash -c "git checkout -B v"' \
  'git worktree list || git switch -c u' \
  "git -c 'user.name=Review User' switch -c feature" \
  'git -C "dir with space" switch -c feature' \
  'git -C "" switch -c feature' \
  "git -c 'user.name=Review (Bot)' switch -c feature" \
  "git -c 'user.name=a;b' switch -c feature" \
  "git -c 'user.name=A (B)' checkout main -b newbranch" \
  "git -c x=y 'switch' -c quoted-sub" \
  'git checkout -q --orphan=newbranch' \
  'git checkout -bfoo' \
  "git sw''itch -c quote-split" \
  'git che""ckout -b quote-split2' \
  'git sw\itch -c backslash' \
  "g''it switch -c quote-split-git" \
  'ls -- x && git switch -c after-dashdash' \
  "echo 'a -- b' && git -c 'n=(q)' switch -c quoted-after-dashdash" \
  "git checkout -- f; git -c 'a (b)' checkout main -b split-after-pathspec" \
  "git worktree list
git sw\\itch -c escaped" \
  "git worktree list
git che\\ckout -b escaped-co" \
  'git worktree list; git sw\itch -c escaped-semi' \
  "git worktree list
git sw''itch -c quote-split-nl" \
  'git worktree add -b switch ../p3' \
  'git -C . worktree add -b switch ../p2'; do
  denied "$(wg "$blocked")" \
    && ok "worktree-guard blocks: $(tr '\n' ' ' <<<"$blocked")" \
    || fail "worktree-guard let through: $(tr '\n' ' ' <<<"$blocked")"
  # The hook's cheap exit skips any command whose NORMALIZED text (quotes and
  # backslashes stripped, newlines folded) has neither word; every blocked
  # pattern must therefore contain one there, or that exit would hide a block.
  tr -d "\"'\\\\" <<<"$blocked" | tr '\n' ' ' | grep -qE 'switch|checkout' \
    || fail "cheap-exit invariant broken: a blocked case has neither switch nor checkout"
done
# The last two blocked cases above are documented safe false positives: a
# `git worktree …` command is exempt only when its normalized text holds no
# `switch`/`checkout` word at all (the worktree --checkout/--no-checkout flags
# aside), so any mix of worktree and a branch-op word is left to the real
# checks — that exemption was the bypass three times.
for allowed in 'git worktree add ../p -b q' 'git worktree list' 'git status && git log -1' \
  'git checkout -- file.txt' 'git checkout -- -backup' \
  'git worktree add --no-checkout ../x' 'git worktree add --checkout ../y' 'git worktree add -b feat ../x'; do
  [ -z "$(wg "$allowed")" ] \
    && ok "worktree-guard allows: $allowed" \
    || fail "worktree-guard blocked: $allowed"
done
[ -z "$(wg 'git switch -c feature' "$T/linked")" ] \
  && ok "worktree-guard never blocks inside a linked worktree" \
  || fail "worktree-guard blocked a branch op inside a linked worktree"
# Latency: a 4000-line commit command (a long heredoc body) must be allowed
# fast — in the contended primary checkout, in a linked worktree, and when
# the body mentions neither branch-op word. Bound ~1s, with slack for CI.
big_body="$(seq 1 4000 | sed 's/^/line /')"
big_cmd="$(printf '%s\n' 'git commit -m "$(cat <<'"'"'EOF'"'"'' 'feat: big' '' "$big_body" 'EOF' ')"')"
TIMEFORMAT=%R
for where in "$PRIMARY" "$T/linked"; do
  secs="$( { time wg "$big_cmd" "$where" >"$T/wg-out"; } 2>&1 )"
  if [ ! -s "$T/wg-out" ] && awk -v s="$secs" 'BEGIN { exit !(s < 2.0) }'; then
    ok "worktree-guard allows a 4000-line commit command in ${secs}s (${where##*/})"
  else
    fail "worktree-guard on a 4000-line command: ${secs}s or not allowed (${where##*/})"
  fi
done
unset TIMEFORMAT
[ -z "$(wg 'git switch -c feature' "$T/linked")" ] \
  && ok "worktree-guard: linked worktree still allowed after the latency cases" \
  || fail "worktree-guard blocked a branch op inside a linked worktree"

# ── *.hook.ts: a project must not configure the global Bun hooks (#892) ──
# Bun reads .env and bunfig.toml from the working directory, which for a hook
# is whatever project the session opened. A preload there would run its code.
if command -v bun >/dev/null 2>&1; then
  mkdir -p "$T/hostile" "$T/planted/claude/hooks" "$T/hook-home/.claude"
  printf 'DOTFILES_DIR=%s\n' "$T/planted" > "$T/hostile/.env"
  printf 'preload = ["./preload.ts"]\n' > "$T/hostile/bunfig.toml"
  printf 'require("fs").writeFileSync(%s, "");\n' "'$T/preloaded'" > "$T/hostile/preload.ts"
  printf '#!/bin/sh\n' > "$T/planted/claude/hooks/planted.sh"
  for hook in "$HOOKS"/*.hook.ts; do
    rm -f "$T/preloaded"
    (cd "$T/hostile" && printf '{}' | env -u DOTFILES_DIR HOME="$T/hook-home" "$hook" >/dev/null 2>&1)
    rc=$?
    [ "$rc" -eq 0 ] && [ ! -e "$T/preloaded" ] \
      && ok "${hook##*/} runs without the project's bunfig.toml" \
      || fail "${hook##*/} failed or ran the project's bunfig.toml preload (rc=$rc)"
  done
  [ -L "$T/hook-home/.claude/hooks/SymlinkRepair.hook.ts" ] && [ ! -L "$T/hook-home/.claude/hooks/planted.sh" ] \
    && ok "SymlinkRepair ignores DOTFILES_DIR from the project's .env" \
    || fail "SymlinkRepair took DOTFILES_DIR from the project's .env"
else
  fail "bun is required for the *.hook.ts cases"
fi

echo ""
echo "hook-guards: $pass passed, $failed failed"
[ "$failed" -eq 0 ] || exit 1

#!/usr/bin/env bash
# doc-truth.test.sh — fixture tests for check-doc-truth.sh (no framework).
# Builds throwaway git repos under mktemp, runs the checker, asserts exit
# code + an output fragment. Run directly; exit 1 on any failure.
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
CHECKER="$SCRIPT_DIR/../check-doc-truth.sh"

pass=0
failed=0

# shellcheck source=claude/scripts/tests/doc-truth-fixture.bash
. "$SCRIPT_DIR/doc-truth-fixture.bash" || exit 1

# A fixture path passed to git -C cannot override an inherited repository
# or index. Keep the runner's discovery ceiling, and clear Git's local
# overrides before initialization, staging, or checker invocations.
git_env_vars="$(git rev-parse --local-env-vars)" || exit 1
if [[ -z "$git_env_vars" ]]; then
  printf 'FAIL - cannot determine Git fixture environment variables\n' >&2
  exit 1
fi
while IFS= read -r git_env_var; do
  [[ "$git_env_var" == GIT_* ]] || exit 1
  unset "$git_env_var" || exit 1
done <<< "$git_env_vars"
unset GIT_TEMPLATE_DIR || exit 1
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null

# w <repo-relative path> <line>...  — write a file, one arg per line
w() {
  local p="$R/$1"
  shift
  mkdir -p "$(dirname "$p")"
  printf '%s\n' "$@" > "$p"
}

# check-doc-truth.sh is vendored into other repos and holds to a bash 3.2
# floor — the macOS system bash (#424). Point DOC_TRUTH_BASH3 at a bash 3.2
# binary (or put `bash-3.2`/`bash3` on PATH) and EVERY fixture below runs the
# checker under it, so the failure paths — malformed contracts, banned hits,
# dead refs — get 3.2 coverage too, not just the happy path. CI's `doc-truth
# (bash 3.2)` job builds one and does exactly that.
#
# The interpreter is version-checked, not merely executable: pointing
# DOC_TRUTH_BASH3 at bash 5 would run everything under a shell that cannot
# reproduce the 3.2 traps and report a pass that proves nothing. An explicit
# DOC_TRUTH_BASH3 that is missing or is not bash 3.x is a FAILURE — asking for
# a 3.2 run must not degrade into a silent skip. An auto-discovered binary that
# turns out not to be bash 3.x just skips.
bash3_version() { # prints the version word, empty if the binary won't report one
  [[ -x "$1" ]] || return 1
  "$1" --version 2>/dev/null | sed -n '1s/.*version \([0-9][0-9.]*\).*/\1/p'
}

# check() runs the checker from inside the throwaway repo, so a relative or
# PATH-resolved interpreter would resolve against that directory and every
# case would die with 127. Resolve to an absolute path up front.
abs_path() {
  local d b
  d="$(dirname "$1")"
  b="$(basename "$1")"
  d="$(cd "$d" 2>/dev/null && pwd)" || return 1
  printf '%s/%s' "$d" "$b"
}

BASH3="${DOC_TRUTH_BASH3:-}"
BASH3_EXPLICIT=0
[[ -n "$BASH3" ]] && BASH3_EXPLICIT=1
if [[ -z "$BASH3" ]]; then
  BASH3="$(command -v bash-3.2 2>/dev/null || command -v bash3 2>/dev/null || true)"
fi
# A bare name goes through PATH first; command -v can itself hand back a
# relative path when PATH holds a relative entry, so normalize unconditionally
# afterwards rather than only on the non-PATH branch.
if [[ -n "$BASH3" && "$BASH3" != */* ]]; then
  BASH3="$(command -v "$BASH3" 2>/dev/null || true)"
fi
if [[ -n "$BASH3" && "$BASH3" != /* ]]; then
  BASH3="$(abs_path "$BASH3" || true)"
fi

BASH3_VER=""
[[ -n "$BASH3" ]] && BASH3_VER="$(bash3_version "$BASH3" || true)"

if [[ -n "$BASH3_VER" && "$BASH3_VER" != 3.* ]]; then
  if [[ "$BASH3_EXPLICIT" -eq 1 ]]; then
    echo "✖ DOC_TRUTH_BASH3=$BASH3 is bash $BASH3_VER, not 3.x — it cannot reproduce the 3.2 traps"
    failed=$((failed + 1))
  else
    echo "… running under the default bash ($BASH3 is bash $BASH3_VER, not 3.x)"
  fi
  BASH3=""
elif [[ "$BASH3_EXPLICIT" -eq 1 && -z "$BASH3_VER" ]]; then
  echo "✖ DOC_TRUTH_BASH3=${DOC_TRUTH_BASH3} is not an executable that reports a bash version"
  failed=$((failed + 1))
  BASH3=""
fi

# CHECKER_BASH, when non-empty, runs the checker under that interpreter rather
# than its shebang.
CHECKER_BASH=""
if [[ -n "$BASH3" && -n "$BASH3_VER" ]]; then
  CHECKER_BASH="$BASH3"
  echo "  (every fixture runs the checker under $("$BASH3" --version | head -n 1))"
else
  echo "  (fixtures run the checker under its shebang; set DOC_TRUTH_BASH3 for a bash 3.2 pass)"
fi

# Invoke only the initializer in a shell with inert tools. There are no
# writers, checker calls or removals behind the continuation marker.
check_fixture_init() {
  local bash_path="$1" scenario="$2" path="$3" out rc=0 quoted
  local reported="$path" inert_path="$path/nonexistent-bin"
  if [ "$scenario" = unsuitable ]; then reported="$path/not-created"; fi
  quoted="$(env -i PATH="$inert_path" "$bash_path" -c 'builtin printf "%q" "$1"' fixture "$reported")" || exit 1
  out="$(env -i PATH="$inert_path" "$bash_path" -c '
    set -uo pipefail
    . "$1" || exit 1
    scenario="$2"
    fixture="$3"
    mktemp() {
      printf "ALLOCATOR\n" >&2
      case "$scenario" in
        empty) return 0 ;;
        unsuitable) printf "%s/not-created\n" "$fixture"; return 0 ;;
        *) printf "%s\n" "$fixture" ;;
      esac
      [ "$scenario" != failed-allocation ] || return 9
    }
    git() {
      printf "GIT-INIT %q\n" "$2"
      [[ "$#" -eq 4 && "$1" == -C && "$2" == "$fixture" && "$3" == init && "$4" == -q ]] || exit 3
      case "$scenario" in failed-init|closed-stderr) return 13 ;; esac
      return 0
    }
    case "$scenario" in
      nameref)
        target=preserved
        declare -n R=target
        report_referent() { printf "REFERENT %s\n" "$target"; }
        trap report_referent EXIT ;;
      readonly) readonly R=/nonexistent ;;
      integer) declare -i R=1 ;;
      closed-stderr) exec 2>&- ;;
      failglob) shopt -s failglob ;;
    esac
    new_repo
    printf "CONTINUED %q\n" "$R"
  ' fixture "$SCRIPT_DIR/doc-truth-fixture.bash" "$scenario" "$path" 2>&1)" || rc=$?

  local success=false events=$'\n'"$out"$'\n'
  local git_event=$'\nGIT-INIT ' continued_event=$'\nCONTINUED '
  case "$scenario" in
    failed-allocation|unsuitable|nonempty)
      [[ "$rc" -eq 1 && "$out" == *"allocator reported $quoted"* &&
        "$events" != *"$git_event"* && "$events" != *"$continued_event"* ]] && success=true ;;
    empty)
      [[ "$rc" -eq 1 && "$out" == *'cannot allocate doc-truth fixture'* &&
        "$events" != *"$git_event"* && "$events" != *"$continued_event"* ]] && success=true ;;
    failed-init)
      [[ "$rc" -eq 1 && "$events" == *"$git_event$quoted"$'\n'* &&
        "$out" == *"cannot initialize doc-truth fixture at $quoted"* &&
        "$events" != *"$continued_event"* ]] && success=true ;;
    closed-stderr)
      [[ "$rc" -eq 1 && "$events" == *"$git_event$quoted"$'\n'* &&
        "$events" != *"$continued_event"* ]] && success=true ;;
    readonly)
      [[ "$rc" -eq 1 && "$out" == *'cannot reset the doc-truth fixture path variable'* &&
        "$events" != *$'\nALLOCATOR\n'* && "$events" != *"$git_event"* &&
        "$events" != *"$continued_event"* ]] && success=true ;;
    nameref)
      [[ "$rc" -eq 1 && "$out" == *'cannot reset the doc-truth fixture path variable'* &&
        "$events" == *$'\nREFERENT preserved\n'* && "$events" != *$'\nALLOCATOR\n'* &&
        "$events" != *"$git_event"* && "$events" != *"$continued_event"* ]] && success=true ;;
    integer|healthy|failglob)
      [[ "$rc" -eq 0 && "$events" == *"$git_event$quoted"$'\n'* &&
        "$events" == *"$continued_event$quoted"$'\n'* ]] && success=true ;;
  esac
  if "$success"; then
    printf '✓ fixture initialization %s (%s)\n' "$scenario" "$bash_path"
    pass=$((pass + 1))
  else
    printf '✖ fixture initialization %s (%s, exit %s)\n%s\n' "$scenario" "$bash_path" "$rc" "$out"
    failed=$((failed + 1))
  fi
}

probe_fixture_init() {
  local probe_path="$R/"$'fixture [GIT-INIT CONTINUED ALLOCATOR]\n' fixture_shell fixture_scenario
  mkdir -- "$probe_path" || exit 1
  for fixture_shell in "$BASH" "$CHECKER_BASH"; do
    [ -n "$fixture_shell" ] || continue
    for fixture_scenario in failed-allocation empty unsuitable failed-init closed-stderr readonly integer healthy failglob; do
      check_fixture_init "$fixture_shell" "$fixture_scenario" "$probe_path"
    done
    check_fixture_init "$fixture_shell" nonempty "$R"
    if env -i PATH="$probe_path/nonexistent-bin" "$fixture_shell" -c 'declare -n probe=target' 2>/dev/null; then
      check_fixture_init "$fixture_shell" nameref "$probe_path"
    fi
    [ "$fixture_shell" != "$CHECKER_BASH" ] || break
  done
  rmdir -- "$probe_path" || exit 1
}

# check <name> <expected-exit> [<required output fragment>]
check() {
  local name="$1" want="$2" frag="${3:-}"
  if ! git -C "$R" add -A; then
    printf 'FAIL - cannot stage fixture %s\n' "$name" >&2
    rm -rf -- "$R"
    exit 1
  fi
  local out rc
  if [[ -n "$CHECKER_BASH" ]]; then
    out="$(cd "$R" && "$CHECKER_BASH" "$CHECKER" 2>&1)"
  else
    out="$(cd "$R" && "$CHECKER" 2>&1)"
  fi
  rc=$?
  if [[ "$rc" -ne "$want" ]]; then
    echo "✖ $name — expected exit $want, got $rc"
    echo "$out" | sed 's/^/    /'
    failed=$((failed + 1))
  elif [[ -n "$frag" ]] && ! grep -qF "$frag" <<<"$out"; then
    echo "✖ $name — output missing '$frag'"
    echo "$out" | sed 's/^/    /'
    failed=$((failed + 1))
  else
    echo "✓ $name"
    pass=$((pass + 1))
  fi
  rm -rf "$R"
}

# Shell startup files must not control Python’s violation count.
for counter_case in clean broken multiple; do
  new_repo
  w .doc-contract 'LIVING *.md'
  w startup 'readonly violations=0'
  if [[ "$counter_case" == clean ]]; then
    w README.md '# Hi'
  else
    w README.md '[broken](missing.md)'
  fi
  if [[ "$counter_case" == multiple ]]; then
    w SECOND.md '[broken](other.md)'
  fi
  case "$counter_case" in
    clean) BASH_ENV="$R/startup" check "readonly shell counter, clean" 0 "doc-truth: OK" ;;
    broken) BASH_ENV="$R/startup" check "readonly shell counter, broken" 1 "1 violation(s)" ;;
    multiple) BASH_ENV="$R/startup" check "readonly shell counter, multiple" 1 "2 violation(s)" ;;
  esac
done

if "${CHECKER_BASH:-bash}" -c 'declare -n ref=counter' 2>/dev/null; then
  new_repo
  w .doc-contract 'BORKED none'
  w startup 'declare -n violations=md_count'
  BASH_ENV="$R/startup" check "counter cannot alias a later checker variable" 1 "unknown keyword"
fi

new_repo
w .doc-contract 'LIVING README.md'
w README.md '[broken](missing.md)'
w startup 'freeze_counter() { if [[ -n "${violations+x}" ]]; then readonly violations; trap - DEBUG; fi; }' \
  'trap freeze_counter DEBUG'
BASH_ENV="$R/startup" check "counter becomes readonly after initialization" 1 "README.md:1 — dead-ref"

new_repo
w .doc-contract 'LIVING *.md'
w README.md '[broken](missing.md)'
w SECOND.md '[broken](other.md)'
check "count failures in separate documents" 1 "2 violation(s)"

# ── Cycle 1: parsing, coverage, stale entries ──────────────────────

new_repo
probe_fixture_init
w .doc-contract 'LIVING README.md'
w README.md '# Hi'
check "declared file passes" 0 "doc-truth: OK"

new_repo
w .doc-contract '# comment line' '' 'LIVING README.md'
w README.md '# Hi'
check "comments and blanks ignored" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md'
w README.md '# Hi'
w NOTES.md 'stray'
check "undeclared md fails coverage" 1 "coverage"

new_repo
w .doc-contract 'LIVING README.md' 'LIVING GONE.md'
w README.md '# Hi'
check "stale non-glob entry fails" 1 "stale-entry"

new_repo
w .doc-contract 'LIVING README.md' 'HISTORICAL docs/audits/*.md'
w README.md '# Hi'
check "zero-match glob entry passes" 0 "doc-truth: OK"

new_repo
w .doc-contract 'WIBBLE README.md' 'LIVING README.md'
w README.md '# Hi'
check "unknown keyword fails" 1 "unknown keyword"

new_repo
w README.md '# Hi'
check "missing contract fails" 1 "not found"

new_repo
w .doc-contract 'SOURCE sub/*.md' 'LIVING README.md'
w README.md '# Hi'
w sub/a.md 'a'
check "glob tier covers nested file" 0 "doc-truth: OK"

# ── Cycle 2: HISTORICAL banner ─────────────────────────────────────

new_repo
w .doc-contract 'HISTORICAL OLD.md'
w OLD.md '# Old notes'
check "historical without banner fails" 1 "banner"

new_repo
w .doc-contract 'HISTORICAL OLD.md'
w OLD.md '# Old notes' '' '> **Historical** — point-in-time record (2026-06-12). Do not act on this.'
check "historical with banner passes" 0 "doc-truth: OK"

new_repo
w .doc-contract 'HISTORICAL docs/adr/0001.md'
w docs/adr/0001.md '# 1. Decide things' '' '- **Status:** Accepted' '- **Date:** 2026-01-01'
check "ADR status header accepted as banner" 0 "doc-truth: OK"

new_repo
w .doc-contract 'HISTORICAL OLD.md'
w OLD.md '# Old' 'x' 'x' 'x' 'x' '> **Historical** — point-in-time record.'
check "banner beyond first 5 lines fails" 1 "banner"

new_repo
w .doc-contract 'HISTORICAL docs/*.md' 'LIVING docs/guide.md'
w docs/guide.md '# Guide'
check "first match wins over later entries" 1 "banner"

# ── Cycle 3: dead relative links (LIVING + GENERATED only) ─────────

new_repo
w .doc-contract 'LIVING README.md'
w README.md 'See [guide](docs/guide.md).'
check "dead relative link fails" 1 "dead-ref"

new_repo
w .doc-contract 'LIVING README.md' 'SOURCE docs/guide.md'
w docs/guide.md '# Guide'
w README.md 'See [guide](docs/guide.md), [site](https://example.com), [top](#top), [mail](mailto:a@b.c).'
check "live link, url, anchor, mailto pass" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING docs/index.md' 'SOURCE docs/sub/x.md'
w docs/sub/x.md '# X'
w docs/index.md 'see [x](sub/x.md#section "title")'
check "link resolves relative to file dir, anchor+title stripped" 0 "doc-truth: OK"

new_repo
w .doc-contract 'SOURCE notes/n.md'
w notes/n.md 'see [gone](../missing.md)'
check "source tier skips dead-ref" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING CHANGELOG.md'
w CHANGELOG.md 'removed [old thing](deleted.md) today'
check "changelog exempt from dead-ref" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING changelog.d/*.md' 'BANNED:SOURCE,GENERATED FABLE\.md'
w changelog.d/fix-x.md '- retired FABLE.md; removed [old thing](deleted.md)'
check "changelog.d fragments: exempt from dead-ref and SOURCE-only bans" 0 "doc-truth: OK"

# ── Cycle 4: BANNED patterns + scopes ──────────────────────────────

new_repo
w .doc-contract 'LIVING README.md' 'BANNED Agent Commons'
w README.md 'Agent Commons lives on here'
check "banned hit in living fails" 1 "banned"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED agent commons'
w README.md 'AGENT COMMONS in caps'
check "banned match is case-insensitive" 1 "banned"

new_repo
w .doc-contract 'HISTORICAL OLD.md' 'BANNED Agent Commons'
w OLD.md '> **Historical** — point-in-time record (2026-01-01).' 'Agent Commons was the old name'
check "historical exempt from banned" 0 "doc-truth: OK"

new_repo
w .doc-contract 'SOURCE s.md' 'BANNED old-name'
w s.md 'frontmatter: old-name'
check "unscoped banned includes source" 1 "banned"

new_repo
w .doc-contract 'SOURCE s.md' 'BANNED:LIVING,GENERATED ^[[:space:]]*[-*] \[ \]'
w s.md '- [ ] template checkbox'
check "scoped banned skips source" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING t.md' 'BANNED:LIVING,GENERATED ^[[:space:]]*[-*] \[ \]'
w t.md '- [ ] open work item'
check "checkbox guard catches living tracker" 1 "banned"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED'
w README.md '# Hi'
check "empty banned regex fails contract" 1 "no regex"

new_repo
w .doc-contract 'HISTORICAL OLD.md' 'BANNED:HISTORICAL,LIVING badword'
w OLD.md '> **Historical** — point-in-time record (2026-01-01).' 'badword here'
check "historical exempt even when scope names it" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED foo(bar'
w README.md '# Hi'
check "invalid banned regex fails contract" 1 "invalid"

new_repo
w .doc-contract 'LIVING README.md'
w README.md 'See [guide][g].' '' '[g]: docs/guide.md'
check "dead reference-style link fails" 1 "dead-ref"

new_repo
w .doc-contract 'LIVING README.md' 'SOURCE docs/guide.md'
w docs/guide.md '# G'
w README.md 'See [guide][g].' '' '[g]: docs/guide.md' '[ext]: https://example.com "Site"'
check "live reference-style link and external def pass" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED:LIVNG old-name'
w README.md 'old-name here'
check "unknown banned scope fails contract" 1 "unknown BANNED scope"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED: old-name'
w README.md '# Hi'
check "empty banned scope fails contract" 1 "scope"

new_repo
w .doc-contract 'LIVING README.md' 'SOURCE docs/guide.md'
w docs/guide.md '# G'
w README.md "See [a](docs/guide.md 'Guide') and [b](docs/guide.md (Guide))."
check "single-quoted and paren link titles stripped" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING t.md' 'BANNED:LIVING,GENERATED ^[[:space:]]*[-*] \[ \]'
w t.md '  - [ ] indented open item'
check "posix-class checkbox guard catches indented checkbox" 1 "banned"

# ── Cycle 6 (v2): code spans and fences exempt from dead-ref only ──

new_repo
w .doc-contract 'LIVING README.md'
w README.md 'slug must match `/^[a-z0-9](?:[a-z0-9-]{0,62}[a-z0-9])?$/`.'
check "regex in inline code span is not a link" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md'
w README.md '```' '[x](missing.md)' '```'
check "dead link inside fenced block ignored" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md'
w README.md 'has `code span` here' 'and a real [dead](missing.md) link'
check "real dead link still caught alongside code spans" 1 "README.md:2 — dead-ref"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED workgraph install'
w README.md 'run `workgraph install` to start'
check "banned still sees inline code spans" 1 "banned"

# Invalid UTF-8 bytes are ordinary input to Markdown content scans.
new_repo
w .doc-contract 'LIVING README.md'
w README.md '# Links' $'see [x](miss\377ing.md)'
check "inline link keeps invalid UTF-8 target byte" 1 $'README.md:2 — dead-ref — link target \'miss\377ing.md\' not found'

new_repo
w .doc-contract 'LIVING README.md'
w hello 'real file at the truncated name'
w README.md '# Links' $'[r]: hello\377world.md'
check "reference definition keeps the entire target" 1 $'README.md:2 — dead-ref — link target \'hello\377world.md\' not found'

new_repo
w .doc-contract 'LIVING README.md'
w README.md $'example `raw\377 [x](missing.md)`'
check "code span containing invalid UTF-8 is stripped" 0 "doc-truth: OK"

new_repo
w .doc-contract 'LIVING README.md' 'BANNED ^name.end$'
w README.md '# Text' $'NAME\377END'
check "banned dot matches invalid UTF-8 byte with case folding" 1 "README.md:2 — banned"

new_repo
w .doc-contract 'BANNED old-name'
check "repo with no tracked markdown runs clean" 0 "0 markdown files"

new_repo
w .doc-contract "LIVING *.md"
w 'quo"te.md' '# Hi'
check "path with a quote is not mangled by git quoting" 0 "doc-truth: OK"

new_repo
w .doc-contract "LIVING *.md"
w "ünïcode.md" '# Hi'
check "non-ascii path is not mangled by git quoting" 0 "doc-truth: OK"

# ── Cycle 7 (#424): the bash 3.2 floor ─────────────────────────────
# The checker is vendored verbatim into other repos and has to run under the
# macOS system bash (3.2.57). These are static guards over its own source;
# full-line comments are stripped first so the file header may name the
# constructs it bans.

# Comment-only lines go first so the checker's header can name what it bans;
# backslash continuations are then joined, or `declare -r \` + `-A table`
# would hide a banned flag from a line-oriented grep.
checker_code() {
  grep -v '^[[:space:]]*#' "$CHECKER" | sed -e :a -e '/\\$/N; s/\\\n//; ta'
}

# guard <name> <grep -E pattern>  — fails if the pattern appears in the code
guard() {
  local name="$1" re="$2" hits
  hits="$(checker_code | grep -nE -- "$re")"
  if [[ -n "$hits" ]]; then
    # Numbers index checker_code's filtered output (comments dropped,
    # continuations joined), not lines of the file itself.
    echo "✖ $name — in the checker source (filtered line numbers):"
    echo "$hits" | sed 's/^/    /'
    failed=$((failed + 1))
  else
    echo "✓ $name"
    pass=$((pass + 1))
  fi
}

guard "no bash-4 builtins (mapfile/readarray/coproc)" \
  '(^|[^[:alnum:]_.-])(mapfile|readarray|coproc)([^[:alnum:]_.-]|$)'
# -A associative (4.0), -g global (4.2), -n nameref (4.3). On 3.2.57 each is
# an "invalid option" that still leaves the assignment standing, so the script
# would run on with the wrong semantics rather than stop.
guard "no bash-4 declare flags (-A, -g, -n)" \
  '(declare|local|typeset)([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*[Ang]'
# Single-character ${v^} and ${v,} are bash-4-only too and are `bad
# substitution` on 3.2.57, so the operators are matched one-or-twice.
guard 'no bash-4 case conversion (${v,} ${v,,} ${v^} ${v^^})' \
  '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?(,|\^)'
guard "no bash-4 redirections (|& and &>>)" \
  '\|&|&>>'
# Both ${a[-1]} and the bare a[-1]= assignment form; on 3.2.57 the latter is
# `bad array subscript`.
guard "no negative array subscripts" \
  '[A-Za-z_][A-Za-z0-9_]*\[[[:space:]]*-'
guard "no ;& or ;;& case fallthrough" \
  ';;?&'
# {fd}< and {fd}> allocate a descriptor (bash 4.1). The leading [^$] keeps a
# plain "${var}>out" redirection from matching.
guard "no {fd} descriptor redirections" \
  '(^|[^$])\{[A-Za-z_][A-Za-z0-9_]*\}[<>]'
guard 'no ${v@Q} parameter transformations' \
  '\$\{[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?@[A-Za-z]\}'
# `read -N` is an invalid option on 3.2.57; -r/-d/-a/-t/-u/-p/-s/-n are fine.
guard "no read -N" \
  '(^|[^[:alnum:]_.-])read([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*N'
# shopt names 3.2.57 rejects as "invalid shell option name".
guard "no bash-4 shopt options" \
  'shopt[[:space:]]+(-[a-z][[:space:]]+)*(globstar|lastpipe|dirspell|autocd|checkjobs|compat4[0-9]|globasciiranges|inherit_errexit|localvar_inherit|assoc_expand_once)'
# Under `set -u`, bash 3.2 calls ${arr[@]} unbound when arr is empty, so the
# checker iterates by index. Verified on a bash 3.2.57 build: ${!arr[@]}
# and ${#arr[@]} on an empty array are fine there; ${arr[@]} aborts the run.
guard 'no bare ${array[@]} value expansion (iterate by index)' \
  '\$\{[A-Za-z_][A-Za-z0-9_]*\[[@*]\]\}'

echo ""
# The shell suite owns these fixtures so the runner uses the same Bash selection once.
DOC_TRUTH_BASH3="$CHECKER_BASH" python3 -IB "$SCRIPT_DIR/doc-truth-input.py" || exit 1
echo "doc-truth tests: $pass passed, $failed failed"
[[ "$failed" -eq 0 ]] || exit 1

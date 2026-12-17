#!/usr/bin/env bash
# gh-bootstrap — apply standard auto-hygiene settings to GitHub repos
#
# Usage:
#   gh-bootstrap                        # apply to repo of cwd
#   gh-bootstrap owner/repo             # apply to one named repo
#   gh-bootstrap --all DIR              # apply to every git repo in DIR
#   gh-bootstrap --check                # report drift, no changes (cwd)
#   gh-bootstrap --check --all DIR      # report drift across all repos in DIR
#   gh-bootstrap --check owner/repo     # report drift for one named repo
#
# Settings applied (idempotent):
#   delete_branch_on_merge       = true  # auto-delete branch on PR merge
#   allow_auto_merge             = true  # `gh pr merge --auto` (requires GH Pro on private)
#   allow_update_branch          = true  # UI button to fast-forward PR branch
#   allow_squash_merge           = true  # squash is the only merge style
#   allow_merge_commit           = false
#   allow_rebase_merge           = false
#   squash_merge_commit_title    = PR_TITLE
#   squash_merge_commit_message  = PR_BODY
#
# Requires: gh (authenticated as a user with admin access on the repo).

set -euo pipefail

c_red=$'\033[31m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'
c_blue=$'\033[34m'; c_dim=$'\033[2m'; c_reset=$'\033[0m'
ok()    { echo "${c_green}✓${c_reset} $*"; }
warn()  { echo "${c_yellow}⚠${c_reset} $*"; }
fail()  { echo "${c_red}✗${c_reset} $*"; }
info()  { echo "${c_blue}ℹ${c_reset} $*"; }
dim()   { echo "${c_dim}$*${c_reset}"; }

# Desired state — single source of truth
declare -ra FIELDS=(
  delete_branch_on_merge
  allow_auto_merge
  allow_update_branch
  allow_squash_merge
  allow_merge_commit
  allow_rebase_merge
  squash_merge_commit_title
  squash_merge_commit_message
)
declare -rA DESIRED=(
  [delete_branch_on_merge]=true
  [allow_auto_merge]=true
  [allow_update_branch]=true
  [allow_squash_merge]=true
  [allow_merge_commit]=false
  [allow_rebase_merge]=false
  [squash_merge_commit_title]=PR_TITLE
  [squash_merge_commit_message]=PR_BODY
)

require_gh() {
  command -v gh >/dev/null 2>&1 || { fail "gh CLI not installed"; exit 2; }
  gh auth status >/dev/null 2>&1 || { fail "gh not authenticated — run 'gh auth login'"; exit 2; }
}

# Resolve owner/repo from a directory's origin remote, or echo input as-is
resolve_repo() {
  local arg="$1"
  if [[ "$arg" == */* && "$arg" != /* && "$arg" != ./* ]]; then
    echo "$arg"
    return 0
  fi
  local url
  url=$(git -C "$arg" remote get-url origin 2>/dev/null || true)
  [[ -z "$url" ]] && return 1
  # https://github.com/owner/repo.git  OR  git@github.com:owner/repo.git
  echo "$url" | sed -E 's|.*[:/]([^/:]+/[^/]+)\.git$|\1|; s|.*[:/]([^/:]+/[^/]+)$|\1|'
}

# Read current state — emit one "key=value" line per field
# Returns 0 on success, 99 on error (cannot read).
read_state() {
  local repo="$1"
  local jq_filter
  # Build ".field1, .field2, ..." for jq array literal
  jq_filter=$(printf '.%s, ' "${FIELDS[@]}" | sed 's/, $//')
  local raw
  if ! raw=$(gh api "repos/$repo" --jq "[$jq_filter] | @tsv" 2>/dev/null); then
    return 99
  fi
  awk -v fields="${FIELDS[*]}" -F'\t' '
    BEGIN { n = split(fields, F, " ") }
    { for (i=1; i<=n; i++) print F[i] "=" $i }
  ' <<< "$raw"
}

# Compute drift — print TSV "field<TAB>current<TAB>desired" per mismatch.
# Returns 0 if clean, drift-count if drifted, 99 if cannot read.
compute_drift() {
  local repo="$1"
  local state
  if ! state=$(read_state "$repo"); then
    return 99
  fi
  local drift=0
  while IFS='=' read -r k v; do
    [[ -z "$k" ]] && continue
    local want="${DESIRED[$k]}"
    if [[ "$v" != "$want" ]]; then
      printf '%s\t%s\t%s\n' "$k" "$v" "$want"
      drift=$((drift + 1))
    fi
  done <<< "$state"
  return $drift
}

apply_repo() {
  local repo="$1"
  echo "${c_blue}┌── $repo${c_reset}"

  # Build the gh api flags from desired state
  local args=()
  for f in "${FIELDS[@]}"; do
    args+=( -f "$f=${DESIRED[$f]}" )
  done

  # Use mktemp so the filename is unpredictable (avoids /tmp/foo.$$ symlink/race attacks).
  local err_file
  err_file=$(mktemp -t gh-bootstrap-err.XXXXXX)
  # Clean up the temp file on any function-level exit path (including early returns/errors).
  trap 'rm -f "$err_file"' RETURN
  if ! gh api -X PATCH "repos/$repo" "${args[@]}" --silent 2>"$err_file"; then
    fail "PATCH failed: $(head -1 "$err_file" 2>/dev/null)"
    rm -f "$err_file"
    trap - RETURN
    return 1
  fi
  rm -f "$err_file"
  trap - RETURN

  # Verify
  local out drift
  out=$(compute_drift "$repo") && drift=0 || drift=$?
  if [[ "$drift" == "0" ]]; then
    ok "all 8 settings applied"
  elif [[ "$drift" == "99" ]]; then
    fail "PATCH succeeded but cannot re-read settings"
    return 1
  else
    fail "drift remains after PATCH:"
    echo "$out" | awk -F'\t' '{printf "    %s: %s → %s\n", $1, $2, $3}'
    return 1
  fi
}

check_repo() {
  local repo="$1"
  local out drift
  out=$(compute_drift "$repo") && drift=0 || drift=$?
  if [[ "$drift" == "99" ]]; then
    fail "$repo — cannot read settings (no access or not a real repo?)"
    return 1
  fi
  # If all 8 fields drift with empty current values, user lacks admin access (e.g., a fork upstream)
  if [[ "$drift" == "8" ]] && ! echo "$out" | awk -F'\t' '{print $2}' | grep -q '[a-zA-Z]'; then
    info "$repo — skipped (no admin access, likely an upstream fork)"
    return 0
  fi
  if [[ "$drift" == "0" ]]; then
    ok "$repo — clean"
  else
    warn "$repo — $drift drift:"
    echo "$out" | awk -F'\t' '{printf "    %s: %s → %s\n", $1, $2, $3}'
  fi
}

# Machine reports are check-only. Keep the human CLI and its default apply
# path separate. The NUL fields are header/version/count, one state/name/
# drift-count triple per origin, then end/count/clean/drift/skipped/error.
check_records() {
  local field
  local -a settings=()
  for field in "${FIELDS[@]}"; do
    settings+=("$field=${DESIRED[$field]}")
  done
  exec python3 -IBS - "$1" "${settings[@]}" <<'PYTHON'
import json
import os
import re
import stat
import subprocess
import sys

root = os.fsencode(sys.argv[1])
settings = dict(arg.split("=", 1) for arg in sys.argv[2:])


def write(fd, data):
    try:
        if os.write(fd, data) == len(data):
            return
    except OSError:
        pass
    sys.exit(74)


def emit(*fields):
    write(1, b"".join(field + b"\0" for field in fields))


def fail(message, code=1):
    write(2, b"gh-bootstrap: " + message + b"\n")
    sys.exit(code)


# Match git-hygiene's routing exclusions before even checking GitHub auth.
overrides = {
    "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_OBJECT_DIRECTORY", "GIT_DIR", "GIT_WORK_TREE",
    "GIT_IMPLICIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_GRAFT_FILE", "GIT_INDEX_FILE",
    "GIT_REPLACE_REF_BASE", "GIT_PREFIX", "GIT_SHALLOW_FILE", "GIT_NAMESPACE",
    "GIT_ATTR_SOURCE", "GIT_CONFIG",
}
if overrides.intersection(os.environ) or any(k.startswith("GIT_CONFIG_") for k in os.environ):
    fail(b"Git routing or configuration overrides prevent settings discovery")

# Trace destinations can write outside the report directory.
for key in list(os.environ):
    if key.startswith("GIT_TRACE"):
        del os.environ[key]
os.environ.update(GIT_TRACE2="0", GIT_TRACE2_EVENT="0", GIT_TRACE2_PERF="0")

try:
    auth = subprocess.run(["gh", "auth", "status", "--hostname", "github.com"],
                          stdin=subprocess.DEVNULL, capture_output=True)
except OSError:
    fail(b"cannot run gh", 2)
if auth.returncode:
    fail(b"GitHub authentication unavailable", 2)


def github_id(url):
    # Full matches only. Do not guess from suffixes, decode escapes or
    # forward an untrusted URL as an API endpoint or diagnostic.
    match = re.fullmatch(
        rb"(?:https://github\.com/|ssh://git@github\.com(?::22)?/|git@github\.com:)"
        rb"([A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38})/([A-Za-z0-9_.-]+)", url)
    if not match:
        return None
    repo = match[2]
    if repo.endswith(b".git"):
        repo = repo[:-4]
    if not 1 <= len(repo) <= 100 or repo.endswith(b".") or repo.lower().endswith(b".git"):
        return None
    return match[1] + b"/" + repo


def origin(entry):
    git = ["git", "-C", entry.path, "--git-dir=.git"]

    def lookup(*args):
        return subprocess.run(git + list(args), capture_output=True,
                              env=dict(os.environ, LC_ALL="C"))

    def listed():
        listing = lookup("remote")
        listing.check_returncode()
        names = listing.stdout
        records = names.split(b"\n")
        if listing.stderr or records.pop() or b"\0" in names or b"" in records or records.count(b"origin") > 1:
            raise ValueError("invalid remote list")
        return b"origin" in records

    resolved = lookup("remote", "get-url", "origin")
    missing = resolved.returncode == 2 and not resolved.stdout and resolved.stderr in (
        b"", b"error: No such remote 'origin'\n")
    if missing:
        if not listed():
            return None
    elif (resolved.returncode or resolved.stderr or not resolved.stdout.endswith(b"\n")
          or b"\0" in resolved.stdout):
        raise ValueError("invalid origin lookup")

    # Require one configured checkout URL, including any global/system
    # alternatives in the ambiguity check. Reject insteadOf redirection.
    config = lookup("config", "--show-scope", "--null", "--get-all", "remote.origin.url")
    # A push-only or refspec-only origin can resolve to its name, even rewritten.
    if config.returncode == 1 and not config.stderr and not config.stdout and (missing or listed()):
        return entry.name, False
    config.check_returncode()
    if config.stderr or not config.stdout.endswith(b"\0"):
        raise ValueError("invalid origin config")
    fields = config.stdout[:-1].split(b"\0")
    scopes = set(fields[::2])
    if len(fields) % 2 or not scopes <= {b"local", b"worktree", b"global", b"system"}:
        raise ValueError("invalid origin scopes")
    # Git lists inherited remotes even when get-url only resolves checkout remotes.
    if scopes <= {b"global", b"system"}:
        return entry.name, False
    resolved.check_returncode()
    name = github_id(fields[1]) if len(fields) == 2 and fields[1] == resolved.stdout[:-1] else None
    return (name, True) if name else (entry.name, False)


def origins():
    # Same direct children (including directory links) as --all. An
    # unreadable directory must not look like an empty scan.
    if not os.access(root, os.R_OK | os.X_OK):
        raise ValueError("cannot read scan root")
    with os.scandir(root) as children:
        for entry in sorted(children, key=lambda item: item.name):
            if entry.name.startswith(b".") or not entry.is_dir():
                continue
            try:
                mode = os.lstat(os.path.join(entry.path, b".git")).st_mode
            except FileNotFoundError:
                continue
            if not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
                raise ValueError("unexpected Git storage")
            record = origin(entry)
            if record is not None:
                yield record


options = {
    "squash_merge_commit_title": ("PR_TITLE", "COMMIT_OR_PR_TITLE"),
    "squash_merge_commit_message": ("PR_BODY", "COMMIT_MESSAGES", "BLANK"),
}


def unique_object(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError("duplicate field")
    return obj


def invalid_constant(value):
    raise ValueError("non-JSON constant")


def check(name):
    # Inspect the original types before projection. Neither response bodies
    # nor parser errors belong in the log, even when gh returns an error.
    try:
        result = subprocess.run(["gh", "api", b"repos/" + name, "--hostname", "github.com"],
                                stdin=subprocess.DEVNULL, capture_output=True, check=True)
        repo = json.loads(result.stdout.decode("utf-8"), object_pairs_hook=unique_object,
                          parse_constant=invalid_constant)
    except (OSError, subprocess.CalledProcessError, ValueError, RecursionError):
        return b"error", 0
    identity = repo.get("full_name") if isinstance(repo, dict) else None
    if not isinstance(identity, str) or not identity.isascii() or identity.lower() != name.decode("ascii").lower():
        return b"error", 0
    if settings.keys().isdisjoint(repo):
        return b"skipped", 0

    count = 0
    for key, want in settings.items():
        value = repo.get(key)
        if key in options:
            if value not in options[key]:
                return b"error", 0
        else:
            if type(value) is not bool:
                return b"error", 0
            want = want == "true"
        count += value != want
    return (b"drift" if count else b"clean"), count


try:
    repos = list(origins())
except (OSError, ValueError, subprocess.SubprocessError):
    fail(b"cannot enumerate repository origins")
total = str(len(repos)).encode()
counts = dict.fromkeys((b"clean", b"drift", b"skipped", b"error"), 0)
emit(b"gh-bootstrap", b"1", total)
for name, supported in repos:
    state, count = check(name) if supported else (b"skipped", 0)
    counts[state] += 1
    emit(state, name, str(count).encode())
    write(2, f"{name!r}: {state.decode()} ({count} drift)\n".encode("ascii"))
emit(b"end", total, *(str(count).encode() for count in counts.values()))
sys.exit(int(bool(counts[b"error"])))
PYTHON
}

main() {
  local arg
  for arg in "$@"; do
    case "$arg" in
      --records|--records=*)
        if [ "$#" = 4 ] && [ "$1" = --check ] && [ "$2" = --all ] &&
           [ -n "$3" ] && [ "$3" != --records ] && [ "$4" = --records ]; then
          check_records "$3"
        fi
        echo 'Usage: gh-bootstrap --check --all DIR --records' >&2
        exit 2 ;;
    esac
  done
  require_gh

  local mode=apply
  local target=""
  local all_dir=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --check) mode=check; shift ;;
      --all)   all_dir="${2:?--all needs a directory}"; shift 2 ;;
      -h|--help) sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
      *)       target="$1"; shift ;;
    esac
  done

  # Build target list
  local -a repos=()
  if [[ -n "$all_dir" ]]; then
    for d in "$all_dir"/*/; do
      [[ -d "$d/.git" || -f "$d/.git" ]] || continue
      local r
      r=$(resolve_repo "$d") || continue
      [[ -n "$r" ]] && repos+=("$r")
    done
  elif [[ -n "$target" ]]; then
    local r
    r=$(resolve_repo "$target") || { fail "could not resolve $target"; exit 1; }
    repos+=("$r")
  else
    local r
    r=$(resolve_repo ".") || { fail "cwd is not a git repo with origin remote"; exit 1; }
    repos+=("$r")
  fi

  local count=${#repos[@]}
  local fn="$mode"_repo
  echo "${c_blue}━━━ gh-bootstrap $mode ━━━${c_reset}  ${c_dim}$count repo(s)${c_reset}"
  echo

  local failed=0
  for r in "${repos[@]}"; do
    if ! "$fn" "$r"; then
      failed=$((failed + 1))
    fi
  done

  echo
  if [[ "$failed" -eq 0 ]]; then
    echo "${c_green}━━━ all $count repo(s) succeeded ━━━${c_reset}"
  else
    echo "${c_red}━━━ $failed of $count repo(s) failed ━━━${c_reset}"
    exit 1
  fi
}

main "$@"

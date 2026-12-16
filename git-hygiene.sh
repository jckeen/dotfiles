#!/usr/bin/env bash
# git-hygiene — local branch observations only. See the branch-hygiene skill.
# Self-test: bash claude/scripts/tests/git-hygiene-prune.test.sh
set -euo pipefail

MODE=""
ROOT=""
DRY_RUN=false
GH_CHECK=false

# EX_IOERR distinguishes a failed report from an unavailable repository.
trap '' PIPE
message() { printf '%s\n' "$1" || exit 74; }

usage() {
  cat <<'EOF' || exit 74
Usage: git-hygiene [audit|clean|prune] [DIR] [--yes] [--dry-run] [--gh]
  audit       report local branch refs and observed object IDs (default)
  clean/prune deletion paused until exclusive access can be established
  --dry-run   report only, without predicting deletion
  --yes       accepted for compatibility, cannot authorize deletion
  --gh        prune only, no remote or GitHub queries
Live cleanup requests return 2. No tracking refs or recovery logs are updated.
Inventory includes hidden directories and skips symlinked directories.
Local observations require Python 3 and Git. Missing refs may be omitted by Git.
EOF
}

# Private timer invocation. Its directory is literal, even if it resembles
# an option. Only the final Python exit below acknowledges a completed scan.
invocation=manual
if [[ "${1:-}" == --scheduled-audit ]]; then
  [[ $# -eq 2 && -n "${2:-}" ]] || exit 1
  invocation=scheduled
  MODE=audit
  ROOT="$2"
  shift 2
fi

# Duplicate positionals are rejected rather than last-wins: a second mode token
# must not silently escalate audit→clean, and a second DIR must not silently
# replace the first. A dir literally named audit/clean stays reachable as ./audit.
while [[ $# -gt 0 ]]; do
  case "$1" in
    audit|clean|prune)
      [[ -n "$MODE" ]] && { message "error: mode already set to '$MODE': $1" >&2; usage >&2; exit 1; }
      MODE="$1" ;;
    --yes)       : ;;
    --dry-run)   DRY_RUN=true ;;
    --gh)        GH_CHECK=true ;;
    -h|--help)   usage; exit 0 ;;
    -*)          message "unknown flag: $1" >&2; usage >&2; exit 1 ;;
    *)
      [[ -n "$ROOT" ]] && { message "error: DIR already set to '$ROOT': $1" >&2; usage >&2; exit 1; }
      [[ -n "$1" ]] || { message "error: empty DIR" >&2; exit 1; }
      ROOT="$1" ;;
  esac
  shift
done

MODE="${MODE:-audit}"
if $GH_CHECK && [[ "$MODE" != "prune" ]]; then
  message "error: --gh only applies to prune" >&2; usage >&2; exit 1
fi

message "git-hygiene $MODE: deletion paused pending exclusive access."
if [[ "$MODE" != audit ]] && ! $DRY_RUN; then
  message 'Run audit for local observations. No branches were removed.' >&2
  exit 2
fi

# -C does not override inherited repository/index/object routing. Reject the
# same evidence overrides as worktree lifecycle before inspecting or changing
# any repository. Only variable names belong in diagnostics.
# --help exits above.
git_environment_overrides=""
for git_environment_name in "${!GIT_@}"; do
  case "$git_environment_name" in
    GIT_ALTERNATE_OBJECT_DIRECTORIES|GIT_OBJECT_DIRECTORY|GIT_DIR|GIT_WORK_TREE|\
    GIT_IMPLICIT_WORK_TREE|GIT_COMMON_DIR|GIT_GRAFT_FILE|GIT_INDEX_FILE|\
    GIT_REPLACE_REF_BASE|GIT_PREFIX|GIT_SHALLOW_FILE|GIT_NAMESPACE|GIT_ATTR_SOURCE|\
    GIT_CONFIG|GIT_CONFIG_*)
      git_environment_overrides+="${git_environment_overrides:+, }$git_environment_name" ;;
  esac
done
if [[ -n "$git_environment_overrides" ]]; then
  message "error: Git environment overrides prevent verifying selected repositories; unset: $git_environment_overrides" >&2
  exit 1
fi

ROOT="${ROOT:-$HOME/dev}"

# A ROOT that doesn't exist would silently scan zero repos (#196) — fail loudly.
[[ -d "$ROOT" ]] || { message "error: no such directory: $ROOT" >&2; usage >&2; exit 1; }

# Explicit gitdir prevents discovery of an enclosing repository. Do not
# read commit objects, resolve remotes, refresh the index or run status.
exec python3 -IBS - "$ROOT" "$invocation" <<'PYTHON' || exit 74
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys

scheduled = sys.argv[2] == "scheduled"
env = dict(PATH=os.environ["PATH"], LC_ALL="C", GIT_ALLOW_PROTOCOL="",
           GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull,
           GIT_OPTIONAL_LOCKS="0", GIT_NO_LAZY_FETCH="1",
           GIT_NO_REPLACE_OBJECTS="1", GIT_TERMINAL_PROMPT="0")


# Repository-local includes can use ~/ paths. Keep automatic global and
# system config disabled, including when HOME is available.
if "HOME" in os.environ:
    env["HOME"] = os.environ["HOME"]


def observe(repo):
    if not stat.S_ISDIR(repo.lstat().st_mode):
        return
    marker = repo / ".git"
    try:
        mode = marker.lstat().st_mode
    except FileNotFoundError:
        return
    if not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        raise ValueError("unexpected Git storage")
    try:
        result = subprocess.run(
            ["git", "-C", repo, "--git-dir=.git", "-c", "core.hooksPath=/dev/null",
             "for-each-ref", "--format=%(objectname)%09%(refname)", "refs/heads/"],
            env=env, stdin=subprocess.DEVNULL, capture_output=True,
            timeout=15,
        )
    except (OSError, subprocess.TimeoutExpired):
        if scheduled:
            deliver("Cannot launch or finish Git for branch inventory", fd=2)
            sys.exit(1)
        raise
    if scheduled and result.returncode < 0:
        deliver("Git terminated during branch inventory", fd=2)
        sys.exit(1)
    result.check_returncode()
    if result.stderr or (result.stdout and not result.stdout.endswith(b"\n")):
        raise ValueError("incomplete branch listing")
    lines = result.stdout.split(b"\n")[:-1]
    if any(not re.fullmatch(rb"(?:[0-9a-f]{40}|[0-9a-f]{64})\trefs/heads/[^\x00-\x20]+", line)
           for line in lines):
        raise ValueError("unexpected branch record")
    return lines


def deliver(text, fd=1):
    # Write each ASCII record directly. Buffered output could defer a
    # broken pipe or full disk until after the remaining repositories.
    data = (text + "\n").encode("ascii")
    try:
        if os.write(fd, data) == len(data):
            return
    except OSError:
        pass
    if fd == 1:
        try:
            os.write(2, b"Cannot write inventory output\n")
        except OSError:
            pass
    sys.exit(74)


# Empty scans cannot rely on observe() to discover a missing dependency.
if scheduled and not os.path.isfile(shutil.which("git") or ""):
    deliver("Git executable unavailable for branch inventory", fd=2)
    sys.exit(1)

failed = False
try:
    if not os.access(sys.argv[1], os.R_OK | os.X_OK):
        raise PermissionError
    entries = sorted(Path(sys.argv[1]).iterdir())
except OSError:
    deliver("Cannot list scan directory", fd=2)
    sys.exit(1)
for entry in entries:
    try:
        lines = observe(entry)
    except (OSError, ValueError, subprocess.SubprocessError):
        failed = True
        deliver(f"{ascii(entry.name)}: local inventory unavailable", fd=2)
        continue
    if lines is None:
        continue
    deliver(f"{ascii(entry.name)}: observed local refs (possibly incomplete)")
    for line in lines:
        oid, name = line.split(b"\t")
        deliver(f"  {oid.decode('ascii')} {ascii(os.fsdecode(name))}")
# Public statuses stay 0/1. The timer reserves 40/41 so a startup error
# or early interpreter exit cannot be confused with either scan result.
sys.exit((40 if scheduled else 0) + int(failed))
PYTHON

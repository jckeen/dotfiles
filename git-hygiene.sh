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
diagnose() { printf '%s\n' "$1" >&2 || exit 74; }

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

# The scheduled directory is literal, even if it resembles an option.
invocation=manual
if [[ "${1:-}" == --scheduled-audit ]]; then
  [[ $# -eq 2 && -n "${2:-}" ]] || exit 1
  invocation=scheduled
  MODE=audit
  ROOT="$2"
  shift 2
fi

# Reject duplicate modes and roots. Use ./audit for a directory named audit.
while [[ $# -gt 0 ]]; do
  case "$1" in
    audit|clean|prune)
      [[ -n "$MODE" ]] && { diagnose "error: mode already set to '$MODE': $1"; usage >&2; exit 1; }
      MODE="$1" ;;
    --yes)       : ;;
    --dry-run)   DRY_RUN=true ;;
    --gh)        GH_CHECK=true ;;
    -h|--help)   usage; exit 0 ;;
    -*)          diagnose "unknown flag: $1"; usage >&2; exit 1 ;;
    *)
      [[ -n "$ROOT" ]] && { diagnose "error: DIR already set to '$ROOT': $1"; usage >&2; exit 1; }
      [[ -n "$1" ]] || { diagnose "error: empty DIR"; exit 1; }
      ROOT="$1" ;;
  esac
  shift
done

MODE="${MODE:-audit}"
if $GH_CHECK && [[ "$MODE" != "prune" ]]; then
  diagnose "error: --gh only applies to prune"; usage >&2; exit 1
fi

printf 'git-hygiene %s: deletion paused pending exclusive access.\n' "$MODE" || exit 74
if [[ "$MODE" != audit ]] && ! $DRY_RUN; then
  diagnose 'Run audit for local observations. No branches were removed.'
  exit 2
fi

# -C cannot override inherited repository routing. Never print the values.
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
  diagnose "error: Git environment overrides prevent verifying selected repositories; unset: $git_environment_overrides"
  exit 1
fi

[[ -n "$ROOT" || -n "${HOME:-}" ]] || { diagnose "error: HOME required without DIR"; exit 1; }
ROOT="${ROOT:-$HOME/dev}"

[[ -d "$ROOT" ]] || { diagnose "error: no such directory: $ROOT"; usage >&2; exit 1; }

inventory_status=0
# Keep the parent to diagnose launch errors even if exec would exit Bash.
python3 -IBS - "$ROOT" "$invocation" <<'PYTHON' || inventory_status=$?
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
    # Trusted launchers preserve Git exits (including 128), signals and timeout codes.
    code = result.returncode
    if scheduled and (code < 0 or code in (74, 120) or (code >= 124 and code != 128)):
        deliver("Git did not complete branch inventory", fd=2)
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
# Only the scheduled timer consumes the 40/41 acknowledgement.
sys.exit((40 if scheduled else 0) + int(failed))
PYTHON
case "$inventory_status" in 1|126|127) diagnose "Branch inventory failed" ;; esac
exit "$inventory_status"

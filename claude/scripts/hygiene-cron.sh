#!/usr/bin/env bash
# hygiene-cron — daily systemd-fired wrapper that:
#   1. Runs `gh-bootstrap --check --all ~/dev`, writes JSON status for hooks
#   2. Reports observed branch tips locally. Deletion is paused.
#   3. Runs `worktree-lifecycle.py expire` in REPORT MODE ONLY over the
#      retired-worktree archive, after the audit, and
#      writes retired-worktrees.json for `hygiene-status.sh`. The timer never
#      passes --apply: removing a retired checkout needs the operator's cleanup
#      authorization. The report asserts --trust-process-manager so its
#      expirable count matches the operator's run; report mode deletes nothing.
#      --apply removes checkouts and registrations only; the recovery files
#      (bundle, metadata tar, recovery.json) stay. The operator runs:
#        python3 ~/dev/dotfiles/claude/scripts/worktree-lifecycle.py expire \
#          --root ~/dev --archive-dir ~/.local/state/hygiene/worktree-archive \
#          --older-than 30d --trust-process-manager --apply
#
# Triggered by git-hygiene.timer. Logs to ~/.local/state/hygiene/cron.log;
# historical last-prune.tsv and deletions.tsv remain available for recovery.
# HYGIENE_DELETE and HYGIENE_GH_CHECK cannot re-enable deletion.
#
# Env:
#   HYGIENE_DEV_DIR       root scanned (default: ~/dev)
#   HYGIENE_EXPIRE_WINDOW retired-worktree report window (default: 30d)
#   HYGIENE_SCRIPT_DIR    where gh-bootstrap.sh / git-hygiene.sh live
#                         (default: $HYGIENE_DEV_DIR/dotfiles; tests point it at
#                         a stub directory)
set -uo pipefail

DEV_DIR="${HYGIENE_DEV_DIR:-$HOME/dev}"
# State file is XDG-neutral (not under ~/.claude/) so Codex/Claude/CLI all share one source
STATE_FILE="$HOME/.local/state/hygiene/status.json"
LOG_DIR="$HOME/.local/state/hygiene"
LOG_FILE="$LOG_DIR/cron.log"
SCRIPT_DIR="${HYGIENE_SCRIPT_DIR:-$DEV_DIR/dotfiles}"

mkdir -p "$LOG_DIR" || exit 74

now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Do not start a scan on inherited descriptors or after a failed log write.
exec >>"$LOG_FILE" 2>&1 || exit 74
log() { printf '%s\n' "$@" || exit 74; }
log "" "═══ hygiene-cron $(now_iso) ═══"

# Layer A — check-only even with an older producer. Machine records stay
# in a byte pipe. The shell receives only the publication acknowledgement.
log "── gh-bootstrap --check --all $DEV_DIR --records ──"
drift_status=0
if ! written="$(python3 -IBS - "$STATE_FILE" "$DEV_DIR" "$SCRIPT_DIR/gh-bootstrap.sh" <<'PYTHON'
from datetime import datetime, timezone
import json
import os
import subprocess
import sys


def decode(data):
    fields = data.split(b"\0")
    size, remainder = divmod(len(fields) - 10, 3)
    total = str(size).encode()
    if size < 0 or remainder or fields[:3] != [b"gh-bootstrap", b"1", total]:
        raise ValueError("invalid report header or length")
    groups = {state: [] for state in (b"clean", b"drift", b"skipped", b"error")}
    for index in range(3, 3 + 3 * size, 3):
        state, name, count = fields[index:index + 3]
        if state not in groups or not name:
            raise ValueError("invalid repository record")
        if state == b"drift":
            if len(count) != 1 or not b"1" <= count <= b"8":
                raise ValueError("invalid drift count")
        elif count != b"0":
            raise ValueError("unexpected drift count")
        groups[state].append(name.decode("utf-8", "replace"))
    counts = [str(len(group)).encode() for group in groups.values()]
    if fields[-7:] != [b"end", total, *counts, b""] or groups[b"error"]:
        raise ValueError("inconsistent or failed report")
    return groups[b"drift"], groups[b"skipped"]


path, root, producer = sys.argv[1:]
try:
    result = subprocess.run([producer, "--check", "--all", root, "--records"],
                            stdin=subprocess.DEVNULL, capture_output=True)
except OSError:
    print("unavailable")
    sys.exit(0)
if result.stderr and os.write(2, result.stderr) != len(result.stderr):
    sys.exit(74)
if result.returncode in (74, 120):  # EX_IOERR or Python stream flush failure
    sys.exit(74)
try:
    result.check_returncode()
    repos, skipped = decode(result.stdout)
except (ValueError, subprocess.CalledProcessError):
    print("unavailable")
    sys.exit(0)

# These are display names. Decode only after verifying the complete report.
checked_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
report = dict(checked_at=checked_at, dev_dir=os.fsencode(root).decode("utf-8", "replace"),
              drift_count=len(repos), drifted_repos=repos,
              skipped_count=len(skipped), skipped_repos=skipped)
data = (json.dumps(report) + "\n").encode("ascii")
with open(path, "wb", buffering=0) as dest:
    if dest.write(data) != len(data):
        sys.exit("Incomplete status write")
print("written")
PYTHON
)"; then
  log "cannot write hygiene status"
  exit 74
fi
case "$written" in
  written) log "wrote $STATE_FILE" ;;
  unavailable)
    log "repository settings check failed; status not updated"
    drift_status=1 ;;
  *) log "cannot verify hygiene status"; exit 74 ;;
esac

# Keep helper failure separate from failure to publish a completed report.
# Open the temporary name exclusively. A leftover file needs inspection.
worktree_helper="$SCRIPT_DIR/claude/scripts/worktree-lifecycle.py"
publish_report() {
  local name=$1 result
  shift
  if ! result="$(python3 -IBS - "$LOG_DIR" "$name" "$worktree_helper" "$@" <<'PYTHON'
import json
import os
import stat
import subprocess
import sys

directory, name, helper, *args = sys.argv[1:]
child = subprocess.run([sys.executable, helper, *args], stdin=subprocess.DEVNULL,
                       capture_output=True)
if child.stderr and os.write(2, child.stderr) != len(child.stderr):
    sys.exit(74)
if child.returncode in (74, 120):
    sys.exit(74)
if child.returncode:
    print("unavailable")
    sys.exit(0)

def reject_constant(value):
    raise ValueError("invalid JSON number in worktree report")

json.loads(child.stdout.decode("utf-8"), parse_constant=reject_constant)

parent = os.open(directory, os.O_RDONLY | os.O_DIRECTORY)
try:
    mode = os.stat(name, dir_fd=parent, follow_symlinks=False).st_mode
except FileNotFoundError:
    pass
else:
    if not stat.S_ISREG(mode):
        sys.exit("Unexpected report destination")
tmp = name + ".tmp"
fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600, dir_fd=parent)
with os.fdopen(fd, "wb", buffering=0) as stream:
    if stream.write(child.stdout) != len(child.stdout):
        sys.exit("Incomplete worktree report")
    os.fsync(fd)
    opened = os.fstat(fd)
if not os.path.samestat(opened, os.stat(tmp, dir_fd=parent, follow_symlinks=False)):
    sys.exit("Worktree report temporary file changed")
os.replace(tmp, name, src_dir_fd=parent, dst_dir_fd=parent)
print("written")
PYTHON
)"; then
    log "cannot publish $LOG_DIR/$name; inspect the output directory"
    exit 74
  fi
  case "$result" in
    written) log "wrote $LOG_DIR/$name" ;;
    unavailable) log "worktree $1 unavailable; previous snapshot retained" ;;
    *) log "cannot verify $LOG_DIR/$name"; exit 74 ;;
  esac
}

if [[ -f "$worktree_helper" ]]; then
  publish_report worktrees.json inventory --root "$DEV_DIR"
fi

# Layer B — continue independent reporting even if one repository fails.
inventory_status=0
log "── git-hygiene audit (deletion paused) ──"
"$SCRIPT_DIR/git-hygiene.sh" audit "$DEV_DIR" || {
  inventory_status=$?
  # Only repository failures permit further reports on this log.
  [[ "$inventory_status" == 1 ]] || exit "$inventory_status"
  log "branch inventory failed (exit $inventory_status)"
}

# Layer C — retired-worktree expiry REPORT (never --apply; see header)
if [[ -f "$worktree_helper" ]]; then
  archive_dir="$LOG_DIR/worktree-archive"
  window="${HYGIENE_EXPIRE_WINDOW:-30d}"
  log "── worktree-lifecycle expire --older-than $window (report only) ──"
  publish_report retired-worktrees.json expire --root "$DEV_DIR" --archive-dir "$archive_dir" \
      --older-than "$window" --trust-process-manager
fi

log "═══ hygiene-cron done ═══"
exit "$((inventory_status || drift_status))"

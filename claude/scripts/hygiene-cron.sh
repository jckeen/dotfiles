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

# Layer A — daily drift check
log "── gh-bootstrap --check --all $DEV_DIR ──"
check_output=$("$SCRIPT_DIR/gh-bootstrap.sh" --check --all "$DEV_DIR" 2>&1 || true)
log "$check_output"

# Parse output for drifted repos (lines containing "drift:")
mapfile -t drifted < <(printf '%s\n' "$check_output" | sed -E 's/\x1B\[[0-9;]*[A-Za-z]//g' | grep -E ' — [0-9]+ drift:' | awk -F' — ' '{print $1}' | sed 's/^[^A-Za-z0-9]*//')
drift_count=${#drifted[@]}

# These fields are display text. Replace undecodable filesystem bytes
# before JSON encoding, and serialize before touching the previous report.
if ! written="$(python3 -IBS - "$STATE_FILE" "$DEV_DIR" "${drifted[@]}" <<'PYTHON'
from datetime import datetime, timezone
import json
import os
import sys

def display(text):
    return os.fsencode(text).decode("utf-8", "replace")

path, root, *repos = sys.argv[1:]
checked_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
report = dict(checked_at=checked_at, dev_dir=display(root), drift_count=len(repos),
              drifted_repos=[display(name) for name in repos])
data = (json.dumps(report) + "\n").encode("ascii")
with open(path, "wb", buffering=0) as dest:
    if dest.write(data) != len(data):
        sys.exit("Incomplete status write")
print("written")
PYTHON
)" || [[ "$written" != written ]]; then
  log "cannot write hygiene status"
  exit 74
fi
log "wrote $STATE_FILE (drift_count=$drift_count)"

# Worktree disposition is separate from GitHub settings drift. Inventory is
# read-only: the timer never releases or removes another session's worktree.
worktree_helper="$SCRIPT_DIR/claude/scripts/worktree-lifecycle.py"
if [[ -f "$worktree_helper" ]] && command -v python3 >/dev/null 2>&1; then
  if python3 "$worktree_helper" inventory --root "$DEV_DIR" > "$LOG_DIR/worktrees.json.tmp"; then
    mv "$LOG_DIR/worktrees.json.tmp" "$LOG_DIR/worktrees.json"
    log "wrote $LOG_DIR/worktrees.json (worktree disposition inventory)"
  else
    rm -f "$LOG_DIR/worktrees.json.tmp"
    log "worktree inventory unavailable; previous snapshot retained"
  fi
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
if [[ -f "$worktree_helper" ]] && command -v python3 >/dev/null 2>&1; then
  archive_dir="$LOG_DIR/worktree-archive"
  window="${HYGIENE_EXPIRE_WINDOW:-30d}"
  log "── worktree-lifecycle expire --older-than $window (report only) ──"
  if python3 "$worktree_helper" expire --root "$DEV_DIR" --archive-dir "$archive_dir" \
      --older-than "$window" --trust-process-manager > "$LOG_DIR/retired-worktrees.json.tmp"; then
    mv "$LOG_DIR/retired-worktrees.json.tmp" "$LOG_DIR/retired-worktrees.json"
    log "wrote $LOG_DIR/retired-worktrees.json (report only; nothing deleted)"
  else
    rm -f "$LOG_DIR/retired-worktrees.json.tmp"
    log "retired-worktree report unavailable; previous snapshot retained"
  fi
fi

log "═══ hygiene-cron done ═══"
exit "$inventory_status"

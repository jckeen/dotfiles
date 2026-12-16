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
[[ -n "${HOME:-}" ]] || exit 74

DEV_DIR="${HYGIENE_DEV_DIR:-$HOME/dev}"
# State file is XDG-neutral (not under ~/.claude/) so Codex/Claude/CLI all share one source
STATE_FILE="$HOME/.local/state/hygiene/status.json"
LOG_DIR="$HOME/.local/state/hygiene"
LOG_FILE="$LOG_DIR/cron.log"
SCRIPT_DIR="${HYGIENE_SCRIPT_DIR:-$DEV_DIR/dotfiles}"

# Never append Git diagnostics to a recovery ledger from a child process.
for trace in "${!GIT_TRACE@}"; do unset "$trace" || exit 74; done
# Unsetting alone restores trace2 targets from the user Git configuration.
export GIT_TRACE2=0 GIT_TRACE2_EVENT=0 GIT_TRACE2_PERF=0
umask 077
# Resolve the launcher itself. The suffix protects trailing newlines in its directory.
here="$(python3 -IBS -c '
import os, pathlib, sys
sys.stdout.buffer.write(os.fsencode(pathlib.Path(sys.argv[1]).resolve(strict=True).parent) + b"/.")
' "${BASH_SOURCE[0]}")" || exit 74
[[ "$here" == /*/. ]] || exit 74
reports="$here/hygiene_reports.py"
mkdir -p "$LOG_DIR" || exit 74

now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# The state directory is private and stable during a run. Refuse reverse
# aliases too, including a ledger symlink whose target does not yet exist.
for ledger in "$LOG_DIR/last-prune.tsv" "$LOG_DIR/deletions.tsv"; do
  [[ ! -L "$ledger" ]] || exit 74
done
[[ ! -L "$LOG_FILE" && ( ! -e "$LOG_FILE" || -f "$LOG_FILE" ) ]] || exit 74
exec 9>>"$LOG_FILE" || exit 74
if ! ready="$(python3 -IBS - "$LOG_FILE" <<'PYTHON'
import os
import stat
import sys

log = os.fstat(9)
if (stat.S_ISREG(log.st_mode) and log.st_nlink == 1 and log.st_uid == os.geteuid()
        and os.path.samestat(log, os.lstat(sys.argv[1]))):
    print("ready")
PYTHON
)" || [[ "$ready" != ready ]]; then
  exit 74
fi
exec >&9 2>&1 9>&- || exit 74
log() { printf '%s\n' "$@" || exit 74; }
log "" "═══ hygiene-cron $(now_iso) ═══"

[[ -d "$DEV_DIR" && -r "$DEV_DIR" && -x "$DEV_DIR" ]] || { log "scan root unavailable"; exit 74; }

# Layer A — check-only even with an older producer. Machine records stay
# in a byte pipe. The shell receives only the publication acknowledgement.
log "── gh-bootstrap --check --all $DEV_DIR --records ──"
drift_status=0
if ! written="$(python3 -IBS "$reports" "$STATE_FILE" "$DEV_DIR" "$SCRIPT_DIR/gh-bootstrap.sh")"; then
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

# Inventory and expiry must never obtain missing objects from a promisor.
# Disable transports too for Git releases without GIT_NO_LAZY_FETCH.
export GIT_ALLOW_PROTOCOL='' GIT_NO_LAZY_FETCH=1

# Keep helper failure separate from failure to publish a completed report.
# Open the temporary name exclusively. A leftover file needs inspection.
worktree_helper="$SCRIPT_DIR/claude/scripts/worktree-lifecycle.py"
publish_report() {
  local name=$1 result
  shift
  if ! result="$(python3 -IBS "$reports" "$LOG_DIR" "$name" "$worktree_helper" "$@")"; then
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
else
  log "worktree inventory unavailable; helper missing; previous snapshot retained"
fi

# Layer B — continue independent reporting even if one repository fails.
log "── git-hygiene audit (deletion paused) ──"
audit_status=0
python3 -IBS "$here/hygiene_supervisor.py" "$SCRIPT_DIR/git-hygiene.sh" --scheduled-audit "$DEV_DIR" || audit_status=$?
# Only a completed scan acknowledges success (40) or repository errors (41).
# Ordinary exits, including those of an older installation, cannot authorize expiry.
case "$audit_status" in
  40) inventory_status=0 ;;
  41) inventory_status=1; log "branch inventory failed (exit 1)" ;;
  74|120) exit "$audit_status" ;;
  *)
    log "branch inventory incomplete (exit $audit_status); stopping before expiry"
    [[ "$audit_status" != 0 && "$audit_status" != 1 ]] || exit 74
    exit "$audit_status" ;;
esac

# Layer C — retired-worktree expiry REPORT (never --apply; see header)
if [[ -f "$worktree_helper" ]]; then
  archive_dir="$LOG_DIR/worktree-archive"
  window="${HYGIENE_EXPIRE_WINDOW:-30d}"
  log "── worktree-lifecycle expire --older-than $window (report only) ──"
  publish_report retired-worktrees.json expire --root "$DEV_DIR" --archive-dir "$archive_dir" \
      --older-than "$window" --trust-process-manager
else
  log "worktree expire unavailable; helper missing; previous snapshot retained"
fi

log "═══ hygiene-cron done ═══"
exit "$((inventory_status || drift_status))"

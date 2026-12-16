#!/usr/bin/env bash
# hygiene-status — read cached branch-hygiene state and emit it in one of
# three formats. Used by Claude SessionStart hook, the cc/cx shell wrappers,
# and on-demand from the CLI. Reads only — never calls the network.
#
# Usage:
#   hygiene-status               # (default) human plain text, silent if clean+fresh
#   hygiene-status --reminder    # wrap in <system-reminder> for Claude hooks
#   hygiene-status --cli         # color CLI output for cc/cx, silent if clean+fresh
#   hygiene-status --json        # raw cached JSON (always emits)
#   hygiene-status --status      # short repository-settings status (always emits)
#   hygiene-status --worktrees   # separate cached worktree disposition JSON
#
# State file: $HOME/.local/state/hygiene/status.json
#   (written by claude/scripts/hygiene-cron.sh, fired by git-hygiene.timer)
# Retired-worktree summary: $HOME/.local/state/hygiene/retired-worktrees.json
#   (the timer's report-mode `worktree-lifecycle.py expire` run), read even without status.json. --status always
#   adds `retired worktrees: N (oldest Xd, M expirable)` (`oldest unknown` when
#   no entry has a readable age); the other modes add it only while M > 0. The timer never deletes them: expiry is the operator's
#   `--apply` run (claude/scripts/README.md, Worktree lifecycle).

set -uo pipefail

STATE_FILE="$HOME/.local/state/hygiene/status.json"
RETIRED_FILE="$HOME/.local/state/hygiene/retired-worktrees.json"
STALE_HOURS=48
MODE="${1:-text}"

# Map flag aliases to mode names
case "$MODE" in
  --reminder|reminder) MODE=reminder ;;
  --cli|cli)           MODE=cli ;;
  --json|json)         MODE=json ;;
  --status|status)     MODE=status ;;
  --worktrees|worktrees)
    if [[ -f "$HOME/.local/state/hygiene/worktrees.json" ]]; then
      cat "$HOME/.local/state/hygiene/worktrees.json"
    else
      echo '{"error":"worktree inventory not found"}'
    fi
    exit 0 ;;
  --text|text|"")      MODE=text ;;
  -h|--help)
    sed -n '2,/^$/p' "$0" | sed 's/^# \{0,1\}//'
    exit 0 ;;
  *)
    echo "hygiene-status: unknown mode '$MODE'" >&2
    exit 2 ;;
esac

# Retired-worktree summary; absent or malformed means no line at all. Read
# before the settings state: the timer writes it separately, so it stands on
# its own when status.json is missing.
retired_line=""
expirable=0
if [[ -f "$RETIRED_FILE" ]] && command -v jq >/dev/null 2>&1; then
  retired=$(jq -r '.retired // empty' "$RETIRED_FILE" 2>/dev/null || true)
  oldest=$(jq -r '.oldest_days // empty' "$RETIRED_FILE" 2>/dev/null || true)
  expirable=$(jq -r '.expirable // 0' "$RETIRED_FILE" 2>/dev/null || echo 0)
  [[ "$expirable" =~ ^[0-9]+$ ]] || expirable=0
  if [[ "$retired" =~ ^[0-9]+$ ]]; then
    if [[ "$retired" -eq 0 ]]; then
      retired_line="retired worktrees: 0"
    elif [[ "$oldest" =~ ^-?[0-9]+$ ]]; then
      retired_line="retired worktrees: $retired (oldest ${oldest}d, $expirable expirable)"
    else
      # expire reports a null age when every entry is an orphan registration
      # or an unreadable recovery record; those still need inspection.
      retired_line="retired worktrees: $retired (oldest unknown, $expirable expirable)"
    fi
  fi
fi
[[ -n "$retired_line" ]] || expirable=0

# State file missing — silent except in modes that always emit, or while a
# retired worktree is expirable
skipped_count=0
if [[ ! -f "$STATE_FILE" ]]; then
  case "$MODE" in
    json)   echo '{"error":"state file not found"}'; exit 0 ;;
    status)
      echo "no-data"
      [[ -n "$retired_line" ]] && echo "$retired_line"
      exit 0 ;;
  esac
  [[ "$expirable" -gt 0 ]] || exit 0
  drift_count=0
  checked_at=""
  drifted_repos=()
else
  command -v jq >/dev/null 2>&1 || exit 0
  if [[ "$MODE" == status ]]; then
    # Read both counts and the timestamp from one complete cache snapshot.
    # Older snapshots have neither skipped field.
    if ! summary=$(jq -ers '
      def names: type == "array" and all(.[]; type == "string" and length > 0);
      select(length == 1) | .[0] |
      select((.drifted_repos | names) and .drift_count == (.drifted_repos | length)) |
      select((has("skipped_count") or has("skipped_repos") | not) or
             ((.skipped_repos | names) and .skipped_count == (.skipped_repos | length))) |
      select((.checked_at | fromdateiso8601 | todateiso8601) == .checked_at) |
      [.drift_count, (.skipped_count // 0), .checked_at] | @tsv
    ' "$STATE_FILE" 2>/dev/null); then
      echo "settings unavailable"
      [[ -n "$retired_line" ]] && echo "$retired_line"
      exit 0
    fi
    IFS=$'\t' read -r drift_count skipped_count checked_at <<< "$summary"
  else
    drift_count=$(jq -r '.drift_count // 0' "$STATE_FILE" 2>/dev/null || echo 0)
    checked_at=$(jq -r '.checked_at // empty' "$STATE_FILE" 2>/dev/null || echo "")
    mapfile -t drifted_repos < <(jq -r '.drifted_repos[]?' "$STATE_FILE" 2>/dev/null)
  fi
fi

# Compute staleness
stale_hours=0
if [[ -n "$checked_at" ]]; then
  checked_epoch=$(date -d "$checked_at" +%s 2>/dev/null || echo 0)
  now_epoch=$(date +%s)
  if [[ "$checked_epoch" -gt 0 ]]; then
    stale_hours=$(( (now_epoch - checked_epoch) / 3600 ))
  fi
fi

is_stale=0
[[ "$stale_hours" -ge "$STALE_HOURS" ]] && is_stale=1

is_drifted=0
[[ "$drift_count" -gt 0 ]] && is_drifted=1


# JSON / status modes always emit, regardless of cleanliness
case "$MODE" in
  json)
    cat "$STATE_FILE"
    exit 0 ;;
  status)
    if [[ "$is_drifted" -eq 1 ]]; then
      echo "drifted: $drift_count"
    elif [[ "$is_stale" -eq 1 ]]; then
      echo "stale: ${stale_hours}h"
    elif [[ "$skipped_count" == 0 ]]; then
      echo "settings clean (checked ${stale_hours}h ago)"
    fi
    [[ "$skipped_count" == 0 ]] || echo "skipped: $skipped_count"
    [[ -n "$retired_line" ]] && echo "$retired_line"
    exit 0 ;;
esac

# Quiet path for text/reminder/cli — silent when clean, fresh and nothing expirable
if [[ "$is_drifted" -eq 0 && "$is_stale" -eq 0 && "$expirable" -eq 0 ]]; then
  exit 0
fi

# Compose body lines
body=()
if [[ "$is_drifted" -eq 1 ]]; then
  repos_csv=$(printf '%s, ' "${drifted_repos[@]}" | sed 's/, $//')
  body+=("$drift_count repo(s) drifted from canonical auto-hygiene settings: $repos_csv")
  body+=("Run: gh-bootstrap.sh --all ~/dev")
fi
if [[ "$is_stale" -eq 1 ]]; then
  body+=("Hygiene check is stale (${stale_hours}h old, threshold ${STALE_HOURS}h). Daily timer may be down — check: systemctl --user status git-hygiene.timer")
fi
if [[ "$expirable" -gt 0 ]]; then
  body+=("$retired_line")
  body+=("Expiry deletes only on the operator's authorization; the command is in claude/scripts/README.md (Worktree lifecycle)")
fi

case "$MODE" in
  reminder)
    echo "<system-reminder>"
    echo "## Branch hygiene status"
    echo
    for line in "${body[@]}"; do echo "$line"; done
    echo "</system-reminder>"
    ;;
  cli)
    # Color codes
    yellow=$'\033[33m'; reset=$'\033[0m'
    echo "${yellow}⚠ Branch hygiene${reset}"
    for line in "${body[@]}"; do
      echo "  $line"
    done
    ;;
  text)
    echo "Branch hygiene status:"
    for line in "${body[@]}"; do echo "  $line"; done
    ;;
esac

exit 0

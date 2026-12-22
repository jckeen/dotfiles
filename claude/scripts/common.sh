#!/usr/bin/env bash
# common.sh — shared defaults and argument parsing for review-and-push.sh
# Source this from other scripts: source "$(dirname "$0")/common.sh"

set -euo pipefail

# ─── Defaults ──────────────────────────────────────────────────

MAX_TURNS="${MAX_TURNS:-15}"
LOG_DIR="${LOG_DIR:-$HOME/.claude/logs}"

# ─── Helpers ───────────────────────────────────────────────────

log_file() {
  local name="$1"
  local repo_name
  repo_name=$(basename "$REPO_DIR")
  local timestamp
  timestamp=$(date +%Y-%m-%d_%H%M)
  mkdir -p "$LOG_DIR"
  echo "$LOG_DIR/${name}_${repo_name}_${timestamp}.log"
}

# ─── Argument Parsing ─────────────────────────────────────────

parse_args() {
  REPO_DIR=""
  FULL_AUTO=false

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --full-auto)
        # shellcheck disable=SC2034  # still parsed so --full-auto is accepted
        FULL_AUTO=true
        shift
        ;;
      --max-turns)
        MAX_TURNS="$2"
        shift 2
        ;;
      --log-dir)
        LOG_DIR="$2"
        shift 2
        ;;
      *)
        REPO_DIR="$1"
        shift
        ;;
    esac
  done

  if [[ -z "$REPO_DIR" ]]; then
    echo "Usage: $(basename "$0") <repo-path> [--full-auto] [--max-turns N]"
    exit 1
  fi

  # Preserve path bytes while resolving the absolute directory.
  REPO_DIR=$(cd -- "$REPO_DIR" && pwd && printf .) || return
  REPO_DIR=${REPO_DIR%$'\n.'}
}

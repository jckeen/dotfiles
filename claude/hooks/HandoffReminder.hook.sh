#!/usr/bin/env bash
# HandoffReminder.hook.sh — surface a recent handoff note at session start.
#
# /handoff (Claude) and the Codex handoff skill both write notes to
# ~/.claude/handoffs/YYYY-MM-DD-<project>-handoff.md, but nothing surfaced
# them — resuming relied on the user remembering the note exists. A
# SessionStart hook's stdout is added to Claude's context, so this closes
# the loop: the session starts already knowing a handoff is available.
#
# A session in a project repo is told about that project's newest note. One in
# the projects folder (PROJECTS_DIR, default ~/dev) or outside any repo has no
# project to match, so it gets the three newest notes.
#
# File names are data: only names made of letters, digits, dot, dash and
# underscore are printed.
#
# TRIGGER: SessionStart (after SymlinkRepair)
# EXIT: 0 always (advisory, never blocks)
# TEST: claude/scripts/tests/handoff-reminder.test.sh

set -uo pipefail
export LC_ALL=C # keeps the A-Z ranges below to ASCII

HANDOFF_DIR="$HOME/.claude/handoffs"
MAX_AGE_DAYS=7

[ -d "$HANDOFF_DIR" ] || exit 0

# recent_notes <name pattern> <command...> — run the command on matching notes.
recent_notes() {
  local pattern="$1"
  shift
  find "$HANDOFF_DIR" -maxdepth 1 -type f -name "$pattern" \
    ! -name '*[!A-Za-z0-9._-]*' -mtime -"$MAX_AGE_DAYS" -exec "$@" {} + 2>/dev/null
}

# The projects folder may carry a stub .git, so compare paths as well as asking git.
projects="$(cd -P "${PROJECTS_DIR:-$HOME/dev}" 2>/dev/null && pwd -P)"
root="$(git rev-parse --show-toplevel 2>/dev/null)"
if [ -z "$root" ] || [ "$root" = "$projects" ] || [ "$(pwd -P)" = "$projects" ]; then
  # Automated headless runs (claude -p, the Agent SDK) resume nothing.
  case "${CLAUDE_CODE_ENTRYPOINT:-}" in sdk-*) exit 0 ;; esac
  notes="$(recent_notes '*-handoff.md' ls -t | head -3)"
  [ -n "$notes" ] || exit 0
  printf 'Recent handoff notes, newest first:\n%s\n' "$notes"
  echo "Read one only if this session resumes that work."
  exit 0
fi

# Filenames are date-prefixed (YYYY-MM-DD-...), so lexical sort = newest last.
latest="$(recent_notes "*-$(basename "$root")-handoff.md" printf '%s\n' | sort | tail -1)"
[ -n "$latest" ] || exit 0

echo "A recent handoff note exists for this project: ${latest}"
echo "If this session resumes that work, read the note before starting."
exit 0

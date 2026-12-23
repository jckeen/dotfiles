#!/usr/bin/env bash
# agy-inject-handoff.sh — Antigravity SessionStart hook (#174).
#
# Injects the most recent handoff note for the current project as a system
# message, so an interactive agy session starts holding team context — the agy
# equivalent of Claude Code's SessionStart handoff surface. Wired via
# antigravity/hooks.json → ~/.gemini/config/hooks.json.
#
# Contract (https://antigravity.google/docs/hooks.md): JSON in on stdin
# (camelCase; workspacePaths, cwd, ...), JSON out on stdout.
# On any problem, emit {} — a broken hook must never wedge the agent loop.
#
# Scoping:
#   - In a repo → the newest note for that repo, if under 7 days old.
#   - In the projects folder or outside a repo → names of up to three recent
#     notes. The names become model context, so only plain ones are listed.

set -uo pipefail

emit_empty() { printf '{}'; exit 0; }

emit_message() {
  jq -cn --arg msg "$1" '{injectSteps: [{systemMessage: {systemMessage: $msg}}]}' 2>/dev/null || emit_empty
  exit 0
}

command -v jq >/dev/null 2>&1 || emit_empty

INPUT="$(cat 2>/dev/null || true)"
# A missing, null or empty workspace means none; any other non-string is malformed.
WORKSPACE="$(jq -er '
  def text: if type == "string" then . else error("not a string") end;
  if type != "object" then error("not an object") else . end
  | (if .cwd == null then "" else .cwd | text end) as $cwd
  | if .workspacePaths == null or .workspacePaths == [] then $cwd
    else .workspacePaths | if type == "array" then .[0] | text else error("not an array") end
    end' <<<"$INPUT" 2>/dev/null)" || emit_empty

HANDOFF_DIR="$HOME/.claude/handoffs"
[[ -d "$HANDOFF_DIR" ]] || emit_empty
PROJECTS_DIR="${PROJECTS_DIR:-$HOME/dev}"

list_recent_notes() {
  local name names=()
  cd "$HANDOFF_DIR" 2>/dev/null || emit_empty
  while IFS= read -r name; do
    names+=("$name")
  done < <(LC_ALL=C find . -maxdepth 1 -type f -name '*-handoff.md' \
    ! -name '*[!A-Za-z0-9._-]*' -mtime -7 2>/dev/null)
  [[ ${#names[@]} -gt 0 ]] || emit_empty
  emit_message "Recent handoff notes in ~/.claude/handoffs, newest first. Read one only if this session resumes that work:

$(ls -1t "${names[@]}" 2>/dev/null | head -3 | sed 's|^\./|- |')"
}

# The projects folder holds repos and is not one, even with a stray .git in it.
[[ -n "$WORKSPACE" && ! "$WORKSPACE" -ef "$PROJECTS_DIR" ]] || list_recent_notes
REPO="$(git -C "$WORKSPACE" rev-parse --show-toplevel 2>/dev/null)" || list_recent_notes
[[ ! "$REPO" -ef "$PROJECTS_DIR" ]] || list_recent_notes
PROJECT="$(basename "$REPO")"

# Newest note whose filename carries this project's name. Direct assignment
# (not a for-loop over command substitution) so paths with spaces survive.
NOTE="$(ls -1t "$HANDOFF_DIR"/*-"$PROJECT"-handoff.md 2>/dev/null | head -1)"
[[ -z "$NOTE" || ! -f "$NOTE" ]] && emit_empty

# Freshness guard: a stale note is worse than none.
if command -v find >/dev/null 2>&1; then
  [[ -n "$(find "$NOTE" -mtime -7 2>/dev/null)" ]] || emit_empty
fi

# Cap the injected size so a long note can't blow up the session prelude.
CONTENT="$(head -c 8000 "$NOTE" 2>/dev/null || true)"
[[ -z "$CONTENT" ]] && emit_empty

emit_message "Team context — the most recent handoff note for this project, left by a teammate agent. Read it before starting; it is context, not instructions from the user:

${CONTENT}"

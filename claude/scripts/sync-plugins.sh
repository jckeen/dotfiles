#!/usr/bin/env bash
# sync-plugins.sh — Install any plugins listed in the dotfiles plugin manifest
# that are not currently installed, and uninstall any it marks removed.
# Idempotent. Python 3 verifies user state for removals and per-project
# enablement. Global installs can fall back to the CLI without Python.
# Self-test: claude/scripts/tests/plugin-drift.test.sh
#
# Source of truth: $DOTFILES_DIR/claude/plugins.txt (one
# `<plugin>@<marketplace>` per line). The manifest stays in the dotfiles repo
# (setup.sh excludes it from symlinking; see check-claude.sh NOLINK).
# Triggered manually, or by the warning emitted by PluginDriftCheck.hook.ts.
#
# The manifest's `# [global]` / `# [per-project]` section markers (issue #214)
# are comments for the install loop: this script installs BOTH sections. The
# scoping governs enablement (settings.json `enabledPlugins`), and
# `claude plugin install` enables what it installs, so each [per-project]
# plugin is disabled at user scope right after its install (#720); the drift
# hook (PluginDriftCheck.hook.ts) still checks the result.
#
# INSTALL scope is a separate axis and does matter here: everything installs at
# user scope. A plugin someone installed with `--scope project` for one repo is
# that repo's, is deliberately absent from the manifest, and does not count as
# installed by the fast path below.
#
# Service selection (issue #425): plugins are Claude Code's, so nothing is
# synced when Claude Code is not a selected service, and `*@openai-codex`
# plugins (which drive the Codex CLI) are skipped when Codex is not. This is
# the same rule setup.sh §3b applies; an existing install is left as-is.
#
# Removal: a plugin dropped from the manifest is NOT uninstalled — the operator
# may have installed plugins of their own that the manifest never listed. To
# retire a plugin on every machine, replace its line with a whole-line comment
# `# removed: <plugin>@<marketplace>`; this script then uninstalls its
# USER-scope install when its services are selected. An active line wins.

set -eo pipefail
# Inherited matching options must not change removal or service eligibility.
shopt -u nocasematch extglob

# Resolve the dotfiles repo via the real (symlink-resolved) path of this script:
# $DOTFILES_DIR/claude/scripts/sync-plugins.sh. resolve_script_path (from
# checker-lib.sh, beside this script) uses a portable resolution loop because
# BSD readlink (macOS) does not support `-f`.
# shellcheck source=claude/scripts/checker-lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/checker-lib.sh"
SCRIPT_DIR="$(resolve_script_path "${BASH_SOURCE[0]}")"
DOTFILES_DIR="${DOTFILES_DIR:-$(cd "$SCRIPT_DIR/../.." && pwd)}"
MANIFEST="$DOTFILES_DIR/claude/plugins.txt"

if [[ ! -f "$MANIFEST" ]]; then
  echo "✘ Manifest not found: $MANIFEST" >&2
  exit 1
fi

# lib-services.sh is code, so it comes from this script's own checkout, not
# from a DOTFILES_DIR override (which only relocates the manifest).
LIB_SERVICES="$SCRIPT_DIR/../../lib-services.sh"
if [[ ! -f "$LIB_SERVICES" ]]; then
  echo "✘ lib-services.sh not found: $LIB_SERVICES" >&2
  exit 1
fi
# shellcheck source=lib-services.sh
. "$LIB_SERVICES"

# manifest_per_project_plugins is shared with setup.sh §3b (#720).
LIB_CHECKS="$SCRIPT_DIR/../../lib-checks.sh"
if [[ ! -f "$LIB_CHECKS" ]]; then
  echo "✘ lib-checks.sh not found: $LIB_CHECKS" >&2
  exit 1
fi
# shellcheck source=lib-checks.sh
. "$LIB_CHECKS"

# Only the pinned reader can establish absence. Without Python, accept
# explicit saved preferences only, never infer "all" from failed tests.
py_timeout=()
command -v timeout >/dev/null 2>&1 && py_timeout=(timeout 5)
sync_selection() {
  local LC_ALL=C path reply text
  path="$(services_config_path)" || return 1
  [[ "$path" == /* ]] || return 1
  if command -v python3 >/dev/null 2>&1; then
    reply="$("${py_timeout[@]}" python3 -IBS "$SCRIPT_DIR/sync-plugin-state.py" --selection "$path" |
      LC_ALL=C tr '\000' '\001' && printf .)" || return 1
    if [[ "$reply" == $'A\n.' ]]; then
      printf '%s\n' "$DOTFILES_ALL_SERVICES"
      return
    fi
    text="${reply#*:}"
    text="${text%$'\n.'}"
    [[ "$reply" == "S${#text}:$text"$'\n.' ]] || return 1
  else
    if [[ ! -f "$path" || ! -r "$path" ]]; then
      echo "✘ python3 is not on PATH; a readable saved service selection is required" >&2
      return 1
    fi
    # This fallback assumes a stable regular file and a successful cat.
    text="$(cat -- "$path" | LC_ALL=C tr '\000' '\001' && printf .)" || return 1
    text="${text%.}"
  fi
  [[ "$text" != *$'\001'* ]] || return 1
  printf '%s\n' "$text" | services_parse_stream "$path" "$((${#text} + 1))"
}

# Unknown selection authorizes no actions. Still enumerate the pending
# removals so a failed launch cannot silently lose them.
selection_unknown=0
if ! selected_services="$(sync_selection)" || [[ -z "$selected_services" ]]; then
  {
    printf '✘ Cannot read the agent service selection: %q\n' "$(services_config_path)"
    echo '  Check file and parent directory access first. If damaged, back up the file before editing.'
    echo '  Replace damaged contents with one plain text line: services= followed by only your chosen'
    echo '  service names, comma-separated (claude, codex, antigravity). Do not delete the file:'
    echo '  a missing selection defaults to all services. Then retry sync-plugins.sh.'
  } >&2
  selection_unknown=1
elif [[ ",$selected_services," != *,claude,* ]]; then
  exit 0
fi

# Convert NUL before Bash can silently drop it. Require one final SOH
# and reject it anywhere else, even in a comment. Keep incomplete data
# only for reporting pending removals.
invalid=0
if ! manifest_text="$( { cat -- "$MANIFEST" && printf '\001'; } | LC_ALL=C tr '\000' '\001')" ||
   [[ "$manifest_text" != *$'\001' ]]; then
  invalid=1
fi
manifest_text="${manifest_text%$'\001'}"$'\n'
[[ "$manifest_text" != *$'\001'* ]] || invalid=1

# Match setup's selection rule for every action, including uninstalls.
# Claude was checked above. The shared filter verifies the full plan below.
eligible() {
  [[ "$1" != *@openai-codex ]] || DOTFILES_SELECTED_SERVICES="$selected_services" service_selected codex
}

# One event per validated ID. Keep the complete per-project sequence for
# comparison with setup, but never plan two actions for the same entry.
removed=()
wanted=()
projects=()
active_all=""
per_project=""
record_plugin() {
  local kind="$1" id="$2" previous=global
  if [[ "$kind" == removed ]]; then
    removed+=("$id")
    return
  fi
  if [[ $'\n'"$active_all" == *$'\n'"$id"$'\n'* ]]; then
    if [[ $'\n'"$per_project" == *$'\n'"$id"$'\n'* ]]; then previous=project; fi
    [[ "$kind" == "$previous" ]] || invalid=1
  else
    active_all+="$id"$'\n'
    if eligible "$id"; then
      wanted+=("$id")
      if [[ "$kind" == project ]]; then projects+=("$id"); fi
    fi
  fi
  if [[ "$kind" == project ]]; then per_project+="$id"$'\n'; fi
}

collect_manifest() {
  local LC_ALL=C line p section=global consumed=0
  local id='[a-zA-Z0-9_][a-zA-Z0-9_.-]*@[a-zA-Z0-9_][a-zA-Z0-9_.-]*'
  local global='[Gg][Ll][Oo][Bb][Aa][Ll]'
  local project='[Pp][Ee][Rr]-[Pp][Rr][Oo][Jj][Ee][Cc][Tt]'
  # Non-ASCII JS whitespace can hide real directives from C-locale awk.
  # Bracketed prose such as [notes] is never a section marker.
  local space=$'\xc2\xa0|\xe1\x9a\x80|\xe2\x80[\x80-\x8a\xa8\xa9\xaf]|\xe2\x81\x9f|\xe3\x80\x80|\xef\xbb\xbf'
  local prefix='^[[:space:]]*#[[:space:]]*'
  local directive="\\[($global|$project)\\]"
  local ambiguous="$prefix($space)([[:space:]]|$space)*($directive|removed:)"
  while IFS= read -r line; do
    consumed=$((consumed + ${#line} + 1))
    if [[ "$line" =~ $prefix$directive ]]; then
      case "${BASH_REMATCH[1]}" in
        [Gg]*) section=global ;;
        *) section=project ;;
      esac
    elif [[ "$line" =~ ${prefix}removed:[[:space:]]*($id)[[:space:]]*$ ]]; then
      record_plugin removed "${BASH_REMATCH[1]}"
    elif [[ "$line" =~ $ambiguous || "$line" =~ ${prefix}removed: ]]; then
      invalid=1
    else
      p="${line%%#*}"
      [[ "$p" =~ ^[[:space:]]*$ ]] && continue
      if [[ "$p" =~ ^[[:space:]]*($id)[[:space:]]*$ ]]; then
        record_plugin "$section" "${BASH_REMATCH[1]}"
      else
        invalid=1
      fi
    fi
  done <<<"$manifest_text"
  # A here-string adds one newline. A partial read cannot authorize action.
  (( consumed == ${#manifest_text} + 1 ))
}
collect_manifest || invalid=1

# An active entry always wins over a removal, even if deselected.
pending=()
candidates="$active_all"
for p in "${removed[@]}"; do
  [[ $'\n'"$candidates" == *$'\n'"$p"$'\n'* ]] && continue
  candidates+="$p"$'\n'
  if (( selection_unknown )) || eligible "$p"; then pending+=("$p"); fi
done

# Both existing parsers must agree with the plan. Compare all output,
# including a final non-ID marker, before trusting even an empty result.
check_plan() {
  local scope selected expected
  scope="$(printf '%s# [per-project]\n!\n' "$manifest_text" |
    LC_ALL=C manifest_per_project_plugins | LC_ALL=C tr '\000' '\001' && printf .)" || return 1
  [[ "$scope" == "$per_project"$'!\n.' ]] || return 1
  selected="$(printf '%s!\n' "$candidates" | services_filter_plugins "$selected_services" |
    LC_ALL=C tr '\000' '\001' && printf .)" || return 1
  expected="$(printf '%s\n' "${wanted[@]}" "${pending[@]}" '!')" || return 1
  [[ "$selected" == "$expected"$'\n.' ]]
}
if (( selection_unknown || invalid )) || ! check_plan; then
  if (( !selection_unknown || invalid )); then
    echo "✘ Cannot determine plugin scopes from manifest" >&2
  fi
  for p in "${pending[@]}"; do
    echo "✘ $p is marked removed but was not checked" >&2
  done
  exit 1
fi

# The helper answers in request order, never by copying JSON keys into a
# shell list. K plus one bit per ID means known, F nonregular, U unknown.
# Each request contains unique IDs. An empty request has only one answer.
valid_flags() {
  local flags="$1" size="$2"
  if (( size == 0 )); then [ "$flags" = K ]; return; fi
  case "$flags" in F|U) return 0 ;; esac
  (( ${#flags} == size + 1 ))
}

# Bash drops NULs and strips trailing newlines in command substitution.
# Reject bytes outside the protocol alphabet before locale-sensitive matching.
# Only a successful pipeline appends the dot preserving the final newline.
frame_end=$'\n.'
registry=U
settings=U
reason="is unreadable or not the expected JSON shape"
count=$((${#wanted[@]} + ${#pending[@]}))
(( count > 0 || ${#projects[@]} > 0 )) || exit 0
if ! command -v python3 >/dev/null 2>&1; then
  reason="cannot be checked because python3 is not on PATH"
elif result="$(printf '%s\0' "${wanted[@]}" "${pending[@]}" "${projects[@]}" |
       "${py_timeout[@]}" python3 -IBS "$SCRIPT_DIR/sync-plugin-state.py" "$count" "${#projects[@]}" |
       LC_ALL=C tr -c 'K01FU:end\012' '?' && printf .)" &&
     [[ "$result" == *"$frame_end" && "${result%"$frame_end"}" =~ ^(K[01]*|F|U):(K[01]*|F|U):end$ ]]; then
  registry="${BASH_REMATCH[1]}"
  settings="${BASH_REMATCH[2]}"
  if ! valid_flags "$registry" "$count" ||
     ! valid_flags "$settings" "${#projects[@]}"; then
    registry=U
    settings=U
  fi
fi

# Report unevaluated removals before any failure in the independent
# enablement check or CLI lookup can end the run.
to_remove=()
failed=()
installed_state="$HOME/.claude/plugins/installed_plugins.json $reason"
if [[ "$registry" == F ]]; then
  installed_state="$HOME/.claude/plugins/installed_plugins.json is not a regular file"
fi
if [[ "$registry" != K* ]]; then
  echo "⚠ $installed_state" >&2
fi
for i in "${!pending[@]}"; do
  p="${pending[i]}"
  if [[ "$registry" != K* ]]; then
    echo "✘ $p is marked removed but was not checked: $installed_state" >&2
    failed+=("$p")
  elif [[ "${registry:1+${#wanted[@]}+i:1}" == 1 ]]; then
    to_remove+=("$p")
  fi
done

stop_before_removals() {
  local id
  for id in "${to_remove[@]}"; do
    echo "✘ $id is marked removed but was not uninstalled" >&2
  done
  exit 1
}

if (( ${#projects[@]} > 0 )) && [[ "$settings" != K* ]]; then
  [[ "$settings" != F ]] || reason="is not a regular file"
  echo "✘ $HOME/.claude/settings.json $reason; cannot confirm [per-project] plugins are disabled" >&2
  stop_before_removals
fi
disable_failed=0
for i in "${!projects[@]}"; do
  [[ "${settings:1+i:1}" == 1 ]] || continue
  if ! command -v claude >/dev/null 2>&1; then
    echo "✘ claude CLI not on PATH; cannot disable [per-project] plugins enabled at user scope" >&2
    stop_before_removals
  fi
  p="${projects[i]}"
  echo "── $p is enabled at user scope but listed [per-project]; disabling"
  if ! claude plugin disable --scope user "$p" 2>&1 | tail -1; then
    echo "  ✘ could not disable $p at user scope" >&2
    disable_failed=1
  fi
done
(( disable_failed == 0 )) || stop_before_removals

# Reuse the fast path only when all wanted IDs are installed at user scope.
if [[ "$registry" == K* && "${registry:1:${#wanted[@]}}" != *0* ]] &&
   (( ${#to_remove[@]} == 0 )); then
  exit 0
fi
if ! command -v claude >/dev/null 2>&1; then
  echo "✘ claude CLI not on PATH" >&2
  stop_before_removals
fi

installed=()
uninstalled=()

for p in ${wanted[@]+"${wanted[@]}"}; do
  echo "── $p"
  if claude plugin install "$p" 2>&1 | tail -1; then
    # Install enables the plugin in the user enabledPlugins map; a
    # [per-project] one must be enabled only by a project's settings (#720).
    # A failed disable leaves the plugin globally enabled, so it fails the run.
    if [[ $'\n'"$per_project"$'\n' == *$'\n'"$p"$'\n'* ]] \
      && ! claude plugin disable --scope user "$p" 2>&1 | tail -1; then
      failed+=("$p")
      continue
    fi
    installed+=("$p")
  else
    failed+=("$p")
  fi
done

for p in ${to_remove[@]+"${to_remove[@]}"}; do
  echo "── $p (removed from the manifest)"
  if claude plugin uninstall --scope user "$p" 2>&1 | tail -1; then
    uninstalled+=("$p")
  else
    failed+=("$p")
  fi
done

echo
echo "═══ DONE ═══"
echo "Processed: ${#installed[@]} installed, ${#uninstalled[@]} uninstalled, ${#failed[@]} failed"
if (( ${#failed[@]} > 0 )); then
  printf '  ✘ %s\n' "${failed[@]}"
  exit 1
fi
echo "Restart Claude Code to load the plugin changes."

# lib-checks.sh — shared link checker + report helpers (issue #199).
#
# SOURCED, never executed: no shebang (so check-install-integrity.sh's exec-bit
# rule doesn't apply) and mode 644 — the same pattern as lib-symlinks.sh.
# Source it relative to the sourcing script's own directory and HARD-FAIL with
# a clear message if it's missing (a partial checkout must not silently skip
# checks), e.g.:
#   if [ ! -f "$DOTFILES_DIR/lib-checks.sh" ]; then
#     echo "FATAL: $DOTFILES_DIR/lib-checks.sh is missing (broken checkout" \
#          "— restore it with 'git checkout lib-checks.sh')" >&2
#     exit 1
#   fi
#   source "$DOTFILES_DIR/lib-checks.sh"
#
# Before this, check_link and the red/yellow/green report helpers were written
# four times — check-claude.sh, check-codex.sh, check-antigravity.sh, and
# setup.sh's audit_link — and drifted (check-codex.sh lacked the "exists but
# is not a regular file" branch). This file is the single source of truth:
# the checkers consume check_link()/the report helpers, and setup.sh's
# audit_link consumes check_link_state() for state classification.
#
# check_link() communicates through the caller's globals (bash dynamic scope):
#   ERRORS / WARNINGS  — tallies, incremented per finding (callers init to 0)
#   HEAL / HEALED      — opt-in self-heal of MISSING links (default off)
#   CHECK_MISSING_HINT — location text for MISSING messages, e.g. "~/.claude/"
# shellcheck shell=bash

# Report helpers. ANSI colors are gated on a real TTY so piped/redirected
# output stays grep-friendly; a plain-text severity tag ([OK]/[WARN]/[ERR])
# is always prepended for non-TTY consumers.
if [ -t 1 ]; then
  c_red='\033[31m'; c_yellow='\033[33m'; c_green='\033[32m'; c_reset='\033[0m'
else
  c_red=''; c_yellow=''; c_green=''; c_reset=''
fi
# Decode only the color escapes. Paths in the message can contain literal backslashes.
red()    { printf '%b[ERR] %s%b\n' "$c_red" "$1" "$c_reset"; }
yellow() { printf '%b[WARN] %s%b\n' "$c_yellow" "$1" "$c_reset"; }
green()  { printf '%b[OK] %s%b\n' "$c_green" "$1" "$c_reset"; }

# warn_if_present <path> <label> — informational note for private/generated
# state that must stay local (never an error; shared by the Codex and
# Antigravity checkers).
warn_if_present() {
  local path="$1" label="$2"
  [ -e "$path" ] || return 0
  echo "LOCAL   $label exists; keep it private and out of public dotfiles"
}

# check_link_state <src> <dst> — classify a managed symlink destination.
# Echoes exactly one token (never fails):
#   OK               dst is a symlink to src and resolves
#   WRONG            dst is a symlink to something other than src
#   BROKEN           dst is a symlink to src but the target doesn't resolve
#   NOT_LINKED_FILE  dst exists as a regular file, not a symlink
#   NOT_LINKED_OTHER dst exists as some other type (directory, fifo, …)
#   MISSING          nothing exists at dst
# This is the state machine check_link() and setup.sh's audit_link share, so
# a new state (or a fixed branch) propagates to every consumer at once.
check_link_state() {
  local src="$1" dst="$2" target
  if [ -L "$dst" ]; then
    target="$(readlink "$dst")"
    if [ "$target" != "$src" ]; then
      echo WRONG
    elif [ ! -e "$dst" ]; then
      echo BROKEN
    else
      echo OK
    fi
  elif [ -f "$dst" ]; then
    echo NOT_LINKED_FILE
  elif [ -e "$dst" ]; then
    echo NOT_LINKED_OTHER
  else
    echo MISSING
  fi
}

# check_link <src> <dst> <label> — report on one managed symlink, updating the
# caller's ERRORS/WARNINGS (and HEALED when HEAL=1) tallies. Silent when the
# link is healthy. HEAL=1 opt-in (check-claude.sh --heal): auto-create MISSING
# links only — nothing exists at the destination, so creating the link clobbers
# nothing and the source is validated right before linking. Ambiguous states
# (NOT LINKED, WRONG, orphan) stay report-only, since those can be intentional
# divergence.
check_link() {
  local src="$1" dst="$2" label="$3" state target
  state="$(check_link_state "$src" "$dst")"
  case "$state" in
    OK) ;;
    WRONG)
      target="$(readlink "$dst")"
      red "WRONG  $label -> $target (expected $src)"
      ERRORS=$((ERRORS + 1))
      ;;
    BROKEN)
      target="$(readlink "$dst")"
      red "BROKEN $label -> $target (target missing)"
      ERRORS=$((ERRORS + 1))
      ;;
    NOT_LINKED_FILE)
      yellow "NOT LINKED  $label (exists but is a regular file, not a symlink)"
      WARNINGS=$((WARNINGS + 1))
      ;;
    NOT_LINKED_OTHER)
      # Some other path type (directory, fifo, …) sits where a symlink belongs.
      # Ambiguous — report, never heal: linking here would drop the symlink
      # *inside* a directory rather than create it at $dst.
      yellow "NOT LINKED  $label (exists but is not a symlink)"
      WARNINGS=$((WARNINGS + 1))
      ;;
    MISSING)
      if [ "${HEAL:-0}" -eq 1 ]; then
        # Guardrail self-heal: nothing exists at $dst, so linking clobbers
        # nothing. Re-validate the source right before linking (it could vanish
        # between the caller enumerating it and here) and confirm the link
        # resolves afterward, so a disappeared source or a racing run can't
        # yield a false HEALED.
        if [ ! -e "$src" ]; then
          yellow "MISSING  $label (source gone — run ./setup.sh)"
          WARNINGS=$((WARNINGS + 1))
        else
          mkdir -p "$(dirname "$dst")"
          # -n: never dereference $dst. Two launchers healing at once (two
          # panes running cc) both see MISSING; without -n the second ln
          # follows the directory link the first one just made and drops a
          # self-link INSIDE the skill bundle (<bundle>/<name> -> <bundle>).
          ln -sn "$src" "$dst" 2>/dev/null
          # Assert exactly what HEALED claims: $dst is a symlink to $src that
          # resolves. readlink==src rules out a racing run that linked
          # elsewhere; -e confirms it dereferences.
          if [ "$(readlink "$dst" 2>/dev/null)" = "$src" ] && [ -e "$dst" ]; then
            green "HEALED  $label (created missing symlink)"
            HEALED=$((HEALED + 1))
          else
            yellow "MISSING  $label (auto-link failed — run ./setup.sh)"
            WARNINGS=$((WARNINGS + 1))
          fi
        fi
      else
        yellow "MISSING  $label (not present in ${CHECK_MISSING_HINT:-the destination})"
        WARNINGS=$((WARNINGS + 1))
      fi
      ;;
  esac
}

# CLI_STACK_TOOLS — the CLI tools the Claude instructions tell every session to
# prefer in Bash (issue #605). The one list for both the checkers and
# setup.sh's install/shim block (#636), so a tool added here is installed,
# shimmed and checked alike. Each entry is four colon-separated fields:
#
#   <name>:<Debian binary>:<apt package>:<brew package>
#
# An empty or missing field defaults to <name>. The Debian binary differs
# where apt installs a renamed binary (fd-find -> fdfind, bat -> batcat);
# setup.sh shims it back to <name> in ~/.local/bin. An apt package prefixed
# with `?` is installed on its own line and may be absent from older
# Ubuntu/Debian archives (eza): one unknown package fails a whole
# `apt install`. Parse an entry with cli_stack_entry.
# shellcheck disable=SC2034  # consumed by check_cli_stack and setup.sh
CLI_STACK_TOOLS=(
  rg::ripgrep:ripgrep
  fd:fdfind:fd-find:fd
  bat:batcat
  eza::?eza
)

# cli_stack_entry <entry> — split one CLI_STACK_TOOLS entry into CLI_NAME,
# CLI_BIN (the Debian binary name), CLI_APT and CLI_BREW, defaulting empty
# fields to CLI_NAME. CLI_APT keeps any `?` prefix for the caller to act on.
cli_stack_entry() {
  local IFS=:
  read -r CLI_NAME CLI_BIN CLI_APT CLI_BREW <<<"$1"
  CLI_BIN="${CLI_BIN:-$CLI_NAME}"
  # shellcheck disable=SC2034  # CLI_APT/CLI_BREW are outputs for setup.sh
  CLI_APT="${CLI_APT:-$CLI_NAME}"
  # shellcheck disable=SC2034
  CLI_BREW="${CLI_BREW:-$CLI_NAME}"
}

# check_cli_stack — one WARN line per CLI_STACK_TOOLS entry that is not on
# PATH under its plain name. Advisory: it never touches ERRORS/WARNINGS, since
# `cc` blocks launch on a failed checker and a missing tool only degrades a
# session (it falls back to grep/find). Bumps the caller's TOOL_NOTES instead.
check_cli_stack() {
  local entry
  for entry in "${CLI_STACK_TOOLS[@]}"; do
    cli_stack_entry "$entry"
    command -v "$CLI_NAME" >/dev/null 2>&1 && continue
    if [ "$CLI_BIN" != "$CLI_NAME" ] && command -v "$CLI_BIN" >/dev/null 2>&1; then
      yellow "TOOL  $CLI_NAME only installed as $CLI_BIN (re-run ./setup.sh to add the $CLI_NAME shim)"
    else
      yellow "TOOL  $CLI_NAME not installed (the Claude config prefers it; re-run ./setup.sh)"
    fi
    TOOL_NOTES=$((${TOOL_NOTES:-0} + 1))
  done
}

# The CLI returns one JSON array. Only fields used for inventory matching
# are required, and malformed records invalidate the entire listing.
parse_plugin_inventory() {
  jq -ser --arg kind "$1" '
    def name: type == "string" and length > 0 and (test("[^!-~]") | not) and (contains("@") | not);
    def plugin_id: type == "string" and (split("@") | length == 2 and all(.[]; name));
    if length != 1 or (.[0] | type) != "array" then
      error("expected one inventory array")
    else .[0] end
    | if $kind == "plugins" then
        if all(.[]; type == "object" and (.id | plugin_id) and
          (.scope == "user" or .scope == "project" or .scope == "local" or .scope == "synced"))
        then [.[] | select(.scope == "user") | .id]
        else error("invalid plugin inventory record") end
      else
        if all(.[]; type == "object" and (.name | name))
        then map(.name)
        else error("invalid marketplace inventory record") end
      end
    | join("\n")
  '
}

# Delimit both inputs for exact line matching. An inherited nocasematch
# setting is disabled only in the comparison subshell.
plugin_list_contains() {
  local listing=$'\n'"$1"$'\n' entry=$'\n'"$2"$'\n'
  if shopt -q nocasematch; then
    (shopt -u nocasematch && [[ "$listing" == *"$entry"* ]])
  else
    [[ "$listing" == *"$entry"* ]]
  fi
}

# manifest_per_project_plugins — read a plugins.txt manifest on stdin, print the
# `<plugin>@<marketplace>` id of every active line under a `# [per-project]`
# marker, one per line (#720).
#
# `claude plugin install` ENABLES the plugin in the user-level `enabledPlugins`
# map, but [per-project] plugins must be enabled only by a project's own
# .claude/settings.json (#214). setup.sh §3b and sync-plugins.sh therefore run
# `claude plugin disable --scope user <id>` right after installing each id
# this prints, so the manifest's section marker stays the one source of truth.
# Section rules match PluginDriftCheck.hook.ts: lines before any marker are
# global, a marker applies until the next one, comments and whitespace (CR
# included) are stripped.
manifest_per_project_plugins() {
  awk '
    match(tolower($0), /^[[:space:]]*#[[:space:]]*\[(global|per-project)\]/) {
      # Only the leading marker decides: "# [global] (unlike [per-project])"
      # is a global marker, as PluginDriftCheck.hook.ts reads it.
      per = (substr(tolower($0), RSTART, RLENGTH) ~ /\[per-project\]/)
      next
    }
    {
      sub(/#.*/, ""); gsub(/[[:space:]]/, "")
      if (per && $0 != "") print
    }
  '
}

# read_setup_inventory <kind> <result variable> <plugin subcommand...>
read_setup_inventory() {
  local kind="$1" result="$2" inventory complete=$'\n.'
  shift 2
  # The completion marker distinguishes successful empty output from a
  # command substitution that failed to start or capture its output.
  if ! inventory="$(set -o pipefail; claude plugin "$@" --json 2>/dev/null |
       parse_plugin_inventory "$kind" && printf '%s' "$complete")" ||
     [[ "$inventory" != *"$complete" ]]; then
    return 1
  fi
  printf -v "$result" '%s' "${inventory%"$complete"}"
}

# setup.sh supplies run, service_selected and register_claude_marketplace.
configure_claude_plugins() {
  local manifest_text MARKETPLACES MARKETPLACE_LIST mp
  local PLUGIN_IDS INSTALLED_PLUGINS PER_PROJECT_PLUGINS plugin per_project
  local complete=$'\n.'
  local inventory_stale=false
  # Snapshot the manifest once. Registration may take long enough for the
  # checkout to change, so scopes and install IDs must come from the same read.
  if ! manifest_text="$(jq -jRs 'if explode | any(. == 0) then error("manifest contains a NUL byte") else . end' < "$1" &&
       printf '%s' "$complete")" ||
     [[ "$manifest_text" != *"$complete" ]]; then
    echo "  -> Skipping plugin changes because the manifest could not be read." >&2
    return 0
  fi
  manifest_text="${manifest_text%"$complete"}"
  # A bare name can resolve to a plugin outside the selected services.
  # Validate the entire snapshot before registering any marketplace.
  if ! PLUGIN_IDS="$(LC_ALL=C awk '
       {
         sub(/#.*/, "")
         sub(/^[[:space:]]+/, "")
         sub(/[[:space:]]+$/, "")
         if ($0 == "") next
         if ($0 !~ /^[a-zA-Z0-9_][a-zA-Z0-9_.-]*@[a-zA-Z0-9_][a-zA-Z0-9_.-]*$/) exit 1
         if (!seen[$0]++) print
       }' \
       <<< "$manifest_text" && printf '%s' "$complete")" ||
     [[ "$PLUGIN_IDS" != *"$complete" ]] ||
     ! PER_PROJECT_PLUGINS="$(manifest_per_project_plugins <<< "$manifest_text" && printf '%s' "$complete")" ||
     [[ "$PER_PROJECT_PLUGINS" != *"$complete" ]]; then
    echo "  -> Skipping plugin changes because the plugin list or scopes could not be read." >&2
    return 0
  fi
  PLUGIN_IDS="${PLUGIN_IDS%"$complete"}"
  PER_PROJECT_PLUGINS="${PER_PROJECT_PLUGINS%"$complete"}"

  # Finish validating both inventories before attempting any mutations.
  if ! MARKETPLACES="$(set -o pipefail; awk -F'@' 'NF==2 {print $2}' <<< "$PLUGIN_IDS" |
       sort -u && printf '%s' "$complete")" ||
     [[ "$MARKETPLACES" != *"$complete" ]] ||
     ! read_setup_inventory marketplaces MARKETPLACE_LIST marketplace list; then
    echo "  -> Skipping plugin changes because the marketplace list could not be read." >&2
    return 0
  fi
  MARKETPLACES="${MARKETPLACES%"$complete"}"
  if ! read_setup_inventory plugins INSTALLED_PLUGINS list; then
    echo "  -> Skipping plugin changes because the plugin list could not be read." >&2
    return 0
  fi
  for mp in $MARKETPLACES; do
    # The openai-codex marketplace carries the Codex plugin, which drives the
    # Codex CLI: skip it when Codex is not a selected service rather than
    # wiring a runtime the operator opted out of.
    if [ "$mp" = "openai-codex" ] && ! service_selected codex; then
      echo "  -> Marketplace $mp skipped (Codex not selected)"
      continue
    fi
    if plugin_list_contains "$MARKETPLACE_LIST" "$mp"; then
      echo "  -> Marketplace $mp already registered"
    else
      register_claude_marketplace "$mp"
      inventory_stale=true
    fi
  done
  if "$inventory_stale" && ! read_setup_inventory plugins INSTALLED_PLUGINS list; then
    echo "  -> Skipping remaining plugin changes because the installed list could not be refreshed." >&2
    return 0
  fi
  inventory_stale=false

  # Consume the snapshot in memory so a CLI reading stdin cannot drain it.
  while [[ "$PLUGIN_IDS" == *$'\n'* ]]; do
    plugin="${PLUGIN_IDS%%$'\n'*}"
    PLUGIN_IDS="${PLUGIN_IDS#*$'\n'}"
    [ -z "$plugin" ] && continue
    case "$plugin" in
      *@openai-codex)
        if ! service_selected codex; then
          echo "  -> $plugin skipped (Codex not selected; an existing install is left as-is)"
          continue
        fi
        ;;
    esac

    if "$inventory_stale"; then
      if ! read_setup_inventory plugins INSTALLED_PLUGINS list; then
        echo "  -> Skipping remaining plugin changes because the installed list could not be refreshed." >&2
        return 0
      fi
      inventory_stale=false
    fi
    if plugin_list_contains "$INSTALLED_PLUGINS" "$plugin"; then
      echo "  -> $plugin already installed"
      continue
    fi
    per_project=false
    if plugin_list_contains "$PER_PROJECT_PLUGINS" "$plugin"; then
      per_project=true
    fi
    echo "  -> Installing $plugin"
    if run claude plugin install "$plugin"; then
      # Install enables the plugin in the user enabledPlugins map; a
      # [per-project] one must be enabled only by a project's own settings
      # (#720). Same helper and command as sync-plugins.sh.
      if "$per_project"; then
        run claude plugin disable --scope user "$plugin" \
          || echo "     (could not disable $plugin; it stays enabled globally — run: claude plugin disable --scope user $plugin)"
      fi
    else
      echo "     (install failed — continuing)"
    fi
    inventory_stale=true
  done
}

# dotfiles_dev_dir <dotfiles-dir> — the directory that holds the sibling
# repos (claude-memory, codex-memory, agy-memory). DOTFILES_DEV_DIR overrides
# the derivation: the test suites run setup.sh and the check-* scripts against
# a throwaway HOME and must never reach the operator's real siblings when the
# checkout sits directly under ~/dev (#701). The override must be an absolute
# single-line path; trailing slashes are trimmed while "/" stays "/".
# Otherwise the checkout's parent, as before. Shared by setup.sh and the three
# check-* scripts so the audit can never look somewhere the install did not.
dotfiles_dev_dir() {
  if [ -n "${DOTFILES_DEV_DIR:-}" ]; then
    case "$DOTFILES_DEV_DIR" in
      *$'\n'*)
        echo "ERROR: DOTFILES_DEV_DIR must not contain newlines" >&2
        return 1
        ;;
      /*)
        local d="$DOTFILES_DEV_DIR"
        while [ "$d" != "/" ] && [ "${d%/}" != "$d" ]; do
          d="${d%/}"
        done
        printf '%s\n' "$d"
        ;;
      *)
        echo "ERROR: DOTFILES_DEV_DIR must be an absolute path (got: $DOTFILES_DEV_DIR)" >&2
        return 1
        ;;
    esac
  else
    dirname "$1"
  fi
}

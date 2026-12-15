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

# user_scoped_plugins — read `claude plugin list` output on stdin, print the
# `<plugin>@<marketplace>` id of every USER-scope install, one per line.
#
# `claude plugin install` takes --scope user|project|local, and `plugin list`
# reports all three from any directory. The dotfiles plugin manifest is a
# user-scope install list, so matching a manifest entry against the raw listing
# would treat someone's project- or local-scoped install as satisfying it and
# skip the user-scope install the manifest promises. Same rule as
# PluginDriftCheck.hook.ts and sync-plugins.sh (#437).
#
# `user` is an allowlist: an entry whose Scope line is missing or unrecognised
# is NOT emitted, so the caller reinstalls it. `claude plugin install` is
# idempotent, making that the safe direction to be wrong in.
user_scoped_plugins() {
  awk '
    /^[[:space:]]*❯[[:space:]]+/ { name = $2; next }
    /^[[:space:]]*Scope:[[:space:]]*user[[:space:]]*$/ {
      if (name != "") { print name; name = "" }
      next
    }
    # Any other Scope line ends this entry without emitting it.
    /^[[:space:]]*Scope:[[:space:]]*/ { name = "" }
  '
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

# setup.sh supplies run and service_selected after its authentication check.
configure_claude_plugins() {
  local PLUGIN_LIST="$1" MARKETPLACES MARKETPLACE_LIST mp
  local INSTALLED_PLUGINS PER_PROJECT_PLUGINS line plugin per_project
  # Finish reading both inventories before changing any marketplace or plugin.
  # A partial listing can omit disabled plugins that installation would enable.
  local listing
  if ! listing="$(claude plugin list 2>/dev/null)" ||
     ! INSTALLED_PLUGINS="$(user_scoped_plugins <<< "$listing")" ||
     ! PER_PROJECT_PLUGINS="$(manifest_per_project_plugins < "$PLUGIN_LIST")"; then
    echo "  -> Skipping plugin changes because the plugin list or scopes could not be read." >&2
    return 0
  fi

  # Collect marketplaces referenced by the plugin list.
  # Trim leading/trailing whitespace per line BEFORE awk so trailing spaces
  # on plugins.txt entries don't end up in the marketplace name (M12).
  MARKETPLACES="$(sed 's/[[:space:]]*$//; s/^[[:space:]]*//' "$PLUGIN_LIST" \
    | awk -F'@' '/^[^#[:space:]]/ && NF==2 {print $2}' \
    | sort -u)"

  # Register each marketplace if not already known
  if ! MARKETPLACE_LIST="$(claude plugin marketplace list 2>/dev/null)"; then
    echo "  -> Skipping plugin changes because the marketplace list could not be read." >&2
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
    # Match header lines like "  ❯ <marketplace-name>" (anchor on word boundaries)
    if grep -E "❯[[:space:]]+${mp}([[:space:]]|$)" <<< "$MARKETPLACE_LIST" >/dev/null; then
      echo "  -> Marketplace $mp already registered"
    else
      case "$mp" in
        claude-plugins-official)
          run claude plugin marketplace add github:anthropics/claude-plugins-official \
            && echo "  -> Registered marketplace: $mp" \
            || echo "  -> Failed to register marketplace: $mp (continuing)"
          ;;
        anthropic-agent-skills)
          run claude plugin marketplace add github:anthropics/skills \
            && echo "  -> Registered marketplace: $mp" \
            || echo "  -> Failed to register marketplace: $mp (continuing)"
          ;;
        openai-codex)
          run claude plugin marketplace add github:openai/codex-plugin-cc \
            && echo "  -> Registered marketplace: $mp" \
            || echo "  -> Failed to register marketplace: $mp (continuing)"
          ;;
        anthropic-plugin-directory)
          # Built into Claude Code ("Built in (Anthropic Directory)" in
          # `marketplace list`): there is nothing to register.
          echo "  -> Marketplace $mp is built into Claude Code (no registration needed)"
          ;;
        soundcheck)
          run claude plugin marketplace add github:thejefflarson/soundcheck \
            && echo "  -> Registered marketplace: $mp" \
            || echo "  -> Failed to register marketplace: $mp (continuing)"
          ;;
        *)
          echo "  -> Unknown marketplace $mp — add registration logic to setup.sh or register manually"
          ;;
      esac
    fi
  done

  # Install each plugin if not already installed
  while IFS= read -r line; do
    # Strip comments/whitespace
    plugin="${line%%#*}"
    plugin="$(echo "$plugin" | tr -d '[:space:]')"
    [ -z "$plugin" ] && continue
    case "$plugin" in
      *@openai-codex)
        if ! service_selected codex; then
          echo "  -> $plugin skipped (Codex not selected; an existing install is left as-is)"
          continue
        fi
        ;;
    esac

    # Read the whole list without a producer pipe. An early grep exit can
    # otherwise make pipefail report a match as a missing plugin.
    per_project=false
    if grep -Fx -- "$plugin" <<< "$INSTALLED_PLUGINS" >/dev/null; then
      echo "  -> $plugin already installed"
      continue
    elif [ "$?" -ne 1 ]; then
      echo "  -> Skipping $plugin because the installed list could not be checked." >&2
      continue
    fi
    if grep -Fx -- "$plugin" <<< "$PER_PROJECT_PLUGINS" >/dev/null; then
      per_project=true
    elif [ "$?" -ne 1 ]; then
      echo "  -> Skipping $plugin because its scope could not be checked." >&2
      continue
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
  done < "$PLUGIN_LIST"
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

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
red()    { echo -e "${c_red}[ERR] $1${c_reset}"; }
yellow() { echo -e "${c_yellow}[WARN] $1${c_reset}"; }
green()  { echo -e "${c_green}[OK] $1${c_reset}"; }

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

# Memory-link findings are advisory (#818): each prints a [WARN] line but adds
# to neither ERRORS nor WARNINGS, so a renamed checkout or a moved memory repo
# never stops the cc launcher. MEMORY_LINKS_REPORTED collects each reported
# destination (newline-separated) so check-claude.sh's link sweeps skip it;
# check_claude_memory_links resets it at the start of each audit.
_check_one_claude_memory_link() {
  local label="$1" src="$2" dst="$3" memory_repo="$4" target msg=""
  if [ -L "$dst" ]; then
    target="$(readlink "$dst" 2>/dev/null || true)"
    if [ -d "$memory_repo" ] && [ -e "$src" ] && [ "$target" != "$src" ]; then
      msg="WRONG  $label -> $target (expected $src)"
    elif [ ! -e "$dst" ]; then
      msg="BROKEN  $label -> $target (target missing)"
    elif [ -d "$memory_repo" ] && [ -d "$dst" ] && [ "$target" != "$src" ]; then
      msg="WRONG  $label -> $target (expected $src)"
    fi
  elif [ -d "$memory_repo" ] && [ -d "$dst" ]; then
    msg="NOT LINKED  $label (exists as directory, not symlink — run setup.sh)"
  elif [ -d "$memory_repo" ] && [ -e "$src" ]; then
    if [ -e "$dst" ]; then
      msg="NOT LINKED  $label (exists as non-directory, not symlink — run setup.sh)"
    else
      msg="MISSING  $label symlink (repo memory exists but not linked — run setup.sh)"
    fi
  fi
  if [ -n "$msg" ]; then
    yellow "$msg"
    MEMORY_LINKS_REPORTED="${MEMORY_LINKS_REPORTED:-}$dst"$'\n'
  fi
}

# check_claude_memory_links <checkout-dev-dir> <companion-dev-dir> <claude-dst>
# Audit managed Claude project-memory symlinks against setup.sh's exact
# [ -e "$src" ] || [ -d "$dst" ] contract (#701). Shared between check-claude.sh
# and setup.sh run_health_audit so --check / --repair enforce the exact
# resolved-target invariant even when claude-memory/bootstrap.sh is absent.
# Must stay safe under set -euo pipefail + ERR trap (callers check return
# status). Always returns 0: every finding is advisory (see above).
check_claude_memory_links() {
  local checkout_dev_dir="$1" companion_dev_dir="$2" claude_dst="$3"
  local checkout_prefix="${checkout_dev_dir%/}"
  local memory_repo="${companion_dev_dir%/}/claude-memory"
  local dev_munged _proj _proj_name _proj_munged
  MEMORY_LINKS_REPORTED=""  # this audit's findings only, never the caller's env

  dev_munged="$(echo "$checkout_dev_dir" | sed 's|^/||; s|/|-|g')"
  _check_one_claude_memory_link "memory" \
    "$memory_repo/dev/memory" \
    "$claude_dst/projects/-${dev_munged}/memory" \
    "$memory_repo"

  if [ -d "$memory_repo" ] || [ -d "$claude_dst/projects" ]; then
    for _proj in "$checkout_prefix"/*/; do
      if [ ! -d "$_proj" ]; then
        continue
      fi
      _proj_name="$(basename "$_proj")"
      if [ "$_proj_name" = "claude-memory" ]; then
        continue
      fi
      _proj_munged="$(echo "${_proj%/}" | sed 's|^/||; s|/|-|g')"
      _check_one_claude_memory_link "memory ($_proj_name)" \
        "$memory_repo/$_proj_name/memory" \
        "$claude_dst/projects/-${_proj_munged}/memory" \
        "$memory_repo"
    done
  fi
  return 0
}

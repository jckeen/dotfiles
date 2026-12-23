#!/bin/bash
# Verify Claude Code config symlinks are healthy.
# Run from anywhere: ~/dev/dotfiles/check-claude.sh
# Checks for: broken links, unlinked files, orphaned links, stale backups,
# self-links nested inside a skill bundle.

set +e

DOTFILES_DIR="$(cd "$(dirname "$0")" && pwd)"
CLAUDE_SRC="$DOTFILES_DIR/claude"
CLAUDE_DST="$HOME/.claude"

# Shared symlink enumerator (issue #135) — the claude/ tree walk + nolink
# loading live in lib-symlinks.sh, shared with setup.sh so this checker can't
# drift from the installer. Resolved relative to THIS script's directory (this
# script is invoked via its real path), not the cwd. Hard-fail if a lib is
# missing: under `set +e` a failed source would otherwise keep going and
# "pass" with no checks run.
for _lib in lib-symlinks.sh lib-checks.sh claude/scripts/retired-skill-links.sh; do
  if [ ! -f "$DOTFILES_DIR/$_lib" ]; then
    echo "FATAL: $DOTFILES_DIR/$_lib is missing (broken checkout — restore it with 'git checkout $_lib')" >&2
    exit 1
  fi
done
# shellcheck source=lib-symlinks.sh
source "$DOTFILES_DIR/lib-symlinks.sh"
# Shared check_link + report helpers (issue #199) — single source of truth
# with check-codex.sh, check-antigravity.sh, and setup.sh's audit path.
# shellcheck source=lib-checks.sh
source "$DOTFILES_DIR/lib-checks.sh"
# shellcheck source=claude/scripts/retired-skill-links.sh
source "$DOTFILES_DIR/claude/scripts/retired-skill-links.sh"
# shellcheck disable=SC2088,SC2034  # display hint consumed by sourced lib-checks.sh; literal ~ intended
CHECK_MISSING_HINT="~/.claude/"

ERRORS=0
WARNINGS=0
FIXED=0
HEALED=0
TOOL_NOTES=0

# Flags:
#   --fix    auto-clean orphaned symlinks and stale backups (existing behavior)
#   --heal   auto-create MISSING links and retire exact historical FABLE document
#            and retired skill links. Creating a link requires an absent
#            destination, so it clobbers nothing and the source is guaranteed
#            present (callers only iterate existing source files). Ambiguous states (NOT LINKED regular
#            file, WRONG target, unknown orphan) stay report-only, since those can be
#            intentional divergence. `cc` passes --heal at launch so startup
#            self-heals the safe case without prompting; standalone runs stay
#            pure reporters.
FIX=0
HEAL=0
# shellcheck disable=SC2034  # HEAL consumed by sourced lib-checks.sh check_link()
for arg in "$@"; do
  case "$arg" in
    --fix)  FIX=1 ;;
    --heal) HEAL=1 ;;
  esac
done

# Report helpers (red/yellow/green) and check_link come from lib-checks.sh.

echo "Checking Claude Code config..."
echo ""

# The nolink manifest is the single source of truth (no fallback). If it's
# missing the enumerator can't tell which files to skip, so fail loudly.
if ! symlink_require_manifest "$CLAUDE_SRC"; then
  red "claude/nolink.txt missing at $CLAUDE_SRC/nolink.txt — cannot audit"
  exit 1
fi

# Reject an invalid override before any repair, including retired links (#845).
dotfiles_dev_dir "$DOTFILES_DIR" >/dev/null || exit 1

# Preserve existing audits of symlinked roots, but never heal through them.
# The decision is per destination (issue #400): a symlinked root gates only
# the links beneath it, so a symlinked ~/.claude/skills must not suppress
# retiring the top-level ~/.claude/FABLE.md link, whose own ancestors are all
# real directories. Runs before the audit-wide gate below.
heal_retired_link() {
  local dst="$1" root requested="$HEAL"
  for root in "$CLAUDE_DST" "$CLAUDE_DST/skills"; do
    # Prefix strip rather than a case glob, so a HOME containing glob
    # characters still matches its own children literally.
    if [ "${dst#"$root"/}" != "$dst" ] && [ -L "$root" ]; then
      HEAL=0
    fi
  done
  heal_retired_skill_link "$@"
  HEAL="$requested"
}
# The Codex comment harvest, removed 2026-12-22. Leftover links would fail the
# launch check.
for retired in hooks/PreMergeCodexHarvest.hook.sh scripts/harvest-codex-comments.sh \
  scripts/fleet-codex-review.sh; do
  heal_retired_link "$CLAUDE_DST/$retired" "$CLAUDE_SRC/$retired" "$CLAUDE_SRC/$retired"
done
# Hooks removed 2026-12-22. Their leftover links would fail the launch check.
for retired in PrePushStaleSHACheck.hook.ts RetroProposalsReminder.hook.sh \
  StripProjectPermissions.hook.ts; do
  heal_retired_link "$CLAUDE_DST/hooks/$retired" "$CLAUDE_SRC/hooks/$retired" \
    "$CLAUDE_SRC/hooks/$retired"
done
# Agents removed 2026-12-22. Their leftover links would fail the launch check.
for retired in code-simplifier dependency-doctor growth-strategist launch-operator package-scout \
  perf-accessibility product-strategist repo-scout sme-evals sme-mods \
  test-writer trust-safety ux-reviewer \
  sme-context sme-models sme-skills sme-workflows; do
  heal_retired_link "$CLAUDE_DST/agents/$retired.md" "$CLAUDE_SRC/agents/$retired.md" \
    "$CLAUDE_SRC/agents/$retired.md"
done
# Scripts removed 2026-12-22. Their leftover links would fail the launch check.
for retired in antigravity-review-gate.sh check-ci-efficiency.py check-deployed-orphans.sh \
  codex-review-gate.sh codex-review-schema.json common.sh fix-issues.sh full-review.sh \
  gate-lib.sh health-check.sh migrate-operator-queue.sh overnight.sh resolve-changelog.py \
  retire-stop-hook.py review-and-push.sh review-multipart.py review-receipt.py \
  test-coverage.sh; do
  heal_retired_link "$CLAUDE_DST/scripts/$retired" "$CLAUDE_SRC/scripts/$retired" \
    "$CLAUDE_SRC/scripts/$retired"
done
heal_retired_link "$CLAUDE_DST/skills/fable-mode/SKILL.md" \
  "$CLAUDE_SRC/skills/fable-mode/SKILL.md" "$CLAUDE_SRC/skills/fable-mode"
# The standalone document has no bundle; restoring its source cancels retirement.
heal_retired_link "$CLAUDE_DST/FABLE.md" "$CLAUDE_SRC/FABLE.md" "$CLAUDE_SRC/FABLE.md"
# Skills removed 2026-12-22 (their use moved to orchestrate or a built-in).
# Their leftover links would otherwise fail the launch check.
for retired in antigravity-review branch-hygiene changelog claude-server commit-push-pr \
  decompose drift-sweep fix-issue jj kickoff log-error review review-gates simplify; do
  heal_retired_link "$CLAUDE_DST/skills/$retired" "$CLAUDE_SRC/skills/$retired" \
    "$CLAUDE_SRC/skills/$retired"
  # Installs older than #592 linked each file inside a real directory.
  heal_retired_link "$CLAUDE_DST/skills/$retired/SKILL.md" \
    "$CLAUDE_SRC/skills/$retired/SKILL.md" "$CLAUDE_SRC/skills/$retired"
done

# Every enumerated link below sits under one of these roots, so a symlinked
# root still disables healing for the whole audit that follows.
for root in "$CLAUDE_DST" "$CLAUDE_DST/skills"; do
  if [ -L "$root" ]; then
    # shellcheck disable=SC2034  # HEAL is consumed by the sourced link helpers.
    HEAL=0
  fi
done

# Walk the whole claude/ tree from the shared enumerator (lib-symlinks.sh):
# top-level (nolink-filtered) → hooks → skills → agents → scripts → chrome.
# One source of truth with setup.sh's installer and audit. The executable flag
# (4th field) is unused here — this checker reports link state, not +x drift.
# Skill bundles are directory links (issue #592). A pre-#592 per-file dir holds
# only our own links, so --heal converts it (check_link then heals the MISSING
# link); without --heal it is named as legacy, not as an unknown directory.
while IFS=$'\t' read -r src dst label _flags; do
  [ -n "$src" ] || continue
  if [ "$HEAL" -eq 1 ] && [ -d "$src" ] && [ -d "$dst" ] && [ ! -L "$dst" ]; then
    # A real directory where a bundle link belongs. A concurrent --heal (two
    # panes launching cc) may be converting it right now. The migration now
    # moves the whole dir aside in one rename (issue #638), but a rival
    # running an older copy drains it in place, so any scan can land mid-drain, even
    # misjudge the directory as foreign when an entry vanishes between its -L
    # and readlink. So every such state goes through one bounded (~5s) settle
    # loop: convert it while it is legacy, wait while its listing is still
    # changing, and stop once $dst is no longer a real directory or a
    # non-legacy listing holds still across a retry (genuine foreign content,
    # left for check_link to report). Still legacy after the wait is FAILED.
    tries=0
    seen=""
    seen_set=0
    while [ -d "$dst" ] && [ ! -L "$dst" ]; do
      if symlink_is_legacy_skill_dir "$src" "$dst"; then
        symlink_migrate_legacy_skill_dir "$src" "$dst" && break
        seen_set=0
      else
        listing="$(ls -A "$dst" 2>/dev/null)"
        [ "$seen_set" -eq 1 ] && [ "$listing" = "$seen" ] && break
        seen="$listing"
        seen_set=1
      fi
      tries=$((tries + 1))
      [ "$tries" -lt 50 ] || break
      sleep 0.1
    done
    if symlink_is_legacy_skill_dir "$src" "$dst"; then
      red "FAILED  $label could not convert legacy per-file links"
      ERRORS=$((ERRORS + 1))
      continue
    fi
  elif symlink_is_legacy_skill_dir "$src" "$dst"; then
    yellow "LEGACY  $label (per-file links from before #592 — run with --heal or ./setup.sh)"
    WARNINGS=$((WARNINGS + 1))
    continue
  fi
  check_link "$src" "$dst" "$label"
done < <(symlink_enumerate "$CLAUDE_SRC" "$CLAUDE_DST")

# Check for self-links inside source skill bundles — <bundle>/<name> ->
# <bundle>. A plain `ln -s` whose destination had just become a directory
# link (a racing --heal, issue #603) drops the link inside the bundle, where
# it shows up as an untracked file in the repo and resolves recursively. It
# carries no data, so --fix removes it.
echo ""
echo "Checking for self-links in skill bundles..."
while IFS= read -r link; do
  bundle="$(dirname "$link")"
  [ "$(readlink "$link")" = "$bundle" ] || continue
  label="${link#"$CLAUDE_SRC"/}"
  if [ "$FIX" -eq 1 ]; then
    # set +e: a failed rm (read-only bundle) must not print CLEANED.
    if rm "$link" 2>/dev/null; then
      green "CLEANED  $label (removed self-link -> $bundle)"
      FIXED=$((FIXED + 1))
    else
      red "FAILED  $label could not remove self-link -> $bundle"
      ERRORS=$((ERRORS + 1))
    fi
  else
    red "SELFLINK  $label -> $bundle (link nested inside its own bundle; --fix removes it)"
    ERRORS=$((ERRORS + 1))
  fi
done < <(find "$CLAUDE_SRC/skills" -mindepth 2 -maxdepth 2 -type l 2>/dev/null)

# Legacy skill dirs that migration archived (lib-symlinks.sh, issue #638) sit
# in ~/.claude/.migrated-skill-dirs/. Every scan below skips it: its links are
# old by design and --fix must never touch it. The skip is a quoted `case`
# prefix match, never `find -path`, which would read glob characters in $HOME
# as a pattern. Everything under kept/ is reported every run: it is there
# because it changed mid-migration. A top-level entry <name>.<UTC>.<pid> is
# quiet only while it is old links into that skill's own source: a link to
# claude/skills/<name> (a rival's link the migration grabbed), or a readable
# dir whose every entry is a link to claude/skills/<name>/<same name>.
# Anything else may be the user's own work, so it is reported too.
ARCHIVE="$CLAUDE_DST/.migrated-skill-dirs"
in_archive() { case "$1" in "$ARCHIVE"|"$ARCHIVE"/*) return 0 ;; esac; return 1; }
archive_old_links() {
  local e="$1" base src x
  base="${e##*/}"
  src="$CLAUDE_SRC/skills/${base%.*.*}"
  if [ -L "$e" ]; then
    [ "$(readlink "$e")" = "$src" ]
    return
  fi
  [ -d "$e" ] && [ -r "$e" ] && [ -x "$e" ] || return 1
  for x in "$e"/* "$e"/.*; do
    case "${x##*/}" in .|..) continue ;; esac
    if [ -L "$x" ]; then
      [ "$(readlink "$x")" = "$src/${x##*/}" ] || return 1
      continue
    fi
    [ -e "$x" ] && return 1  # unmatched globs do not exist
  done
  return 0
}
# Can't see inside, so it isn't safe to delete: an archive root that is not a
# real dir this check can read and traverse hides its entries from the loop
# below (kept/ gets the same test inside the loop).
if { [ -e "$ARCHIVE" ] || [ -L "$ARCHIVE" ]; } \
  && ! { [ -d "$ARCHIVE" ] && [ ! -L "$ARCHIVE" ] && [ -r "$ARCHIVE" ] && [ -x "$ARCHIVE" ]; }; then
  yellow "KEPT    ${ARCHIVE#"$CLAUDE_DST"/} (cannot be read as a directory, so its content cannot be checked — review it, then remove it yourself)"
  WARNINGS=$((WARNINGS + 1))
fi
for entry in "$ARCHIVE"/* "$ARCHIVE"/.* "$ARCHIVE/kept"/* "$ARCHIVE/kept"/.*; do
  case "${entry##*/}" in .|..) continue ;; esac
  [ -e "$entry" ] || [ -L "$entry" ] || continue
  # kept/ is skipped (its children are audited) only as a real, readable,
  # traversable dir; a file, link or unreadable dir there is flagged.
  if [ "$entry" = "$ARCHIVE/kept" ]; then
    [ -d "$entry" ] && [ ! -L "$entry" ] && [ -r "$entry" ] && [ -x "$entry" ] && continue
  else
    case "$entry" in
      "$ARCHIVE/kept"/*) ;;  # changed mid-migration: always reported
      *) archive_old_links "$entry" && continue ;;
    esac
  fi
  yellow "KEPT    ${entry#"$CLAUDE_DST"/} (not only old links: may be your own work — review it, then remove it yourself)"
  WARNINGS=$((WARNINGS + 1))
done

# advisory_link <link> <message> — true when the two sweeps below must count
# nothing for this dangling link (#818), matched by exact path shape: Claude
# Code owns debug/latest (skipped silently), and projects/<one dir>/memory is a
# memory link left by an older setup, advisory (one [WARN]). Never deleted,
# even under --fix.
advisory_link() {
  [ "$1" = "$CLAUDE_DST/debug/latest" ] && return 0
  case "${1#"$CLAUDE_DST/projects/"}" in
    "$1" | /* | */*/*) return 1 ;;
    */memory) ;;
    *) return 1 ;;
  esac
  yellow "$2" || true
  return 0  # exempt by path shape, whether or not the warning could print
}

# Check for orphaned symlinks — symlinks in ~/.claude/ pointing into dotfiles
# whose source was removed (e.g., AgentPack.md after we stopped linking it)
echo ""
echo "Checking for orphaned symlinks..."
while IFS= read -r link; do
  in_archive "$link" && continue
  target="$(readlink "$link")"
  # Only check symlinks that point into our dotfiles repo
  if [[ "$target" == "$DOTFILES_DIR"* ]] && [ ! -e "$link" ]; then
    label="${link#"$CLAUDE_DST"/}"
    advisory_link "$link" "ORPHAN  $label -> $target (source removed from dotfiles)" && continue
    if [ "$FIX" -eq 1 ]; then
      if rm "$link" 2>/dev/null; then
        green "CLEANED  $label (removed orphaned link -> $target)"
        FIXED=$((FIXED + 1))
      else
        red "FAILED  $label could not remove orphaned link -> $target"
        ERRORS=$((ERRORS + 1))
      fi
    else
      red "ORPHAN  $label -> $target (source removed from dotfiles)"
      ERRORS=$((ERRORS + 1))
    fi
  fi
done < <(find "$CLAUDE_DST" -maxdepth 3 -type l 2>/dev/null)

# Check for broken symlinks (pointing elsewhere, not into dotfiles)
echo ""
echo "Checking for broken symlinks..."
while IFS= read -r broken; do
  # -type l plus this test, not GNU-only -xtype l: stock macOS find lacks it.
  [ -e "$broken" ] && continue
  in_archive "$broken" && continue
  target="$(readlink "$broken")"
  # Skip dotfiles-managed links (already handled above)
  [[ "$target" == "$DOTFILES_DIR"* ]] && continue
  advisory_link "$broken" "BROKEN  $broken -> $target" && continue
  red "BROKEN  $broken -> $target"
  ERRORS=$((ERRORS + 1))
done < <(find "$CLAUDE_DST" -maxdepth 3 -type l 2>/dev/null)

# Check for stale backup files created by setup.sh's link_file()
# Only flags .backup files where a working symlink exists for the original
echo ""
echo "Checking for stale backups..."
while IFS= read -r backup; do
  in_archive "$backup" && continue
  original="${backup%.backup}"
  # Only flag if the non-backup version exists and is a working symlink
  # (meaning setup.sh already replaced it successfully)
  if [ -L "$original" ] && [ -e "$original" ]; then
    # A backed-up directory (a skill dir link_file displaced, issue #592) may
    # hold the user's own work and still loads as a skill while it sits under
    # skills/. Report it; --fix never deletes a directory.
    if [ -d "$backup" ] && [ ! -L "$backup" ]; then
      yellow "STALE   $backup (backed-up directory — review and remove it yourself)"
      WARNINGS=$((WARNINGS + 1))
    elif [ "$FIX" -eq 1 ]; then
      if rm "$backup" 2>/dev/null; then
        green "CLEANED  $backup"
        FIXED=$((FIXED + 1))
      else
        red "FAILED  $backup could not be removed"
        ERRORS=$((ERRORS + 1))
      fi
    else
      yellow "STALE   $backup"
      WARNINGS=$((WARNINGS + 1))
    fi
  fi
done < <(find "$CLAUDE_DST" -maxdepth 3 -name "*.backup" 2>/dev/null)

# CLI stack the instructions mandate (issue #605; silent if all present).
# Advisory only: see check_cli_stack in lib-checks.sh.
check_cli_stack

# Branch hygiene status (silent if clean)
if [ -x "$DOTFILES_DIR/hygiene-status.sh" ]; then
  "$DOTFILES_DIR/hygiene-status.sh" --cli || true
fi

# Hook-wiring drift (silent if clean): warn when a hook file exists but isn't
# registered in settings.json — the failure mode that left every hook inert.
if [ -x "$DOTFILES_DIR/claude/scripts/check-hooks-wired.sh" ]; then
  "$DOTFILES_DIR/claude/scripts/check-hooks-wired.sh" --quiet || true
fi

# Skill-ref drift: warn when an instruction surface tells the model to run a
# skill that is missing or switched off in skillOverrides (unhedged).
if [ -x "$DOTFILES_DIR/claude/scripts/check-skill-refs.sh" ]; then
  "$DOTFILES_DIR/claude/scripts/check-skill-refs.sh" --quiet || true
fi

# Summary
echo ""
[ $HEALED -gt 0 ] && green "Self-healed $HEALED missing link(s)."
[ $TOOL_NOTES -gt 0 ] && yellow "$TOOL_NOTES CLI tool(s) missing (advisory; does not fail the check)."
if [ $ERRORS -eq 0 ] && [ $WARNINGS -eq 0 ]; then
  green "All good. Claude config is in sync."
  [ $FIXED -gt 0 ] && green "Cleaned up $FIXED item(s)."
  exit 0
else
  [ $ERRORS -gt 0 ] && red "$ERRORS error(s) found."
  [ $WARNINGS -gt 0 ] && yellow "$WARNINGS warning(s) found."
  echo ""
  echo "Run './check-claude.sh --fix' to auto-clean orphans and backups."
  echo "Run './setup.sh' to recreate missing links."
  exit 1
fi

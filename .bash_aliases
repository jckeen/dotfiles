# shellcheck shell=bash
# ~/.bash_aliases — sourced by .bashrc / .bash_profile. Not a standalone script.

# Claude Code scripts + dotfiles bin helpers on PATH. ~/.local/bin is where
# setup.sh symlinks the top-level helper scripts (gh-bootstrap.sh,
# git-hygiene.sh, …); prepend it here so the aliases that call them resolve
# even on a fresh install whose login shell hasn't already added it to PATH.
export PATH="$HOME/.local/bin:$HOME/.claude/scripts:$PATH"

# Hash the sourced contents: timestamp resolution varies across filesystems,
# and setup or pull-all can replace the file within the same clock tick.
_file_fingerprint() { cksum 2>/dev/null < "$1"; }

# Anchored to an absolute path so a later `cd` cannot redirect the reload.
if [ -n "${ZSH_VERSION:-}" ]; then
  # shellcheck disable=SC2296  # zsh's source-file expansion, evaluated only in zsh
  _BASH_ALIASES_PATH="${(%):-%N}"
else
  _BASH_ALIASES_PATH="${BASH_SOURCE[0]}"
fi
case "$_BASH_ALIASES_PATH" in /*) ;; *) _BASH_ALIASES_PATH="$PWD/$_BASH_ALIASES_PATH" ;; esac
_BASH_ALIASES_FINGERPRINT="$(_file_fingerprint "$_BASH_ALIASES_PATH")"

# Re-source this file when it changed since the shell loaded it. Succeeds only
# when a reload happened, so a launcher can re-enter itself and run the fresh
# definitions instead of the body already executing. The reload resets
# _BASH_ALIASES_FINGERPRINT, which is what stops the re-entry from repeating.
_launcher_reloaded() {
  local now
  now="$(_file_fingerprint "$_BASH_ALIASES_PATH")"
  [ -n "$now" ] && [ "$now" != "$_BASH_ALIASES_FINGERPRINT" ] || return 1
  echo "ℹ ~/.bash_aliases changed since this shell loaded it — reloading launcher definitions." >&2
  # shellcheck source=/dev/null
  source "$_BASH_ALIASES_PATH"
}

# Claude Code aliases
alias claude-server='claude remote-control --spawn worktree'
alias claude-rc='claude --remote-control'

# Detect dev directory — reads from ~/.claude/dev-dir (written by setup.sh).
# Memoized: this is called on nearly every cc/cx/agy/gh invocation, so cache the
# value after the first read instead of forking `cat` each time.
_dev_dir() {
  if [ -z "${_DEV_DIR_CACHE:-}" ]; then
    if [ -f "$HOME/.claude/dev-dir" ]; then
      _DEV_DIR_CACHE="$(cat "$HOME/.claude/dev-dir")"
    else
      _DEV_DIR_CACHE="$HOME/dev"
    fi
  fi
  printf '%s\n' "$_DEV_DIR_CACHE"
}

# Companion memory repo root (claude-memory, codex-memory, agy-memory).
# Mirrors dotfiles_dev_dir in lib-checks.sh (#701): honours an explicit
# DOTFILES_DEV_DIR without altering _dev_dir() (which locates the installed
# dotfiles checkout and project repos).
_companion_dev_dir() {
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
    _dev_dir
  fi
}

_pull_all_report() {
  printf '  %-20s  %s\n' "$1" "$2"
}

_pull_all_failure() {
  _pull_all_failures+="$1: $2"$'\n'
  _pull_all_report "$1" "$2"
}

# First error:/fatal: line of a git transcript. tail -1 hides the real
# diagnostic: an aborted --ff-only pull prints the error first and ends on
# "Updating <a>..<b>", which reads as success (issue #280).
_pull_all_git_error() {
  grep -m1 -E '^(error|fatal):' <<< "$1" || tail -1 <<< "$1"
}

# A linked worktree's own git dir (<common>/worktrees/<name>) differs from the
# repository's common dir; in every other layout — plain .git directory,
# --separate-git-dir gitfile, submodule gitfile — the two resolve to the same
# path. Both are canonicalized physically because git realpaths one and not
# the other, and a symlinked dev dir would otherwise misclassify every repo.
# Return 2 when metadata cannot be resolved; callers must not assume ordinary.
_pull_all_is_linked_worktree() {
  local repo="$1" git_dir common_dir
  local CDPATH=""
  git_dir="$(git -C "$repo" rev-parse --absolute-git-dir 2>/dev/null)" || return 2
  common_dir="$(git -C "$repo" rev-parse --git-common-dir 2>/dev/null)" || return 2
  git_dir="$(builtin cd -P -- "$repo" && builtin cd -P -- "$git_dir" && builtin pwd -P)" || return 2
  common_dir="$(builtin cd -P -- "$repo" && builtin cd -P -- "$common_dir" && builtin pwd -P)" || return 2
  [ "$git_dir" != "$common_dir" ]
}

# A negative fetch refspec can produce the same pull diagnostic as a deleted
# branch. Only the remote's successful no-match result establishes deletion.
_pull_all_upstream_deleted() {
  local repo="$1" branch remote merge_ref rc=0
  branch="$(git -C "$repo" symbolic-ref --short -q HEAD 2>/dev/null)" || return 1
  remote="$(git -C "$repo" config --get "branch.$branch.remote")" || return 1
  merge_ref="$(git -C "$repo" config --get "branch.$branch.merge")" || return 1
  [ -n "$remote" ] && [ -n "$merge_ref" ] || return 1
  git -C "$repo" ls-remote --exit-code --refs "$remote" "$merge_ref" >/dev/null 2>&1 || rc=$?
  [ "$rc" -eq 2 ]
}

# Sync a single repository (ordinary checkout or linked worktree).
# Returns 0 on success/skip, 1 on failure (recording diagnostics in _pull_all_failures).
_pull_all_sync_repo() {
  local repo="$1"
  [ -e "$repo/.git" ] || [ -L "$repo/.git" ] || return 0
  local name remote_output upstream output rc
  name="$(basename "$repo")"
  if ! output="$(git -C "$repo" rev-parse --is-inside-work-tree 2>&1)"; then
    _pull_all_failure "$name" "$(tail -1 <<< "$output")"
    return 1
  fi
  if ! remote_output="$(git -C "$repo" remote -v 2>&1)"; then
    _pull_all_failure "$name" "$(tail -1 <<< "$remote_output")"
    return 1
  fi
  [ -n "$remote_output" ] || return 0
  upstream="$(git -C "$repo" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)" \
    || upstream=""
  rc=0
  _pull_all_is_linked_worktree "$repo" || rc=$?
  if [ "$rc" -gt 1 ]; then
    _pull_all_failure "$name" "Cannot resolve Git worktree layout; not pulled"
    return 1
  fi
  if [ "$rc" -eq 0 ]; then
    rc=0
    # Detached or upstream-less linked worktrees still fetch their default
    # remote; nothing here ever moves HEAD, the index, or the files.
    output="$(git -C "$repo" fetch --prune 2>&1)" || rc=$?
    if [ "$rc" -eq 0 ]; then
      _pull_all_report "$name" \
        "Fetched only (linked worktree${upstream:+ tracking $upstream}; not pulled)"
      return 0
    else
      _pull_all_failure "$name" "$(_pull_all_git_error "$output")"
      return 1
    fi
  fi
  if [ -z "$upstream" ]; then
    _pull_all_report "$name" "No upstream branch; skipped"
    return 0
  fi
  rc=0
  # --prune: a branch deleted on origin (delete-on-merge after its PR lands)
  # leaves a stale remote-tracking ref that makes every plain pull fail with
  # "no such ref was fetched" until something prunes it — which used to be
  # only the daily git-hygiene timer, so launches failed until the next
  # morning and then silently worked again.
  output="$(git -C "$repo" pull --ff-only --prune 2>&1)" || rc=$?
  if [ "$rc" -eq 0 ]; then
    _pull_all_report "$name" "$(tail -1 <<< "$output")"
    return 0
  elif grep -q 'no such ref was fetched' <<< "$output" \
    && _pull_all_upstream_deleted "$repo"; then
    _pull_all_report "$name" \
      "Upstream branch deleted on origin ($upstream); skipped — switch to the default branch"
    return 0
  else
    _pull_all_failure "$name" "$(_pull_all_git_error "$output")"
    return 1
  fi
}

# Linked worktrees may belong to another session, so only fetch into their
# shared repository. Keep sync sequential because linked worktrees share refs
# and objects. Preserve failures for callers that continue after a failed sync.
pull-all() {
  local dev_dir
  dev_dir="$(_dev_dir)"
  _pull_all_failures=""
  if [ ! -d "$dev_dir" ]; then
    echo "Dev directory not found: $dev_dir"
    return 1
  fi
  local failed=0 repo seen already_synced companion_dev_dir companion_prefix
  local -a synced_repos=() companion_repos=()
  for repo in "$dev_dir"/*/; do
    [ -e "$repo/.git" ] || [ -L "$repo/.git" ] || continue
    synced_repos+=("$repo")
    _pull_all_sync_repo "$repo" || failed=1
  done
  if ! companion_dev_dir="$(_companion_dev_dir)"; then
    failed=1
    _pull_all_failure "DOTFILES_DEV_DIR" "Invalid DOTFILES_DEV_DIR (must be an absolute single-line path)"
  else
    companion_prefix="${companion_dev_dir%/}"
    companion_repos=(
      "$companion_prefix/claude-memory"
      "${CODEX_MEMORY_REPO:-$companion_prefix/codex-memory}"
      "${AGY_MEMORY_REPO:-$companion_prefix/agy-memory}"
    )
    for repo in "${companion_repos[@]}"; do
      while [ "$repo" != "/" ] && [ "${repo%/}" != "$repo" ]; do
        repo="${repo%/}"
      done
      [ -d "$repo" ] || continue
      [ -e "$repo/.git" ] || [ -L "$repo/.git" ] || continue
      already_synced=0
      if [ "${#synced_repos[@]}" -gt 0 ]; then
        for seen in "${synced_repos[@]}"; do
          if [ "$seen" -ef "$repo" ]; then
            already_synced=1
            break
          fi
        done
      fi
      [ "$already_synced" -eq 0 ] || continue
      synced_repos+=("$repo")
      _pull_all_sync_repo "$repo" || failed=1
    done
  fi
  return "$failed"
}

# Strict launcher health wrappers. Standalone checkers remain useful as
# reporters, while launchers treat every actionable managed-config warning as
# a stop condition. Memory publication is not a config check: when sync-memory
# refuses (no upstream, unsafe history, push failure) the session still has
# its local memory, so the launcher warns and goes on to the real health gate.
_check_claude_launch_health() {
  if ! sync-memory; then
    echo "⚠ Memory sync failed — continuing with local memory; run sync-memory after fixing the memory repo." >&2
  fi
  "$(_dev_dir)/dotfiles/check-claude.sh" --heal
}

_check_codex_launch_health() {
  "$(_dev_dir)/dotfiles/check-codex.sh" --heal --strict
}

_check_antigravity_launch_health() {
  "$(_dev_dir)/dotfiles/check-antigravity.sh" --heal --strict
}

_codex_is_resume_invocation() {
  local dev_dir
  dev_dir="$(_dev_dir)"
  if [ -n "${1:-}" ] && [[ "$1" != -* ]] && [ -d "$dev_dir/$1" ]; then
    shift
  fi

  while [ "$#" -gt 0 ]; do
    case "$1" in
      resume|fork) return 0 ;;
      --|-h|--help|-V|--version) return 1 ;;
      --image=*|-i?*) shift ;;
      --strict-config|--oss|--approve-for-me|--dangerously-bypass-approvals-and-sandbox|--dangerously-bypass-hook-trust|--search|--no-alt-screen)
        shift
        ;;
      --config=*|--enable=*|--disable=*|--remote=*|--remote-auth-token-env=*|--model=*|--local-provider=*|--profile=*|--sandbox=*|--cd=*|--add-dir=*|--ask-for-approval=*)
        shift
        ;;
      -c|-m|-p|-s|-C|-a|-i|--image|--config|--enable|--disable|--remote|--remote-auth-token-env|--model|--local-provider|--profile|--sandbox|--cd|--add-dir|--ask-for-approval)
        [ "$#" -ge 2 ] || return 1
        shift 2
        ;;
      -c?*|-m?*|-p?*|-s?*|-C?*|-a?*)
        shift
        ;;
      *) return 1 ;;
    esac
  done
  return 1
}

# Check Claude config symlinks are healthy
check-claude() {
  "$(_dev_dir)/dotfiles/check-claude.sh" "$@"
}

# Check Codex public config and private/generated state boundaries
check-codex() {
  "$(_dev_dir)/dotfiles/check-codex.sh" "$@"
}

# Commit and push any pending memory changes from last session
_memory_git() {
  local repo="$1"
  shift
  GIT_NO_REPLACE_OBJECTS=1 git -C "$repo" "$@"
}

_memory_path_is_publishable() {
  local memory_path="$1" folded sensitive_folded sensitive_pattern denied_pattern
  [[ "$memory_path" =~ ^[^/]+/memory/ ]] || return 1
  folded="$(printf '%s' "$memory_path" | tr '[:upper:]' '[:lower:]')" || return 1
  # Allow an explicit author/authors document component without weakening the
  # auth/authorization/oauth deny boundary elsewhere in the path.
  sensitive_folded="$(printf '%s' "$folded" \
    | sed -E 's#(^|/)authors?(\.[^/]*)?(/|$)#\1\2\3#g')" || return 1
  sensitive_pattern='auth|session|cache'
  denied_pattern='(^|/)(auth|sessions?|cache|logs?|credentials?|tokens?|secrets?)([^[:alnum:]/][^/]*|/|$)|(^|/)[^/]*\.env([^/]*)(/|$)|\.(key|pem)([^/]*)$|secret|credentials|token'
  [[ ! "$sensitive_folded" =~ $sensitive_pattern ]] || return 1
  [[ ! "$folded" =~ $denied_pattern ]]
}

_memory_content_is_safe() {
  local content_file="$1" scan_dir
  scan_dir="$(mktemp -d)" || return 1
  if ! (
    unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
    cd "$scan_dir" || exit 1
    gitleaks stdin --redact --exit-code 1 --no-banner \
      --ignore-gitleaks-allow --gitleaks-ignore-path /dev/null < "$content_file"
  ); then
    rm -rf "$scan_dir"
    return 1
  fi
  rm -rf "$scan_dir"
}

_memory_blob_is_safe() {
  local repo="$1" tree="$2" blob_path="$3" listing blob blob_spec
  listing="$(mktemp)" || return 1
  blob="$(mktemp)" || { rm -f "$listing"; return 1; }

  if [ "$tree" = ":" ]; then
    blob_spec=":$blob_path"
    _memory_git "$repo" ls-files --stage -z -- "$blob_path" > "$listing" || {
      rm -f "$listing" "$blob"
      return 1
    }
  else
    blob_spec="$tree:$blob_path"
    _memory_git "$repo" ls-tree -z "$tree" -- "$blob_path" > "$listing" || {
      rm -f "$listing" "$blob"
      return 1
    }
  fi

  # Deletions have no resulting blob to publish. Every other changed entry is
  # scanned as raw content, so binary patches cannot hide embedded credentials.
  if [ ! -s "$listing" ]; then
    rm -f "$listing" "$blob"
    return 0
  fi
  if ! _memory_git "$repo" cat-file blob "$blob_spec" > "$blob" \
    || ! _memory_content_is_safe "$blob"; then
    rm -f "$listing" "$blob"
    return 1
  fi
  rm -f "$listing" "$blob"
}

_memory_range_is_safe() {
  local repo="$1" upstream="$2" memory_pathspec="$3" validated_head="${4:-HEAD}"
  if ! command -v gitleaks >/dev/null 2>&1; then
    echo "  Memory sync requires gitleaks before publishing commits." >&2
    return 1
  fi

  local commits_file paths_file commit_file commit changed_path unsafe
  commits_file="$(mktemp)" || return 1
  if ! _memory_git "$repo" rev-list --reverse "$upstream".."$validated_head" > "$commits_file"; then
    rm -f "$commits_file"
    return 1
  fi

  while IFS= read -r commit; do
    [ -n "$commit" ] || continue
    commit_file="$(mktemp)" || { rm -f "$commits_file"; return 1; }
    if ! _memory_git "$repo" cat-file commit "$commit" > "$commit_file" \
      || ! _memory_content_is_safe "$commit_file"; then
      rm -f "$commit_file" "$commits_file"
      echo "  SECRET-LIKE COMMIT METADATA IN PENDING MEMORY HISTORY — refusing to push." >&2
      return 1
    fi
    rm -f "$commit_file"
    paths_file="$(mktemp)" || { rm -f "$commits_file"; return 1; }
    if ! _memory_git "$repo" diff-tree --root --no-commit-id --name-only -z -r -m "$commit" > "$paths_file"; then
      rm -f "$paths_file" "$commits_file"
      return 1
    fi
    unsafe=0
    while IFS= read -r -d '' changed_path; do
      [ -n "$changed_path" ] || continue
      if ! _memory_path_is_publishable "$changed_path"; then
        unsafe=1
        break
      fi
      if ! _memory_blob_is_safe "$repo" "$commit" "$changed_path"; then
        echo "  SECRET-LIKE CONTENT IN PENDING MEMORY COMMIT — refusing to push." >&2
        rm -f "$paths_file" "$commits_file"
        return 1
      fi
    done < "$paths_file"
    rm -f "$paths_file"
    if [ "$unsafe" -eq 1 ]; then
      echo "  Memory sync paused: commit $commit includes non-memory paths." >&2
      rm -f "$commits_file"
      return 1
    fi

  done < "$commits_file"
  rm -f "$commits_file"
}

_memory_push_upstream() {
  local repo="$1" validated_head="$2" remote="$3" merge_ref="$4" expected_upstream="$5"
  if [ "$remote" = "." ] || [[ "$merge_ref" != refs/heads/* ]] \
    || ! git check-ref-format "$merge_ref" >/dev/null 2>&1; then
    echo "  Memory sync requires a remote branch upstream." >&2
    return 1
  fi
  if ! _memory_git "$repo" merge-base --is-ancestor \
      "$expected_upstream" "$validated_head"; then
    echo "  Memory sync boundary is not an ancestor of the reviewed commit." >&2
    return 1
  fi

  # An explicit destination ref prevents push.default, remote.*.push, or a
  # configured mirror from publishing any refs outside the validated range.
  # The source is the immutable reviewed OID, never a mutable HEAD reference.
  _memory_git "$repo" -c "remote.$remote.mirror=false" -c push.followTags=false \
    push -q --force-with-lease="$merge_ref:$expected_upstream" -- \
      "$remote" "$validated_head:$merge_ref"
}

_memory_snapshot_upstream() {
  local repo="$1" branch_ref branch current_ref current_head
  branch_ref="$(_memory_git "$repo" symbolic-ref --quiet HEAD)" || return 1
  branch="${branch_ref#refs/heads/}"
  _memory_remote="$(_memory_git "$repo" config --get "branch.$branch.remote")" || return 1
  _memory_merge_ref="$(_memory_git "$repo" config --get "branch.$branch.merge")" || return 1
  _memory_upstream_oid="$(_memory_git "$repo" rev-parse "$branch@{upstream}^{commit}")" || return 1
  _memory_validated_head="$(_memory_git "$repo" rev-parse "$branch_ref^{commit}")" || return 1
  current_ref="$(_memory_git "$repo" symbolic-ref --quiet HEAD)" || return 1
  current_head="$(_memory_git "$repo" rev-parse HEAD)" || return 1
  [ "$current_ref" = "$branch_ref" ] && [ "$current_head" = "$_memory_validated_head" ]
}

sync-memory() {
  local dev_dir
  dev_dir="$(_companion_dev_dir)" || return 1
  local mem_repo="${dev_dir%/}/claude-memory"
  if [ ! -e "$mem_repo/.git" ] && [ ! -L "$mem_repo/.git" ]; then
    return 0
  fi
  if ! _memory_git "$mem_repo" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "  Claude memory path exists but is not a healthy Git worktree." >&2
    return 1
  fi

  # Claude's auto-memory contract writes only immediate-project memory trees
  # such as dev/memory and dotfiles/memory. Preferences, settings, identity,
  # auth, sessions, caches, and arbitrary repo files require an intentional
  # commit and can never ride this automatic path.
  local memory_pathspec=':(glob)*/memory/**'

  # Retry a commit whose earlier push failed even when the worktree is now
  # clean. Without this, an interrupted cross-machine sync stays local forever.
  local upstream ahead remote merge_ref validated_head
  upstream="$(git -C "$mem_repo" rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null)" || {
    echo "  Memory sync has no upstream branch; configure one before automatic sync." >&2
    return 1
  }
  _memory_snapshot_upstream "$mem_repo" || return 1
  upstream="$_memory_upstream_oid"
  remote="$_memory_remote"
  merge_ref="$_memory_merge_ref"
  validated_head="$_memory_validated_head"
  ahead="$(_memory_git "$mem_repo" rev-list --count "$upstream".."$validated_head" 2>/dev/null)" || return 1
  if [ "$ahead" -gt 0 ]; then
    _memory_range_is_safe "$mem_repo" "$upstream" "$memory_pathspec" "$validated_head" || return 1
    echo "  Publishing pending memory commit..."
    if ! _memory_push_upstream "$mem_repo" "$validated_head" "$remote" \
        "$merge_ref" "$upstream"; then
      echo "  Memory push failed; the local commit remains pending." >&2
      return 1
    fi
    echo "  Memory saved."
  fi

  local status_output
  if ! status_output="$(_memory_git "$mem_repo" -c status.showUntrackedFiles=all \
      status --porcelain --untracked-files=all -- "$memory_pathspec" 2>/dev/null)"; then
    echo "  Memory sync could not read repository status." >&2
    return 1
  fi
  [ -n "$status_output" ] || return 0

  # Never absorb or disturb work the user already staged for a separate commit.
  if ! git -C "$mem_repo" diff --cached --quiet; then
    echo "  Memory sync paused: claude-memory already has staged user work." >&2
    return 1
  fi

  echo "  Saving memory..."
  git -C "$mem_repo" add -- "$memory_pathspec" || return 1
  if git -C "$mem_repo" diff --cached --quiet; then
    return 0
  fi

  if ! command -v gitleaks >/dev/null 2>&1; then
    echo "  Memory sync requires gitleaks for staged-content scanning (run ./setup.sh)." >&2
    git -C "$mem_repo" restore --staged -- "$memory_pathspec"
    return 1
  fi

  local staged_paths staged_path
  staged_paths="$(mktemp)" || {
    git -C "$mem_repo" restore --staged -- "$memory_pathspec"
    return 1
  }
  if ! git -C "$mem_repo" diff --cached --name-only -z -- "$memory_pathspec" > "$staged_paths"; then
    rm -f "$staged_paths"
    git -C "$mem_repo" restore --staged -- "$memory_pathspec"
    return 1
  fi
  while IFS= read -r -d '' staged_path; do
    if ! _memory_path_is_publishable "$staged_path"; then
      rm -f "$staged_paths"
      echo "  SECRET-LIKE MEMORY PATH STAGED — aborting memory sync: $staged_path" >&2
      echo "  Memory file names cannot contain auth/session/cache/log/credential/token/secret words (oauth counts); rename the file." >&2
      git -C "$mem_repo" restore --staged -- "$memory_pathspec"
      return 1
    fi
    if ! _memory_blob_is_safe "$mem_repo" ":" "$staged_path"; then
      rm -f "$staged_paths"
      echo "  SECRET-LIKE MEMORY CONTENT DETECTED — aborting memory sync." >&2
      git -C "$mem_repo" restore --staged -- "$memory_pathspec"
      return 1
    fi
  done < "$staged_paths"
  rm -f "$staged_paths"

  if ! git -C "$mem_repo" commit -q --only \
      -m "auto: sync memory $(date +%Y-%m-%d)" -- "$memory_pathspec"; then
    git -C "$mem_repo" restore --staged -- "$memory_pathspec"
    echo "  Memory commit failed; nothing was pushed." >&2
    return 1
  fi
  _memory_snapshot_upstream "$mem_repo" || return 1
  upstream="$_memory_upstream_oid"
  remote="$_memory_remote"
  merge_ref="$_memory_merge_ref"
  validated_head="$_memory_validated_head"
  if ! _memory_range_is_safe "$mem_repo" "$upstream" "$memory_pathspec" "$validated_head"; then
    echo "  Memory commit stayed local because its committed history failed validation." >&2
    return 1
  fi
  if ! _memory_push_upstream "$mem_repo" "$validated_head" "$remote" \
      "$merge_ref" "$upstream"; then
    echo "  Memory push failed; the local commit remains pending." >&2
    return 1
  fi
  echo "  Memory saved."
}

# Validate critical claude-memory symlinks before launching Claude
# Fast check: just tests the 4 most important symlinks exist and aren't broken
_check_critical_symlinks() {
  local broken=0
  for f in "$HOME/.claude/settings.json" "$HOME/.claude/CLAUDE.md"; do
    if [ ! -L "$f" ]; then
      echo "WARNING: $f is not a symlink (expected symlink from claude-memory)"
      broken=1
    elif [ ! -e "$f" ]; then
      echo "WARNING: $f is a broken symlink -> $(readlink "$f")"
      broken=1
    fi
  done
  if [ "$broken" -eq 1 ]; then
    echo "Critical symlinks broken — attempting auto-repair..."
    local companion_dir=""
    companion_dir="$(_companion_dev_dir)" || companion_dir=""
    if [ -n "$companion_dir" ] && [ -f "${companion_dir%/}/claude-memory/bootstrap.sh" ]; then
      bash "${companion_dir%/}/claude-memory/bootstrap.sh" && echo "Repair complete." || echo "Repair failed — run bootstrap.sh manually."
    elif [ -f "$(_dev_dir)/dotfiles/setup.sh" ]; then
      bash "$(_dev_dir)/dotfiles/setup.sh" --repair && echo "Repair complete." || echo "Repair failed — run setup.sh --repair manually."
    else
      echo "No repair script found. Run setup.sh or bootstrap.sh manually."
    fi
  fi
}

# Shared agent preflight: resume detection, project cd, and the "Syncing repos…"
# sequence (pull-all, which only warns, then a per-tool health check, which
# blocks). Keep cc/cx/agy on this path so their machine-sync behavior cannot
# drift independently.
#   $1  — space-separated resume keywords (e.g. "--resume -r --continue -c")
#   $2  — health-check command run inside the sync block (e.g. "sync-memory")
#   $3… — the caller's original positional args ("$@")
# Runs in the caller's shell, so any `cd` persists. Communicates back through
# two globals the caller reads after the call:
#   _agent_resuming — 1 if a resume/session arg was detected (sync was skipped)
#   _agent_shifted  — 1 if $3 was a <project> dir the caller should `shift` out
#                     so it never reaches the tool as a positional prompt arg
# The dev dir is a directory of repositories, not a repository. A stray empty
# `.git` there (2026-07-17 and 2026-09-06, creator unidentified) makes Claude
# Code treat it as a repo with no HEAD. Remove it only while it is empty;
# anything else is reported and left for a human.
_dev_dir_stub_gitdir() {
  local dev_dir="$1" top
  [ -e "$dev_dir/.git" ] || [ -L "$dev_dir/.git" ] || return 0
  if top="$(git -C "$dev_dir" rev-parse --show-toplevel 2>/dev/null)" && [ "$top" -ef "$dev_dir" ]; then
    return 0
  fi
  if [ -d "$dev_dir/.git" ] && rmdir "$dev_dir/.git" 2>/dev/null; then
    echo "ℹ Removed empty stub $dev_dir/.git (the dev dir is not a repository)." >&2
  else
    echo "⚠ $dev_dir/.git exists but is not a repository — Claude Code misreads the dev dir until it is removed." >&2
  fi
}

# ~/.bash_aliases, hooks and skills are symlinks into the primary dotfiles
# checkout, so whatever branch is checked out there IS the live shell config.
# Feature work belongs in a worktree (wt-claude); the primary stays on main.
_dotfiles_branch_check() {
  local repo="$1/dotfiles" branch
  [ -e "$repo/.git" ] || return 0
  if ! branch="$(git -C "$repo" symbolic-ref --short -q HEAD 2>/dev/null)"; then
    git -C "$repo" rev-parse --verify HEAD >/dev/null 2>&1 || return 0
    branch="detached HEAD"
  fi
  case "$branch" in main|master|"") return 0 ;; esac
  echo "⚠ dotfiles checkout is on '$branch' — ~/.bash_aliases, hooks and skills follow it. Finish that work in a worktree and return $repo to main." >&2
}

_agent_preflight() {
  local resume_keys="$1" health_cmd="$2"
  shift 2

  local dev_dir
  dev_dir="$(_dev_dir)"
  _dev_dir_stub_gitdir "$dev_dir"

  # zsh does not split unquoted scalar parameters into words by default.
  local -a resume_words
  if [ -n "${ZSH_VERSION:-}" ]; then
    read -r -A resume_words <<< "$resume_keys"
  else
    read -r -a resume_words <<< "$resume_keys"
  fi

  _agent_resuming="${_agent_force_resuming:-0}"
  _agent_force_resuming=0
  local arg key arg_index=0 runtime_arg_index=1
  if [ -n "${1:-}" ] && [[ "$1" != -* ]] && [ -d "$dev_dir/$1" ]; then
    runtime_arg_index=2
  fi
  if [ "$_agent_resuming" -eq 0 ]; then
    for arg in "$@"; do
      arg_index=$((arg_index + 1))
      [ "$arg" = "--" ] && break
      for key in "${resume_words[@]}"; do
        if [[ "$key" != -* ]] && [ "$arg_index" -ne "$runtime_arg_index" ]; then
          continue
        fi
        case "$key" in
          *=) [[ "$arg" == "$key"* ]] || continue ;;
          *) [ "$arg" = "$key" ] || continue ;;
        esac
        _agent_resuming=1
        break 2
      done
    done
  fi

  # If a project name was passed, cd into it (honored even when resuming) and
  # tell the caller to shift it out.
  _agent_shifted=0
  if [ -n "${1:-}" ] && [[ "$1" != -* ]] && [ -d "$dev_dir/$1" ]; then
    cd "$dev_dir/$1" || return 1
    _agent_shifted=1
  elif [ "$_agent_resuming" -eq 0 ] && ! git rev-parse --is-inside-work-tree &>/dev/null; then
    # Not resuming and not in a git repo — default to dev directory
    cd "$dev_dir" || return 1
  fi

  if [ "$_agent_resuming" -eq 0 ] && [ "${_agent_preflight_synced:-0}" -eq 0 ]; then
    echo "Syncing repos..."
    # A repo that cannot sync is not a reason to withhold the agent: the
    # checkout is still usable, just possibly stale. The warning repeats the
    # failed repos so it stands on its own above the health output.
    if ! pull-all; then
      {
        echo "⚠ Repository sync failed — continuing with local files:"
        if [ -n "${_pull_all_failures:-}" ]; then
          sed 's/^/    /' <<< "${_pull_all_failures%$'\n'}"
        fi
        echo "  Fix the repos above and re-run pull-all; the agent starts on their current checkouts."
      } >&2
    fi
    echo ""
    if _launcher_reloaded; then
      # The caller re-enters its newly sourced definition with the original
      # arguments. Dynamic local scope carries this flag through that call.
      _agent_preflight_synced=1
      return 2
    fi
  fi
  _dotfiles_branch_check "$dev_dir"
  if ! "$health_cmd"; then
    echo "Agent health check failed — repair the reported drift before launch." >&2
    return 1
  fi
  echo ""
}

# Launch Claude, syncing everything first
# Usage: cc                — launch from current dir (defaults to ~/dev if outside a git repo)
#        cc <project>       — cd into ~/dev/<project> first, then launch
#        cc --resume        — resume a session in the current dir (skips sync for fast path)
#        cc -c / --continue — continue most recent session in current dir (skips sync)
#        cc --resume <id>   — resume a specific session id (skips sync)
# Any --resume/-r/--continue/-c in the args triggers the quick-resume path:
# no repository pulls, but memory publication and runtime health still run.
# shellcheck disable=SC2120  # args come from interactive use, not in-file callers
cc() {
  local _agent_preflight_synced="${_agent_preflight_synced:-0}" preflight_rc=0
  if _launcher_reloaded; then cc "$@"; return $?; fi
  # Quick critical symlink validation (fast — just 2 stat calls; cwd-independent,
  # so running it before the preflight cd is equivalent to running it after).
  _check_critical_symlinks

  # Shared preflight: resume detection, project cd, and the repo + memory sync.
  _agent_preflight "--resume --resume= -r --continue --continue= -c" \
    "_check_claude_launch_health" "$@" || preflight_rc=$?
  if [ "$preflight_rc" -eq 2 ]; then cc "$@"; return $?; fi
  [ "$preflight_rc" -eq 0 ] || return 1
  [ "$_agent_shifted" -eq 1 ] && shift
  local resuming="$_agent_resuming"

  # The preflight always runs --heal after any fresh repository pull (or
  # directly on resume), and propagates every remaining drift failure.

  # Heal plugin drift before the session loads its plugins — the pre-exec
  # analogue to --heal above. Because the install runs before `claude` starts,
  # the plugins take effect in the session we're about to launch (no restart).
  # Skip on resume: a resumed session can't reload plugins and we don't want a
  # network round-trip on every -r. sync-plugins.sh has a fast path that exits
  # silently when nothing is missing, so the common (no-drift) case is free.
  if [ "$resuming" -eq 0 ] && command -v claude >/dev/null 2>&1; then
    "$(_dev_dir)/dotfiles/claude/scripts/sync-plugins.sh" \
      || echo "⚠ plugin sync had failures — run claude/scripts/sync-plugins.sh" >&2
  fi

  # Preload architecture diagrams if the project has them.
  # Treated as untrusted content: requires .ai/diagrams/.trusted opt-in marker,
  # capped at 16 KB, and XML-fenced so a CLAUDE.md rule can recognize it.
  local diagram_args=()
  if [ -d ".ai/diagrams" ] && ls .ai/diagrams/*.md &>/dev/null; then
    if [ ! -f ".ai/diagrams/.trusted" ]; then
      echo "# diagram preload skipped (no .ai/diagrams/.trusted marker)" >&2
    else
      local diagrams=""
      local total_bytes=0
      local cap=16384
      local skipped_size=0
      for f in .ai/diagrams/*.md; do
        local chunk
        chunk="<untrusted_diagram source=\"$f\">"$'\n'"$(cat "$f")"$'\n'"</untrusted_diagram>"$'\n'
        total_bytes=$(( total_bytes + ${#chunk} ))
        if [ "$total_bytes" -gt "$cap" ]; then
          skipped_size=1
          break
        fi
        diagrams+="$chunk"
      done
      if [ "$skipped_size" -eq 1 ]; then
        echo "# diagram preload skipped (content exceeds ${cap}-byte cap)" >&2
      elif [ -n "$diagrams" ]; then
        diagram_args=(--append-system-prompt "$diagrams")
      fi
    fi
  fi

  # Set terminal tab color from .claude-color if present
  if [ -f ".claude-color" ]; then
    local hex
    hex=$(head -1 .claude-color | tr -d '[:space:]#')
    if [[ "$hex" =~ ^[0-9a-fA-F]{6}$ ]]; then
      local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
      # Windows Terminal tab color (OSC 9;9)
      printf '\033]9;9;rgb(%d,%d,%d)\033\\' "$r" "$g" "$b"
    fi
  fi

  # ccw: wire the profile again now that the preflight may have repaired
  # ~/.claude — an entry it restored was not there to link the first time.
  if [ -n "${_cc_profile:-}" ] && ! _link_claude_profile "$_cc_profile"; then
    printf '\033]9;9;\033\\' 2>/dev/null
    return 1
  fi

  claude --remote-control --chrome "${diagram_args[@]}" "$@"

  # Reset tab color on exit
  printf '\033]9;9;\033\\' 2>/dev/null
}

# Run cc inside a named, detachable tmux session so the Claude process outlives
# a closed Windows Terminal tab/window or a dropped SSH hop. Remote Control
# goes offline within seconds of the local process exiting, so this is what
# keeps a claude.ai/code or mobile session reachable after the terminal is
# gone. Opt-in: plain cc and wsl6 never touch tmux.
# Usage: cct                — session named after the current dir
#        cct <project>      — session named <project>, cc cds into it
#        cct <project> -c   — any further args pass straight to cc
# An existing session of that name is attached, not recreated; detach with
# Ctrl-b d, list with `tmux ls`. The login shell sources this file, so cc's
# preflight runs unchanged.
cct() {
  if ! command -v tmux >/dev/null 2>&1; then
    echo "cct: tmux not installed — run dotfiles-update (setup.sh installs it)" >&2
    return 1
  fi
  if [ -n "${TMUX:-}" ]; then
    echo "cct: already inside tmux — use cc here, or detach first (Ctrl-b d)" >&2
    return 1
  fi
  # A server that is already running keeps the config it started with, so
  # re-source the managed one before attaching or adding a session (#643).
  # list-sessions, not info: info fails when every session is detached.
  if [ -f "$HOME/.tmux.conf" ] && tmux list-sessions >/dev/null 2>&1; then
    tmux source-file "$HOME/.tmux.conf" \
      || echo "cct: could not reload ~/.tmux.conf into the running tmux server" >&2
  fi
  local name dir
  if [ -n "${1:-}" ] && [ -d "$(_dev_dir)/$1" ]; then
    name="$1"
    dir="$(_dev_dir)/$1"
  else
    name="$(basename "$PWD")"
    dir="$PWD"
  fi
  # tmux rejects '.' and ':' in session names (they're target separators).
  # The rewrite is lossy (.next and _next both become _next), so each session
  # records its project dir in CCT_DIR and a same-named session for a
  # different dir gets a numeric suffix instead of being attached by mistake.
  name="${name//[^A-Za-z0-9_-]/_}"
  local base="$name" n=2
  while tmux has-session -t "=$name" 2>/dev/null; do
    [ "$(tmux show-environment -t "=$name" CCT_DIR 2>/dev/null)" = "CCT_DIR=$dir" ] && break
    name="${base}-$n"
    n=$((n + 1))
  done

  if tmux has-session -t "=$name" 2>/dev/null; then
    echo "cct: attaching to existing session '$name'" >&2
    tmux attach-session -t "=$name"
    return
  fi

  # Keep one login shell so its startup cannot move the working directory
  # again after cc exits. Private values travel as argv; only a fixed command
  # referring to those parameters enters the interactive shell's history.
  local launch_shell="${SHELL:-/bin/bash}" arg
  local -a launch_args=()
  # tmux splits commands at terminal semicolons, or removes one backslash
  # immediately before them. Add that backslash even when one is present.
  for arg in -d -s "$name" -c "$PWD" -e "CCT_DIR=$dir" \
    "$launch_shell" -lis -- "$PWD" "$@"; do
    case "$arg" in *';') arg="${arg%;}\\;" ;; esac
    launch_args+=("$arg")
  done
  tmux new-session "${launch_args[@]}" || return 1
  tmux send-keys -t "=$name:" \
    'if cd -- "$1"; then shift; cc "$@"; fi; set --' Enter || return 1
  tmux attach-session -t "=$name"
}

# cc on a second Claude account (work), so its subscription usage is separate
# from the default login's. CLAUDE_CONFIG_DIR is Claude Code's own per-account
# switch; link-claude-profile.sh links everything that is not account-bound
# back to ~/.claude, so both accounts share settings, skills, plugins, memory
# and transcripts (a session started under cc resumes under ccw and back).
# Usage: ccw [cc args]   — the first run prompts for the second account's login
# The profile lives in ~/.claude-work; CLAUDE_WORK_CONFIG_DIR overrides it.
# An unwired profile would start without settings or hooks, so that refuses.
_link_claude_profile() {
  "$(_dev_dir)/dotfiles/claude/scripts/link-claude-profile.sh" "$1" && return 0
  echo "ccw: $1 is not fully shared with ~/.claude — fix the entries above and re-run." >&2
  return 1
}

ccw() {
  # cc reads _cc_profile through dynamic scope and re-wires before launching.
  local _cc_profile="${CLAUDE_WORK_CONFIG_DIR:-$HOME/.claude-work}"
  # Up front as well: cc's plugin sync already runs against the profile.
  _link_claude_profile "$_cc_profile" || return 1
  CLAUDE_CONFIG_DIR="$_cc_profile" cc "$@"
}

# Launch Codex with the same project-selection ergonomics as cc, but without
# touching Claude memory or ~/.claude health checks.
# Usage: cx                 — launch from current dir (defaults to ~/dev outside git)
#        cx <project>        — cd into ~/dev/<project> first, then launch
#        cx resume|fork ...  — resume/fork without repo sync
_codex_with_timeout() {
  local timeout_seconds="$1" rc started
  shift
  started=$SECONDS

  local timeout_bin
  if command -v timeout >/dev/null 2>&1; then
    timeout_bin="timeout"
  elif command -v gtimeout >/dev/null 2>&1; then
    timeout_bin="gtimeout"
  else
    return 125
  fi

  # Let timeout own the child's process group so its TERM/KILL escalation
  # reaches ordinary descendants.
  "$timeout_bin" --kill-after=1s "${timeout_seconds}s" "$@" && return 0
  rc=$?
  # GNU timeout exits 137 when its KILL escalation was needed. Normalize that
  # to the documented deadline status consumed by the launcher.
  if [ "$rc" -eq 137 ] && [ "$((SECONDS - started))" -ge "$timeout_seconds" ]; then
    return 124
  fi
  return "$rc"
}

_codex_shared_server_status() {
  local codex_home="${CODEX_HOME:-$HOME/.codex}" helper
  helper="$(_dev_dir)/dotfiles/codex/remote_control_recover.py"
  command -v python3 >/dev/null 2>&1 && [ -f "$helper" ] || return 2
  _codex_with_timeout 3 python3 "$helper" probe \
    "$codex_home/app-server-control/app-server-control.sock" >/dev/null 2>&1
}

_codex_ensure_remote_control() {
  local rc

  # Even native start can discard a live PID record after clock drift. A
  # listener can appear after a failed probe, so launches never manage daemons.
  if _codex_shared_server_status; then
    return 0
  else
    rc=$?
  fi
  if [ "$rc" -eq 3 ]; then
    echo "⚠ No Codex shared server is listening — using a local session." >&2
    # Name the home in the advice: under cxw, CODEX_HOME is gone once it returns.
    printf '  To enable Remote Control explicitly: %scodex remote-control start --json\n' \
      "${CODEX_HOME:+CODEX_HOME=$(printf '%q' "$CODEX_HOME") }" >&2
  else
    echo "⚠ Codex shared server could not be verified — leaving it untouched and using a local session." >&2
  fi
  return "$rc"
}

# Only interactive invocations without an explicit endpoint should inherit the
# host's Remote Control connection. Inspect option values and stop at `--` so
# prompts cannot accidentally change the launcher's routing.
_codex_wants_shared_remote() {
  local positional=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --) return 0 ;;
      -h|--help|-V|--version|--remote|--remote=*|--remote-auth-token-env|--remote-auth-token-env=*)
        return 1
        ;;
      --strict-config|--oss|--approve-for-me|--dangerously-bypass-approvals-and-sandbox|--dangerously-bypass-hook-trust|--search|--no-alt-screen|--last|--all|--include-non-interactive)
        shift
        ;;
      --config=*|--enable=*|--disable=*|--image=*|--model=*|--local-provider=*|--profile=*|--sandbox=*|--cd=*|--add-dir=*|--ask-for-approval=*|-c?*|-m?*|-p?*|-s?*|-C?*|-a?*|-i?*)
        shift
        ;;
      -c|-m|-p|-s|-C|-a|-i|--image|--config|--enable|--disable|--model|--local-provider|--profile|--sandbox|--cd|--add-dir|--ask-for-approval)
        [ "$#" -ge 2 ] || return 1
        shift 2
        ;;
      exec|e|review|login|logout|mcp|plugin|mcp-server|app-server|remote-control|completion|update|doctor|sandbox|debug|apply|a|queue|archive|delete|migrate-rollouts|unarchive|cloud|exec-server|features|help)
        [ "$positional" -eq 1 ] || return 1
        shift
        ;;
      -*) return 1 ;;
      *) positional=1; shift ;;
    esac
  done
  return 0
}

cx() {
  local _agent_preflight_synced="${_agent_preflight_synced:-0}" preflight_rc=0
  if _launcher_reloaded; then cx "$@"; return $?; fi
  _agent_force_resuming=0
  _codex_is_resume_invocation "$@" && _agent_force_resuming=1
  # Shared preflight: resume/fork detection, project cd, and the repo sync +
  # Codex config health check (no Claude memory or ~/.claude healing).
  _agent_preflight "" "_check_codex_launch_health" "$@" || preflight_rc=$?
  if [ "$preflight_rc" -eq 2 ]; then cx "$@"; return $?; fi
  [ "$preflight_rc" -eq 0 ] || return 1
  [ "$_agent_shifted" -eq 1 ] && shift
  # cxw: wire the work home only now, after the preflight healed ~/.codex and
  # before the bootstrap below could create its config.toml from defaults.
  # A readonly CODEX_HOME survives cxw's assignment, so check what Codex
  # will actually use rather than what cxw asked for.
  if [ -n "${_cx_profile:-}" ] && [ "${CODEX_HOME:-}" != "$_cx_profile" ]; then
    echo "cxw: CODEX_HOME is ${CODEX_HOME:-unset}, not $_cx_profile — refusing to launch on the wrong account." >&2
    return 1
  fi
  if [ -n "${_cx_profile:-}" ] \
    && ! "$(_dev_dir)/dotfiles/codex/link-codex-profile.sh" "$_cx_profile"; then
    echo "cxw: $_cx_profile is not fully set up — see the entries above." >&2
    return 1
  fi

  # Reapply portable private defaults after the repo sync without replacing the
  # machine-local config that holds project trust and integration settings.
  local codex_memory_bootstrap codex_companion_dir
  if [ -n "${CODEX_MEMORY_REPO:-}" ]; then
    codex_memory_bootstrap="$CODEX_MEMORY_REPO/bootstrap.sh"
  else
    codex_companion_dir="$(_companion_dev_dir)" || return 1
    codex_memory_bootstrap="${codex_companion_dir%/}/codex-memory/bootstrap.sh"
  fi
  if [ -f "$codex_memory_bootstrap" ] \
    && ! bash "$codex_memory_bootstrap"; then
    echo "⚠ Codex private defaults could not be applied — continuing with the existing local config." >&2
  fi

  # Reuse the opted-in shared socket without managing its daemon.
  # Pairing stays in Codex state, and failures preserve local CLI access.
  local remote_settings="${CODEX_HOME:-$HOME/.codex}/app-server-daemon/settings.json"
  local -a remote_args=()
  if _codex_wants_shared_remote "$@" && [ -f "$remote_settings" ]; then
    if ! command -v python3 >/dev/null 2>&1; then
      echo "⚠ Python not installed — skipping the shared-server attachment check." >&2
    elif python3 "$(_dev_dir)/dotfiles/codex/remote_control_enabled.py" "$remote_settings" >/dev/null 2>&1 \
      && _codex_ensure_remote_control; then
      remote_args=(--remote unix://)
    fi
  fi

  codex --strict-config "${remote_args[@]}" "$@"
}

# cx on a second ChatGPT account (work), so its Codex usage is separate from
# the default login's. CODEX_HOME is Codex's own per-account switch;
# link-codex-profile.sh links the instructions, memory files, hooks, rules,
# skills and plugins back to ~/.codex and seeds config.toml once. Sessions stay
# per account (Codex indexes them in sqlite), so resume a cxw session with cxw.
# Usage: cxw login          — sign the work account in (once)
#        cxw [cx args]      — cx on the work account
# The profile lives in ~/.codex-work; CODEX_WORK_HOME overrides it. The
# default account must be ~/.codex: a shell already pointing CODEX_HOME
# elsewhere (possibly at the work home itself) is refused, not merged.
cxw() {
  local _cx_profile="${CODEX_WORK_HOME:-$HOME/.codex-work}" active default
  if [ -n "${CODEX_HOME:-}" ]; then
    active="$(cd -P "$CODEX_HOME" 2>/dev/null && pwd -P)" || active="$CODEX_HOME"
    default="$(cd -P "$HOME/.codex" 2>/dev/null && pwd -P)" || default="$HOME/.codex"
    if [ "$active" != "$default" ]; then
      echo "cxw: CODEX_HOME is set to $CODEX_HOME; cxw pairs ~/.codex with $_cx_profile — unset CODEX_HOME and re-run." >&2
      return 1
    fi
  fi
  # cx reads _cx_profile through dynamic scope and wires it after its preflight.
  CODEX_HOME="$_cx_profile" cx "$@"
}

_agy_option_takes_value() {
  case "$1" in
    -i|--prompt-interactive|-prompt-interactive|-p|--print|-print|--prompt|-prompt|--add-dir|-add-dir|--agent|-agent|--conversation|-conversation|--effort|-effort|--input-format|-input-format|--json-schema|-json-schema|--log-file|-log-file|--mode|-mode|--model|-model|--output-format|-output-format|--print-timeout|-print-timeout|--project|-project|--settings|-settings)
      return 0
      ;;
    *) return 1 ;;
  esac
}

_agy_has_mode_arg() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --) return 1 ;;
      --mode|--mode=*|-mode|-mode=*) return 0 ;;
    esac
    if _agy_option_takes_value "$1" && [ "$#" -ge 2 ]; then
      shift 2
      continue
    fi
    shift
  done
  return 1
}

_agy_has_remote_control_arg() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --) return 1 ;;
      --remote-control|--remote-control=*|-remote-control|-remote-control=*) return 0 ;;
    esac
    if _agy_option_takes_value "$1" && [ "$#" -ge 2 ]; then
      shift 2
      continue
    fi
    shift
  done
  return 1
}

_agy_is_bool_literal() {
  case "$1" in
    true|false|TRUE|FALSE|True|False|1|0|t|f|T|F) return 0 ;;
    *) return 1 ;;
  esac
}

_agy_has_short_c_resume() {
  local dev_dir
  dev_dir="$(_dev_dir)"
  if [ -n "${1:-}" ] && [[ "$1" != -* ]] && [ -d "$dev_dir/$1" ]; then
    shift
  fi
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --) return 1 ;;
      -c=false|-c=FALSE|-c=False|-c=0|-c=f|-c=F|-c="") ;;
      -c=*) return 0 ;;
    esac
    if _agy_option_takes_value "$1" && [ "$#" -ge 2 ]; then
      shift 2
      continue
    fi
    shift
  done
  return 1
}

# Launch Antigravity with the same project-selection and sync ergonomics as
# cc/cx. `command` bypasses this function and resolves the installed agy binary.
# Usage: agy                         — launch from the current project
#        agy <project>               — cd into ~/dev/<project> first
#        agy --continue|-c           — continue without the sync preflight
#        agy -c <id>                 — resume conversation <id> (normalized to --conversation <id>)
#        agy --conversation <id>     — resume by id without the sync preflight
agy() {
  local _agent_preflight_synced="${_agent_preflight_synced:-0}" preflight_rc=0
  if _launcher_reloaded; then agy "$@"; return $?; fi
  # Utility subcommands (agy models, plugin list, update…) and help/version
  # are plain CLI calls, not workspace launches — the repo-sync + strict
  # config preflight would block them on unrelated drift (issue #277). Pass
  # them straight to the binary. Checked before project selection, so a
  # ~/dev dir named e.g. "models" cannot shadow a documented subcommand.
  case "${1:-}" in
    -h|--help|--version|agent|agents|changelog|help|install|mcp|mic-serve|models|plugin|plugins|remote-control|update)
      command agy "$@"
      return
      ;;
  esac
  _agent_force_resuming=0
  _agy_has_short_c_resume "$@" && _agent_force_resuming=1
  _agent_preflight "--continue --continue= -continue -continue= -c --conversation --conversation= -conversation -conversation=" \
    "_check_antigravity_launch_health" "$@" || preflight_rc=$?
  if [ "$preflight_rc" -eq 2 ]; then agy "$@"; return $?; fi
  [ "$preflight_rc" -eq 0 ] || return 1
  [ "$_agent_shifted" -eq 1 ] && shift

  # In agy, -c/--continue is a boolean flag ("most recent conversation") and
  # rejects a conversation ID positional argument; rewrite `-c <id>` /
  # `--continue <id>` (and `=<id>` forms) to `--conversation <id>` so cc/cx
  # resume muscle memory and handoff snippets work without error.
  local -a normalized_args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --)
        normalized_args+=("$@")
        break
        ;;
      -c|--continue|-continue)
        if [ "$#" -ge 2 ] && [ -n "$2" ] && [[ "$2" != -* ]] && ! _agy_is_bool_literal "$2"; then
          normalized_args+=(--conversation "$2")
          shift 2
          continue
        fi
        ;;
      -c=*|--continue=*|-continue=*)
        local continue_val="${1#*=}"
        if [ -n "$continue_val" ] && ! _agy_is_bool_literal "$continue_val"; then
          normalized_args+=("--conversation=$continue_val")
          shift
          continue
        fi
        ;;
    esac
    if _agy_option_takes_value "$1" && [ "$#" -ge 2 ]; then
      normalized_args+=("$1" "$2")
      shift 2
      continue
    fi
    normalized_args+=("$1")
    shift
  done
  set -- "${normalized_args[@]}"

  local agy_memory_bootstrap agy_companion_dir
  if [ -n "${AGY_MEMORY_REPO:-}" ]; then
    agy_memory_bootstrap="$AGY_MEMORY_REPO/bootstrap.sh"
  else
    agy_companion_dir="$(_companion_dev_dir)" || return 1
    agy_memory_bootstrap="${agy_companion_dir%/}/agy-memory/bootstrap.sh"
  fi
  if [ -f "$agy_memory_bootstrap" ] \
    && ! bash "$agy_memory_bootstrap"; then
    echo "⚠ Antigravity private defaults could not be applied — continuing with the existing local config." >&2
  fi

  local -a mode_args=()
  if ! _agy_has_mode_arg "$@"; then
    mode_args=(--mode auto)
  fi

  local -a rc_args=()
  if ! _agy_has_remote_control_arg "$@"; then
    rc_args=(--remote-control)
  fi

  command agy "${mode_args[@]}" "${rc_args[@]}" "$@"
}

codex-update() {
  codex update
}

# Update dotfiles: pull latest and re-run setup
dotfiles-update() {
  local dotfiles_dir
  dotfiles_dir="$(_dev_dir)/dotfiles"
  if [ ! -d "$dotfiles_dir/.git" ]; then
    echo "Dotfiles repo not found at $dotfiles_dir"
    return 1
  fi
  echo "Pulling latest dotfiles..."
  git -C "$dotfiles_dir" pull --ff-only || { echo "Pull failed — resolve manually."; return 1; }
  echo "Re-running setup..."
  bash "$dotfiles_dir/setup.sh"
}

# ─── gh wrapper: auto-bootstrap auto-hygiene on new repos ────────────
# Wraps `gh repo create` and `gh repo clone` so the canonical 8 auto-hygiene
# settings (delete-branch-on-merge, allow-auto-merge, squash-only, etc.) are
# applied the moment a new repo touches your filesystem. Pass-through for all
# other gh subcommands.
gh() {
  local bootstrap
  bootstrap="$(_dev_dir)/dotfiles/gh-bootstrap.sh"
  case "${1:-}" in
    repo)
      case "${2:-}" in
        create)
          command gh "$@" || return $?
          # Determine the slug from args; --source means a local path with origin remote
          local slug=""
          local i=0 a
          for a in "$@"; do
            i=$((i+1))
            if [[ "$i" -ge 3 && "$a" != -* && "$a" != "--"* ]]; then
              slug="$a"; break
            fi
          done
          if [[ -z "$slug" ]]; then
            slug="$(command gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
          fi
          [[ -n "$slug" && -x "$bootstrap" ]] && "$bootstrap" "$slug" || true
          ;;
        clone)
          command gh "$@" || return $?
          # Last positional arg without a leading dash is the dest dir or slug
          local dest=""
          local a
          for a in "$@"; do
            [[ "$a" != -* ]] && dest="$a"
          done
          local target_slug="$dest"
          if [[ -d "$dest" ]]; then
            target_slug="$(git -C "$dest" remote get-url origin 2>/dev/null | sed -E 's|.*[:/]([^/:]+/[^/]+)\.git$|\1|; s|.*[:/]([^/:]+/[^/]+)$|\1|')"
          fi
          [[ -n "$target_slug" && -x "$bootstrap" ]] && "$bootstrap" "$target_slug" || true
          ;;
        *) command gh "$@" ;;
      esac
      ;;
    *) command gh "$@" ;;
  esac
}

# ─── Git worktree shortcuts (Boris's #1 productivity tip) ────────────
# Quick jump to worktrees: za, zb, zc, zd, ze
# Create them with: git worktree add ../project-a -b feature-a
alias za='cd ../$(basename "$PWD")-a 2>/dev/null || echo "Worktree -a not found. Create with: git worktree add ../$(basename "$PWD")-a -b branch-name"'
alias zb='cd ../$(basename "$PWD")-b 2>/dev/null || echo "Worktree -b not found. Create with: git worktree add ../$(basename "$PWD")-b -b branch-name"'
alias zc='cd ../$(basename "$PWD")-c 2>/dev/null || echo "Worktree -c not found. Create with: git worktree add ../$(basename "$PWD")-c -b branch-name"'
alias zd='cd ../$(basename "$PWD")-d 2>/dev/null || echo "Worktree -d not found. Create with: git worktree add ../$(basename "$PWD")-d -b branch-name"'
alias ze='cd ../$(basename "$PWD")-e 2>/dev/null || echo "Worktree -e not found. Create with: git worktree add ../$(basename "$PWD")-e -b branch-name"'
alias z0='cd "$(git rev-parse --show-toplevel 2>/dev/null)" || echo "Not in a git repo"'

# Worktree management
alias gwl='git worktree list'
alias gwa='git worktree add'
alias gwr='git worktree remove'

# Quick Claude in a new worktree (uses cc for full sync + tab color)
wt-claude() {
  local name="${1:?Usage: wt-claude <name> [branch]}"
  local branch="${2:-$name}"
  local base
  base="$(git rev-parse --show-toplevel)"
  local wt_path="${base}-${name}"
  if [ ! -d "$wt_path" ]; then
    git worktree add "$wt_path" -b "$branch" 2>/dev/null || git worktree add "$wt_path" "$branch"
  fi
  echo "Starting Claude in worktree: $wt_path"
  (cd "$wt_path" && cc)
}

# ─── Multi-session: Windows Terminal integration ───────────────────
# These commands let you spin up Claude sessions in new panes/tabs
# without leaving your current terminal. Requires Windows Terminal (wt.exe).

# List available projects in your dev directory
projects() {
  local dev_dir
  dev_dir="$(_dev_dir)"
  echo "Projects in $dev_dir:"
  for repo in "$dev_dir"/*/; do
    [ -d "$repo/.git" ] && printf "  %s\n" "$(basename "$repo")"
  done
}

# Reject project names that aren't a plain slug before they reach wt.exe/wsl.exe
# — mirrors the PowerShell helper's Test-SafeProjectName. Blocks path traversal
# (../) and shell-metacharacter names even though the value is passed as a
# positional arg.
_valid_project_name() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# Open project in a new split pane
# Usage: cc-pane <project>        (vertical split, default)
#        cc-pane <project> -H     (horizontal split)
cc-pane() {
  if ! command -v wt.exe &>/dev/null; then
    echo "wt.exe not found — requires Windows Terminal on WSL"
    return 1
  fi
  local project="$1"
  local split_flag="${2:--V}"
  if [ -z "$project" ]; then
    echo "Usage: cc-pane <project> [-H|-V]"
    echo ""
    projects
    return 1
  fi
  if ! _valid_project_name "$project"; then
    echo "Invalid project name: $project"
    return 1
  fi
  local dev_dir
  dev_dir="$(_dev_dir)"
  if [ ! -d "$dev_dir/$project" ]; then
    echo "Project not found: $dev_dir/$project"
    echo ""
    projects
    return 1
  fi
  wt.exe -w 0 sp "$split_flag" -- wsl.exe bash -ic 'cc "$1"' _ "$project"
}

# Open project in a new Windows Terminal tab
cc-tab() {
  if ! command -v wt.exe &>/dev/null; then
    echo "wt.exe not found — requires Windows Terminal on WSL"
    return 1
  fi
  local project="$1"
  if [ -z "$project" ]; then
    echo "Usage: cc-tab <project>"
    echo ""
    projects
    return 1
  fi
  if ! _valid_project_name "$project"; then
    echo "Invalid project name: $project"
    return 1
  fi
  local dev_dir
  dev_dir="$(_dev_dir)"
  if [ ! -d "$dev_dir/$project" ]; then
    echo "Project not found: $dev_dir/$project"
    echo ""
    projects
    return 1
  fi
  wt.exe -w 0 nt -- wsl.exe bash -ic 'cc "$1"' _ "$project"
}

# Open multiple projects, each in its own tab
# Usage: cc-multi dotfiles beacon stringer
cc-multi() {
  if [ $# -eq 0 ]; then
    echo "Usage: cc-multi <project1> <project2> ..."
    echo ""
    projects
    return 1
  fi
  for project in "$@"; do
    cc-tab "$project"
  done
}

# Show active Claude sessions and their working directories.
# pgrep -x matches the claude binary by exact process name — the old
# "node.*claude" pattern matched plugin broker processes (paths containing
# .claude/) instead of the actual sessions now that claude ships native.
sessions() {
  local found=0
  while IFS= read -r pid; do
    local cwd
    cwd=$(readlink -f "/proc/$pid/cwd" 2>/dev/null) || continue
    if [ $found -eq 0 ]; then
      echo "Active Claude sessions:"
      echo "────────────────────────────────────────"
      found=1
    fi
    printf "  PID %-7s  %s\n" "$pid" "$cwd"
  done < <(pgrep -x claude 2>/dev/null)
  [ $found -eq 0 ] && echo "No active Claude sessions"
}

# Claude session spend summary. Data: one tiny TSV per session under
# ~/.claude/ledger/ (date, project, cost USD, minutes), written by
# statusline.sh as sessions run. `ledger` shows per-day/project totals;
# `ledger --prune` drops entries older than 90 days.
ledger() {
  local dir="$HOME/.claude/ledger"
  [ -d "$dir" ] && compgen -G "$dir/*.tsv" >/dev/null || { echo "No ledger data yet — it accrues as sessions run."; return 0; }
  if [ "${1:-}" = "--prune" ]; then
    find "$dir" -name '*.tsv' -mtime +90 -delete
    echo "Pruned ledger entries older than 90 days."
    return 0
  fi
  awk -F'\t' '{ key = $1 "  " $2; cost[key] += $3; mins[key] += $4 }
    END { for (k in cost) printf "  %s  $%.2f  (%d min)\n", k, cost[k], mins[k] }' \
    "$dir"/*.tsv | sort
  awk -F'\t' '{ total += $3 } END { printf "  ─────\n  Total: $%.2f across %d sessions\n", total, NR }' "$dir"/*.tsv
}

# WSL: open URLs in Windows Chrome
export BROWSER="/mnt/c/Program Files/Google/Chrome/Application/chrome.exe"
# WSL: force-enable Claude in Chrome
export CLAUDE_CODE_ENABLE_CFC=1
# Extend prompt cache TTL from 5m to 1h (v2.1.108+) for long agent sessions
export ENABLE_PROMPT_CACHING_1H=1

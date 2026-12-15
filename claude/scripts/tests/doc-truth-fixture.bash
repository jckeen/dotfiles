# shellcheck shell=bash

new_repo() {
  local capture allocated allocation_status || builtin exit 1
  # Refuse a read-only or reference variable, and discard attributes that
  # could otherwise reinterpret the name returned by mktemp.
  if builtin test -R R 2>/dev/null || ! builtin unset -v R || builtin declare -p R >/dev/null 2>&1; then
    builtin printf 'FAIL - cannot reset the doc-truth fixture path variable\n' >&2
    builtin exit 1
  fi

  # Keep mktemp's status even if it prints a path and fails. The trailer
  # also distinguishes a failed command-substitution pipe from empty output.
  if ! capture="$(mktemp -d; builtin printf '\n%d.' "$?")" ||
    [[ "$capture" != *$'\n'[0-9]*. ]]; then
    builtin printf 'FAIL - cannot capture doc-truth fixture allocation\n' >&2
    builtin exit 1
  fi
  allocation_status="${capture##*$'\n'}"
  allocated="${capture%$'\n'*}"
  allocated="${allocated%$'\n'}"
  if [[ "$allocation_status" != '0.' || -z "$allocated" || ! -d "$allocated" ||
      -L "$allocated" || ! -r "$allocated" || ! -w "$allocated" || ! -x "$allocated" ]] || ! (
    # A fresh mktemp directory is empty, including hidden entries.
    set +f
    builtin unset GLOBIGNORE || exit 1
    shopt -u failglob || exit 1
    shopt -s dotglob nullglob || exit 1
    set -- "$allocated"/*
    [ "$#" -eq 0 ]
  ); then
    builtin printf 'FAIL - cannot allocate doc-truth fixture (allocator reported %q)\n' "$allocated" >&2
    builtin exit 1
  fi

  R="$allocated"
  if ! git -C "$R" init -q; then
    builtin printf 'FAIL - cannot initialize doc-truth fixture at %q\n' "$R" >&2
    builtin exit 1
  fi
}

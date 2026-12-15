#!/usr/bin/env bash
# Substitutes used only inside the disposable review-fixture failure probe.
set -eu

if [[ -f "$PROBE_STATE/fault" ]]; then
  printf '%s\0' "${0##*/}" "$@" >> "$PROBE_STATE/late"
  exit 96
fi

fail_if_selected() {
  local point="$1"
  shift
  [[ "$PROBE_POINT" == "$point" ]] || return 0
  printf '%s\0' "$point" "$PROBE_ROOT/fixture 1 [keep]" "$@" > "$PROBE_STATE/fault"
  printf 'Injected fixture failure: %s\n' "$point" >&2 || :
  exit 73
}

private_path() {
  case "$1" in
    "$PROBE_ROOT/"*) ;;
    *) exit 96 ;;
  esac
  case "$1/" in */../*) exit 96 ;; esac
}

fixture_root() {
  printf '%s/fixture %s [keep]' "$PROBE_ROOT" "$1"
}

read_lane() {
  {
    IFS= read -r -d '' kind && IFS= read -r -d '' lane && IFS= read -r -d '' seed &&
      IFS= read -r -d '' origin && IFS= read -r -d '' extra
  } < "$PROBE_STATE/lane"
  roots=("$lane" "$seed" "$origin")
  if [[ -n "$extra" ]]; then roots+=("$extra"); fi
}

case "${0##*/}" in
  mktemp)
    [[ "$#" == 1 && "$1" == -d ]] || exit 96
    count=$(< "$PROBE_STATE/count")
    count=$((count + 1))
    path=$(fixture_root "$count")
    "$PROBE_MKDIR" "$path"
    printf '%s\n' "$path" > "$path/.probe-sentinel"
    printf '%s\n' "$count" > "$PROBE_STATE/count"
    printf '%s\n' "$path"
    ;;
  git)
    [[ "$#" -ge 3 && "$1" == -C ]] || exit 96
    path="$2"
    private_path "$path"
    shift 2
    case "$1" in
      init)
        case "${path##*/}" in
          repo) fail_if_selected sibling-init "${path%/*}" ;;
          $'repo\n') fail_if_selected newline-init "${path%/*}" ;;
          *)
            if [[ " $* " == *' --bare '* ]]; then
              count=$(< "$PROBE_STATE/count")
              lane=$(fixture_root "$((count - 2))")
              seed=$(fixture_root "$((count - 1))")
              extra=$(< "$PROBE_STATE/extra")
              kind=$(< "$PROBE_STATE/phase")
              if [[ "$kind" == after-services ]]; then
                # The inherited-worktree sentinel is allocated immediately
                # before the lane's three roots and already contains keep.txt.
                candidate=$(fixture_root "$((count - 3))")
                if [[ -f "$candidate/keep.txt" && ! -L "$candidate/keep.txt" ]]; then
                  extra=$candidate
                  kind=sentinel
                  printf '%s\n' "$extra" > "$PROBE_STATE/extra"
                  printf '%s\n' "$kind" > "$PROBE_STATE/phase"
                fi
              fi
              roots=("$lane" "$seed" "$path")
              if [[ -n "$extra" ]]; then
                roots+=("$extra")
              fi
              printf '%s\0' "$kind" "$lane" "$seed" "$path" "$extra" > "$PROBE_STATE/lane"
              fail_if_selected "$kind-bare" "${roots[@]}"
            elif [[ -s "$PROBE_STATE/lane" ]]; then
              read_lane
              [[ "$path" == "$seed" ]] || exit 96
              fail_if_selected "$kind-seed" "${roots[@]}"
            else
              previous=$(< "$PROBE_STATE/ordinary")
              if [[ -n "$previous" ]]; then
                fail_if_selected alternate "$previous" "$path"
              else
                fail_if_selected ordinary "$path"
                printf '%s\n' "$path" > "$PROBE_STATE/ordinary"
              fi
            fi
            ;;
        esac
        ;;
      remote)
        if [[ "$#" == 4 && "$2" == add && "$3" == origin && -s "$PROBE_STATE/lane" ]]; then
          read_lane
          [[ "$path" == "$seed" && "$4" == "$origin" ]] || exit 96
          fail_if_selected "$kind-remote" "${roots[@]}"
        fi
        ;;
    esac
    ;;
  mkdir)
    services_home=
    for path in "$@"; do
      [[ "$path" == -p ]] && continue
      private_path "$path"
      case "${path##*/}" in
        repo) fail_if_selected sibling-mkdir "${path%/*}" ;;
        $'repo\n') fail_if_selected newline-mkdir "${path%/*}" ;;
        dotfiles) services_home="${path%/*}" ;;
      esac
    done
    "$PROBE_MKDIR" "$@"
    if [[ -n "$services_home" ]]; then
      [[ $(< "$PROBE_STATE/phase") == plain ]] || exit 96
      printf '%s\n' "$services_home" > "$PROBE_STATE/extra"
      printf 'services\n' > "$PROBE_STATE/phase"
    fi
    ;;
  rm)
    printf '%s\0' "$@" >> "$PROBE_STATE/removals"
    # This exact recorder reset is needed by the fixture's own write tests.
    # All recursive cleanup requests are recording-only.
    if [[ "$#" == 2 && "$1" == -f && "${2##*/}" == gates.log ]]; then
      private_path "$2"
      [[ ! -L "$2" && -f "$2" ]] || exit 96
      "$PROBE_RM" -f -- "$2"
    fi
    # Record exact optional-root cleanup requests without deleting the roots.
    if [[ "$#" == 2 && "$1" == -rf && "$2" == "$(< "$PROBE_STATE/extra")" ]]; then
      case "$(< "$PROBE_STATE/phase")" in
        services) printf 'after-services\n' > "$PROBE_STATE/phase" ;;
        sentinel) printf 'after-sentinel\n' > "$PROBE_STATE/phase" ;;
        *) exit 96 ;;
      esac
      : > "$PROBE_STATE/extra"
    fi
    : > "$PROBE_STATE/ordinary"
    : > "$PROBE_STATE/lane"
    ;;
  review-and-push.sh)
    printf '%s\0' "$@" >> "$PROBE_STATE/wrapper"
    : > "$PROBE_STATE/ordinary"
    : > "$PROBE_STATE/lane"
    exit 1
    ;;
  *) exit 96 ;;
esac

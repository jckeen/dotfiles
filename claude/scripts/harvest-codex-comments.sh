#!/usr/bin/env bash
# harvest-codex-comments.sh — capture GitHub Codex-bot (chatgpt-codex-connector[bot])
# PR review comments as tracked GitHub issues, so the bot's asynchronous findings
# aren't lost when a PR merges before or without them being read.
#
# The local Codex gate (codex-review-gate.sh) and the GitHub Codex bot are two
# different reviewers with different context, so the bot surfaces things the local
# gate doesn't — but it comments server-side, ~1-2 min after the PR opens, which is
# easy to merge past. This turns those comments into issues (the fleet's tracker).
#
# One issue per PR (#556), titled `Codex review of #<n>: <PR title>`: a checklist
# with one item per bot comment — priority badge, path:line, link, and the FULL
# comment body quoted. The issue is the finding list, not the work item; promote
# an individual item to its own issue only when it needs separate tracking.
#
# Dedup is two-level, both against one REST prefetch of every issue body:
#   - outer, by PR: the `codex-review-pr:<repo>#<n>` marker finds the PR's
#     newest consolidated issue in any state. When it exists, NEW comments are
#     appended to its body (a closed one is reopened, since the new items are
#     unread). The body is re-read right before the edit, so ticked boxes are
#     kept and a comment a concurrent run appended meanwhile is not added
#     twice. Items that would push a body past GitHub's size limit go to a
#     `(continued)` issue carrying the same PR marker.
#   - inner, by comment: each item carries `codex-comment-id:<repo>#<n>:<id>`, so
#     a comment already tracked — in the consolidated issue or in a legacy
#     one-issue-per-comment issue — is never added twice.
# Appending edits the body rather than adding an issue comment because the
# prefetch reads bodies only: an id left in a comment would be invisible to the
# next run's dedup, and the item would be re-appended every run.
#
# An issue whose items touch the Codex gate's own instruction surface also gets
# the `instruction-surface` label (#557); see gate_codex_instruction_surface.
#
# Obsolete comments are skipped (#159): outdated anchors are detected via REST;
# resolved threads via a best-effort GraphQL call that degrades to "keep" when
# GraphQL is blocked (REST is the only hard dependency — see dedup note below).
#
# Callers, one logic, idempotent against each other through the dedup above:
#   - .github/workflows/harvest-codex-comments.yml, under GITHUB_TOKEN, for
#     merged same-repo PRs: once at close (#555), and again on every review
#     the bot submits after the merge (#617), so comments that land after a
#     fast auto-merge append to the same issue.
#   - PreMergeCodexHarvest.hook.sh — in-session, warn-only, at `gh pr merge`
#     time. Under `--auto` it runs before the bot has reviewed, so it usually
#     finds nothing and says the close-time harvest will file it.
#
# Usage:
#   harvest-codex-comments.sh [--pr N] [--repo owner/name] [--dry-run] [--quiet]
#     --pr N       specific PR (default: the current branch's open PR)
#     --repo slug  owner/name (default: the current repo)
#     --dry-run    print what would be filed or appended; write nothing
#     --quiet      suppress the "nothing to harvest" success line
#
# Exit: always 0 (informational — never blocks a caller). Degrades silently when
# gh, a repo, or a PR is absent.

set -uo pipefail

# Use the physical parent of the invoked script, including when a directory
# link is followed by "..". Prefix relative paths to protect leading dashes.
unset CDPATH
script_path="${BASH_SOURCE[0]}"
case "$script_path" in /*) ;; *) script_path="./$script_path" ;; esac
if ! SCRIPT_DIR="$(cd -P -- "${script_path%/*}/" && pwd -P && printf .)"; then
  echo "harvest-codex-comments: could not locate the script directory — skipping." >&2
  exit 0
fi
SCRIPT_DIR=${SCRIPT_DIR%$'\n.'}
# A sourced exit bypasses the caller's status check. Keep the workflow's
# warning armed until the trusted library has supplied the required function.
trap 'echo "harvest-codex-comments: could not load gate-lib.sh beside this script — skipping." >&2; exit 0' EXIT
[[ -f "$SCRIPT_DIR/gate-lib.sh" && -r "$SCRIPT_DIR/gate-lib.sh" ]] || exit 0
unset -f gate_codex_instruction_surface gate_issue_prefetch || exit 0
# A conditional source would mask a failed setup command followed by success.
set -e
# shellcheck source=gate-lib.sh
. "$SCRIPT_DIR/gate-lib.sh"
# A library can turn off errexit before returning a failure.
case $? in 0) ;; *) exit 0 ;; esac
set +e
declare -F gate_issue_prefetch >/dev/null || exit 0
trap - EXIT

BOT="chatgpt-codex-connector[bot]"
PR=""
REPO=""
DRY_RUN=false
QUIET=false

# GitHub rejects an issue body over 65536 characters, so no body this script
# writes exceeds this budget (an append counts the existing body too). An item
# that does not fit whole drops its quoted text and keeps badge, location, link
# and marker, so dedup stays exact and the full text is one click away; items
# that fit in neither form go to a continuation issue with the same PR marker.
# HARVEST_BODY_BUDGET overrides it for the tests only.
BODY_BUDGET="${HARVEST_BODY_BUDGET:-60000}"
[[ "$BODY_BUDGET" =~ ^[0-9]+$ ]] || BODY_BUDGET=60000

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pr)      PR="${2:-}"; shift 2 ;;
    --repo)    REPO="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --quiet)   QUIET=true; shift ;;
    -h|--help) awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; exit 0 ;;
    *)         echo "harvest-codex-comments: unknown arg: $1" >&2; exit 0 ;;  # never hard-fail a caller
  esac
done

note()  { [[ "$QUIET" == "true" ]] || echo "$*"; }
warn()  { echo "$*" >&2; }

command -v gh >/dev/null 2>&1 || { warn "harvest-codex-comments: gh not found — skipping."; exit 0; }

# Resolve repo + PR from context when not given.
if [[ -z "$REPO" ]]; then
  REPO="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || true)"
fi
[[ -z "$REPO" ]] && { warn "harvest-codex-comments: no repo context — skipping."; exit 0; }

if [[ -z "$PR" ]]; then
  PR="$(gh pr view --json number --jq .number 2>/dev/null || true)"
fi
[[ -z "$PR" ]] && { note "harvest-codex-comments: no PR for current branch — nothing to harvest."; exit 0; }
# PR goes into markers and an API path; anything but digits is a caller error.
[[ "$PR" =~ ^[0-9]+$ ]] || { warn "harvest-codex-comments: --pr must be a number, got '$PR' — skipping."; exit 0; }

# Fetch the bot's inline review comments. jq selects only the bot's, emitting one
# TSV record per comment: id, path, display path, line, freshness and base64 body
# (last, so an empty body cannot shift a field) — the full text survives
# newlines and tabs and is decoded per item below.
#
# Freshness: an "outdated" comment is one whose anchor no longer exists in the
# current head diff — the code it flagged was already changed, so filing an issue
# for it would track a fixed problem (#159). REST signals for that: the docs say
# `position` goes null, but empirically GitHub may instead re-anchor `commit_id`
# to the new head and null out `line` (keeping `original_line`), so we treat
# either as outdated. `position` and `line` are legitimately null on file-level
# comments (subject_type "file"), so those are exempt from both signals.
# A failed fetch is reported, never mistaken for "no comments": the close-time
# workflow fails its run on the "could not" wording.
# Validate all pages before processing any comments. Keep the lossless TSV
# path for the shared classifier and sanitize only the displayed location.
# GitHub requires user but permits explicit null (no attributable author).
# Only ignore such records after checking the same fields as for named users.
if ! rows="$(
  gh api "repos/$REPO/pulls/$PR/comments" --paginate 2>/dev/null |
    jq -sr --arg bot "$BOT" '
      def positive_integer: type == "number" and (tostring | test("^[1-9][0-9]*$"));
      def valid_comment:
        type == "object" and has("user") and
        (.user == null or (.user | type == "object" and
          (.login | type == "string" and length > 0 and (test("[[:space:][:cntrl:]\ufffd]") | not)))) and
        (.id | positive_integer) and
        (.path | type == "string" and length > 0 and index("\u0000") == null and index("\ufffd") == null) and
        (.body | type == "string" and index("\u0000") == null) and
        (has("subject_type") == false or .subject_type == "line" or .subject_type == "file") and
        (.subject_type == "file" or (has("line") and has("position"))) and
        all(.line, .original_line, .position; . == null or positive_integer);
      if length == 0 or any(.[]; type != "array") then error("invalid page")
      elif all(.[][]; valid_comment) then . else error("invalid comment") end
      | (.[][] | select(.user.login == $bot)
        | [ (.id|tostring), .path,
            (.path | gsub("[\t\r\n]"; " ")),
            ((.line // .original_line // 0)|tostring),
            (if (.subject_type // "line") == "file" then "current"
             elif (.position == null) or (.line == null) then "outdated"
             else "current" end),
            ((.body // "") | @base64)
          ] | @tsv), "end"' 2>/dev/null
)"; then
  warn "harvest-codex-comments: could not fetch or decode the review comments of $REPO#$PR — nothing harvested."
  exit 0
fi
COMMENTS=()
row=""
while IFS= read -r row; do
  [[ "$row" == end ]] && break
  COMMENTS+=("$row")
done <<<"$rows"
if [[ "${row:-}" != end ]]; then
  warn "harvest-codex-comments: could not read the complete review comments — nothing harvested."
  exit 0
fi
if [[ "${#COMMENTS[@]}" -eq 0 ]]; then
  note "harvest-codex-comments: no $BOT comments on $REPO#$PR."
  exit 0
fi

note "harvest-codex-comments: $REPO#$PR — ${#COMMENTS[@]} Codex-bot comment(s)."
skipped=0 obsolete=0

# Pre-fetch existing issues ONCE for dedup, through the shared gate-lib
# mechanism (gate_issue_prefetch) that the review gate's low-finding feed also
# uses: one REST call, one in-memory index, one place to fix. The REST-only
# rationale lives with it — `gh issue list --search` and `gh issue create` go
# through GitHub's GraphQL API, which egress-restricted proxies (e.g. Claude
# Cloud routine sandboxes) block. The index rows are
# "number<TAB>state<TAB>state_reason<TAB>body".
#
# Require this call to supply the index, including a legitimate empty one.
trap 'warn "harvest-codex-comments: could not pre-fetch existing issues — nothing harvested."; exit 0' EXIT
if ! unset GATE_ISSUE_INDEX || ! gate_issue_prefetch "$REPO" || [[ -z "${GATE_ISSUE_INDEX+x}" ]]; then
  exit 0
fi
trap - EXIT
existing_bodies="$GATE_ISSUE_INDEX"

# Markers include the closing ` -->`, so `#1` never matches `#12` and comment
# 123 never matches 1234.
pr_marker="<!-- codex-review-pr:${REPO}#${PR} -->"
# The index is newest-first, so the first match is the issue appends go to;
# PR_ISSUES keeps every match (continuations included) for label repair.
existing_num="" existing_state="" PR_ISSUES=()
while IFS=$'\t' read -r num state _reason ibody_row; do
  if [[ "$ibody_row" == *"$pr_marker"* ]]; then
    PR_ISSUES+=("$num")
    [[ -z "$existing_num" ]] && existing_num="$num" existing_state="$state"
  fi
done <<<"$existing_bodies"

# Best-effort resolved-thread check (#159). Thread resolution (isResolved) is
# NOT exposed by REST — only by GraphQL, which egress-restricted proxies (the
# Claude Cloud routine sandbox) block. So this is strictly optional: when the
# call fails or returns nothing, resolved_ids stays empty and every comment is
# treated as unresolved, exactly as before. Never make this path required.
# shellcheck disable=SC2016  # $owner/$name/$pr are GraphQL variables, not shell
resolved_ids="$(gh api graphql \
  -f query='query($owner:String!,$name:String!,$pr:Int!){
      repository(owner:$owner,name:$name){
        pullRequest(number:$pr){
          reviewThreads(first:100){
            nodes{ isResolved comments(first:50){ nodes{ databaseId } } } } } } }' \
  -f owner="${REPO%%/*}" -f name="${REPO##*/}" -F pr="$PR" \
  --jq '.data.repository.pullRequest.reviewThreads.nodes[]
        | select(.isResolved) | .comments.nodes[].databaseId' 2>/dev/null || true)"

IT_FULL=() IT_COMPACT=() IT_MARKER=() new_count=0 surface_any=false
trap 'warn "harvest-codex-comments: could not classify comments — nothing harvested."; exit 0' EXIT
for rec in "${COMMENTS[@]}"; do
  IFS=$'\t' read -r cid policy_path path line fresh b64 <<<"$rec"
  [[ -z "${cid:-}" ]] && continue

  marker="<!-- codex-comment-id:${REPO}#${PR}:${cid} -->"
  tracked=false
  [[ "$existing_bodies" == *"$marker"* ]] && tracked=true

  # Classified before the obsolete skips below, so a tracked comment whose label
  # failed to apply on an earlier run is repaired on the next one (ensure_labels
  # below) even after it goes outdated or resolved. An untracked comment counts
  # only once it survives those skips: an obsolete one is never filed.
  surface=false
  # A partial install with an old library still routes findings to human review.
  if ! declare -F gate_codex_instruction_surface >/dev/null ||
     gate_codex_instruction_surface "$policy_path" || [[ $? != 1 ]]; then
    surface=true
  fi
  [[ "$surface" == true && "$tracked" == true ]] && surface_any=true

  # Skip obsolete comments: outdated anchors (REST signal, computed above) and
  # resolved threads (optional GraphQL signal). The flagged code was already
  # fixed or the thread was closed out — filing it would track a non-problem.
  if [[ "$fresh" == "outdated" ]]; then
    note "  ∅ skipping outdated comment $cid ($path:$line — anchor gone from head diff)"
    obsolete=$((obsolete+1))
    continue
  fi
  if [[ -n "$resolved_ids" ]] && grep -qxF "$cid" <<<"$resolved_ids"; then
    note "  ∅ skipping resolved comment $cid ($path:$line — thread marked resolved)"
    obsolete=$((obsolete+1))
    continue
  fi

  [[ "$surface" == true ]] && surface_any=true
  if [[ "$tracked" == true ]]; then
    skipped=$((skipped+1))
    continue
  fi

  # Decoded through stdin, never argv: Linux caps one argument at 128 KiB and a
  # long multibyte comment's base64 exceeds it. A failed decode leaves the
  # comment untracked (no marker written), so the next run retries it.
  if ! body="$(printf '"%s"' "$b64" | jq -r '@base64d' 2>/dev/null)"; then
    warn "  ⚠ could not decode comment $cid — left for the next run"
    continue
  fi
  # A comment body must not be able to forge a marker (or open an HTML comment
  # that swallows the real one after it), so its `<!--` is escaped. The
  # replacement is quoted: bash 5.2's patsub_replacement makes a bare `&` in it
  # mean "the matched text".
  body=${body//<!--/"&lt;!--"}
  # The path is equally untrusted (any valid git path) and lands in the same
  # marker-indexed body, so it gets the same escape. The instruction-surface
  # match above already ran on the lossless TSV field.
  path=${path//<!--/"&lt;!--"}
  prio="$(grep -oE 'P[0-3] Badge' <<<"$body" | head -1 | cut -c1-2 || true)"
  link="https://github.com/${REPO}/pull/${PR}#discussion_r${cid}"
  head_line="- [ ] ${prio:+**[$prio]** }\`${path}:${line}\` — [comment]($link)"
  quoted="$(sed 's/^/  > /; s/[[:space:]]*$//' <<<"$body")"
  IT_FULL+=("${head_line}

${quoted}

  ${marker}

")
  IT_COMPACT+=("${head_line} (text omitted: issue body size limit)
  ${marker}

")
  IT_MARKER+=("$marker")
  new_count=$((new_count+1))
done
trap - EXIT

labels=(codex-finding)
[[ "$surface_any" == "true" ]] && labels+=(instruction-surface)
pending=()
for ((i = 0; i < new_count; i++)); do pending+=("$i"); done

# pack_items <prefix> <suffix> — move pending items, in order, into
# prefix+suffix while the total stays within BODY_BUDGET: the full item if it
# fits, else its compact form, else stop. Sets PACKED_BODY and PACKED_N and
# leaves `pending` alone: only a caller whose write succeeded consumes the
# packed items (consume_packed), so a failed write leaves them pending.
pack_items() {
  local prefix="$1" suffix="$2" acc="" i item
  PACKED_N=0
  for i in "${pending[@]}"; do
    item="${IT_FULL[$i]}"
    if (( ${#prefix} + ${#acc} + ${#item} + ${#suffix} > BODY_BUDGET )); then
      item="${IT_COMPACT[$i]}"
      (( ${#prefix} + ${#acc} + ${#item} + ${#suffix} > BODY_BUDGET )) && break
    fi
    acc+="$item"
    PACKED_N=$((PACKED_N+1))
  done
  PACKED_BODY="${prefix}${acc}${suffix}"
}
consume_packed() { pending=("${pending[@]:PACKED_N}"); }

# ensure_labels — give every issue carrying this PR's marker (continuations
# included) each label in `labels` it lacks: `codex-finding` always, and
# `instruction-surface` when any of the PR's comments is on the gate's
# instruction surface. Checked every run (a read per issue; a write only when
# something is missing), because a label that failed at create time or in a
# separate add would otherwise never be retried: the comments it belongs to
# are already tracked, so no later run has anything new to file.
ensure_labels() {
  [[ "$DRY_RUN" != "true" ]] || return 0
  [[ "${#PR_ISSUES[@]}" -gt 0 ]] || return 0
  local n have l missing
  for n in "${PR_ISSUES[@]}"; do
    if ! have="$(gh api "repos/$REPO/issues/$n" --jq '.labels[].name' 2>/dev/null)"; then
      warn "  ⚠ could not read the labels of #$n"
      continue
    fi
    missing=()
    for l in "${labels[@]}"; do
      grep -qxF "$l" <<<"$have" || missing+=(-f "labels[]=$l")
    done
    [[ "${#missing[@]}" -eq 0 ]] && continue
    if gh api "repos/$REPO/issues/$n/labels" "${missing[@]}" >/dev/null 2>&1; then
      echo "  ✓ repaired labels on #$n"
    else
      warn "  ⚠ could not add labels to #$n"
    fi
  done
}

summary() {
  note "harvest-codex-comments: $1, skipped $skipped (already tracked), $obsolete obsolete (outdated/resolved)."
}

# create_attempt <json> — POST one issue-create request. Returns 0 and sets
# ATTEMPT_URL on success. On failure sets ATTEMPT_LABEL_REJECTED=true only for a
# confirmed HTTP 422 whose every error is a label validation error — the one
# outcome that proves no issue was created and makes a retry safe.
create_attempt() {
  local status=0 response response_body
  ATTEMPT_URL="" ATTEMPT_LABEL_REJECTED=false
  response="$(gh api "repos/$REPO/issues" --input - --include <<<"$1" 2>/dev/null)" || status=$?
  response_body="$(sed '1,/^[[:space:]]*$/d' <<<"$response")"
  if [[ "$status" -eq 0 ]]; then
    ATTEMPT_URL="$(jq -er '.html_url | select(type == "string" and length > 0)' <<<"$response_body" 2>/dev/null)" || ATTEMPT_URL=""
    [[ -n "$ATTEMPT_URL" ]]
    return
  fi
  if [[ "$response" =~ ^HTTP/[0-9.]+[[:space:]]422[[:space:]] ]] \
    && jq -e '
      (.errors | type == "array" and length > 0) and
      all(.errors[];
        ((.resource == "Issue" and .field == "labels") or
         (.resource == "Label" and .field == "name")) and
        (.code == "invalid" or .code == "missing" or .code == "missing_field"))
    ' <<<"$response_body" >/dev/null 2>&1; then
    ATTEMPT_LABEL_REJECTED=true
  fi
  return 1
}

# create_issue <title> — file one consolidated issue holding as many pending
# items as fit. Returns 1 when nothing was filed.
create_issue() {
  local title="$1" labels_json payload url
  pack_items "$preamble" "$pr_marker"
  if [[ "$PACKED_N" -eq 0 ]]; then
    warn "  ⚠ an item does not fit an empty issue body (budget $BODY_BUDGET) — nothing filed."
    return 1
  fi
  # File via REST (POST /repos/{owner}/{repo}/issues), not `gh issue create`
  # (GraphQL). The `codex-finding` label is what the weekly janitor's issue-
  # custodian phase keys on to re-verify and close fixed findings; a REST create
  # may reject an unavailable label. Retry only a confirmed label validation
  # response: a transport failure may follow a successful creation, and the
  # body marker does not enforce server-side uniqueness.
  #
  # The request travels as JSON on stdin (`--input -`), never as `-f body=`:
  # a body near the budget in multibyte text exceeds Linux's 128 KiB cap on a
  # single argument.
  labels_json="$(printf '%s\n' "${labels[@]}" | jq -R . | jq -sc .)"
  payload="$(body_json --arg title "$title" --argjson labels "$labels_json" \
    '{title: $title, body: $body, labels: $labels}')" || { warn "  ⚠ could not build the issue request"; return 1; }
  #
  # The chain is: all labels → `codex-finding` alone (only when more was asked
  # for, so a rejected `instruction-surface` never costs the janitor's label)
  # → no labels. Each step runs only after the previous one returned a
  # confirmed label-validation 422; any other failure stops the chain, since
  # the issue may already exist. ensure_labels restores missing labels later.
  url=""
  if create_attempt "$payload"; then
    url="$ATTEMPT_URL"
  elif [[ "$ATTEMPT_LABEL_REJECTED" == "true" ]]; then
    if [[ "${#labels[@]}" -gt 1 ]]; then
      if create_attempt "$(jq -c '.labels = ["codex-finding"]' <<<"$payload")"; then
        url="$ATTEMPT_URL"
      fi
    fi
    if [[ -z "$url" && "$ATTEMPT_LABEL_REJECTED" == "true" ]]; then
      url="$(jq -c 'del(.labels)' <<<"$payload" | gh api "repos/$REPO/issues" --input - --jq '.html_url' 2>/dev/null)" || url=""
    fi
  fi
  if [[ -z "$url" ]]; then
    warn "  ⚠ could not file the consolidated issue for $REPO#$PR ($PACKED_N item(s))"
    return 1
  fi
  consume_packed
  echo "  ✓ filed: $url ($PACKED_N item(s))"
  return 0
}

pr_title=""
title_for() {  # title_for <continued:true|false>
  if [[ -z "$pr_title" ]]; then
    pr_title="$(gh api "repos/$REPO/pulls/$PR" --jq '.title' 2>/dev/null || true)"
    pr_title="${pr_title//$'\n'/ }"
    pr_title="${pr_title:-(title unavailable)}"
  fi
  local prefix room
  if [[ "$1" == "true" ]]; then
    prefix="Codex review of #${PR} (continued): "
  else
    prefix="Codex review of #${PR}: "
  fi
  # GitHub caps an issue title at 256 characters and rejects a longer one, which
  # would fail every later run the same way; a PR title can already be 256.
  room=$((256 - ${#prefix}))
  if [[ "${#pr_title}" -gt "$room" ]]; then
    printf '%s%s…' "$prefix" "${pr_title:0:room-1}"
  else
    printf '%s%s' "$prefix" "$pr_title"
  fi
}

preamble="Filed by harvest-codex-comments — the GitHub Codex bot's inline review comments on ${REPO}#${PR}, one checklist item each, so they are not lost after merge. Tick an item once it is handled or moot; promote one to its own issue only when it needs separate tracking. Later bot comments on the same PR are appended here (or, once this body is full, to a continuation issue).

**PR:** https://github.com/${REPO}/pull/${PR}

"

if [[ "$new_count" -eq 0 ]]; then
  ensure_labels
  summary "nothing new"
  exit 0
fi

if [[ "$DRY_RUN" == "true" ]]; then
  if [[ -n "$existing_num" ]]; then
    extra=""
    [[ "$existing_state" == "closed" ]] && extra=" and reopen it"
    echo "  [dry-run] would append $new_count item(s) to #$existing_num$extra (labels: ${labels[*]})"
  else
    echo "  [dry-run] would file: $(title_for false) ($new_count item(s); labels: ${labels[*]})"
  fi
  summary "dry run — $new_count new"
  exit 0
fi

# body_json <jq args...> — run jq with PACKED_BODY bound to $body. The body goes
# through a temp file and --rawfile: never argv (Linux's 128 KiB per-argument
# cap), and never `jq -R`/`-Rs`, which in jq 1.7 splits a multibyte character
# at its 4 KiB read-buffer boundary into U+FFFD replacement characters.
body_tmp="$(mktemp "${TMPDIR:-/tmp}/harvest-codex-body.XXXXXX")" \
  || { warn "harvest-codex-comments: could not create a temp file — nothing written."; exit 0; }
trap 'rm -f "$body_tmp"' EXIT
body_json() {
  printf '%s' "$PACKED_BODY" >"$body_tmp" || return 1
  jq -nc --rawfile body "$body_tmp" "$@"
}

continued=false
# ── Append to the PR's newest consolidated issue ───────────────────────
if [[ -n "$existing_num" ]]; then
  continued=true
  # Re-read the live body (not the prefetched copy) so an operator's ticks and
  # edits since the prefetch survive the rewrite, and re-check every marker
  # against it: a concurrent harvest (a workflow run racing the in-session hook
  # or a manual run) may have appended the same comments since the prefetch.
  # A failed read writes nothing.
  #
  # Issues have no conditional (If-Match) PATCH, so a writer racing the window
  # between this read and the PATCH below can still drop an item or an
  # operator's tick. The design converges anyway: dedup reads markers from the
  # bodies, so a dropped item is simply absent and the next run appends it
  # again (the tests pin this). The workflow serializes its close-time and
  # late-review runs for one PR with a concurrency group; only a run outside
  # it (the hook, or a manual run) landing in the same second can race one.
  if ! current="$(gh api "repos/$REPO/issues/$existing_num" --jq '.body // ""' 2>/dev/null)"; then
    warn "  ⚠ could not read #$existing_num to append $new_count item(s) — nothing written."
    exit 0
  fi
  fresh_pending=()
  for i in "${pending[@]}"; do
    if [[ "$current" == *"${IT_MARKER[$i]}"* ]]; then
      skipped=$((skipped+1))
    else
      fresh_pending+=("$i")
    fi
  done
  if [[ "${#fresh_pending[@]}" -eq 0 ]]; then
    ensure_labels
    summary "nothing new after re-reading #$existing_num"
    exit 0
  fi
  pending=("${fresh_pending[@]}")
  pack_items "${current}

" ""
  if [[ "$PACKED_N" -gt 0 ]]; then
    new_state=""
    [[ "$existing_state" == "closed" ]] && new_state=open
    # JSON on stdin for the same argv-size reason as create_issue.
    if ! body_json --arg state "$new_state" '{body: $body} + (if $state == "" then {} else {state: $state} end)' \
      | gh api -X PATCH "repos/$REPO/issues/$existing_num" --input - --jq '.html_url' >/dev/null 2>&1; then
      warn "  ⚠ could not append to #$existing_num — nothing more written this run."
      exit 0
    fi
    consume_packed
    reopened=""
    [[ "$existing_state" == "closed" ]] && reopened=" (reopened)"
    echo "  ✓ appended $PACKED_N item(s) to #$existing_num$reopened"
  fi
  ensure_labels
fi

# ── File consolidated issues for whatever is still pending ─────────────
# Normally one; more only when the items overflow one issue body, in which
# case each further issue is a continuation carrying the same PR marker.
while [[ "${#pending[@]}" -gt 0 ]]; do
  create_issue "$(title_for "$continued")" || break
  continued=true
done
left=""
[[ "${#pending[@]}" -gt 0 ]] && left=", ${#pending[@]} left for the next run"
summary "$((new_count - ${#pending[@]})) new item(s) tracked$left"
exit 0

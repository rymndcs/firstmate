#!/usr/bin/env bash
# fm-request.sh - captain messages and requests that can never be forgotten.
#
# Firstmate commands (any shell; FM_HOME selects the home):
#   open                        every open request: id, title, owner, age, full note
#   list                        captain messages not yet classified
#   classify <m-id> request <req-id>...   linked to req- items, open or closed later in ledger order
#   classify <m-id> question              a question, answered
#   classify <m-id> discussion            nothing to do or record
#   classify <m-id> decision <path>       recorded in this file (relative to FM_HOME)
#   own <req-id> task:<id>                owned by a verified live worker
#   own <req-id> check:<id>               owned by an authenticated watcher check
#   own <req-id> until:<YYYY-MM-DDTHH:MM> owned by a step scheduled for that local time
#   progress <req-id> <what moved>        record progress
#   close <req-id> --reported <what>      close it, saying what the captain was told
# A message holding both a request and anything else is a request.
#
# Hook commands (inert outside the main primary checkout and in secondmate
# homes), except inject/prompt supply decision-only reply context there and on
# operational turns without capturing human requests. These commands are inert
# in a session that another live session's fleet lock excludes:
#   capture    message on stdin; records it and prints its m-id. Operational
#              input (bin/fm-operational-input.sh), task notices and blank text
#              are not captain messages and print nothing. Capture and prompt
#              create state/ only after verifying the main primary checkout.
#   inject <delivery-id>  prompt on stdin; id on line 1, then current context
#   delivered <delivery-id>  prompt on stdin; that captain turn reached the model
#   receipt <delivery-id>...  its injected context reached the model
#   prompt     capture + delivered + inject + receipt, for hooks whose stdout is context
#   guard      0 allow; 2 refuse the turn end, reason on stderr; 3 allow because
#              the ledger is unusable, warning on stderr. Refuses while a message
#              is unclassified or a delivered turn has no receipt; the refusal
#              carries the missed text, so it stands in for the receipt.
#   stale      one line naming every open request with no live owner or no
#              progress for FM_REQUEST_STALE_SECS (default 43200), else nothing
#   arm        install and register state/captain-requests.check.sh, which runs
#              stale on every watcher check sweep
#
# Requests are the req- items in data/backlog.md. An item that leaves In flight
# and Queued any way other than `close` is still open here, with its last note.
# Progress is a `progress` note, a changed item, or a new line in the owning
# worker's status log. An item named after a worker is owned by it by default.
# Explicit and implicit task owners need state/<id>.meta and an `alive` verdict
# from fm_backend_agent_state; ambiguous, unreadable and unverified are not live.
# Check owners need the same current authentication the watcher requires:
# a canonical PR poll registration, a custom-check registration, or the valid
# X-mode poll shim and its trusted executable. File presence alone is not enough.
# A future until: time is an owner, but never waives the no-progress deadline.
#
# Ledger: data/captain-messages.jsonl, append-only, one JSON event per line with
# `event` and `at` (epoch seconds): message{id,text}, delivered{id,text}, injected{ids},
# classified{id,as,refs}, seen{id,title,body,state}, own{id,owner},
# progress{id,note}, closed{id,reported}, refused{ids}. Writes are locked and
# synced. Delivery ids are unique per preparation, independent of capture ids;
# each delivered turn needs its own context even for an already-classified
# message; queued messages receive no receipt before delivery. A discarded
# preparation records no delivery or receipt. A damaged line is
# reported and skipped; the rest stays enforced, and a request that any other
# line still names stays listed by its id.
# state/.captain-requests-open exists while any request is open, so supervision
# stays needed with no worker running (bin/fm-supervision-lib.sh).
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"

ledger() {
  python3 -I "$SCRIPT_DIR/fm-request.py" "$FM_HOME" "$STATE" "$DATA" "$CONFIG" "$@"
}

in_main_primary() {
  fm_primary_checkout_matches "$FM_ROOT" && ! fm_root_is_secondmate_home "$FM_ROOT" && ! fm_root_is_secondmate_home "$FM_HOME"
}

excluded_by_session_lock() {
  local holder
  holder=$(cat "$STATE/.lock" 2>/dev/null) || return 1
  case "$holder" in ''|*[!0-9]*) return 1 ;; esac
  # shellcheck source=bin/fm-session-lock-lib.sh
  . "$SCRIPT_DIR/fm-session-lock-lib.sh"
  fm_harness_pid_alive "$holder" && ! fm_session_lock_owned_by_self "$STATE"
}

is_captain_message() {
  # shellcheck source=bin/fm-operational-input.sh
  . "$SCRIPT_DIR/fm-operational-input.sh"
  fm_operational_input_any "$1" && return 1
  case "$1" in '<task-notification>'*) return 1 ;; esac
  [[ "$1" =~ [^[:space:]] ]]
}

capture() {
  local text
  text=$(cat; printf x)
  text=${text%x}
  is_captain_message "$text" || return 0
  printf '%s' "$text" | ledger capture
}

arm() {
  local check="$STATE/captain-requests.check.sh" tmp
  tmp=$(mktemp "$STATE/.captain-requests-check.XXXXXX") || return 1
  printf '#!/usr/bin/env bash\nexec env PATH=%q FM_HOME=%q FM_ROOT_OVERRIDE=%q FM_STATE_OVERRIDE=%q FM_DATA_OVERRIDE=%q FM_CONFIG_OVERRIDE=%q %q stale\n' \
    "$PATH" "$FM_HOME" "$FM_ROOT" "$STATE" "$DATA" "$CONFIG" "$SCRIPT_DIR/fm-request.sh" > "$tmp"
  if ! chmod 0700 "$tmp" || ! mv -f "$tmp" "$check"; then
    rm -f "${tmp:?}"
    return 1
  fi
  FM_HOME="$FM_HOME" FM_STATE_OVERRIDE="$STATE" "$SCRIPT_DIR/fm-check-register.sh" captain-requests >/dev/null
}

REPLY_ADMITTED=0
case "${1:-}" in
  inject|prompt)
    fm_primary_checkout_matches "$FM_ROOT" || exit 0
    ! excluded_by_session_lock || exit 0
    text=$(cat; printf x)
    text=${text%x}
    if fm_root_is_secondmate_home "$FM_ROOT" || fm_root_is_secondmate_home "$FM_HOME" || ! is_captain_message "$text"; then
      context=$("$SCRIPT_DIR/fm-decision-inbox.sh" context 2>&1) || true
      if [ -n "$context" ]; then
        [ "$1" != inject ] || printf '%s\n' "${2:?inject needs a delivery id}"
        printf '%s\n' "$context"
      fi
      exit 0
    fi
    REPLY_ADMITTED=1
    ;;
esac

case "${1:-}" in
  -h|--help|help)
    awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
    ;;
  open|list|classify|own|progress|close) ledger "$@" ;;
  arm|stale)
    in_main_primary || exit 0
    if [ "$1" = arm ]; then arm; else ledger stale; fi
    ;;
  capture|inject|delivered|receipt|guard|prompt)
    if [ "$REPLY_ADMITTED" -eq 0 ]; then
      in_main_primary || exit 0
      ! excluded_by_session_lock || exit 0
    fi
    case "$1" in
      capture|prompt)
        mkdir -p "$STATE" || {
          printf 'CAPTAIN REQUEST TRACKING IS OFF: cannot create %s. Tell the captain and repair it now.\n' "$STATE" >&2
          exit 3
        }
        ;;
    esac
    case "$1" in
      capture) capture ;;
      inject|delivered)
        if [ "$1" = delivered ]; then
          text=$(cat; printf x)
          text=${text%x}
          is_captain_message "$text" || exit 0
        fi
        printf '%s' "$text" | ledger "$@"
        ;;
      prompt)
        id=$(printf '%s' "$text" | ledger capture) || {
          printf 'CAPTAIN MESSAGE NOT RECORDED: bin/fm-request.sh capture failed. Tell the captain, and write this message down yourself.\n'
          exit 0
        }
        printf '%s' "$text" | ledger delivered "$id" || exit 0
        injected=$(ledger inject "$id") && [ -n "$injected" ] || exit 0
        printf '%s\n' "${injected#*$'\n'}"
        ledger receipt "$id"
        ;;
      *) ledger "$@" ;;
    esac
    ;;
  *) echo "usage: fm-request.sh open|list|classify|own|progress|close (--help for all)" >&2; exit 2 ;;
esac

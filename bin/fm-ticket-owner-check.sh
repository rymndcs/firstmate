#!/usr/bin/env bash
# Refuse work on, and offers of, a ticket that this home's own check refuses.
# Usage: fm-ticket-owner-check.sh work <task-id> [<branch>]
#        fm-ticket-owner-check.sh reply     a finished reply on stdin
#        fm-ticket-owner-check.sh message   a finished reply on stdin, as a JSON
#                                           array of {type, text, ...} blocks
#        fm-ticket-owner-check.sh display   a Claude MessageDisplay payload on stdin
#
# The tracker, its login and whose tickets pass belong to the home's private
# config/ticket-owner-check (FM_CONFIG_OVERRIDE moves it). A home without that
# file is never refused anything. This script runs it as:
#   work <task-id> [<branch>]   the task about to be briefed or spawned
#   chat <first-line>           reply text on stdin; only offers that line
#                               <first-line> (from 1) or a later one makes count
# with FM_HOME and FM_DATA_OVERRIDE set. Exit 0 passes. Every other ending is a
# refusal with its output as the reason, a file that cannot run and one that is
# still running after FM_TICKET_OWNER_CHECK_SECONDS (default 12) included.
#
# Only a finished reply counts towards the refusals below. It is judged with the
# text this turn kept in state/.ticket-owner-display/, one directory per message,
# which is then emptied, so text hidden during a turn is asked for again once, at
# its end.
#
# work     exits 2 with the reason on stderr when refused.
# reply    acts in primary homes only. Exits 2 with the reason on stderr when
#          refused. After 3 refusals in a row every further one exits 0 with a
#          warning on stderr until a reply passes, so a reply that cannot be
#          corrected still reaches its reader.
# message  is reply for hosts that let a hook change a reply. It always exits 0
#          and prints nothing when the reply stands. Otherwise it prints
#          {content, ask}: the blocks with refused text replaced by the reason,
#          and the operational input that asks for the reply again. After the 3
#          refusals the text stays, the warning is added to it, and ask is absent.
#          A toolCall block means that the reply is not finished: refused text is
#          replaced and kept for the end of the turn, and ask is absent.
# display  acts in primary homes only and always exits 0. Refused lines are
#          replaced on screen by the reason, until 3 refusals in a row release
#          the reply. Every message is kept, one file per batch because Claude
#          runs a message's batches at the same time. A batch waits for the ones
#          before it, at most
#          FM_TICKET_OWNER_BATCH_TRIES (default 50) times 0.1 seconds.
# docs/ticket-owner-guard.md owns the contract for every caller.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
export FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
export FM_DATA_OVERRIDE="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CHECK="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}/ticket-owner-check"
REFUSALS="$STATE/.ticket-owner-refusals"
SHOWN="$STATE/.ticket-owner-display"
MAX_REFUSALS=3
BATCH_TRIES="${FM_TICKET_OWNER_BATCH_TRIES:-50}"
CHECK_SECONDS="${FM_TICKET_OWNER_CHECK_SECONDS:-12}"

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

check_passes() {
  local status
  # The bounded run gives its command no input and drops its errors, so the inner
  # shell reconnects both. Its own exit keeps a death by signal from reading as 0.
  # shellcheck disable=SC2016
  REASON=$(fm_axi_bounded_run "$CHECK_SECONDS" bash -c '"$@" <&3 2>&1; exit $?' _ "$CHECK" "$@" 3<&0)
  status=$?
  [ "$status" -ne 0 ] || return 0
  [ "$status" -ne 124 ] || REASON="$CHECK did not finish within $CHECK_SECONDS seconds."
  [ -n "$REASON" ] || REASON="$CHECK ended with status $status and gave no reason, so nothing passes until it is fixed."
  return 1
}

in_primary() {
  # shellcheck source=bin/fm-primary-scope-lib.sh
  . "$SCRIPT_DIR/fm-primary-scope-lib.sh"
  fm_primary_scope_matches "$FM_ROOT" "$STATE"
}

refusals() {
  cat "$REFUSALS" 2>/dev/null || echo 0
}

# Judges a finished reply with the text this turn kept. NOTICE is the request to
# write it again when refused, or the warning when it is released. KEPT is the
# kept text, and REPLY_REFUSED says that the reply itself was refused.
check_turn() {  # <reply>
  local reply=$1 message text refused=0 before
  NOTICE='' KEPT='' REPLY_REFUSED=0
  check_passes chat 1 <<<"$reply" || { REPLY_REFUSED=1; refused=1; }
  for message in "$SHOWN"/*/; do
    [ -d "$message" ] || continue
    text=$(find "$message" -type f -name '[0-9]*' | sort -V | tr '\n' '\0' | xargs -0 cat)
    [ "$text" != "$reply" ] || continue
    KEPT+="$text"$'\n\n'
    [ "$refused" -eq 1 ] || check_passes chat 1 <<<"$text" || refused=1
  done
  rm -rf "${SHOWN:?}"
  if [ "$refused" -eq 0 ]; then
    rm -f "${REFUSALS:?}"
    return 0
  fi
  before=$(refusals)
  if [ "$before" -ge "$MAX_REFUSALS" ]; then
    NOTICE="TICKET OWNER CHECK: this reply was refused $before times and is shown anyway. $REASON"
    return 0
  fi
  echo "$((before + 1))" > "$REFUSALS"
  NOTICE="$REASON"$'\n''Write the whole reply again without offering that ticket. Include what you wrote earlier in this turn, because the reader may not have seen it.'
  return 2
}

check_reply() {
  local status
  check_turn "$(cat)"
  status=$?
  [ -z "$NOTICE" ] || printf '%s\n' "$NOTICE" >&2
  return "$status"
}

# Prints the blocks on stdin with their text replaced by the reason.
withheld() {
  jq -c --arg reason "[withheld: $REASON]" '
    (map(.type == "text") | index(true)) as $first
    | {content: (map(if .type == "text" then .text = "" else . end) | .[$first].text = $reason)}'
}

check_unfinished_message() {  # <blocks> <text>
  local kept
  check_passes chat 1 <<<"$2" && return 0
  kept="$SHOWN/turn-$(printf '%06d' "$(find "$SHOWN" -mindepth 1 -maxdepth 1 2>/dev/null | wc -l)")"
  mkdir -p "$kept"
  printf '%s' "$2" > "$kept/0"
  [ "$(refusals)" -lt "$MAX_REFUSALS" ] || return 0
  printf '%s' "$1" | withheld
}

check_message() {
  local blocks text ask
  blocks=$(cat)
  text=$(printf '%s' "$blocks" | jq -r '[.[] | select(.type == "text").text] | join("\n\n")')
  [ -n "$text" ] || return 0
  if printf '%s' "$blocks" | jq -e 'any(.type == "toolCall")' >/dev/null; then
    check_unfinished_message "$blocks" "$text"
    return 0
  fi
  if check_turn "$text"; then
    [ -n "$NOTICE" ] || return 0
    printf '%s' "$blocks" | jq -c --arg warning "$NOTICE" '
      (map(.type == "text") | rindex(true)) as $last | {content: (.[$last].text += "\n\n" + $warning)}'
    return 0
  fi
  ask=$(printf '%s\n\nThe reply was:\n\n%s%s' "$NOTICE" "$KEPT" "$text" | "$SCRIPT_DIR/fm-operational-input.sh" encode turn-end-guard)
  if [ "$REPLY_REFUSED" -eq 1 ]; then
    printf '%s' "$blocks" | withheld
  else
    printf '%s' "$blocks" | jq -c '{content: .}'
  fi | jq -c --arg ask "$ask" '. + {ask: $ask}'
}

check_display() {
  local payload message index batches=() earlier first
  payload=$(cat)
  message="$SHOWN/$(printf '%s' "$payload" | jq -r '.message_id | gsub("[^A-Za-z0-9-]"; "")')"
  index=$(printf '%s' "$payload" | jq -r '.index | floor')
  mkdir -p "$message"
  [ "$index" -ne 0 ] || find "$SHOWN" -mindepth 1 -maxdepth 1 -type d -mmin +1440 -exec rm -rf {} +
  printf '%s' "$payload" | jq -j .delta > "$message/.$index"
  mv "$message/.$index" "$message/$index"
  for ((earlier = 0; earlier <= index; earlier++)); do
    while [ ! -e "$message/$earlier" ] && [ "$BATCH_TRIES" -gt 0 ]; do
      BATCH_TRIES=$((BATCH_TRIES - 1))
      sleep 0.1
    done
    [ ! -e "$message/$earlier" ] || batches+=("$message/$earlier")
  done
  first=$(cat "${batches[@]}" | wc -l)
  first=$((first - $(wc -l < "$message/$index") + 1))
  check_passes chat "$first" < <(cat "${batches[@]}") && return 0
  [ "$(refusals)" -lt "$MAX_REFUSALS" ] || return 0
  jq -cn --arg reason "$REASON" \
    '{hookSpecificOutput: {hookEventName: "MessageDisplay", displayContent: "[withheld: \($reason)]\n"}}'
}

case "${1:-}" in
  --help|-h) usage; exit 0 ;;
esac
[ -e "$CHECK" ] || [ -L "$CHECK" ] || exit 0
# shellcheck source=bin/fm-dispatch-axi-lib.sh
. "$SCRIPT_DIR/fm-dispatch-axi-lib.sh"
case "${1:-}" in
  work)
    check_passes "$@" </dev/null && exit 0
    printf '%s\n' "$REASON" >&2
    exit 2
    ;;
  reply) in_primary || exit 0; check_reply ;;
  message) in_primary || exit 0; check_message ;;
  display) in_primary || exit 0; check_display ;;
  *) usage >&2; exit 2 ;;
esac

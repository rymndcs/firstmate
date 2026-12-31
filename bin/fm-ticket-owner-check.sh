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
# with FM_HOME and FM_DATA_OVERRIDE set. Exit 0 passes. Every other ending,
# a file that cannot run included, is a refusal with its output as the reason.
#
# work     exits 2 with the reason on stderr when refused.
# reply    acts in primary homes only. Exits 2 with the reason on stderr when
#          refused. After 3 refusals in a row every further one exits 0 with a
#          warning on stderr until a reply passes, so a reply that cannot be
#          corrected still reaches its reader.
# message  is reply for hosts that let a hook change a reply. It always exits 0
#          and prints nothing when the reply stands. Otherwise it prints
#          {content, ask}: the blocks with their text replaced by the reason, and
#          the operational input that asks for the reply again. After the 3
#          refusals the text stays, the warning is added to it, and ask is absent.
# display  acts in primary homes only and always exits 0. Refused lines are
#          replaced on screen by the reason, until 3 refusals in a row release
#          the reply. state/.ticket-owner-display/ holds each message being shown,
#          one file per batch because Claude runs a message's batches at the same
#          time. A batch waits for the ones before it, at most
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

usage() {
  awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"
}

check_passes() {
  local status
  REASON=$("$CHECK" "$@" 2>&1)
  status=$?
  [ "$status" -ne 0 ] || return 0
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

check_reply() {
  local refused
  if check_passes chat 1; then
    rm -f "${REFUSALS:?}"
    return 0
  fi
  refused=$(refusals)
  if [ "$refused" -ge "$MAX_REFUSALS" ]; then
    printf 'TICKET OWNER CHECK: this reply was refused %s times and is shown anyway. %s\n' "$refused" "$REASON" >&2
    return 0
  fi
  echo "$((refused + 1))" > "$REFUSALS"
  printf '%s\nWrite the whole reply again without offering that ticket.\n' "$REASON" >&2
  return 2
}

check_message() {
  local blocks text warning ask
  blocks=$(cat)
  text=$(printf '%s' "$blocks" | jq -r '[.[] | select(.type == "text").text] | join("\n\n")')
  [ -n "$text" ] || return 0
  if warning=$(printf '%s\n' "$text" | check_reply 2>&1); then
    [ -n "$warning" ] || return 0
    printf '%s' "$blocks" | jq -c --arg warning "$warning" '
      (map(.type == "text") | rindex(true)) as $last | {content: (.[$last].text += "\n\n" + $warning)}'
    return 0
  fi
  ask=$(printf '%s\n\nThe reply was:\n\n%s' "$warning" "$text" | "$SCRIPT_DIR/fm-operational-input.sh" encode turn-end-guard)
  printf '%s' "$blocks" | jq -c --arg reason "[withheld: $warning]" --arg ask "$ask" '
    (map(.type == "text") | index(true)) as $first
    | {content: (map(if .type == "text" then .text = "" else . end) | .[$first].text = $reason), ask: $ask}'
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
case "${1:-}" in
  work)
    check_passes "$@" && exit 0
    printf '%s\n' "$REASON" >&2
    exit 2
    ;;
  reply) in_primary || exit 0; check_reply ;;
  message) in_primary || exit 0; check_message ;;
  display) in_primary || exit 0; check_display ;;
  *) usage >&2; exit 2 ;;
esac

#!/usr/bin/env bash
# Submit the native omp reset command through the existing primary-pane transport.
# Usage: fm-omp-reset-submit.sh check <omp-pid>
#        fm-omp-reset-submit.sh recover-check <omp-pid>
#        fm-omp-reset-submit.sh submit <nonce> <omp-pid>
# This helper never starts a terminal or guesses a primary pane. The extension
# owns fresh readiness and native idle/queue checks; this last transport boundary
# requires the same live home lock, no global hold, normal presence and an empty
# composer. recover-check retains ownership checks without requiring reset
# permission, so an away takeover can still resume supervision.
# A refused check or recover-check names its unmet condition on stderr.
# Readiness and submission require the running extension marker's file hash and
# PID to match this checkout and its session lock. A checkout update must never
# send a new trigger format to an old listener; recovery remains available.
# The private CSI trigger travels inside a bracketed paste so omp does not
# swallow it as a terminal reply. It contains no Enter or draft text; the native
# synchronous input listener alone admits the registered command and Enter.
# Submit attempts append timestamped started/finished records, combined output
# and the exact exit status to $STATE/.omp-reset-submit.log. A started record
# points to the output file while the helper is still running.
set -eu
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
case "${1:-}" in
  check|recover-check) [ "$#" -eq 2 ] || exit 2; pid=$2 ;;
  submit) [ "$#" -eq 3 ] || exit 2; nonce=$2; pid=$3 ;;
  --help|-h) sed -n '2,7{s/^# \{0,1\}//;p;}' "$0"; exit 0 ;;
  *) exit 2 ;;
esac
refuse() {
  printf '%s\n' "$1" >&2
  exit 1
}
main() {
  # shellcheck source=bin/fm-primary-scope-lib.sh
  . "$SCRIPT_DIR/fm-primary-scope-lib.sh"
  fm_primary_scope_matches "$FM_ROOT" "$STATE" || refuse 'this is not the home primary checkout'
  [ "${OMPCODE:-}" = 1 ] || refuse 'the caller is not an omp primary'
  case "$pid" in ''|*[!0-9]*|0|1) refuse 'the omp process id is invalid' ;; esac
  [ "$(cat "$STATE/.lock" 2>/dev/null)" = "$pid" ] || refuse 'this omp session does not hold the home session lock'
  kill -0 "$pid" 2>/dev/null || refuse 'the session lock holder is not running'
  [ ! -e "$STATE/.captain-hold" ] || refuse 'a captain hold is active'
  # shellcheck source=bin/fm-supervisor-target-lib.sh
  . "$SCRIPT_DIR/fm-supervisor-target-lib.sh"
  target=$(discover_supervisor_target) || refuse 'the primary pane could not be found'
  backend=$(discover_supervisor_backend) || refuse 'the primary pane terminal backend could not be found'
  case "$backend" in tmux|herdr) ;; *) refuse "the primary pane terminal backend $backend is unsupported" ;; esac
  [ "$1" != recover-check ] || exit 0
  # shellcheck source=bin/fm-extension-loaded-lib.sh
  . "$SCRIPT_DIR/fm-extension-loaded-lib.sh"
  require_current_extension() {
    pi_extension_loaded "$STATE/.omp-extension-loaded" "$(hash_file "$FM_ROOT/.omp/extensions/fm-primary-omp.ts" || printf '')" "$STATE/.lock" \
      || refuse 'the loaded omp reset extension does not match this checkout; reload omp before preparing another reset'
  }
  require_current_extension
  # shellcheck source=bin/fm-supervision-lib.sh
  . "$SCRIPT_DIR/fm-supervision-lib.sh"
  reset_allowed() {
    [ ! -e "$STATE/.afk" ] && ! fm_afk_omp_owner_selected "$STATE"
  }
  reset_allowed || refuse 'away mode is active'
  [ "$1" != check ] || exit 0
  [[ "$nonce" =~ ^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$ ]] || exit 2
  # Reuse the existing primary composer reader and literal transport.
  # No daemon or away-mode presence change is needed.
  # shellcheck source=bin/fm-supervise-daemon.sh
  . "$SCRIPT_DIR/fm-supervise-daemon.sh"
  fm_backend_target_exists "$backend" "$target" || refuse 'the primary pane no longer exists'
  composer=$(FM_COMPOSER_HARNESS=omp fm_backend_composer_state "$backend" "$target")
  [ "$composer" = empty ] || refuse "the primary composer is ${composer:-unknown}"
  [ ! -e "$STATE/.captain-hold" ] || refuse 'a captain hold is active'
  reset_allowed || refuse 'away mode is active'
  hex=${nonce//-/}
  trigger=$'\033[200~\033[?9001'
  while [ -n "$hex" ]; do
    part=${hex:0:4}
    hex=${hex:4}
    trigger="$trigger;$((16#$part))"
  done
  trigger="$trigger"$'~\033[201~'
  require_current_extension
  printf 'Submitting reset trigger: backend=%s target=%s composer=%s\n' "$backend" "$target" "$composer"
  fm_backend_source "$backend" || exit 1
  case "$backend" in
    tmux) fm_backend_tmux_send_literal "$target" "$trigger" ;;
    herdr) fm_backend_herdr_send_literal "$target" "$trigger" --preserve-output ;;
  esac
}
if [ "$1" != submit ]; then
  main "$@"
  exit
fi
umask 077
output=$(mktemp "$STATE/.omp-reset-submit.XXXXXXXX")
attempt=${output##*/}
log="$STATE/.omp-reset-submit.log"
jq -cn --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg attempt "$attempt" \
  --arg nonce "$nonce" --arg pid "$pid" --arg outputFile "$output" \
  '{timestamp:$timestamp,event:"started",attempt:$attempt,nonce:$nonce,pid:$pid,outputFile:$outputFile}' >> "$log"
status=0
(main "$@") > "$output" 2>&1 || status=$?
jq -cn --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg attempt "$attempt" \
  --arg nonce "$nonce" --arg pid "$pid" --argjson status "$status" --rawfile output "$output" \
  '{timestamp:$timestamp,event:"finished",attempt:$attempt,nonce:$nonce,pid:$pid,status:$status,output:$output}' >> "$log"
cat "$output" >&2
rm -f "${output:?}"
exit "$status"

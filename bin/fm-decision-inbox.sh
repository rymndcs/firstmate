#!/usr/bin/env bash
# Pending decisions and approval waits, projected from the canonical fleet view.
# Usage: fm-decision-inbox.sh context|guard|--json
# context lists every pending wait and the full card options for reply injection.
# guard exits 2 while a wait lacks a matching unanswered, rendered inbox card.
# --json emits the shared projection. No command edits the inbox or decides work.
# Keyed worker decisions retain their key. A completed ship awaiting landing uses
# merge-go. Done backlog records and failed work do not create landing waits.
# Cards come from FM_DATA_OVERRIDE/lavish/decisions/inbox.{json,html}, otherwise
# FM_HOME/data. Both the stored task/key and rendered form metadata must match.
# Primary homes only; worker task worktrees are inert.
set -eu
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
DATA="${FM_DATA_OVERRIDE:-$FM_HOME/data}"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
fm_primary_scope_matches "$FM_ROOT" "$STATE" || exit 0
case "${1:-}" in
  --help|-h) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;;
  context|guard|--json) ;;
  *) echo 'usage: fm-decision-inbox.sh context|guard|--json' >&2; exit 2 ;;
esac
snapshot=$("$SCRIPT_DIR/fm-fleet-snapshot.sh" --json) || {
  echo 'DECISION INBOX: pending waits could not be read; restore the fleet view before ending the turn.' >&2
  exit 2
}
printf '%s' "$snapshot" | python3 -I "$SCRIPT_DIR/fm-decision-inbox.py" "$1" "$DATA"

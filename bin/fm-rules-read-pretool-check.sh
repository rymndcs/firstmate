#!/usr/bin/env bash
# Whole-rule read receipts for protected firstmate actions.
# Usage: PreToolUse/PostToolUse/UserPromptSubmit JSON on stdin | this script [--claude]
# The same JSON is accepted from native adapters, using session_id, tool_use_id,
# tool_name, tool_input, cwd, and tool_response. PostToolUse must report success
# and the full delivered output; an attempted read never proves delivery.
# Primary homes only; child task worktrees are inert.
# Exit 0 silently allows. Exit 2 denies a protected action with a full-read remedy.
# Receipts are session-scoped under state/rules-read/ and contain no rule text.
# docs/rules-read-guard.md owns the invariant and compatibility contract.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
fm_primary_scope_matches "$FM_ROOT" "$STATE" || exit 0
case "${1:-}" in
  --help|-h) awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; exit 0 ;;
  --claude|'') ;;
  *) echo 'usage: fm-rules-read-pretool-check.sh [--claude]' >&2; exit 2 ;;
esac
export FM_RULES_INHERITED_STATE="${FM_STATE_OVERRIDE:-}"
export FM_HOME FM_STATE_OVERRIDE="$STATE"
exec python3 -I "$SCRIPT_DIR/fm-rules-read-guard.py" "$@"

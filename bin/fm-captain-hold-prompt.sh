#!/usr/bin/env bash
# Claude UserPromptSubmit context, primary homes only: the open captain requests
# (bin/fm-request.sh prompt, which also records the message), then any active
# captain hold. Real captain replies never clear a hold; operational injections
# receive decision context without human request capture or a hold notice.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
# shellcheck source=bin/fm-primary-scope-lib.sh
. "$SCRIPT_DIR/fm-primary-scope-lib.sh"
# shellcheck source=bin/fm-operational-input.sh
. "$SCRIPT_DIR/fm-operational-input.sh"
payload=$(cat 2>/dev/null) || exit 0
fm_primary_checkout_matches "$FM_ROOT" || exit 0
prompt=$(printf '%s' "$payload" | jq -er '.prompt | select(type == "string")' 2>/dev/null) || exit 0
printf '%s' "$prompt" | "$SCRIPT_DIR/fm-request.sh" prompt 2>&1
fm_root_is_secondmate_home "$FM_HOME" && exit 0
fm_operational_input_any "$prompt" && exit 0
[ -e "$STATE/.captain-hold" ] || exit 0
cat <<'EOF'
Captain hold is active. Automatic supervision must remain held across your reply; a captain message alone does not clear it. End your reply by asking the captain to /stow then /clear, or explicitly dismiss the hold. Repeat that question on subsequent replies until the captain decides. Only when the captain explicitly dismisses it, run bin/fm-captain-hold.sh clear; a new session clears it through bin/fm-session-start.sh. Do not arm supervision or take automatic wake turns while it remains active.
EOF

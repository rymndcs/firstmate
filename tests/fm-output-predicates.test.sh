#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LAB=$(fm_test_tmproot fm-output-predicates)
FM_TEST_CLEANUP_DIRS+=("$LAB")
trap fm_test_cleanup EXIT
# shellcheck source=/dev/null
. "$ROOT/bin/fm-tmux-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-landed-work-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-session-lock-lib.sh"
# shellcheck source=/dev/null
. "$ROOT/bin/fm-classify-lib.sh"

padding=$(awk 'BEGIN {for (i=0;i<32768;i++) print "ordinary output padding"}')
trap '' PIPE

for harness in claude codex opencode pi pi-signed grok kimi omp; do
  case "$harness" in
    claude|codex) signature='esc to interrupt' ;;
    opencode) signature='esc interrupt' ;;
    pi|pi-signed) signature='Working...' ;;
    grok) signature='Ctrl+c:cancel' ;;
    kimi) signature='🌕 · working' ;;
    omp) signature='⎋ Working' ;;
  esac
  rc=0
  printf '%s\n%s\n' "$signature" "$padding" | fm_busy_lines_match "$harness" 2> "$LAB/err" || rc=$?
  expect_code 0 "$rc" "large $harness busy capture"
  [ ! -s "$LAB/err" ] || fail "busy capture printed stderr: $(cat "$LAB/err")"
done
pass 'large busy captures preserve each harness verdict without stderr'

LANDED_UNCERTAIN_REASONS=$(printf '  already known\n%s' "$padding")
before=$LANDED_UNCERTAIN_REASONS
landed_note_uncertain 'already known' 2> "$LAB/err"
[ "$LANDED_UNCERTAIN_REASONS" = "$before" ] || fail 'large uncertainty collection gained a duplicate'
[ ! -s "$LAB/err" ] || fail "uncertainty matching printed stderr: $(cat "$LAB/err")"
pass 'large uncertainty collections deduplicate silently'

fm_harness_process_matches node "$(printf 'node /opt/claude/cli.js\n%s' "$padding")" 2> "$LAB/err" || fail 'large interpreter argv lost harness identity'
[ "$FM_HARNESS_IS_CLAUDE" = 1 ] || fail 'large interpreter argv lost Claude identity'
[ ! -s "$LAB/err" ] || fail "harness matching printed stderr: $(cat "$LAB/err")"
pass 'large harness argv preserves identity silently'

FM_CAPTAIN_RE='^needs-decision:' status_is_captain_relevant "$(printf 'needs-decision: review\n%s' "$padding")" 2> "$LAB/err" || fail 'large decision text lost its classification'
[ ! -s "$LAB/err" ] || fail "decision matching printed stderr: $(cat "$LAB/err")"
pass 'large decision text remains actionable without stderr'

for matching_case in sensitive insensitive; do
  fm_composer_idle_matches "$(printf 'Type a message\n%s' "$padding")" '^Type a message$' "$matching_case" 2> "$LAB/err" || fail 'large placeholder lost its idle match'
  [ ! -s "$LAB/err" ] || fail "placeholder matching printed stderr: $(cat "$LAB/err")"
done
pass 'large placeholders preserve sensitive and insensitive idle matching silently'

result=$(fm_tmux_composer_row_state "$(printf 'esc to interrupt\n%s' "$padding")" 0 1 2> "$LAB/err")
[ "$result" = empty ] || fail 'large busy content lost the composer verdict'
[ ! -s "$LAB/err" ] || fail "composer row matching printed stderr: $(cat "$LAB/err")"
pass 'large busy composer content stays empty without stderr'

(
  # shellcheck source=/dev/null
  . "$ROOT/bin/fm-backend.sh"
  fm_backend_source tmux
  # shellcheck disable=SC2329
  tmux() {
    case "$*" in
      list-windows*) printf 'worker\n%s\n' "$padding" ;;
      *pane_current_command*) printf 'claude\n' ;;
      *pane_tty*) : ;;
      *) return 1 ;;
    esac
  }
  result=$(fm_backend_tmux_agent_state session:worker 2> "$LAB/err")
  [ "$result" = alive ] || fail 'large window inventory lost its live agent'
  [ ! -s "$LAB/err" ] || fail "window membership printed stderr: $(cat "$LAB/err")"
)
pass 'large tmux inventories preserve exact window membership silently'

(
  export WT=$LAB
  # shellcheck disable=SC2329
  git() {
    case "$*" in
      *'rev-parse --verify HEAD') printf 'current' ;;
      *'merge-base current reference') printf 'base' ;;
      *'log --format=%H base..reference --')
        printf '0000000000000000000000000000000000000000\n'
        awk 'BEGIN {for (i=1;i<=8192;i++) printf "%040d\n", i}' ;;
      *'log --format=%H HEAD --not --remotes --') printf '0000000000000000000000000000000000000000\n' ;;
      *) return 1 ;;
    esac
  }
  # shellcheck disable=SC2329
  patch_id_for_commit() { printf '%s\n' "$1"; }
  unpushed_patches_are_in_ref reference 2> "$LAB/err" || fail 'large patch inventory lost an exact content match'
  [ ! -s "$LAB/err" ] || fail "patch membership printed stderr: $(cat "$LAB/err")"
)
pass 'large landed patch inventories preserve exact content matching silently'

(
  # shellcheck source=/dev/null
  . "$ROOT/bin/fm-afk-launch.sh"
  set -e
  # shellcheck disable=SC2329
  tmux() { printf "can't find session: fixture\n%s\n" "$padding" >&2; return 1; }
  fm_afk_launch_terminal_absent tmux fixture 2> "$LAB/err" || fail 'large missing-session output lost its absence verdict'
  [ ! -s "$LAB/err" ] || fail "missing-session matching printed stderr: $(cat "$LAB/err")"
)
pass 'large missing-session diagnostics preserve the absence verdict silently'

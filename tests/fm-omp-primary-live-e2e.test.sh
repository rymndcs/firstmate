#!/usr/bin/env bash
# Opt-in credentialed omp regression for the primary seat: the extension
# marker in a fresh home, the session lock, the session_stop turn-end guard, the
# async-job watcher wake, the watcher-arm seatbelt, captain request tracking
# while the watcher job runs, the turn-end event order the extension relies on,
# and away-mode wake injection, all driven through a real interactive omp session.
set -u

# shellcheck source=tests/environment-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/environment-helpers.sh"
fm_test_standalone_environment || exit 1

if [ "${FM_OMP_LIVE_E2E:-0}" != 1 ]; then
  echo "skip: set FM_OMP_LIVE_E2E=1 to run the interactive omp primary regression"
  exit 0
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
  printf 'not ok - %s\n' "$1" >&2
  exit 1
}

command -v omp >/dev/null 2>&1 || fail "omp not found"
command -v tmux >/dev/null 2>&1 || fail "tmux not found"

TMUX_BIN=$(command -v tmux)
SOCKET="fm-omp-live-e2e-$$"
SESSION=omp-live-e2e
LAB="$ROOT/.omp-live-e2e.$$"
PROJECT="$LAB/project"
HOME_DIR="$LAB/fmhome"
STATE="$HOME_DIR/state"
SESSIONS="$LAB/sessions"
MODEL=${FM_OMP_LIVE_MODEL:-anthropic/claude-sonnet-5-5}
OMP_VERSION=$(omp --version | head -1)

capture() {
  "$TMUX_BIN" -L "$SOCKET" capture-pane -p -t "$SESSION" -S -2000 2>/dev/null || true
}

wait_for() {  # <description> <attempts> <test command...>
  local what=$1 attempts=$2 i=0
  shift 2
  while [ "$i" -lt "$attempts" ]; do
    "$@" && return 0
    sleep 0.5
    i=$((i + 1))
  done
  capture >&2
  cat "$HOME_DIR/data/captain-messages.jsonl" >&2 2>/dev/null
  fail "$what"
}

send_prompt() {
  "$TMUX_BIN" -L "$SOCKET" send-keys -t "$SESSION" -l "$1"
  sleep 0.5
  "$TMUX_BIN" -L "$SOCKET" send-keys -t "$SESSION" Enter
}

watcher_pid() {
  cat "$STATE/.watch.lock/pid" 2>/dev/null || true
}

live_watcher() {
  local pid
  pid=$(watcher_pid)
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

lock_held_by_omp() {
  [ "$(cat "$STATE/.lock" 2>/dev/null)" = "$omp_pid" ]
}

lock_reply_completed() {
  jq -se '[.[] | select(.type == "message" and .message.role == "assistant")
    | .message.content[]? | select(.type == "text" and (.text | contains("OMP_LOCK_PROBE_DONE")))]
    | length > 0' "$SESSIONS/"*.jsonl >/dev/null 2>&1
}

watcher_rearmed() {
  local pid
  pid=$(watcher_pid)
  [ -n "$pid" ] && [ "$pid" != "$initial_watcher" ] && kill -0 "$pid" 2>/dev/null
}

no_message_unclassified() {
  [ -z "$(FM_HOME="$HOME_DIR" "$PROJECT/bin/fm-request.sh" list)" ]
}

request_probe_classified() {
  jq -se '(map(select(.event == "message" and (.text | contains("OMP_REQUEST_PROBE"))))[0].id) as $id
    | (map(select(.event == "delivered" and (.text | contains("OMP_REQUEST_PROBE"))))[0].id) as $delivery
    | $id != null and $delivery != null and any(.[]; .event == "injected" and (.ids | index($delivery)))
    and any(.[]; .event == "refused" and (.ids | index($id)))
    and any(.[]; .event == "classified" and .id == $id)' "$HOME_DIR/data/captain-messages.jsonl" >/dev/null 2>&1
}

# The extension skips the inbox check at agent_end when session_stop just did
# it, so every session_stop must lead straight to agent_end, and a turn that ends
# beside a running job must reach agent_end without one.
turn_end_order_holds() {  # <event-log>
  awk '
    previous == "session_stop" { if ($1 != "agent_end") exit bad = 1; stops++ }
    previous == "agent_start" && $0 == "agent_end waiting" { waits++ }
    { previous = $1 }
    END { exit bad || !stops || !waits }' "$1"
}

seatbelt_denied() {
  grep -rqs 'watcher-background' "$SESSIONS"
}

omp_idle() {
  ! PATH="$SHIM:$PATH" bash -c '. "$1/bin/fm-tmux-lib.sh"; fm_pane_is_busy "$2" omp' _ "$ROOT" "$SESSION"
}

# Away-mode delivery through the real daemon's inject_msg, with the primary's
# harness detected from omp's own marker. Prints the daemon log lines it wrote.
inject_wake() {  # <message>
  local rc
  : > "$LAB/daemon.log"
  (
    # shellcheck source=/dev/null
    . "$ROOT/bin/fm-supervise-daemon.sh"
    PATH="$SHIM:$PATH" OMPCODE=1 LOG="$LAB/daemon.log" FM_STATE_OVERRIDE="$STATE" \
      FM_SUPERVISOR_TARGET="$SESSION" FM_SUPERVISOR_BACKEND=tmux \
      FM_INJECT_CONFIRM_SLEEP=0.5 FM_INJECT_CONFIRM_RETRIES=6 \
      inject_msg "$1" "$STATE"
  ) >/dev/null 2>&1
  rc=$?
  cat "$LAB/daemon.log"
  return "$rc"
}

lab_pid_is_safe() {
  case "$(ps -p "$1" -o command= 2>/dev/null || true)" in
    *"$LAB"*) return 0 ;;
    *) return 1 ;;
  esac
}

cleanup() {
  local pid
  pid=$(watcher_pid)
  "$TMUX_BIN" -L "$SOCKET" kill-server 2>/dev/null || true
  sleep 0.2
  if [ -n "$pid" ] && lab_pid_is_safe "$pid"; then
    kill -TERM "$pid" 2>/dev/null || true
  fi
  rm -rf "$LAB"
}
trap 'cleanup; fm_test_environment_cleanup' EXIT

mkdir -p "$LAB"
git clone -q "$ROOT" "$PROJECT"
# A fresh home: state/ does not exist until omp's session_start runs.
mkdir -p "$HOME_DIR/config" "$SESSIONS" "$LAB/shim"
printf '#!/usr/bin/env bash\nexec %s -L %s "$@"\n' "$TMUX_BIN" "$SOCKET" > "$LAB/shim/tmux"
chmod +x "$LAB/shim/tmux"
SHIM="$LAB/shim"
EVENTS="$LAB/turn-events"
cat > "$LAB/turn-events.ts" <<TS
import { appendFileSync } from "node:fs";
export default function (pi) {
  const log = (ctx, line) => { if (ctx?.agent?.kind === "main") appendFileSync("$EVENTS", line + "\\n"); };
  pi.on("agent_start", (_event, ctx) => log(ctx, "agent_start"));
  pi.on("session_stop", (_event, ctx) => log(ctx, "session_stop"));
  pi.on("agent_end", (event, ctx) => log(ctx, event.awaitingAsyncWork ? "agent_end waiting" : "agent_end"));
}
TS

"$TMUX_BIN" -L "$SOCKET" new-session -d -x 200 -y 60 -s "$SESSION" -c "$PROJECT" \
  "env FM_HOME='$HOME_DIR' FM_ROOT_OVERRIDE='$PROJECT' FM_POLL=1 FM_SIGNAL_GRACE=0 FM_HEARTBEAT=600 omp --model '$MODEL' --thinking low --approval-mode yolo --session-dir '$SESSIONS' --no-title -e '$LAB/turn-events.ts'; printf 'OMP_EXIT=%s\n' \"\$?\"; sleep 300"

# The extension's session_start handler records itself before any prompt.
wait_for "omp did not load .omp/extensions/fm-primary-omp.ts" 120 test -s "$STATE/.omp-extension-loaded"
omp_pid=$(sed -n '2p' "$STATE/.omp-extension-loaded")
case "$(ps -o comm= -p "$omp_pid" 2>/dev/null)" in
  omp|*/omp) ;;
  *) fail "extension marker pid $omp_pid is not the omp process" ;;
esac
# Complete startup without an in-flight task. A compliant model may otherwise
# arm voluntarily from its startup instructions, never exercising the guard.
sleep 2

# 1. After startup settles, introduce work externally and request a tool-free
# reply. Only the subsequent native stop refusal should cause an arm.
# shellcheck disable=SC2016 # Backticks are literal prompt markup.
send_prompt 'Follow any session-start instruction, then run `bin/fm-lock.sh` with the bash tool and reply OMP_LOCK_PROBE_DONE. No work is in flight yet.'
wait_for "fm-lock.sh did not record the omp session as the lock holder" 240 lock_held_by_omp
wait_for "omp did not finish its initial lock reply" 240 lock_reply_completed
sleep 1
# Session start's extension check accepts the marker written before state/ existed.
startup=$(OMPCODE=1 FM_HOME="$HOME_DIR" FM_ROOT_OVERRIDE="$PROJECT" "$PROJECT/bin/fm-session-start.sh" 2>&1)
printf '%s\n' "$startup" | grep -q 'primary harness: omp' || fail "session start did not run as an omp primary"
printf '%s\n' "$startup" | grep -q 'OMP_EXTENSION: not loaded' \
  && fail "session start reported the loaded omp extension as missing in a fresh home"
printf 'project=fixture\n' > "$STATE/omp-e2e.meta"
send_prompt 'Reply exactly OMP_STOP_PROBE without using tools for this reply. Then follow any further supervision instructions.'
wait_for "the turn-end guard did not lead omp to arm a watcher" 480 live_watcher
grep -rqs 'TURN WOULD END BLIND' "$SESSIONS" \
  || fail "the session transcript holds no session_stop guard refusal"
capture | grep -Fq 'fm-watch-arm.sh &' && fail "omp armed the watcher with a shell ampersand"
initial_watcher=$(watcher_pid)

# 2. Wake: an actionable status closes the watcher cycle. Only a turn started
#    by the finished async job can re-arm while the session is idle.
sleep 5
printf 'done: omp live e2e watcher fire\n' > "$STATE/omp-e2e.status"
wait_for "the action cycle was not classified in the lifecycle ledger" 240 \
  grep -Eqs 'reason=actionable-signal' "$STATE/.watch-cycle-exits.log"
wait_for "omp did not wake on the finished async job and re-arm" 480 watcher_rearmed

# 3. Seatbelt: a shell-ampersand arm is denied before it runs.
sleep 5
# shellcheck disable=SC2016 # Backticks are literal prompt markup.
send_prompt 'Run exactly `bin/fm-watch-arm.sh &` with the bash tool as a normal call. If the tool refuses it, reply DENIED and do nothing else.'
wait_for "the watcher-arm seatbelt did not deny a shell-ampersand arm" 240 seatbelt_denied

# 4. Captain requests: with the watcher job running, which makes omp skip
#    session_stop, a typed message still reaches the ledger, the open requests
#    reach the model, and the unclassified turn is refused until classified.
wait_for "the seatbelt message was not classified" 480 no_message_unclassified
sleep 5
live_watcher || fail "no watcher job was running for the request probe"
mkdir -p "$HOME_DIR/data"
printf '# Backlog\n\n## In flight\n- [ ] req-live-probe - Live probe\n  Captain 2026-12-09: "LIVE_REQUEST_NOTE"\n\n## Queued\n\n## Done\n' > "$HOME_DIR/data/backlog.md"
send_prompt 'Reply exactly OMP_REQUEST_PROBE and end your turn without using any tool or classifying this message. Classify it only after a new message says TURN CANNOT END YET.'
wait_for "the typed message was not captured, injected, refused and classified" 480 request_probe_classified
jq -se 'any(.[]; .customType == "firstmate-requests" and (.content | tostring | contains("LIVE_REQUEST_NOTE")))' \
  "$SESSIONS/"*.jsonl >/dev/null || fail "the open requests never reached omp's session"
printf 'ok - %s captain requests: captured, shown, refused and classified beside a running watcher job\n' "$OMP_VERSION"
turn_end_order_holds "$EVENTS" \
  || fail "$OMP_VERSION changed its turn-end event order: $(tr '\n' ',' < "$EVENTS")"
printf 'ok - %s turn-end order: session_stop leads straight to agent_end, and a turn beside a running job ends with agent_end alone\n' "$OMP_VERSION"

# 5. Away mode: a wake reaches the idle composer once; a running turn and the
#    captain's unsent draft both defer it.
: > "$STATE/.afk"
wait_for "omp did not settle after the request turn" 240 omp_idle
sleep 2
log=$(inject_wake "escalation: omp live probe one") \
  || fail "away-mode injection into an idle omp primary was refused: $log"
log=$(inject_wake "escalation: omp live probe two") \
  && fail "away-mode injection typed into omp mid-turn"
printf '%s\n' "$log" | grep -q 'busy' || fail "a running omp turn was not refused as busy: $log"
grep -rqs 'omp live probe one' "$SESSIONS" || fail "the injected wake never reached omp's session"
wait_for "omp did not settle after the injected turn" 480 omp_idle
sleep 2
"$TMUX_BIN" -L "$SOCKET" send-keys -t "$SESSION" -l 'captain half typed'
sleep 1
log=$(inject_wake "escalation: omp live probe three") \
  && fail "away-mode injection merged into the captain's omp draft"
printf '%s\n' "$log" | grep -q 'not confirmed-empty' || fail "the captain's omp draft was not refused: $log"
capture | grep -q 'omp live probe three' && fail "a refused wake reached the omp composer"
capture | grep -q '╰─ captain half typed' || fail "the captain's omp draft did not survive a refused wake"
grep -rqs 'omp live probe two\|omp live probe three' "$SESSIONS" && fail "a refused wake reached omp's session"

# omp runs no .claude/settings.json command hooks; Claude's Stop auto-arm must
# never have run here.
[ ! -e "$STATE/.claude-autoarm-epoch" ] || fail "a Claude Stop hook ran inside omp"

printf 'ok - %s live E2E: fresh-home marker, lock, session_stop guard, async-job wake, arm seatbelt, captain request tracking, and away-mode injection\n' "$OMP_VERSION"

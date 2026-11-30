#!/usr/bin/env bash
# Native command transport keeps the existing primary composer boundary.
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LAB=$(fm_test_tmproot fm-omp-reset-submit)
FM_TEST_CLEANUP_DIRS+=("$LAB")
trap fm_test_cleanup EXIT
mkdir -p "$LAB/home/state" "$LAB/root/bin" "$LAB/fakebin" "$LAB/helper-bin"
ln -s "$ROOT/bin" "$LAB/bin"
for owner in "$ROOT"/bin/*; do
  [ "${owner##*/}" = fm-omp-reset-submit.sh ] || ln -s "$owner" "$LAB/helper-bin/${owner##*/}"
done
cp "${FM_RESET_HELPER_SOURCE:-$ROOT/bin/fm-omp-reset-submit.sh}" "$LAB/helper-bin/"
HELPER="$LAB/helper-bin/fm-omp-reset-submit.sh"
bash -s -- "$ROOT" <<'SH'
set -eu
. "$1/bin/fm-backend.sh"
fm_backend_source herdr
fm_backend_herdr_capture_ansi() { printf '%s\n' "$capture"; }
fm_backend_herdr_agent_identity_raw() { printf '%s' "$fixture_identity"; }
capture=$(cat "$1/tests/fixtures/omp-reset/herdr-empty.ansi")
fixture_identity=''
[ "$(FM_COMPOSER_HARNESS=omp fm_backend_composer_state herdr fm-lab-reset:w1:p1)" = unknown ] \
  || { echo 'missing native identity must keep the captured composer unknown' >&2; exit 1; }
fixture_identity=$'omp\tidle'
[ "$(FM_COMPOSER_HARNESS=omp fm_backend_composer_state herdr fm-lab-reset:w1:p1)" = empty ] \
  || { echo 'the captured empty omp composer must be accepted with a verified idle identity' >&2; exit 1; }
capture=$'╭── omp ─╮\n╰─ real draft ─╯'
[ "$(FM_COMPOSER_HARNESS=omp fm_backend_composer_state herdr fm-lab-reset:w1:p1)" = pending ]
capture='$ '
[ "$(FM_COMPOSER_HARNESS=omp fm_backend_composer_state herdr fm-lab-reset:w1:p1)" = unknown ]
SH
git init -q "$LAB/root"
touch "$LAB/root/AGENTS.md"
mkdir -p "$LAB/root/.omp/extensions"
cp "$ROOT/.omp/extensions/fm-primary-omp.ts" "$LAB/root/.omp/extensions/"
extension_version=$(perl -MDigest::SHA=sha256_hex -0777 -ne 'print "sha256:", sha256_hex($_)' "$LAB/root/.omp/extensions/fm-primary-omp.ts")
printf '%s\n%s\n' "$extension_version" "$$" > "$LAB/home/state/.omp-extension-loaded"
printf '%s\n' "$$" > "$LAB/home/state/.lock"
cat > "$LAB/fakebin/tmux" <<'SH'
#!/usr/bin/env bash
case "$1" in
  display-message)
    if [[ "$(cat "$PROBE/mode")" =~ ^(busy|background)$ ]]; then echo '3 2'; else echo '3 1'; fi
    ;;
  capture-pane)
    if [ -f "$PROBE/takeover" ]; then
      case "$(cat "$PROBE/takeover")" in
        flag) touch "$FM_STATE_OVERRIDE/.afk" ;;
        owner) printf 'none\t-\tomp\n' > "$FM_STATE_OVERRIDE/.afk-daemon-terminal" ;;
        hold) touch "$FM_STATE_OVERRIDE/.captain-hold" ;;
        extension) printf '\n' >> "$FM_ROOT_OVERRIDE/.omp/extensions/fm-primary-omp.ts" ;;
      esac
    fi
    mode=$(cat "$PROBE/mode")
    case "$mode" in
      unknown) echo '$ ' ;;
      busy|background) printf '  󱊷 Working…\n╭── omp ─╮\n╰─       ─╯\n' ;;
      draft) printf '╭── omp ─╮\n╰─ draft ─╯\n' ;;
      *) printf '╭── omp ─╮\n╰─       ─╯\n' ;;
    esac
    ;;
  send-keys)
    if [ "$(cat "$PROBE/mode")" = transport-failure ]; then
      printf 'transport stdout witness\n'
      printf 'transport stderr witness\n' >&2
      exit 7
    fi
    printf '%s\n' "$*" >> "$PROBE/sent"
    if [ "$4" = -l ]; then
      printf '%s' "$5" > "$PROBE/trigger"
      # Typing arrives after the empty capture, before the transport write.
      printf 'Wai%s' "$5" > "$PROBE/composer"
    elif [ "$4" = Enter ]; then
      cat "$PROBE/composer" > "$PROBE/submitted"
    fi
    ;;
esac
SH
chmod +x "$LAB/fakebin/tmux"
export PROBE="$LAB" FM_HOME="$LAB/home" FM_STATE_OVERRIDE="$LAB/home/state" FM_ROOT_OVERRIDE="$LAB/root"
export FM_SUPERVISOR_TARGET='%42' FM_SUPERVISOR_BACKEND=tmux OMPCODE=1
export PATH="$LAB/fakebin:$PATH"
echo empty > "$LAB/mode"
check_refuses() {
  local reason=$1 message=$2 err
  shift 2
  if err=$("$@" check "$$" 2>&1 >/dev/null); then fail "$message"; fi
  assert_contains "$err" "$reason" "$message: the refusal must name its unmet condition"
}
for loaded in missing outdated foreign; do
  case "$loaded" in
    missing) rm -f "${LAB:?}/home/state/.omp-extension-loaded" ;;
    outdated) printf 'sha256:0000000000000000000000000000000000000000000000000000000000000000\n%s\n' "$$" > "$LAB/home/state/.omp-extension-loaded" ;;
    foreign) printf '%s\n1\n' "$extension_version" > "$LAB/home/state/.omp-extension-loaded" ;;
  esac
  check_refuses 'loaded omp reset extension does not match' "$loaded receiver permitted readiness" "$HELPER"
  "$HELPER" recover-check "$$" || fail "$loaded receiver suppressed owned supervision recovery"
  if "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$"; then fail "$loaded receiver permitted trigger submission"; fi
  [ ! -e "$LAB/sent" ] || fail "$loaded receiver left trigger bytes in the composer"
done
printf '%s\n%s\n' "$extension_version" "$$" > "$LAB/home/state/.omp-extension-loaded"
for signal in flag owner; do
  if [ "$signal" = flag ]; then
    touch "$LAB/home/state/.afk"
  else
    printf 'none\t-\tomp\n' > "$LAB/home/state/.afk-daemon-terminal"
  fi
  check_refuses 'away mode is active' "$signal permitted reset readiness while away" "$HELPER"
  "$HELPER" recover-check "$$" || fail "$signal suppressed owned-home supervision recovery"
  if "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$"; then fail "$signal permitted reset transport while away"; fi
  [ ! -e "$LAB/sent" ] || fail "$signal typed a reset trigger while away"
  rm -f "${LAB:?}/home/state/.afk" "${LAB:?}/home/state/.afk-daemon-terminal"
done
for record in $'none\t-\tdesktop' $'none\t-\tnative' $'none\t-\tomp-extra' $'none\t-\tomp\nextra'; do
  printf '%s\n' "$record" > "$LAB/home/state/.afk-daemon-terminal"
  "$HELPER" check "$$" || fail 'unrelated or malformed owner record selected omp away'
done
rm -f "${LAB:?}/home/state/.afk-daemon-terminal"
for mode in draft unknown; do
  echo "$mode" > "$LAB/mode"
  if "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$"; then fail "transport accepted $mode composer"; fi
  [ ! -e "$LAB/sent" ] || fail "transport typed into $mode composer"
done
echo empty > "$LAB/mode"
for signal in flag owner hold extension; do
  echo "$signal" > "$LAB/takeover"
  if "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$"; then fail "$signal takeover during composer inspection permitted transport"; fi
  [ ! -e "$LAB/sent" ] || fail "$signal takeover typed a trigger"
  if [ "$signal" = extension ]; then
    extension_version=$(perl -MDigest::SHA=sha256_hex -0777 -ne 'print "sha256:", sha256_hex($_)' "$LAB/root/.omp/extensions/fm-primary-omp.ts")
    printf '%s\n%s\n' "$extension_version" "$$" > "$LAB/home/state/.omp-extension-loaded"
  fi
  [ "$signal" = hold ] || "$HELPER" recover-check "$$" || fail 'takeover suppressed continuation'
  rm -f "${LAB:?}/takeover" "${LAB:?}/home/state/.afk" "${LAB:?}/home/state/.afk-daemon-terminal" "${LAB:?}/home/state/.captain-hold"
done
echo background > "$LAB/mode"
"$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" || fail 'background-job display blocked the native idle-checked reset trigger'
[ ! -e "$LAB/submitted" ] || fail 'background trigger sent external Enter'
: > "$LAB/sent"
echo empty > "$LAB/mode"
"$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" || fail 'empty idle primary was refused'
[ ! -e "$LAB/submitted" ] || fail 'transport submitted the interleaved Wai draft'
[ "$(wc -l < "$LAB/sent" | tr -d ' ')" = 1 ] || fail 'expected one literal trigger and no external Enter'
assert_contains "$(cat "$LAB/sent")" $'\033[?9001;4660;22136;4660;4660;4660;4660;22136;39612~' 'native trigger nonce was not encoded exactly'
[ "$(cat "$LAB/trigger")" = $'\033[200~\033[?9001;4660;22136;4660;4660;4660;4660;22136;39612~\033[201~' ] \
  || fail 'reset trigger must travel as a bracketed paste rather than a swallowed terminal reply'
echo transport-failure > "$LAB/mode"
rc=0
"$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" || rc=$?
[ "$rc" -eq 7 ] || fail 'submit must retain the transport exit status'
[ -f "$LAB/home/state/.omp-reset-submit.log" ] || fail 'submit attempts must have a home state log'
jq -es '
  . as $events |
  [.[] | select(.event == "finished")] as $finished |
  ($finished | length) > 1 and
  all(.[]; .timestamp | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")) and
  ($finished | map(.attempt) | unique | length) == ($finished | length) and
  any($finished[]; .status == 0) and
  any($finished[]; .status == 1 and (.output | contains("composer"))) and
  any($finished[]; .status == 7 and
    (.output | contains("transport stdout witness")) and
    (.output | contains("transport stderr witness"))) and
  all($finished[]; .attempt as $attempt |
    any($events[]; .event == "started" and .attempt == $attempt))
' "$LAB/home/state/.omp-reset-submit.log" >/dev/null || fail 'attempt log must retain timestamps, separate attempts, refusal output and exact statuses'
cat > "$LAB/fakebin/herdr" <<'PYHERDR'
#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
args = sys.argv[1:]
assert args[-2:] == ["--session", "fm-lab-review-herdr-output"], args
probe = Path(os.environ["PROBE"])
with (probe / "herdr-calls.jsonl").open("a") as calls:
    calls.write(json.dumps(args) + "\n")
if args[:2] == ["status", "--json"]:
    print(json.dumps({"server": {"running": True}, "client": {"protocol": 22, "version": "0.9.5"}}))
elif args[:2] == ["pane", "get"]:
    print(json.dumps({"result": {"pane": {"pane_id": "w1:p1"}}}))
elif args[:2] == ["pane", "read"]:
    mode = (probe / "mode").read_text().strip()
    if mode == "draft":
        print("╭── omp ─╮\n╰─ real draft ─╯")
    else:
        sys.stdout.write(Path(os.environ["HERDR_STUB_CAPTURE"]).read_text())
elif args[:2] == ["agent", "get"]:
    mode = (probe / "mode").read_text().strip()
    print(json.dumps({"result": {"agent": {"agent": "omp" if mode != "unknown" else "shell", "agent_status": "idle"}}}))
elif args[:2] == ["pane", "send-text"]:
    (probe / "herdr-trigger").write_text(args[3])
    print("HERDR_TRANSPORT_STDOUT_WITNESS")
    print("HERDR_TRANSPORT_STDERR_WITNESS: injected pane send failure", file=sys.stderr)
    sys.exit(7 if (probe / "mode").read_text().strip() == "transport-failure" else 0)
else:
    raise AssertionError(args)
PYHERDR
chmod +x "$LAB/fakebin/herdr"
export HERDR_STUB_CAPTURE="$ROOT/tests/fixtures/omp-reset/herdr-empty.ansi"
export FM_SUPERVISOR_TARGET='fm-lab-review-herdr-output:w1:p1' FM_SUPERVISOR_BACKEND=herdr
echo transport-failure > "$LAB/mode"
rc=0
"$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" > "$LAB/herdr-helper.out" 2>&1 || rc=$?
[ "$rc" -eq 7 ] || fail "Herdr submit must retain the exact transport exit status 7: rc=$rc output=$(cat "$LAB/herdr-helper.out")"
for witness in HERDR_TRANSPORT_STDOUT_WITNESS HERDR_TRANSPORT_STDERR_WITNESS; do
  assert_contains "$(cat "$LAB/herdr-helper.out")" "$witness" 'Herdr submit must expose both send diagnostic streams'
  jq -es --arg witness "$witness" 'last | .status == 7 and (.output | contains($witness))' \
    "$LAB/home/state/.omp-reset-submit.log" >/dev/null || fail 'Herdr finished attempt must retain both send diagnostic streams and status 7'
done
[ "$(cat "$LAB/herdr-trigger")" = "$(cat "$LAB/trigger")" ] || fail 'Herdr must send the same literal frame without external Enter'
for mode in transport-failure empty; do
  echo "$mode" > "$LAB/mode"
  rc=0
  bash -c '. "$1/bin/fm-backend.sh"; fm_backend_source herdr; fm_backend_herdr_send_literal "$FM_SUPERVISOR_TARGET" "literal"' \
    _ "$ROOT" > "$LAB/herdr-quiet.out" 2> "$LAB/herdr-quiet.err" || rc=$?
  if [ "$mode" = transport-failure ]; then expected=7; else expected=0; fi
  [ "$rc" -eq "$expected" ] || fail 'default Herdr literal send must retain its exact status'
  [ ! -s "$LAB/herdr-quiet.out" ] && [ ! -s "$LAB/herdr-quiet.err" ] || fail 'existing Herdr literal callers must remain silent'
done
echo transport-failure > "$LAB/mode"
verdict=$(bash -c '. "$1/bin/fm-backend.sh"; fm_backend_send_text_submit herdr "$FM_SUPERVISOR_TARGET" literal 1 0 0' _ "$ROOT")
[ "$verdict" = send-failed ] || fail 'Herdr send verdict must not contain transport output'
echo empty > "$LAB/mode"
"$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" || fail 'Herdr successful literal send must remain successful'
jq -es 'last | .status == 0 and (.output | contains("HERDR_TRANSPORT_STDOUT_WITNESS")) and (.output | contains("HERDR_TRANSPORT_STDERR_WITNESS"))' \
  "$LAB/home/state/.omp-reset-submit.log" >/dev/null || fail 'Herdr successful attempt must retain both streams and status 0'
sends=$(jq -sc '[.[] | select(.[0:2] == ["pane", "send-text"])] | length' "$LAB/herdr-calls.jsonl")
for condition in draft unknown hold away lock; do
  echo empty > "$LAB/mode"
  case "$condition" in
    draft|unknown) echo "$condition" > "$LAB/mode" ;;
    hold) touch "$LAB/home/state/.captain-hold" ;;
    away) touch "$LAB/home/state/.afk" ;;
    lock) printf '1\n' > "$LAB/home/state/.lock" ;;
  esac
  rc=0
  "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$" || rc=$?
  [ "$rc" -eq 1 ] || fail "Herdr $condition must refuse before transport"
  jq -es 'last | .status == 1 and (.output | contains("HERDR_TRANSPORT_STDOUT_WITNESS") | not)' \
    "$LAB/home/state/.omp-reset-submit.log" >/dev/null || fail 'Herdr refusal must log its status without a send witness'
  [ "$(jq -sc '[.[] | select(.[0:2] == ["pane", "send-text"])] | length' "$LAB/herdr-calls.jsonl")" = "$sends" ] || fail "Herdr $condition refusal reached send-text"
  rm -f "${LAB:?}/home/state/.captain-hold" "${LAB:?}/home/state/.afk"
  printf '%s\n' "$$" > "$LAB/home/state/.lock"
done
export FM_SUPERVISOR_TARGET='%42' FM_SUPERVISOR_BACKEND=tmux
echo empty > "$LAB/mode"
fm_git_worktree "$LAB/task-repo" "$LAB/task" fm-task
touch "$LAB/task/AGENTS.md"
mkdir -p "$LAB/task/bin"
check_refuses 'not the home primary checkout' 'task directory was accepted as a primary' env FM_ROOT_OVERRIDE="$LAB/task" "$HELPER"
printf '1\n' > "$LAB/home/state/.lock"
check_refuses 'does not hold the home session lock' 'another lock holder was accepted' "$HELPER"
printf '%s\n' "$$" > "$LAB/home/state/.lock"
for bad in 'bad nonce' abc123 12345678123412341234123456789abc ''; do
  rc=0
  "$HELPER" submit "$bad" "$$" || rc=$?
  [ "$rc" -eq 2 ] || fail 'malformed nonce must be rejected as a usage error before encoding'
done
check_refuses 'primary pane could not be found' 'transport guessed a pane' \
  env -u FM_SUPERVISOR_TARGET -u FM_SUPERVISOR_BACKEND -u TMUX_PANE -u HERDR_ENV -u HERDR_PANE_ID "$HELPER"
touch "$LAB/home/state/.captain-hold"
if "$HELPER" submit 12345678-1234-1234-1234-123456789abc "$$"; then fail 'transport ignored global hold'; fi
check_refuses 'a captain hold is active' 'readiness check ignored global hold' "$HELPER"
if "$HELPER" recover-check "$$"; then fail 'recovery ignored global hold'; fi
pass 'omp reset transport: one literal trigger, no external Enter, no guessed pane or global hold bypass'

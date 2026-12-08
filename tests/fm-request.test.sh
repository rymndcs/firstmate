#!/usr/bin/env bash
# Captain request tracking through bin/fm-request.sh: capture, injection
# receipts, classification, the turn-end refusal and release, reported closing,
# and the stale-request check.
set -u
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
TMP_ROOT=$(fm_test_tmproot fm-request)
FM_TEST_CLEANUP_DIRS+=("$TMP_ROOT")
trap fm_test_cleanup EXIT
fm_git_identity fmtest fmtest@example.invalid

make_home() {  # <name>: a plain primary checkout using the real scripts
  HOME_DIR="$TMP_ROOT/$1"
  mkdir -p "$HOME_DIR/state" "$HOME_DIR/data" "$HOME_DIR/config"
  git init -q "$HOME_DIR"
  cp -R "$ROOT/bin" "$HOME_DIR/bin"
  cp "$ROOT/.tasks.toml" "$HOME_DIR/"
  : > "$HOME_DIR/AGENTS.md"
  backlog 'req-alpha - Ship alpha (repo: x)' 'Captain 2026-12-09: "please ship alpha"'
}

backlog() {  # [<item> <body>]
  {
    printf '# Backlog\n\n## In flight\n'
    [ "$#" -eq 0 ] || printf -- '- [ ] %s\n  %s\n' "$1" "$2"
    printf '\n## Queued\n\n## Done\n'
  } > "$HOME_DIR/data/backlog.md"
}

req() {
  (cd "$HOME_DIR" && env -u FM_ROOT_OVERRIDE -u FM_STATE_OVERRIDE -u FM_DATA_OVERRIDE \
    FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-request.sh" "$@")
}
say() { printf '%s' "$1" | req capture; }
deliver() {
  local ids
  ids=$(req inject | sed -n 1p)
  # shellcheck disable=SC2086 # Line 1 is a list of plain m-ids.
  req receipt $ids
}
guard() { OUT=$(req guard 2>&1); STATUS=$?; }
stop() {
  OUT=$(printf '{"stop_hook_active":%s}' "$1" | FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-turnend-guard.sh" "${@:2}" 2>&1)
  STATUS=$?
}

test_capture_keeps_exact_words_and_skips_machine_input() {
  local prompt
  make_home capture
  [ "$(say $'do "this"\nand $that \xe2\x9c\x93')" = m1 ] || fail 'first captain message was not m1'
  assert_contains "$(req list)" $'do "this"\n  and $that \xe2\x9c\x93' 'the ledger changed his words'
  for prompt in $'\xE2\x81\xA3FIRSTMATE_OP: v1 watcher: x' $'\xE2\x81\xA3Supervisor x' \
    $'[fm-from-firstmate]\xE2\x81\xA3x' '<task-notification>x' '  '; do
    [ -z "$(say "$prompt")" ] || fail "machine input was captured: $prompt"
  done
  pass 'capture: exact words kept, operational input and notices skipped'
}

test_capture_only_in_the_main_primary() {
  local child
  make_home scope
  git -C "$HOME_DIR" add AGENTS.md bin && git -C "$HOME_DIR" commit -qm base
  git -C "$HOME_DIR" worktree add -q "$HOME_DIR/task" && mkdir "$HOME_DIR/task/state" "$HOME_DIR/task/data"
  [ -z "$(printf hello | FM_HOME="$HOME_DIR/task" "$HOME_DIR/task/bin/fm-request.sh" capture)" ] \
    || fail 'a task worktree captured a message'
  printf 'mate-a\n' > "$HOME_DIR/.fm-secondmate-home"
  [ -z "$(say hello)" ] || fail 'a secondmate home captured a message'
  rm -f "${HOME_DIR:?}/.fm-secondmate-home"
  bash -c 'exec -a claude sleep 60' & child=$!
  fm_wait_for_claude "$child"
  printf '%s\n' "$child" > "$HOME_DIR/state/.lock"
  [ -z "$(say hello)" ] || fail 'a session without the fleet lock captured a message'
  kill "$child"; wait "$child" 2>/dev/null
  [ "$(say hello)" = m1 ] || fail 'a dead lock holder blocked capture'
  pass 'capture: secondmate homes and lock-refused sessions are inert'
}

fm_wait_for_claude() {  # exec replaces the process name before sleep starts
  until [ "$(ps -o args= -p "$1" | cut -d' ' -f1)" = claude ]; do :; done
}

test_guard_refuses_until_each_message_is_classified() {
  make_home guard
  guard; expect_code 0 "$STATUS" 'no captured message must allow the stop'
  say 'ship beta' >/dev/null; say 'why?' >/dev/null
  deliver
  guard; expect_code 2 "$STATUS" 'unclassified messages must refuse the stop'
  assert_contains "$OUT" 'ship beta' 'the refusal must quote the message'
  req classify m1 request req-missing 2>/dev/null && fail 'a request was linked to a missing item'
  req classify m1 request 2>/dev/null && fail 'a request was classified without an item'
  req classify m1 decision data/none.md 2>/dev/null && fail 'a decision was accepted without its record'
  req classify m1 whatever 2>/dev/null && fail 'an unknown classification was accepted'
  req classify m1 question data/d.md 2>/dev/null && fail 'a question was accepted with a record path'
  req classify m9 discussion 2>/dev/null && fail 'an unknown message was classified'
  req classify m1 request req-alpha || fail 'an open item was refused'
  guard; expect_code 2 "$STATUS" 'one remaining message must still refuse the stop'
  req classify m2 question || fail 'question was refused'
  guard; expect_code 0 "$STATUS" 'classified messages must release the stop'
  say decided >/dev/null; deliver; : > "$HOME_DIR/data/d.md"
  req classify m3 decision data/d.md || fail 'a recorded decision was refused'
  assert_not_contains "$(req open)" 'data/d.md' 'a decision record was listed as a request'
  guard; [ "$STATUS" = 0 ] || fail "a recorded decision must release the stop: $OUT"
  pass 'guard: every message needs a valid classification'
}

test_turnend_guard_never_waives_the_refusal() {
  make_home turnend
  backlog
  say 'ship beta' >/dev/null; deliver
  : > "$HOME_DIR/state/.captain-hold"
  stop false --omp; expect_code 2 "$STATUS" 'a captain hold must not waive classification'
  stop true --omp; expect_code 2 "$STATUS" 'a repeated omp stop must stay refused'
  stop true --claude; expect_code 2 "$STATUS" 'a repeated Claude stop must stay refused'
  assert_contains "$OUT" 'ship beta' 'the turn-end refusal lost the message'
  OUT=$(FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-turnend-guard.sh" --omp 2>&1 </dev/null); STATUS=$?
  expect_code 2 "$STATUS" 'an unreadable hook payload must not waive classification'
  req classify m1 discussion
  stop true --omp; expect_code 0 "$STATUS" 'classification must release the stop'
  rm -f "${HOME_DIR:?}/state/.captain-hold"
  say 'ship gamma' >/dev/null; deliver
  stop false --omp; expect_code 2 "$STATUS" 'a new message must refuse the stop'
  req classify m2 discussion; : > "$HOME_DIR/state/task.meta"
  stop true --omp; expect_code 2 "$STATUS" 'a request refusal used up the supervision refusal'
  assert_contains "$OUT" 'TURN WOULD END BLIND' 'the second refusal was not about supervision'
  stop true --omp; expect_code 0 "$STATUS" 'supervision must still refuse only once per turn'
  say 'ship delta' >/dev/null; deliver
  stop false --omp; req classify m3 discussion
  stop false --omp; stop true --omp
  expect_code 0 "$STATUS" 'an interrupted request refusal leaked into a later turn'
  pass 'turn-end guard: no loop guard or hold waives an unclassified message'
}

test_failed_turn_skips_only_the_request_check() {
  make_home failed-turn
  backlog
  say 'ship beta' >/dev/null; deliver
  stop false --omp --turn-failed; expect_code 0 "$STATUS" 'a failed provider was called again to classify a message'
  [ -z "$OUT" ] || fail "the allowed failed turn printed: $OUT"
  : > "$HOME_DIR/state/task.meta"
  stop false --omp --turn-failed; expect_code 2 "$STATUS" 'a failed turn skipped the supervision refusal'
  assert_contains "$OUT" 'TURN WOULD END BLIND' 'the failed turn was not refused for supervision'
  assert_not_contains "$OUT" 'ship beta' 'the failed turn was refused for a captain message'
  stop true --omp --turn-failed; expect_code 0 "$STATUS" 'a provider that keeps failing was refused more than once'
  stop false --omp; expect_code 2 "$STATUS" 'the next working turn was not refused'
  assert_contains "$OUT" 'ship beta' 'a failed turn lost the unclassified message'
  pass 'turn-end guard: a failed turn skips only the request check'
}

test_injection_receipt_is_required() {
  make_home receipt
  say 'hello' >/dev/null
  OUT=$(req inject)
  [ "$(printf '%s\n' "$OUT" | sed -n 1p)" = m1 ] || fail 'inject must name the messages it covers'
  assert_contains "$OUT" 'please ship alpha' 'inject must carry each request note'
  assert_contains "$OUT" 'req-alpha' 'inject must carry each request id'
  assert_contains "$OUT" 'owner: NONE' 'inject must carry each owner'
  assert_contains "$OUT" 'age: 0h' 'inject must carry each age'
  req classify m1 discussion
  guard; expect_code 2 "$STATUS" 'a missing receipt must refuse the stop'
  assert_contains "$OUT" 'please ship alpha' 'the refusal must deliver the missed list'
  guard; expect_code 0 "$STATUS" 'the delivered list must release the next stop'
  [ -z "$(req inject)" ] || fail 'inject repeated with no new captain message'
  pass 'receipt: a turn without the injected list is refused once, with the list'
}

test_unreadable_state_allows_loudly() {
  make_home unreadable
  say 'hello' >/dev/null
  rm -f "${HOME_DIR:?}/data/captain-messages.jsonl"; mkdir "$HOME_DIR/data/captain-messages.jsonl"
  guard; expect_code 3 "$STATUS" 'an unreadable ledger must be its own outcome'
  stop false --omp; expect_code 0 "$STATUS" 'an unreadable ledger must not trap the session'
  assert_contains "$OUT" 'REQUEST TRACKING IS OFF' 'the allowed stop must say tracking is off'
  stop false --claude
  printf '%s\n' "$OUT" | grep '^{' | jq -e '.systemMessage | contains("REQUEST TRACKING IS OFF")' >/dev/null \
    || fail 'Claude must show the warning to the captain'
  OUT=$(printf '{"prompt":"hello"}' | FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-captain-hold-prompt.sh")
  assert_contains "$OUT" 'CAPTAIN MESSAGE NOT RECORDED' 'a message Claude could not record was lost silently'
  assert_contains "$(req stale)" 'REQUEST TRACKING IS OFF' 'the stale check went quiet on an unreadable ledger'
  make_home full-disk
  backlog
  say "$(printf '%02000d' 0)" >/dev/null; deliver; req list >/dev/null
  OUT=$(ulimit -f 1; req guard 2>&1); STATUS=$?
  expect_code 3 "$STATUS" 'a ledger that cannot record a classification must not trap the session'
  printf 'raise SystemExit(1)\n' > "$HOME_DIR/bin/fm-request.py"
  stop false --omp; expect_code 0 "$STATUS" 'a crashed check must not trap the session'
  assert_contains "$OUT" 'REQUEST TRACKING IS OFF' 'a crashed check was silent'
  pass 'unusable ledger: allowed, with a loud warning'
}

test_damaged_line_keeps_enforcing() {
  make_home damaged
  say one >/dev/null
  printf '{"event":"mess' >> "$HOME_DIR/data/captain-messages.jsonl"
  say two >/dev/null
  guard; expect_code 2 "$STATUS" 'one damaged line must not disable enforcement'
  assert_contains "$OUT" 'two' 'a message after the damaged line was lost'
  assert_contains "$OUT" 'line 2' 'the damaged line was not reported'
  make_home damaged-id
  say one >/dev/null; deliver; req classify m1 discussion
  sed -i.bak '1s/.*/{"event":/' "$HOME_DIR/data/captain-messages.jsonl"
  say two >/dev/null
  guard; assert_contains "$OUT" 'two' 'a new message inherited the classification of a damaged one'
  pass 'damaged ledger line: reported, the rest still enforced'
}

test_damaged_line_never_hides_a_request() {
  local line ledger
  make_home damaged-request
  ledger="$HOME_DIR/data/captain-messages.jsonl"
  req own req-alpha until:2999-01-01T00:00
  backlog 'req-beta - Ship beta' 'Captain: "beta"'
  say hello >/dev/null
  sed -i.bak '1s/.*/{"event":"se/' "$ledger"
  OUT=$(req open) || fail 'a lost request line crashed the list'
  assert_contains "$OUT" 'req-alpha' 'a request whose own line is lost was hidden'
  assert_contains "$OUT" 'req-beta' 'a lost line hid another request'
  assert_contains "$(req stale)" 'req-alpha (left the backlog' 'a request whose own line is lost did not wake'
  guard; assert_contains "$OUT" 'req-alpha' 'the refusal lost the damaged request'

  make_home damaged-linked
  say hello >/dev/null; deliver; req classify m1 request req-alpha; backlog
  ledger="$HOME_DIR/data/captain-messages.jsonl"
  sed -i.bak 's/^{"event": "seen".*/{"event":"se/' "$ledger"
  assert_contains "$(req open)" 'req-alpha' 'a request known only from its classified message was hidden'

  make_home damaged-cut
  req stale >/dev/null; backlog
  ledger="$HOME_DIR/data/captain-messages.jsonl"
  sed -i.bak '1s/"title".*//' "$ledger"
  assert_contains "$(req open)" 'req-alpha' 'a request whose cut line still names it was hidden'
  req close req-alpha --reported 'alpha is live'
  [ -z "$(req open)" ] || fail 'a damaged line reopened a request closed after it'

  for line in '{"event":"message","at":1,"id":"m1"}' '{"event":"message","at":1,"id":"1","text":"x"}' \
    '{"event":"message","at":"1","id":"m1","text":"x"}' '{"event":"seen","at":1,"id":"req-x","title":"x","body":7,"state":"Queued"}' \
    '{"event":"own","at":1,"id":"req-alpha","owner":"until:29"}' '{"event":"own","at":1,"id":"req-alpha","owner":"x"}' \
    '{"event":"mess","at":1}' '[]'; do
    make_home damaged-shape
    printf '%s\n' "$line" > "$HOME_DIR/data/captain-messages.jsonl"
    OUT=$(req open 2>&1; req stale 2>&1; say hello 2>&1; req list 2>&1)
    assert_not_contains "$OUT" 'Traceback' "a damaged line crashed a command: $line"
    assert_contains "$OUT" 'OPEN CAPTAIN REQUESTS' "a damaged line hid the requests: $line"
    assert_contains "$OUT" 'DAMAGED LEDGER: line 1' "a damaged line was not reported: $line"
    rm -rf "${HOME_DIR:?}"
  done
  pass 'damaged ledger line: every other request and its own id stay listed'
}

test_request_closes_only_with_a_report() {
  make_home close
  say hello >/dev/null; deliver; req classify m1 request req-alpha
  backlog
  assert_contains "$(req open)" 'please ship alpha' 'a removed item was forgotten'
  assert_contains "$(req open)" 'LEFT THE BACKLOG WITHOUT A REPORT' 'a removed item was not flagged'
  req own req-alpha until:2999-01-01T00:00
  assert_contains "$(req stale)" 'left the backlog without a report' 'a removed item did not wake'
  req close req-alpha --reported ' ' 2>/dev/null && fail 'a request closed with an empty report'
  req close req-alpha 2>/dev/null && fail 'a request closed with no report'
  say 'ship alpha' >/dev/null
  req close req-alpha --reported 'alpha is live' || fail 'a reported close was refused'
  [ -z "$(req open)" ] || fail 'a reported request stayed open'
  req classify m2 request req-alpha req-never 2>/dev/null && fail 'an id that was never a request was linked'
  req classify m2 request req-alpha || fail 'a request already closed with a report could not be linked'
  printf 'ship it again' | FM_REQUEST_NOW=$(($(date +%s) + 60)) req capture >/dev/null
  req classify m3 request req-alpha 2>/dev/null && fail 'a new ask was linked to a request closed before it'
  [ ! -e "$HOME_DIR/state/.captain-requests-open" ] || fail 'supervision still needed with nothing open'
  backlog 'req-alpha - Ship alpha (repo: x)' 'Captain 2026-12-09: "please ship alpha"'
  assert_contains "$(req open)" 'owner: NONE' 'a request asked again stayed closed or kept its old owner'
  pass 'close: a request leaves only with what was reported'
}

test_close_writes_the_note_through_tasks_axi() {
  command -v tasks-axi >/dev/null 2>&1 || { echo 'skip: tasks-axi not found'; return; }
  make_home close-axi
  req close req-alpha --reported 'alpha is live' >/dev/null || fail 'close failed'
  assert_contains "$(cat "$HOME_DIR/data/backlog.md")" '[x] req-alpha' 'the item was not moved to Done'
  grep -Eq 'Reported to the captain [0-9-]{10} [0-9:]{5}: alpha is live' "$HOME_DIR/data/backlog.md" \
    || fail 'the closing note lost what was reported or when'
  make_home close-refused
  req stale >/dev/null
  chmod 555 "$HOME_DIR/data"
  req close req-alpha --reported 'x' 2>/dev/null && fail 'a request closed although tasks-axi failed'
  chmod 755 "$HOME_DIR/data"
  make_home close-manual
  echo manual > "$HOME_DIR/config/backlog-backend"
  req close req-alpha --reported 'x' 2>/dev/null && fail 'a manual backlog item closed while still open in the file'
  pass 'close: the backlog note says what was reported and when'
}

test_stale_check_names_each_request_every_time() {
  local now
  make_home stale
  now=$(date +%s)
  req open >/dev/null
  assert_absent "$HOME_DIR/data/captain-messages.jsonl" 'reading open requests wrote to the home'
  assert_contains "$(req stale)" 'req-alpha (no live owner' 'an ownerless request did not wake'
  assert_contains "$(req stale)" 'req-alpha' 'the second check went quiet'
  [ "$(req stale | wc -l | tr -d ' ')" = 1 ] || fail 'a check must print exactly one line'
  [ -e "$HOME_DIR/state/.captain-requests-open" ] || fail 'an open request must need supervision'
  req own req-alpha check:nothing 2>/dev/null && fail 'a missing check became an owner'
  assert_contains "$(req own req-alpha until:soon 2>&1)" 'YYYY-MM-DDTHH:MM' 'a vague time was not explained'
  req progress req-alpha ' ' 2>/dev/null && fail 'empty progress was recorded'
  req own req-alpha "until:$(date -r $((now + 90000)) +%Y-%m-%dT%H:%M 2>/dev/null || date -d "@$((now + 90000))" +%Y-%m-%dT%H:%M)" \
    || fail 'a scheduled time was refused'
  [ -z "$(req stale)" ] || fail 'an owned, fresh request woke the fleet'
  assert_contains "$(FM_REQUEST_NOW=$((now + 43300)) req stale)" 'no progress for 12h' 'twelve quiet hours did not wake'
  FM_REQUEST_NOW=$((now + 43300)) req progress req-alpha 'waiting on CI'
  [ -z "$(FM_REQUEST_NOW=$((now + 43400)) req stale)" ] || fail 'recorded progress did not quiet the check'
  backlog 'req-alpha - Ship alpha (repo: x)' 'Captain 2026-12-09: "please ship alpha". Half done.'
  FM_REQUEST_NOW=$((now + 86000)) req stale >/dev/null
  assert_not_contains "$(FM_REQUEST_NOW=$((now + 87000)) req stale)" 'no progress' 'a changed note was not progress'
  assert_contains "$(FM_REQUEST_NOW=$((now + 90100)) req stale)" 'no live owner' 'a passed time still counted as an owner'
  pass 'stale check: ownerless or quiet requests wake every time until they move'
}

test_worker_owner_liveness() {
  make_home worker
  mkdir "$HOME_DIR/fakebin"
  printf '#!/usr/bin/env bash\n[ ! -e "%s/dead" ] && echo fm-w1\n' "$HOME_DIR" > "$HOME_DIR/fakebin/tmux"
  chmod +x "$HOME_DIR/fakebin/tmux"
  printf 'window=s:fm-w1\nbackend=tmux\n' > "$HOME_DIR/state/w1.meta"
  req own req-alpha task:w2 2>/dev/null && fail 'an unknown worker became an owner'
  req own req-alpha task:w1 || fail 'a live worker was refused'
  [ -z "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" ] || fail 'a live worker did not count as owner'
  # A slow probe must not hold up the captain's next message.
  printf '#!/usr/bin/env bash\nprintf hello | FM_HOME=%q %q capture >/dev/null; echo fm-w1\n' \
    "$HOME_DIR" "$HOME_DIR/bin/fm-request.sh" > "$HOME_DIR/slow-tmux"
  chmod +x "$HOME_DIR/slow-tmux"; mkdir "$HOME_DIR/slowbin"; mv "$HOME_DIR/slow-tmux" "$HOME_DIR/slowbin/tmux"
  [ -z "$(PATH="$HOME_DIR/slowbin:$PATH" req stale)" ] || fail 'the owner probe blocked message capture'
  assert_contains "$(req list)" 'hello' 'a message typed during the owner probe was lost'
  : > "$HOME_DIR/dead"
  assert_contains "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" 'no live owner' 'a dead worker still counted as owner'
  rm -f "${HOME_DIR:?}/dead"
  printf 'working: x\n' > "$HOME_DIR/state/w1.status"
  touch -t 203001010000 "$HOME_DIR/state/w1.status"
  [ -z "$(PATH="$HOME_DIR/fakebin:$PATH" FM_REQUEST_NOW=$(($(date +%s) + 50000)) req stale)" ] \
    || fail "the worker's own status line was not progress"
  pass 'worker owner: needs a live endpoint; its status lines are progress'
}

test_arm_registers_a_runnable_check() {
  make_home arm
  req arm || fail 'arm failed'
  [ -f "$HOME_DIR/state/captain-requests.check-trust" ] || fail 'the check was not registered'
  assert_contains "$(env -i PATH="$PATH" HOME="$HOME" "$HOME_DIR/state/captain-requests.check.sh")" 'req-alpha' 'the registered check did not report'
  pass 'arm: the stale check is registered for the watcher'
}

test_claude_prompt_hook_captures_and_injects() {
  make_home claude
  OUT=$(printf '{"prompt":"hello there"}' | FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-captain-hold-prompt.sh")
  assert_contains "$OUT" 'please ship alpha' 'the Claude hook did not inject open requests'
  assert_contains "$(req list)" 'hello there' 'the Claude hook did not capture the message'
  req classify m1 discussion
  guard; expect_code 0 "$STATUS" 'the Claude hook left no receipt'
  pass 'Claude prompt hook: captured, injected and receipted'
}

test_open_request_needs_supervision() {
  make_home supervision
  stop false --omp; expect_code 2 "$STATUS" 'an open request with no watcher must refuse a blind stop'
  assert_contains "$OUT" 'Captain requests are open' 'the banner must name the reason'
  pass 'supervision: an open request needs a live watcher with no worker running'
}

test_omp_extension_tracks_every_captain_input() {
  make_home omp
  mkdir -p "$HOME_DIR/.omp/extensions"
  cp "$ROOT/.omp/extensions/fm-primary-omp.ts" "$HOME_DIR/.omp/extensions/"
  OUT=$(cd "$HOME_DIR" && FM_HOME="$HOME_DIR" node --experimental-strip-types --no-warnings --input-type=module 2>&1 <<'JS'
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
const home = process.env.FM_HOME;
const handlers = new Map();
const sent = [], notices = [];
const schema = new Proxy(() => schema, { get: () => schema });
const pi = {
  zod: schema, registerTool() {}, registerCommand() {},
  on(event, handler) { handlers.set(event, [...(handlers.get(event) ?? []), handler]); },
  sendMessage(message, options) { sent.push({ message, options }); },
};
(await import(`${home}/.omp/extensions/fm-primary-omp.ts`)).default(pi);
const ctx = { agent: { kind: "main" }, mode: "rpc", hasPendingMessages: () => false, ui: { notify: text => notices.push(text) } };
const emit = async (event, data, context = ctx) => {
  let result;
  for (const handler of handlers.get(event)) result = (await handler(data, context)) ?? result;
  return result;
};
const check = (ok, text) => { if (!ok) throw new Error(text); };
const request = (...args) => execFileSync(`${home}/bin/fm-request.sh`, args, { encoding: "utf8" });
const answer = { role: "assistant", stopReason: "stop", content: [] };
const end = (extra = {}, last = answer) => emit("agent_end", { messages: [last], ...extra });
const type = text => emit("input", { text, source: "interactive" });
const start = prompt => emit("before_agent_start", { reason: "prompt", prompt });

const sub = { ...ctx, agent: { kind: "sub" } };
await emit("input", { text: "subagent work", source: "rpc" }, sub);
await emit("before_agent_start", { reason: "prompt", prompt: "subagent work" }, sub);
await emit("tool_result", { toolName: "ask", isError: false, content: [{ type: "text", text: "subagent work" }] }, sub);
await emit("before_agent_start", { reason: "revive", prompt: "revived work" });
check(request("list") === "", "a subagent prompt was captured");
await start("command line prompt");
check(request("list").includes("command line prompt"), "a command-line prompt was lost");

await type("ship $& gamma");
check(request("list").includes("ship $& gamma"), "typed text was not recorded before delivery");
const prepared = await start("ship $& gamma");
check(prepared.message.content.includes("please ship alpha"), "open requests were not injected");
check(prepared.message.display === false, "the injected list would clutter the transcript");
check((await start("ship $& gamma")).message, "a discarded preparation counted as delivered");
await emit("message_end", { message: { role: "custom", ...prepared.message } });
check(!(await start("automatic continuation")), "an agent turn with no captain message was injected");
check(!request("list").includes("automatic continuation"), "omp's own prompt was captured");

await end({ willContinue: true });
check(sent.length === 0, "a loop omp already continues was refused");
await end({ willContinue: true, awaitingAsyncWork: true }, { ...answer, stopReason: "aborted" });
check(sent.length === 0, "the captain's interrupt was overridden");
await end({}, { ...answer, stopReason: "error" });
check(sent.length === 0, "a failed provider was retried in a loop");
await emit("agent_end", { messages: [answer] }, { ...ctx, hasPendingMessages: () => true });
check(sent.length === 0, "a queued captain message was talked over");
await emit("agent_end", { messages: [answer] }, sub);
check(sent.length === 0, "a subagent's turn end was refused");
const stop = async (stop_hook_active, stopReason) =>
  (await emit("session_stop", { stop_hook_active, last_assistant_message: { ...answer, stopReason } })).reason ?? "";
check((await stop(false, "stop")).includes("ship $& gamma"), "a working turn stopped with an unclassified message");
check((await stop(true, "error")).includes("TURN WOULD END BLIND"), "a failed turn was not refused for supervision alone");
check(await stop(true, "error") === "", "a provider that keeps failing was called in a loop");
await end({ willContinue: true, awaitingAsyncWork: true });
check(sent.length === 1 && sent[0].options.triggerTurn, "a turn ended unclassified while the watcher job ran");
check(sent[0].message.content.includes("ship $& gamma"), "the refusal lost the message");
check(sent[0].message.content.startsWith("\u2063FIRSTMATE_OP: "), "the refusal could pass for the captain's return");
request("classify", "m1", "discussion"); request("classify", "m2", "request", "req-alpha");
await end({ willContinue: true, awaitingAsyncWork: true });
check(sent.length === 1, "a classified turn was refused");

await type("/model"); await type("!ls"); await type("plain"); await start("plain");
await type("/new"); await emit("session_switch", {}); await start("seeded by omp");
check(!request("list").includes("/model") && !request("list").includes("/new") && !request("list").includes("ls\n"), "an omp command was captured");
const lastRecorded = () => readFileSync(`${home}/data/captain-messages.jsonl`, "utf8").trim().split("\n")
  .map(line => JSON.parse(line)).findLast(event => event.event === "message").text;
for (const handled of ["/model", "/model opus", "/model:opus", "/settings", "/compact", "/fm-reset", "/fm-reset 1234"]) {
  await type(handled); await type("hello"); await start("hello");
  await start("seeded by omp");
  check(lastRecorded() === "hello", `${handled} was recorded`);
  await type("/skill:stow again"); await start("expanded skill text");
  check(lastRecorded() === "/skill:stow again", `${handled} was recorded with another command`);
}
for (const words of ["/settings are wrong, fix them", "/compact keep the plan", "/modelling question", "/afk", "/queue ship it",
  "/fm-reset: it is broken, fix it", "/fm-reset\nis broken, fix it"]) {
  await type(words); await type("steer"); await start("steer"); await start("text omp made of it");
  check(lastRecorded() === words, `${words} was lost`);
}
await type("/skill:stow now"); await type("steer"); await start("steer"); await start("expanded skill text");
check(request("list").includes("/skill:stow now"), "a delivered slash command was lost");
const asked = await emit("tool_result", { toolName: "ask", isError: false, toolCallId: "c", content: [{ type: "text", text: "Other: use blue" }] });
check(request("list").includes("use blue"), "an answer typed in a question dialog was lost");
check(asked.additionalContext.includes("please ship alpha"), "a dialog answer was not followed by the open requests");

await type(""); await start("");
check(request("list").includes("[image]"), "an image-only message was lost");
await emit("tool_result", { toolName: "ask", isError: true, content: [{ type: "text", text: "dialog failed" }] });
check(!request("list").includes("dialog failed"), "a failed dialog was captured as the captain's words");

writeFileSync(`${home}/.fm-secondmate-home`, "mate-a\n");
await type("x".repeat(1 << 20));
rmSync(`${home}/.fm-secondmate-home`);
check(notices.length === 0, `unexpected warning: ${notices}`);
rmSync(`${home}/data/captain-messages.jsonl`); mkdirSync(`${home}/data/captain-messages.jsonl`);
await type("lost?");
check(notices.some(text => text.includes("NOT recorded")), "a failed capture was silent");
await end();
check(sent.length === 1, "an unusable ledger trapped the session");
notices.length = 0;
check(!(await emit("session_stop", { stop_hook_active: true })).decision, "an unusable ledger blocked the stop");
check(notices.some(text => text.includes("REQUEST TRACKING IS OFF")), "the allowed stop was silent");
notices.length = 0;
renameSync(`${home}/bin/fm-request.sh`, `${home}/bin/gone`);
await type("lost?");
check(notices.some(text => text.includes("could not run")), "a missing script was silent");
JS
  ); STATUS=$?
  [ "$STATUS" = 0 ] && [ -z "$OUT" ] || fail "omp extension: $OUT"
  pass 'omp extension: typed, queued, slash, command-line and dialog input tracked; every loop end checked'
}

test_session_start_leads_with_requests() {
  local i
  make_home session
  {
    printf '# Backlog\n\n## In flight\n\n## Queued\n'
    for i in $(seq 1 100); do printf -- '- [ ] other-%s - filler\n' "$i"; done
    printf -- '- [ ] req-last - Last one\n  Captain 2026-12-01: "the last words"\n\n## Done\n'
  } > "$HOME_DIR/data/backlog.md"
  say 'not yet classified' >/dev/null
  mkdir "$HOME_DIR/fakebin"
  printf '#!/usr/bin/env bash\ncase "$*" in *comm=*) echo claude ;; *args=*|*command=*) echo claude ;; *ppid=*) echo 1 ;; esac\n' > "$HOME_DIR/fakebin/ps"
  chmod +x "$HOME_DIR/fakebin/ps"
  fm_fake_exit0 "$HOME_DIR/fakebin" tmux gh gh-axi chrome-devtools-axi lavish-axi treehouse no-mistakes
  OUT=$(cd "$HOME_DIR" && PATH="$HOME_DIR/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" FM_HOME="$HOME_DIR" \
    FM_SESSION_START_BACKLOG_LIMIT=5 FM_SESSION_START_BUDGET_BYTES=1 "$HOME_DIR/bin/fm-session-start.sh" 2>/dev/null)
  case "$OUT" in 'OPEN CAPTAIN REQUESTS (1)'*) ;; *) fail "requests did not lead the digest: ${OUT%%$'\n'*}" ;; esac
  assert_contains "${OUT%%SESSION START*}" 'the last words' 'the full note was cut by a scan or byte limit'
  assert_contains "${OUT%%SESSION START*}" 'not yet classified' 'an unclassified message was not carried into the new session'
  assert_present "$HOME_DIR/state/captain-requests.check-trust" 'session start did not arm the stale check'
  # shellcheck disable=SC2016 # The fixture script expands these itself.
  printf '#!/usr/bin/env bash\nkill -TERM "$(/bin/ps -o ppid= -p "$PPID" | tr -d " ")"\n' > "$HOME_DIR/bin/fm-bootstrap.sh"
  OUT=$(cd "$HOME_DIR" && PATH="$HOME_DIR/fakebin:/usr/bin:/bin:/usr/sbin:/sbin" FM_HOME="$HOME_DIR" \
    "$HOME_DIR/bin/fm-session-start.sh" 2>/dev/null)
  assert_contains "$OUT" 'INTERRUPTED:' 'the interrupted fixture finished its run'
  assert_contains "${OUT%%INTERRUPTED:*}" 'the last words' 'an interrupted start lost the open requests'
  pass 'session start: every open request and its note print first, past every limit'
}

test_capture_keeps_exact_words_and_skips_machine_input
test_capture_only_in_the_main_primary
test_guard_refuses_until_each_message_is_classified
test_turnend_guard_never_waives_the_refusal
test_failed_turn_skips_only_the_request_check
test_injection_receipt_is_required
test_unreadable_state_allows_loudly
test_damaged_line_keeps_enforcing
test_damaged_line_never_hides_a_request
test_request_closes_only_with_a_report
test_close_writes_the_note_through_tasks_axi
test_stale_check_names_each_request_every_time
test_worker_owner_liveness
test_arm_registers_a_runnable_check
test_claude_prompt_hook_captures_and_injects
test_open_request_needs_supervision
test_omp_extension_tracks_every_captain_input
test_session_start_leads_with_requests

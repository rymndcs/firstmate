#!/usr/bin/env bash
# Behavior tests for bin/fm-ticket-owner-check.sh and every place that calls it:
# fm-brief.sh, fm-spawn.sh, the shared turn-end guard and the primary adapters.
# config/ticket-owner-check is a stand-in here; no test reads a real tracker.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

TMP_ROOT=$(fm_test_tmproot fm-ticket-owner-check)
fm_git_identity fmtest fmtest@example.invalid
CHECK="$ROOT/bin/fm-ticket-owner-check.sh"
REFUSED='T-9 is assigned to someone@example.invalid'

# A primary home with this repo's scripts. The stand-in check records how it was
# called and refuses whatever names T-9.
make_home() {
  HOME_DIR="$TMP_ROOT/$1"
  mkdir -p "$HOME_DIR/state" "$HOME_DIR/data" "$HOME_DIR/config" "$HOME_DIR/projects" "$HOME_DIR/docs"
  cp -R "$ROOT/bin" "$HOME_DIR/bin"
  cp -R "$ROOT/docs/supervision-protocols" "$HOME_DIR/docs/"
  : > "$HOME_DIR/AGENTS.md"
  fm_git_init_commit "$HOME_DIR"
  CALLS="$HOME_DIR/calls"
  : > "$CALLS"
  stand_in <<'SH'
#!/usr/bin/env bash
text="$*"
case "$1" in chat) text="$text $(cat)" ;; esac
printf '%s|data=%s\n' "$text" "${FM_DATA_OVERRIDE:-}" >> "$FM_HOME/calls"
case "$text" in *[Tt]-9*) echo 'T-9 is assigned to someone@example.invalid' >&2; exit 2 ;; esac
SH
}

stand_in() {
  cat > "$HOME_DIR/config/ticket-owner-check"
  chmod +x "$HOME_DIR/config/ticket-owner-check"
}

in_home() {
  FM_HOME="$HOME_DIR" "$@"
}

run() {
  OUT=$(in_home "$@" 2>&1)
  STATUS=$?
}

test_home_without_a_check_does_nothing() {
  make_home absent
  rm -f "${HOME_DIR:?}"/config/ticket-owner-check
  run "$CHECK" work t-9-build
  expect_code 0 "$STATUS" 'a home without a check must not refuse work'
  [ -z "$OUT" ] || fail "a home without a check printed: $OUT"
  pass 'ticket owner check: a home without a check file does nothing'
}

test_only_a_clean_pass_allows() {
  local body
  make_home endings
  run "$CHECK" work t-1-build me/t-1
  expect_code 0 "$STATUS" 'a passing check must allow'
  assert_contains "$(cat "$CALLS")" "work t-1-build me/t-1|data=$HOME_DIR/data" 'the check did not get the task, branch and data directory'
  run "$CHECK" work t-9-build
  expect_code 2 "$STATUS" 'a refusing check must refuse'
  assert_contains "$OUT" "$REFUSED" 'the refusal lost the ticket and its assignee'
  printf '#!/usr/bin/env bash\ncat >/dev/null\n' | stand_in
  OUT=$(echo 'next task' | { in_home "$CHECK" work t-1-build; cat; })
  [ "$OUT" = 'next task' ] || fail 'the check read the input of whoever briefs or spawns'
  # shellcheck disable=SC2016 # The stand-in's own shell expands $$.
  for body in 'exit 1' 'exit 3' 'kill -9 $$'; do
    printf '#!/usr/bin/env bash\n%s\n' "$body" | stand_in
    run "$CHECK" work t-1-build
    expect_code 2 "$STATUS" "a check that ends with '$body' must refuse"
    [ -n "$OUT" ] || fail "a check that ends with '$body' refused without a reason"
  done
  printf '#!/no/such/interpreter\n' | stand_in
  run "$CHECK" work t-1-build
  expect_code 2 "$STATUS" 'a check with no interpreter must refuse'
  chmod -x "$HOME_DIR/config/ticket-owner-check"
  run "$CHECK" work t-1-build
  expect_code 2 "$STATUS" 'a check that is not executable must refuse'
  rm -f "${HOME_DIR:?}"/config/ticket-owner-check
  ln -s /no/such/file "$HOME_DIR/config/ticket-owner-check"
  run "$CHECK" work t-1-build
  expect_code 2 "$STATUS" 'a check that is a broken link must refuse'
  pass 'ticket owner check: anything but a clean pass refuses with a reason'
}

test_a_check_that_never_ends_is_refused() {
  make_home hanging
  printf '#!/usr/bin/env bash\nsleep 20 & wait\n' | stand_in
  FM_TICKET_OWNER_CHECK_SECONDS=1 run "$CHECK" work t-1-build
  expect_code 2 "$STATUS" 'a check that never ends was waited for'
  assert_contains "$OUT" '1 second' 'the refusal did not say that the check ran out of time'
  pass 'ticket owner check: a check that never ends is refused at the time limit'
}

test_brief_refuses_before_it_creates_anything() {
  make_home brief
  run "$HOME_DIR/bin/fm-brief.sh" t-9-build sample --mode local-only --checks targeted
  [ "$STATUS" -ne 0 ] || fail 'a brief for a refused ticket was written'
  assert_contains "$OUT" "$REFUSED" 'the brief refusal lost its reason'
  assert_absent "$HOME_DIR/data/t-9-build" 'a refused brief left its task folder'
  run "$HOME_DIR/bin/fm-brief.sh" plain sample --mode local-only --checks targeted --branch me/t-9-lists
  [ "$STATUS" -ne 0 ] || fail 'a brief on a refused branch was written'
  assert_absent "$HOME_DIR/data/plain" 'a refused branch left its task folder'
  run "$HOME_DIR/bin/fm-brief.sh" t-9-look sample --scout
  [ "$STATUS" -ne 0 ] || fail 'a scout brief for a refused ticket was written'
  run "$HOME_DIR/bin/fm-brief.sh" t-1-build sample --mode local-only --checks targeted
  expect_code 0 "$STATUS" "a brief for a passing ticket was refused: $OUT"
  : > "$CALLS"
  run "$HOME_DIR/bin/fm-brief.sh" t-9-mate --secondmate --no-projects
  expect_code 0 "$STATUS" "a secondmate charter was checked as a ticket: $OUT"
  pass 'fm-brief: refuses a refused ticket or branch before creating anything'
}

test_spawn_refuses_before_it_creates_anything() {
  local id
  make_home spawn
  fm_git_init_commit "$HOME_DIR/projects/sample"
  for id in t-9-build branch-only t-9-look; do
    mkdir -p "$HOME_DIR/data/$id"
    printf 'Delivery contract: mode=local-only\n' > "$HOME_DIR/data/$id/brief.md"
  done
  printf 'Delivery contract: mode=local-only branch=me/t-9-lists\n' > "$HOME_DIR/data/branch-only/brief.md"
  ship=(--mode local-only --yolo off --captain-pick claude --harness claude)
  for id in t-9-build branch-only; do
    run "$HOME_DIR/bin/fm-spawn.sh" "$id" projects/sample "${ship[@]}"
    [ "$STATUS" -ne 0 ] || fail "$id was dispatched"
    assert_contains "$OUT" "$REFUSED" "the $id refusal lost its reason"
  done
  run "$HOME_DIR/bin/fm-spawn.sh" t-9-look projects/sample --scout --captain-pick claude --harness claude
  assert_contains "$OUT" "$REFUSED" 'a scout for a refused ticket was not refused'
  run "$HOME_DIR/bin/fm-spawn.sh" t-9-build=projects/sample t-1-gone=projects/sample "${ship[@]}"
  [ "$STATUS" -ne 0 ] || fail 'a batch with a refused ticket reported success'
  assert_contains "$OUT" "$REFUSED" 'the batch refusal lost its reason'
  assert_contains "$OUT" "no brief at $HOME_DIR/data/t-1-gone/brief.md" 'a passing ticket did not get past the check'
  [ -z "$(find "$HOME_DIR/state" -mindepth 1)" ] || fail "a refused spawn left state: $(find "$HOME_DIR/state")"
  mkdir -p "$TMP_ROOT/spawn-config"
  mv "$HOME_DIR/config/ticket-owner-check" "$TMP_ROOT/spawn-config/"
  FM_CONFIG_OVERRIDE="$TMP_ROOT/spawn-config" run "$HOME_DIR/bin/fm-spawn.sh" t-9-build projects/sample "${ship[@]}"
  assert_contains "$OUT" "$REFUSED" 'a spawn did not read the check from the moved config directory'
  : > "$CALLS"
  FM_CONFIG_OVERRIDE="$TMP_ROOT/spawn-config" run "$HOME_DIR/bin/fm-spawn.sh" t-9-mate --secondmate --harness claude
  assert_contains "$OUT" 'no firstmate home supplied' 'the secondmate launch did not get as far as its home'
  [ ! -s "$CALLS" ] || fail 'a secondmate launch was checked as a ticket'
  pass 'fm-spawn: refuses a refused ticket or branch before creating anything'
}

payload() {  # <last reply> [stop_hook_active]
  jq -cn --arg text "$1" --argjson active "${2:-false}" \
    '{session_id: "s", stop_hook_active: $active, last_assistant_message: $text}'
}

stop() {  # <last reply> <guard args>...
  local text=$1
  shift
  OUT=$(payload "$text" | in_home "$HOME_DIR/bin/fm-turnend-guard.sh" "$@" 2>&1)
  STATUS=$?
}

test_stop_refuses_an_offer_three_times_at_most() {
  local turn
  make_home stop
  stop 'T-1 is done.' --claude
  expect_code 0 "$STATUS" "a clean reply was refused: $OUT"
  for turn in 1 2 3; do
    stop 'Start T-9?' --claude
    expect_code 2 "$STATUS" "offer $turn was not refused"
    assert_contains "$OUT" "$REFUSED" 'the stop refusal lost its reason'
  done
  OUT=$(payload 'Start T-9?' | in_home "$HOME_DIR/bin/fm-turnend-guard.sh" --claude 2>/dev/null)
  STATUS=$?
  expect_code 0 "$STATUS" 'a reply that never changes must not hold the turn forever'
  assert_contains "$(printf '%s' "$OUT" | jq -r .systemMessage)" "$REFUSED" 'the reply got through without telling the reader'
  stop 'Start T-9?' --claude
  expect_code 0 "$STATUS" 'a release was lost before a clean reply'
  assert_contains "$OUT" "$REFUSED" 'a second release did not tell the reader'
  stop 'T-1 is done.' --claude
  stop 'Start T-9?' --claude
  stop 'Start T-9?' --claude
  stop 'Start T-9?' --claude
  expect_code 2 "$STATUS" 'a clean reply did not restart the count'
  stop 'Start T-9?' --claude --turn-failed
  expect_code 0 "$STATUS" 'a failed turn was refused for its reply'
  rm -f "${HOME_DIR:?}"/state/.ticket-owner-refusals
  printf '#!/no/such/interpreter\n' | stand_in
  OUT=$(payload 'T-1 is done.' | in_home "$HOME_DIR/bin/fm-turnend-guard.sh" --claude 2>/dev/null)
  STATUS=$?
  expect_code 2 "$STATUS" 'a check that cannot start let a reply through'
  printf '%s' "$OUT" | jq -e 'type == "object"' >/dev/null || fail "Claude would take the refusal for a missing hook: $OUT"
  pass 'turn-end guard: refuses an offer, at most three times in a row, then says so'
}

test_stop_release_warns_hosts_without_a_system_message() {
  make_home plain-stop
  echo 3 > "$HOME_DIR/state/.ticket-owner-refusals"
  OUT=$(payload 'Start T-9?' | in_home "$HOME_DIR/bin/fm-turnend-guard.sh" 2>"$TMP_ROOT/release")
  STATUS=$?
  expect_code 0 "$STATUS" 'the fourth refusal still held the turn'
  [ -z "$OUT" ] || fail "a host without system messages was sent one: $OUT"
  assert_contains "$(cat "$TMP_ROOT/release")" "$REFUSED" 'the released reply lost its warning'
  pass 'turn-end guard: a released reply warns on stderr for Codex and Grok'
}

test_stop_refusal_keeps_the_supervision_refusal() {
  make_home supervision
  : > "$HOME_DIR/state/task.meta"
  stop 'Start T-9?'
  expect_code 2 "$STATUS" 'the offer was not refused'
  assert_not_contains "$OUT" 'TURN WOULD END BLIND' 'one stop reported two refusals'
  OUT=$(payload 'T-1 is done.' true | in_home "$HOME_DIR/bin/fm-turnend-guard.sh" 2>&1)
  STATUS=$?
  expect_code 2 "$STATUS" 'the offer used up the supervision refusal'
  assert_contains "$OUT" 'TURN WOULD END BLIND' 'the supervision refusal lost its banner'
  pass 'turn-end guard: a refused offer leaves the supervision refusal in place'
}

test_stop_reads_groks_spelling() {
  make_home grok
  OUT=$(jq -cn '{sessionId: "s", stopHookActive: false, lastAssistantMessage: "Start T-9?"}' \
    | GROK_WORKSPACE_ROOT="$HOME_DIR" in_home "$HOME_DIR/bin/fm-turnend-guard-grok.sh" 2>&1)
  STATUS=$?
  expect_code 2 "$STATUS" 'the Grok adapter let an offer through'
  assert_contains "$OUT" "$REFUSED" 'the Grok refusal lost its reason'
  pass 'turn-end guard: reads the last reply in either spelling'
}

test_reply_checks_stay_out_of_task_worktrees() {
  local mode
  make_home scope
  git -C "$HOME_DIR" add -A
  git -C "$HOME_DIR" commit -qm scripts
  git -C "$HOME_DIR" worktree add -q "$TMP_ROOT/scope-task"
  mkdir -p "$TMP_ROOT/scope-task/state"
  printf 'Start T-9?' > "$TMP_ROOT/reply"
  run "$TMP_ROOT/scope-task/bin/fm-ticket-owner-check.sh" reply < "$TMP_ROOT/reply"
  expect_code 0 "$STATUS" 'a task worktree was held to the primary reply check'
  run "$HOME_DIR/bin/fm-ticket-owner-check.sh" reply < "$TMP_ROOT/reply"
  expect_code 2 "$STATUS" 'the primary reply check did not run'
  jq -cn '[{type: "text", text: "Start T-9?"}]' > "$TMP_ROOT/message.json"
  jq -cn '{message_id: "m", index: 0, final: true, delta: "Start T-9?"}' > "$TMP_ROOT/display.json"
  for mode in message display; do
    run "$TMP_ROOT/scope-task/bin/fm-ticket-owner-check.sh" "$mode" < "$TMP_ROOT/$mode.json"
    [ -z "$OUT" ] || fail "a task worktree was held to the primary $mode check: $OUT"
    run "$HOME_DIR/bin/fm-ticket-owner-check.sh" "$mode" < "$TMP_ROOT/$mode.json"
    assert_contains "$OUT" "$REFUSED" "the primary $mode check did not run"
  done
  pass 'ticket owner check: reply checks run in the primary only'
}

show() {  # <message id> <index> <delta>
  OUT=$(jq -cn --arg id "$1" --argjson index "$2" --arg delta "$3" '{message_id: $id, index: $index, final: false, delta: $delta}' \
    | FM_TICKET_OWNER_BATCH_TRIES=1 in_home "$HOME_DIR/bin/fm-ticket-owner-check.sh" display 2>&1)
  STATUS=$?
}

test_claude_withholds_an_offer_before_it_is_shown() {
  make_home display
  show one 0 $'All good.\n\nReady to start:\n'
  expect_code 0 "$STATUS" 'a clean batch failed'
  [ -z "$OUT" ] || fail "a clean batch was changed: $OUT"
  assert_contains "$(cat "$CALLS")" $'chat 1 All good.\n\nReady to start:' 'the first batch was not checked whole'
  : > "$CALLS"
  show one 1 $'- T-9 lists\n'
  assert_contains "$(cat "$CALLS")" $'chat 4 All good.\n\nReady to start:\n- T-9 lists' 'a later batch was checked without what came before it'
  assert_contains "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput | select(.hookEventName == "MessageDisplay").displayContent')" \
    "$REFUSED" 'the withheld lines were not replaced with the reason'
  assert_not_contains "$OUT" 'T-9 lists' 'the withheld lines were shown'
  show two 0 'T-1 is done.'
  [ -z "$OUT" ] || fail "a new message inherited the old one: $OUT"
  show three 1 $'- T-9 lists\n'
  : > "$CALLS"
  show three 0 $'All good.\n'
  assert_contains "$(cat "$CALLS")" 'chat 1 All good.|' 'a batch that ran late was checked with the lines after it'
  : > "$CALLS"
  show three 2 $'Bye.\n'
  assert_contains "$(cat "$CALLS")" $'chat 3 All good.\n- T-9 lists\nBye.' 'batches that ran out of order were not put back in order'
  pass 'Claude display: an offer is replaced before it is shown, with the lines before it as context'
}

test_claude_shows_a_reply_that_cannot_be_corrected() {
  local turn
  make_home display-limit
  printf '#!/usr/bin/env bash\necho "no login" >&2\nexit 1\n' | stand_in
  for turn in 1 2 3; do
    show "turn-$turn" 0 'All good.'
    assert_contains "$OUT" 'no login' "reply $turn was shown although its check failed"
    stop 'All good.' --claude
    expect_code 2 "$STATUS" "reply $turn was not refused"
  done
  show turn-4 0 'All good.'
  [ -z "$OUT" ] || fail "a reply was still hidden after three refusals: $OUT"
  stop 'All good.' --claude
  expect_code 0 "$STATUS" 'the shown reply was refused'
  assert_contains "$OUT" 'no login' 'the shown reply lost its warning'
  pass 'Claude display: a reply refused three times is shown, with the warning at the turn end'
}

test_claude_asks_once_for_text_hidden_during_the_turn() {
  local batch
  make_home hidden
  show before 0 'Hello.'
  stop 'Start T-9?' --claude
  assert_contains "$OUT" "$REFUSED" 'clean text earlier in the turn took the reason away'
  show middle 0 'Start T-9?'
  assert_contains "$OUT" "$REFUSED" 'the offer before a tool call was shown'
  show end 0 'T-1 is done.'
  stop 'T-1 is done.' --claude
  expect_code 2 "$STATUS" 'text hidden before a tool call was never asked for again'
  assert_contains "$OUT" "$REFUSED" 'the request for the hidden text lost its reason'
  for batch in 0 1 2 3 4 5 6 7 8 9 10; do
    show again "$batch" "part $batch, "
  done
  : > "$CALLS"
  stop "$(printf 'part %s, ' 0 1 2 3 4 5 6 7 8 9 10)" --claude
  expect_code 0 "$STATUS" "the hidden text was asked for twice: $OUT"
  [ "$(wc -l < "$CALLS")" -eq 1 ] || fail "a reply was judged again as text of its own turn: $(cat "$CALLS")"
  assert_absent "$HOME_DIR/state/.ticket-owner-refusals" 'a passing reply left the count'
  echo 3 > "$HOME_DIR/state/.ticket-owner-refusals"
  show released 0 'Start T-9?'
  stop 'T-1 is done.' --claude
  expect_code 0 "$STATUS" 'text shown past the limit held the turn'
  assert_contains "$OUT" "$REFUSED" 'text shown past the limit lost its warning'
  pass 'Claude: text hidden before a tool call is asked for again once, at the end of the turn'
}

test_claude_judges_an_offer_split_over_two_batches() {
  local late="$TMP_ROOT/late-batch"
  make_home split
  stand_in <<'SH'
#!/usr/bin/env bash
case "$(cat)" in *'Ready to start:'*T-9*) echo 'T-9 is assigned to someone@example.invalid' >&2; exit 2 ;; esac
SH
  jq -cn '{message_id: "m", index: 1, final: true, delta: "- T-9 lists\n"}' \
    | FM_TICKET_OWNER_BATCH_TRIES=600 in_home "$HOME_DIR/bin/fm-ticket-owner-check.sh" display > "$late" 2>&1 &
  for _ in $(seq 500); do
    [ ! -e "$HOME_DIR/state/.ticket-owner-display/m/1" ] || break
    sleep 0.01
  done
  show m 0 $'Ready to start:\n'
  wait
  assert_contains "$(cat "$late")" "$REFUSED" 'a batch was judged before the lines in front of it arrived'
  show gone 1 $'- T-9 lists\n'
  expect_code 0 "$STATUS" 'a batch whose predecessor never came failed'
  [ -z "$OUT" ] || fail "a batch whose predecessor never came was not judged by itself: $OUT"
  pass 'Claude display: a batch waits for the lines before it, and not forever'
}

test_claude_keeps_each_messages_lines_apart() {
  local shown
  make_home messages
  shown="$HOME_DIR/state/.ticket-owner-display"
  show first 0 $'Ready to start:\n'
  show old 0 $'Long ago.\n'
  touch -t 202001010000 "$shown/old"
  show second 0 $'T-1 is done.\n'
  assert_absent "$shown/old" 'lines of a message from days ago were kept'
  : > "$CALLS"
  show first 1 $'- T-1 lists\n'
  assert_contains "$(cat "$CALLS")" $'chat 2 Ready to start:\n- T-1 lists' 'the next message erased the lines of one still being shown'
  show ../../escaped 0 'T-1 is done.'
  assert_absent "$HOME_DIR/escaped" 'a message id chose where its lines were written'
  pass 'Claude display: messages shown close together keep their own lines'
}

test_claude_registers_the_display_check() {
  local command
  make_home settings
  command=$(jq -r '.hooks.MessageDisplay[].hooks[].command' "$ROOT/.claude/settings.json")
  OUT=$(jq -cn '{message_id: "m", index: 0, final: true, delta: "Start T-9?"}' | CLAUDE_PROJECT_DIR="$HOME_DIR" in_home bash -c "$command" 2>&1)
  assert_contains "$OUT" "$REFUSED" 'the registered display hook did not reach the check'
  OUT=$(jq -cn '{message_id: "m", index: 0, final: true, delta: "Start T-9?"}' | GROK_AGENT=1 CLAUDE_PROJECT_DIR="$HOME_DIR" in_home bash -c "$command" 2>&1)
  [ -z "$OUT" ] || fail 'Grok ran the Claude display hook'
  pass 'Claude settings: the display hook reaches the check, and is inert under Grok'
}

test_adapters_replace_an_offer_and_ask_again() {
  make_home adapters
  cp -R "$ROOT/.omp" "$ROOT/.pi" "$ROOT/.opencode" "$HOME_DIR/"
  OUT=$(cd "$HOME_DIR" && FM_HOME="$HOME_DIR" NODE_NO_WARNINGS=1 node --experimental-strip-types --input-type=module 2>&1 <<'JS'
const home = process.env.FM_HOME;
const check = (ok, text) => { if (!ok) throw new Error(text); };
const reason = "T-9 is assigned to someone@example.invalid";
const schema = new Proxy(() => schema, { get: () => schema });
const prompt = (text, name) => {
  check(text.startsWith("\u2063FIRSTMATE_OP: v1 turn-end-guard: "), `${name} asked as if the user had typed it`);
  check(text.includes(reason) && text.includes("Start T-9?"), `${name} did not say why and what to write again`);
};
async function load(file) {
  const handlers = new Map(), sent = [];
  const pi = {
    zod: schema, registerTool() {}, registerCommand() {},
    on(event, handler) { handlers.set(event, [...(handlers.get(event) ?? []), handler]); },
    sendMessage(message, options) { sent.push({ text: message.content, options }); },
    sendUserMessage(text, options) { sent.push({ text, options }); },
  };
  (await import(`${home}/${file}`)).default(pi);
  const ctx = { agent: { kind: "main" }, sessionManager: { getSessionId: () => "s" }, cwd: home, hasPendingMessages: () => false, ui: { notify() {} } };
  const emit = async (event, data, context = ctx) => {
    let result;
    for (const handler of handlers.get(event) ?? []) result = (await handler(data, context)) ?? result;
    return result;
  };
  return { emit, sent, ctx };
}
const say = (...texts) => ({ role: "assistant", stopReason: "stop", content: [{ type: "thinking", thinking: "T-9" }, ...texts.map(text => ({ type: "text", text }))] });
const midway = (...texts) => ({ ...say(...texts), stopReason: "toolUse", content: [...say(...texts).content, { type: "toolCall", id: "c", name: "bash", arguments: {} }] });
const texts = message => message.content.filter(part => part.type === "text").map(part => part.text).join("");

for (const [name, file, event, unwrap] of [
  ["omp", ".omp/extensions/fm-primary-omp.ts", "assistant_message", result => result],
  ["Pi", ".pi/extensions/fm-primary-turnend-guard.ts", "message_end", result => result?.message],
]) {
  const { emit, sent, ctx } = await load(file);
  check(!unwrap(await emit(event, { message: say("T-1 is done.") })) && !sent.length, `${name} changed a clean reply`);
  check(!unwrap(await emit(event, { message: { ...say(), content: [] } })), `${name} changed a reply with no text`);
  for (let turn = 1; turn <= 3; turn += 1) {
    const replaced = unwrap(await emit(event, { message: say("Hello.", "Start T-9?") }));
    check(replaced.content.length === 3 && replaced.content[0].thinking === "T-9", `${name} moved the reply's other blocks`);
    check(texts(replaced).includes(reason) && !texts(replaced).includes("Start T-9?"), `${name} left the offer in the reply`);
    check(sent.length === turn, `${name} did not ask for the reply again`);
    prompt(sent[turn - 1].text, name);
    check(!unwrap(await emit(event, { message: midway("T-1 is done.") })), `${name} changed clean text before a tool call`);
  }
  check(!unwrap(await emit(event, { message: midway("Start T-9?") })), `${name} hid text past the limit`);
  const released = unwrap(await emit(event, { message: say("Start T-9?") }));
  check(sent.length === 3, `${name} asked without an end`);
  check(texts(released).includes("Start T-9?") && texts(released).includes(reason), `${name} released the reply without a warning`);
  const last = unwrap(await emit(event, { message: say("Hello.", "Start T-9?") })).content;
  check(last[1].text === "Hello." && last[2].text.includes(reason), `${name} did not put the warning at the end of the reply`);
  check(!unwrap(await emit(event, { message: say("T-1 is done.") })), `${name} changed a clean reply after a release`);
  sent.length = 0;
  for (const offer of ["Start T-9?", "Take T-9 too?"]) {
    const hidden = unwrap(await emit(event, { message: midway(offer) }));
    check(texts(hidden).includes(reason) && !texts(hidden).includes(offer), `${name} left an offer before a tool call`);
    check(hidden.content.at(-1).type === "toolCall", `${name} lost the tool call`);
  }
  check(!sent.length, `${name} asked again before the reply was finished`);
  const end = unwrap(await emit(event, { message: say("Bye.") }));
  check(end && texts(end) === "Bye.", `${name} hid a finished reply that offers nothing`);
  check(sent.length === 1, `${name} did not ask once for the hidden text`);
  prompt(sent[0].text, name);
  check(sent[0].text.includes("Take T-9 too?") && sent[0].text.includes("Bye."), `${name} did not ask for everything the turn said`);
  check(!unwrap(await emit(event, { message: say("Bye.") })) && sent.length === 1, `${name} asked twice for the hidden text`);
  sent.length = 0;
  for (const stopReason of ["aborted", "error"]) {
    check(!unwrap(await emit(event, { message: { ...say("Start T-9?"), stopReason } })) && !sent.length, `${name} judged a reply that ended with ${stopReason}`);
  }
  const parts = Array.from({ length: 12 }, (_, part) => `T-9 part ${part}.`);
  for (const part of parts) await emit(event, { message: midway(part) });
  await emit(event, { message: say("Bye.") });
  check(parts.every((part, index) => !index || sent[0].text.indexOf(parts[index - 1]) < sent[0].text.indexOf(part)), `${name} asked for the hidden texts out of order`);
  check(!unwrap(await emit(event, { message: say("Bye.") })), `${name} kept the hidden texts`);
  if (name === "omp") {
    check(!await emit(event, { message: say("Start T-9?") }, { ...ctx, agent: { kind: "sub" } }), "omp checked a subagent");
  } else {
    check(!unwrap(await emit(event, { message: { role: "user", content: "Start T-9?" } })), "Pi changed the user's own message");
  }
}

const { FmPrimaryTurnendGuard } = await import(`${home}/.opencode/plugins/fm-primary-turnend-guard.js`);
const asked = [];
let offline = false;
const client = { session: { promptAsync: async request => { if (offline) throw new Error("offline"); asked.push(request); } } };
const hooks = await FmPrimaryTurnendGuard({ client, directory: home, worktree: home });
const complete = async text => {
  const output = { text };
  await hooks["experimental.text.complete"]({ sessionID: "s", messageID: "m", partID: "p" }, output);
  return output.text;
};
const idle = () => hooks.event({ event: { type: "session.idle", properties: { sessionID: "s" } } });
check(await complete("T-1 is done.") === "T-1 is done.", "OpenCode changed a clean reply");
await idle();
check(!asked.length, "OpenCode asked again after a clean reply");
const withheld = await complete("Start T-9?");
check(withheld.includes(reason) && !withheld.includes("Start T-9?"), "OpenCode left the offer in the reply");
offline = true;
await idle();
offline = false;
await idle();
check(asked.length === 1 && asked[0].path.id === "s", "OpenCode did not ask for the reply again");
prompt(asked[0].body.parts[0].text, "OpenCode");
await idle();
check(asked.length === 1, "OpenCode asked twice for one reply");
JS
)
  STATUS=$?
  expect_code 0 "$STATUS" "an adapter mishandled an offer: $OUT"
  [ -z "$OUT" ] || fail "the adapters printed: $OUT"
  pass 'omp, Pi and OpenCode: an offer is replaced and asked again, at most three times'
}

test_a_reply_without_text_is_never_judged() {
  make_home no-text
  printf '#!/usr/bin/env bash\nexit 1\n' | stand_in
  printf '[]' > "$TMP_ROOT/empty.json"
  run "$HOME_DIR/bin/fm-ticket-owner-check.sh" message < "$TMP_ROOT/empty.json"
  expect_code 0 "$STATUS" 'a reply without text failed'
  [ -z "$OUT" ] || fail "a reply without text was refused: $OUT"
  assert_absent "$HOME_DIR/state/.ticket-owner-refusals" 'a reply without text was counted'
  pass 'omp and Pi: a reply without text is left alone'
}

test_home_without_a_check_does_nothing
test_only_a_clean_pass_allows
test_a_check_that_never_ends_is_refused
test_brief_refuses_before_it_creates_anything
test_spawn_refuses_before_it_creates_anything
test_stop_refuses_an_offer_three_times_at_most
test_stop_release_warns_hosts_without_a_system_message
test_stop_refusal_keeps_the_supervision_refusal
test_stop_reads_groks_spelling
test_reply_checks_stay_out_of_task_worktrees
test_claude_withholds_an_offer_before_it_is_shown
test_claude_shows_a_reply_that_cannot_be_corrected
test_claude_asks_once_for_text_hidden_during_the_turn
test_claude_judges_an_offer_split_over_two_batches
test_claude_keeps_each_messages_lines_apart
test_claude_registers_the_display_check
test_adapters_replace_an_offer_and_ask_again
test_a_reply_without_text_is_never_judged

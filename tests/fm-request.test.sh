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
DELIVERY=0
deliver() {
  DELIVERY=$((DELIVERY + 1))
  printf 'fixture turn' | req inject "t$DELIVERY" >/dev/null
  printf 'fixture turn' | req delivered "t$DELIVERY"
  req receipt "t$DELIVERY"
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
  OUT=$(printf hello | req inject t1)
  printf hello | req delivered t1
  [ "$(printf '%s\n' "$OUT" | sed -n 1p)" = t1 ] || fail 'inject must name the delivered turn'
  assert_contains "$OUT" 'please ship alpha' 'inject must carry each request note'
  assert_contains "$OUT" 'req-alpha' 'inject must carry each request id'
  assert_contains "$OUT" 'owner: NONE' 'inject must carry each owner'
  assert_contains "$OUT" 'age: 0h' 'inject must carry each age'
  req classify m1 discussion
  guard; expect_code 2 "$STATUS" 'a missing receipt must refuse the stop'
  assert_contains "$OUT" 'please ship alpha' 'the refusal must deliver the missed list'
  guard; expect_code 0 "$STATUS" 'the delivered list must release the next stop'
  [ -z "$(printf '\xE2\x81\xA3FIRSTMATE_OP: v1 watcher: x' | req inject t2)" ] || fail 'operational input was injected'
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
  export FM_REQUEST_NOW=1796774400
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
  printf 'ship it again' | req capture >/dev/null
  req classify m3 request req-alpha 2>/dev/null && fail 'a new ask was linked to a request closed before it'
  [ ! -e "$HOME_DIR/state/.captain-requests-open" ] || fail 'supervision still needed with nothing open'
  backlog 'req-alpha - Ship alpha (repo: x)' 'Captain 2026-12-09: "please ship alpha"'
  assert_contains "$(req open)" 'owner: NONE' 'a request asked again stayed closed or kept its old owner'
  unset FM_REQUEST_NOW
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
  local verdict
  make_home worker
  mkdir "$HOME_DIR/fakebin"
  cat > "$HOME_DIR/fakebin/tmux" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *list-windows*) echo fm-w1 ;;
  *pane_tty*) : ;;
  *pane_current_command*) cat "$FM_HOME/command" ;;
esac
SH
  chmod +x "$HOME_DIR/fakebin/tmux"
  printf 'window=s:fm-w1\nbackend=tmux\n' > "$HOME_DIR/state/w1.meta"
  printf 'claude\n' > "$HOME_DIR/command"
  req own req-alpha task:w2 2>/dev/null && fail 'an unknown worker became an owner'
  PATH="$HOME_DIR/fakebin:$PATH" req own req-alpha task:w1 || fail 'a live worker was refused'
  [ -z "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" ] || fail 'a live worker did not count as owner'
  for verdict in bash unknown ''; do
    printf '%s\n' "$verdict" > "$HOME_DIR/command"
    PATH="$HOME_DIR/fakebin:$PATH" req own req-alpha task:w1 2>/dev/null && fail 'an unverified worker became an owner'
    assert_contains "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" 'no live owner' 'an endpoint without a verified agent counted as owner'
  done
  printf 'backend=zellij\nwindow=w1\n' > "$HOME_DIR/state/w1.meta"
  PATH="$HOME_DIR/fakebin:$PATH" req own req-alpha task:w1 2>/dev/null && fail 'an unverified backend counted as a live worker'
  assert_contains "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" 'no live owner' 'an unverified backend suppressed the wake'
  printf 'window=s:fm-w1\nbackend=tmux\n' > "$HOME_DIR/state/w1.meta"
  printf 'claude\n' > "$HOME_DIR/command"
  cp "$HOME_DIR/fakebin/tmux" "$HOME_DIR/tmux-probe"
  mkdir "$HOME_DIR/slowbin"
  printf '#!/usr/bin/env bash\nprintf hello | FM_HOME=%q %q capture >/dev/null; exec %q "$@"\n' \
    "$HOME_DIR" "$HOME_DIR/bin/fm-request.sh" "$HOME_DIR/tmux-probe" > "$HOME_DIR/slowbin/tmux"
  chmod +x "$HOME_DIR/slowbin/tmux"
  [ -z "$(PATH="$HOME_DIR/slowbin:$PATH" req stale)" ] || fail 'the owner probe blocked message capture'
  assert_contains "$(req list)" 'hello' 'a message typed during the owner probe was lost'
  backlog 'req-w1 - Implicit worker' 'please ship w1'
  mv "$HOME_DIR/state/w1.meta" "$HOME_DIR/state/req-w1.meta"
  printf 'bash\n' > "$HOME_DIR/command"
  assert_contains "$(PATH="$HOME_DIR/fakebin:$PATH" req stale)" 'req-w1 (no live owner' 'an implicit idle-shell owner suppressed its wake'
  printf 'claude\n' > "$HOME_DIR/command"
  printf 'working: x\n' > "$HOME_DIR/state/w1.status"
  touch -t 203001010000 "$HOME_DIR/state/w1.status"
  OUT=$(PATH="$HOME_DIR/fakebin:$PATH" FM_REQUEST_NOW=$(($(date +%s) + 50000)) req stale)
  assert_not_contains "$OUT" 'req-alpha (no live owner, no progress' "the worker's status line was not progress"
  pass 'worker owner: only verified agents count; status lines are progress'
}

test_check_owner_requires_current_registration() {
  make_home check-owner
  printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME_DIR/state/step.check.sh"
  chmod 700 "$HOME_DIR/state/step.check.sh"
  req own req-alpha check:step 2>/dev/null && fail 'an unregistered check became an owner'
  FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-check-register.sh" step >/dev/null || fail 'check registration failed'
  req own req-alpha check:step || fail 'a registered check was refused'
  [ -z "$(req stale)" ] || fail 'a registered check did not count as owner'
  printf 'exit 1\n' >> "$HOME_DIR/state/step.check.sh"
  assert_contains "$(req stale)" 'no live owner' 'an edited check suppressed the wake'
  req own req-alpha check:step 2>/dev/null && fail 'an edited check became an owner'
  pass 'check owner: registration must still match its executable'
}

test_pr_poll_owners_use_watcher_authentication() {
  local url
  for url in https://github.com/example/repo/pull/7 https://gitlab.com/example/repo/-/merge_requests/7 https://forge.example/group/nested/repo/-/merge_requests/7; do
    make_home "pr-owner-${url#https://}"
    mkdir "$HOME_DIR/fakebin"
    fm_fake_exit0 "$HOME_DIR/fakebin" glab
    printf 'kind=ship\n' > "$HOME_DIR/state/task-x.meta"
    OUT=$(PATH="$HOME_DIR/fakebin:$PATH" FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-pr-check.sh" task-x "$url" 2>&1)
    STATUS=$?
    [ "$STATUS" = 0 ] || fail "canonical PR registration failed: $OUT"
    req own req-alpha check:task-x || fail 'an authenticated PR poll was refused as owner'
    [ -z "$(req stale)" ] || fail 'an authenticated PR poll caused an ownerless wake'
    mv "$HOME_DIR/state/task-x.pr-poll-registration" "$HOME_DIR/state/saved-registration"
    req own req-alpha check:task-x 2>/dev/null && fail 'an unregistered PR poll was accepted as owner'
    assert_contains "$(req stale)" 'no live owner' 'a PR poll without its registration suppressed the wake'
    mv "$HOME_DIR/state/saved-registration" "$HOME_DIR/state/task-x.pr-poll-registration"
    printf 'exit 1\n' >> "$HOME_DIR/state/task-x.check.sh"
    req own req-alpha check:task-x 2>/dev/null && fail 'a modified PR poll was accepted as owner'
    assert_contains "$(req stale)" 'no live owner' 'a modified PR poll suppressed the wake'
  done
  pass 'PR poll owner: canonical registrations count, missing or altered registrations do not'
}

test_x_poll_owners_use_watcher_authentication() {
  make_home x-owner
  bash -c '. "$1/bin/fm-x-lib.sh"; fmx_poll_shim_content "$1" "$1"' _ "$HOME_DIR" > "$HOME_DIR/state/x-watch.check.sh"
  chmod 700 "$HOME_DIR/state/x-watch.check.sh"
  req own req-alpha check:x-watch || fail 'an authenticated X poll was refused as owner'
  [ -z "$(req stale)" ] || fail 'an authenticated X poll caused an ownerless wake'
  mv "$HOME_DIR/bin/fm-x-poll.sh" "$HOME_DIR/bin/saved-x-poll.sh"
  req own req-alpha check:x-watch 2>/dev/null && fail 'an X poll with no executable was accepted as owner'
  assert_contains "$(req stale)" 'no live owner' 'an X poll with no executable suppressed the wake'
  mv "$HOME_DIR/bin/saved-x-poll.sh" "$HOME_DIR/bin/fm-x-poll.sh"
  printf 'exit 1\n' >> "$HOME_DIR/state/x-watch.check.sh"
  req own req-alpha check:x-watch 2>/dev/null && fail 'a modified X poll was accepted as owner'
  assert_contains "$(req stale)" 'no live owner' 'a modified X poll suppressed the wake'
  pass 'X poll owner: the watcher shim and trusted executable must remain valid'
}

test_fresh_primary_creates_state_only_after_scope_verification() {
  make_home fresh
  rmdir "$HOME_DIR/state"
  OUT=$(printf '{"prompt":"first message"}' | FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-captain-hold-prompt.sh")
  assert_contains "$OUT" 'please ship alpha' 'a fresh Claude primary did not inject requests'
  assert_contains "$(req list)" 'first message' 'a fresh Claude primary lost its first message'
  make_home fresh-direct
  rmdir "$HOME_DIR/state"
  [ "$(say first)" = m1 ] || fail 'capture required state before checkout verification'
  make_home fresh-excluded
  git -C "$HOME_DIR" add AGENTS.md bin && git -C "$HOME_DIR" commit -qm base
  git -C "$HOME_DIR" worktree add -q "$HOME_DIR/task"
  printf '{"prompt":"excluded"}' | FM_HOME="$HOME_DIR/task" "$HOME_DIR/task/bin/fm-captain-hold-prompt.sh" >/dev/null
  assert_absent "$HOME_DIR/task/state" 'a task worktree created state'
  printf excluded | FM_HOME="$HOME_DIR/task" "$HOME_DIR/task/bin/fm-request.sh" capture >/dev/null
  assert_absent "$HOME_DIR/task/state" 'direct task capture created state'
  rmdir "$HOME_DIR/state"
  printf 'mate-a\n' > "$HOME_DIR/.fm-secondmate-home"
  printf '{"prompt":"excluded"}' | FM_HOME="$HOME_DIR" "$HOME_DIR/bin/fm-captain-hold-prompt.sh" >/dev/null
  say excluded >/dev/null
  assert_absent "$HOME_DIR/state" 'a secondmate home created capture state'
  pass 'fresh capture: verified primary creates state, excluded homes remain inert'
}

test_delivery_receipts_are_turn_scoped() {
  make_home turn-receipts
  say A >/dev/null; say B >/dev/null
  printf A | req inject tA >/dev/null
  printf A | req delivered tA
  req receipt tA
  OUT=$(cat "$HOME_DIR/data/captain-messages.jsonl")
  assert_not_contains "$OUT" '"ids": ["m2"]' 'A receipted queued B'
  req progress req-alpha 'changed after A'
  OUT=$(printf B | req inject tB)
  assert_contains "$OUT" 'please ship alpha' 'B did not get current requests'
  printf B | req delivered tB
  req classify m1 discussion; req classify m2 discussion
  guard; expect_code 2 "$STATUS" 'A receipt released B without B context'
  guard; expect_code 0 "$STATUS" 'the refusal context did not release B'
  OUT=$(printf B | req inject tB2)
  assert_contains "$OUT" 'please ship alpha' 'redelivered B skipped current requests'
  printf B | req delivered tB2
  guard; expect_code 2 "$STATUS" 'an earlier receipt released a repeated delivery'
  pass 'delivery receipts: queued and repeated messages each need their own context'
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
import { execFileSync, spawnSync } from "node:child_process";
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
const events = () => readFileSync(`${home}/data/captain-messages.jsonl`, "utf8").trim().split("\n").map(JSON.parse);
const commit = async (prepared, prompt) => {
  await emit("message_end", { message: { role: "user", content: [{ type: "text", text: prompt }] } });
  await emit("message_end", { message: { role: "custom", ...prepared.message } });
};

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
const retried = await start("ship $& gamma");
check(retried.message, "a discarded preparation counted as delivered");
check(!events().some(event => event.event === "delivered"), "a discarded preparation was recorded as delivered");
await commit(retried, "ship $& gamma");
await start("automatic continuation");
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

await type("queued A"); await type("queued B");
const turnA = await start("queued A");
await commit(turnA, "queued A");
check(events().filter(event => event.event === "delivered").at(-1).text === "queued A", "A recorded B as delivered");
writeFileSync(`${home}/data/backlog.md`, "## Queued\n- [ ] req-alpha - Ship alpha\n  please ship alpha: changed after A\n");
const turnB = await start("queued B");
check(turnB.message.content.includes("changed after A"), "B reused the request context from A");
request("classify", "m3", "discussion"); request("classify", "m4", "discussion");
await emit("message_end", { message: { role: "user", content: "queued B" } });
const guardCode = () => spawnSync(`${home}/bin/fm-request.sh`, ["guard"]).status;
check(guardCode() === 2, "A's receipt released B without B's context");
await emit("message_end", { message: { role: "custom", ...turnB.message } });
check(guardCode() === 0, "B's own context did not release the guard");
const repeated = await start("queued B");
check(repeated.message && repeated.message.details.ids[0] !== turnB.message.details.ids[0], "a repeated message reused its earlier receipt");
await commit(repeated, "queued B");
check(guardCode() === 0, "a repeated delivery with fresh context was refused");

const guardResult = () => spawnSync(`${home}/bin/fm-request.sh`, ["guard"], { encoding: "utf8" });
const classifyLatest = () => request("classify", events().findLast(event => event.event === "message").id, "discussion");
for (const content of ["steered", [{ type: "text", text: "steered block" }], [{ type: "image" }]]) {
  const text = typeof content === "string" ? content : content[0].text ?? "";
  await type(text);
  await emit("message_end", { message: { role: "user", content } });
  classifyLatest();
  const refused = guardResult();
  check(refused.status === 2, "a classified steering message ended without its request context");
  check(refused.stderr.includes("please ship alpha"), "the steering refusal lost the open requests");
  check(guardCode() === 0, "the steering refusal did not stand in for its receipt");
}
await type("/skill:stow steered");
await emit("message_end", { message: { role: "custom", attribution: "user", customType: "skill", content: "expanded steered skill" } });
classifyLatest();
check(guardResult().status === 2, "a steered skill bypassed request context");
check(guardCode() === 0, "the steered skill refusal did not release the guard");

await type("batch A"); classifyLatest(); await type("batch B"); classifyLatest();
const batch = await start("batch A\n\nbatch B");
await emit("message_end", { message: { role: "user", content: "batch A" } });
await emit("message_end", { message: { role: "user", content: "batch B" } });
await emit("message_end", { message: { role: "custom", ...batch.message } });
check(guardCode() === 0, "a batch with delivered request context was refused");
for (const message of [
  { role: "user", attribution: "agent", content: "agent continuation" },
  { role: "user", content: "\u2063FIRSTMATE_OP: v1 watcher: notice" },
  { role: "custom", attribution: "agent", customType: "notice", content: "notice" },
]) {
  await emit("message_end", { message });
  check(guardCode() === 0, "an operational notice required a captain receipt");
}
await emit("message_end", { message: { role: "user", content: "subagent delivery" } }, sub);
check(guardCode() === 0, "a subagent delivery required a primary receipt");

await type("/model"); await type("!ls"); await type("plain"); await start("plain");
await type("/new"); await emit("session_switch", {}); await start("seeded by omp");
check(!request("list").includes("/model") && !request("list").includes("/new") && !request("list").includes("ls\n"), "an omp command was captured");
const lastRecorded = () => readFileSync(`${home}/data/captain-messages.jsonl`, "utf8").trim().split("\n")
  .map(line => JSON.parse(line)).findLast(event => event.event === "message").text;
for (const handled of ["/model", "/model opus", "/model:opus", "/new", "/delete", "/settings", "/compact", "/fm-reset", "/fm-reset 1234"]) {
  await type(handled); await type("hello"); await start("hello");
  await start("seeded by omp");
  check(lastRecorded() === "hello", `${handled} was recorded`);
  await type("/skill:stow again"); await start("expanded skill text");
  check(lastRecorded() === "/skill:stow again", `${handled} was recorded with another command`);
}
for (const words of ["/settings are wrong, fix them", "/compact keep the plan", "/modelling question", "/afk", "/queue ship it",
  "/new explain this", "/delete explain this", "/fm-reset: it is broken, fix it", "/fm-reset\nis broken, fix it"]) {
  await type(words);
  check(lastRecorded() === words, `${words} was not captured when typed`);
  await type("steer"); await start("steer"); await start("text omp made of it");
  check(events().some(event => event.event === "message" && event.text === words), `${words} was lost`);
}
const beforeSlash = events().filter(event => event.event === "message").length;
await type("/first request"); await type("/second request");
check(events().filter(event => event.event === "message").length === beforeSlash + 2, "slash messages were buffered or joined");
await emit("session_switch", {});
check(request("list").includes("/first request") && request("list").includes("/second request"), "a session switch lost slash input");
await type("/skill:stow now"); await type("steer"); await start("steer"); await start("expanded skill text");
check(request("list").includes("/skill:stow now"), "a delivered slash command was lost");
await type("queued behind dialog");
const asked = await emit("tool_result", { toolName: "ask", isError: false, toolCallId: "c", content: [{ type: "text", text: "Other: use blue" }] });
check(request("list").includes("use blue"), "an answer typed in a question dialog was lost");
check(asked.additionalContext.includes("please ship alpha"), "a dialog answer was not followed by the open requests");
check(events().filter(event => event.event === "delivered").at(-1).text === "Other: use blue", "a dialog answer delivered queued input");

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

test_omp_checks_the_inbox_once_per_turn_end() {
  make_home omp-once
  mkdir -p "$HOME_DIR/.omp/extensions"
  cp "$ROOT/.omp/extensions/fm-primary-omp.ts" "$HOME_DIR/.omp/extensions/"
  cat > "$HOME_DIR/bin/fm-decision-inbox.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$FM_HOME/inbox-checks"
[ -e "$FM_HOME/missing-card" ] || exit 0
echo 'Missing inbox card' >&2
exit 2
SH
  cat > "$HOME_DIR/bin/fm-turnend-guard.sh" <<'SH'
#!/usr/bin/env bash
"${0%/*}/fm-decision-inbox.sh" guard
[ ! -e "$FM_HOME/killed" ] || kill -9 $$
[ ! -p "$FM_HOME/held" ] || read -r _ < "$FM_HOME/held"
[ ! -e "$FM_HOME/broken" ] || exit 1
SH
  mkfifo "$HOME_DIR/held.pipe"
  OUT=$(cd "$HOME_DIR" && FM_HOME="$HOME_DIR" node --experimental-strip-types --no-warnings --input-type=module 2>&1 <<'JS'
import { execFileSync } from "node:child_process";
import { chmodSync, existsSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
const home = process.env.FM_HOME;
const handlers = new Map(), sent = [];
const schema = new Proxy(() => schema, { get: () => schema });
(await import(`${home}/.omp/extensions/fm-primary-omp.ts`)).default({
  zod: schema, registerTool() {}, registerCommand() {},
  on(event, handler) { handlers.set(event, [...(handlers.get(event) ?? []), handler]); },
  sendMessage(message) { sent.push(message); },
});
const ctx = { agent: { kind: "main" }, mode: "rpc", hasPendingMessages: () => false, ui: { notify() {} } };
const emit = async (event, data = {}, from = ctx) => { for (const handler of handlers.get(event) ?? []) await handler(data, from); };
const answer = { role: "assistant", stopReason: "stop", content: [] };
const log = `${home}/inbox-checks`;
const checks = async (...events) => {
  rmSync(log, { force: true });
  for (const [event, data, from] of events) await emit(event, data, from);
  return existsSync(log) ? readFileSync(log, "utf8").trim().split("\n").length : 0;
};
const start = ["agent_start"], stop = ["session_stop", { stop_hook_active: false, last_assistant_message: answer }];
const end = ["agent_end", { messages: [answer] }];
const waiting = ["agent_end", { messages: [answer], willContinue: true, awaitingAsyncWork: true }];
const expect = async (count, why, ...events) => {
  const got = await checks(...events);
  if (got !== count) throw new Error(`${why}: ${got} inbox checks instead of ${count}`);
};
await expect(1, "one finished turn", start, stop, end);
await expect(1, "a turn ending beside a running job", start, waiting);
await expect(1, "a subagent starting after the stop check", start, stop, ["agent_start", {}, { ...ctx, agent: { kind: "sub" } }], end);
await expect(2, "a loop that started after the stop check", start, stop, start, waiting);
await expect(2, "a second end after the stop check was used", start, stop, end, end);
const failedStop = ["session_stop", { stop_hook_active: false, last_assistant_message: { ...answer, stopReason: "error" } }];
await expect(2, "a stop after a failed turn, which skips the inbox", start, failedStop, end);
writeFileSync(`${home}/killed`, "");
await expect(2, "a stop check that was killed", start, stop, end);
rmSync(`${home}/killed`);
writeFileSync(`${home}/broken`, "");
await expect(2, "a stop check that failed", start, stop, end);
rmSync(`${home}/broken`);
chmodSync(`${home}/bin/fm-turnend-guard.sh`, 0o644);
await expect(1, "a stop check that could not start", start, stop, end);
chmodSync(`${home}/bin/fm-turnend-guard.sh`, 0o755);
writeFileSync(`${home}/missing-card`, "");
if (sent.length) throw new Error("a covered turn was refused");
await expect(1, "a new question beside a running job", start, waiting);
if (!sent.some(message => message.content.includes("Missing inbox card"))) throw new Error("a missing card did not refuse the turn end");
rmSync(`${home}/missing-card`);
renameSync(`${home}/held.pipe`, `${home}/held`);
await emit(...start);
const abandoned = emit(...stop);
await emit("agent_end", { messages: [{ ...answer, stopReason: "aborted" }] });
await emit(...start);
writeFileSync(`${home}/held`, "go\n");
await abandoned;
await expect(1, "a loop that started before an abandoned stop check finished", waiting);
rmSync(`${home}/held`);
await emit(...start);
await emit(...stop);
execFileSync(`${home}/bin/fm-request.sh`, ["capture"], { input: "Typed during the stop check" });
sent.length = 0;
await expect(0, "a request refusal after a clean stop check", end);
if (!sent.some(message => message.content.includes("Typed during the stop check"))) throw new Error("a message typed during the stop check did not refuse the turn end");
JS
  ); STATUS=$?
  [ "$STATUS" = 0 ] && [ -z "$OUT" ] || fail "omp inbox checks: $OUT"
  pass 'omp extension: one inbox check per turn end, repeated whenever the stop check did not cover it, and requests always checked'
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

test_reply_admission_discovers_checkout_once() {
  local real_git out calls
  make_home reply-admission
  real_git=$(command -v git)
  mkdir "$HOME_DIR/fakebin"
  # shellcheck disable=SC2016 # The generated Git recorder expands its own arguments.
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "$FM_GIT_CALLS"\nexec %q "$@"\n' "$real_git" > "$HOME_DIR/fakebin/git"
  chmod +x "$HOME_DIR/fakebin/git"
  out=$(printf hello | PATH="$HOME_DIR/fakebin:$PATH" FM_GIT_CALLS="$HOME_DIR/git-calls" req inject admission)
  assert_contains "$out" 'req-alpha' 'admission lost open request context'
  [ "${out%%$'\n'*}" = admission ] || fail 'admission lost the delivery id'
  calls=$(wc -l < "$HOME_DIR/git-calls" | tr -d ' ')
  [ "$calls" -eq 2 ] || fail "reply admission repeated checkout discovery: $calls Git calls instead of two for the admitted request"
  pass 'reply admission: one checkout discovery with shared in-process decision context'
}

test_request_refusal_defers_inbox_scan() {
  make_home refusal-cost
  say 'Which scope?' >/dev/null
  cat > "$HOME_DIR/bin/fm-decision-inbox.sh" <<'SH'
#!/usr/bin/env bash
printf 'scan\n' >> "$FM_HOME/state/inbox-scans"
printf 'Missing inbox card\n' >&2
exit 2
SH
  stop false --omp
  expect_code 2 "$STATUS" 'an unclassified message must block'
  assert_contains "$OUT" 'Which scope?' 'the request refusal lost the question'
  assert_absent "$HOME_DIR/state/inbox-scans" 'a refused request unnecessarily scanned the inbox'
  req classify m1 question
  stop true --omp
  expect_code 2 "$STATUS" 'classified requests must still check pending inbox cards'
  assert_present "$HOME_DIR/state/inbox-scans" 'a pending card escaped checking after classification'
  assert_contains "$OUT" 'Missing inbox card' 'the inbox refusal was lost'
  pass 'request refusal: defer inbox scan until request tracking permits continuation'
}

test_reply_admission_discovers_checkout_once
test_request_refusal_defers_inbox_scan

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
test_check_owner_requires_current_registration
test_fresh_primary_creates_state_only_after_scope_verification
test_delivery_receipts_are_turn_scoped
test_arm_registers_a_runnable_check
test_claude_prompt_hook_captures_and_injects
test_open_request_needs_supervision
test_omp_extension_tracks_every_captain_input
test_omp_checks_the_inbox_once_per_turn_end
test_pr_poll_owners_use_watcher_authentication
test_x_poll_owners_use_watcher_authentication
test_session_start_leads_with_requests

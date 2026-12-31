#!/usr/bin/env bash
# Contract tests for bin/fm-test-run.sh - the single owner of behavior suite
# selection, portable lane composition, proven-isolated --jobs, timing markers,
# JSON artifacts, coverage guard, and aggregate exit status.
#
# These tests intentionally exercise the runner with fixtures, --list, and
# focused scheduler checks, not the complete Firstmate suite.
set -u

# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

RUNNER="$ROOT/bin/fm-test-run.sh"

assert_present "$RUNNER" "bin/fm-test-run.sh is missing"
[ -x "$RUNNER" ] || fail "bin/fm-test-run.sh must be executable"

test_live_environment_isolation() {
  local tmp repo script mode out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-env.XXXXXX")
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests" "$tmp/live/state" "$tmp/evidence"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/environment-helpers.sh" "$repo/tests/environment-helpers.sh"
  printf 'live sentinel\n' > "$tmp/live/state/sentinel"
  for script in fm-brief fm-composer-lib; do
    cat > "$repo/tests/$script.test.sh" <<'SH'
#!/usr/bin/env bash
set -eu
[ "$FM_HOME" != "$LIVE_HOME" ] || { echo 'not ok - inherited live home'; exit 1; }
[ -d "$FM_HOME" ] || { echo 'not ok - isolated home absent'; exit 1; }
for name in FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE FM_ROOT_OVERRIDE FM_WAKE_QUEUE FM_WAKE_QUEUE_LOCK STATE FM_ROOT; do
  [ -z "${!name:-}" ] || { echo "not ok - inherited $name"; exit 1; }
done
case "$FM_PROCEVENT_CLAIM_ROOT" in "$FM_HOME"/*) ;; *) echo 'not ok - foreign claims'; exit 1 ;; esac
printf '%s\n' "$FM_HOME" > "$EVIDENCE/$(basename "$0").home"
mkdir -p "$FM_HOME/state"
printf 'isolated write\n' > "$FM_HOME/state/result"
echo 'ok - isolated environment'
SH
  done
  for mode in serial parallel; do
    out="$tmp/$mode.out"
    if ! env LIVE_HOME="$tmp/live" EVIDENCE="$tmp/evidence" \
      FM_HOME="$tmp/live" FM_STATE_OVERRIDE="$tmp/live/state" \
      FM_DATA_OVERRIDE="$tmp/live/data" FM_CONFIG_OVERRIDE="$tmp/live/config" \
      FM_PROJECTS_OVERRIDE="$tmp/live/projects" FM_ROOT_OVERRIDE="$tmp/live" \
      STATE="$tmp/live/state" FM_ROOT="$tmp/live" \
      FM_WAKE_QUEUE="$tmp/live/state/.wake-queue" FM_WAKE_QUEUE_LOCK="$tmp/live/state/.wake-queue.lock" \
      FM_PROCEVENT_CLAIM_ROOT="$tmp/live/claims" \
      "$repo/bin/fm-test-run.sh" --jobs "$([ "$mode" = serial ] && echo 1 || echo 2)" \
      tests/fm-brief.test.sh tests/fm-composer-lib.test.sh > "$out" 2>&1; then
      fail "$mode runner inherited live paths: $(cat "$out")"
    fi
    [ "$(cat "$tmp/evidence/fm-brief.test.sh.home")" != "$(cat "$tmp/evidence/fm-composer-lib.test.sh.home")" ] \
      || fail "$mode tests shared an operational home"
  done
  [ "$(find "$tmp/live" -type f | wc -l | tr -d ' ')" = 1 ] || fail "suite wrote to the live fixture"
  [ "$(cat "$tmp/live/state/sentinel")" = 'live sentinel' ] || fail "suite changed live sentinel"
  cat > "$tmp/direct.sh" <<'SH'
#!/usr/bin/env bash
set -eu
. "$TEST_LIB"
[ "$FM_HOME" != "$LIVE_HOME" ] || { echo 'not ok - helper inherited live home'; exit 1; }
[ -z "${FM_STATE_OVERRIDE:-}${FM_WAKE_QUEUE:-}${STATE:-}" ] || { echo 'not ok - helper inherited derived paths'; exit 1; }
[ -d "$FM_HOME" ] || { echo 'not ok - helper home absent'; exit 1; }
echo 'ok - direct test isolated'
SH
  env LIVE_HOME="$tmp/live" TEST_LIB="$ROOT/tests/lib.sh" FM_HOME="$tmp/live" \
    FM_STATE_OVERRIDE="$tmp/live/state" FM_WAKE_QUEUE="$tmp/live/state/.wake-queue" STATE="$tmp/live/state" \
    bash "$tmp/direct.sh" > "$tmp/direct.out" 2>&1 \
    || fail "standalone test inherited live paths: $(cat "$tmp/direct.out")"
  rm -rf "${tmp:?}"
  pass "serial, parallel, and standalone tests isolate operational homes and derived paths"
}

test_standalone_environment_setup() {
  local tmp script out home
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-entry-environment.XXXXXX")
  mkdir -p "$tmp/live/state"
  cat > "$tmp/probe.bash" <<'SH'
probe_entry_environment() {
  [ "${BASH_SOURCE[1]:-}" = "$ENTRY_SCRIPT" ] || return 0
  [ -n "${FM_HOME:-}" ] && [ "$FM_HOME" != "$LIVE_HOME" ] || return 0
  trap - DEBUG
  [ -d "$FM_HOME/state" ] || {
    echo 'not ok - standalone entry lacks operational home'; exit 1;
  }
  local name
  for name in FM_STATE_OVERRIDE FM_DATA_OVERRIDE FM_CONFIG_OVERRIDE FM_PROJECTS_OVERRIDE FM_ROOT_OVERRIDE STATE FM_ROOT FM_WAKE_QUEUE FM_WAKE_QUEUE_LOCK FM_LOCK_OWNER_DIR FM_LOCK_HELD_PID FM_BACKEND FM_PROC_ROOT_OVERRIDE; do
    [ -z "${!name:-}" ] || { echo "not ok - standalone entry inherited $name"; exit 1; }
  done
  case "$FM_PROCEVENT_CLAIM_ROOT" in "$FM_HOME"/*) ;; *) echo 'not ok - standalone entry inherited claims'; exit 1 ;; esac
  printf 'entry-environment-isolated\nentry-home=%s\n' "$FM_HOME"
  exit 0
}
set -T
trap probe_entry_environment DEBUG
SH
  for script in \
    tests/fm-afk-desktop-live-e2e.test.sh \
    tests/fm-afk-desktop-policy-live-e2e.test.sh \
    tests/fm-afk-fixture-isolation.test.sh \
    tests/fm-afk-inject-e2e.test.sh \
    tests/fm-afk-inject-herdr-e2e.test.sh \
    tests/fm-afk-launch.test.sh \
    tests/fm-afk-omp-herdr-live-e2e.test.sh \
    tests/fm-ask-user-gate-live-e2e.test.sh \
    tests/fm-backend-autodetect-smoke.test.sh \
    tests/fm-backend-cmux-smoke.test.sh \
    tests/fm-backend-herdr-eventwait-smoke.test.sh \
    tests/fm-backend-herdr-focus-flash-e2e.test.sh \
    tests/fm-backend-herdr-launcher-workspace-e2e.test.sh \
    tests/fm-backend-herdr-presentation-e2e.test.sh \
    tests/fm-backend-herdr-prune-safety-e2e.test.sh \
    tests/fm-backend-herdr-respawn-idem-e2e.test.sh \
    tests/fm-backend-herdr-smoke.test.sh \
    tests/fm-backend-herdr-workspace-per-home-e2e.test.sh \
    tests/fm-backend-tmux-smoke.test.sh \
    tests/fm-backend-zellij-smoke.test.sh \
    tests/fm-claude-stop-autoarm-live-e2e.test.sh \
    tests/fm-codex-continuity-live-e2e.test.sh \
    tests/fm-gitignore-config.test.sh \
    tests/fm-gotmp.test.sh \
    tests/fm-grok-continuity-live-e2e.test.sh \
    tests/fm-harness-liveness-drift-live-e2e.test.sh \
    tests/fm-herdr-session-cleanup-e2e.test.sh \
    tests/fm-omp-herdr-live-e2e.test.sh \
    tests/fm-omp-primary-live-e2e.test.sh \
    tests/fm-opencode-primary-live-e2e.test.sh \
    tests/fm-pi-primary-live-e2e.test.sh \
    tests/fm-pi-primary-types.test.sh \
    tests/fm-quota-array-dispatch-live-e2e.test.sh \
    tests/fm-tmux-agent-liveness.test.sh; do
    out=$(env \
      -u FM_AFK_DESKTOP_LIVE -u FM_AFK_OMP_HERDR_LIVE_E2E -u FM_AFK_PI_HERDR_E2E \
      -u FM_CLAUDE_LIVE_E2E -u FM_CODEX_LIVE_E2E -u FM_GROK_LIVE_E2E -u FM_GROK_STOP_LIVE_E2E \
      -u FM_HARNESS_LIVENESS_DRIFT -u FM_HERDR_SMOKE_REAL_CLAUDE -u FM_OMP_HERDR_LIVE_E2E \
      -u FM_OMP_LIVE_E2E -u FM_OPENCODE_LIVE_E2E -u FM_PI_LIVE_E2E \
      -u FM_QUOTA_ARRAY_DISPATCH_LIVE_E2E -u FM_REVIEW_ROUND_LIVE -u FM_SEND_MARKER_HERDR_E2E \
      BASH_ENV="$tmp/probe.bash" ENTRY_SCRIPT="$ROOT/$script" LIVE_HOME="$tmp/live" \
      FM_HOME="$tmp/live" FM_STATE_OVERRIDE="$tmp/live/state" FM_DATA_OVERRIDE="$tmp/live/data" \
      FM_CONFIG_OVERRIDE="$tmp/live/config" FM_PROJECTS_OVERRIDE="$tmp/live/projects" \
      FM_ROOT_OVERRIDE="$tmp/live" STATE="$tmp/live/state" FM_ROOT="$tmp/live" \
      FM_WAKE_QUEUE="$tmp/live/state/.wake-queue" FM_WAKE_QUEUE_LOCK="$tmp/live/state/.wake-queue.lock" \
      FM_PROCEVENT_CLAIM_ROOT="$tmp/live/claims" FM_LOCK_OWNER_DIR="$tmp/live/owner" \
      FM_LOCK_HELD_PID=123 FM_BACKEND=herdr FM_PROC_ROOT_OVERRIDE="$tmp/live/proc" \
      bash "$ROOT/$script" 2>&1) || fail "$script setup: $out"
    assert_contains "$out" 'entry-environment-isolated' "$script setup probe did not reach its boundary"
    home=$(printf '%s\n' "$out" | sed -n 's/^entry-home=//p')
    [ -n "$home" ] || fail "$script setup probe omitted its home"
    assert_absent "$home" "$script standalone temporary home leaked"
  done
  rm -rf "${tmp:?}"
  pass "standalone entry points reset inherited operational paths before behavior (no live agents)"
}

test_standalone_pr_cleanup() {
  local out path expected rc
  for expected in 0 17; do
    rc=0
    out=$(TEST_LIB="$ROOT/tests/lib.sh" PR_HELPERS="$ROOT/tests/pr-helpers.sh" EXPECTED="$expected" bash -eu -c '
      . "$TEST_LIB"
      extra=$(mktemp -d "${TMPDIR:-/tmp}/fm-existing-cleanup.XXXXXX")
      FM_TEST_CLEANUP_DIRS+=("$extra")
      . "$PR_HELPERS"
      printf "%s\n%s\n%s\n" "$FM_TEST_PRIVATE_HOME" "$PR_TMP" "$extra"
      exit "$EXPECTED"
    ') || rc=$?
    expect_code "$expected" "$rc" "standalone cleanup preserves exit status"
    while IFS= read -r path; do
      [ ! -d "$path" ] || fail "standalone PR helper leaked temporary directory: $path"
    done <<< "$out"
  done
  pass "standalone PR cleanup preserves both private-home and PR-fixture cleanup on success and failure"
}

test_tmpdir_boundary() {
  local tmp repo candidate rc expected
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-tmpdir.XXXXXX")
  tmp=$(cd "$tmp" && pwd -P)
  repo="$tmp/repo"
  mkdir -p "$repo/bin" "$repo/tests" "$repo/tmp" "$tmp/repo-sibling" "$tmp/fakebin"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/environment-helpers.sh" "$repo/tests/environment-helpers.sh"
  cat >"$repo/tests/probe.test.sh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$TMPDIR" >"$PROBE_OUTPUT"
SH
  ln -s "$repo/tmp" "$tmp/into-tree"
  ln -s "$repo" "$tmp/repo-link"
  for candidate in "$repo/tmp" "$repo" "$tmp/into-tree" "$tmp/repo-link/tmp"; do
    expected=$(cd "$candidate" && pwd -P)
    rc=0
    TMPDIR="$candidate" PROBE_OUTPUT="$tmp/probe" \
      "$tmp/repo-link/bin/fm-test-run.sh" tests/probe.test.sh \
      >"$tmp/out" 2>"$tmp/err" || rc=$?
    [ "$rc" -eq 2 ] || fail "in-tree TMPDIR $candidate must refuse with exit 2, got $rc"
    [ ! -e "$tmp/probe" ] || fail "unsafe TMPDIR must refuse before executing tests"
    [ ! -s "$tmp/out" ] || fail "unsafe TMPDIR must not emit run markers"
    [ "$(wc -l <"$tmp/err" | tr -d ' ')" -eq 1 ] || fail "refusal must be one line"
    [ "$(cat "$tmp/err")" = "fm-test-run: temporary directory $expected is inside repository $repo; set TMPDIR to a directory outside the repository (for example /tmp) and retry" ] \
      || fail "refusal must name the exact resolved temporary path: $(cat "$tmp/err")"
    assert_contains "$(cat "$tmp/err")" "set TMPDIR to a directory outside" "refusal names the fix"
  done
  for candidate in "$tmp/repo-sibling" "$tmp" /tmp; do
    TMPDIR="$candidate" PROBE_OUTPUT="$tmp/probe" \
      "$tmp/repo-link/bin/fm-test-run.sh" tests/probe.test.sh \
      >"$tmp/out" 2>"$tmp/err" || fail "outside TMPDIR $candidate must pass"
    [ "$(cat "$tmp/probe")" = "$candidate" ] || fail "outside TMPDIR must reach test unchanged"
    [ ! -s "$tmp/err" ] || fail "outside TMPDIR must not add diagnostics"
    rm -f "$tmp/probe"
  done
  cat >"$tmp/fakebin/mktemp" <<'SH'
#!/usr/bin/env bash
mkdir -p "$FORCED_RUN_TMP"
printf '%s\n' "$FORCED_RUN_TMP"
SH
  chmod +x "$tmp/fakebin/mktemp"
  rc=0
  PATH="$tmp/fakebin:$PATH" TMPDIR="$tmp" FORCED_RUN_TMP="$repo/runner-tmp" \
    PROBE_OUTPUT="$tmp/probe" "$repo/bin/fm-test-run.sh" tests/probe.test.sh \
    >"$tmp/out" 2>"$tmp/err" || rc=$?
  [ "$rc" -eq 2 ] || fail "in-tree runner temp root must refuse, got $rc"
  [ ! -e "$tmp/probe" ] || fail "unsafe runner temp root must refuse before tests"
  assert_contains "$(cat "$tmp/err")" "$repo/runner-tmp" "refusal names runner temp root"
  rm -rf "${tmp:?}"
  pass "temporary directories stay outside the physical repository and outside TMPDIR is unchanged"
}

test_list_all_exact_suite_coverage() {
  local listed expected missing extra f
  listed=$("$RUNNER" --list --all | LC_ALL=C sort)
  expected=$(
    for f in "$ROOT"/tests/*.test.sh; do
      [ -f "$f" ] || continue
      printf 'tests/%s\n' "$(basename "$f")"
    done | LC_ALL=C sort
  )
  [ -n "$listed" ] || fail "--list --all printed nothing"
  missing=$(comm -23 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  extra=$(comm -13 <(printf '%s\n' "$expected") <(printf '%s\n' "$listed") || true)
  [ -z "$missing" ] || fail "--list --all missing scripts: $missing"
  [ -z "$extra" ] || fail "--list --all unexpected scripts: $extra"
  # No duplicates.
  [ "$(printf '%s\n' "$listed" | uniq | wc -l | tr -d ' ')" = \
    "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" ] \
    || fail "--list --all must not duplicate scripts"
  pass "exact suite coverage: --all lists every tests/*.test.sh once"
}

test_family_selection() {
  local listed line
  listed=$("$RUNNER" --list --family pure-contract-unit)
  [ -n "$listed" ] || fail "--family pure-contract-unit selected nothing"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-test-run.test.sh' \
    || fail "pure-contract-unit must include fm-test-run.test.sh"
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      tests/*.test.sh) ;;
      *) fail "family selection produced non-test path: $line" ;;
    esac
  done <<<"$listed"
  # Family mode must not equal the complete suite for a narrow family.
  local all_count fam_count
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] \
    || fail "pure-contract-unit must be a proper subset of --all"
  pass "family selection returns a proper subset of the suite"
}

test_single_script_selection() {
  local listed
  listed=$("$RUNNER" --list tests/fm-lint.test.sh)
  [ "$listed" = "tests/fm-lint.test.sh" ] \
    || fail "single-script list expected tests/fm-lint.test.sh, got: $listed"
  pass "single-script selection lists exactly that path"
}

test_changed_file_selection_is_conservative() {
  local listed all_count fam_count listed_count
  # A path-mapped pure unit should not expand to --all.
  listed=$("$RUNNER" --list --family pure-contract-unit)
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  fam_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
  [ "$fam_count" -lt "$all_count" ] || fail "changed-informed pure family still full suite"
  # Directly exercise --changed: empty or partial selection is ok; must not
  # exceed the suite and must never silently become --all by accident.
  listed=$("$RUNNER" --list --changed --base HEAD 2>/dev/null || true)
  if [ -n "$listed" ]; then
    listed_count=$(printf '%s\n' "$listed" | wc -l | tr -d ' ')
    [ "$listed_count" -le "$all_count" ] || fail "changed selection larger than suite"
  fi
  # A single test path selects only that script (same contract as a
  # tests/*.test.sh change entry in the map).
  listed=$("$RUNNER" --list tests/fm-brief.test.sh)
  [ "$listed" = "tests/fm-brief.test.sh" ] \
    || fail "test-file-only change contract should select one script"
  pass "changed-file selection stays conservative (never silent full suite)"
}

init_changed_fixture_repo() {
  local repo=$1 script
  mkdir -p "$repo/bin" "$repo/tests"
  cp "$RUNNER" "$repo/bin/fm-test-run.sh"
  cp "$ROOT/tests/environment-helpers.sh" "$repo/tests/environment-helpers.sh"
  chmod +x "$repo/bin/fm-test-run.sh"
  for script in \
    fm-brief.test.sh \
    fm-ask-user-authority.test.sh \
    fm-cd-pretool-check.test.sh \
    fm-daemon.test.sh \
    fm-backend-herdr-smoke.test.sh \
    fm-secondmate-safety.test.sh \
    fm-session-start.test.sh \
    fm-afk-pi-herdr-return-e2e.test.sh \
    fm-backend.test.sh \
    fm-pr-merge.test.sh \
    fm-pi-watch-extension.test.sh \
    fm-afk-return.test.sh \
    fm-bearings-snapshot.test.sh \
    fm-backend-cmux.test.sh \
    fm-backend-zellij.test.sh \
    fm-backend-orca.test.sh \
    fm-omp-reset-submit.test.sh \
    fm-omp-reset.test.sh; do
    printf '#!/usr/bin/env bash\n# tests/lib.sh\n' >"$repo/tests/$script"
    chmod +x "$repo/tests/$script"
  done
  : >"$repo/tests/lib.sh"
  : >"$repo/tests/fm-backend-herdr-eventwait.test.py"
  : >"$repo/bin/fm-supervisor-target-lib.sh"
  : >"$repo/bin/fm-extension-loaded-lib.sh"
  : >"$repo/bin/unmapped-source.sh"
  printf '# .claude/settings.json\n# .pi/extensions/fm-primary-turnend-guard.ts\n' \
    >>"$repo/tests/fm-cd-pretool-check.test.sh"
  printf '# .pi/extensions/fm-primary-pi-watch.ts\n' >>"$repo/tests/fm-pi-watch-extension.test.sh"
  printf '# codex_hook_trust\n' >>"$repo/tests/fm-afk-pi-herdr-return-e2e.test.sh"
  : >"$repo/tests/codex_hook_trust.py"
  mkdir -p "$repo/.agents/skills/example" "$repo/.claude" "$repo/.pi/extensions" "$repo/src"
  : >"$repo/.agents/skills/example/SKILL.md"
  : >"$repo/.claude/settings.json"
  : >"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  : >"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  : >"$repo/src/unmapped.ts"
  git -C "$repo" init -q
  git -C "$repo" config --local commit.gpgsign false
  git -C "$repo" config --local tag.gpgsign false
  git -C "$repo" add .
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm baseline
}

test_changed_dependency_selection_and_unmapped_failure() {
  local tmp repo listed rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-changed.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"

  printf '\n' >>"$repo/tests/lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-pr-merge.test.sh" "shared helper selects pr-forge dependents"
  assert_contains "$listed" "tests/fm-secondmate-safety.test.sh" "shared helper selects secondmate dependents"
  assert_contains "$listed" "tests/fm-bearings-snapshot.test.sh" "shared helper selects snapshot dependents"
  git -C "$repo" add tests/lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm helper-change

  printf '\n' >>"$repo/tests/fm-backend-herdr-eventwait.test.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-backend-herdr-smoke.test.sh" "eventwait test selects Herdr coverage"
  assert_contains "$listed" "tests/fm-backend.test.sh" "eventwait test selects backend coverage"
  git -C "$repo" add tests/fm-backend-herdr-eventwait.test.py
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm eventwait-change

  printf '\n' >>"$repo/tests/codex_hook_trust.py"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-afk-pi-herdr-return-e2e.test.sh" "Codex hook trust helper selects the live coverage that uses it"
  git -C "$repo" add tests/codex_hook_trust.py
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm codex-trust-change

  printf '\n' >>"$repo/bin/fm-supervisor-target-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-daemon.test.sh" "supervisor target selects daemon coverage"
  assert_contains "$listed" "tests/fm-afk-return.test.sh" "supervisor target selects afk coverage"
  git -C "$repo" add bin/fm-supervisor-target-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm supervisor-change

  printf '\n' >>"$repo/bin/fm-extension-loaded-lib.sh"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-session-start.test.sh" "extension proof selects session-start coverage"
  assert_contains "$listed" "tests/fm-omp-reset-submit.test.sh" "extension proof selects reset sender coverage"
  assert_contains "$listed" "tests/fm-omp-reset.test.sh" "extension proof selects reset receiver coverage"
  git -C "$repo" add bin/fm-extension-loaded-lib.sh
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm extension-proof-change

  printf '\n' >>"$repo/.agents/skills/example/SKILL.md"
  printf '\n' >>"$repo/.claude/settings.json"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-pi-watch.ts"
  printf '\n' >>"$repo/.pi/extensions/fm-primary-turnend-guard.ts"
  listed=$(cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD)
  assert_contains "$listed" "tests/fm-ask-user-authority.test.sh" "skill source selects pure contract coverage"
  assert_contains "$listed" "tests/fm-cd-pretool-check.test.sh" "Claude and Pi source selects hook coverage"
  assert_contains "$listed" "tests/fm-pi-watch-extension.test.sh" "Pi source selects watcher coverage"
  git -C "$repo" add .agents .claude .pi
  git -C "$repo" -c user.name=test -c user.email=test@example.invalid commit -qm non-bin-source-change

  printf '\n' >>"$repo/src/unmapped.ts"
  set +e
  (cd "$repo" && bin/fm-test-run.sh --list --changed --base HEAD) >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "unmapped changed source must fail with exit 2, got $rc"
  grep -Fq 'no changed-test mapping for source path: src/unmapped.ts' "$tmp/err" \
    || fail "unmapped changed source failure is not actionable: $(cat "$tmp/err")"
  rm -rf "$tmp"
  pass "changed selection covers dependents and fails closed for unmapped source"
}

test_empty_selection_emits_summary() {
  local tmp repo out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-empty.XXXXXX")
  repo="$tmp/repo"
  init_changed_fixture_repo "$repo"
  printf 'documentation only\n' >"$repo/README.md"
  out=$(cd "$repo" && bin/fm-test-run.sh --changed --base HEAD --json "$tmp/artifacts/timing.json" 2>"$tmp/err") \
    || fail "empty valid changed selection must pass"
  [ "$out" = "FM_TEST_SUMMARY total=0 failed=0 skipped_gate=0 duration_ms=0" ] \
    || fail "empty selection summary is missing or non-deterministic: $out"
  json="$tmp/artifacts/timing.json"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["summary"] == {"duration_ms": 0, "failed": 0, "skipped_gate": 0, "total": 0}
assert doc["scripts"] == []
assert doc["families"] == []
' "$json" || { rm -rf "$tmp"; fail "empty selection JSON summary is wrong"; }
  rm -rf "$tmp"
  pass "empty changed selection emits deterministic text and JSON summaries"
}

test_timing_markers_and_json() {
  local tmp fixture out json begin_n end_n summary
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-timing.XXXXXX")
  fixture="$tmp/ok.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$fixture" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture"
exit 0
SH
  chmod +x "$fixture"
  "$RUNNER" --json "$json" "$fixture" >"$out" 2>"$tmp/err.txt" \
    || { rm -rf "$tmp"; fail "runner should pass on a green fixture"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$out" || true)
  [ "$begin_n" -eq 1 ] || fail "expected one FM_TEST_BEGIN, got $begin_n"
  [ "$end_n" -eq 1 ] || fail "expected one FM_TEST_END, got $end_n"
  grep -Eq '^FM_TEST_BEGIN .+ family=unclassified expected_gate_skip=none$' "$out" \
    || fail "BEGIN line missing family/expected_gate_skip: $(grep '^FM_TEST_BEGIN' "$out")"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=false$' "$out" \
    || fail "END line missing exit/duration/gate_skip: $(grep '^FM_TEST_END' "$out")"
  summary=$(grep '^FM_TEST_SUMMARY ' "$out" || true)
  assert_contains "$summary" "total=1" "summary total"
  assert_contains "$summary" "failed=0" "summary failed"
  assert_contains "$summary" "skipped_gate=0" "summary skipped_gate"
  grep -q '^FM_TEST_SLOWEST rank=1 ' "$out" \
    || fail "expected FM_TEST_SLOWEST rank=1"
  [ -f "$json" ] || fail "JSON timing artifact was not written"
  python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$json" \
    || fail "JSON timing artifact is not valid JSON"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert "scripts" in doc and len(doc["scripts"]) == 1, doc
assert doc["scripts"][0]["exit"] == 0
assert doc["scripts"][0]["gate_skip"] is False
assert doc["summary"]["total"] == 1
assert doc["summary"]["failed"] == 0
assert "duration_ms" in doc["scripts"][0]
assert "family" in doc["scripts"][0]
' "$json" || { rm -rf "$tmp"; fail "JSON timing artifact missing required fields"; }
  rm -rf "$tmp"
  pass "timing markers and JSON artifact are valid"
}

test_aggregate_exit_behavior() {
  local tmp pass_f fail_f rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-agg.XXXXXX")
  pass_f="$tmp/pass.test.sh"
  fail_f="$tmp/fail.test.sh"
  cat >"$pass_f" <<'SH'
#!/usr/bin/env bash
echo "ok - pass"
exit 0
SH
  cat >"$fail_f" <<'SH'
#!/usr/bin/env bash
echo "not ok - fail"
exit 1
SH
  chmod +x "$pass_f" "$fail_f"
  set +e
  "$RUNNER" "$pass_f" "$fail_f" >"$tmp/out.txt" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "aggregate exit must be non-zero when any script fails"
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out.txt" \
    || fail "summary should report total=2 failed=1: $(grep FM_TEST_SUMMARY "$tmp/out.txt")"
  # All-green stays 0.
  set +e
  "$RUNNER" "$pass_f" >"$tmp/out2.txt" 2>"$tmp/err2.txt"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { rm -rf "$tmp"; fail "aggregate exit must be 0 when every script passes"; }
  rm -rf "$tmp"
  pass "aggregate exit reflects any script failure"
}

test_gate_skip_accounting() {
  local tmp skip_f out json
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  json="$tmp/timing.json"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
exit 0
SH
  chmod +x "$skip_f"
  "$RUNNER" --json "$json" "$skip_f" >"$out" 2>"$tmp/err.txt" \
    || fail "gate-skip fixture must exit 0 from the runner"
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$out" \
    || fail "END must mark gate_skip=true: $(grep '^FM_TEST_END' "$out")"
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$out" \
    || fail "summary must count skipped_gate=1: $(grep FM_TEST_SUMMARY "$out")"
  python3 -c '
import json, sys
doc = json.load(open(sys.argv[1]))
assert doc["scripts"][0]["gate_skip"] is True
assert doc["summary"]["skipped_gate"] == 1
assert doc["summary"]["failed"] == 0
' "$json" || { rm -rf "$tmp"; fail "JSON gate_skip accounting is wrong"; }
  rm -rf "$tmp"
  pass "gate-skip accounting is honest and non-failing"
}

test_fail_on_gate_skip_token() {
  local tmp skip_f out rc
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-fail-skip.XXXXXX")
  skip_f="$tmp/skip.test.sh"
  out="$tmp/out.txt"
  cat >"$skip_f" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found"
exit 0
SH
  chmod +x "$skip_f"
  set +e
  "$RUNNER" --fail-on-gate-skip 'herdr not found' "$skip_f" >"$out" 2>"$tmp/err.txt"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || fail "fail-on-gate-skip must make herdr-not-found a hard failure"
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$out" \
    || fail "summary must report failed=1 under fail-on-gate-skip: $(grep FM_TEST_SUMMARY "$out")"
  grep -q 'required gate skip token' "$tmp/err.txt" \
    || fail "runner must log the required gate skip token"
  rm -rf "$tmp"
  pass "fail-on-gate-skip converts herdr-not-found into a hard failure"
}

test_exclude_family() {
  local listed
  listed=$("$RUNNER" --list --all --exclude-family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "exclude-family real-herdr-gated left a real-herdr script"
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-lint.test.sh' \
    || fail "exclude-family must retain pure-contract-unit scripts"
  # Explicit family mode still works; exclude of a different family is a no-op.
  listed=$("$RUNNER" --list --family real-herdr-gated)
  printf '%s\n' "$listed" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "family real-herdr-gated must list smoke test"
  pass "exclude-family drops the named primary family after selection"
}

test_runner_offline_neutralizer_floors() {
  local tmp fixture out
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-floors.XXXXXX")
  fixture="$tmp/env.test.sh"
  cat >"$fixture" <<'SH'
#!/usr/bin/env bash
echo "ok - fixture"
echo "reading=${FM_QUOTA_AXI_READING_DISABLE:-unset}"
echo "daemon=${FM_NOMISTAKES_DAEMON_DISABLE:-unset}"
SH
  chmod +x "$fixture"

  # A run that inherits neither neutralizer still never reaches the operator's
  # real quota-axi state or the machine's one shared no-mistakes daemon: the
  # runner floors both for every script it executes, sourcing suite or not.
  out=$(env -u FM_QUOTA_AXI_READING_DISABLE -u FM_NOMISTAKES_DAEMON_DISABLE \
    "$RUNNER" "$fixture" 2>"$tmp/err.txt") \
    || { rm -rf "$tmp"; fail "runner should pass on the env fixture"; }
  assert_contains "$out" "reading=1" "runner must floor FM_QUOTA_AXI_READING_DISABLE"
  assert_contains "$out" "daemon=1" "runner must floor FM_NOMISTAKES_DAEMON_DISABLE"

  # Both floors stay overridable, so the tests that own each contract can still
  # unset the neutralizer and prove the real behavior against their own stub.
  out=$(FM_QUOTA_AXI_READING_DISABLE=0 FM_NOMISTAKES_DAEMON_DISABLE=0 \
    "$RUNNER" "$fixture" 2>>"$tmp/err.txt") \
    || { rm -rf "$tmp"; fail "runner should pass with explicit neutralizer overrides"; }
  assert_contains "$out" "reading=0" "explicit FM_QUOTA_AXI_READING_DISABLE must win"
  assert_contains "$out" "daemon=0" "explicit FM_NOMISTAKES_DAEMON_DISABLE must win"
  rm -rf "$tmp"
  pass "runner floors both offline neutralizers without pinning them"
}

test_ci_workflow_offline_guards() {
  local workflow
  workflow="$ROOT/.github/workflows/ci.yml"
  assert_present "$workflow" ".github/workflows/ci.yml is missing"
  python3 - "$workflow" <<'PY' || fail "CI workflow offline guards are not intact"
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()
lines = text.splitlines()
problems = []

# 1. Workflow-level env, so every job inherits the neutralizer by default.
top_env = None
for i, line in enumerate(lines):
    if line == "env:":
        top_env = i
        break
if top_env is None:
    problems.append("ci.yml has no workflow-level env: block")
else:
    block = []
    for line in lines[top_env + 1:]:
        if line.strip() and not line.startswith(" "):
            break
        block.append(line)
    if not re.search(r'^\s+FM_QUOTA_AXI_READING_DISABLE:\s*"?1"?\s*$', "\n".join(block), re.M):
        problems.append("workflow-level env must set FM_QUOTA_AXI_READING_DISABLE to 1")

# 2. Nothing anywhere may set the neutralizer to another value.
for i, line in enumerate(lines, 1):
    m = re.match(r'^\s*FM_QUOTA_AXI_READING_DISABLE:\s*"?([^"\s]*)"?\s*$', line)
    if m and m.group(1) != "1":
        problems.append("line %d sets FM_QUOTA_AXI_READING_DISABLE to %r" % (i, m.group(1)))

# 3. Every run: block that actually executes tests re-asserts the neutralizer,
#    so a later job- or step-level override fails the lane instead of quietly
#    taking it online. Inspection-only calls (--check-coverage, --aggregate-json,
#    --list) execute no test and need no guard.
guard = 'FM_QUOTA_AXI_READING_DISABLE:-'
blocks = []
i = 0
while i < len(lines):
    m = re.match(r'^(\s*)(?:-\s+)?run:\s*\|', lines[i])
    if not m:
        i += 1
        continue
    indent = len(m.group(1)) + 2
    body = []
    i += 1
    while i < len(lines):
        line = lines[i]
        if line.strip() and (len(line) - len(line.lstrip())) < indent:
            break
        body.append(line)
        i += 1
    blocks.append("\n".join(body))

executing = 0
for body in blocks:
    runs_suite = bool(
        re.search(r'fm-test-run\.sh\s+(?!--check-coverage|--aggregate-json|--list)', body)
        or re.search(r'\btests/[A-Za-z0-9._-]+\.test\.sh\b', body)
    )
    if not runs_suite:
        continue
    executing += 1
    if guard not in body:
        problems.append(
            "a run: block executing tests has no FM_QUOTA_AXI_READING_DISABLE guard: %s"
            % " ".join(body.split())[:120]
        )

if executing < 4:
    problems.append("expected at least 4 test-executing CI run blocks, found %d" % executing)

if problems:
    for p in problems:
        print(p, file=sys.stderr)
    sys.exit(1)
PY
  pass "CI inherits the offline neutralizer and every test lane re-asserts it"
}

test_portable_shard_union_and_coverage_guard() {
  local s1 s2 proven serial herdr all_count union_count overlap out first
  s1=$("$RUNNER" --list --lane portable-parallel-1)
  s2=$("$RUNNER" --list --lane portable-parallel-2)
  proven=$("$RUNNER" --list --proven-isolated)
  serial=$("$RUNNER" --list --lane portable-serial)
  herdr=$("$RUNNER" --list --family real-herdr-gated)
  [ -n "$s1" ] && [ -n "$s2" ] || fail "portable parallel shards must be non-empty"
  # Shards disjoint.
  overlap=$(comm -12 <(printf '%s\n' "$s1" | LC_ALL=C sort) <(printf '%s\n' "$s2" | LC_ALL=C sort) || true)
  [ -z "$overlap" ] || fail "portable parallel shards overlap: $overlap"
  # Union of shards equals proven-isolated.
  [ "$(printf '%s\n' "$s1" "$s2" | LC_ALL=C sort -u)" = \
    "$(printf '%s\n' "$proven" | LC_ALL=C sort -u)" ] \
    || fail "shard union must equal proven-isolated set"
  # No herdr in portable lanes.
  printf '%s\n' "$s1" "$s2" "$serial" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    && fail "portable lanes must not include real-herdr-gated smoke"
  printf '%s\n' "$herdr" | grep -Fq 'tests/fm-backend-herdr-smoke.test.sh' \
    || fail "herdr family must include smoke"
  out=$("$RUNNER" --check-coverage)
  assert_contains "$out" "FM_TEST_COVERAGE ok" "coverage guard success marker"
  all_count=$("$RUNNER" --list --all | wc -l | tr -d ' ')
  union_count=$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort -u | wc -l | tr -d ' ')
  [ "$union_count" = "$all_count" ] \
    || fail "union of lanes ($union_count) must equal --all ($all_count)"
  # No duplicates across the four partitions.
  [ "$(printf '%s\n' "$s1" "$s2" "$serial" "$herdr" | LC_ALL=C sort | uniq -d | wc -l | tr -d ' ')" = "0" ] \
    || fail "lanes must not duplicate scripts"
  # LPT order: first script of shard 1 is the longest proven script.
  first=$(printf '%s\n' "$s1" | head -n 1)
  [ "$first" = "tests/fm-x-mode.test.sh" ] \
    || fail "shard 1 must start with the longest proven script, got $first"
  pass "portable shard union, disjointness, and coverage guard hold"
}

test_portable_serial_shards_partition_the_serial_lane() {
  local lanes count serial shard listed union dups shard_lane total cap heavy heavy_shards
  lanes=$("$RUNNER" --list-lanes)
  count=$(printf '%s\n' "$lanes" | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  [ "$count" -ge 2 ] || fail "expected at least two portable serial shard lanes, got $count"
  printf '%s\n' "$lanes" | grep -q "^portable-serial-1of${count}\$" \
    || fail "shard lane names must carry the shard count ${count}: $lanes"

  serial=$("$RUNNER" --list --lane portable-serial | LC_ALL=C sort)
  union=""
  shard=1
  while [ "$shard" -le "$count" ]; do
    shard_lane="portable-serial-${shard}of${count}"
    listed=$("$RUNNER" --list --lane "$shard_lane")
    [ -n "$listed" ] || fail "$shard_lane selected no tests"
    union=$(printf '%s\n%s' "$union" "$listed")
    shard=$((shard + 1))
  done
  union=$(printf '%s\n' "$union" | grep -v '^$' || true)

  dups=$(printf '%s\n' "$union" | LC_ALL=C sort | uniq -d || true)
  [ -z "$dups" ] || fail "portable serial shards run the same script twice: $dups"
  [ "$(printf '%s\n' "$union" | LC_ALL=C sort)" = "$serial" ] \
    || fail "portable serial shards must exactly cover the portable serial lane"

  # Every shard carries a real share of the lane, so no degenerate partition
  # leaves one runner doing nearly all of the work the split exists to spread.
  # The one exception is the indivisible omp watch-transition script, the
  # longest serial script: its shard holds nothing else, so a script joining it
  # means every other shard has outgrown it and the shard count needs revisiting.
  total=$(printf '%s\n' "$serial" | wc -l | tr -d ' ')
  cap=$((total * 6 / 10))
  heavy=tests/fm-omp-watch-transition.test.sh
  heavy_shards=0
  shard=1
  while [ "$shard" -le "$count" ]; do
    shard_lane="portable-serial-${shard}of${count}"
    listed=$("$RUNNER" --list --lane "$shard_lane")
    if printf '%s\n' "$listed" | grep -Fxq "$heavy"; then
      heavy_shards=$((heavy_shards + 1))
      [ "$listed" = "$heavy" ] \
        || fail "$shard_lane shares $heavy with $(($(printf '%s\n' "$listed" | wc -l) - 1)) other script(s): $(printf '%s\n' "$listed" | grep -Fxv "$heavy" | tr '\n' ' ')"
    else
      [ "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" -ge 2 ] \
        || fail "$shard_lane holds only one script: $listed"
    fi
    [ "$(printf '%s\n' "$listed" | wc -l | tr -d ' ')" -le "$cap" ] \
      || fail "$shard_lane holds more than $cap of $total scripts"
    shard=$((shard + 1))
  done
  [ "$heavy_shards" -eq 1 ] \
    || fail "$heavy must run in exactly one portable serial shard, found $heavy_shards"

  # Assignment is deterministic across invocations.
  [ "$("$RUNNER" --list --lane "portable-serial-1of${count}")" = \
    "$("$RUNNER" --list --lane "portable-serial-1of${count}")" ] \
    || fail "portable serial shard membership must be deterministic"
  pass "portable serial shards are a deterministic disjoint cover of the serial lane"
}

test_portable_serial_shard_lane_refusals() {
  local tmp count rc other
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-shard-lane.XXXXXX")
  count=$("$RUNNER" --list-lanes | grep -c '^portable-serial-[0-9]*of[0-9]*$')
  other=$((count + 1))

  # A lane built for a different shard count must refuse rather than run a
  # partial suite: this is what keeps a CI matrix from silently dropping tests.
  set +e
  "$RUNNER" --list --lane "portable-serial-1of${other}" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "mismatched shard count must refuse (exit 2), got $rc"
  [ ! -s "$tmp/out" ] || fail "mismatched shard count must not list tests"
  grep -Fq "configured for $count" "$tmp/err" \
    || fail "mismatch refusal must name the configured count: $(cat "$tmp/err")"

  set +e
  "$RUNNER" --list --lane "portable-serial-$((count + 1))of${count}" >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "out-of-range shard index must refuse (exit 2), got $rc"
  grep -Fq "outside 1..$count" "$tmp/err2" \
    || fail "range refusal message missing: $(cat "$tmp/err2")"

  set +e
  "$RUNNER" --list --lane portable-serial-1 >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "shard lane without a count must refuse (exit 2), got $rc"
  rm -rf "$tmp"
  pass "portable serial shard lanes refuse mismatched, out-of-range, and countless names"
}

test_jobs_requires_proven_isolated() {
  local tmp rc shard_lane
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs.XXXXXX")
  set +e
  "$RUNNER" --jobs 2 --lane portable-serial >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with portable-serial must refuse (exit 2), got $rc"
  grep -Fq 'not in the proven-isolated set' "$tmp/err" \
    || fail "--jobs refusal message missing: $(cat "$tmp/err")"
  set +e
  "$RUNNER" --jobs 2 tests/fm-watcher-lock.test.sh >"$tmp/out2" 2>"$tmp/err2"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs on watcher-lock must refuse, got $rc"
  # Sharding across runners never relaxes the serial rule inside one shard.
  shard_lane=$("$RUNNER" --list-lanes | grep -m1 '^portable-serial-[0-9]*of[0-9]*$')
  set +e
  "$RUNNER" --jobs 2 --lane "$shard_lane" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "--jobs with a portable serial shard must refuse, got $rc"
  grep -Fq 'not in the proven-isolated set' "$tmp/err3" \
    || fail "shard --jobs refusal message missing: $(cat "$tmp/err3")"
  rm -rf "$tmp"
  pass "--jobs refuses non-proven / stateful selections"
}

test_jobs_parallel_scheduler_and_failure_propagation() {
  local tmp repo runner evidence fake_bin a b c d rc begin_n end_n
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-jobs-sched.XXXXXX")
  repo="$tmp/repo"
  runner="$repo/bin/fm-test-run.sh"
  evidence="$tmp/evidence"
  fake_bin="$tmp/fake-bin"
  a=tests/fm-brief.test.sh
  b=tests/fm-composer-lib.test.sh
  c=tests/fm-lint.test.sh
  d=tests/fm-supervision-instructions.test.sh
  mkdir -p "$repo/bin" "$repo/tests" "$evidence" "$fake_bin"
  cp "$RUNNER" "$runner"
  cp "$ROOT/tests/environment-helpers.sh" "$repo/tests/environment-helpers.sh"
  cat >"$fake_bin/stat" <<'SH'
#!/usr/bin/env bash
if [ "$1" = "-c" ] && [ "$2" = "%a" ]; then
  printf '700\n'
  exit 0
fi
if [ "$1" = "-f" ] && [ "$2" = "%Lp" ]; then
  printf '  File: "%s"\n    ID: fake Namelen: 255 Type: ext2/ext3\n700\n' "$3"
  exit 0
fi
exit 1
SH
  # The slow fixture blocks on the replacement fixture's own signal rather than
  # a wall-clock sleep, so a loaded machine cannot let it finish first and turn
  # a correct scheduler into a failure. The bounded deadline is only there so a
  # scheduler that really does wait for the oldest worker still reports instead
  # of hanging.
  cat >"$repo/$a" <<'SH'
#!/usr/bin/env bash
if [ -n "${SCHED_WAIT_FOR_REPLACEMENT:-}" ]; then
  waited=0
  while [ ! -e "$SCHED_EVIDENCE/replacement-started" ] && [ "$waited" -lt 600 ]; do
    sleep 0.05
    waited=$((waited + 1))
  done
fi
touch "$SCHED_EVIDENCE/slow-done"
echo "ok - slow fixture"
SH
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "ok - fast fixture"
SH
  cat >"$repo/$c" <<'SH'
#!/usr/bin/env bash
# Read the evidence before releasing the slow fixture, so the release can never
# race ahead of the check it is being used to make.
if [ -e "$SCHED_EVIDENCE/slow-done" ]; then
  touch "$SCHED_EVIDENCE/replacement-started"
  echo "not ok - scheduler waited for oldest worker"
  exit 1
fi
touch "$SCHED_EVIDENCE/replacement-started"
echo "ok - replacement fixture started before slow fixture finished"
SH
  chmod +x "$runner" "$repo/$a" "$repo/$b" "$repo/$c" "$fake_bin/stat"
  set +e
  PATH="$fake_bin:$PATH" SCHED_EVIDENCE="$evidence" SCHED_WAIT_FOR_REPLACEMENT=1 \
    "$runner" --jobs 2 --json "$tmp/timing.json" \
    "$a" "$b" "$c" >"$tmp/out" 2>"$tmp/err"
  rc=$?
  set -e
  [ "$rc" -eq 0 ] || { cat "$tmp/out" "$tmp/err"; rm -rf "$tmp"; fail "jobs=2 must refill the first completed slot"; }
  begin_n=$(grep -c '^FM_TEST_BEGIN ' "$tmp/out" || true)
  end_n=$(grep -c '^FM_TEST_END ' "$tmp/out" || true)
  [ "$begin_n" -eq 3 ] || fail "expected 3 BEGIN markers, got $begin_n"
  [ "$end_n" -eq 3 ] || fail "expected 3 END markers, got $end_n"
  grep -q 'FM_TEST_SUMMARY total=3 failed=0' "$tmp/out" \
    || fail "summary missing for jobs run: $(grep FM_TEST_SUMMARY "$tmp/out")"
  python3 -c '
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc["summary"]["total"]==3
assert doc["summary"]["failed"]==0
assert "jobs=2" in doc["selection"]
' "$tmp/timing.json" || { rm -rf "$tmp"; fail "jobs JSON artifact wrong"; }

  # Non-proven path is refused before any worker starts (no race masking).
  cat >"$tmp/fail.test.sh" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate fail"
exit 1
SH
  chmod +x "$tmp/fail.test.sh"
  set +e
  "$runner" --jobs 2 "$a" "$tmp/fail.test.sh" >"$tmp/out3" 2>"$tmp/err3"
  rc=$?
  set -e
  [ "$rc" -eq 2 ] || fail "jobs with non-proven fail fixture must refuse before run, got $rc"

  # Parallel failure propagation stays inside the private runner fixture.
  cat >"$repo/$b" <<'SH'
#!/usr/bin/env bash
echo "not ok - deliberate proven-set fail"
exit 1
SH
  chmod +x "$repo/$b"
  set +e
  SCHED_EVIDENCE="$evidence" "$runner" --jobs 2 "$a" "$b" >"$tmp/out4" 2>"$tmp/err4"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "jobs aggregate must be non-zero when a proven worker fails"; }
  grep -q 'FM_TEST_SUMMARY total=2 failed=1' "$tmp/out4" \
    || { rm -rf "$tmp"; fail "jobs failure summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out4")"; }

  cat >"$repo/$d" <<'SH'
#!/usr/bin/env bash
echo "skip: herdr not found" >&2
exit 0
SH
  chmod +x "$repo/$d"
  set +e
  "$runner" --jobs 2 --fail-on-gate-skip 'herdr not found' "$d" >"$tmp/out5" 2>"$tmp/err5"
  rc=$?
  set -e
  [ "$rc" -ne 0 ] || { rm -rf "$tmp"; fail "parallel stderr gate skip must hard-fail"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=1' "$tmp/out5" \
    || { rm -rf "$tmp"; fail "parallel stderr hard-fail summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out5")"; }

  "$runner" --jobs 2 "$d" >"$tmp/out6" 2>"$tmp/err6" \
    || { rm -rf "$tmp"; fail "ordinary parallel stderr gate skip must remain successful"; }
  grep -Eq '^FM_TEST_END .+ exit=0 duration_ms=[0-9]+ gate_skip=true$' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr gate skip was not recorded"; }
  grep -q 'FM_TEST_SUMMARY total=1 failed=0 skipped_gate=1' "$tmp/out6" \
    || { rm -rf "$tmp"; fail "parallel stderr skip summary wrong: $(grep FM_TEST_SUMMARY "$tmp/out6")"; }

  rm -rf "$tmp"
  pass "jobs scheduler runs proven scripts; failure propagates; non-proven refused"
}

test_aggregate_json() {
  local tmp a b
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/fm-test-run-aggjson.XXXXXX")
  cat >"$tmp/a.json" <<'JSON'
{
  "run_id": "a",
  "selection": "lane=portable-parallel-1",
  "started_at": "2026-07-22T00:00:00Z",
  "finished_at": "2026-07-22T00:01:00Z",
  "summary": {"total": 1, "failed": 0, "skipped_gate": 0, "duration_ms": 1000},
  "scripts": [{"path": "tests/a.test.sh", "family": "pure-contract-unit", "duration_ms": 1000, "exit": 0, "gate_skip": false}]
}
JSON
  cat >"$tmp/b.json" <<'JSON'
{
  "run_id": "b",
  "selection": "lane=portable-serial",
  "started_at": "2026-07-22T00:00:00Z",
  "finished_at": "2026-07-22T00:02:00Z",
  "summary": {"total": 2, "failed": 1, "skipped_gate": 0, "duration_ms": 2000},
  "scripts": [
    {"path": "tests/b.test.sh", "family": "afk", "duration_ms": 1500, "exit": 1, "gate_skip": false},
    {"path": "tests/c.test.sh", "family": "afk", "duration_ms": 500, "exit": 0, "gate_skip": false}
  ]
}
JSON
  out=$("$RUNNER" --aggregate-json "$tmp/out.json" "$tmp/a.json" "$tmp/b.json")
  assert_contains "$out" "FM_TEST_AGGREGATE lanes=2 total=3 failed=1" "aggregate summary line"
  python3 -c '
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc["kind"]=="aggregate"
assert doc["summary"]["lanes"]==2
assert doc["summary"]["total"]==3
assert doc["summary"]["failed"]==1
assert doc["summary"]["critical_path_duration_ms"]==2000
assert len(doc["scripts"])==3
' "$tmp/out.json" || { rm -rf "$tmp"; fail "aggregate JSON shape wrong"; }
  rm -rf "$tmp"
  pass "aggregate-json merges lane timing artifacts"
}

test_live_environment_isolation
test_standalone_environment_setup
test_standalone_pr_cleanup
test_tmpdir_boundary
test_list_all_exact_suite_coverage
test_family_selection
test_single_script_selection
test_changed_file_selection_is_conservative
test_changed_dependency_selection_and_unmapped_failure
test_empty_selection_emits_summary
test_timing_markers_and_json
test_aggregate_exit_behavior
test_gate_skip_accounting
test_fail_on_gate_skip_token
test_exclude_family
test_runner_offline_neutralizer_floors
test_ci_workflow_offline_guards
test_portable_shard_union_and_coverage_guard
test_portable_serial_shards_partition_the_serial_lane
test_portable_serial_shard_lane_refusals
test_jobs_requires_proven_isolated
test_jobs_parallel_scheduler_and_failure_propagation
test_aggregate_json

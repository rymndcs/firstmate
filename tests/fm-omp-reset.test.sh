#!/usr/bin/env bash
# Registered omp reset transitions exercised through the extension API.
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
LAB=$(fm_test_tmproot fm-omp-reset)
LAB=$(cd "$LAB" && pwd -P)
FM_TEST_CLEANUP_DIRS+=("$LAB")
trap fm_test_cleanup EXIT
mkdir -p "$LAB/.omp/extensions" "$LAB/bin" "$LAB/state" "$LAB/data" "$LAB/config"
printf '# Backlog\n\n## In flight\n\n## Queued\n\n## Done\n' > "$LAB/data/backlog.md"
printf '4800\n' > "$LAB/config/startup-memory-budget"
cp "$ROOT/bin/fm-startup-memory-budget.sh" "$LAB/bin/fm-startup-memory-budget.real.sh"
cp "$ROOT/bin/fm-startup-memory-budget-lib.sh" "$LAB/bin/"
cp "${FM_RESET_EXTENSION:-$ROOT/.omp/extensions/fm-primary-omp.ts}" "$LAB/.omp/extensions/fm-primary-omp.ts"
cp "$ROOT/bin/fm-operational-input.sh" "$LAB/bin/fm-operational-input.real.sh"
for file in fm-omp-watch-transition.sh fm-watch-arm.sh fm-wake-drain.sh fm-wake-lib.sh fm-state-path.pl fm-classify-lib.sh; do
  cp "$ROOT/bin/$file" "$LAB/bin/"
done
cat > "$LAB/bin/fm-operational-input.sh" <<'SH'
#!/usr/bin/env bash
if [ "$1" = encode ] && [ -f "$FM_HOME/state/encoding-failures" ]; then
  count=0
  [ ! -f "$FM_HOME/state/encoding-count" ] || count=$(cat "$FM_HOME/state/encoding-count")
  count=$((count + 1))
  printf '%s\n' "$count" > "$FM_HOME/state/encoding-count"
  case ",$(cat "$FM_HOME/state/encoding-failures")," in
    *",$count,"*) echo 'injected encoding failure' >&2; exit 1 ;;
  esac
fi
exec "$FM_HOME/bin/fm-operational-input.real.sh" "$@"
SH
export FM_RESET_SOURCE_ROOT="$ROOT"
cat > "$LAB/bin/fm-omp-reset-submit.sh" <<'SH'
#!/usr/bin/env bash
[ ! -f "$FM_HOME/state/refuse" ] || exit 1
if [ "$1" = recover-check ]; then
  printf 'checked\n' >> "$FM_HOME/state/recovery-checks"
  [ ! -f "$FM_HOME/state/recovery-refused" ]
  exit $?
fi
if [ "$1" = check ]; then
  [ ! -e "$FM_HOME/state/.afk" ] && [ ! -e "$FM_HOME/state/.afk-daemon-terminal" ] && exit 0
  echo 'away mode is active' >&2
  exit 1
fi
if [ -f "$FM_HOME/state/submit-pauses" ]; then
  touch "$FM_HOME/state/submit-started"
  read -r _ < "$FM_HOME/state/submit-resume"
  [ -f "$FM_HOME/state/submit-succeeds" ]
  exit $?
fi
printf '%s\n' "$2" >> "$FM_HOME/state/submissions"
[ ! -f "$FM_HOME/state/submit-fails" ]
SH
cat > "$LAB/bin/fm-startup-memory-budget.sh" <<'SH'
#!/usr/bin/env bash
if [ -f "$FM_HOME/state/budget-takeover" ]; then
  case "$(cat "$FM_HOME/state/budget-takeover")" in
    flag) touch "$FM_HOME/state/.afk" ;;
    owner) printf 'none\t-\tomp\n' > "$FM_HOME/state/.afk-daemon-terminal" ;;
  esac
fi
if [ -f "$FM_HOME/state/budget-fails" ]; then echo budget_status=within-budget; exit 2; fi
if [ -f "$FM_HOME/state/over-budget" ]; then
  printf 'effective_budget_tokens=4800\ntotal_estimated_tokens=4801\nbudget_status=over-budget\n'
  exit
fi
if [ -f "$FM_HOME/state/report-missing-budget" ]; then
  printf 'total_estimated_tokens=0\nbudget_status=within-budget\n'
  exit
fi
if [ -f "$FM_HOME/state/report-missing-total" ]; then
  printf 'effective_budget_tokens=4800\nbudget_status=within-budget\n'
  exit
fi
exec "$FM_HOME/bin/fm-startup-memory-budget.real.sh" "$@"
SH
cat > "$LAB/bin/fm-fleet-snapshot.sh" <<'SH'
#!/usr/bin/env bash
exec "$FM_RESET_SOURCE_ROOT/bin/fm-fleet-snapshot.sh" "$@"
SH
printf '#!/usr/bin/env bash\nprintf "heartbeat: fixture\\n"\n' > "$LAB/bin/fm-watch.sh"
for file in fm-jira.sh fm-guard.sh fm-pr-auto-register.sh fm-turnend-guard.sh fm-sessionstart-nudge.sh fm-cd-pretool-check.sh fm-arm-pretool-check.sh; do
  printf '#!/usr/bin/env bash\nexit 0\n' > "$LAB/bin/$file"
done
cat > "$LAB/bin/fm-arm-pretool-check.sh" <<'SH'
#!/usr/bin/env bash
case "$*" in *' | head -1'*) exit 2 ;; esac
exec "$FM_RESET_SOURCE_ROOT/bin/fm-arm-pretool-check.sh" "$@"
SH
mkfifo "$LAB/state/submit-resume"
mkdir -p "$LAB/.agents/skills/stow"
cp "$ROOT/.agents/skills/stow/SKILL.md" "$LAB/.agents/skills/stow/"
chmod +x "$LAB"/bin/*.sh
if [ -z "${FM_RESET_REGRESSION:-}" ] || [[ "$FM_RESET_REGRESSION" = ownership-* ]]; then
  for kind in matching stale foreign; do
    [ -z "${FM_RESET_REGRESSION:-}" ] || [ "$FM_RESET_REGRESSION" = "ownership-$kind" ] || continue
    ownership="$LAB/ownership-$kind"
    mkdir -p "$ownership/.omp/extensions" "$ownership/state"
    cp "${FM_RESET_EXTENSION:-$ROOT/.omp/extensions/fm-primary-omp.ts}" "$ownership/.omp/extensions/fm-primary-omp.ts"
    cp "$ROOT/AGENTS.md" "$ownership/"
    ln -s "$ROOT/bin" "$ownership/bin"
    ln -s "$ROOT/.agents" "$ownership/.agents"
    git init -q "$ownership"
    FM_HOME="$ownership" FM_ROOT_OVERRIDE="$ownership" FM_STATE_OVERRIDE="$ownership/state" \
      bash -c 'exec -a omp node --experimental-strip-types "$1" "$2"' _ \
      "$ROOT/tests/fixtures/omp-reset/ownership.mjs" "$kind"
  done
  [ -z "${FM_RESET_REGRESSION:-}" ] || exit 0
fi
if [ -n "${FM_RESET_REGRESSION:-}" ]; then
  FM_HOME="$LAB" FM_STATE_OVERRIDE="$LAB/state" node --experimental-strip-types "$ROOT/tests/fixtures/omp-reset/regressions.mjs" "$FM_RESET_REGRESSION"
  exit
fi
if [ "${FM_RESET_SKIP_REPORTER:-0}" != 1 ]; then
  node "$ROOT/tests/fixtures/omp-reset/live-reporter.mjs" "$ROOT" "$LAB/reporter"
fi
if [ -n "${FM_RESET_REPORTER_CASE:-}" ]; then exit; fi
node "$ROOT/tests/fixtures/omp-reset/model-flow-regressions.mjs" "$ROOT" "$LAB/model-flow"
for kind in valid attached running delivered session call missing pending ended failed completed error; do
  FM_HOME="$LAB" FM_STATE_OVERRIDE="$LAB/state" node --experimental-strip-types "$ROOT/tests/fixtures/omp-reset/regressions.mjs" "arm-result-$kind"
done
for kind in sub away queued draft padded-draft foreign-job delivery; do
  FM_HOME="$LAB" FM_STATE_OVERRIDE="$LAB/state" node --experimental-strip-types "$ROOT/tests/fixtures/omp-reset/regressions.mjs" "refusal-$kind"
done
for scenario in blank-editor two-running-arms two-running-arms-unconfirmed named-arm unnamed-arm context-missing-ctx context-missing-method context-foreign-main context-async-completion context-lock-binding context-overlapping context-rearm-fresh context-zero context-below context-boundary context-above context-high context-unavailable context-unknown context-nan questions-missing questions-false questions-string questions-valid receipt-missing receipt-after receipt-before receipt-before-invalid receipt-budget receipt-action-captain receipt-action-shared receipt-action-learnings receipt-action-invalid receipt-mismatch receipt-budget-mismatch receipt-over-budget receipt-report-missing-total receipt-report-missing-budget receipt-valid startup-refused startup-encoding startup-enqueue startup-recovery-encoding startup-recovery-enqueue recovery-encoding recovery-enqueue retired-recovery normal-seed unquoted-arm away-flag-prepare away-flag-ready away-flag-ready-budget away-flag-command-budget away-flag-scheduled away-flag-input away-flag-command away-flag-in-flight away-flag-in-flight-clean away-owner-prepare away-owner-ready away-owner-ready-budget away-owner-command-budget away-owner-scheduled away-owner-input away-owner-command away-owner-in-flight away-owner-in-flight-clean arm-gate draft-race in-flight cancelled-switch thrown-switch partial-switch running-watcher veto-draft veto-busy veto-queued veto-forged veto-foreign-job; do
  FM_HOME="$LAB" FM_STATE_OVERRIDE="$LAB/state" node --experimental-strip-types "$ROOT/tests/fixtures/omp-reset/regressions.mjs" "$scenario"
done
FM_HOME="$LAB" FM_STATE_OVERRIDE="$LAB/state" node --experimental-strip-types "$ROOT/tests/fixtures/omp-reset/transitions.mjs"

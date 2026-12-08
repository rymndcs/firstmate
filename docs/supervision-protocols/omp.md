Mode: omp async-job supervision.

When this session owns supervision, including omp away mode selected by `/afk`:
1. Drain first with `bin/fm-wake-drain.sh`.
2. Source `__FM_X_MODE_ENV__` first when X mode is active.
3. Follow [stow/reset](../../.agents/skills/stow/SKILL.md#omp-watching-only-reset) for the next transition, including plain re-arm at 40% or lower or unavailable context usage; when it directs arming, use the tracked job below alone:

   `bash` with `async: true`, `timeout: 0`, and no `name` on:
   `[ -f __FM_X_MODE_ENV_SH__ ] && . __FM_X_MODE_ENV_SH__; exec bin/fm-watch-arm.sh`

4. The call returns a job id.
   Read `proc://<job-id>` or `state/.omp-watch-arm-result` once for the status; neither consumes completion.
   Reset needs the saved arm result: this session's async call, started or attached.
5. Trust only that one-line status.
   `watcher: started ...` or `watcher: attached ...` means a live cycle exists.
   On attach, the job follows verified identity-matched successors instead of exiting when the first cycle ends.
6. Failure or missing cycle only: `watcher: FAILED ...` means supervision is down; fix and re-arm.
7. After a successful start or attach status, end the turn.
   The async job remains the live wait until it returns an actionable wake or failure.
8. Waiting is silent: never poll the job, call `wait` on it, or kill it.
9. Never use shell `&` for firstmate supervision.
10. Never bundle the arm onto another command.
    The extension enforces the [watcher-arm policy](../arm-pretool-check.md), including refusal of named services.

omp delivers a finished async job as a new turn, even when the session is idle.
When the arm job's completion arrives:
1. Run `bin/fm-wake-drain.sh` first.
2. Read the reason line from the delivered job output.
3. Handle `signal`, `stale`, `check`, or `heartbeat` using the harness-neutral contract in `AGENTS.md`.
4. Ordinary wake: if work remains in flight, X mode still needs polling, or omp away mode remains active, follow [stow/reset](../../.agents/skills/stow/SKILL.md#omp-watching-only-reset).
5. Do not invent a wake from an attach-status line alone.
   Drain the queue and act only on real wake records or a real watcher reason line.
   Re-arm attaches to an existing healthy cycle when one is already present and follows its verified successor chain.
   See [`watcher-continuity.md`](../watcher-continuity.md) for the arm-layer successor and clean-close failure contract.

After the captain interrupts a turn, omp folds a later job completion into context instead of starting a turn, so drain on the next turn, after acting on any direct captain order.
`/new` and quitting omp cancel every job this session owns; re-arm after either.

The project extension `.omp/extensions/fm-primary-omp.ts` runs `bin/fm-turnend-guard.sh` on omp's `session_stop` event as a backstop, not the normal wake path.
omp defers that event while any async job is still running, so a healthy armed watcher never triggers it.
The extension checks captain requests on every `agent_end` instead, so an unclassified captain message starts a follow-up turn even while the watcher runs.
[`turnend-guard.md`](../turnend-guard.md) owns the guard contract.
After any forced continuation, arm the watcher with the async protocol above.

omp discovers that extension only from the launch directory, so start the primary from the repo root and never with `--no-extensions`.
Interactive TUI primary sessions are the supported supervision host; do not run the primary firstmate as one-shot `omp -p`.

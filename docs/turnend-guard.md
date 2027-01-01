# Primary turn-end supervision guard

This is the authoritative current contract for the "no turn ends blind" primary backstop referenced from AGENTS.md section 8.
The predicate lives in `bin/fm-turnend-guard.sh`.
Primary scope lives in `bin/fm-primary-scope-lib.sh`, shared with the native session-start nudge in [`sessionstart-nudge.md`](sessionstart-nudge.md).
Harness hook files adapt each enabled primary harness integration's turn-end mechanism to that shared predicate.

Related PreToolUse guards deny unsafe commands before execution rather than detecting a blind turn end afterward.
Their separate owners are [`arm-pretool-check.md`](arm-pretool-check.md), [`cd-guard.md`](cd-guard.md), [`subagent-guard.md`](subagent-guard.md), [`ask-user-guard.md`](ask-user-guard.md), and [`rules-read-guard.md`](rules-read-guard.md).
Do not infer this guard's scope, loop safety, or compatibility tradeoffs for those guards.

## Current invariant

`bin/fm-guard.sh` is a pull-based warning that runs only when another supervision command invokes it.
The turn-end guard closes the remaining gap at the primary's own turn boundary.
When the shared supervision predicate below requires a watcher and no identity-matched watcher has a fresh beacon, the harness integration must either block the turn end or force one bounded supervision follow-up that uses the recovery instruction from the emitted session-start protocol.
Both guards require the same live lock, process identity, home/path binding, and fresh-beacon predicate.
The guard remains a backstop; [`watcher-continuity.md`](watcher-continuity.md) owns normal continuity.

## Reply check

After the primary-scope check, the guard passes the reply in the hook payload to `bin/fm-ticket-owner-check.sh`, whose contract is in [ticket-owner-guard.md](ticket-owner-guard.md).
It comes before every other check because the next stop carries only the newer reply.
A payload without reply text, a missing `jq` and `--turn-failed` skip it.

## Captain request check

After the reply check, the guard runs `bin/fm-request.sh guard`, whose header owns the request rule.
When that check permits continuation, it requires inbox coverage through `bin/fm-decision-inbox.sh guard` before every loop guard, hold and supervision check; [rules-read-guard.md](rules-read-guard.md#pending-questions-and-approval-waits) owns that contract and reply-context listing.
It refuses the turn end while a captain message is unclassified or was answered without the open requests in context, on every attempt rather than once per turn, except after a turn the provider failed.
A reply, request or inbox refusal never uses up the turn's supervision refusal.
A captain hold does not waive it, because classifying a message starts no work.
An unusable request ledger emits a `CAPTAIN REQUEST TRACKING IS OFF` warning and permits the inbox check to run.
omp skips `session_stop` while any async job runs, including a healthy watcher, so its extension also runs the check on every `agent_end` and starts a follow-up turn on refusal.
When `session_stop` did run, `agent_end` follows it for the same loop, so the extension repeats only the request check there, unless the guard refused, failed, was killed, was told to skip the inbox or was abandoned before that loop ended.
A worker question that lands after that check has read the worker, such as one asked two seconds before a five-second check finishes, does not refuse this turn end.
The next prompt or turn end reads the records again and finds it.
The check never continues a turn the captain interrupts or the provider fails; its messages stay unclassified and the next working turn is refused.
After a failed turn the omp extension passes `--turn-failed`, which skips the reply, inbox and request checks, so the supervision check still refuses once.
Capture and request enforcement run only in the main primary checkout, excluding secondmate homes and child task worktrees; inbox and supervision checks use the broader primary scope below.
Messages are recorded on omp and Claude primaries only; Codex, OpenCode, Pi and Grok primaries record none, though a pending message or missing receipt left by another session still refuses their stop within each host's own continuation limits.
Answers typed into omp's question dialogs are recorded; answers typed into Claude's question dialogs are not.
omp records each model-bound slash message separately when typed; the adapter's `ompOnlyCommand` list excludes commands omp handles itself, and shell-command input beginning `!` is excluded too.
Claude Code overrides a Stop hook after 8 consecutive refusals and shows hook context over 10,000 characters as a preview with a file path.
`tests/fm-request.test.sh` covers the check, capture, receipts and the omp adapter.

## Shared predicate

A secondmate home runs its own primary Firstmate session, so a genuine `.fm-secondmate-home` marker includes it whether the home is a linked worktree or plain clone.
The marker must be a regular non-symlink file whose whitespace-stripped first line is a non-empty identifier containing only letters, digits, dots, underscores, and dashes.
An unmarked checkout or invalid marker falls through to the git-dir check.
That check keeps crewmate and scout linked worktrees inert because their git dir differs from their git common dir.
It also requires `AGENTS.md`, `bin/`, and the effective state directory.

For an in-scope primary, the guard counts in-flight work from `state/*.meta`.
Registered `state/procevent/*.source` records also require supervision even though they have no task metadata.
The default cross-harness mode exits silently with no supervision need.
An open captain request also requires supervision, so its stale check keeps running with no worker.
Every mode treats `state/x-watch.check.sh` as supervision need, so X-mode relay polling remains guarded without an in-flight task.
Otherwise it calls `fm_watcher_healthy <state-dir> <watch-path> [grace-seconds] [home]` from `bin/fm-wake-lib.sh`, the same identity-matched lock and fresh-beacon check used by `bin/fm-watch-arm.sh`.
`bin/fm-guard.sh` uses that same check rather than treating the status helper's fresh-beacon field as sufficient.
A stale beacon blocks even when a watcher pid is live.
A fresh leftover beacon blocks when the lock is missing, dead, or identity-mismatched.

`FM_STATE_OVERRIDE` wins over `FM_HOME/state`, and `FM_HOME` wins over repository-root `state/`.
`FM_GUARD_GRACE` controls beacon freshness and defaults to 300 seconds.
After the request and inbox checks permit continuation, the supervision check allows the stop when `jq` is missing or hook stdin is empty because it cannot safely read loop-guard fields.

## Harness integrations

- Claude registers two `Stop` hooks in `.claude/settings.json`, both anchored through `CLAUDE_PROJECT_DIR`: `bin/fm-turnend-guard.sh --claude`, and `bin/fm-claude-stop-autoarm.sh` with `asyncRewake: true` and `timeout: 28800`.
- Codex registers a `Stop` hook in `.codex/hooks.json`, anchors the executable to the hook process working directory, verifies a Firstmate-shaped hook-bearing root, and passes the original payload to the shared guard.
- OpenCode listens for `session.idle` in `.opencode/plugins/fm-primary-turnend-guard.js`; after any pending [ticket-owner reply retry](ticket-owner-guard.md#replies), it lets the watcher coordinator act before the supervision guard and calls `client.session.promptAsync` once when that guard returns 2.
- Pi listens for `agent_settled` in `.pi/extensions/fm-primary-turnend-guard.ts`, runs once per logical agent run, and calls `pi.sendUserMessage(..., { deliverAs: "followUp" })` once when the guard returns 2.
- Grok registers a `Stop` hook in `.grok/hooks/fm-primary-turnend-guard.json` and delegates capability selection to `bin/fm-turnend-guard-grok.sh`.
  The tracked Claude Stop entries are inert when `GROK_AGENT` is present, so Grok's Claude-compatible settings loading cannot create a second continuation path.
- omp listens for `session_stop` in `.omp/extensions/fm-primary-omp.ts`, which fires only for the main session, runs the guard with `--omp` and `stop_hook_active`, and returns `{decision: "block", reason}` when the guard returns 2.
  omp runs no `.claude/settings.json` command hooks, so the Claude Stop entries are inert under omp, and omp re-fires with `stop_hook_active=true` after a block so the one-block supervision loop guard applies.

Grok and Kimi crew turn-end wakes are authorized per task rather than per checkout: one shared Firstmate-owned hook script reads a per-task authorization file from that harness's `fm-turn-end.d` directory, so no worktree hook file and no trust grant is needed.
`bin/fm-spawn.sh` writes that authorization file and records its name as the task's token under `state/<id>.grok-turnend-token` or `state/<id>.kimi-turnend-token`, and `bin/fm-teardown.sh` reads the token to delete the authorization file and then removes the token itself.
Those two scripts own the exact authorization and cleanup mechanics.

Claude and Codex can block a Stop directly with exit status 2 and stderr.
Both payloads carry `stop_hook_active`.
In the default Codex mode, a true value lets the second supervision stop finish after one forced continuation; the refusal accounting above preserves that continuation after a reply, inbox or request block.

An active [captain hold](supervision-protocols/claude.md#captain-hold) intentionally bypasses watcher recovery for Claude and omp (`--omp`), after the request and inbox checks above.
Claude runs the guard with `--claude`, which ignores `stop_hook_active` and cooperates with the Stop-owned auto-arm.
Claude Code sets `stop_hook_active=true` on every stop after any stop-hook continuation, including `asyncRewake` rewakes, which re-opened the 2026-07-21 blind window under the default one-shot behavior.
The Claude mode waits up to `FM_CLAUDE_AUTOARM_SYNC_WAIT_MS` (default 800 milliseconds) and allows the stop when the watcher is healthy, `state/.claude-autoarm.lock` has a live `autoarm` role owner whose eventual failure must exit 2, or `state/.claude-autoarm-epoch` contains a fresh actionable rewake owned by this event epoch.
Fresh `failed` and `failed-suppressed` outcomes enter or advance the failure progression instead of acting as unconditional recovery proof.
The auto-arm itself rechecks the healthy watcher predicate and retries a bounded number of times before reporting a genuine failure.
The first fresh exhausted-failure epoch preserves its handoff without consuming a blocked-stop count, while later fresh failed epochs advance the same monotonic progression instead of resetting it.
When none of those proofs appears, it re-blocks up to `FM_CLAUDE_TURNEND_BLOCK_BUDGET` times (default 3, below Claude's 8-block override).
In Claude mode, positive watcher recovery clears the block budget, failure notice, and attended alarm together under the existing budget lock before either hook reports ordinary recovery.
The one loud attended fail-open is available only when the auto-arm has recorded an exhausted failure, its one notice is already consumed, the block budget is exhausted, and a final check finds neither a healthy watcher nor an automatic continuation.
Each epoch identity is accounted at most once under the budget lock.
Whenever both coordination locks are needed, positive auto-arm recovery and the terminal check acquire the auto-arm owner lock before the budget lock.
The terminal check exclusively claims the once-only alarm under the existing owner and budget locks before writing its warning.
The Stop auto-arm then suppresses further exit-2 continuations until positive watcher recovery, so the final fail-open remains reachable.
A captain hold suppresses automatic turns, but an eligible terminal supervision-failure warning still uses this same once-only path.
A held Stop reads the existing block budget without advancing it and never emits a warning for an unverified failure or a budget that has not already been exhausted.
The alarm remains claimed even if stdout rejects the warning, preserving the original once-only ownership and allow semantics without exit cleanup removing a later episode's alarm.
The alarm cannot repeat during that failure episode; a later unhealthy stop blocks again unless a captain hold allows it.
A positively verified healthy watcher clears the failure notice, alarm, and block budget for a future independent episode.
A Claude failure notice describes the automatic mechanism as broken and does not direct a routine manual background arm.

OpenCode, Pi, and pi-signed expose passive callbacks for this purpose.
Their adapters fail open at the hook boundary to protect the user session but schedule one bounded follow-up when the predicate blocks.
The generated prompts use the canonical `turn-end-guard` kind after the U+2063 `FIRSTMATE_OP: ` prefix, so Ahoy does not treat them as captain messages.
Each passive adapter owns a loop latch.
Pi keeps the latch across internal tool turns and clears it only when the generated follow-up settles or delivery fails.
OpenCode's forced follow-up is supported for persistent TUI sessions and remains fail-open in headless `opencode run`.

Grok makes exactly one typed capability decision from each running Stop payload.
A boolean `stopHookActive` selects native blocking, including both false on the initial stop and true on the bounded continuation.
The camel-case field has precedence when both spellings appear; when it is absent, a boolean `stop_hook_active` selects the same native path for compatibility.
The native path returns the shared guard's status and stderr to the same Grok process and never starts `grok --resume`.
When both capability spellings are absent, the adapter preserves one pre-native `grok --resume` fallback guarded by `GROK_TURNEND_GUARD_ACTIVE` and intentionally omits `--permission-mode`.
Malformed JSON, a selected field with a non-boolean type, missing `jq`, missing hook prerequisites, or an already-active legacy guard allows the stop without starting either continuation path.
Grok's project hook requires the checkout to be trusted with `/hooks-trust` or launch-time `--trust`; genuine pre-native builds can run the same tracked hook from an isolated global hook directory.

If a passive adapter cannot invoke its SDK, or the Grok legacy fallback cannot find `grok` or a session id, the next pull-based `fm-guard.sh` call reports the problem.
That warning uses `bin/fm-supervision-instructions.sh --repair-line`, so it always points to the active harness protocol rather than embedding another repair command.

## Compatibility limits

- Child crewmate and scout worktrees are outside scope.
- A valid secondmate home is in scope; an idle secondmate endpoint with no X-mode relay poll remains healthy because it has no supervision need.
- The direct-blocking and bounded passive-follow-up split is limited to the primary integrations listed above.
- OpenCode headless mode and untrusted Grok project hooks remain fail-open at the host boundary.
- Kimi Code CLI 0.29.1 exposes only global `[[hooks]]` configuration in `~/.kimi-code/config.toml`, including a `Stop` event with snake_case payload fields `hook_event_name`, `session_id`, `cwd`, and `stop_hook_active`.
- Kimi has no project-level hook configuration and remains outside the primary guard integrations above.
- Captain-approved Kimi crew wake support uses `bin/fm-kimi-turnend-hook.sh` to edit only one marker-delimited Firstmate region in that global config and install a silent always-zero hook.
- The hook remains inert unless the payload `cwd` contains a per-task token pointer that resolves through Firstmate's private registry to one `state/<id>.turn-ended` marker.
- Installation refuses before writing unless `python3` with `tomllib` and `jq` are available.
- If `jq` is removed after installation, the hook remains silent and exits 0, turn-end wakes stop, and Kimi crews fall back to idle detection.
- Unreadable hook input remains fail-open.
- No harness adapter uses a shell ampersand to manufacture supervision.

## Regression coverage

`tests/fm-turnend-guard.test.sh` covers the predicate, main and secondmate primary scope, child-worktree exclusion, `FM_HOME` and `FM_STATE_OVERRIDE` precedence, inbox-refusal supervision recovery and its ordinary retry bound, the live-lock and fresh-beacon guard predicate, the cooperative `--claude` claim wait, monotonic failed-epoch progression, bounded attended fail-open, post-alarm continuation suppression, positive recovery reset, Pi logical-run latching, missing-`jq` behavior, all six primary registrations, the omp extension adapter, Grok native and legacy selection, typed field precedence, malformed input, and exactly-one-path safety.
`tests/fm-guard-stale-banner.test.sh` covers the matching pull-guard predicate, including the fresh-leftover-beacon negative control.
`tests/fm-kimi-harness.test.sh` covers the separate Kimi crew hook's format preservation, idempotence, refusal cases, token guard, spawn registration, and teardown cleanup.
`tests/fm-supervision-instructions.test.sh` covers recovery-line ownership and pi-signed's identity-preserving reuse of Pi's protocol.
`FM_PI_LIVE_E2E=1 tests/fm-pi-primary-live-e2e.test.sh` is the opt-in isolated Pi path.
[`verification/supervision.md`](verification/supervision.md#turn-end-guard) records the active cross-harness empirical evidence, including the 2026-07-24 Claude `asyncRewake` revalidation.

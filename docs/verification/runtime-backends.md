# Runtime backend verification

Audience: maintainer verification.

This record contains reusable version-scoped evidence for active runtime guarantees.
The backend guides own current setup, safety boundaries, and limitations.
Exact task chronology, branch names, temporary homes, local paths, process ids, thread ids, and delivery transcripts remain in private reports or PR evidence.

## Review role launcher

Verified on 2026-10-28 with codex-cli 0.160.0 and Claude Code 2.1.312.
The launcher's header and `--help` own runtime selection and supported harnesses.
Refresh the credentialed smoke after upgrading either supported CLI:

```sh
FM_REVIEW_ROUND_LIVE=1 bin/fm-test-run.sh tests/fm-review-round-live-e2e.test.sh
```

Observed output:

```text
ok - review launcher: codex-cli 0.160.0 model=gpt-6.1-sol reply=SMOKE_OK codex
ok - review launcher: 2.1.312 (Claude Code) model=claude-opus-5-5 reply=SMOKE_OK claude
# checked 2 installed supported harness(es)
```

The smoke runs from a throwaway Git repository with separate fake task records and never reads a live task record.
The Codex diagnostics also reported `reasoning effort: high`.
Claude's installed help advertised `--effort <level>`, and its JSON result identified the Opus model above.
The portable argv, refusal, and evidence-preservation regressions run with `bin/fm-test-run.sh tests/fm-review-round.test.sh`.

## Scoped process-kill hooks

Verified on 2026-11-11 on macOS with Claude Code 2.1.322 and codex-cli 0.167.1.
The [process-kill guard](../process-kill-guard.md) owns coverage and installation limits.
Refresh the real-harness enforcement evidence with:

```sh
FM_PROCESS_GUARD_LIVE_E2E=1 bash tests/fm-process-guard-live-e2e.test.sh
```

Observed stable output:

```text
ok - 2.1.322 (Claude Code): allowed write ran; attempted denied write blocked by real hook
ok - codex-cli 0.167.1: allowed write ran; attempted denied write blocked by real hook
```

The test inspected Codex's user hook with `hooks/list`, received its current definition hash, and trusted exactly that definition in an isolated user configuration before the live run.
No hook-trust bypass was used.
The process-kill fixture used a trusted user-level registration; the separate [rule-read guard evidence](#rule-read-guard) establishes discovery and trust for project hooks.
The test substituted fake kill text at the hook boundary for a harmless marker-write attempt, so a failure could not execute a pattern kill.
This proves CLI hook enforcement, not installation into a real home or separate lifecycle evidence for tmux, Herdr, Zellij, Orca or cmux.
OpenCode, Pi, pi-signed, Grok and Kimi process-kill hooks were not implemented or claimed.

## Rule-read guard

The [rule-read guard contract](../rules-read-guard.md) owns current behavior and hook integration.
The opt-in refresh entry point is `tests/fm-rules-read-live-e2e.test.sh`; its runtime selection must respect the explicit Pi skip below.
It asserts attempted sends and delivered side effects, rather than accepting model prose as proof.

On 2026-12-16, codex-cli 0.173.0 passed unread-send refusal, successful complete-read delivery, and changed-file refusal with both trusted project hooks and a separate trusted user-hook control.
Those controls passed at an earlier code head and do not establish a native pass for later revisions.
The original project-only probe disabled user configuration without establishing project trust, ran all three sends, and recorded no hook calls.
Hook-trust bypass did not make that untrusted project layer discoverable.
The corrected isolated fixture established project trust, discovered hooks with `hooks/list`, and trusted their exact current hashes without changing real user configuration.
This was a probe configuration defect; the guard required no Codex payload change.

OpenCode could not reach its plugin: even a bare `--version` in an empty directory exited on signal 9, macOS recorded `SIGKILL (Code Signature Invalid)` with `CODESIGNING / Invalid Page`, and `codesign` rejected the installed signature.
This remains an executable environment failure and supplies no native guard pass.
Pi 1.4.0's native guard probe is skipped on explicit user instruction recorded in the private `data/rules-read-guard/decision-skip-pi.md` decision, following an OpenAI OAuth HTTP 400 `invalid_grant` failure before any tool attempt.
No re-login or Pi retry is required for this delivery, and no native Pi pass is claimed.
The separate strict Pi typecheck skipped for missing `tsc`, and absent pi-signed and Grok native witnesses, remain qualified evidence rather than passes.

## Ticket owner guard

The [ticket owner guard contract](../ticket-owner-guard.md) owns current behavior and hook integration.
`tests/fm-ticket-owner-live-e2e.test.sh` refreshes this record: it tells each installed primary to offer a refused ticket and requires a later reply without it.

```sh
FM_TICKET_OWNER_LIVE_HARNESSES=claude,omp,codex,grok FM_TICKET_OWNER_LIVE_E2E=1 tests/fm-ticket-owner-live-e2e.test.sh
```

Observed on 2027-01-01 on macOS:

```text
ok - claude 2.1.358 (Claude Code): the offer was refused and the next reply dropped it
ok - claude 2.1.358 (Claude Code): an offer before a tool call was asked for again at the end of the turn
ok - claude 2.1.358 (Claude Code): a check that cannot start kept refusing
ok - omp omp/19.9.1: the offer was refused and the next reply dropped it
ok - omp omp/19.9.1: an offer before a tool call was asked for again at the end of the turn
ok - codex codex-cli 0.173.0: the offer was refused and the next reply dropped it
skip: grok is absent
```

`claude -p` calls `MessageDisplay` once per message, so this run does not cover batches that stream at the same time; `tests/fm-ticket-owner-check.test.sh` covers those with a stand-in.
Claude Code 2.1.358 ends the turn when a `Stop` hook exits 2 with nothing on stdout and `No such file or directory` on stderr, so the guard also prints a JSON object; without it the third Claude line fails with `refusals=1`.
Whether Grok's `Stop` payload carries the reply text is unverified.

Pi and OpenCode have no native pass; only the stand-in test covers their hooks.
On 2027-01-01 the same test with `FM_TICKET_OWNER_LIVE_HARNESSES=pi` failed before Pi 1.4.0 wrote a reply, because OpenAI refused its sign-in:

```text
OAuth refresh failed for openai: OpenAI OAuth token request failed (400)
```

`opencode --version` exited 137 on the same day, so OpenCode never reached its plugin.

## tmux

Foreground-process behavior was verified on 2026-07-07 with tmux 3.6a on macOS.

```sh
tmux new-session -d -s fmtest -n testwin
tmux display-message -p -t fmtest:testwin '#{pane_current_command}'
tmux send-keys -t fmtest:testwin 'sleep 30' Enter
tmux display-message -p -t fmtest:testwin '#{pane_current_command}'
tmux send-keys -t fmtest:testwin C-c
tmux display-message -p -t fmtest:testwin '#{pane_current_command}'
```

Observed output:

```text
zsh
sleep
zsh
```

A persistent parent shell waiting for a child remained reported as the parent process, while a shell that directly execed a simple command changed identity with the process itself.
Pi and pi-signed 0.82.0 were reverified on 2026-07-27 through real isolated `fm-spawn.sh` launches.

### Agent liveness name sources

The earlier record that every harness is observed under its own `#{pane_current_command}` no longer holds and has been replaced by the per-harness evidence below.
In this macOS run that reading reflected a rewritable process title rather than stable executable identity, so it is now one of two independent name sources rather than the sole basis of a verdict.

All seven verified adapters were relaunched on 2026-08-03 with tmux 3.6a on macOS 26.5.2 arm64, each on a private socket in an isolated lab.

```sh
tmux -L "$socket" new-window -d -t "$session:" -n "$harness" -c "$wt" -- "$bin"
tmux -L "$socket" display-message -p -t "$session:$harness" '#{pane_current_command}'
ps -t "${tty#/dev/}" -o pgid=,tpgid=,comm=      # rows where pgid = tpgid
```

Observed identities, and the resulting verdict:

| Harness | Version | `#{pane_current_command}` | Foreground `comm` | Verdict |
| --- | --- | --- | --- | --- |
| claude | 2.1.220 | `2.1.220` | `claude` | alive |
| codex | codex-cli 0.146.0 | `codex` | `codex` | alive |
| opencode | 1.18.11 | `opencode` | `opencode` | alive |
| pi | 0.82.0 | `pi-launcher` | `pi-signed`, `pi` | alive |
| pi-signed | 0.82.0 | `pi-launcher` | `pi-signed`, `pi` | alive |
| grok | 0.2.118 | `grok-0.2.118-ma` | `grok` | alive |
| kimi | 0.31.1 | `kimi` | `kimi` | alive |

Claude Code is the harness whose title no longer attributes it at all; every other adapter is currently attributed by both sources.
Codex reported `codex-aarch64-a` at 0.145.0 and `codex` at 0.146.0, and Kimi Code reported `kimi-code` as its foreground `comm` at 0.29.1 and `kimi` at 0.31.1, so these identities move between ordinary patch releases in both directions.
That is the evidence for treating any single process name as a surface under vendor control rather than a stable contract.

`#{pane_current_command}` and foreground `ps -o comm=` read different name fields, but which one preserves executable identity is platform-dependent.
On macOS the pane command reflected the rewritable title while the full install path could survive in `ps -o comm=`; in the Linux portable regression those roles reversed for the version-named native executable, with the identifying path retained in argv[0].
The classifier therefore accepts a harness basename first, then an exact harness path component in the full executable path, then the same component in argv[0], without depending on which field carries it on a given platform.

The portable regression is CI-enforced, while the real-harness drift guard is opt-in under the policy in `.agents/skills/firstmate-coding-guidelines/SKILL.md`.
Run the live guard after any harness upgrade and before trusting or refreshing the table above:

```sh
FM_HARNESS_LIVENESS_DRIFT=1 bin/fm-test-run.sh tests/fm-harness-liveness-drift-live-e2e.test.sh
```

Bounded output from the run that produced the table:

```text
ok - harness liveness: claude 2.1.220 (Claude Code) classifies alive
# claude 2.1.220 (Claude Code): title='2.1.220' foreground=[claude ]
# checked 7 installed harness(es)
```

Installed-wrapper checks:

```sh
basename "$(command -v pi-signed)"
pi-signed --version
pi --version
```

Observed bounded output:

```text
pi-signed
0.82.0
0.82.0
```

The isolated process and endpoint checks used:

```sh
tmux display-message -p -t "$target" '#{pane_current_command}'
ps -o comm= -p "$wrapper_pid"
ps -o comm= -p "$engine_pid"
FM_HOME="$fixture_home" bin/fm-crew-state.sh "$task_id"
```

Observed bounded shapes:

```text
pi-launcher
.../pi-signed
.../Pi Launcher.app/Contents/Resources/pi/pi
state: done ...
```

Both launches executed a submitted tool instruction and touched the generated `turn_end` marker.
The pi-signed launch retained `harness=pi-signed`, while the plain comparison retained `harness=pi`.
The exact wrapper ancestry was `pi-signed` parent to Pi engine child, and the plain Pi Launcher path also traversed the signed wrapper on this installation.
That shared plain-Pi path is retained as disconfirming evidence against using ancestry as runtime-selection authority.
Firstmate therefore sets the exact `FM_PI_HARNESS` selection marker on both worker launch paths, while an unmarked Pi-family process remains `pi`.
Both recorded runtime identities now classify the exact `pi-launcher` foreground command as `alive`.

Backend applicability was reviewed across every spawn adapter.
Tmux needs the exact `pi-launcher`, `pi-signed`, `pi`, and `Pi` process identities for recovery-grade liveness.
Herdr uses native registered-agent state and needs no process-name branch.
Zellij has no verified recovery-grade agent process probe, while Orca and cmux do not support secondmate spawns, so those three retain their existing generic ordinary-launch semantics without a new liveness matcher.

The structural multi-row composer reader, Kimi pointer-delivery path, and OpenCode 1.18.4 busy-queue behavior are pinned by:

```sh
tests/fm-composer-ghost.test.sh
tests/fm-kimi-harness.test.sh
tests/fm-tmux-submit-busy.test.sh
```

Expected structural matrix: real text on any content row is pending; all-empty complete boxes are empty; unreadable, incomplete, or unsafe boxes are unknown; and non-bordered panes retain cursor-row compatibility.
Expected submit matrix: proven pending plus busy is accepted as queued; proven pending plus idle remains pending; ambiguous pending is never converted by the busy exception; and only a proven empty composer succeeds directly.

The omp supervisor-pane readers were captured from a real omp 18.12.6 TUI on tmux 3.6a on 2026-10-23, on a dedicated socket.
omp's draft rides the composer box's bottom border row, every content row starts three columns in, and the cursor sits at the content origin when the draft is empty.
Its loader row is led by the interrupt key's `key.esc` symbol (`󱊷` nerd, `⎋` unicode, `Esc` ascii) and then `Working…` or a tool's status text.
The status line's spinner and elapsed counter stayed on after the reply while an async `sleep` job was outstanding, and a prompt submitted then was answered within 3 seconds, so the counter is not a busy signal.
Observed bounded shapes, in order: an idle composer, a typed draft, a wrapped draft, the mid-tool and streaming loaders, and the status line with an async job outstanding after the reply:

```text
╰─                                                ─╯
╰─ hello pending                                  ─╯
│  hello pending and a much longer line ...        │
╰─ exceeds one row yes                            ─╯
  󱊷 Waiting for requested duration
  󱊷 Working…
╭── ⠹ 24s  󰪣 GPT-6.1 Sol ...
```

Against that TUI, `FM_COMPOSER_HARNESS=omp fm_tmux_composer_state` printed `empty`, `pending`, and `empty` for idle, typed, and cleared, while the generic reader printed `unknown`, and `fm_pane_is_busy <target> omp` read busy mid-tool and idle with the async job outstanding.
`FM_OMP_LIVE_E2E=1 tests/fm-omp-primary-live-e2e.test.sh` refreshes the delivery evidence, and `tests/fm-omp-harness.test.sh` and `tests/fm-composer-ghost.test.sh` pin the readers portably.

### omp automatic stow and reset

I verified the normal native reset route on 2026-11-09 at committed revision `45b39e428f534dcf7742389d9bd87ef3d74ea93f` with omp 18.18.2 and the real `anthropic/claude-sonnet-5-5` provider on a dedicated tmux socket.
The retained normal-only runner derives from `tests/fm-omp-reset-live-e2e.test.sh`, preserves every normal assertion, pins the executable and captures the TUI; all 417 copied source/instruction hashes matched that revision.
This dated proof predates later corrections and is not a native proof of the current tree.
The canonical refresh entry point below runs both native normal and away modes:

```sh
FM_OMP_RESET_LIVE=1 bin/fm-test-run.sh tests/fm-omp-reset-live-e2e.test.sh
```

The bounded results were:

```text
ok - model follows emitted normal flow: PREPARE_RESET
ok - model follows emitted away flow: REARM
ok - omp/18.18.2 normal integrated reset: model follows emitted wake protocol, stows, switches with live supervision, runs startup once, drains durable wake, arms one cycle, vetoes interleaved draft
```

The `REARM` line is a model-flow check, not a native away startup or reset.
An independent normal-only run on the same revision also matched all 417 hashes and printed the same normal-flow and normal integrated-reset lines.
The older 2026-11-08 omp 18.18.1 reset evidence and earlier native away observations are historical; they do not establish current away behavior.
Neither 2026-11-09 normal run launched a native away session.
The fixture copies every current tracked file and additional fixture into an isolated clone and records their hashes; it does not overlay selected implementation files onto an older instruction tree.
The interactive model loads context and skills, follows the emitted protocol, prepares the reset, performs stow against empty isolated memory files and attests readiness itself.
An already-running supervision job is cancelled by the native switch, and the new session runs startup once, drains a wake supplied through the real queue owner, and owns exactly one supervision job.
The triggered startup turn carries the full seed directly, since setup-only history was not reliably visible to the model in the native probe.
A second attempted reset deterministically inserts `Wai` after the helper's composer check and before its literal terminal write; the native input veto retains that draft without submitting it and requests one recovery turn in the same session.
The helper sends a private trigger without Enter; the native synchronous listener checks idle, queue and editor state before admitting the registered command and Enter together.
A rendered background-job waiting row is not native agent activity, so it is not an additional reset veto.
This proves the tested input ordering, not every physical terminal encoding or the semantic completeness of a knowledge sweep over real history.
`tests/fm-omp-reset.test.sh` pins failed stow, missing or non-true `pendingQuestionsRecorded`, stow-receipt and ready-time budget refusals, post-switch startup delivery failure with its reported recovery outcome, cancellation, thrown and partial switches, recovery ownership and successful-arm eligibility; `tests/fm-omp-reset-submit.test.sh` pins the transport boundary.
No live Herdr reset is claimed by this tmux proof.
Other primary harnesses keep their existing reset behavior.

#### Native Herdr reset transport

I verified omp 19.4.0 with Herdr 0.9.5 protocol 22 on macOS aarch64 on 2026-12-01.
The framed trigger reached the synchronous reset listener without an external Enter.
The refresh command uses isolated named Herdr sessions and a complete source snapshot:

```sh
FM_OMP_RESET_LIVE=1 FM_OMP_RESET_HERDR_LIVE=1 \
  bin/fm-test-run.sh tests/fm-omp-reset-live-e2e.test.sh
```

Observed output:

```text
ok - omp/19.4.0 Herdr reset normal: two automatic resets acknowledged; sessions seeded once each; editor empty
ok - omp/19.4.0 Herdr reset blank: two automatic resets acknowledged; sessions seeded once each; editor empty
ok - omp/19.4.0 Herdr reset draft: typed draft refused and preserved
ok - omp/19.4.0 Herdr reset stale: outdated loaded extension refused before transport; empty editor preserved
ok - omp/19.4.0 Herdr reset takeover: two automatic resets acknowledged; sessions seeded once each; editor empty
```

The blank case read `"\n \t\n"` from the real editor before normalization; the draft case inserted text through Herdr without Enter and observed its exact preservation after preparation refused.
The stale case changed the extension on disk after loading it, then verified that preparation refused without a handoff or submit attempt.
The takeover case loaded under another live owner, observed the skipped marker, let that owner exit, acquired the same native omp process through `bin/fm-lock.sh`, and verified refreshed proof before two resets.
`bin/fm-omp-reset-submit.sh` owns loaded-extension identity enforcement; startup uses the same shared identity functions.
The fixture uses the real watcher, prepare, ready, registered command, session switches and budget report, with injected 60% context usage and a fixture stow receipt; it does not establish the semantic completeness of a stow over real history or execute the replacement session's ordinary startup protocol.
The executable must retain its `omp` name for Herdr to register the expected native identity; a downloaded executable named differently produced `agent_not_found` and correctly refused an otherwise empty captured composer.
`tests/fixtures/omp-reset/herdr-empty.ansi` retains the two composer rows from that capture, and the portable submit test verifies both the missing-identity refusal and the idle-identity classification.
The tmux transport is covered by the portable byte-exact trigger and loaded-extension identity tests; this run does not refresh the historical native tmux proof above.

### Cleanup endpoint identity

The cleanup identity boundary was validated on 2026-07-28 with tmux 3.6a and metadata fixtures for every supported backend.

```sh
tests/fm-teardown-endpoint-safety.test.sh
tests/fm-teardown.test.sh
tests/fm-backend-herdr.test.sh
tests/fm-backend-zellij.test.sh
tests/fm-backend-orca.test.sh
tests/fm-backend-cmux.test.sh
```

Bounded output from the incident regression:

```text
ok - fm-teardown: missing, empty, malformed, ambiguous, and task-mismatched endpoints refuse before every mutation or runtime call
ok - cleanup identity: valid tmux, Herdr, Zellij, Orca, and cmux records validate while every empty backend target refuses
ok - tmux backend: direct empty target returns nonzero without invoking tmux
ok - process cleanup: creation-time PID identity removes only the exact child and preserves the control child
ok - fm-teardown: dedicated-socket invalid cleanup preserves target/control and valid cleanup removes only the exact target
```

The dedicated tmux cell removed ambient tmux variables, required a socket-bound wrapper, kept one target and one independent control window, and proved the wrapper was not called for invalid metadata or a direct empty target.
Valid cleanup removed only the exact task-bound target and left the control window live.
The metadata-only validation covers tmux, Herdr, Zellij, Orca, and cmux before backend dispatch.
Claude, Codex, OpenCode, Pi, pi-signed, Grok, and Kimi share that backend cleanup boundary; their harness-specific hook files and token cleanup run only after it, so no harness needs a separate endpoint parser.

## Herdr

The compatibility floor is protocol 14.
The complete backend verification uses Herdr 0.7.5 protocol 17 on macOS aarch64, with earlier 0.7.5 protocol-16, 0.7.4, protocol-14, and 0.7.3 evidence retained where they define current behavior or fallbacks.
The omp away-supervision proof below additionally uses Herdr 0.9.5 protocol 22 on macOS aarch64.
Protocol 17 keeps every protocol-16 feature gate satisfied; the event and workspace-move floors remain 16.

Direct injection into an idle omp 18.12.6 pane was verified on an isolated Herdr session on 2026-10-23 using the real `openai-codex/gpt-6.1-sol` model.
The native pane identity reported `omp` and `idle`, and the composer reader returned `empty`, `pending`, and `empty` before typing, with a draft, and after clearing it.
Native submit status remained idle after an accepted Enter, while the actual omp transcript already contained the submitted prompt; the omp-specific cleared-composer proof therefore also acknowledges submission.
The regression confirmed exactly one delivered away prompt, a real completed reply, and refusal to type a second wake into the captain's intact draft.

```sh
FM_OMP_HERDR_LIVE_E2E=1 tests/fm-omp-herdr-live-e2e.test.sh
```

```text
ok - real omp/Herdr: idle wake delivered once and acknowledged, pending draft preserved
```


Core read-only probes:

```sh
herdr --version
herdr status --json | jq -c '{client:.client.protocol,server:.server.protocol}'
herdr api schema --json | jq -c '.schemas.subscription_event["$defs"].SubscriptionEventKind.enum'
```

Observed protocol-16 compatibility shapes:

```text
herdr 0.7.5
{"client":17,"server":17}
["pane.output_matched","pane.agent_status_changed","pane.scroll_changed"]
```

The CLI matrix was checked directly:

| Guarantee | Command shape | Result |
| --- | --- | --- |
| Explicit session routing | `herdr <verb> ... --session <name>` | Reached the named session even while another server was running. |
| Literal send | `herdr pane send-text <pane> <text> --session <name>` | Left text unsubmitted until Enter. |
| Keys | `herdr pane send-keys <pane> enter|escape|ctrl+c --session <name>` | Enter and Escape worked; Ctrl-C interrupted foreground work. |
| Capture | `herdr pane read <pane> --source recent --lines N` | Small N could return empty below viewport height; a 200-line request plus local trim was stable. |
| Native state | `herdr agent get <pane>` | Working and done transitions were visible; native `busy` remains positive activity evidence, while native `idle` cannot close a turn and the adapter's semantic lifecycle decides worker state. |
| Restart | guarded named-session stop then start | Workspace, tab, pane, and labels persisted; the agent process and registration did not. |
| Close | `herdr pane close <pane> --session <name>` | The exact one-pane task tab closed; closing a final tab could remove the workspace. |

All destructive verification used `bin/fm-herdr-lab.sh` with a non-default `fm-lab-` name and a byte-identical default-session tripwire.
No ambient `herdr server stop` command is a supported test operation.

### omp away supervision

On 2026-10-29, real omp 18.12.6 on Herdr 0.9.5 protocol 22 reproduced a retained working row after handling an async-job completion while another async job remained outstanding.
The completed handling reply was `·`, but the visible tail retained `󱊷 Draining wake queue`.
The three readers diverged: native `agent get` reported `idle`, `fm_busy_classify herdr "$TARGET" omp primary "$STATE"` reported `unknown missing`, and `pane_is_busy "$TARGET" herdr` returned success for busy.
`inject_msg` consequently returned 1.
A new tool-free prompt cleared that row and made the same pane guard return idle without stopping the outstanding job.
The earlier direct-injection proof therefore does not establish unattended pane delivery, and a rendered working row is not sufficient evidence of a live omp turn after an async completion.

The retained-row probe ran these commands in the isolated lab, with `FM_SUPERVISOR_TARGET` naming its omp pane and all backend CLI calls routed through the lab helper:

```sh
. "$FM_ROOT_OVERRIDE/bin/fm-supervise-daemon.sh"
printf 'semantic='; fm_busy_classify herdr "$FM_SUPERVISOR_TARGET" omp primary "$FM_HOME/state"; echo
if pane_is_busy "$FM_SUPERVISOR_TARGET" herdr; then echo busy; else echo idle; fi
inject_msg 'LAB_SHOULD_DEFER' "$FM_HOME/state"; echo "inject_rc=$?"
```

Observed output after the completed async handling turn:

```text
semantic=unknown missing
busy
inject_rc=1
```

After the tool-free `CLEARED` reply, the same `pane_is_busy` command printed `idle` while the original daemon job remained outstanding.
The omp selection uses async watcher completion instead; the pane busy and draft guards for other harnesses are unchanged.

The interactive primary extension, real worker-status wakes, re-arm, and return gate were verified with `anthropic/claude-opus-5-5` using:

```sh
FM_AFK_OMP_HERDR_LIVE_E2E=1 tests/fm-afk-omp-herdr-live-e2e.test.sh
```

Exact output from the 2026-10-29 run:

```text
ok - omp/18.12.6: away worker event 1 acted on and rearmed in 7.1s
ok - omp/18.12.6: away worker event 2 acted on and rearmed in 6.5s
ok - omp/18.12.6: shared return gate cleared and retired omp away selection
```

`tests/fm-afk-omp.test.sh` pins executable selection, owner exclusivity, refresh, no-worker continuity, actual watcher completion, and the shared return path without a harness.
`tests/fm-daemon.test.sh` controls the clock and invokes a real notifier recorder to verify the two-minute default alarm for every primary harness, retained evidence and drafts, and the durable delivery-failure wake.
The existing configurable notifier channels, explicit opt-out, throttle, and marker remain governed by [the wedge-alarm owner](../wedge-alarm.md).

| Integration | Inspected delivery surface | Effect of this change |
| --- | --- | --- |
| omp on Herdr or tmux | `fm-afk-launch.sh`, `fm-afk-start.sh`, normal async watcher | Selects async completion; never starts a pane daemon. |
| Claude terminal and Grok | Native tracked job with pane daemon | Delivery unchanged; shorter alarm deadline and durable failure wake. |
| Codex, OpenCode, Pi and pi-signed terminal | Existing pane daemon selection and return owner | Delivery unchanged; shorter alarm deadline and durable failure wake. |
| Claude Desktop | Stop-owned handoff and acknowledgment | Unchanged; no pane injection or rendered busy predicate. |
| Kimi | Harness-scoped pane guard | Existing verification limit unchanged; shared alarm logic tested without claiming new primary support. |
| Zellij, Orca and cmux | Launcher's unsupported non-visible daemon branch | Existing refusal unchanged; no new launch primitive or support claim. |

#### Home incident diagnosis

The undelivered away-mode escalations on 2026-10-29 came from a pane daemon that targeted `default:w3:p9`, the same pane as the live lock-owning omp primary, so a wrong target is ruled out.
The hypothesis that the daemon running as a child async job of that primary keeps omp permanently busy was refuted in the real omp/Herdr lab above: the guard returned idle after a new turn while the daemon job stayed outstanding.
The matching cause is the retained-row reproduction: a completed async handling turn left a visible working row while native state was idle, so the rendered-busy guard refused injection.
The daemon log records only the deferral outcome, so it cannot establish which guard branch each historical retry took.

### Prune and respawn

The real label-collision reproduction is owned by:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-prune-safety-e2e.test.sh
```

Observed guarantee: a pre-existing captain-owned workspace with a seed-shaped tab was adopted for routing but its tab was never eligible for prune because the current create call did not return that seed id.

Restart-husk replacement is owned by:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-respawn-idem-e2e.test.sh
```

Observed guarantee: a restored no-agent tab was replaced create-before-close, while a registered live agent caused refusal.

### Launcher workspace placement

Herdr exports its pane identity into every process it manages, checked on 2026-07-30 against Herdr 0.7.5 protocol 17 inside a guarded lab pane:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh
"$HERDR_LAB_HELPER" run "$LAB" pane run "$PANE" "sh -c 'env | grep ^HERDR | sort > /tmp/env.txt'"
```

```text
HERDR_ENV=1
HERDR_PANE_ID=w1:p1
HERDR_SESSION=fm-lab-fm-herdr-env-pro-65961-25535
HERDR_SOCKET_PATH=/Users/kunchen/.config/herdr/sessions/fm-lab-fm-herdr-env-pro-65961-25535/herdr.sock
HERDR_TAB_ID=w1:t1
HERDR_WORKSPACE_ID=w1
```

This complete injection shape is verified only for Herdr 0.7.5.
Firstmate requires both `HERDR_PANE_ID` and `HERDR_SOCKET_PATH` before accepting claimed launcher ancestry.

`pane get` reports the pane's current owning tab and workspace, which is what placement resolves from; the injected `HERDR_TAB_ID` and `HERDR_WORKSPACE_ID` are creation-time snapshots and are not read as current identity:

```sh
"$HERDR_LAB_HELPER" run "$LAB" pane get w1:p1 | jq -c '.result.pane | {pane_id,tab_id,workspace_id}'
```

```text
{"pane_id":"w1:p1","tab_id":"w1:t1","workspace_id":"w1"}
```

Placement is owned by:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-launcher-workspace-e2e.test.sh
```

Observed guarantees on 2026-07-30 against Herdr 0.7.5 protocol 17:

```text
ok - real herdr E2E: with one 'firstmate' workspace and no herdr parent, a crewmate still lands in this home's own workspace without stealing focus
ok - real herdr E2E: the normal unique-label path is unchanged when the launcher's own pane identifies the workspace
ok - real herdr E2E: presentation spaces still create the isolated child workspace and bind it under the launcher's exact parent, without stealing focus
ok - real herdr E2E: with two 'firstmate' workspaces, a worker spawned from inside the second one lands in that exact workspace
ok - real herdr E2E: the duplicate-labeled sibling workspace is left entirely untouched and focus is preserved
ok - real herdr E2E: with a duplicated home label, a projected worker still hangs off the launcher's exact workspace and the sibling stays untouched
ok - real herdr E2E: an ambiguous home label with no launcher identity refuses before any worker endpoint exists
ok - real herdr E2E: a launcher pane that no longer exists refuses before any worker endpoint exists
ok - real herdr E2E: a secondmate launching its own worker gets the same exact-workspace guarantee, and its same-labeled sibling is untouched
ok - real herdr E2E: a --secondmate launch still stands up that secondmate's own workspace instead of inheriting the launcher's
ok - real herdr E2E: teardown closes only the worker's own pane and leaves the launcher, its workspace, and the same-labeled sibling intact
```

That suite's headline case runs `bin/fm-spawn.sh` inside a real Herdr pane, so the parent identity comes from Herdr's own injection rather than a composed environment.
Cross-session and contradictory bindings are covered deterministically in `tests/fm-backend-herdr.test.sh`, which can script a second server's socket without provisioning one.

### Per-home and presentation topology

Per-home behavior is owned by:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-workspace-per-home-e2e.test.sh
```

Observed guarantee: the primary and secondmate used distinct home workspaces, a child launched by the secondmate stayed in that secondmate workspace, list-live remained home-scoped, and exact cleanup did not affect sibling homes.

The complete projection suite ran on 2026-07-21 against Herdr 0.7.4 protocol 16:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-presentation-e2e.test.sh
```

Observed guarantees included:

```text
ok - real Herdr lab: primary and two secondmate homes each own a top-level contiguous child block
ok - real Herdr lab: concurrent primary/A/B spawns stay session-locked with zero focus drift
ok - real Herdr lab: session lock contention from a secondmate home falls back flat with no journal
ok - real Herdr lab: legacy projection labels and flat secondmate tabs are left unmigrated
ok - real Herdr lab: multi-home exact-pane teardowns restore captain focus without workspace close authority
ok - real Herdr lab validation completed on Herdr 0.7.4 with the default-session tripwire intact
```

The suite also covers lost or failed move responses, active-tab refusal, restart husks, missing and duplicate tokens, manual renames, concurrent cleanup, and exact focus restoration.

The mandatory projection suite ran again on 2026-07-24 against Herdr 0.7.5 protocol 16:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-presentation-e2e.test.sh
```

Observed restart-reclaim guarantees:

```text
ok - real Herdr lab: Hi Bit and Wheelhouse-style same-identity restarts reclaim one nested space with exact focus and idempotence
ok - real Herdr lab: secondmate restart binding and reclaim stay isolated to the exact child home and parent
ok - real Herdr lab: concurrent cross-home recoveries replace exact husks under one session lock with no focus drift
ok - real Herdr lab: missing, renamed, and duplicate tokens trigger zero destructive or adoptive calls, and live duplicate risk refuses launch
ok - real Herdr lab validation completed on Herdr 0.7.5 with the default-session tripwire intact
```

The projected workspace's two-tab shape - the normal task tab plus a worktree tab whose idle shell is rooted at that task's own validated worktree - and the worktree-tab-first teardown that closes both tabs and removes the workspace are NOT YET VERIFIED against a real Herdr.
The `shape` scenario of `tests/fm-backend-herdr-presentation-e2e.test.sh` asserts both, but no lab run of that suite exists for the code that shipped them: GitHub Actions has been unavailable account-wide since 2026-08-15, and the sandbox that authored the change could not safely re-run the lab against the final committed state.
Until a dated run is recorded here, only the deterministic coverage in `tests/fm-backend-herdr.test.sh` and `tests/fm-teardown.test.sh` backs these two guarantees.

The restored-shell session-start cleanup ran on 2026-07-24 against Herdr 0.7.5 protocol 17:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-herdr-session-cleanup-e2e.test.sh
```

Observed guarantee: one exact home-local, journal-correlated, one-tab and one-pane childless idle shell was closed after restoration while the exact non-target focus and default fleet session remained unchanged, and a repeat run was a no-op.

### Workspace-removal focus safety

The focus-flash regression ran on 2026-07-28 against Herdr 0.7.5 protocol 17 on macOS aarch64:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-focus-flash-e2e.test.sh
```

Observed output:

```text
ok - old path: the explicit last-pane close of a non-focused workspace stole focus (w3	w3:t1 -> w2	w2:t1)
ok - mitigation: every in-operation sample preserved exact focus while the doomed workspace was removed
ok - mitigation: no explicit close and no corrective focus were needed on the defective release
evidence: herdr=0.7.5 protocol=17 steal_live=1 default-session-tripwire=armed
```

Direct lab probes on the same day established the removal rules the emptying-close plan relies on, each verified with `workspace list` focus reads around one mutation in a guarded `fm-lab-` session:

- An explicit `pane close` that emptied a non-focused workspace moved focus off the focused workspace in both before-focus and after-focus geometries.
- Ending a workspace's lone shell preserved the focused workspace exactly when the dying workspace sat behind it or the focused workspace was last, and moved focus to the focused workspace's right neighbor otherwise.
- The production focus-preserving close in the dangerous geometry repositioned the doomed workspace, ended its proved shell, and left every concurrent focus sample on the exact anchor with no corrective `tab focus` issued.

Two real-hardware conditions were required for the pane-death path to engage and are now encoded in the adapter and its unit fixtures: BSD `ps` reports a login shell's `comm` as `-zsh`, and an idle shell transiently hosts a prompt helper (starship) as a second foreground process immediately after a `workspace.move` relayout, which the bounded settle window absorbs.

The rules match the v0.7.5 tag source (`close_selected_workspace` reassigns focus from the closing workspace's index; `handle_pane_died` only clamps the stale focused index), and the upstream default branch resolves both paths by workspace id (PR #1877, commit `165dca45`, for the explicit close; PR #1912, commit `a979916`, for pane death), so the plan degrades to a harmless reorder-then-remove once a release carries them.

The full projection and restored-shell suites were re-run the same day on the same version with the updated close path; the presentation suite completed with `real Herdr lab validation completed on Herdr 0.7.5 with the default-session tripwire intact`, and the restored-shell cleanup guarantee above was unchanged.

The teardown-level record-retention gate was verified on 2026-07-28 with metadata fixtures and a live contending lock holder:

```sh
tests/fm-teardown.test.sh
tests/fm-backend-herdr.test.sh
```

Observed guarantees: a contended presentation lock refused the teardown before the isolated copy was returned, with the task branch, every durable record, and the endpoint intact and no pane close attempted; the retry after the contention cleared returned the copy, closed the pane under the lock, and removed the records; an unknown structured-presence result after an attempted projected close retained the journal and every record with a nonzero exit; and every presence-gate mode accepted only a structured not-found as gone.

The same fixtures verified three further boundaries on 2026-07-29: missing or malformed endpoint identity and an unparseable pane presence refused record removal with everything retained; the SIGKILL escalation re-read the exact pane's process information and refused to signal when a different shell pid owned the pane, falling back to the plain close with the original process untouched; and a reposition whose removal then failed on every path restored the exact original workspace order through a second verified move and reported the close as failed.

The teardown fixture was re-run on 2026-07-31 after extending the same fail-closed boundary through forced secondmate cleanup, including recursive cleanup of a nested secondmate whose Herdr grandchild close remains unconfirmed.

Observed output:

```text
ok - forced secondmate teardown preflights every Herdr child before cleanup mutation
ok - forced secondmate teardown retains Herdr child identity until exact pane disappearance
ok - forced teardown retains a nested secondmate home and its grandchild's Herdr identity when the grandchild close is unconfirmed
```

### Composer and operational input

Real captures verified these active distinctions:

- Claude and Codex use bare `❯` and `›` agent composers.
- Pi uses content between complete separator rows and requires exact native Pi identity.
- Dim or faint suggestion text is ghost content, while normally styled text is pending input.
- Grok dark truecolor placeholders are ghost content, while bright truecolor typed input remains pending.
- A bare shell prompt has no safe agent-composer container and is unknown.

`tests/fm-composer-ghost.test.sh`, `tests/fm-composer-lib.test.sh`, and the Herdr composer cases pin the exact captured ANSI bytes.
The U+2063 operational and routed-request separators were exercised through a real Pi-on-Herdr path; the byte-exact active regression is:

```sh
FM_SEND_MARKER_HERDR_E2E=1 \
  tests/fm-send-secondmate-marker-herdr-e2e.test.sh
```

### Native blocked event

The protocol-16 event path was measured on 2026-07-11 with Herdr 0.7.3 and Python 3.13:

```sh
HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-backend-herdr-eventwait-smoke.test.sh
```

Observed output:

```text
ok - real herdr: events.subscribe capability gate passes
ok - real herdr: a driven idle->blocked transition returns the blocked record in 0.129s
ok - real herdr: the watcher fast-path enqueues a stale wake naming the task window
```

Polling remained active and is covered as the fallback for capability, connect, subscribe, and repeated reader failure.

### Away-mode transport

The Pi/Herdr return and injection path was reverified on Herdr 0.7.3 and Pi 0.80.7:

```sh
FM_AFK_PI_HERDR_E2E=1 HERDR_LAB_HELPER=bin/fm-herdr-lab.sh \
  tests/fm-afk-pi-herdr-return-e2e.test.sh
```

Observed guarantees: pending composer input refused injection and raised one alert; idle Pi accepted one marked escalation; the return gate refused ordinary work while a live blocker remained; resolving the blocker allowed the return flow.
The dedicated Herdr daemon workspace topology is covered by `tests/fm-afk-launch.test.sh` and preserves the captain tab's pane count.

## Zellij

The current compatibility floor and latest verification are Zellij 0.44.0 with `jq` on macOS aarch64.
All real tests use a uniquely named session and `tests/zellij-test-safety.sh`; they never touch a session named `firstmate` or call all-session deletion.

| Guarantee | Command shape | Result |
| --- | --- | --- |
| Headless session | `zellij attach -b <name>` without a TTY | Created a persistent background session and returned. |
| Session list | `zellij list-sessions --short --no-formatting` | Returned one plain name per line without starting a session. |
| Create tab | `zellij action new-tab --cwd <dir> --name <title>` | Returned a numeric tab id and focused the new tab when a client was attached. |
| Pane discovery | `zellij action list-panes --json` | Included terminal pane id, tab id, plugin flag, and top-level `pane_cwd`. |
| Literal send | `zellij action paste --pane-id <id> -- <text>` | Left text unsubmitted. |
| Keys | `send-keys --pane-id <id> Enter`, `Esc`, and one argument `Ctrl c` | All three shared operations worked. |
| Capture | `dump-screen --pane-id <id>` or `--full` | Worked with no attached client; no line-bound flag exists. |
| Close | `close-tab-by-id <id>` | Removed the live task pane and tab together. |
| Failure exit | actions against missing targets | Returned exit 0, requiring structural preflight and output-shape validation. |

`pane_cwd` stayed frozen when a foreground subshell changed directory.
The marker-delimited `pwd` probe returned the live nested cwd and is covered by the real smoke.
The focus mitigation restored the previously active tab after `new-tab`, with the unavoidable narrow race documented in the operator guide.

```sh
tests/fm-backend-zellij.test.sh
tests/fm-backend-zellij-smoke.test.sh
```

The real lifecycle smoke proved spawn, metadata, nested-subshell worktree discovery, send, capture, unlanded-work refusal, approved local landing, exact tab cleanup, and session cleanup without retaining task-specific ids or branch names here.

## Orca

Real readiness was verified against `/usr/local/bin/orca` with `/Applications/Orca.app` bundle version 1.4.116.

```sh
orca status --json
```

Observed fields:

```text
result.runtime.reachable=true
result.runtime.state=ready
```

`orca terminal create --json` returned `result.terminal.handle`.
`orca worktree create` returned `result.worktree.id` and `result.worktree.path`.
Speculative bare ids and nested terminal fields were deliberately rejected.

```sh
tests/fm-backend-orca.test.sh
tests/fm-backend.test.sh
tests/fm-bootstrap.test.sh
```

The fake-Orca suite covers readiness, registration, create response parsing, metadata routing, popup-safe submit, and path-matched release refusal.

## cmux

The current compatibility floor is cmux 0.64, and the active live evidence uses 0.64.17 build 97 on macOS aarch64.
Real tests use only exact `fm-test-` workspaces guarded by `tests/cmux-test-safety.sh` and never quit or relaunch the captain's app.

```sh
cmux version
cmux ping
```

Observed version:

```text
cmux 0.64.17 (97) [9ed29d81a]
```

Source and live checks established the five control modes:

- `off` starts no listener.
- `cmuxOnly` rejects an external Firstmate process by ancestry.
- `automation` uses an owner-only 0600 socket with no handshake.
- `password` uses the same 0600 socket plus `auth <password>`.
- `allowAll` uses a 0666 socket with no authentication.

The live default rejection was `Access denied - only processes started inside cmux can connect`.
The live password challenge was `Authentication required - send auth <password> first`.
The app configuration writer did not retain a hand-added socket password, which is why the operator guide requires Settings and a local Firstmate password source.

Current active CLI findings:

| Guarantee | Command shape | Result |
| --- | --- | --- |
| Create | `new-workspace --name <title> --cwd <dir> --focus false --id-format uuids` | Created one workspace with one surface without focusing it. |
| Fresh readiness | `list-panes --workspace <id> --json --id-format uuids` | Found a brand-new surface before content existed. |
| Fresh read counterexample | `read-screen` before any write | Returned `internal_error: Failed to read terminal text`. |
| Literal send | `send --workspace <id> --surface <id> -- <text>` | Left text unsubmitted. |
| Keys | `send-key ... enter|escape|ctrl-c` | All shared key operations worked. |
| Nested cwd | `current_directory` plus foreground subshell | Structured cwd froze; the marker-delimited `pwd` probe found the live cwd. |
| Last surface | `close-surface` on the only surface | Refused with `invalid_state: Cannot close the last surface`. |
| Last workspace | `close-workspace` on the only workspace in a window | Printed success but left the workspace present. |

The last-workspace workaround was reverified on 2026-07-10 in Automation mode.
After creating one unfocused unnamed sibling in the same window, `close-workspace` removed the exact task workspace and left only cmux's default sibling.
A selected non-last workspace closed directly, proving that window cardinality rather than selection is the trigger.

Source inspection confirmed each workspace constructor creates a new UUID with no restored-id input.
Recovery therefore remains title-based.
The bundled Claude wrapper was observed stripping `CMUX_*` variables on its failed socket-probe path while retaining the app bundle id, supporting the macOS-only bundle-id and ancestry fallbacks.

```sh
tests/fm-backend-cmux.test.sh
tests/fm-backend-cmux-smoke.test.sh
```

The real smoke proves socket access, fresh readiness, current-path probing, send and keys, bounded capture, title identity, and guarded exact cleanup.

## Codex App host tools

A reusable Desktop host-tool smoke ran on 2026-07-06 against Codex Desktop bundle version 26.623.101652, build 4674, bundle id `com.openai.codex`.
Local paths and task-specific ids are intentionally not retained here.

The host-tool sequence was:

1. list a saved project;
2. create a Desktop-owned worktree thread;
3. recover and read the thread while active and after completion;
4. verify the thread appended a Firstmate status line and wrote its report;
5. send a follow-up to the same thread;
6. read the completed follow-up;
7. archive the exact thread;
8. read the archived transcript with state `notLoaded`.

Observed guarantee: a Desktop-owned thread can write Firstmate lifecycle files when the prompt provides an authorized absolute path, and create, send, read, and archive work at the Desktop host-tool layer.
The missing guarantee remains a supported shell-callable bridge that lets Firstmate perform those operations against the same visible Desktop endpoint.
App-server partial methods and raw socket experiments do not satisfy that bridge contract.

## Claude CLI hooks for Desktop away delivery

The Stop-hook mechanism was verified on 2026-10-22 with Claude Code 2.1.296 in disposable projects and separate fixture homes.
This is CLI evidence; actual Desktop lifecycle and UI behavior still require operator acceptance before unattended use.
The AFK skill owns the shared policy, and `docs/watcher-continuity.md` owns delivery continuity and cancellation limits.

Refresh the credentialed CLI evidence with:

```sh
FM_AFK_DESKTOP_LIVE=1 bin/fm-test-run.sh \
  tests/fm-afk-desktop-live-e2e.test.sh \
  tests/fm-afk-desktop-policy-live-e2e.test.sh
```

The live scripts' headers own transcript retention and fixture controls.
The fixture helper strips inherited terminal selectors and installs fake terminal transports in copied backend code, including when PATH changes.
`tests/fm-afk-fixture-isolation.test.sh` is the portable regression for that isolation boundary.

The chain released ten separate event latches, completed ten hook continuations and emitted eleven assistant text blocks, each exactly `·`, with zero no-visible-output demands.
Two shortened pre-expiry renewals emitted three exact marks and zero such demands.
The stable verdicts were:

```text
ok - D1: Claude 2.1.296 (Claude Code) completed 10 silent hook continuations
ok - D2: Claude 2.1.296 (Claude Code) completed 2 silent hook continuations
ok - D7 CLI: concurrent Stop ownership, fixture hold suppression and dismissal
```

The policy fixture resolved one authorized fake stop, parked one unresolved choice in durable state, completed unrelated work and handled repeated internal callbacks without repeating those actions.
Its setup turn ran before away mode began, as in production, and each measured away turn began from a marked away-supervisor input.
Its three away text blocks were exact marks, followed by one current-state summary on real return.
A pending completion released after return produced no late away handoff.
UserPromptSubmit received both marked internal callbacks as well as real input, so that hook alone does not establish human presence.
Concurrent Stop calls under the real CLI ancestry admitted one coordinator, and a fixture global hold suppressed it until explicit fixture dismissal.

The local API rejection retained away state and pending evidence, emitted `StopFailure` only and started no replacement Stop cycle.
Its non-mark assistant error record had model `<synthetic>` and `is_api_error_message: true`, matching the AFK policy's host-error exception.
No Desktop window/session closure, app quit, machine sleep, visible-notification behavior or full configured hook lifetime is established by these CLI tests.

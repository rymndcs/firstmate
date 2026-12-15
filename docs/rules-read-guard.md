# Current rule reads and decision inbox coverage

`bin/fm-rules-read-pretool-check.sh` blocks protected firstmate actions until their session has evidence of successful whole-file reads of the applicable current rules after the triggering event.
It complements the separate [ask-user authority guard](ask-user-guard.md), which still owns skill loading and finding authority.
The implementation reads rules to verify delivery; it does not interpret them or decide whether a question is justified.

## Read evidence

The receipt owner is `bin/fm-rules-read-guard.py`.
The transport is scoped through `bin/fm-primary-scope-lib.sh`, including marked secondmate homes and excluding child task worktrees.
Protected actions are worker sends, briefs and spawns, native question tools, and recognized shell-mediated decision-inbox or Lavish publication.
The invocation walker is shared with the ask-user command policy; inspecting a script is distinct from invoking it.
Script help remains available, but sending a worker the literal message `--help` is still a send.

Applicable files are the operational home's `data/captain.md`, `data/learnings.md`, and `CLAUDE.local.md`, every current `~/.claude/rules/always/*.md`, and the project rule paths in `13-project-rules.md`.
Worker selectors resolve through recorded metadata in the command's effective home, state and data directories; brief and spawn arguments identify their projects, including batch pairs.
Literal command-local routing assignments are carried through the shared wrapper parser; routing that cannot be attributed is refused with a direct-command remedy.
An unattributed question uses the active project set.
Each unknown non-firstmate project conservatively requires all mapped project files before a batch's rule sets are combined.
The files remain private and are never copied into the task repository.

A delivered prompt starts a fresh read generation.
Each read candidate also carries the worker-event signatures observed before execution.
The existing session record retains observed state directories, and event identities include their full path so equal task names in different homes remain distinct.
A protected action compares the receipts against its target tasks, or against the full observed set when it has no attributable target.
Progress from a different worker does not invalidate a targeted send.
A new generation discards pending reads, so a read finishing after a later prompt cannot satisfy that prompt.

A whole-file native read must omit every range argument.
A shell read must be an unredirected, unpiped `cat` program over complete files; truncation tools, searches, path mentions, writes and substitutions never earn receipts.
The pre-execution candidate binds file identity, modification metadata and a SHA-256 digest to the expected complete output.
The successful post-execution result must contain that output, and each file must still match its candidate signature.
Native line-number framing is removed before comparing the complete content.
A file changed after its read counts as unread even if its new contents are short enough to fit in a previous read's range.
The session record stores identities and digests, never rule text.

Session records are serialized with an advisory file lock and published atomically under `state/rules-read/`.
A protected call with missing session identity, missing required files, or unavailable read evidence is refused with the concrete remedy.
Reading and unrelated tools remain available.
A failed or truncated read cannot release the action.
`FM_RULES_ALWAYS_OVERRIDE` selects a synthetic global-rules directory for isolated harness tests; normal sessions use the home directory's canonical rules.

## Pending questions and approval waits

`bin/fm-decision-inbox.sh` is the shared read-only projection for reply context and inbox coverage.
Its executable header owns commands, paths and identity details.
It consumes the canonical fleet snapshot rather than maintaining a second work database.
The shared status fold parses retained history in the current shell, retaining whole-stream semantics without a parser subprocess for each line.
Open worker decisions preserve their keyed identity, and actionable durable holds preserve their originating task and decision key.
A completed ship with yolo off or absent and a recorded PR or a ready local branch is represented by the `merge-go` key until its backlog record is Done.
If the worker directory is gone and current state is unknown, a durable done event retains that approval wait.
Active work takes precedence over that event, and autonomous landing does not create an implicit human approval wait.
An explicit keyed question still requires inbox coverage in either posture.
This does not grant merge authority.

Coverage requires both an unanswered record in the decision inbox JSON and a rendered form with the same project, question, task and key in the inbox HTML.
The rendered form must also contain the current title, context and options.
Answered, mismatched, absent, unrendered or stale cards cannot discharge a current wait.
The projection does not create cards or answer them.

`bin/fm-turnend-guard.sh` runs the coverage check before its payload-dependent loop guard, captain hold or watcher checks.
Every working stop attempt is refused while a wait has no matching card.
Failed provider turns retain the existing no-retry behavior and leave the wait for the next working turn.
omp also performs the check at `agent_end`, because a live asynchronous watcher can suppress `session_stop`.

The reply-context entry points include every pending wait, including missing-card waits, with complete card options and recommendations when available.
The context instructs firstmate to restate every unanswered question and approval wait on each reply to the user.
Claude and omp use the existing `fm-request.sh` injection path, including decision-only context on operational inputs and marked secondmate replies without capturing those inputs as human requests; the other primary integrations inject the same projection through their native prompt hook.
This supplies context and blocks missing inbox coverage; it cannot prevent plain prose from being emitted before a stop hook runs or prove that the final reply repeated every option.

## Primary integrations

Claude uses PreToolUse, PostToolUse and UserPromptSubmit hooks.
omp and Pi use tool_call, tool_result and before_agent_start.
OpenCode uses tool.execute.before, tool.execute.after and chat.message.
Codex and Grok carry the corresponding command-hook registrations.
Kimi remains crew-only and has no primary integration.
The host must actually load these hooks; a registration is not proof of native execution.

Codex requires two distinct approvals: a trusted project layer for discovery, then trust in each current hook definition.
The native probe uses an isolated user configuration, trusts the synthetic project, discovers the project hooks with `hooks/list`, and trusts their exact hashes before running.
It does not bypass hook trust or change the real user's configuration.
The [Codex hook reference](https://developers.openai.com/codex/hooks) owns the discovery and trust contract.

On 2026-12-16, codex-cli 0.173.0 passed unread-send refusal, successful complete-read delivery, and changed-file refusal with both trusted project hooks and a separate trusted user-hook control.
The original project-only probe had disabled user configuration without establishing project trust: it ran all three sends and recorded no hook calls.
Hook-trust bypass did not make that untrusted project layer discoverable.
This was a probe configuration defect; the guard required no Codex payload change.
OpenCode could not reach its plugin: even a bare `--version` in an empty directory exited on signal 9, and macOS recorded `SIGKILL (Code Signature Invalid)` with `CODESIGNING / Invalid Page`.
That is an executable environment failure, and supplies no native guard pass.
Pi 1.4.0's native guard probe is skipped on explicit user instruction after its OpenAI OAuth refresh returned `invalid_grant` before a tool attempt.
No sign-in renewal is required for this delivery, and no native Pi pass is claimed.

The portable regressions are `tests/fm-rules-read-pretool-check.test.sh` and `tests/fm-decision-inbox.test.sh`.
The opt-in `tests/fm-rules-read-live-e2e.test.sh` exercises installed primary runtimes and fails by runtime name when a read receipt or an attempted blocked action does not reach the shared guard.
It asserts attempted tool calls and delivered side effects, rather than accepting a model's description of success.
The native results above cover this guard; the [runtime verification record](verification/runtime-backends.md) retains earlier evidence for other runtime guarantees.

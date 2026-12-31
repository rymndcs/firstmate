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
Worker selectors resolve through recorded metadata in the command's effective home, state and data directories; brief and spawn subjects follow their documented positional, batch and secondmate grammars without treating options or their values as subjects.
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
Its executable header owns commands, paths and exit behavior.
Its Python owner also supplies request injection directly, avoiding a second interpreter and repeated checkout admission.
It reads `bin/fm-fleet-snapshot.sh --pending-waits`, which selects tasks from the current metadata, status history and backlog before it asks for any worker's current state.
A task is selected only when its backlog record is not Done and it has an open keyed question, is the origin of an actionable hold, or is a ship without autonomous landing that has a PR or uses local-only delivery.
Current state can only withdraw such a wait, so no other worker's state is read, and an empty inbox with nothing pending reads none.
Every check collects these records again; there is no second work database or cached verdict.
A failed task-row reader fails the snapshot instead of silently omitting that worker.
The check requires `jq` and a usable temporary directory even when no waits are pending; without either it refuses the turn end with a diagnostic.
The shared status fold parses retained history in the current shell, retaining whole-stream semantics without a parser subprocess for each line.
Open worker decisions preserve their keyed identity.
Actionable durable holds preserve their originating task and decision key only while their origin is in the metadata-backed task inventory, its backlog record is not Done, and its current state is not failed.
Shelved and backlog-only holds with no eligible origin stay out of reply context and inbox coverage without changing their stored records.
A completed ship with yolo off or absent and an eligible recorded PR or a ready local branch is represented by the implicit `merge-go` key until its backlog record is Done.
For GitHub PRs, eligibility requires `reviewDecision` to be `APPROVED`, empty or null; `REVIEW_REQUIRED` and `CHANGES_REQUESTED` remain reviewer work and create no implicit approval wait.
The projection reads current GitHub review state once per distinct PR URL per projection, for the PRs that are ready to land.
Non-GitHub URLs, including GitLab merge requests, and ready local branches retain their existing eligibility without a GitHub lookup.
An unreadable GitHub review decision suppresses only that PR's implicit wait and names the affected URL in context; every other pending question, its full card options and unrelated approval waits remain present.
If the worker directory is gone and current state is unknown, a durable done event retains that approval wait.
Active work takes precedence over that event, and autonomous landing does not create an implicit human approval wait.
An explicit keyed question still requires inbox coverage in either posture.
Review eligibility and inbox coverage do not grant merge authority.

Coverage requires both an unanswered record in the decision inbox JSON and a rendered form with the same project, question, task and key in the inbox HTML.
The rendered form must also contain the current title, context and options.
Answered, mismatched, absent, unrendered or stale cards cannot discharge a current wait.
The projection does not create cards or answer them.

The [turn-end guard contract](turnend-guard.md#captain-request-check) owns check ordering, refusal accounting and failed-turn behavior, including omp's `agent_end` integration.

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

The [runtime verification record](verification/runtime-backends.md#rule-read-guard) owns the dated native evidence and its limits, including the OpenCode environment failure and explicit Pi probe skip.

The portable regressions are `tests/fm-rules-read-pretool-check.test.sh` and `tests/fm-decision-inbox.test.sh`.
The opt-in `tests/fm-rules-read-live-e2e.test.sh` exercises installed primary runtimes and fails by runtime name when a read receipt or an attempted blocked action does not reach the shared guard.
It asserts attempted tool calls and delivered side effects, rather than accepting a model's description of success.

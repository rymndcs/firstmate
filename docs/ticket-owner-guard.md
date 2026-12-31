# Ticket owner guard

`bin/fm-ticket-owner-check.sh` keeps a home from working on, or offering, a ticket that belongs to somebody else.
It is the only code here that runs `config/ticket-owner-check`, the home's private file that knows the tracker, its login and whose tickets pass.
The script header owns the commands, exit codes and the call contract of that file; [configuration.md](configuration.md#ticket-owner-check-configticket-owner-check) owns how a home sets it up.
A home without the file is never refused anything.
With the file, only its clean exit passes: a refusal, any other exit, a signal, a broken link and a file that cannot run all refuse with a reason.

## Work

`bin/fm-brief.sh` and `bin/fm-spawn.sh` ask before they create anything, for ship and scout tasks.
They pass the task id and the branch, and the private file also sees the task's data directory, where saved ticket files live.
Tickets that a brief only mentions are not part of the question, so a brief may refer to anybody's ticket.
Every entry of a batch spawn is checked on its own.
A secondmate charter or launch names a home rather than a ticket and is not checked.

## Replies

Reply checks run in primary homes only, scoped by `bin/fm-primary-scope-lib.sh`.
Whether a reply offers a ticket, rather than reporting on one, is the private file's decision.

| Primary | Where an offer is caught |
|---|---|
| Claude | `MessageDisplay` replaces the lines before they are shown, then `Stop` refuses the reply |
| omp | `assistant_message` replaces the finished reply before it is recorded |
| Pi | `message_end` replaces the finished reply before it is recorded |
| OpenCode | `experimental.text.complete` replaces the finished text, and `session.idle` asks again |
| Codex | `Stop` refuses the reply |
| Grok | `Stop` refuses the reply when its payload carries the reply text |

omp, Pi, OpenCode, Codex and Grok stream text before their earliest hook runs, so the reader can briefly see an offer there.
Claude's display hook changes the screen only, so its `Stop` refusal is what makes the model write the reply again.
Claude runs the display hook for several batches of one message at once; each batch waits a few seconds at most for the ones before it and is judged with their lines as context.
A failed or timed-out Claude display hook shows the original text, which `Stop` still refuses.

Each refusal asks for the whole reply again, with the reason.
After three refusals in a row replies are let through with a visible warning, on Claude's screen too, so a private file that is broken cannot silence the primary.
Codex drops that warning, so its reader sees the refusals and then the reply.
Only a reply that passes restarts that count.
The [turn-end guard](turnend-guard.md#reply-check) owns the order of the `Stop` checks.

## Limits

- Text that a tool writes elsewhere, such as a steer to a running worker, is not a reply and is not checked.
- Subagent replies are not checked.
- Sessions read their hook registrations and extensions when they start, so a running session keeps the behavior it started with.

`tests/fm-ticket-owner-check.test.sh` covers every caller with a stand-in file.
The opt-in `tests/fm-ticket-owner-live-e2e.test.sh` makes each installed primary offer a refused ticket and fails by name when the offer stands; [runtime-backends.md](verification/runtime-backends.md#ticket-owner-guard) records its dated results.

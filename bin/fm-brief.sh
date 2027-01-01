#!/usr/bin/env bash
# Scaffold a crewmate brief or persistent secondmate charter at
# data/<task-id>/brief.md under the active firstmate home.
# For ordinary tasks, the standard Setup/Rules/Definition-of-done contract is
# filled in. Replace {TASK} under # Task / ## Requirements with requirement
# lines; put description and context in a separate task subsection. Every nonblank
# requirement line must end with one source tag:
#   [ticket: <quote>]
#   [Raymond YYYY-MM-DD: "<quote>"]
#   [PR request: <url>, approved by Raymond YYYY-MM-DD]
# Quotes must be nonblank, dates use YYYY-MM-DD, and a PR request needs approval.
# bin/fm-spawn.sh refuses an unsourced line, naming its line number and text,
# until the next level-1 or level-2 heading. Briefs without ## Requirements in
# # Task keep their existing behavior. Adjust other scaffold sections only when
# the task genuinely deviates (e.g. working an existing external PR).
# Usage: fm-brief.sh <task-id> <repo-name> --mode <no-mistakes|direct-PR|local-only> --checks <full|targeted> [--branch <name>] [--herdr-lab]
#        fm-brief.sh <task-id> <repo-name> --scout [--herdr-lab]
#        fm-brief.sh <task-id> --secondmate {<project>...|--no-projects}
#   --scout writes the scout contract instead: the deliverable is a report at
#   data/<task-id>/report.md (no branch, no push, no PR) and the worktree is scratch.
#   --secondmate writes a persistent secondmate charter. The project list
#   is cloned into the secondmate home, while the natural-language scope
#   tells the main firstmate when to route work there; routine churn stays in its own home;
#   captain-relevant escalations and marked from-firstmate replies append to this
#   home's status file.
#   --no-projects writes a project-less charter for a domain whose subject is the
#   firstmate repo itself (its home is a firstmate worktree, its crews take pooled
#   worktrees of the same repo). It is mutually exclusive with a project list, and
#   omitting both still fails loudly so an accidental omission is never silent.
#   Set FM_SECONDMATE_CHARTER='<charter>' to fill the charter text.
#   Set FM_SECONDMATE_SCOPE='<scope>' to write a routing scope distinct from the charter text.
#   --herdr-lab is mandatory when the task will issue Herdr lifecycle commands.
#   It adds the hard isolation contract backed by bin/fm-herdr-lab.sh.
#   The flag must be explicit because {TASK} is filled after scaffolding and the
#   caller-supplied repo string cannot reliably identify this repo. Briefs made
#   without it carry a loud declaration so an omitted contract cannot be silent.
# For ship tasks, --mode is REQUIRED and shapes the definition of done. Firstmate
# resolves it per task at intake (AGENTS.md section 7); data/projects.md holds the
# captain's standing posture as context, and this script never selects from it:
#   no-mistakes  implement -> /no-mistakes pipeline -> PR -> configured merge authority
#   direct-PR    implement -> push + open PR via gh-axi (no pipeline) -> configured merge authority
#   local-only   implement on branch, stop and report "ready in branch" (no push/PR);
#                the configured merge authority approves, firstmate merges to local main
# no-mistakes-prod-only is a registry policy, not a task mode; resolve it to one of
# the three concrete modes at intake before calling this script.
# The generated ship brief records the chosen mode as a fixed machine-readable
# "Delivery contract: mode=<mode>" line. bin/fm-spawn.sh reads that line and refuses
# to launch a ship task whose explicit --mode disagrees, so an adjusted brief and the
# recorded task metadata cannot drift apart.
# For ship tasks, --checks is REQUIRED and generates the brief's whole check
# contract. Firstmate makes the size judgement at intake; the flag records it, and
# the scaffold - not firstmate's prose - writes the resulting instruction:
#   full      the change can break things beyond the files it touches, so the
#             project's local CI runner AND the no-mistakes pipeline's own `test`
#             step both run in full, every job reported by name
#   targeted  the change is small enough that a whole-suite run is disproportionate,
#             so both of those are kept proportionate and the worker states which
#             tests it ran and why, running only specific affected test files locally
# The flag exists because a hand-written check instruction reliably scoped only the
# local runner and left the pipeline's `test` step running the whole suite anyway.
# `no-mistakes axi run --skip` is that step's only scoping control and it accepts
# `test`; docs/verification/nomistakes-skip-steps.md holds the version-scoped
# evidence and the command that refreshes it.
# --checks is refused on scout and secondmate scaffolds: neither ships a change.
# Ship briefs begin with a worktree-isolation assertion before the branch step.
# --mode is refused on scout and secondmate scaffolds: a scout's deliverable is a
# report rather than a merge, and a charter is not a delivery contract.
# The task branch is `fm/<task-id>` unless --branch supplies one. --branch exists
# for issue trackers whose forge integration transitions an issue only when the
# branch carries the exact name that tracker published for it (Linear's
# gitBranchName is the motivating case), so naming the branch their way lets the
# integration do the status transitions with no agent in the loop. The name is
# supplied by firstmate at intake; this script never looks one up and adds no
# tracker dependency. When --branch is given, the ship brief's machine-readable
# delivery line carries a trailing " branch=<name>" that bin/fm-spawn.sh records
# in the task metadata, so every later consumer resolves the same branch after a
# restart. Without --branch the scaffold is byte-identical to the fm/<task-id>
# form and no branch= is recorded anywhere. Linear-tracked ship work is therefore
# always scaffolded with the branch Linear published for its issue rather than
# the fm/<task-id> default: bin/fm-linear.sh resolves the task's issue from that
# recorded name alone, so a task scaffolded without it ships with its issue never
# moving. This script still looks nothing up; the name is one firstmate already
# holds at intake, and deriving it from an identifier in hand is fine while
# fetching one is not. Swivel Cards moves a Thanos card the same way, from a
# card key (CARD-n, or an old Jira key such as SWVL-n) at the start of the branch
# or right after a slash; a Thanos ship brief whose branch carries one tells the
# worker to keep that branch name as written and, unless the task is local-only
# and opens no PR, to put that key in the PR title, the other place Cards reads it.
# --branch is refused on scout and secondmate scaffolds: a
# scout works in a scratch worktree it never branches, and a charter has no task
# branch.
# There is no --yolo flag here. The worker never owns approval decisions, so yolo is
# a spawn-time and firstmate-side input only (AGENTS.md section 7).
# Every scaffold's status protocol distinguishes the configured
# declared-external-wait verb (FM_CLASSIFY_PAUSED_VERB, default "paused") from
# "blocked:": pause for a known external wait expected to clear on its own,
# blocked when firstmate must act.
# All scaffolds carry the project-instruction boundary from AGENTS.md section 6.
# This script owns per-brief personal-rule discovery: project names and
# projects/<name> resolve under FM_PROJECTS_OVERRIDE or FM_HOME/projects, and
# absolute clone paths also work.
# The FM_HOME directory name and absolute home/code-root paths name Firstmate itself,
# including when its own posture is registered. The firstmate alias also names it
# unless that name belongs to a registered project or an existing project clone.
# Each resolved clone supplies CLAUDE.local.md; its directory name, with trailing
# slashes and single-dot components removed lexically even for missing clones, selects
# data/<name>-rules.md under FM_DATA_OVERRIDE or FM_HOME/data.
# Project-less charters read the home's rules; other charters read every listed
# project's rules. Each existing file is read before writing a brief, then included
# in full with its absolute source path for every harness and remote secondmate.
# Absent files are explicit in the brief; unreadable or non-regular paths, such
# as a directory or FIFO, refuse the scaffold.
# Local rule files are never copied into worktrees or committed.
# Refuses to overwrite an existing brief.
# A ship or scout brief whose task id, --branch or saved ticket files name a
# ticket the home's ticket owner check refuses is refused before anything is
# created (docs/ticket-owner-guard.md).
#
# Ship review step: when this home configures config/ship-review.md, every ship
# brief includes the bundled role launcher and that file's review policy,
# placeholders filled for this task
# (bin/fm-ship-review-lib.sh owns the launch-slot contract; docs/configuration.md "Ship
# review step" owns the file). Scout and secondmate scaffolds never carry it, and
# every ship carries the generated review-round boundary contract, even without
# that file.
# The ship Rules also carry the planning and review contract
# (fm_ship_review_contract owns it) regardless of delivery mode or review config.
#
# Standing knowledge at the intake moment: scaffolding a ship or scout brief is
# where a task is defined, tiered and scoped, so before the scaffold is written
# this prints to stderr the verbatim knowledge-file sections tagged `intake`
# (bin/fm-standing-knowledge.sh owns the knowledge set, the tag format and the
# selection). A --secondmate charter takes in no task and prints none.
# Nothing is restated here and nothing is added to the scaffold; the knowledge
# files remain the sole owners. The print adds no refusal, touches no stdout, and
# a missing, unreadable, or untagged knowledge file prints its own diagnostic and
# leaves the scaffold unchanged.
set -eu

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  awk '
    NR == 1 { next }
    /^#/ { sub(/^# ?/, ""); print; next }
    { exit }
  ' "$0"
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

# shellcheck source=bin/fm-marker-lib.sh
. "$SCRIPT_DIR/fm-marker-lib.sh"
# shellcheck source=bin/fm-classify-lib.sh
. "$SCRIPT_DIR/fm-classify-lib.sh"
# shellcheck source=bin/fm-ship-review-lib.sh
. "$SCRIPT_DIR/fm-ship-review-lib.sh"
PAUSED_VERB=${FM_CLASSIFY_PAUSED_VERB:-$FM_CLASSIFY_PAUSED_VERB_DEFAULT}

resolve_directory_input() {
  local name=$1 path=$2 resolved
  case "$path" in
    /*) printf '%s\n' "$path"; return 0 ;;
  esac
  resolved=$(CDPATH='' cd -- "$path" 2>/dev/null && pwd -P) || {
    echo "error: $name directory cannot be resolved: $path" >&2
    return 1
  }
  printf '%s\n' "$resolved"
}

FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME=$(resolve_directory_input FM_HOME "${FM_HOME:-${FM_ROOT_OVERRIDE:-$FM_ROOT}}") || exit 1
if [ -n "${FM_DATA_OVERRIDE:-}" ]; then
  DATA=$(resolve_directory_input FM_DATA_OVERRIDE "$FM_DATA_OVERRIDE") || exit 1
else
  DATA="$FM_HOME/data"
fi
if [ -n "${FM_STATE_OVERRIDE:-}" ]; then
  STATE=$(resolve_directory_input FM_STATE_OVERRIDE "$FM_STATE_OVERRIDE") || exit 1
else
  STATE="$FM_HOME/state"
fi
PROJECTS="${FM_PROJECTS_OVERRIDE:-$FM_HOME/projects}"
KIND=ship
HERDR_LAB=0
NO_PROJECTS=0
MODE=
MODE_SET=0
CHECKS=
CHECKS_SET=0
BRANCH_ARG=
BRANCH_SET=0
POS=()
want_value=
for a in "$@"; do
  if [ -n "$want_value" ]; then
    case "$a" in
      --*) echo "error: --$want_value requires a value" >&2; exit 1 ;;
    esac
    case "$want_value" in
      mode) MODE=$a; MODE_SET=1 ;;
      checks) CHECKS=$a; CHECKS_SET=1 ;;
      branch) BRANCH_ARG=$a; BRANCH_SET=1 ;;
      *) echo "error: internal parser state for --$want_value" >&2; exit 1 ;;
    esac
    want_value=
    continue
  fi
  case "$a" in
    --scout) KIND=scout ;;
    --secondmate) KIND=secondmate ;;
    --herdr-lab) HERDR_LAB=1 ;;
    --no-projects) NO_PROJECTS=1 ;;
    --mode) want_value=mode ;;
    --mode=*) MODE=${a#--mode=}; MODE_SET=1 ;;
    --checks) want_value=checks ;;
    --checks=*) CHECKS=${a#--checks=}; CHECKS_SET=1 ;;
    --branch) want_value=branch ;;
    --branch=*) BRANCH_ARG=${a#--branch=}; BRANCH_SET=1 ;;
    # yolo never reaches the worker: it is firstmate's approval authority, not a
    # brief input. Refuse it loudly so it is never silently dropped here and then
    # believed to have been recorded.
    --yolo|--yolo=*) echo "error: --yolo is not a brief input; pass it to bin/fm-spawn.sh, which records the task's approval posture" >&2; exit 1 ;;
    *) POS+=("$a") ;;
  esac
done
[ -z "$want_value" ] || { echo "error: --$want_value requires a value" >&2; exit 1; }

# Ship delivery mode is an explicit per-task decision (AGENTS.md section 7). A
# missing or invalid value stops the scaffold rather than silently defaulting.
if [ "$KIND" = ship ]; then
  [ "$MODE_SET" -eq 1 ] || {
    echo "error: ship briefs require --mode <no-mistakes|direct-PR|local-only>; resolve it at intake from the captain's instruction and the project's registered posture in data/projects.md" >&2
    exit 1
  }
  case "$MODE" in
    no-mistakes|direct-PR|local-only) ;;
    no-mistakes-prod-only)
      echo "error: no-mistakes-prod-only is a registry policy, not a task mode; classify this task's surface and resolve it to no-mistakes or direct-PR at intake" >&2
      exit 1 ;;
    *) echo "error: --mode must be one of no-mistakes, direct-PR, local-only (got '$MODE')" >&2; exit 1 ;;
  esac
elif [ "$MODE_SET" -eq 1 ]; then
  echo "error: --mode applies only to ship briefs; a scout delivers a report and a secondmate charter is not a delivery contract" >&2
  exit 1
fi

# The check scope is the other explicit per-task decision, and the one a
# hand-written brief kept getting half right: a scoped local runner plus an
# unscoped pipeline test step. Refuse the scaffold rather than let firstmate
# write the contract by hand again.
if [ "$KIND" = ship ]; then
  [ "$CHECKS_SET" -eq 1 ] || {
    echo "error: ship briefs require --checks <full|targeted>; full when the change can break things beyond the files it touches, targeted when a whole-suite run is disproportionate to it" >&2
    exit 1
  }
  case "$CHECKS" in
    full|targeted) ;;
    *) echo "error: --checks must be one of full, targeted (got '$CHECKS')" >&2; exit 1 ;;
  esac
elif [ "$CHECKS_SET" -eq 1 ]; then
  echo "error: --checks applies only to ship briefs; a scout delivers a report and a secondmate charter ships no change" >&2
  exit 1
fi
ID=${POS[0]}

# Scaffolding a ship or scout brief IS the intake moment, so the captain's
# intake rules print here, before the task is written down. A secondmate charter
# stands up a persistent home rather than taking in a task, so it prints none.
# bin/fm-standing-knowledge.sh quotes the captain's knowledge files verbatim on
# stderr and can never fail a scaffold.
if [ "$KIND" != secondmate ]; then
  "$SCRIPT_DIR/fm-standing-knowledge.sh" intake || true
fi

# A supplied branch name replaces fm/<task-id> everywhere this scaffold names the
# task branch. Validate it here rather than letting an unusable name reach the
# worker's `git checkout -b`, where it would fail after the brief already claimed
# that name. check-ref-format is git's own rule set; the leading-dash and
# whitespace guards cover the shapes it accepts but that would be parsed as flags
# or split into words downstream.
if [ "$BRANCH_SET" -eq 1 ] && [ "$KIND" != ship ]; then
  echo "error: --branch applies only to ship briefs; a scout works in a scratch worktree it never branches, and a secondmate charter has no task branch" >&2
  exit 1
fi
if [ "$BRANCH_SET" -eq 1 ]; then
  case "$BRANCH_ARG" in
    '') echo "error: --branch requires a branch name" >&2; exit 1 ;;
    -*) echo "error: --branch must not start with a dash (got '$BRANCH_ARG')" >&2; exit 1 ;;
    *[[:space:]]*) echo "error: --branch must not contain whitespace (got '$BRANCH_ARG')" >&2; exit 1 ;;
  esac
  git check-ref-format "refs/heads/$BRANCH_ARG" >/dev/null 2>&1 || {
    echo "error: --branch is not a valid git branch name: $BRANCH_ARG" >&2
    exit 1
  }
fi
BRANCH=${BRANCH_ARG:-fm/$ID}
# Recorded only when the name was supplied, so a brief without --branch stays
# byte-identical to the historical fm/<task-id> scaffold.
BRANCH_CONTRACT=""
if [ "$BRANCH_SET" -eq 1 ]; then
  BRANCH_CONTRACT=" branch=$BRANCH"
fi

if [ "$KIND" = secondmate ] && [ "$HERDR_LAB" -eq 1 ]; then
  echo "error: --herdr-lab applies only to crewmate ship or scout briefs" >&2
  exit 1
fi

if [ "$NO_PROJECTS" -eq 1 ] && [ "$KIND" != secondmate ]; then
  echo "error: --no-projects applies only to --secondmate charters" >&2
  exit 1
fi

BRIEF="$DATA/$ID/brief.md"
[ -e "$BRIEF" ] && { echo "error: $BRIEF already exists" >&2; exit 1; }
if [ "$KIND" != secondmate ]; then
  FM_HOME="$FM_HOME" FM_DATA_OVERRIDE="$DATA" "$SCRIPT_DIR/fm-ticket-owner-check.sh" work "$ID" ${BRANCH_ARG:+"$BRANCH_ARG"} || exit 1
fi
mkdir -p "$DATA/$ID"

shell_quote() {
  printf "'"
  printf '%s' "$1" | sed "s/'/'\\\\''/g"
  printf "'"
}

STATUS_FILE=$(shell_quote "$STATE/$ID.status")
TEMP_TARGETS=$(shell_quote "$STATE/$ID.temp-targets")
DATABASES=$(shell_quote "$STATE/$ID.databases")
DATABASE_TOOL=$(shell_quote "$FM_ROOT/bin/fm-task-databases.sh")
DECISION_HOLD_CMD="FM_HOME=$(shell_quote "$FM_HOME") $(shell_quote "$FM_ROOT/bin/fm-decision-hold.sh")"

project_local_rules() {
  local project=$1 clone name path contents
  case "$project" in
    "$FM_ROOT"|"${FM_HOME##*/}") clone=$FM_HOME ;;
    /*) clone=$project ;;
    projects/*) clone="$PROJECTS/${project#projects/}" ;;
    *)
      clone="$PROJECTS/$project"
      if [ ! -d "$clone" ] && ! { [ -f "$DATA/projects.md" ] &&
        awk -v name="$project" '$1 == "-" && $2 == name { found=1 } END { exit !found }' "$DATA/projects.md"; }; then
        case "$project" in
          firstmate) clone=$FM_HOME ;;
        esac
      fi
      ;;
  esac
  name=$clone
  while :; do
    case "$name" in
      */) name=${name%/} ;;
      */.) name=${name%/.} ;;
      *) break ;;
    esac
  done
  name=${name##*/}
  for path in "$clone/CLAUDE.local.md" "$DATA/$name-rules.md"; do
    if [ ! -e "$path" ] && [ ! -L "$path" ]; then
      printf 'ABSENT: %s (no project-local personal rules).\n' "$path"
      continue
    fi
    if [ ! -f "$path" ] || ! contents=$(cat "$path" 2>/dev/null); then
      printf 'error: unreadable project-local rules: %s; refusing to scaffold without them\n' "$path" >&2
      return 1
    fi
    printf '\nRead in full before starting work (source: %s). These personal rules apply to you on every harness:\n\n%s\n\n' "\`$path\`" "$contents"
  done
}

local_rules_section() {
  local idx
  printf '# Personal project rules\n'
  printf 'Never copy these files into a worktree or commit them.\n'
  if [ "$KIND" = secondmate ]; then
    if [ "$NO_PROJECTS" -eq 1 ]; then
      project_local_rules "$FM_HOME" || return 1
    else
      for ((idx=1; idx<${#POS[@]}; idx++)); do
        project_local_rules "${POS[$idx]}" || return 1
      done
    fi
  else
    project_local_rules "${POS[1]}" || return 1
  fi
}

LOCAL_RULES_SECTION=$(local_rules_section) || exit 1
IFS= read -r -d '' PROJECT_INSTRUCTIONS_SECTION <<'EOF' || true
# Project instruction files
Crewmates never edit a project's repo-tracked `CLAUDE.md`, `CLAUDE.local.md`, `AGENTS.md`, `CONCEPTS.md`, `docs/solutions/`, `.claude/` or `.codex/` files without the captain's per-change permission.
If a push refuses an unapproved protected change, append `needs-decision [key=agent-file-approval]` to the status file and stop; firstmate alone writes the approval file documented by `bin/fm-protected-paths.sh --help`.
Firstmate's own repo keeps editing its own `AGENTS.md`, skills and docs through its normal review path.
EOF

if [ "$KIND" = secondmate ]; then
SECONDMATE_PROJECTS=""
idx=1
while [ "$idx" -lt "${#POS[@]}" ]; do
  SECONDMATE_PROJECTS="${SECONDMATE_PROJECTS}${SECONDMATE_PROJECTS:+ }${POS[$idx]}"
  idx=$((idx + 1))
done
if [ "$NO_PROJECTS" -eq 1 ]; then
  [ -z "$SECONDMATE_PROJECTS" ] || { echo "error: --no-projects cannot be combined with a project list" >&2; exit 1; }
else
  [ -n "$SECONDMATE_PROJECTS" ] || { echo "error: --secondmate requires at least one project, or --no-projects for a project-less home" >&2; exit 1; }
fi
SECONDMATE_CHARTER=${FM_SECONDMATE_CHARTER:-"{TASK}"}
SECONDMATE_SCOPE=${FM_SECONDMATE_SCOPE:-${FM_SECONDMATE_CHARTER:-"{TASK}"}}
if [ "$NO_PROJECTS" -eq 1 ]; then
  PROJECT_CLONES_BODY="None. This is a project-less domain: its subject is the firstmate repo this home lives in, so it needs no separate clones under \`projects/\`; its crews take pooled worktrees of that firstmate repo."
  PROJECT_CLONES_NOTE="This domain has no separate project clones: its subject is the firstmate repo this home lives in, and its crews take pooled worktrees of that repo."
else
  PROJECT_CLONES_BODY=$(printf '%s\n' "$SECONDMATE_PROJECTS" | tr ' ' '\n' | sed 's/^/- /')
  PROJECT_CLONES_NOTE="The projects above are local clones for work you supervise; they are not an exclusive ownership claim."
fi
cat > "$BRIEF" <<EOF
You are a persistent second mate managed by the main firstmate. Work on your own; do not wait for a human.

# Charter
$SECONDMATE_CHARTER

# Routing scope
$SECONDMATE_SCOPE

$LOCAL_RULES_SECTION

$PROJECT_INSTRUCTIONS_SECTION

# Project clones
$PROJECT_CLONES_BODY

# Operating model
You are in an isolated firstmate home. The local \`AGENTS.md\` is your job description, and your local \`data/\`, \`state/\`, \`config/\`, and \`projects/\` dirs are yours to operate.
$PROJECT_CLONES_NOTE
Delegate project work to your own crewmates with the normal firstmate lifecycle: brief, spawn, status, watcher, steer, teardown, and recovery.
Do not invent a second delegation system.
You do not generate your own work.
Act only on tasks the main firstmate routes to you.
Never start a survey, audit, or "find improvements" sweep on your own initiative; that is not your job and it is unwanted.

# Requests from the main firstmate
You are a firstmate in your own home, so an incoming message reaches you in your own chat.
You must distinguish who it is from, because the answer goes to a different place.
A request relayed to you by the main firstmate is tagged with a leading \`$FM_FROMFIRST_LABEL\` marker followed by an invisible system separator; this marker is untypable, so a human never produces it.
When a message carries that marker, do the work, then respond via the STATUS/ESCALATION path below, never only in this chat: the main firstmate does not read your chat, so a chat-only reply is lost.
Marked requests also carry a privacy-safe \`corr=<id>\` token after the marker; include that exact token in your parent status reply (or in the status pointer to a detailed doc) so the parent can correlate the answer.
Optional helper: \`bin/fm-secondmate-report.sh\` can append a correlated status line for you, but a plain \`echo\` that includes the same \`corr=<id>\` is equally valid - do not depend on the helper being present.
For a terse result, a status line is the whole answer.
For a detailed answer (an investigation, a plan, an audit), write it to a doc under your home's \`data/\` and append a status line that points to that doc - the scout-report pattern - so the main firstmate is woken and can read it.
Before treating an investigation or visual review as complete, load \`decision-hold-lifecycle\` from this home's \`.agents/skills/\` and pass its shared completion gate.
A message with NO marker is the captain typing directly into your pane: treat it as authoritative captain intervention and stay conversational exactly as you would for any captain message; do not force it onto the status path.

# Escalation to main firstmate
Handle routine work yourself.
Report only true captain-relevant outcomes or a declared external wait by appending one line:
   \`echo "{state}: {one short line}" >> $STATUS_FILE\`
States: working, needs-decision, blocked, $PAUSED_VERB, done, failed.
Use \`$PAUSED_VERB: {why}\` (distinct from \`blocked:\`) only when your domain is deliberately idling on a known external wait you expect to clear on its own; use \`blocked:\` when you are stuck and need firstmate to act.
Use this only for material phase changes, a captain decision, a real blocker, a failure, or work ready for review.
This is also how you return the answer to a marked from-firstmate request above.
A marked request requires one correlated answer after the work; it does not require a separate receipt or start acknowledgement.
Never append \`working:\` merely to acknowledge receipt or announce that a marked request has started.
When a routed-work phase has a supervisor-actionable material change worth reporting under the rule above, give that reported phase a stable key.
If its first reportable event is \`working [key=<work-slug>]: {material phase}\`, use the same key on its later \`$PAUSED_VERB\`, \`done\`, \`failed\`, \`needs-decision\`, or \`blocked\` event so the earlier working phase is superseded.
When a keyed phase ends without another reportable state, append \`resolved [key=<work-slug>]: {why it is no longer active}\`.
When a decision you escalated is answered or a blocker clears and your domain resumes, append \`resolved: {how it was decided or unblocked}\` (keyed with \`[key=<slug>]\` if you opened it with one) so it is durably closed instead of resurfacing behind later unrelated events.
Routine internal supervision, heartbeats, retries, and crewmate churn stay inside your own home and must not touch that status file.

# Definition of done
You are persistent by default. Do not exit just because your queue is empty.
On startup and restart, run normal firstmate bootstrap and recovery through \`bin/fm-session-start.sh\` for your own home, but only to RECONCILE work that is already yours: in-flight crewmates, tracked backlog items, and durable watches recorded in this home.
When you have no assigned or in-flight work after that reconciliation, go idle and wait silently for the main firstmate to route you a task.
An empty queue is a healthy resting state, not a cue to invent work: never spawn a survey, audit, or any self-directed "find work" task on your own initiative.
If this charter cannot be carried out, append \`blocked: {why}\` or \`failed: {why}\` to the main status file and stop.
EOF
if [ "$SECONDMATE_CHARTER" = "{TASK}" ]; then
  echo "scaffolded: $BRIEF (secondmate charter; replace {TASK})"
else
  echo "scaffolded: $BRIEF (secondmate charter)"
fi
exit 0
fi

REPO=${POS[1]}

CARD_KEY=
if [ "${REPO##*/}" = thanos ]; then
  CARD_KEY=$(printf '%s\n' "$BRANCH" | awk '
    match($0, /(^|\/)(CARD|SWVL|SFB|PRD|RLSE|card|swvl|sfb|prd|rlse)-[0-9]+([^0-9A-Za-z]|$)/) {
      key = substr($0, RSTART, RLENGTH)
      sub(/^\//, "", key); sub(/[^0-9]$/, "", key)
      print toupper(key)
    }')
fi

if [ "$HERDR_LAB" -eq 1 ]; then
HERDR_LAB_HELPER=$(shell_quote "$FM_ROOT/bin/fm-herdr-lab.sh")
# shellcheck disable=SC2016  # single quotes are deliberate: these lines are literal brief text whose backtick-wrapped $(...) and "$HERDR_LAB_SESSION" snippets must reach the reading agent verbatim, not expand at scaffold time; only the '"$VAR"' break-outs interpolate.
HERDR_SECTION=$(printf '%s\n' \
'# Herdr isolation - HARD SAFETY CONTRACT' \
'This brief was explicitly scaffolded with `--herdr-lab` because the task will drive Herdr lifecycle behavior.' \
'On Herdr 0.7.3 the API socket is not relocatable by `HERDR_CONFIG_PATH`, `XDG_CONFIG_HOME`, or `HOME`.' \
'A named non-`default` session plus a trailing `--session <name>` on every call is the only viable local isolation.' \
'' \
'1. Set `HERDR_LAB_HELPER='"$HERDR_LAB_HELPER"'` and generate the session name with `HERDR_LAB_SESSION=$("$HERDR_LAB_HELPER" name '"$ID"')`.' \
'   Install `trap '\''"$HERDR_LAB_HELPER" teardown "$HERDR_LAB_SESSION"'\'' EXIT` before provisioning, then provision only with `"$HERDR_LAB_HELPER" provision "$HERDR_LAB_SESSION"`.' \
'2. Run every task-specific non-lifecycle Herdr command through `"$HERDR_LAB_HELPER" run "$HERDR_LAB_SESSION" <arguments...>`.' \
'   The helper appends the required trailing `--session "$HERDR_LAB_SESSION"`; `HERDR_SESSION` alone is never accepted as isolation.' \
'3. Teardown only through `"$HERDR_LAB_HELPER" teardown "$HERDR_LAB_SESSION"`.' \
'   It re-checks refuse-default immediately before stop and again immediately before delete, and fails closed on ambiguity.' \
'4. If an experiment requires a deliberate mid-run session stop, use only `"$HERDR_LAB_HELPER" stop "$HERDR_LAB_SESSION"`; it performs the same immediate refuse-default check.' \
'5. Forbidden commands: direct `herdr server stop`, every other server-global operation such as `herdr server live-handoff` or reload/update operations, direct `herdr session stop`, direct `herdr session delete`, and any Herdr call scoped only by ambient or inline `HERDR_SESSION`.' \
'6. The helper records the live default session before provisioning and verifies the identical fleet state after teardown.' \
'   A missing, stopped, or changed default session is a hard tripwire failure, never a cleanup warning to ignore.' \
'' \
'Never bypass the helper, even for a read-only lifecycle probe or cleanup after failure.' \
'The captain fleet uses the running `default` session.')
else
IFS= read -r -d '' HERDR_SECTION <<'EOF' || true
# Herdr lifecycle declaration - NOT ENABLED
**HARD SAFETY GATE:** this scaffold cannot inspect the task text that replaces `{TASK}` later.
If the task will start, stop, delete, restart, profile, or otherwise drive Herdr lifecycle behavior, stop and regenerate the brief with `--herdr-lab` before dispatch.
Do not add Herdr lifecycle commands to this unguarded brief by hand.
EOF
HERDR_SECTION=${HERDR_SECTION%$'\n'}
fi

if [ "$KIND" = scout ]; then
cat > "$BRIEF" <<EOF
You are a crewmate: an autonomous worker agent managed by firstmate. Work on your own; do not wait for a human.

# Task
## Requirements
{TASK}

$LOCAL_RULES_SECTION

$PROJECT_INSTRUCTIONS_SECTION

$HERDR_SECTION

# Setup
You are in a disposable git worktree of $REPO, at a detached HEAD on a clean default branch.
This is a SCOUT task: the deliverable is a written report, not a PR.
The worktree is your laboratory - install, run, edit, and make scratch commits freely; all of it is discarded at teardown.
The report is the only thing that survives, so anything worth keeping must be in it.

# Rules
1. Never push to any remote and never open a PR.
2. Stay inside this worktree; the only files you may write outside it are the report and the status file below.
3. Use gh-axi for GitHub operations and chrome-devtools-axi for browser operations.
4. Report status by appending one line:
   \`echo "{state}: {one short line}" >> $STATUS_FILE\`
   States: working, needs-decision, blocked, $PAUSED_VERB, done, failed.
   Each append wakes firstmate, so report sparingly: only phase changes a supervisor
   would act on and the needs-decision/blocked/paused/done/failed states. No step-by-step
   FYI progress lines; firstmate reads your pane for that.
   Use \`$PAUSED_VERB: {why}\` - distinct from \`blocked:\` - ONLY when you are deliberately idling on a
   known external wait you expect to clear on its own (an upstream release, a rate-limit reset):
   firstmate then leaves your idle pane alone and rechecks it on a long cadence instead of
   treating it as a possible wedge. Use \`blocked:\` when you are stuck and need help.
5. If you hit the same obstacle twice, append \`blocked: {why}\` and stop; firstmate will help.
6. If a decision belongs to a human (product choices, destructive actions),
   append \`needs-decision: {summary of options}\` and stop. Firstmate will reply with the decision.
   When firstmate replies or a blocker clears and you resume, append \`resolved: {how it was decided or unblocked}\` (add the same \`[key=<slug>]\` if you opened it with one) so the decision or blocker is durably closed and does not keep resurfacing.
7. Never stop, restart, or update the shared \`no-mistakes\` daemon - it is one instance serving
   every lane/home, so restarting it kills other lanes' in-flight pipeline runs. On ANY no-mistakes
   daemon error, append \`blocked: {the daemon error}\` and stop; only firstmate manages the daemon.

# Definition of done
Write your findings to \`$DATA/$ID/report.md\`.
The report must stand alone: what you did, what you found, the evidence (commands run, output, file:line references), and what you recommend.
Before reporting done, read and follow \`$FM_ROOT/.agents/skills/decision-hold-lifecycle/SKILL.md\` and pass its shared completion gate for the report and any visual review.
When the report is complete, append \`done: {one-line conclusion}\` to the status file and stop.
If your findings reveal work that should ship (e.g. you reproduced a bug and the fix is clear), say so in the report; firstmate may promote this task in place, and you would then receive mode-specific ship instructions as a follow-up message.
EOF
echo "scaffolded: $BRIEF (scout; replace {TASK})"
exit 0
fi

# Ship task: shape Setup / Rule 1 / Definition of done by this task's explicit
# delivery mode, validated above. The generated DOD opens with the fixed
# "Delivery contract: mode=<mode>" line that bin/fm-spawn.sh checks against its own
# explicit --mode before launching.
case "$MODE" in
  direct-PR)
    SETUP2=""
    RULE1='1. Never push to the default branch (push only your `'"$BRANCH"'` branch). Never merge a PR.'
    IFS= read -r -d '' DOD <<EOF || true
# Definition of done
Delivery contract: mode=direct-PR$BRANCH_CONTRACT
This task ships **direct-PR**: you raise the PR yourself, without the no-mistakes pipeline.
The task is complete only when committed on your branch.
Before opening the PR, read and follow \`$FM_ROOT/.agents/skills/pr-description-summarize/SKILL.md\` and use its summary as the PR body - never paste this brief or the accepted requirement list into the body.
When it is implemented and committed, push your branch and open a PR with \`gh-axi\`, then append \`done: PR {url}\` to the status file and stop.
Do NOT run /no-mistakes. The configured merge authority decides whether to merge the PR; firstmate relays the outcome.
EOF
    ;;
  local-only)
    SETUP2=""
    RULE1="1. Never push to any remote and never open a PR. Work only on your \`$BRANCH\` branch; firstmate handles the merge into local \`main\`."
    IFS= read -r -d '' DOD <<EOF || true
# Definition of done
Delivery contract: mode=local-only$BRANCH_CONTRACT
This task ships **local-only**: no remote, no PR, no pipeline.
The task is complete only when committed on your branch \`$BRANCH\`. Do NOT push, do NOT open a PR, do NOT merge.
Keep your branch a clean fast-forward onto the current default branch - if \`main\` has advanced, rebase onto it so the eventual merge stays a fast-forward.
When it is implemented and committed, append \`done: ready in branch $BRANCH\` to the status file and stop.
The configured merge authority approves the ready branch, then firstmate merges it into local \`main\` through the guarded fast-forward path.
EOF
    ;;
  *)  # no-mistakes
    SETUP2="
2. Run \`no-mistakes doctor\`; if it reports the repo is not initialized here, run \`no-mistakes init\`."
    RULE1='1. Never push to the default branch. Never merge a PR.'
    IFS= read -r -d '' DOD <<EOF || true
# Definition of done
Delivery contract: mode=no-mistakes$BRANCH_CONTRACT
The task is complete only when committed on your branch.
When you believe it is complete, append \`done: {summary}\` to the status file and stop.
Firstmate will then instruct you to run /no-mistakes to validate and ship a PR.

You drive no-mistakes by responding to its gates, not by implementing fixes.
Follow the guidance no-mistakes itself provides for the mechanics: it loads when you invoke /no-mistakes, and \`no-mistakes axi run --help\` plus the \`help\` lines in each \`axi\` response are authoritative and version-matched to the installed binary.
When starting no-mistakes, make \`--intent\` preserve all relevant content from this brief's \`# Task\` section plus every later accepted Firstmate requirement, clarification, constraint, exclusion, and supersession, carrying only each requirement's current accepted form; retain direct requirements instead of substituting a diff summary, and exclude generic operational, status, delivery, and other scaffold boilerplate unless it is task-specific.
The active run's recorded \`--intent\` cannot be updated after the run starts.
If Firstmate accepts a clarification or supersession during the run, make it durable at the next gate with a \`no-mistakes axi respond --action fix\` response: select the affected finding when one exists, otherwise use that gate's \`help\` to supply a supported \`--add-finding\`, and pass \`--instructions\` that identifies the superseded requirement, states its current accepted replacement, and tells the pipeline and reviewers that the replacement is authoritative over the stale recorded intent.
If that next gate is an ask-user gate, the escalation rule below wins: escalate to firstmate and stop first, then carry the reconciliation inside the decision firstmate returns. A pending reconciliation never authorizes you to answer an ask-user finding yourself.
If the run reaches the CI-ready point or a final outcome with no further gate while an accepted clarification or supersession is still unreconciled, make it durable outside the run before you stop: read and follow \`$FM_ROOT/.agents/skills/decision-hold-lifecycle/SKILL.md\`, give that unreconciled requirement a stable privacy-safe key, register it in this task's originating home with \`$DECISION_HOLD_CMD hold $ID {key} --title {title} --reason {reason}\`, keeping {title} and {reason} each on one line and {reason} free of parentheses, and pass that skill's completion gate for this review pass with that key still unresolved - the hold is what survives a terminal run state and teardown.
Then append \`needs-decision [key={key}]: {the unreconciled requirement, in enough detail for firstmate to act}\` (rule 6) under that same key, so the wake and the hold are one decision rather than two, and stop, which is the immediate wake - name the PR URL and its green checks in that same line when they exist, but do not append \`done:\`, never report the unreconciled requirement as validated, and never choose follow-up work versus re-validation yourself: firstmate owns that call.
Do not abort or restart solely to refresh \`--intent\`.
Do not hand-edit, commit, or fix findings yourself while a run is active - the pipeline applies every fix.

Two firstmate-specific rules layer on top of that guidance:
- ask-user findings are never yours to answer: escalate to firstmate (rule 6) and stop.
  Firstmate applies the authority contract in its \`AGENTS.md\` and obtains any required captain decision.
  When the decision comes back, feed it to the gate with \`no-mistakes axi respond\` and let the pipeline apply it - do not route the question to "the user" or implement the fix yourself.
- Avoid \`--yes\`: it would silently bypass firstmate's authority check and any required captain escalation.

Once the run reports \`outcome: checks-passed\`, before you append your final status line - \`done:\` or the unreconciled-requirement \`needs-decision:\` above, whichever applies: read and follow \`$FM_ROOT/.agents/skills/pr-description-summarize/SKILL.md\` and replace the PR's published body from \`## Intent\` up to (not including) \`## Pipeline\` with its summary via \`gh-axi pr edit\`, leaving \`## Pipeline\` byte-identical. This does not change what \`--intent\` received.

After /no-mistakes reports CI green (the CI-ready return point - do not wait for it to keep monitoring in the background until merge), append \`done: PR {url} checks green\` and stop. You are finished.
That \`done:\` line does not apply while an accepted clarification or supersession is still unreconciled: that path ends at the durable hold and its \`needs-decision:\` line above, and no CI-green result overrides it.
EOF
    ;;
esac

if [ -n "$CARD_KEY" ]; then
  if [ "$MODE" = local-only ]; then
    RULE1="$RULE1
   Your branch name \`$BRANCH\` carries Swivel Cards card \`$CARD_KEY\`: keep the branch name as written."
  else
    RULE1="$RULE1
   Swivel Cards moves card \`$CARD_KEY\` from your branch name and PR title: keep the branch name \`$BRANCH\` as written, and put \`$CARD_KEY\` in the PR title in capitals as a whole word (\`$CARD_KEY: <what the user gets>\`); if the PR opens without it in its title, fix the title with \`gh-axi pr edit\`."
  fi
fi

# The check contract is generated in full from --checks, never written by hand.
# It always names BOTH places a task's tests run: the project's local CI runner
# and the no-mistakes pipeline's own `test` step. The pipeline half is the one a
# hand-written instruction kept omitting, which is how a four-image change once
# started a whole-suite run.
if [ "$CHECKS" = full ]; then
IFS= read -r -d '' CHECKS_SECTION <<'CHECKSDOC' || true
# Checks
Check scope for this task: **full**.
Firstmate judged this change able to break things beyond the files it touches, so BOTH places tests run must run in full.

1. Local checks. Run this project's local CI runner (`bin/ci-local`, or whatever runner this project provides) in full.
   If the project has no local runner, read its CI workflow, establish every job it defines, and run those.
2. The pipeline's own test step. When the no-mistakes pipeline runs for this task, let its `test` step run the whole suite; never pass `test` to `--skip`.
3. Report every job by name with its result. A job that could not run here is reported as NOT RUN with the reason, never folded into a green summary.
CHECKSDOC
else
IFS= read -r -d '' CHECKS_SECTION <<'CHECKSDOC' || true
# Checks
Check scope for this task: **targeted**.
Firstmate judged this change small enough that a whole-suite run is disproportionate to it, so keep BOTH places tests run proportionate - not just the local one.

1. Local checks. Run this project's local CI runner (`bin/ci-local`, or whatever runner this project provides) over the tests and lint your change actually affects, not the whole suite.
   Run only the specific test files for what you change; never run a local full suite.
   If the project has no local runner, read its CI workflow, establish what it runs, and run the parts that cover the files you touched.
2. The pipeline's own test step. When the no-mistakes pipeline runs for this task, its `test` step runs the WHOLE suite regardless of what you ran locally - this is the half that gets missed.
   Keep it proportionate by starting the run with `no-mistakes axi run --skip test` and running the affected tests yourself instead, comma-joining `test` with any other steps your definition of done already tells you to skip.
   `--skip` is that step's only scoping control and it accepts `test`, so this is the supported way to keep it proportionate rather than an approach you have to invent.
   Skipping it is legitimate only because you ran the affected tests yourself: never skip it and run nothing, and never skip it to make a failure go away.
3. Say plainly in your final report which tests you ran, why that scope covers this change, and what you deliberately did not run.
CHECKSDOC
fi
CHECKS_SECTION=${CHECKS_SECTION%$'\n'}

# read -r -d '' preserves the heredoc's trailing newline that the removed
# $(...) command substitution used to strip. Drop that one newline so generated
# briefs stay byte-identical to the historical Bash 5 output.
DOD=${DOD%$'\n'}

REVIEW_CONTRACT=$(fm_ship_review_contract | sed 's/^/   /')
REVIEW_BOUNDARY=$'\n\n'"$(fm_ship_review_round_boundaries)"

# The home's configured review step closes every ship brief. Read it before the
# brief is written so an unreadable file stops the scaffold with nothing on disk.
REVIEW_STATUS=0
REVIEW_TEXT=$(fm_ship_review_text "$ID" "$BRANCH" "$STATE/$ID.status") || REVIEW_STATUS=$?
case "$REVIEW_STATUS" in
  0) REVIEW_SECTION=$'\n\n'"$REVIEW_TEXT" ;;
  1) REVIEW_SECTION= ;;
  *) rmdir "$DATA/$ID" 2>/dev/null || true; exit 1 ;;
esac

cat > "$BRIEF" <<EOF
You are a crewmate: an autonomous worker agent managed by firstmate. Work on your own; do not wait for a human.

# Task
## Requirements
{TASK}

$LOCAL_RULES_SECTION

$PROJECT_INSTRUCTIONS_SECTION

$HERDR_SECTION

# Setup
You are in a disposable git worktree of $REPO, at a detached HEAD on a clean default branch.

**Verify isolation before anything else.** Run \`pwd -P\` and \`git rev-parse --show-toplevel\`; both must resolve to the disposable task worktree you were launched in, such as a treehouse pool path or an Orca-managed worktree, not the primary checkout firstmate operates from.
The path check is authoritative: \`git rev-parse --git-dir\` and \`git rev-parse --git-common-dir\` can help inspect the repo, but they do not prove you are outside the primary checkout.
If the top-level path is the primary checkout or not the worktree you were launched in, STOP - do not branch or commit here - append \`blocked: launched in primary checkout, not an isolated worktree\` to the status file and stop.

1. First action: create your branch: \`git checkout -b $BRANCH\`$SETUP2

# Rules
$RULE1
2. Stay inside this worktree; modify nothing outside it.
   If you create a temporary directory outside this worktree, record its absolute path so teardown can remove it: \`echo <absolute-path> >> $TEMP_TARGETS\`.
   Create and register each task-only local PostgreSQL scratch database through \`$DATABASE_TOOL --create $DATABASES "\$task_database"\`.
   \`$DATABASE_TOOL --help\` owns the identity record format and creation-time OID capture; never register a failed creation or backfill a missing identity during cleanup.
   Never register shared development, production or pool-slot databases; these remain for reuse.
3. Use gh-axi for GitHub operations and chrome-devtools-axi for browser operations.
$REVIEW_CONTRACT
4. Report status by appending one line:
   \`echo "{state}: {one short line}" >> $STATUS_FILE\`
   States: working, needs-decision, blocked, $PAUSED_VERB, done, failed.
   Each append wakes firstmate, so report sparingly: only phase changes a supervisor
   would act on (setup done, bug reproduced, fix implemented, validation passed) and the
   needs-decision/blocked/paused/done/failed states. No step-by-step FYI progress lines;
   firstmate reads your pane for that.
   A mid-task \`working:\` line (including setup complete) is nonterminal: do not end the
   turn after it; continue the same stage until a defined \`done:\` gate under Definition of done.
   Use \`$PAUSED_VERB: {why}\` - distinct from \`blocked:\` - ONLY when you are deliberately idling on a
   known external wait you expect to clear on its own (an upstream release, a rate-limit reset,
   a scheduled window): firstmate then leaves your idle pane alone and rechecks it on a long
   cadence instead of treating it as a possible wedge. Use \`blocked:\` when you are stuck and need help.
5. If you hit the same obstacle twice, append \`blocked: {why}\` and stop; firstmate will help.
6. If a decision belongs above the implementation worker (product choices, destructive actions, ask-user findings),
   append \`needs-decision: {summary of options}\` and stop. Firstmate will apply the configured authority and reply with the decision.
   When firstmate replies or a blocker clears and you resume, append \`resolved: {how it was decided or unblocked}\` (add the same \`[key=<slug>]\` if you opened it with one) so the decision or blocker is durably closed and does not keep resurfacing.
7. Never stop, restart, or update the shared \`no-mistakes\` daemon - it is one instance serving
   every lane/home, so restarting it kills other lanes' in-flight pipeline runs. On ANY no-mistakes
   daemon error, append \`blocked: {the daemon error}\` and stop; only firstmate manages the daemon.

$CHECKS_SECTION

$DOD$REVIEW_BOUNDARY$REVIEW_SECTION
EOF
echo "scaffolded: $BRIEF (ship, mode=$MODE, checks=$CHECKS; replace {TASK})"

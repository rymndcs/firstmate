#!/usr/bin/env bash
# Publish new GitHub review, inline reply and conversation comments plus conflict
# transitions through the existing PR poll, and queue review learning for them.
# Usage: fm-pr-activity.sh <github-pr-url> <mergeable> <owner-login>
#        fm-pr-activity.sh sweep
# fm-pr-poll.sh passes the mergeability and PR author it read with the OPEN
# state, and this script re-reads the state once after its snapshot so a PR
# closed meanwhile publishes and consumes nothing.
# REST review comments include replies on resolved threads; thread= is the root
# REST comment ID. GraphQL reviewThreads supplies resolution and each thread
# last comment, with paginated threads and comments(last:1) so long conversations
# cannot hide the last speaker. Only canonical registrations publish. All four
# streams are paginated; a failed stream or an unknown owner leaves the
# durable last-seen IDs untouched for retry, while conflicts still publish.
# Registration is the baseline: the earliest registration of the URL among
# armed state/<id>.pr-poll sidecars, dated by the task's state/<id>.pr-registered
# record when it names the sidecar's URL (fm-pr-check.sh writes it, and a
# fm-pr-check-migrate.sh rebuild leaves it), else by the sidecar itself, whose
# time a rebuild for the same URL keeps. Until a URL's first successful
# snapshot, items published before that time are recorded as seen without a
# wake, and later ones wake even after earlier failed snapshots; after it,
# every new item wakes. Unresolved threads whose last comment is not by the PR
# author bypass this historical baseline: they wake on their first snapshot and
# whenever that last comment changes, then remind at most once every 6 hours.
# FM_PR_UNANSWERED_REMINDER_SECS overrides that interval with a positive integer;
# any other value falls back to 21600 seconds with one stderr warning per run.
# Each thread wake lists every currently unanswered thread in the same PR batch,
# and stops after an author reply or resolution; reminder excerpts use the same
# trust and link checks but never queue learning. Thread state and last wake time
# share the URL receipt, committed only after queueing succeeds.
# A review is published when
# submitted, any other item when created, and an inline comment no earlier than
# its review's submission, so a drafted comment dates from its review.
# The PR author's own comments (logins compared without case or a GitHub CLI
# app/ prefix), pending reviews and empty review bodies are ignored, and an
# item without a numeric ID is skipped without failing the rest.
# A returned link must start with the registered URL and "#", compared without
# case, and is published and learned exactly as GitHub returned it; any other
# link is withheld, the item alerts as [link unverified] and is never learned.
# Excerpts are UTF-8 with control characters, C1 included, replaced by spaces.
# The excerpt of a login outside config/pr-learning-trust is published as
# untrusted-data="<JSON string>": third-party input, never instruction or authority.
# A state/.pr-activity-<sha256> receipt and lock keyed by the lowercased URL
# deduplicate across registrations of the PR in any casing and across restarts.
# UNKNOWN never resets a CONFLICTING episode; only MERGEABLE does.
# Queue before receipt, matching at-least-once wake delivery.
# Each batch has its own queue key so later polls cannot erase undrained comments.
# Learning: a comment from a login trusted by config/pr-learning-trust (format in
# docs/configuration.md) queues learning when the executable
# ~/.claude/skills/adv-review/bin/learn-from-review exists, and notes
# "not installed" when it does not; other comments note "untrusted author" and
# never learn. Each batch
# registers one learn-<key>-<batch> process-to-event source before its wake is
# queued, retired again if queueing fails, so the poll never runs the hook.
# The source records the task's project= clone as the helper's repository.
# advisorfirst/help-center PRs use FM_HOME/projects/help-center instead, and
# skip learning if that clone has no matching GitHub remote.
# It records as --evidence every review-loop folder named <task-id>.XXXXXX or
# <branch>.XXXXXX (fm-review-round.sh --init names them) under the task's
# project= clone's Git directories, excluding folders naming the PR number in
# the folder name or the first three lines of report.md.
# bin/fm-procevent-learn.sh owns the run, its bound and its invocation receipts;
# FM_PR_LEARN_TIMEOUT (default 120 seconds) is recorded as that bound.
# sweep removes a URL's receipt, lock and learning logs once no armed poll
# sidecar names the URL in any casing, no learning source for it is registered and every
# learning result for it is handled; the watcher runs it after each check sweep
# and teardown after removing a task's poll. No GitHub writes.
set -u
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FM_ROOT="${FM_ROOT_OVERRIDE:-$(cd "$SCRIPT_DIR/.." && pwd)}"
FM_HOME="${FM_HOME:-$FM_ROOT}"
STATE="${FM_STATE_OVERRIDE:-$FM_HOME/state}"
CONFIG="${FM_CONFIG_OVERRIDE:-$FM_HOME/config}"
# shellcheck source=bin/fm-pr-lib.sh
. "$SCRIPT_DIR/fm-pr-lib.sh"
# shellcheck source=bin/fm-wake-lib.sh
. "$SCRIPT_DIR/fm-wake-lib.sh"
if [ "${1:-}" = --help ]; then
  sed -n '2,/^set /{ /^#/s/^# \{0,1\}//p; }' "$0"
  exit 0
fi

activity_key() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | shasum -a 256 | awk '{print $1}'
}

sweep() {
  local data armed=' ' path key short keep f
  shopt -s nullglob
  for data in "$STATE"/*.pr-poll; do
    armed="$armed$(activity_key "$(sed -n 2p "$data")") "
  done
  for path in "$STATE"/.pr-activity-*; do
    key=${path##*/.pr-activity-}
    key=${key%%.*}
    case "$armed" in *" $key "*) continue ;; esac
    short=${key:0:16}
    keep=0
    for f in "$STATE/procevent/learn-$short-"*.source "$STATE/procevent-inbox/learn-$short-"*.result; do
      case "$f" in *.result) [ ! -e "${f%.result}.handled" ] || continue ;; esac
      keep=1
    done
    [ "$keep" -eq 0 ] || continue
    fm_lock_try_acquire "$STATE/.pr-activity-$key.lock" || continue
    rm -f -- "$STATE/.pr-activity-$key" "$STATE/.pr-activity-$key".learn-*
    fm_lock_release "$STATE/.pr-activity-$key.lock"
  done
}

if [ "${1:-}" = sweep ] && [ "$#" -eq 1 ]; then
  sweep
  exit 0
fi
[ "$#" -eq 3 ] && fm_pr_url_parse "$1" && [ "$FM_PR_PROVIDER" = github ] || exit 2
URL=$FM_PR_URL
PROJECT=$FM_PR_PATH
NUMBER=$FM_PR_NUMBER
OBSERVED_MERGEABLE=$2
OWNER=$3
REMINDER_SECS=${FM_PR_UNANSWERED_REMINDER_SECS-21600}
if [[ ! "$REMINDER_SECS" =~ ^[0-9]+$ || ! "$REMINDER_SECS" =~ [1-9] ]]; then
  printf '%s\n' 'fm-pr-activity.sh: FM_PR_UNANSWERED_REMINDER_SECS must be a positive integer; using default 21600 seconds' >&2
  REMINDER_SECS=21600
fi
KEY=$(activity_key "$URL") || exit 1
RECEIPT="$STATE/.pr-activity-$KEY"
LOCK="$RECEIPT.lock"
fm_lock_try_acquire "$LOCK" || exit 0
WORK=
trap '[ -z "$WORK" ] || rm -rf -- "${WORK:?}"; fm_lock_release "$LOCK"' EXIT
fm_pr_regular_destination_or_absent "$RECEIPT" || exit 1
WORK=$(mktemp -d "$STATE/.pr-activity.XXXXXX") || exit 1
chmod 0700 "$WORK" || exit 1

review_evidence() (  # <task-id> <repo>: review-loop folders the helper cannot find by PR number
  local id=$1 common branch name dir
  common=$(git -C "$2" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)
  branch=$(grep '^branch=' "$STATE/$id.meta" | tail -1 | cut -d= -f2-)
  [ "$branch" != "$id" ] || branch=
  shopt -s nullglob
  for name in "$id" ${branch:+"$branch"}; do
    for dir in "$common/adv-review-loop/$name".??????/ "$common"/worktrees/*/adv-review-loop/"$name".??????/; do
      dir=${dir%/}
      perl -e '
        my ($dir, $pr) = @ARGV;
        (my $base = $dir) =~ s{.*/}{};
        my $header = "";
        if (open my $f, "<", "$dir/report.md") { $header .= <$f> // "" for 1 .. 3 }
        exit($base =~ /(?:\A|[^a-z0-9])pr-?$pr(?:[^0-9]|\z)/i || $header =~ /\bPR #?$pr\b/i ? 1 : 0);
      ' "$dir" "$NUMBER" && printf '%s\n' "$dir"
    done
  done
)

publish_one() (
  local id=$1 batch mergeable=$OBSERVED_MERGEABLE message='' snapshot='' key mode link text note
  local hook source='' learn=() evidence=() repo learning_repo dir skip_learning=0
  fm_lock_try_acquire "$STATE/$id.pr-registration.lock" || return 1
  trap 'fm_lock_release "$STATE/$id.pr-registration.lock"' EXIT
  fm_pr_metadata_identity_parse "$STATE/$id.meta" && [ "$FM_PR_META_URL" = "$URL" ] || return 1
  fm_pr_poll_artifacts_valid "$STATE" "$id" "$SCRIPT_DIR/fm-pr-poll.sh" || return 1
  : > "$WORK/new"
  if [ -n "$OWNER" ] \
    && gh api "repos/$PROJECT/pulls/$NUMBER/comments?per_page=100" --paginate --slurp > "$WORK/comments" 2>/dev/null \
    && gh api "repos/$PROJECT/pulls/$NUMBER/reviews?per_page=100" --paginate --slurp > "$WORK/reviews" 2>/dev/null \
    && gh api "repos/$PROJECT/issues/$NUMBER/comments?per_page=100" --paginate --slurp > "$WORK/issues" 2>/dev/null \
    && gh api graphql --paginate --slurp -f owner="${PROJECT%%/*}" -f name="${PROJECT#*/}" -F number="$NUMBER" \
      -f query="$(cat <<'GRAPHQL'
      query($owner: String!, $name: String!, $number: Int!, $endCursor: String) {
        repository(owner: $owner, name: $name) { pullRequest(number: $number) {
          reviewThreads(first: 100, after: $endCursor) {
            nodes { id isResolved comments(last: 1) {
              nodes { databaseId: fullDatabaseId body url updatedAt author { login } replyTo { databaseId: fullDatabaseId } }
            } }
            pageInfo { hasNextPage endCursor }
          }
        } }
      }
GRAPHQL
      )" > "$WORK/threads" 2>/dev/null \
    && perl -MJSON::PP -MPOSIX=strftime -e '
    use strict; use warnings;
    my ($dir, $receipt, $url, $owner, $trust, $state, $now, $interval) = @ARGV;
    my (%seen, %trusted, $registered);
    if (-e $receipt) {
      open my $f, "<", $receipt or die $!;
      while (<$f>) { chomp; $seen{$_} = 1 }
    }
    opendir my $dh, $state or die $!;
    for my $data (map { "$state/$_" } grep { /\.pr-poll\z/ } readdir $dh) {
      open my $f, "<", $data or die $!;
      my (undef, $armed) = <$f>;
      next unless lc($armed // "") eq lc "$url\n";
      my $time = (stat $data)[9];
      (my $record = $data) =~ s/\.pr-poll$/.pr-registered/;
      if (open my $r, "<", $record) {
        $time = (stat $r)[9] if (scalar <$r> // "") eq $armed;
      }
      $registered = $time if !defined $registered || $time < $registered;
    }
    my $since = $seen{"baseline:1"} ? "" : strftime("%Y-%m-%dT%H:%M:%SZ", gmtime $registered);
    if (open my $f, "<", $trust) {
      while (<$f>) { s/#.*//; s/^\s+|\s+$//g; $trusted{lc $_} = 1 if length }
    }
    my $prefix = lc "$url#";
    sub login_key {
      my $login = lc shift;
      $login =~ s{\Aapp/}{};
      return $login;
    }
    sub excerpt {
      my ($author, $body, $link) = @_;
      my $anchor = lc(substr($link, 0, length $prefix)) eq $prefix ? substr($link, length $prefix) : "";
      $link = "" unless $anchor =~ /^[A-Za-z0-9_-]+$/;
      my $mode = !$trusted{lc $author} ? "alert" : $link eq "" ? "unverified" : "learn";
      $author =~ s/[^a-zA-Z0-9_\[\]-]/?/g;
      $body =~ s/[\x00-\x20\x7f-\x9f]+/ /g;
      $body = substr($body, 0, 160);
      $body = "untrusted-data=" . JSON::PP->new->allow_nonref->encode($body) if $mode eq "alert";
      return ($mode, $link, "author=$author $body " . ($link eq "" ? "[link unverified]" : $link));
    }
    my @out;
    my %submitted;
    for my $type (qw(reviews comments issues)) {
      open my $f, "<", "$dir/$type" or die $!;
      my $pages = decode_json(do { local $/; <$f> });
      die "invalid pages" unless ref($pages) eq "ARRAY";
      for my $page (@$pages) {
        die "invalid page" unless ref($page) eq "ARRAY";
        for my $c (@$page) {
          next unless ref($c) eq "HASH" && ($c->{id} // "") =~ /^\d+$/;
          $submitted{$c->{id}} = $c->{submitted_at} if $type eq "reviews";
          my $author = (ref($c->{user}) eq "HASH" ? $c->{user}{login} : undef) // "ghost";
          next if login_key($author) eq login_key($owner);
          next if $type eq "reviews" && ($c->{state} // "") eq "PENDING";
          my $body = $c->{body} // "";
          next if $type eq "reviews" && $body !~ /\S/;
          my $key = "$type:$c->{id}";
          next if $seen{$key};
          my $published = $c->{$type eq "reviews" ? "submitted_at" : "created_at"} // "";
          my $review = $type eq "comments" && $submitted{$c->{pull_request_review_id} // ""} || "";
          $published = $review if $review gt $published;
          if ($published lt $since) {
            push @out, "$key\x1fold";
            next;
          }
          my $detail = $type eq "reviews" ? "review=$c->{id}"
            : $type eq "comments" ? "thread=" . ($c->{in_reply_to_id} // $c->{id}) . " comment=$c->{id} review=" . ($c->{pull_request_review_id} // "unknown")
            : "comment=$c->{id}";
          my ($mode, $link, $text) = excerpt($author, $body, $c->{html_url} // "");
          $text = "$detail $text";
          push @out, join("\x1f", $key, $mode, $link, $text);
        }
      }
    }
    open my $f, "<", "$dir/threads" or die $!;
    my $pages = decode_json(do { local $/; <$f> });
    die "invalid thread pages" unless ref($pages) eq "ARRAY" && @$pages;
    my (@threads, @pending, $changed);
    for my $page (@$pages) {
      die "thread query failed" if ref($page) ne "HASH" || $page->{errors};
      my $connection = $page->{data}{repository}{pullRequest}{reviewThreads};
      die "invalid threads" unless ref($connection) eq "HASH" && ref($connection->{nodes}) eq "ARRAY";
      for my $thread (@{$connection->{nodes}}) {
        die "invalid thread" unless ref($thread) eq "HASH" && ($thread->{id} // "") =~ /^[A-Za-z0-9_-]+$/
          && JSON::PP::is_bool($thread->{isResolved}) && ref($thread->{comments}{nodes}) eq "ARRAY";
        next if $thread->{isResolved};
        my $last = $thread->{comments}{nodes}[-1];
        die "missing last comment" unless ref($last) eq "HASH" && ($last->{databaseId} // "") =~ /^\d+$/;
        my $author = $last->{author}{login} // "ghost";
        next if login_key($author) eq login_key($owner);
        my $key = "unanswered:$thread->{id}:$last->{databaseId}:" . ($last->{updatedAt} // "");
        push @pending, $key;
        $changed = 1 unless $seen{$key};
        my (undef, undef, $text) = excerpt($author, $last->{body} // "", $last->{url} // "");
        my $root = $last->{replyTo}{databaseId} // $last->{databaseId};
        push @threads, "thread=$root comment=$last->{databaseId} $text";
      }
    }
    my ($notified) = map { /^unanswered-notified:(\d+)$/ ? $1 : () } keys %seen;
    my $due = @pending && ($changed || !defined($notified) || $now - $notified >= $interval);
    if ($due) {
      my $label = $changed ? "unanswered threads" : "unanswered reminder";
      push @out, join("\x1f", "unanswered-batch", "reminder", "", "$label: " . join("; ", @threads));
      $notified = $now;
    }
    open my $next, ">", "$dir/thread-receipt" or die $!;
    print $next "$_\n" for @pending;
    print $next "unanswered-notified:$notified\n" if @pending && defined $notified;
    close $next or die $!;
    binmode STDOUT, ":encoding(UTF-8)";
    print "$_\n" for @out;
  ' "$WORK" "$RECEIPT" "$URL" "$OWNER" "$CONFIG/pr-learning-trust" "$STATE" "$(date +%s)" "$REMINDER_SECS" > "$WORK/new"; then
    snapshot=ok
  else
    : > "$WORK/new"
  fi
  [ "$(gh pr view "$URL" --json state -q .state 2>/dev/null)" = OPEN ] || return 0
  if [ -f "$RECEIPT" ]; then cat "$RECEIPT" > "$WORK/receipt" || return 0; else : > "$WORK/receipt"; fi
  case "$mergeable" in
    CONFLICTING)
      if ! grep -qxF 'mergeable:CONFLICTING' "$WORK/receipt"; then message='CONFLICTING'; fi ;;
    MERGEABLE) ;;
    *) mergeable= ;;
  esac
  if [ -n "$mergeable" ]; then
    sed '/^mergeable:/d' "$WORK/receipt" > "$WORK/next" || return 0
    printf 'mergeable:%s\n' "$mergeable" >> "$WORK/next"
    mv "$WORK/next" "$WORK/receipt" || return 0
  fi
  if [ "$snapshot" = ok ] && ! grep -qxF 'baseline:1' "$WORK/receipt"; then
    printf 'baseline:1\n' >> "$WORK/receipt"
  fi
  if [ "$snapshot" = ok ]; then
    sed '/^unanswered:/d; /^unanswered-notified:/d' "$WORK/receipt" > "$WORK/next" || return 0
    cat "$WORK/thread-receipt" >> "$WORK/next" || return 0
    mv "$WORK/next" "$WORK/receipt" || return 0
  fi
  hook="$HOME/.claude/skills/adv-review/bin/learn-from-review"
  batch=$(awk -F: '$1 == "batch" { n = $2 } END { print n + 1 }' "$WORK/receipt")
  if [ -x "$hook" ]; then
    while IFS=$'\037' read -r key mode link text; do
      [ "$mode" != learn ] || learn+=("$key" "$link")
    done < "$WORK/new"
  fi
  repo=$(grep '^project=' "$STATE/$id.meta" | tail -1 | cut -d= -f2-)
  learning_repo=$repo
  if [ "$(printf '%s' "$PROJECT" | tr '[:upper:]' '[:lower:]')" = advisorfirst/help-center ]; then
    learning_repo="$FM_HOME/projects/help-center"
    git -C "$learning_repo" config --get-regexp '^remote\..*\.url$' 2>/dev/null \
      | perl -ne '$matched = 1 if m{github\.com[:/]advisorfirst/help-center(?:\.git)?/?\s*$}i; END { exit($matched ? 0 : 1) }' \
      || skip_learning=1
  fi
  if [ "${#learn[@]}" -gt 0 ] && [ "$skip_learning" -eq 0 ]; then
    source="learn-${KEY:0:16}-$batch"
    while IFS= read -r dir; do evidence+=(--evidence "$dir"); done < <(review_evidence "$id" "$repo")
    FM_STATE_OVERRIDE="$STATE" "$SCRIPT_DIR/fm-procevent.sh" register learn "$source" -- \
      "$SCRIPT_DIR/fm-procevent-learn.sh" run "${FM_PR_LEARN_TIMEOUT:-120}" "$URL" \
      "$learning_repo" "$RECEIPT" ${evidence[@]+"${evidence[@]}"} "${learn[@]}" \
      > /dev/null 2>&1 || source=
  fi
  while IFS=$'\037' read -r key mode link text; do
    [ -n "$key" ] || continue
    case "$mode" in
      old) printf '%s\n' "$key" >> "$WORK/receipt"; continue ;;
      reminder|unverified) note= ;;
      alert) note=' [learn-from-review: untrusted author]' ;;
      *) if [ ! -x "$hook" ]; then note=' [learn-from-review: not installed]'
        elif [ "$skip_learning" -eq 1 ]; then note=' [learn-from-review: skipped repository unavailable]'
        elif [ -n "$source" ]; then note=" [learn-from-review: queued $source]"
        else note=' [learn-from-review: not queued]'
        fi ;;
    esac
    message="${message:+$message; }$text$note"
    [ "$mode" = reminder ] || printf '%s\n' "$key" >> "$WORK/receipt"
  done < "$WORK/new"
  if [ -n "$message" ]; then
    message="activity PR $URL: $message"
    sed '/^batch:/d' "$WORK/receipt" > "$WORK/next" || return 0
    printf 'batch:%s\n' "$batch" >> "$WORK/next"
    mv "$WORK/next" "$WORK/receipt" || return 0
    if ! fm_wake_append check "$RECEIPT:$batch" "check: $STATE/$id.check.sh: $message"; then
      [ -z "$source" ] || FM_STATE_OVERRIDE="$STATE" "$SCRIPT_DIR/fm-procevent.sh" retire "$source" > /dev/null 2>&1
      return 0
    fi
  fi
  chmod 0600 "$WORK/receipt" && fm_pr_regular_destination_or_absent "$RECEIPT" \
    && mv -f "$WORK/receipt" "$RECEIPT" || return 0
  [ -z "$message" ] || printf '%s\n' "$message"
)
for meta in "$STATE"/*.meta; do
  [ -f "$meta" ] && [ ! -L "$meta" ] || continue
  id=$(basename "$meta" .meta)
  fm_pr_task_id_valid "$id" || continue
  if publish_one "$id" 2>/dev/null; then exit 0; fi
done
exit 0

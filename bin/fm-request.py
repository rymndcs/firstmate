#!/usr/bin/env python3
"""Ledger and request rules behind bin/fm-request.sh, whose header owns the contract."""
import datetime
import fcntl
import inspect
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

HOME, STATE, DATA, CONFIG = map(Path, sys.argv[1:5])
BIN = Path(__file__).parent
BACKLOG = DATA / 'backlog.md'
OPEN_MARKER = STATE / '.captain-requests-open'
NOW = int(os.environ.get('FM_REQUEST_NOW') or time.time())
STALE_SECS = int(os.environ.get('FM_REQUEST_STALE_SECS') or 43200)
# Leaves room for the rest of a check inside the watcher's 30s FM_CHECK_TIMEOUT.
PROBE_SECS = 20
ITEM = re.compile(r'[-*]\s+(?:\[[ xX]\]\s+)?(req-\S+)\s*(?:-\s+)?(.*)')
OPEN_STATES = {'In flight', 'Queued'}
EVENT_FIELDS = {
    'message': {'id': str, 'text': str},
    'delivered': {'id': str, 'text': str},
    'injected': {'ids': list},
    'classified': {'id': str, 'as': str, 'refs': list},
    'seen': {'id': str, 'title': str, 'body': str, 'state': str},
    'own': {'id': str, 'owner': str},
    'progress': {'id': str},
    'closed': {'id': str},
    'refused': {},
}
NAMED_REQUEST = re.compile(rb'"id": "(req-[^"\\\s]+)"')


class Refused(Exception):
    """The command is invalid for the current records."""


def scheduled_at(value):
    return datetime.datetime.strptime(value, '%Y-%m-%dT%H:%M').timestamp()


def parse_event(line):
    """The event on a ledger line; ValueError, KeyError or TypeError when the line is damaged."""
    event = json.loads(line)
    fields = {'at': int, **EVENT_FIELDS[event['event']]}
    if not all(isinstance(event[name], kind) for name, kind in fields.items()):
        raise ValueError('wrong field type')
    if event['event'] == 'message' and not re.fullmatch(r'm\d+', event['id']):
        raise ValueError('not a message id')
    if event['event'] == 'own':
        kind, name = event['owner'].split(':', 1)
        if kind == 'until':
            scheduled_at(name)
    return event


class Ledger:
    """Locked view of the append-only event file and everything derived from it."""

    def __init__(self, path, writable):
        raw = b''
        if writable:
            path.parent.mkdir(parents=True, exist_ok=True)
        if writable or path.exists():
            self.file = open(path, 'a+b' if writable else 'rb')
            fcntl.flock(self.file, fcntl.LOCK_EX)
            self.file.seek(0)
            raw = self.file.read()
        self.torn = bool(raw) and not raw.endswith(b'\n')
        self.messages, self.receipts, self.classified = {}, set(), set()
        self.requests, self.damaged, self.deliveries = {}, [], {}
        self.order = 0
        for number, line in enumerate(raw.split(b'\n'), 1):
            if not line.strip():
                continue
            try:
                self.apply(parse_event(line))
            except (ValueError, KeyError, TypeError):
                self.damaged.append(number)
                named = NAMED_REQUEST.search(line)
                if named:
                    self.request(named[1].decode('utf-8', 'replace'), NOW)

    def request(self, request_id, at):
        """The request's record, usable even when the line that described it is lost."""
        return self.requests.setdefault(request_id, {
            'title': '(its ledger line is damaged)', 'body': '', 'state': None,
            'since': at, 'moved': at, 'owner': None, 'closed': False})

    def apply(self, event):
        kind, at = event['event'], event['at']
        self.order += 1
        if kind == 'message':
            self.messages[event['id']] = {**event, 'order': self.order}
        elif kind == 'delivered':
            self.deliveries[event['id']] = event
        elif kind == 'injected':
            self.receipts.update(event['ids'])
        elif kind == 'classified':
            self.classified.add(event['id'])
            if event['as'] == 'request':
                for request_id in event['refs']:
                    self.request(request_id, at)
        elif kind in ('seen', 'own', 'progress', 'closed'):
            request = self.request(event['id'], at)
            if kind == 'seen':
                if request['closed']:
                    request.update(since=at, owner=None, closed=False)
                request.update(title=event['title'], body=event['body'], state=event['state'], moved=at)
            elif kind == 'own':
                request.update(owner=event['owner'], moved=at)
            elif kind == 'progress':
                request.update(moved=at)
            else:
                request['closed'] = self.order

    def append(self, kind, **fields):
        event = {'event': kind, 'at': NOW, **fields}
        line = json.dumps(event, ensure_ascii=False).encode('utf-8', 'replace') + b'\n'
        self.file.write(b'\n' + line if self.torn else line)
        self.file.flush()
        os.fsync(self.file.fileno())
        self.torn = False
        self.apply(event)

    def release(self):
        """Let captures proceed while this process does slow work; nothing may be appended after."""
        fcntl.flock(self.file, fcntl.LOCK_UN)

    def next_message_id(self):
        # Damaged lines may have held ids, so count them as used.
        return f'm{max([int(i[1:]) for i in self.messages], default=0) + len(self.damaged) + 1}'

    def unclassified(self):
        return [m for i, m in self.messages.items() if i not in self.classified]

    def unreceipted(self):
        return [i for i in self.deliveries if i not in self.receipts]


def backlog_requests():
    """The req- items in the backlog file: id -> title, body, state."""
    items, state, current = {}, None, None
    if not BACKLOG.exists():
        return items
    for line in BACKLOG.read_text(encoding='utf-8', errors='replace').splitlines():
        if line.startswith('## '):
            state, current = line[3:].strip(), None
        elif line[:1] in ('-', '*'):
            match = ITEM.match(line)
            current = {'title': match[2], 'body': [], 'state': state} if match else None
            if match:
                items[match[1]] = current
        elif current is not None and line.strip():
            current['body'].append(line.strip())
    return {i: {**item, 'body': '\n'.join(item['body'])} for i, item in items.items()}


def open_requests(ledger, record):
    """Requests still owed. With record, changes are written to the ledger first."""
    listed = {i: item for i, item in backlog_requests().items() if item['state'] in OPEN_STATES}
    for request_id, item in listed.items():
        known = ledger.requests.get(request_id)
        if known and not known['closed'] and all(known.get(k) == item[k] for k in item):
            continue
        event = {'id': request_id, **item}
        if record:
            ledger.append('seen', **event)
        else:
            ledger.apply({'event': 'seen', 'at': NOW, **event})
    owed = {i: {**r, 'listed': i in listed} for i, r in ledger.requests.items() if not r['closed']}
    if record:
        if owed:
            OPEN_MARKER.touch()
        else:
            OPEN_MARKER.unlink(missing_ok=True)
    return owed


def owner_of(request_id, request):
    if request['owner']:
        return request['owner']
    return f'task:{request_id}' if (STATE / f'{request_id}.meta').exists() else None


def live_owners(owners):
    script = r'''
. "$1/fm-backend.sh"
. "$1/fm-pr-lib.sh"
. "$1/fm-check-lib.sh"
. "$1/fm-x-lib.sh"
code=$1; state=$2; shift 2
for owner; do
  kind=${owner%%:*}; name=${owner#*:}
  case "$kind" in
    task)
      meta="$state/$name.meta"
      [ -f "$meta" ] || continue
      window=$(fm_meta_get "$meta" window)
      target=$(fm_backend_target_of_meta "$meta")
      [ -n "${target:-$window}" ] || continue
      [ "$(fm_backend_agent_state "$(fm_backend_of_meta "$meta")" "${target:-$window}" </dev/null)" = alive ] || continue
      ;;
    check)
      if [ "$name" = x-watch ]; then
        fmx_poll_shim_valid "$state/$name.check.sh" "$FM_HOME" "$FM_ROOT" \
          && [ -f "$FM_ROOT/bin/fm-x-poll.sh" ] && [ ! -L "$FM_ROOT/bin/fm-x-poll.sh" ] || continue
      elif ! fm_pr_poll_snapshot_capture "$state" "$name" "$code/fm-pr-poll.sh" \
        && ! fm_custom_check_registered "$state" "$name"; then
        continue
      fi
      ;;
    *) continue ;;
  esac
  printf '%s\n' "$owner"
done'''
    if not owners:
        return set()
    command = ['bash', '-c', script, '_', str(BIN), str(STATE), *sorted(owners)]
    try:
        out = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=PROBE_SECS).stdout
    except subprocess.TimeoutExpired as error:
        out = error.stdout or b''
    return set(out.decode().split())


def stale(ledger):
    owed = open_requests(ledger, record=True)
    owners = {i: (owner_of(i, r) or ':').split(':', 1) for i, r in owed.items()}
    ledger.release()
    live = live_owners({f'{kind}:{name}' for kind, name in owners.values() if kind in ('task', 'check')})
    reasons = []
    for request_id, request in owed.items():
        kind, name = owners[request_id]
        owned = scheduled_at(name) > NOW if kind == 'until' else f'{kind}:{name}' in live
        moved = request['moved']
        status = STATE / f'{name}.status'
        if kind == 'task' and status.exists():
            moved = max(moved, status.stat().st_mtime)
        why = [] if owned else ['no live owner']
        if NOW - moved >= STALE_SECS:
            why.append(f'no progress for {int(NOW - moved) // 3600}h')
        if not request['listed']:
            why.append('left the backlog without a report')
        if why:
            reasons.append(f'{request_id} ({", ".join(why)})')
    if reasons:
        print('captain requests need action now: ' + '; '.join(reasons)
              + ' - act, then record it with bin/fm-request.sh own, progress or close')


def indent(text):
    return '\n'.join('  ' + line for line in text.splitlines())


def requests_text(owed):
    if not owed:
        return ''
    lines = [f'OPEN CAPTAIN REQUESTS ({len(owed)}) - each stays open until he is told the outcome']
    for request_id, request in owed.items():
        flag = '' if request['listed'] else ' | LEFT THE BACKLOG WITHOUT A REPORT'
        lines.append(f'- {request_id} - {request["title"]}\n  owner: {owner_of(request_id, request) or "NONE"}'
                     f' | age: {int(NOW - request["since"]) // 3600}h{flag}')
        if request['body']:
            lines.append(indent(request['body']))
    return '\n'.join(lines)


def messages_text(ledger):
    lines = [f'DAMAGED LEDGER: line {n} of {DATA}/captain-messages.jsonl is unreadable; a captain message may be lost'
             for n in ledger.damaged]
    pending = ledger.unclassified()
    if pending:
        lines.append(f'UNCLASSIFIED CAPTAIN MESSAGES ({len(pending)}) - the turn cannot end until each is classified')
        for message in pending:
            when = datetime.datetime.fromtimestamp(message['at']).strftime('%Y-%m-%d %H:%M')
            lines.append(f'- {message["id"]} ({when}):\n{indent(message["text"])}')
        lines.append('Run bin/fm-request.sh classify <m-id> request <req-id>... | question | discussion | decision <path>.'
                     '\nA request needs its req- backlog item first, with his words and the date in the note.')
    return '\n'.join(lines)


def guard(ledger):
    owed = open_requests(ledger, record=True)
    pending, missed = [m['id'] for m in ledger.unclassified()], ledger.unreceipted()
    if not pending and not missed:
        return 0
    # Also proves the ledger is writable: a ledger that cannot record a
    # classification must not trap the session in refusals.
    ledger.append('refused', ids=sorted(set(pending + missed)))
    parts = ['TURN CANNOT END YET - captain request tracking (bin/fm-request.sh --help)']
    if missed:
        ledger.append('injected', ids=missed)
        parts.append('The open requests were not shown to you before you answered. Read them now and correct your answer if they change it.')
    parts += [requests_text(owed), messages_text(ledger)]
    print('\n'.join(p for p in parts if p), file=sys.stderr)
    return 2


def classify(ledger, message_id, kind, *refs):
    if message_id not in ledger.messages:
        raise Refused(f'no captain message {message_id}; see fm-request.sh list')
    if kind == 'request':
        # A request closed before the message came cannot be what it asks for.
        owed = open_requests(ledger, record=True)
        asked = ledger.messages[message_id]['order']
        missing = [r for r in refs if r not in owed and ledger.requests.get(r, {}).get('closed', 0) <= asked]
        if missing or not refs:
            raise Refused(f'a request needs an open req- backlog item, or one closed since the message; not valid: {" ".join(missing) or "(none given)"}')
    elif kind == 'decision':
        if len(refs) != 1 or not (HOME / refs[0]).is_file():
            raise Refused('a decision needs the path of the file that records it')
    elif kind not in ('question', 'discussion') or refs:
        raise Refused('classify as: request <req-id>... | question | discussion | decision <path>')
    ledger.append('classified', **{'id': message_id, 'as': kind, 'refs': list(refs)})


def require_open(ledger, request_id):
    if request_id not in open_requests(ledger, record=True):
        raise Refused(f'{request_id} is not an open request')


def own(ledger, request_id, owner):
    require_open(ledger, request_id)
    kind, _, name = owner.partition(':')
    if kind == 'until':
        try:
            scheduled_at(name)
        except ValueError:
            raise Refused('until: needs a local time as YYYY-MM-DDTHH:MM') from None
    elif owner not in live_owners({owner}):
        raise Refused('an owner is task:<live worker>, check:<registered check> or until:<time>')
    ledger.append('own', id=request_id, owner=owner)


def progress(ledger, request_id, note):
    require_open(ledger, request_id)
    if not note.strip():
        raise Refused('say what moved')
    ledger.append('progress', id=request_id, note=note)


def close(ledger, request_id, flag, reported):
    require_open(ledger, request_id)
    if flag != '--reported' or not reported.strip():
        raise Refused('close needs --reported "<what the captain was told>"')
    if backlog_requests().get(request_id, {}).get('state') in OPEN_STATES:
        available = subprocess.run(['bash', '-c', '. "$1/fm-tasks-axi-lib.sh"; fm_tasks_axi_backend_available "$2"',
                                    '_', str(BIN), str(CONFIG)]).returncode == 0
        when = datetime.datetime.fromtimestamp(NOW).strftime('%Y-%m-%d %H:%M')
        note = f'Reported to the captain {when}: {reported}'
        if not available:
            raise Refused(f'move {request_id} to Done in {BACKLOG} with this note, then run close again: {note}')
        done = subprocess.run(['tasks-axi', 'done', request_id, '--file', str(BACKLOG), '--note', note],
                              cwd=HOME, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if done.returncode:
            raise Refused(f'tasks-axi could not close {request_id}: {done.stderr.strip()}')
    ledger.append('closed', id=request_id, reported=reported)
    open_requests(ledger, record=True)


def main(command, *args):
    ledger = Ledger(DATA / 'captain-messages.jsonl', writable=command not in ('open', 'list'))
    if command == 'capture':
        message_id = ledger.next_message_id()
        ledger.append('message', id=message_id, text=sys.stdin.buffer.read().decode('utf-8', 'replace'))
        print(message_id)
    elif command == 'inject':
        if len(args) != 1:
            raise Refused('inject needs a delivery id')
        decisions = subprocess.run([str(BIN / 'fm-decision-inbox.sh'), 'context'], capture_output=True, text=True)
        parts = [requests_text(open_requests(ledger, record=True)), messages_text(ledger), decisions.stdout, decisions.stderr]
        print('\n'.join([args[0], *filter(None, parts)]) if any(parts) else args[0] + '\nNo open captain requests.')
    elif command == 'delivered':
        if len(args) != 1:
            raise Refused('delivered needs a delivery id')
        ledger.append('delivered', id=args[0], text=sys.stdin.buffer.read().decode('utf-8', 'replace'))
    elif command == 'receipt':
        ledger.append('injected', ids=list(args))
    elif command in ('open', 'list'):
        text = requests_text(open_requests(ledger, record=False)) if command == 'open' else messages_text(ledger)
        if text:
            print(text)
    elif command == 'guard':
        return guard(ledger)
    else:
        action = {'stale': stale, 'classify': classify, 'own': own, 'progress': progress, 'close': close}[command]
        try:
            inspect.signature(action).bind(ledger, *args)
        except TypeError:
            raise Refused(f'wrong arguments for {command}; see fm-request.sh --help') from None
        action(ledger, *args)
    return 0


if __name__ == '__main__':
    COMMAND = sys.argv[5]
    try:
        sys.exit(main(*sys.argv[5:]))
    except Refused as error:
        sys.exit(f'fm-request: {error}')
    except OSError as error:
        print(f'CAPTAIN REQUEST TRACKING IS OFF: {error}. Tell the captain and repair it now.',
              file=sys.stdout if COMMAND in ('stale', 'open') else sys.stderr)
        sys.exit(3)

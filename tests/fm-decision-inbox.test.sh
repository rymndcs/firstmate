#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
TASK_TMP=$(fm_test_tmproot fm-decision-inbox)
FM_TEST_CLEANUP_DIRS+=("$TASK_TMP")
trap fm_test_cleanup EXIT
export INBOX_TEST_ROOT="$ROOT" INBOX_TEST_TMP="$TASK_TMP"
python3 - <<'PY'
import html
import json
import os
from pathlib import Path
import shutil
import subprocess

root, tmp = map(Path, (os.environ['INBOX_TEST_ROOT'], os.environ['INBOX_TEST_TMP']))
home = tmp / 'primary'
home.mkdir()
subprocess.run(['git', 'init', '-q', str(home)], check=True)
shutil.copytree(root / 'bin', home / 'bin')
(home / 'AGENTS.md').touch()
(home / 'state').mkdir()
(home / 'data/lavish/decisions').mkdir(parents=True)
(home / 'config').mkdir()
(home / 'data/backlog.md').write_text('## In flight\n- [ ] alpha - Alpha scope (repo: thanos)\n\n## Queued\n\n## Done\n')
(home / 'state/alpha.meta').write_text('project=projects/thanos\nkind=ship\nmode=no-mistakes\nyolo=off\n')
(home / 'state/alpha.status').write_text('needs-decision [key=scope]: Should I keep A or B?\nworking: unrelated progress\n')
env = {**os.environ, 'FM_HOME': str(home), 'FM_ROOT_OVERRIDE': str(home), 'FM_STATE_OVERRIDE': str(home / 'state'), 'FM_DATA_OVERRIDE': str(home / 'data')}

def run(script='fm-decision-inbox.sh', args=('guard',), stdin=''):
    return subprocess.run(['bash', str(home / 'bin' / script), *args], input=stdin, text=True, env=env, capture_output=True)

def check(code, why, script='fm-decision-inbox.sh', args=('guard',), stdin=''):
    result = run(script, args, stdin)
    assert result.returncode == code, (why, result.returncode, result.stdout, result.stderr)
    return result.stdout + result.stderr

def cards(key='scope', answered=False, rendered=True, stale=False):
    question = {'task': 'alpha', 'key': key, 'id': 'Q1', 'title': 'Keep A or B?', 'context': '<p>A keeps the field. B removes it.</p>', 'options': [{'value': 'A', 'label': 'Keep', 'detail': 'Keeps the field', 'recommended': True}, {'value': 'B', 'label': 'Remove', 'detail': 'Removes the field'}], 'answer': 'A' if answered else ''}
    (home / 'data/lavish/decisions/inbox.json').write_text(json.dumps({'Thanos': [question]}))
    meta = html.escape(json.dumps({'project': 'Thanos', 'question': 'Q1', 'task': 'alpha', 'key': key}), quote=True)
    body = 'Old question' if stale else question['title'] + question['context'] + ''.join(o['value'] + o['label'] + o['detail'] for o in question['options'])
    (home / 'data/lavish/decisions/inbox.html').write_text(f'<form class="decision" data-meta="{meta}">{body}</form>' if rendered else '<main>No open questions.</main>')

assert (root / 'bin/fm-decision-inbox.sh').is_file(), 'the blocking decision inbox guard is missing'
assert 'scope' in check(2, 'a wait without a card ended the turn')
assert 'scope' in check(2, 'repeated stop waived the card', 'fm-turnend-guard.sh', ('--omp',), '{"stop_hook_active":true}')
context = check(0, 'context failed', args=('context',))
assert 'Should I keep A or B?' in context and 'MISSING' in context
cards(rendered=False)
check(2, 'JSON-only card counted as rendered')
cards(key='another')
check(2, 'wrong key card counted')
cards(answered=True)
check(2, 'answered card counted while worker still waits')
cards(stale=True)
check(2, 'stale rendered contents counted because their metadata matched')
cards()
check(0, 'a matching rendered card did not release')
context = check(0, 'card context failed', args=('context',))
assert all(word in context for word in ('Keep A or B?', 'Keeps the field', 'Removes the field', 'recommended'))
injected = check(0, 'reply injection failed', 'fm-request.sh', ('inject', 'reply-1'), 'hello')
assert 'Keep A or B?' in injected
with (home / 'state/alpha.status').open('a') as handle:
    handle.write('resolved [key=scope]: use A\n')
check(0, 'resolved wait still blocked')
assert 'scope' not in check(0, 'resolved context failed', args=('context',))
with (home / 'state/alpha.meta').open('a') as handle:
    handle.write('pr=https://github.com/example/app/pull/12\n')
with (home / 'state/alpha.status').open('a') as handle:
    handle.write('done: PR https://github.com/example/app/pull/12 checks green\n')
assert 'merge-go' in check(2, 'a ready PR approval wait had no card but ended the turn')
with (home / 'state/alpha.meta').open('a') as handle:
    handle.write('yolo=on\n')
check(0, 'autonomous merge work was misreported as a human approval wait')
cards(key='obsolete')
with (home / 'state/alpha.status').open('a') as handle:
    handle.write('needs-decision [key=scope]: Explicit approval still required\n')
assert 'scope' in check(2, 'autonomous posture hid an explicit human question')
with (home / 'state/alpha.status').open('a') as handle:
    handle.write('resolved [key=scope]: answered\ndone: PR ready\n')
with (home / 'state/alpha.meta').open('a') as handle:
    handle.write('yolo=off\n')
cards(key='merge-go')
check(0, 'a ready PR with a rendered go card did not release')
assert 'https://github.com/example/app/pull/12' in check(0, 'go context failed', args=('context',))
(home / 'data/backlog.md').write_text('## In flight\n\n## Queued\n\n## Done\n- [x] alpha - Alpha scope (repo: thanos)\n')
check(0, 'landed work reopened an approval wait')
assert not check(0, 'landed context failed', args=('context',))
print('ok - missing, stale, wrong-key and unrendered cards refuse every stop; complete cards and decisions reach reply context')
PY

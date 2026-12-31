#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
TASK_TMP=$(fm_test_tmproot fm-decision-inbox)
FM_TEST_CLEANUP_DIRS+=("$TASK_TMP")
trap fm_test_cleanup EXIT
export INBOX_TEST_ROOT="$ROOT" INBOX_TEST_TMP="$TASK_TMP" INBOX_TEST_CASE="${1:-all}"
python3 - <<'PY'
import html
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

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
fakebin = tmp / 'fakebin'
fakebin.mkdir()
review = tmp / 'review.json'
review.write_text(json.dumps({'reviewDecision': 'APPROVED'}))
calls = tmp / 'gh-calls'
(fakebin / 'gh').write_text('''#!/usr/bin/env python3
import os
from pathlib import Path
import sys
assert sys.argv[1:3] == ['pr', 'view'] and sys.argv[4:] == ['--json', 'reviewDecision'], sys.argv
assert sys.argv[3] in ('https://github.com/example/app/pull/12', 'https://github.com/example/app/pull/13'), sys.argv
with Path(os.environ['INBOX_GH_CALLS']).open('a') as handle:
    handle.write(sys.argv[3] + '\\n')
print(Path(os.environ['INBOX_REVIEW']).read_text() if sys.argv[3].endswith('/12') else '{"reviewDecision":"APPROVED"}')
if os.environ.get('INBOX_GH_FAIL_URL') == sys.argv[3]:
    print('injected GitHub lookup failure', file=sys.stderr)
    sys.exit(1)
sys.exit(int(os.environ.get('INBOX_GH_EXIT', '0')))
''')
(fakebin / 'gh').chmod(0o755)
env.update(PATH=str(fakebin) + os.pathsep + env['PATH'], INBOX_REVIEW=str(review), INBOX_GH_CALLS=str(calls))

def run(script='fm-decision-inbox.sh', args=('guard',), stdin=''):
    return subprocess.run(['bash', str(home / 'bin' / script), *args], input=stdin, text=True, env=env, capture_output=True)

def check(code, why, script='fm-decision-inbox.sh', args=('guard',), stdin=''):
    result = run(script, args, stdin)
    assert result.returncode == code, (why, result.returncode, result.stdout, result.stderr)
    return result.stdout + result.stderr

def cards(key='scope', answered=False, rendered=True, stale=False):
    question = {'task': 'alpha', 'key': key, 'id': 'Q1', 'title': 'Keep A or B?', 'context': '<p>A keeps the field. B removes it.</p>', 'options': [{'value': 'A', 'label': 'Keep', 'detail': 'Keeps the field', 'recommended': True}, {'value': 'B', 'label': 'Remove', 'detail': 'Removes the field'}], 'answer': 'A' if answered else ''}
    render_cards([question], rendered, stale)

def render_cards(questions, rendered=True, stale=False):
    (home / 'data/lavish/decisions/inbox.json').write_text(json.dumps({'Thanos': questions}))
    forms = []
    for question in questions:
        meta = html.escape(json.dumps({'project': 'Thanos', 'question': question['id'], 'task': question['task'], 'key': question['key']}), quote=True)
        body = 'Old question' if stale else question['title'] + question['context'] + ''.join(o['value'] + o['label'] + o['detail'] for o in question['options'])
        forms.append(f'<form class="decision" data-meta="{meta}">{body}</form>')
    (home / 'data/lavish/decisions/inbox.html').write_text(''.join(forms) if rendered else '<main>No open questions.</main>')

def pr_review():
    meta, status = home / 'state/alpha.meta', home / 'state/alpha.status'
    original_meta, original_status = meta.read_text(), status.read_text()
    meta.write_text(original_meta + 'pr=https://github.com/example/app/pull/12\n')
    status.write_text('done: PR checks green\n')
    (home / 'state/beta.meta').write_text(meta.read_text())
    (home / 'state/beta.status').write_text(status.read_text())
    for decision in ('REVIEW_REQUIRED', 'CHANGES_REQUESTED', 'APPROVED', '', None):
        review.write_text(json.dumps({'reviewDecision': decision}))
        eligible = decision in ('APPROVED', '', None)
        for command in ('guard', 'context'):
            before = calls.read_text() if calls.exists() else ''
            result = run(args=(command,))
            expected = 2 if eligible and command == 'guard' else 0
            assert result.returncode == expected, (decision, command, result.returncode, result.stdout, result.stderr)
            assert ('merge-go' in result.stdout + result.stderr) == eligible, (decision, command, result.stdout, result.stderr)
            assert calls.read_text() == before + 'https://github.com/example/app/pull/12\n', 'ready PR did not use exactly one review lookup'
    env['INBOX_GH_EXIT'] = '1'
    assert 'DECISION INBOX' in check(2, 'a failed review lookup was accepted')
    del env['INBOX_GH_EXIT']
    (home / 'state/beta.meta').unlink()
    (home / 'state/beta.status').unlink()
    before = calls.read_text()
    for yolo, event in (('off', 'working: on it'), ('on', 'done: ready')):
        meta.write_text(original_meta.replace('yolo=off', 'yolo=' + yolo) + 'pr=https://github.com/example/app/pull/12\n')
        status.write_text(f'needs-decision [key=scope]: Which scope?\n{event}\n')
        text = check(2, 'an open question on a PR worker was lost')
        assert 'alpha [key=scope]' in text and 'merge-go' not in text, (yolo, event, text)
    assert calls.read_text() == before, 'a PR that needs no landing approval yet was looked up'
    meta.write_text(original_meta)
    status.write_text(original_status)
    review.write_text(json.dumps({'reviewDecision': 'APPROVED'}))
    print('ok - ready PRs wait for team approval before merge-go; approved and review-free PRs retain guard and reply coverage')

def non_github():
    meta, status = home / 'state/alpha.meta', home / 'state/alpha.status'
    original_meta, original_status = meta.read_text(), status.read_text()
    status.write_text('done: ready\n')
    for url in ('https://gitlab.example.com/g/app/-/merge_requests/7',
                'https://gitlab.com/g/app/-/merge_requests/7',
                'https://other.example.com/g/app/pull/7'):
        meta.write_text(original_meta + 'pr=' + url + '\n')
        cards(key='merge-go')
        before = calls.read_bytes() if calls.exists() else b''
        check(0, 'R1-1: rendered GitLab approval card did not release')
        for script, args, stdin in (('fm-decision-inbox.sh', ('context',), ''),
                                    ('fm-request.sh', ('inject', 'gitlab-reply'), 'hello')):
            text = check(0, 'R1-1: non-GitHub reply failed', script, args, stdin)
            assert all(word in text for word in ('alpha [key=merge-go]', url, 'Keeps the field', 'Removes the field')), text
        (home / 'data/lavish/decisions/inbox.html').unlink()
        assert 'MISSING INBOX CARD' in check(2, 'non-GitHub wait lost card enforcement')
        assert (calls.read_bytes() if calls.exists() else b'') == before, 'R1-1: non-GitHub URL reached gh'
    meta.write_text(original_meta)
    status.write_text(original_status)
    (home / 'data/lavish/decisions/inbox.json').unlink()
    print('ok - R1-1: non-GitHub ready URLs retain guard, reply and card coverage without gh')

def lookup_context():
    bad, good = 'https://github.com/example/app/pull/12', 'https://github.com/example/app/pull/13'
    meta, status = home / 'state/alpha.meta', home / 'state/alpha.status'
    original_meta, original_status = meta.read_text(), status.read_text()
    meta.write_text('project=projects/thanos\nkind=scout\nmode=no-mistakes\nyolo=off\n')
    (home / 'state/beta.meta').write_text(original_meta + 'pr=' + bad + '\n')
    (home / 'state/beta.status').write_text('done: ready\n')
    cards()
    questions = json.loads((home / 'data/lavish/decisions/inbox.json').read_text())['Thanos']
    questions.append({'id': 'Q2', 'task': 'beta', 'key': 'merge-go', 'title': 'Merge GitHub ship?',
                      'context': 'Ready to merge.', 'options': [], 'answer': ''})
    render_cards(questions)
    env['INBOX_GH_FAIL_URL'] = bad
    text = check(0, 'R1-2: request injection failed', 'fm-request.sh', ('inject', 'error-repro'), 'hello')
    assert all(word in text for word in ('Keep A or B?', 'A: Keep', 'B: Remove', 'Keeps the field', 'Removes the field', 'recommended')), ('R1-2: lookup erased unrelated question/options', text)
    assert bad in text and 'review decision could not be read' in text, text
    assert 'beta [key=merge-go]' not in text, text
    (home / 'state/gamma.meta').write_text(original_meta + 'pr=' + good + '\n')
    (home / 'state/gamma.status').write_text('done: ready\n')
    (home / 'state/delta.meta').write_text((home / 'state/beta.meta').read_text())
    (home / 'state/delta.status').write_text('done: duplicate PR\n')
    questions.append({'id': 'Q3', 'task': 'gamma', 'key': 'merge-go', 'title': 'Merge other ship?',
                      'context': 'Other PR ready.', 'options': [], 'answer': ''})
    render_cards(questions)
    for mode in ('exit', 'malformed', 'missing', 'shape'):
        if mode == 'exit':
            env['INBOX_GH_FAIL_URL'] = bad
        else:
            env.pop('INBOX_GH_FAIL_URL', None)
            review.write_text({'malformed': '{broken', 'missing': '{}', 'shape': 'null'}[mode])
        for script, args, stdin in (('fm-decision-inbox.sh', ('context',), ''),
                                    ('fm-decision-inbox.sh', ('guard',), ''),
                                    ('fm-turnend-guard.sh', ('--omp',), '{"stop_hook_active":true}'),
                                    ('fm-request.sh', ('inject', 'error-reply'), 'hello'),
                                    ('fm-request.sh', ('inject', 'operational-error'), '<task-notification>Done</task-notification>')):
            before = calls.read_text().splitlines()
            expected = 0 if script == 'fm-request.sh' else 2
            text = check(expected, 'R1-2: lookup error changed public exit behavior', script, args, stdin)
            assert all(word in text for word in ('alpha [key=scope]', 'Keep A or B?', 'A: Keep', 'B: Remove', 'Keeps the field', 'Removes the field', 'recommended', 'gamma [key=merge-go]', good)), (mode, script, text)
            assert 'beta [key=merge-go]' not in text and 'delta [key=merge-go]' not in text, text
            assert text.count('PR review decision could not be read for ' + bad) == 1, text
            assert sorted(calls.read_text().splitlines()[len(before):]) == [bad, good], ('failed URL not deduplicated', mode, script, calls.read_text())
            if args[0] == 'guard':
                assert 'MISSING INBOX CARD' not in text, text
    (home / '.fm-secondmate-home').write_text('contracts-secondmate\n')
    text = check(0, 'marked-home error context failed', 'fm-request.sh', ('inject', 'marked-error'), 'hello')
    assert 'Keep A or B?' in text and 'Removes the field' in text and bad in text, text
    (home / '.fm-secondmate-home').unlink()
    (home / 'state/beta.status').write_text('needs-decision [key=scope]: Keep deployment scope?\ndone: ready\n')
    backlog = home / 'data/backlog.md'
    original_backlog = backlog.read_text()
    backlog.write_text(original_backlog.replace('## Queued\n', '## Queued\n- [ ] hold-extra - Hold choice (kind: captain, hold-kind: captain, hold: choose retained scope)\n  Origin: alpha\n  Decision key: extra\n'))
    text = check(2, 'same-task and durable waits disappeared', args=('context',))
    assert 'beta [key=scope]' in text and 'Keep deployment scope?' in text and 'alpha [key=extra]' in text, text
    review.write_text(json.dumps({'reviewDecision': 'APPROVED'}))
    text = check(0, 'recovered lookup stayed failed', args=('context',))
    assert 'beta [key=merge-go]' in text and 'delta [key=merge-go]' in text and 'could not be read' not in text, text
    backlog.write_text(original_backlog)
    meta.unlink()
    for task in ('gamma', 'delta'):
        (home / f'state/{task}.meta').unlink()
        (home / f'state/{task}.status').unlink()
    (home / 'state/beta.status').write_text('done: ready\n')
    env['INBOX_GH_FAIL_URL'] = bad
    text = check(2, 'failure-only projection was accepted')
    assert bad in text and 'OPEN QUESTIONS' not in text and '[key=merge-go]' not in text, text
    del env['INBOX_GH_FAIL_URL']
    (home / 'state/beta.meta').unlink()
    (home / 'state/beta.status').unlink()
    meta.write_text(original_meta)
    status.write_text(original_status)
    for name in ('inbox.json', 'inbox.html'):
        (home / 'data/lavish/decisions' / name).unlink()
    print('ok - R1-2: failed PR reads preserve questions/options and unrelated approvals; errors deduplicate and recover')

def reply_paths():
    cards()
    assert run(args=('guard',)).returncode == 0
    operational = run('fm-operational-input.sh', ('encode', 'watcher'), 'Another task finished.').stdout
    assert operational.startswith('\u2063FIRSTMATE_OP: v1 watcher: ')
    for marked, prompt in ((False, operational), (False, '<task-notification>Done</task-notification>'),
                           (True, 'Hello'), (False, 'Hello')):
        marker = home / '.fm-secondmate-home'
        if marked:
            marker.write_text('contracts-secondmate\n')
        else:
            marker.unlink(missing_ok=True)
        before = (home / 'data/captain-messages.jsonl').read_bytes() if (home / 'data/captain-messages.jsonl').exists() else b''
        for script, args, stdin in (('fm-captain-hold-prompt.sh', (), json.dumps({'prompt': prompt})),
                                    ('fm-request.sh', ('inject', 'reply-path'), prompt)):
            result = run(script, args, stdin)
            assert result.returncode == 0, (script, result.stderr)
            assert all(word in result.stdout for word in ('Keep A or B?', 'Keeps the field', 'Removes the field', 'recommended')), ('reply context omitted', marked, prompt, script, result.stdout)
            if args:
                assert result.stdout.splitlines()[0] == 'reply-path', result.stdout
        if marked or prompt != 'Hello':
            for command in (('capture', 'delivered', 'receipt') if marked else ('capture', 'delivered')):
                result = run('fm-request.sh', (command, 'reply-path') if command != 'capture' else (command,), prompt)
                assert result.returncode == 0, result.stderr
            after = (home / 'data/captain-messages.jsonl').read_bytes() if (home / 'data/captain-messages.jsonl').exists() else b''
            assert after == before, 'excluded input changed human request tracking'
    for name in ('data/lavish/decisions/inbox.json', 'data/lavish/decisions/inbox.html', 'data/captain-messages.jsonl'):
        (home / name).unlink(missing_ok=True)
    print('ok - R1-1: Claude and omp preserve full decision context on operational and marked-home replies; excluded input stays uncaptured')

def large_history():
    history_home = tmp / 'large-history'
    for name in ('state', 'data/lavish/decisions', 'config'):
        (history_home / name).mkdir(parents=True)
    (history_home / 'AGENTS.md').touch()
    (history_home / 'bin').symlink_to(home / 'bin', target_is_directory=True)
    subprocess.run(['git', 'init', '-q', str(history_home)], check=True)
    (history_home / 'data/backlog.md').write_text('## In flight\n' + ''.join(f'- [ ] t{i} - task {i} (repo: firstmate)\n' for i in range(20)) + '\n## Queued\n\n## Done\n')
    for i in range(20):
        (history_home / f'state/t{i}.meta').write_text('project=projects/firstmate\nkind=ship\nmode=no-mistakes\nyolo=off\nbackend=codex\n')
        (history_home / f'state/t{i}.status').write_text('working: synthetic realistic status history\n' * 2000)
    with (history_home / 'state/t19.status').open('a') as handle:
        handle.write('needs-decision [key=scope]: Should I keep A or B?\n')
    question = {'id': 'Q1', 'task': 't19', 'key': 'scope', 'title': 'Keep A or B?', 'context': '<p>A keeps it. B removes it.</p>', 'answer': '',
                'options': [{'value': 'A', 'label': 'Keep', 'detail': 'Keeps it', 'recommended': True}, {'value': 'B', 'label': 'Remove', 'detail': 'Removes it'}]}
    inbox = history_home / 'data/lavish/decisions'
    (inbox / 'inbox.json').write_text(json.dumps({'Firstmate': [question]}))
    meta = html.escape(json.dumps({'project': 'Firstmate', 'question': 'Q1', 'task': 't19', 'key': 'scope'}), quote=True)
    (inbox / 'inbox.html').write_text(f'<form data-meta="{meta}">' + question['title'] + question['context'] + ''.join(o['value'] + o['label'] + o['detail'] for o in question['options']) + '</form>')
    profile = tmp / 'history-profile.tsv'
    startup = tmp / 'history-profile.bash'
    startup.write_text("""set -T
trap 'case "$BASH_COMMAND" in status_open_decisions*|status_line_verb*) printf "%s\\t%s\\t%s\\t%s\\n" "${FUNCNAME[0]:-main}" "$BASH_SUBSHELL" "${FUNCNAME[1]:-main}" "${BASH_COMMAND%% *}" >> "$FM_HISTORY_PROFILE" ;; esac' DEBUG
""")
    history_env = {**env, 'FM_HOME': str(history_home), 'FM_ROOT_OVERRIDE': str(history_home), 'FM_STATE_OVERRIDE': str(history_home / 'state'),
                   'FM_DATA_OVERRIDE': str(history_home / 'data'), 'FM_CONFIG_OVERRIDE': str(history_home / 'config'),
                   'BASH_ENV': str(startup), 'FM_HISTORY_PROFILE': str(profile)}
    started = time.monotonic()
    result = subprocess.run(['bash', str(history_home / 'bin/fm-decision-inbox.sh'), 'context'], env=history_env, text=True, capture_output=True)
    elapsed = time.monotonic() - started
    assert result.returncode == 0, result.stderr
    assert all(word in result.stdout for word in ('t19 [key=scope]', 'Should I keep A or B?', 'Keeps it', 'Removes it', 'recommended')), result.stdout
    events = [line.split('\t') for line in profile.read_text().splitlines()]
    folds = [int(depth) for function, depth, parent, invocation in events if function == invocation == 'status_open_decisions']
    parsers = [int(depth) for function, depth, parent, invocation in events if function == invocation == 'status_line_verb' and parent == 'status_open_decisions']
    assert len(folds) == 20 and len(parsers) >= 40000, ('profiler did not observe the complete canonical fold', len(folds), len(parsers))
    subprocess_parsers = sum(depth > min(folds) for depth in parsers)
    print(f'R1-4 observation: tasks=20 history_lines=40000 parser_calls={len(parsers)} parser_subshells={subprocess_parsers} elapsed_s={elapsed:.4f}', flush=True)
    assert subprocess_parsers == 0, ('R1-4: canonical history still forks a parser per line', subprocess_parsers)
    history_env.pop('BASH_ENV')
    started = time.monotonic()
    result = subprocess.run(['bash', str(history_home / 'bin/fm-decision-inbox.sh'), 'guard'], env=history_env, text=True, capture_output=True)
    assert result.returncode == 0, result.stderr
    print(f'R1-4 uninstrumented guard elapsed_s={time.monotonic() - started:.4f}', flush=True)
    print('ok - R1-4: complete 20-by-2000 history projects pending keyed options and matching coverage without per-line parser subprocesses')

def record_state_reads(where):
    """Make this home's worker-state reader log every worker it is asked for."""
    reader = where / 'bin/fm-crew-state.sh'
    reader.rename(where / 'bin/fm-crew-state.real.sh')
    reader.write_text('#!/usr/bin/env bash\nprintf "%s\\n" "$1" >> "$FM_HOME/state-reads"\nexec "$FM_HOME/bin/fm-crew-state.real.sh" "$@"\n')
    reader.chmod(0o755)

def new_home(name):
    where = tmp / name
    for part in ('state', 'data/lavish/decisions', 'config'):
        (where / part).mkdir(parents=True)
    (where / 'AGENTS.md').touch()
    subprocess.run(['git', 'init', '-q', str(where)], check=True)
    shutil.copytree(home / 'bin', where / 'bin')
    record_state_reads(where)
    return where, {**env, 'FM_HOME': str(where), 'FM_ROOT_OVERRIDE': str(where), 'FM_STATE_OVERRIDE': str(where / 'state'),
                   'FM_DATA_OVERRIDE': str(where / 'data'), 'FM_CONFIG_OVERRIDE': str(where / 'config')}

def state_reads():
    """Only workers that can hold a wait are asked for their state, once per check."""
    fleet, fleet_env = new_home('state-reads')
    asked, scratch = fleet / 'state-reads', fleet / 'scratch'
    scratch.mkdir()
    fleet_env['TMPDIR'] = str(scratch)
    resolved = 'needs-decision [key=scope]: Which scope?\nresolved [key=scope]: use A\ndone: PR ready\n'
    pr = 'pr=https://github.com/example/app/pull/12\n'

    def worker(name, meta, status=resolved):
        (fleet / f'state/{name}.meta').write_text(meta)
        (fleet / f'state/{name}.status').write_text(status)

    def backlog(queued='', done=''):
        (fleet / 'data/backlog.md').write_text(f'## In flight\n\n## Queued\n{queued}\n## Done\n{done}')

    def reads(script, *args, code=None, stdin=''):
        asked.unlink(missing_ok=True)
        result = subprocess.run(['bash', str(fleet / 'bin' / script), *args], input=stdin, env=fleet_env, capture_output=True, text=True)
        assert code is None or result.returncode == code, (script, args, result.returncode, result.stdout, result.stderr)
        return sorted(asked.read_text().split()) if asked.exists() else [], result.stdout + result.stderr

    def expect(names, why, waits=()):
        for script, args, code, stdin in (('fm-decision-inbox.sh', ('guard',), 2 if waits else 0, ''),
                                          ('fm-decision-inbox.sh', ('context',), 0, ''),
                                          ('fm-request.sh', ('inject', 'reply'), 0, 'hello')):
            got, text = reads(script, *args, code=code, stdin=stdin)
            assert got == sorted(names), (why, script, args, got)
            assert all(wait in text for wait in waits), (why, script, text)
            assert waits or 'OPEN QUESTIONS' not in text, (why, script, text)
            assert not list(scratch.iterdir()), (why, script, 'left temporary files')

    backlog()
    for i in range(31):
        worker(f'auto{i}', 'kind=ship\nmode=no-mistakes\nyolo=on\n' + pr)
    worker('building', 'kind=ship\nmode=no-mistakes\nyolo=off\n', 'working: building\n')
    worker('stuck', 'kind=ship\nmode=no-mistakes\nyolo=off\n', 'blocked [key=login]: no login\n')
    worker('scout', 'kind=scout\n' + pr)
    worker('mate', 'kind=secondmate\n')
    assert len(list((fleet / 'state').glob('*.meta'))) == 35
    expect([], 'an empty inbox still reads worker states')

    worker('auto3', 'kind=ship\nmode=no-mistakes\nyolo=on\n' + pr, resolved + 'needs-decision [key=scope]: Which scope now?\nworking: unrelated\n')
    worker('mate', 'kind=secondmate\n', 'needs-decision [key=a]: Mate question?\nneeds-decision [key=b]: Second question?\n')
    expect(['auto3', 'mate'], 'open questions decide who is read', ('auto3 [key=scope]: Which scope now?', 'mate [key=a]', 'mate [key=b]'))
    worker('auto3', 'kind=ship\nmode=no-mistakes\nyolo=on\n' + pr)
    worker('mate', 'kind=secondmate\n')

    worker('landing', 'kind=ship\nmode=no-mistakes\nyolo=off\n' + pr)
    worker('old-record', pr, 'done: ready\n')
    worker('status-pr', 'kind=ship\n', 'done: PR https://github.com/example/app/pull/13 ready\n')
    worker('local', 'kind=ship\nmode=local-only\n')
    expect(['landing', 'local', 'old-record', 'status-pr'], 'landing approvals decide who is read',
           tuple(f'{name} [key=merge-go]' for name in ('landing', 'local', 'old-record', 'status-pr')))

    backlog(done=''.join(f'- [x] {name} - landed\n' for name in ('landing', 'local', 'old-record', 'status-pr')))
    expect([], 'landed work is still read')

    hold = '- [ ] hold - Choose scope (kind: captain, hold-kind: captain, hold: choose){}\n  Origin: building\n  Decision key: scope\n'
    backlog(queued=hold.format(''))
    for name in ('landing', 'local', 'old-record', 'status-pr'):
        (fleet / f'state/{name}.meta').unlink()
    expect(['building'], 'an actionable hold decides who is read', ('building [key=scope]: Choose scope: choose',))
    backlog(queued='- a loose note\n' + hold.format('').replace('  Decision key: scope\n', ''))
    expect(['building'], 'a hold without a key line lost its own id', ('building [key=hold]: Choose scope: choose',))
    landed = '- [x] building - landed\n'
    backlog(queued=hold.format(''), done=landed)
    expect([], 'a landed task is still read as the origin of a hold')
    worker('building', 'kind=ship\nmode=no-mistakes\nyolo=off\n', 'needs-decision [key=old]: Old question?\nworking: building\n')
    backlog(done=landed)
    expect([], 'an old question of a landed task is still read')
    worker('building', 'kind=ship\nmode=no-mistakes\nyolo=off\n', 'working: building\n')
    backlog(queued='- [ ] first - Not finished\n' + hold.format(' blocked-by: first'))
    expect([], 'a blocked hold still reads its origin')
    backlog(queued=hold.format(''))
    for jobs in ('0', 'many'):
        fleet_env['FM_SNAPSHOT_TASK_JOBS'] = jobs
        _, text = reads('fm-decision-inbox.sh', 'guard', code=2)
        assert 'FM_SNAPSHOT_TASK_JOBS must be a positive integer' in text, (jobs, text)
    del fleet_env['FM_SNAPSHOT_TASK_JOBS']
    broken = fleet / 'broken'
    broken.mkdir()
    (broken / 'jq').write_text(f'''#!/usr/bin/env bash
case "$*" in *'"origin\\t'*) exit 1 ;; esac
exec {shutil.which('jq')} "$@"
''')
    (broken / 'jq').chmod(0o755)
    working_path = fleet_env['PATH']
    fleet_env['PATH'] = str(broken) + os.pathsep + working_path
    _, text = reads('fm-decision-inbox.sh', 'guard', code=2)
    assert 'pending waits could not be read' in text, ('unreadable hold origins were ignored', text)
    fleet_env['PATH'] = working_path
    (fleet / 'bin/fm-crew-state.sh').write_text('#!/usr/bin/env bash\nkill -9 "$(ps -o ppid= -p "$PPID" | tr -d " ")"\n')
    for jobs in ('1', '40'):
        fleet_env['FM_SNAPSHOT_TASK_JOBS'] = jobs
        _, text = reads('fm-decision-inbox.sh', 'guard', code=2)
        assert 'pending waits could not be read' in text, ('a worker whose read died was dropped', jobs, text)
        assert not list(scratch.iterdir()), 'a failed read left temporary files'
    print('ok - state reads: 35 records with an empty inbox read no worker; each wait reads only its own worker, once')

def no_waits():
    cost, cost_env = new_home('no-waits')
    asked = cost / 'state-reads'
    backlog = cost / 'data/backlog.md'
    backlog.write_text('## In flight\n\n## Queued\n\n## Done\n')
    def invoke(command='guard', expected=0):
        result = subprocess.run([str(cost / 'bin/fm-decision-inbox.sh'), command], env=cost_env, capture_output=True, text=True)
        assert result.returncode == expected, (result.stdout, result.stderr)
        return result.stdout + result.stderr
    cost_env['TMPDIR'] = str(cost / 'absent')
    refused = invoke(expected=2)
    assert 'pending waits could not be read' in refused, 'an unusable temporary folder passed as an empty fleet'
    assert '/empty' not in refused.replace(str(cost), ''), ('the check went on without its temporary folder', refused)
    del cost_env['TMPDIR']
    (cost / 'state/gone.meta').symlink_to('missing-meta')
    invoke()
    invoke('context')
    assert not asked.exists(), 'empty reply/stop still reads worker state'
    backlog.write_text('## In flight\n- [ ] req-alpha - Ordinary request (repo: firstmate)\n  Captain: do this\n\n## Queued\n\n## Done\n')
    meta, status = cost / 'state/alpha.meta', cost / 'state/alpha.status'
    meta.write_text('kind=scout\nproject=projects/firstmate\n')
    status.write_text('working: ordinary progress\n')
    invoke()
    assert not asked.exists(), 'a nonwaiting worker is still read'
    status.write_text('needs-decision [key=scope]: Which scope?\nworking: unrelated progress\n')
    assert 'Which scope?' in invoke(expected=2)
    assert 'scope' in invoke('context')
    meta.unlink(); status.unlink()
    calls = asked.read_text()
    assert not invoke(), 'a deleted question stayed pending'
    assert asked.read_text() == calls, 'deleted candidates were cached'
    for metadata, event in (
        ('kind=ship\npr=https://github.com/example/app/pull/12\n', 'done: ready\n'),
        ('kind=ship\n', 'done: PR https://github.com/example/app/pull/12 ready\n'),
        ('kind=ship\nmode=local-only\n', 'done: ready\n'),
    ):
        meta.write_text(metadata); status.write_text(event)
        assert 'merge-go' in invoke(expected=2)
    meta.unlink(); status.unlink()
    backlog.write_text('## In flight\n\n## Queued\n- [ ] hold-scope - Choose scope (kind: captain, hold-kind: captain, hold: shelved until I ask)\n  Origin: alpha\n  Decision key: scope\n\n## Done\n')
    assert not invoke(), 'shelved hold with no live origin blocked the turn'
    assert not invoke('context'), 'shelved hold with no live origin reached reply context'
    meta.write_text('kind=scout\nproject=projects/firstmate\n')
    status.write_text('working: resumed work\n')
    assert 'scope' in invoke(expected=2)
    status.write_text('needs-decision [key=live-choice]: Which live choice?\n')
    live_waits = invoke(expected=2)
    assert 'alpha [key=live-choice]' in live_waits and 'alpha [key=scope]' in live_waits, live_waits
    meta.unlink()
    assert not invoke(), 'stale status revived a shelved hold without live metadata'
    assert not invoke('context'), 'stale status revived a shelved question in replies'
    backlog.write_text('## In flight\n\n## Queued\n- [ ] hold-scope - Choose scope (kind: captain, hold-kind: captain, hold: choose a scope)\n  Origin: alpha\n  Decision key: scope\n\n## Done\n')
    assert not invoke(), 'backlog-only hold blocked the turn'
    assert not invoke('context'), 'backlog-only hold reached reply context'
    status.unlink()
    backlog.write_text('## In flight\n\n## Queued\n\n## Done\n')
    meta.mkdir()
    assert not invoke(), 'an unreadable record invented a wait'
    (cost / 'bin/fm-fleet-snapshot.sh').write_text("#!/usr/bin/env bash\ncat <<'JSON'\n" + json.dumps({"backlog":{"records":[]}, "tasks":[]}) + "\nJSON\necho 'injected snapshot failure' >&2\nexit 1\n")
    assert 'DECISION INBOX' in invoke('context', 2)
    backlog.write_text('## In flight\n- [ ] req-alpha - Ordinary request\n\n## Queued\n\n## Done\n')
    injected = subprocess.run([str(cost / 'bin/fm-request.sh'), 'inject', 'failed-view'], input='hello', env=cost_env, capture_output=True, text=True)
    assert injected.returncode == 0, injected.stderr
    assert injected.stdout.splitlines()[0] == 'failed-view' and 'req-alpha' in injected.stdout and 'DECISION INBOX' in injected.stdout, injected.stdout
    print('ok - empty/nonwaiting stops read no worker; fresh keyed questions, PRs, local branches, holds and source failures keep canonical enforcement')

selected = os.environ['INBOX_TEST_CASE']
assert selected in ('all', 'reply-paths', 'large-history', 'no-waits', 'state-reads', 'pr-review', 'non-github', 'lookup-context'), selected
if selected in ('all', 'lookup-context'):
    lookup_context()
if selected == 'lookup-context':
    sys.exit(0)
if selected in ('all', 'non-github'):
    non_github()
if selected == 'non-github':
    sys.exit(0)
if selected in ('all', 'pr-review'):
    pr_review()
if selected == 'pr-review':
    sys.exit(0)
if selected in ('all', 'state-reads'):
    state_reads()
if selected == 'state-reads':
    sys.exit(0)
if selected in ('all', 'no-waits'):
    no_waits()
if selected == 'no-waits':
    sys.exit(0)
if selected in ('all', 'reply-paths'):
    reply_paths()
if selected == 'reply-paths':
    sys.exit(0)
if selected in ('all', 'large-history'):
    large_history()
if selected == 'large-history':
    sys.exit(0)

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

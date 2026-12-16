#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
TASK_TMP=$(fm_test_tmproot fm-rules-read)
FM_TEST_CLEANUP_DIRS+=("$TASK_TMP")
trap fm_test_cleanup EXIT
export RULES_TEST_ROOT="$ROOT" RULES_TEST_TMP="$TASK_TMP" RULES_TEST_CASE="${1:-all}"
python3 - <<'PY'
import json
import os
from pathlib import Path
import subprocess
import shutil
import sys
import shlex

root, tmp = map(Path, (os.environ['RULES_TEST_ROOT'], os.environ['RULES_TEST_TMP']))
home = tmp / 'primary'
home.mkdir()
subprocess.run(['git', 'init', '-q', str(home)], check=True)
(home / 'AGENTS.md').touch()
(home / 'bin').mkdir()
shutil.copytree(root / 'bin', home / 'bin', dirs_exist_ok=True)
(home / 'state').mkdir()
(home / 'data').mkdir()
global_home = tmp / 'user'
always = global_home / '.claude/rules/always'
always.mkdir(parents=True)
files = [home / 'data/captain.md', home / 'data/learnings.md', home / 'CLAUDE.local.md', always / '01-testing.md']
for path in files:
    path.write_text(f'All of {path.name}: café ✓\nLast word.\n')
mapping = always / '13-project-rules.md'
mapping.write_text('| Project | Rules file |\n|---|---|\n| Thanos (advisorfirst/thanos, help-center) | `' + str(home / 'data/thanos-rules.md') + '` |\n| WMS (rymndcs/racingr-wms and its gems) | `' + str(home / 'data/wms-rules.md') + '` |\n| Frigg / Friday (rymndcs/friday) | `' + str(home / 'data/friday-rules.md') + '` |\n')
files.append(mapping)
for name in ('thanos', 'wms', 'friday'):
    (home / f'data/{name}-rules.md').write_text(f'{name}: every word\n')
(home / 'state/alpha.meta').write_text('project=projects/thanos\nwindow=s:fm-alpha\n')
(home / 'state/alpha.status').write_text('needs-decision [key=scope]: Which scope?\n')
env = {**os.environ, 'FM_RULES_ALWAYS_OVERRIDE': str(always), 'FM_HOME': str(home), 'FM_ROOT_OVERRIDE': str(home), 'FM_STATE_OVERRIDE': str(home / 'state'), 'FM_DATA_OVERRIDE': str(home / 'data')}
guard = home / 'bin/fm-rules-read-pretool-check.sh'
counter = 0

def call(tool='Bash', inputs=None, phase='PreToolUse', response=None, session='one', **extra):
    global counter
    counter += 1
    payload = {'hook_event_name': phase, 'tool_name': tool, 'tool_input': inputs or {}, 'session_id': session, 'tool_use_id': f'c{counter}', 'cwd': str(home), **extra}
    if response is not None:
        payload['tool_response'] = response
    return subprocess.run(['bash', str(guard), '--claude'], input=json.dumps(payload), env=env, text=True, capture_output=True)

def check(result, code, reason):
    assert result.returncode == code, (reason, result.returncode, result.stdout, result.stderr)
    if code == 0:
        assert not result.stdout and not result.stderr, (reason, result.stdout, result.stderr)

def read(paths, session='one', partial=False, failed=False, mutate=None, range_arg=False):
    global counter
    paths = list(paths)
    text = ''.join(path.read_text() for path in paths)
    inputs = {'command': 'cat ' + ' '.join("'" + str(p) + "'" for p in paths)}
    if range_arg:
        inputs = {'file_path': str(paths[0]), 'offset': 1, 'limit': 5000}
    tool = 'Read' if range_arg else 'Bash'
    call(tool, inputs, session=session)
    identity = f'c{counter}'
    if mutate:
        mutate()
    response = {'stdout': text[:-5] if partial else text, 'stderr': '', 'interrupted': failed}
    call(tool, inputs, 'PostToolUse', response, session=session, tool_use_id=identity)

def cross_home():
    global env
    saved_env = env
    saved_meta = (home / 'state/alpha.meta').read_bytes()
    saved_captain = (home / 'data/captain.md').read_bytes()
    env = {key: value for key, value in env.items() if key not in ('FM_ROOT_OVERRIDE', 'FM_STATE_OVERRIDE', 'FM_DATA_OVERRIDE')}
    target = tmp / 'secondmate'
    (target / 'state').mkdir(parents=True)
    (target / 'data').mkdir()
    for name in ('data/captain.md', 'data/learnings.md', 'CLAUDE.local.md'):
        (target / name).write_text('secondmate ' + name + '\n')
    (home / 'state/alpha.meta').write_text('project=firstmate\n')
    (target / 'state/alpha.meta').write_text('project=projects/thanos\nwindow=s:fm-alpha\n')
    (target / 'state/alpha.status').write_text('needs-decision [key=scope]: target scope\n')
    try:
        commands = [f'FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue',
                    f'env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh fm-alpha continue',
                    f'command env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh s:fm-alpha continue',
                    f'exec env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue',
                    f'timeout 2 env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue',
                    f'timeout --signal=TERM 2 env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue',
                    f'exec -a FM_HOME=/ignored env FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue']
        read(files, session='route')
        denied = call(inputs={'command': commands[0]}, session='route')
        check(denied, 2, 'R1-2: primary-only receipts authorized the target-home send')
        assert str(home / 'data/thanos-rules.md') in denied.stderr, denied.stderr
        assert str(target / 'data/captain.md') in denied.stderr, denied.stderr
        required = files + [target / name for name in ('data/captain.md', 'data/learnings.md', 'CLAUDE.local.md')] + [home / 'data/thanos-rules.md']
        read(required, session='route')
        (home / 'data/captain.md').write_text('Unrelated outer rules changed after target reads\n')
        for command in commands:
            check(call(inputs={'command': command}, session='route'), 0, 'literal wrapper route did not release')
        (home / 'data/captain.md').write_bytes(saved_captain)
        (home / 'state/alpha.status').write_text('working: unrelated outer task changed\n')
        check(call(inputs={'command': commands[0]}, session='route'), 0, 'same-named outer task invalidated target receipts')
        (target / 'state/alpha.status').write_text('needs-decision [key=scope]: changed target event\n')
        check(call(inputs={'command': commands[0]}, session='route'), 2, 'target event did not invalidate receipts')
        read(required, session='route')
        check(call(inputs={'command': commands[0]}, session='route'), 0, 'target reread did not release')
        (target / 'state/alpha.status').unlink()
        check(call(inputs={'command': commands[0]}, session='route'), 2, 'deleted target event did not invalidate receipts')
        for command in ('FM_HOME="$OTHER_HOME" bin/fm-send.sh alpha continue',
                        f'bash -c {shlex.quote(commands[0])}',
                        'env -u FM_HOME bin/fm-send.sh alpha continue',
                        f'env -i FM_HOME={shlex.quote(str(target))} bin/fm-send.sh alpha continue',
                        f'({commands[0]})',
                        f'env -S {shlex.quote(commands[0])}'):
            check(call(inputs={'command': command}, session='route'), 2, 'unresolved routing authorized a send')
        env['FM_STATE_OVERRIDE'] = str(home / 'state')
        env['FM_DATA_OVERRIDE'] = str(home / 'data')
        empty = f'FM_HOME={shlex.quote(str(target))} FM_STATE_OVERRIDE= FM_DATA_OVERRIDE= bin/fm-send.sh alpha continue'
        check(call(inputs={'command': empty}, session='route'), 2, 'empty overrides reused inherited outer paths')
        read(required, session='route')
        check(call(inputs={'command': empty}, session='route'), 0, 'empty overrides did not use target defaults')
        overrides = f'FM_HOME={shlex.quote(str(target))} FM_STATE_OVERRIDE={shlex.quote(str(home / "state"))} FM_DATA_OVERRIDE={shlex.quote(str(home / "data"))} bin/fm-send.sh alpha continue'
        read(required, session='override')
        check(call(inputs={'command': overrides}, session='override'), 0, 'explicit state/data routing was ignored')
        print('ok - R1-2: cross-home sends require target rules and current target events through literal wrappers; ambiguous routing refuses')
    finally:
        env = saved_env
        (home / 'data/captain.md').write_bytes(saved_captain)
        (home / 'state/alpha.meta').write_bytes(saved_meta)
        (home / 'state/alpha.status').write_text('needs-decision [key=scope]: Which scope?\n')

def mixed_batch():
    commands = ['bin/fm-spawn.sh alpha=projects/thanos beta=projects/custom-project --scout --captain-pick claude --harness claude',
                'bin/fm-spawn.sh beta=projects/custom-project alpha=projects/thanos --scout --captain-pick claude --harness claude']
    required = files + [home / 'data/thanos-rules.md']
    read(required, session='batch')
    result = call(inputs={'command': commands[0]}, session='batch')
    check(result, 2, 'R1-3: known project suppressed unknown-project fallback')
    assert all(str(home / f'data/{name}-rules.md') in result.stderr for name in ('wms', 'friday')), result.stderr
    for command in commands[1:] + ['bin/fm-spawn.sh beta=projects/custom-project --scout --captain-pick claude --harness claude']:
        check(call(inputs={'command': command}, session='batch'), 2, 'unknown project lost conservative rules')
    for command in ('bin/fm-spawn.sh alpha=projects/thanos beta=projects/firstmate --scout --captain-pick claude --harness claude',
                    'bin/fm-spawn.sh alpha=projects/thanos beta=projects/help-center --scout --captain-pick claude --harness claude'):
        check(call(inputs={'command': command}, session='batch'), 0, 'firstmate exemption or mapped aliases changed')
    read([home / f'data/{name}-rules.md' for name in ('wms', 'friday')], session='batch')
    for command in commands:
        check(call(inputs={'command': command}, session='batch'), 0, 'complete mixed-batch reads did not release')
    print('ok - R1-3: each mixed-batch subject resolves its fallback before unioning; aliases and firstmate exemption remain')

def documented_subjects():
    session = 'documented-subjects'
    paths = [home / f'state/{task}.status' for task in ('alpha', 'beta', 'sm', 'decoy')]
    saved = {path: path.read_bytes() if path.exists() else None for path in paths}
    batch = 'bin/fm-spawn.sh alpha=projects/firstmate --scout --captain-pick claude --harness claude'
    brief = 'bin/fm-brief.sh sm --secondmate --no-projects'
    spawn = 'bin/fm-spawn.sh sm --secondmate --harness claude'
    try:
        for path in paths:
            path.write_text('working: synthetic subject event\n')
        check(call(inputs={'command': batch}, session=session), 2, 'unread batch must remain protected')
        read(files, session=session)
        failures = []
        for command in (batch, brief, spawn):
            result = call(inputs={'command': command}, session=session)
            if result.returncode != 0 or result.stdout or result.stderr:
                failures.append((command, result.returncode, result.stdout, result.stderr))
        assert not failures, ('R5-1: documented batch/secondmate forms treated options as projects', failures)
        secondmate_home = shlex.quote(str(tmp / 'seeded home'))
        commands = [
            'bin/fm-spawn.sh --harness claude alpha=projects/firstmate --scout beta=projects/ai-workspace --captain-pick=claude --project-pin-override decoy=projects/wms',
            'bin/fm-spawn.sh --model model=chosen alpha projects/firstmate --scout --captain-pick claude/model=chosen --harness=claude --effort=high --backend tmux',
            "bin/fm-spawn.sh alpha projects/firstmate 'claude --model model=chosen' --scout --captain-pick claude/model=chosen",
            'bin/fm-spawn.sh alpha projects/firstmate --mode=direct-PR --yolo off --captain-pick claude --harness claude --fm-batch-child=123',
            'bin/fm-brief.sh --scout alpha firstmate --herdr-lab',
            'bin/fm-brief.sh --mode direct-PR alpha --checks targeted firstmate --branch decoy=projects/wms',
            'bin/fm-brief.sh alpha firstmate --mode=direct-PR --checks=targeted --branch=decoy=projects/wms',
            f'bin/fm-spawn.sh sm {secondmate_home} --secondmate --harness=claude --backend herdr --traceparent 00-0123456789abcdef0123456789abcdef-0123456789abcdef-01',
            f'bin/fm-spawn.sh sm {secondmate_home} --secondmate',
            'bin/fm-spawn.sh sm claude --secondmate',
            f"bin/fm-spawn.sh sm {secondmate_home} 'claude --model model=chosen' --secondmate",
            'bin/fm-brief.sh sm --secondmate firstmate ai-workspace',
        ]
        for command in commands:
            check(call(inputs={'command': command}, session=session), 0, f'documented subjects did not release: {command}')
        (home / 'state/decoy.status').write_text('working: an option value is not a task\n')
        for command in (commands[0], commands[5], batch, spawn):
            check(call(inputs={'command': command}, session=session), 0, 'an option value or unrelated event became a task subject')
        for task, command in (('alpha', batch), ('sm', spawn)):
            (home / f'state/{task}.status').write_text('needs-decision: a newer target event\n')
            check(call(inputs={'command': command}, session=session), 2, 'a parsed target event did not invalidate receipts')
            read(files, session=session)
            check(call(inputs={'command': command}, session=session), 0, 'current target reads did not release')
        listed = 'bin/fm-brief.sh sm --secondmate firstmate help-center'
        result = call(inputs={'command': listed}, session=session)
        check(result, 2, 'a secondmate project list lost its mapped rules')
        assert str(home / 'data/thanos-rules.md') in result.stderr, result.stderr
        read([home / 'data/thanos-rules.md'], session=session)
        check(call(inputs={'command': listed}, session=session), 0, 'complete mapped secondmate reads did not release')
        for target in ('alpha', 'fm-alpha', 's:fm-alpha'):
            check(call(inputs={'command': f'bin/fm-send.sh {target} decoy=projects/wms --key Enter'}, session=session), 0, 'send message bytes became subjects')
        unknown = 'bin/fm-brief.sh sm --secondmate firstmate custom-project'
        result = call(inputs={'command': unknown}, session=session)
        check(result, 2, 'an unknown listed project lost conservative fallback')
        assert all(str(home / f'data/{name}-rules.md') in result.stderr for name in ('wms', 'friday')), result.stderr
        read([home / f'data/{name}-rules.md' for name in ('wms', 'friday')], session=session)
        check(call(inputs={'command': unknown}, session=session), 0, 'complete unknown-project reads did not release')
        print('ok - R5-1: documented single/batch/secondmate/send grammars select only real projects and target events')
    finally:
        for path, raw in saved.items():
            if raw is None:
                path.unlink(missing_ok=True)
            else:
                path.write_bytes(raw)

selected = os.environ['RULES_TEST_CASE']
assert selected in ('all', 'cross-home', 'mixed-batch', 'documented-subjects'), selected
if selected in ('all', 'documented-subjects'):
    documented_subjects()
if selected == 'documented-subjects':
    sys.exit(0)
if selected in ('all', 'cross-home'):
    cross_home()
if selected == 'cross-home':
    sys.exit(0)
if selected in ('all', 'mixed-batch'):
    mixed_batch()
if selected == 'mixed-batch':
    sys.exit(0)

assert guard.is_file(), 'the blocking rules-read guard is missing'
protected = ['bin/fm-send.sh alpha ok', 'bin/fm-brief.sh beta thanos --scout', 'bin/fm-spawn.sh beta projects/thanos --scout']
for command in protected:
    check(call(inputs={'command': command}), 2, f'unread action allowed: {command}')
policy = home / 'bin/fm-rules-read-command-policy.mjs'
policy.rename(policy.with_suffix('.absent'))
check(call(inputs={'command': protected[0]}), 2, 'missing classifier silently disarmed a protected action')
policy.with_suffix('.absent').rename(policy)
check(call(inputs={'command': 'bin/fm-send.sh alpha --help'}), 2, 'a message reading --help bypassed the guard')
for tool in ('AskUserQuestion', 'ask', 'request_user_input', 'functions.request_user_input_async', 'mcp__dialog__ask_question'):
    check(call(tool, {'questions': [{'question': 'Which?'}]}), 2, f'unread question allowed: {tool}')
for command in ('cat bin/fm-send.sh', 'git diff bin/fm-spawn.sh', 'bin/fm-brief.sh --help', 'echo hello'):
    check(call(inputs={'command': command}), 0, 'inspection/unrelated call denied')
required = files + [home / 'data/thanos-rules.md']
read(required, partial=True)
check(call(inputs={'command': protected[0]}), 2, 'truncated output bought a receipt')
read(required, failed=True)
check(call(inputs={'command': protected[0]}), 2, 'failed read bought a receipt')
for path in required:
    read([path], range_arg=True)
check(call(inputs={'command': protected[0]}), 2, 'line ranges bought receipts')
read(required)
check(call(inputs={'command': protected[0]}), 0, 'whole reads did not release send')
call(phase='UserPromptSubmit', prompt='native read event')
for path in required:
    inputs = {'path': str(path)}
    call('read', inputs)
    identity = f'c{counter}'
    numbered = f'[{path}#1C0F]\n' + '\n'.join(f'{i}:{line}' for i, line in enumerate(path.read_text().splitlines(), 1))
    call('read', inputs, 'PostToolUse', {'content': [{'type': 'text', 'text': numbered}], 'isError': False}, tool_use_id=identity)
check(call(inputs={'command': protected[0]}), 0, 'complete native omp reads did not release send')
call(phase='UserPromptSubmit', prompt='raw omp read event')
for path in required:
    inputs = {'path': str(path) + ':raw'}
    call('read', inputs)
    identity = f'c{counter}'
    call('read', inputs, 'PostToolUse', {'content': [{'type': 'text', 'text': path.read_text()}], 'isError': False}, tool_use_id=identity)
check(call(inputs={'command': protected[0]}), 0, 'verbatim omp raw reads did not release send')
call(phase='UserPromptSubmit', prompt='cut omp raw read event')
for path in required:
    inputs = {'path': str(path) + ':raw'}
    call('read', inputs)
    identity = f'c{counter}'
    call('read', inputs, 'PostToolUse', {'content': [{'type': 'text', 'text': path.read_text()[:-5]}], 'isError': False}, tool_use_id=identity)
check(call(inputs={'command': protected[0]}), 2, 'partial omp raw reads bought receipts')
call(phase='UserPromptSubmit', prompt='raw omp read event again')
for path in required:
    inputs = {'path': str(path) + ':raw'}
    call('read', inputs)
    identity = f'c{counter}'
    call('read', inputs, 'PostToolUse', {'content': [{'type': 'text', 'text': path.read_text()}], 'isError': False}, tool_use_id=identity)
check(call(inputs={'command': protected[1]}), 0, 'whole reads did not release brief')
check(call(inputs={'command': protected[2]}), 0, 'whole reads did not release spawn')
check(call(inputs={'command': protected[0]}, session='two'), 2, 'another session borrowed receipts')
path = files[0]
path.write_text('Changed current content\n')
check(call(inputs={'command': protected[0]}), 2, 'changed file stayed read')
read([path])
check(call(inputs={'command': protected[0]}), 0, 'fresh changed-file read did not release')
call(phase='UserPromptSubmit', prompt='a newer event')
check(call(inputs={'command': protected[0]}), 2, 'prior-turn reads survived a newer event')
read(required)
(home / 'state/alpha.status').write_text('needs-decision [key=later]: New event\n')
check(call(inputs={'command': protected[0]}), 2, 'reads before worker event counted')
read(required)
check(call(inputs={'command': protected[0]}), 0, 'reads after worker event did not count')
(home / 'state/beta.status').write_text('working: unrelated work\n')
check(call(inputs={'command': protected[0]}), 0, 'unrelated worker progress invalidated alpha reads')
read([path], mutate=lambda: path.write_text('Changed during the read\n'))
check(call(inputs={'command': protected[0]}), 2, 'in-flight stale read counted')
read([path])
for command in ('cat data/captain.md | head -1', 'head -1 data/captain.md', 'tail data/captain.md', 'cut -c 1 data/captain.md', 'echo data/captain.md'):
    call(phase='UserPromptSubmit', prompt=command)
    p = call(inputs={'command': command})
    assert p.returncode == 0
    identity = f'c{counter}'
    call(inputs={'command': command}, phase='PostToolUse', response={'stdout': path.read_text()}, tool_use_id=identity)
    check(call(inputs={'command': protected[0]}), 2, 'non-whole reader counted')
print('ok - unread actions, partial/stale reads, file changes and later events are refused; complete reads release only their own session')
PY

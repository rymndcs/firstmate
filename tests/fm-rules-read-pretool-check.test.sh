#!/usr/bin/env bash
set -eu
# shellcheck source=tests/lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
TASK_TMP=$(fm_test_tmproot fm-rules-read)
FM_TEST_CLEANUP_DIRS+=("$TASK_TMP")
trap fm_test_cleanup EXIT
export RULES_TEST_ROOT="$ROOT" RULES_TEST_TMP="$TASK_TMP"
python3 - <<'PY'
import json
import os
from pathlib import Path
import subprocess
import shutil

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

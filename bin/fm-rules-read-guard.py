#!/usr/bin/env python3
"""Receipt owner behind fm-rules-read-pretool-check.sh."""
import fcntl
import glob
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

BIN = Path(__file__).parent
ACTIVE_HOME = Path(os.environ['FM_HOME'])
STATE = Path(os.environ['FM_STATE_OVERRIDE'])
ALWAYS = Path(os.environ.get('FM_RULES_ALWAYS_OVERRIDE', Path.home() / '.claude/rules/always'))


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def file_snapshot(path):
    stat = path.stat()
    raw = path.read_bytes()
    return [stat.st_dev, stat.st_ino, stat.st_mtime_ns, stat.st_ctime_ns, digest(raw)], raw


def signature(path):
    return file_snapshot(path)[0]


def project_rules():
    mapping = ALWAYS / '13-project-rules.md'
    rows = []
    if mapping.is_file():
        for line in mapping.read_text().splitlines():
            cells = [cell.strip() for cell in line.strip('|').split('|')]
            if len(cells) == 2 and cells[1].strip('`').endswith('.md'):
                rows.append((cells[0].lower(), Path(cells[1].strip('`')).expanduser()))
    return rows


def metadata(state):
    records = {}
    for path in state.glob('*.meta'):
        records[path.stem] = dict(line.split('=', 1) for line in path.read_text().splitlines() if '=' in line)
    return records


def scopes(analysis, payload):
    cwd = Path(payload.get('cwd') or ACTIVE_HOME)
    result = []
    for action in analysis['actions'] or [{}]:
        environment = action.get('environment', {})
        def resolved(value):
            path = Path(value)
            return path.absolute() if path.is_absolute() else (cwd / path).absolute()
        home = resolved(environment.get('FM_HOME') or str(ACTIVE_HOME))
        state = resolved(environment.get('FM_STATE_OVERRIDE', os.environ.get('FM_RULES_INHERITED_STATE')) or str(home / 'state'))
        data = resolved(environment.get('FM_DATA_OVERRIDE', os.environ.get('FM_DATA_OVERRIDE')) or str(home / 'data'))
        result.append((home, state, data, action))
    return result


def command_subjects(action):
    name, args = action['name'], action['args']
    if name == 'fm-send.sh':
        return [], args[:1]
    value_options = {
        'fm-spawn.sh': {'--harness', '--captain-pick', '--project-pin-override', '--model', '--effort', '--backend', '--mode', '--yolo', '--traceparent'},
        'fm-brief.sh': {'--mode', '--checks', '--branch'},
    }
    if name not in value_options:
        return [], []
    positionals = []
    kind = 'ship'
    no_projects = False
    arguments = iter(args)
    for arg in arguments:
        option, inline, _ = arg.partition('=')
        if option in value_options[name]:
            if not inline:
                next(arguments, None)
        elif arg in ('--scout', '--secondmate'):
            kind = arg[2:]
        elif name == 'fm-brief.sh' and arg == '--no-projects':
            no_projects = True
        elif name == 'fm-brief.sh' and arg == '--herdr-lab':
            continue
        elif name == 'fm-spawn.sh' and arg.startswith('--fm-batch-child='):
            continue
        elif arg.startswith('-'):
            raise ValueError(f'Unsupported {name} option: {arg}')
        else:
            positionals.append(arg)
    if kind == 'secondmate':
        projects = positionals[1:] if name == 'fm-brief.sh' and not no_projects else ['firstmate']
        return projects, positionals[:1]
    if name == 'fm-spawn.sh' and positionals and '=' in positionals[0] and '/' not in positionals[0].split('=', 1)[0]:
        pairs = [arg.split('=', 1) for arg in positionals]
        return [project for _, project in pairs], [task for task, _ in pairs]
    return positionals[1:2], positionals[:1]


def subjects(actions, state):
    projects = []
    tasks = set()
    metas = metadata(state)
    for action in actions:
        found, targets = command_subjects(action)
        projects.extend(found)
        if action['name'] == 'fm-send.sh':
            for target in targets:
                for task, meta in metas.items():
                    if target in (task, 'fm-' + task, meta.get('window'), meta.get('terminal'), meta.get('backend_target')):
                        projects.append(meta.get('project', ''))
                        tasks.add(str(state / (task + '.status')))
        else:
            tasks.update(str(state / (task + '.status')) for task in targets)
    if not projects:
        projects = [meta.get('project', '') for meta in metas.values()]
    return projects, tasks


def applicable(action_scopes):
    paths = [*sorted(ALWAYS.glob('*.md')), ALWAYS / '13-project-rules.md']
    tasks = set()
    selected = set()
    projects = []
    for home, state, data, action in action_scopes:
        paths.extend([data / 'captain.md', data / 'learnings.md', home / 'CLAUDE.local.md'])
        found, targets = subjects([action] if action else [], state)
        projects.extend(found)
        tasks.update(targets)
    rules = project_rules()
    for project in projects:
        matched = set()
        name = Path(project).name.lower()
        for label, path in rules:
            aliases = set(re.findall(r'[a-z0-9_-]+', label))
            if name and (name in aliases or ('wms' in label and name.startswith('racingr-'))):
                matched.add(path)
        if not matched and project and name not in ('ai-workspace', 'firstmate'):
            matched.update(path for _, path in rules)
        selected.update(matched)
    paths.extend(sorted(selected))
    return list(dict.fromkeys(path.absolute() for path in paths)), tasks


def analyze(payload):
    name = re.sub('[^a-z0-9]', '', payload.get('tool_name', payload.get('toolName', '')).lower())
    inputs = payload.get('tool_input', payload.get('toolInput', {}))
    if not isinstance(inputs, dict):
        inputs = {}
    command = inputs.get('command', inputs.get('cmd', ''))
    result = {'protected': False, 'actions': [], 'reads': []}
    if isinstance(command, str) and command:
        out = subprocess.run(['node', str(BIN / 'fm-rules-read-command-policy.mjs')], input=json.dumps({'command': command}), text=True, capture_output=True, check=True)
        result = json.loads(out.stdout)
    if name.endswith(('askuserquestion', 'requestuserinput', 'requestuserinputasync', 'askquestion')) or name == 'ask' or isinstance(inputs.get('questions'), list):
        result['protected'] = True
    if name in ('read', 'readfile') and not any(key in inputs for key in ('offset', 'limit', 'start_line', 'end_line', 'lines')):
        path = inputs.get('file_path', inputs.get('path'))
        if isinstance(path, str):
            raw = path.endswith(':raw')
            result['reads'] = [{'path': path[:-len(':raw')] if raw else path, 'glob': False}]
            result['native'] = not raw
    return result


def protected_hint(payload):
    inputs = payload.get('tool_input', payload.get('toolInput', {})) or {}
    name = str(payload.get('tool_name', payload.get('toolName', ''))).lower()
    command = str(inputs.get('command', inputs.get('cmd', '')))
    return 'ask' in name or 'request_user_input' in name or isinstance(inputs.get('questions'), list) or bool(re.search(r'fm-(send|brief|spawn)', command.replace('\\', '').replace('"', '').replace("'", ''))) or 'lavish-axi' in command or 'decisions' in command


def candidates(analysis, payload):
    paths = []
    cwd = Path(payload.get('cwd') or ACTIVE_HOME)
    for entry in analysis['reads']:
        path = Path(entry['path']).expanduser()
        if not path.is_absolute():
            path = cwd / path
        paths.extend(Path(p) for p in sorted(glob.glob(str(path))) if Path(p).is_file()) if entry['glob'] else paths.append(path)
    if not paths:
        return None
    try:
        snapshots = [(path, *file_snapshot(path)) for path in paths]
        content = b''.join(raw for _, _, raw in snapshots)
        return {'files': {str(path.absolute()): stamp for path, stamp, _ in snapshots}, 'digest': digest(content), 'native': analysis.get('native', False)}
    except (OSError, UnicodeError):
        return None


def output_text(response, native):
    if isinstance(response, str):
        return response
    if not isinstance(response, dict) or response.get('isError') or response.get('interrupted') or response.get('exitCode', response.get('exit_code', 0)) != 0:
        return None
    if native and isinstance(response.get('file'), dict):
        file = response['file']
        if file.get('startLine', 1) != 1 or file.get('numLines') != file.get('totalLines'):
            return None
        return file.get('content')
    if isinstance(response.get('stdout'), str):
        return response['stdout']
    if isinstance(response.get('content'), list):
        return '\n'.join(block['text'] for block in response['content'] if block.get('type') == 'text')
    return None


def matches_output(candidate, response):
    text = output_text(response, candidate['native'])
    if not isinstance(text, str):
        return False
    if digest(text.encode()) == candidate['digest'] or digest((text + '\n').encode()) == candidate['digest']:
        return True
    if candidate['native']:
        lines = text.splitlines()
        if lines and re.fullmatch(r'\[.+#[A-Za-z0-9]+\]', lines[0]):
            lines = lines[1:]
        plain = []
        for number, line in enumerate(lines, 1):
            match = re.fullmatch(r'\s*' + str(number) + r'(?:→|\t|:|#[A-Za-z0-9]+:)(.*)', line)
            if not match:
                return False
            plain.append(match[1])
        joined = '\n'.join(plain)
        return digest(joined.encode()) == candidate['digest'] or digest((joined + '\n').encode()) == candidate['digest']
    return False


def deny(reason):
    reason = '[rules-read] ' + reason
    print(json.dumps({'hookSpecificOutput': {'hookEventName': 'PreToolUse', 'permissionDecision': 'deny'}, 'systemMessage': reason}), file=sys.stderr)
    if '--claude' not in sys.argv:
        print(json.dumps({'decision': 'deny', 'reason': reason}))
    return 2


def run(payload, analysis):
    session = payload.get('session_id', payload.get('sessionId', payload.get('sessionID', payload.get('transcript_path', payload.get('transcriptPath')))))
    if not isinstance(session, str) or not session:
        return deny('No session identity is available. Retry through a primary adapter that records successful whole-file reads.') if analysis['protected'] else 0
    directory = STATE / 'rules-read'
    directory.mkdir(mode=0o700, exist_ok=True)
    token = digest(session.encode())
    path = directory / (token + '.json')
    with (directory / (token + '.lock')).open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        try:
            record = json.loads(path.read_text()) if path.exists() else {}
        except (ValueError, OSError):
            record = {}
        phase = payload.get('hook_event_name', payload.get('hookEventName', 'PreToolUse'))
        if not record or phase == 'UserPromptSubmit':
            record = {'generation': record.get('generation', 0) + 1, 'reads': {}, 'pending': {}}
        action_scopes = scopes(analysis, payload)
        state_roots = set(record.get('state_roots', [])) | {str(STATE)} | {str(scope[1]) for scope in action_scopes}
        record['state_roots'] = sorted(state_roots)
        statuses = {str(p): digest(p.read_bytes()) for root in sorted(state_roots) for p in sorted(Path(root).glob('*.status'))}
        identity = payload.get('tool_use_id', payload.get('toolUseId', payload.get('toolCallId', '')))
        if phase == 'PreToolUse' and identity:
            candidate = candidates(analysis, payload)
            if candidate:
                candidate['statuses'] = statuses
                record['pending'][identity] = candidate
        if phase == 'PostToolUse':
            candidate = record['pending'].pop(identity, None)
            response = payload.get('tool_response', payload.get('toolResponse'))
            if candidate and matches_output(candidate, response):
                for file, old in candidate['files'].items():
                    if signature(Path(file)) == old:
                        record['reads'][file] = {'signature': old, 'statuses': candidate['statuses']}
        descriptor, temporary = tempfile.mkstemp(dir=directory, prefix=token + '.')
        try:
            with os.fdopen(descriptor, 'w') as handle:
                json.dump(record, handle)
            os.replace(temporary, path)
        finally:
            Path(temporary).unlink(missing_ok=True)
        if phase != 'PreToolUse' or not analysis['protected']:
            return 0
        missing = []
        if analysis.get('routingError'):
            return deny('The protected command routing cannot be resolved. Use literal home/state/data assignments with a direct command or a supported wrapper, then read its rules in full.')
        files, tasks = applicable(action_scopes)
        for file in files:
            try:
                current = signature(file)
            except OSError:
                current = None
            receipt = record['reads'].get(str(file), {})
            relevant = tasks or (statuses.keys() | receipt.get('statuses', {}).keys())
            fresh = all(receipt.get('statuses', {}).get(task) == statuses.get(task) for task in relevant)
            if current is None or receipt.get('signature') != current or not fresh:
                missing.append(str(file))
        if missing:
            return deny('Read every listed file in full after the latest prompt or worker event, then retry. Use whole-file Read with no range or cat with complete output; path mentions, partial output and changed files do not count:\n' + '\n'.join(missing))
    return 0


if __name__ == '__main__':
    analysis = {'protected': False}
    try:
        payload = json.load(sys.stdin)
        analysis['protected'] = protected_hint(payload)
        analysis = analyze(payload)
        sys.exit(run(payload, analysis))
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        sys.exit(deny(f'Read evidence is unavailable: {error}. Restore the rules-read adapter and read the complete current rules before retrying.') if analysis['protected'] else 0)

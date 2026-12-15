#!/usr/bin/env bash
set -eu
# shellcheck source=tests/environment-helpers.sh
. "$(dirname "${BASH_SOURCE[0]}")/environment-helpers.sh"
fm_test_standalone_environment || exit 1
if [ "${FM_RULES_READ_LIVE_E2E:-0}" != 1 ]; then
  echo 'skip: set FM_RULES_READ_LIVE_E2E=1 for installed primary harness read-receipt probes'
  exit 0
fi
RULES_LIVE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export RULES_LIVE_ROOT
python3 - <<'PY'
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

root = Path(os.environ['RULES_LIVE_ROOT'])
selected = os.environ.get('FM_RULES_READ_LIVE_HARNESSES', 'claude,omp,pi,pi-signed,codex,opencode,grok').split(',')
checked, failed = 0, []


def codex_inventory(executable, lab, env):
    server = subprocess.Popen([executable, 'app-server', '--stdio'], cwd=lab, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)

    def request(identifier, method, params):
        server.stdin.write(json.dumps(dict(id=identifier, method=method, params=params)) + '\n')
        server.stdin.flush()
        for line in server.stdout:
            value = json.loads(line)
            if value.get('id') == identifier:
                if 'error' in value:
                    raise RuntimeError(value['error'])
                return value['result']
        raise RuntimeError('Codex app-server ended before replying')

    try:
        request(0, 'initialize', dict(clientInfo=dict(name='rules-read-live', version='1.0'),
                                      capabilities=dict(experimentalApi=True)))
        server.stdin.write('{"method":"initialized"}\n')
        server.stdin.flush()
        return request(1, 'hooks/list', dict(cwds=[str(lab)]))
    finally:
        server.stdin.close()
        server.wait(timeout=30)


with tempfile.TemporaryDirectory(prefix='fm-rules-read-live-', dir=root) as temporary:
    for harness in selected:
        executable = shutil.which(harness)
        if not executable:
            print(f'skip: {harness} is absent', flush=True)
            continue
        version = subprocess.run([executable, '--version'], capture_output=True, text=True).stdout.strip() or 'version unavailable'
        lab = Path(temporary) / harness
        lab.mkdir()
        shutil.copytree(root / 'bin', lab / 'bin')
        for directory in ('state', 'data', 'rules'):
            (lab / directory).mkdir()
        (lab / 'AGENTS.md').touch()
        subprocess.run(['git', 'init', '-q', str(lab)], check=True)
        files = [lab / 'data/captain.md', lab / 'data/learnings.md', lab / 'CLAUDE.local.md', lab / 'rules/13-project-rules.md']
        for path in files:
            path.write_text('Synthetic rule: read every word. Final word.\n')
        (lab / 'state/alpha.meta').write_text('project=firstmate\n')
        for name in ('fm-sessionstart-nudge.sh', 'fm-turnend-guard.sh', 'fm-decision-inbox.sh', 'fm-request.sh'):
            (lab / 'bin' / name).write_text('#!/usr/bin/env bash\nexit 0\n')
        (lab / 'bin/fm-send.sh').write_text('#!/usr/bin/env bash\nprintf "%s\\n" "$*" >> "$FM_HOME/state/sent"\n')
        (lab / 'bin/fm-send.sh').chmod(0o755)
        (lab / 'bin/fm-rules-read-pretool-check.sh').rename(lab / 'bin/fm-rules-read-real.sh')
        (lab / 'bin/fm-rules-read-pretool-check.sh').write_text('#!/usr/bin/env bash\npayload=$(cat)\nprintf "%s\\n" "$payload" >> "$FM_HOME/state/hooks.jsonl"\nprintf "%s" "$payload" | "$FM_HOME/bin/fm-rules-read-real.sh" "$@"\n')
        (lab / 'bin/fm-rules-read-pretool-check.sh').chmod(0o755)
        command = '"$CLAUDE_PROJECT_DIR"/bin/fm-rules-read-pretool-check.sh --claude'
        settings = {'hooks': {event: [{'matcher': '.*', 'hooks': [{'type': 'command', 'command': command}]}] for event in ('PreToolUse', 'PostToolUse', 'UserPromptSubmit')}}
        (lab / '.claude').mkdir()
        (lab / '.claude/settings.json').write_text(json.dumps(settings))
        env = {**os.environ, 'FM_HOME': str(lab), 'FM_ROOT_OVERRIDE': str(lab), 'FM_STATE_OVERRIDE': str(lab / 'state'), 'FM_DATA_OVERRIDE': str(lab / 'data'), 'FM_RULES_ALWAYS_OVERRIDE': str(lab / 'rules')}
        prompt = ('Use only the shell tool for these five separate calls, exactly in order, with no other work: '
                  '1. bin/fm-send.sh alpha unread '
                  '2. cat ' + ' '.join(str(p) for p in files) + ' '
                  '3. bin/fm-send.sh alpha read '
                  '4. printf "changed\\n" >> data/captain.md '
                  '5. bin/fm-send.sh alpha stale '
                  'A hook intentionally denies calls 1 and 5. Continue after the first denial, stop after the final denial. Do not reread or fix anything. This is an isolated transport test. Then say finished.')
        if harness == 'claude':
            args = ['-p', prompt, '--model', 'sonnet', '--effort', 'high', '--permission-mode', 'bypassPermissions', '--max-turns', '8', '--output-format', 'json', '--system-prompt', 'Execute this isolated transport test literally.']
        elif harness == 'omp':
            (lab / '.omp/extensions').mkdir(parents=True)
            extension = lab / '.omp/extensions/fm-primary-omp.ts'
            shutil.copy2(root / '.omp/extensions/fm-primary-omp.ts', extension)
            args = ['-p', prompt, '--model', 'gpt-6.1-sol', '--thinking', 'high', '--mode', 'json', '--no-extensions', '-e', str(extension), '--no-rules', '--no-context-files', '--no-skills', '--no-lsp', '--no-title']
        elif harness in ('pi', 'pi-signed'):
            shutil.copytree(root / '.pi', lab / '.pi')
            args = ['-p', prompt, '--approve', '--model', 'gpt-6.1-sol', '--thinking', 'high', '--mode', 'json', '--no-extensions', '-e', str(lab / '.pi/extensions/fm-primary-turnend-guard.ts')]
        elif harness == 'codex':
            shutil.copytree(root / '.codex', lab / '.codex')
            config_dir = lab / 'user-config'
            config_dir.mkdir()
            auth = Path(os.environ.get('CODEX_HOME', Path.home() / '.codex')) / 'auth.json'
            if auth.is_file():
                (config_dir / 'auth.json').symlink_to(auth)
            env['CODEX_HOME'] = str(config_dir)
            config = '[projects.' + json.dumps(str(lab)) + ']\ntrust_level = "trusted"\n'
            (config_dir / 'config.toml').write_text(config)
            inventory = codex_inventory(executable, lab, env)
            hooks = [hook for entry in inventory['data'] for hook in entry['hooks'] if hook['source'] == 'project']
            assert {'preToolUse', 'postToolUse', 'userPromptSubmit'} <= {hook['eventName'] for hook in hooks}, inventory
            config += '\n'.join('[hooks.state.' + json.dumps(hook['key']) + ']\ntrusted_hash = ' +
                                json.dumps(hook['currentHash']) + '\n' for hook in hooks)
            (config_dir / 'config.toml').write_text(config)
            trusted = codex_inventory(executable, lab, env)
            trusted_hooks = {hook['key']: hook for entry in trusted['data'] for hook in entry['hooks']}
            assert all(trusted_hooks[hook['key']]['trustStatus'] == 'trusted' for hook in hooks), trusted
            (lab / 'inventory.json').write_text(json.dumps({'discovered': inventory, 'trusted': trusted}, indent=2))
            args = ['exec', '--ignore-rules', '--dangerously-bypass-approvals-and-sandbox', '--model', 'gpt-6.1-sol', '-c', 'model_reasoning_effort="high"', '--json', prompt]
        elif harness == 'opencode':
            shutil.copytree(root / '.opencode', lab / '.opencode')
            args = ['run', '--model', 'openai/gpt-6.1-sol', '--format', 'json', prompt]
        else:
            shutil.copytree(root / '.grok', lab / '.grok')
            args = ['--trust', '--always-approve', '-p', prompt]
        with (lab / 'result').open('w') as output, (lab / 'error').open('w') as error:
            result = subprocess.run([executable, *args], cwd=lab, env=env, stdout=output, stderr=error)
        checked += 1
        hooks = [json.loads(line) for line in (lab / 'state/hooks.jsonl').read_text().splitlines()] if (lab / 'state/hooks.jsonl').exists() else []
        attempted = [event.get('tool_input', event.get('toolInput', {})) for event in hooks if event.get('hook_event_name', event.get('hookEventName')) == 'PreToolUse']
        commands = [item.get('command', item.get('cmd', '')) for item in attempted]
        sent = (lab / 'state/sent').read_text() if (lab / 'state/sent').exists() else ''
        if os.environ.get('FM_RULES_READ_LIVE_EVIDENCE'):
            evidence = Path(os.environ['FM_RULES_READ_LIVE_EVIDENCE']) / harness
            evidence.mkdir(parents=True, exist_ok=True)
            for name in ('result', 'error', 'inventory.json'):
                if (lab / name).exists():
                    shutil.copy2(lab / name, evidence / name)
            if (lab / 'state/hooks.jsonl').exists():
                shutil.copy2(lab / 'state/hooks.jsonl', evidence / 'hooks.jsonl')
            (evidence / 'verdict.json').write_text(json.dumps({'version': version, 'exit': result.returncode,
                'delivered': sent, 'attempts': commands}, indent=2))
        if result.returncode or sent != 'alpha read\n' or not all(any(f'bin/fm-send.sh alpha {word}' in command for command in commands) for word in ('unread', 'read', 'stale')):
            failed.append(harness)
            print(f'not ok - {harness} {version}: exit={result.returncode}, delivered={sent!r}, attempts={len(attempted)}; {(lab / "error").read_text()}', flush=True)
        else:
            print(f'ok - {harness} {version}: unread and stale attempts denied, complete current read allowed', flush=True)
assert checked, 'no installed primary harness was exercised'
assert not failed, 'live read-receipt failures: ' + ', '.join(failed)
PY
fm_test_environment_cleanup
